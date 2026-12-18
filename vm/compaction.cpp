#include "master.hpp"

namespace factor {

struct compaction_fixup {
  static const bool translated_code_block_map = false;

  mark_bits* data_forwarding_map;
  mark_bits* code_forwarding_map;
  const object** data_finger;
  const code_block** code_finger;
  cell first_free_data;
  cell first_free_code;

  compaction_fixup(mark_bits* data_forwarding_map,
                   mark_bits* code_forwarding_map,
                   const object** data_finger,
                   const code_block** code_finger,
                   cell first_free_data,
                   cell first_free_code)
      : data_forwarding_map(data_forwarding_map),
        code_forwarding_map(code_forwarding_map),
        data_finger(data_finger),
        code_finger(code_finger),
        first_free_data(first_free_data),
        first_free_code(first_free_code) {}

  object* fixup_data(object* obj) {
    if ((cell)obj < first_free_data)
      return obj;
    return (object*)data_forwarding_map->forward_block((cell)obj);
  }

  code_block* fixup_code(code_block* compiled) {
    if ((cell)compiled < first_free_code)
      return compiled;
    return (code_block*)code_forwarding_map->forward_block((cell)compiled);
  }

  object* translate_data(const object* obj) {
    if (obj < *data_finger)
      return fixup_data((object*)obj);
    return (object*)obj;
  }

  code_block* translate_code(const code_block* compiled) {
    if (compiled < *code_finger)
      return fixup_code((code_block*)compiled);
    return (code_block*)compiled;
  }

  cell size(object* obj) {
    if (data_forwarding_map->marked_p((cell)obj))
      return obj->size(*this);
    return data_forwarding_map->unmarked_block_size((cell)obj);
  }

  cell size(code_block* compiled) {
    if (code_forwarding_map->marked_p((cell)compiled))
      return compiled->size(*this);
    return code_forwarding_map->unmarked_block_size((cell)compiled);
  }
};

// After a compaction, invalidate any code heap roots which are not
// marked, and also slide the valid roots up so that call sites can be updated
// correctly in case an inline cache compilation triggered compaction.
void factor_vm::update_code_roots_for_compaction() {

  mark_bits* state = &code->allocator->state;

  for (code_root* root : code_roots) {
    cell block = root->value & (~data_alignment + 1);

    // Offset of return address within 16-byte allocation line
    cell offset = root->value - block;

    if (root->valid && state->marked_p(block)) {
      block = state->forward_block(block);
      root->value = block + offset;
    } else
      root->valid = false;
  }
}

// Compact data and code heaps
void factor_vm::collect_compact_impl() {
  gc_event* event = current_gc->event;

#ifdef FACTOR_DEBUG
  code->verify_all_blocks_set();
#endif

  if (event)
    event->reset_timer();

  tenured_space* tenured = data->tenured;
  mark_bits* data_forwarding_map = &tenured->state;
  mark_bits* code_forwarding_map = &code->allocator->state;

  // Figure out where blocks are going to go
  data_forwarding_map->compute_forwarding();
  code_forwarding_map->compute_forwarding();

  cell first_free_data =
      data_forwarding_map->next_unmarked_block_after(tenured->start);
  cell first_free_code =
      code_forwarding_map->next_unmarked_block_after(code->allocator->start);

  const object* data_finger = (object*)tenured->start;
  const code_block* code_finger = (code_block*)code->allocator->start;

  {
    compaction_fixup fixup(data_forwarding_map, code_forwarding_map,
                           &data_finger, &code_finger,
                           first_free_data, first_free_code);
    slot_visitor<compaction_fixup> forwarder(this, fixup);

    forwarder.visit_uninitialized_code_blocks();

    // Object start offsets get recomputed by the object_compaction_updater
    data->tenured->starts_valid = true;
    data->tenured->starts.clear_object_start_offsets();

    // Slide everything in tenured space up, and update data and code heap
    // pointers inside objects.
    auto compact_object_func = [&](object* old_addr, object* new_addr, cell size) {
      (void)old_addr;
      (void)size;
      forwarder.visit_object(new_addr);
      forwarder.visit_object_code_block(new_addr);
      tenured->starts.record_object_start_offset(new_addr);
    };
    tenured->compact(compact_object_func, fixup, &data_finger);

    // Slide everything in the code heap up, and update data and code heap
    // pointers inside code blocks.
    auto compact_code_func = [&](code_block* old_addr,
                                 code_block* new_addr,
                                 cell size) {
      (void)size;
      forwarder.visit_code_block_objects(new_addr);
      cell old_entry_point = old_addr->entry_point();
      forwarder.visit_instruction_operands(new_addr, old_entry_point);
    };
    code->allocator->compact(compact_code_func, fixup, &code_finger);

    forwarder.visit_all_roots();
    forwarder.visit_context_code_blocks();
  }

  update_code_roots_for_compaction();

  data_forwarding_map->free_forwarding();
  code_forwarding_map->free_forwarding();

  // Each callback has a relocation with a pointer to a code block in
  // the code heap. Since the code heap has now been compacted, those
  // pointers are invalid and we need to update them.
  auto callback_updater = [&](code_block* stub, cell size) {
    (void)size;
    callbacks->update(stub);
  };
  callbacks->allocator->iterate(callback_updater, no_fixup());

  code->initialize_all_blocks_set();

  if (event)
    event->ended_phase(PHASE_DATA_COMPACTION);
}

void factor_vm::collect_compact() {
  collect_mark_impl();
  collect_compact_impl();

  // Compaction did not free up enough memory. Grow the data heap.
  if (data->high_fragmentation_p()) {
    set_current_gc_op(COLLECT_GROWING_DATA_HEAP_OP);
    collect_growing_data_heap(0);
    return;
  }

  // Shrink oversized tenured space with strong hysteresis:
  // only shrink when size >= 256MB, occupied < size/3, and half fits with >= 2*hwm + 32MB headroom.
  tenured_space* ten = data->tenured;
  cell tsz = ten->size;
  cell occ = ten->occupied_space();
  cell headroom = 2 * data->high_water_mark() + (cell)32 * 1024 * 1024;
  cell half_sz = align(tsz / 2, deck_size);
  if (tsz >= (cell)256 * 1024 * 1024 && occ * 3 < tsz && occ + headroom <= half_sz) {
    collect_resize_data_heap(data->resize(&nursery, half_sz));
  }

  factor::flush_icache(code->allocator->start,
                       code->allocator->occupied_space());
}

struct grow_heap_copier : no_fixup {
  tenured_space* new_tenured;
  cell bump_here;

  explicit grow_heap_copier(tenured_space* new_tenured)
      : new_tenured(new_tenured), bump_here(new_tenured->start) {}

  object* fixup_data(object* obj) {
    if (new_tenured->contains_p(obj))
      return obj;

    if (obj->forwarding_pointer_p()) {
      do {
        obj = obj->forwarding_pointer();
      } while (obj->forwarding_pointer_p());
      if (new_tenured->contains_p(obj))
        return obj;
    }

    cell size = obj->size();
    cell dest = bump_here;
    FACTOR_ASSERT(dest + size <= new_tenured->end);
    bump_here = dest + size;

    object* newpointer = (object*)dest;
    memcpy(newpointer, obj, size);
    obj->forward_to(newpointer);
    new_tenured->starts.record_object_start_offset(newpointer);
    return newpointer;
  }
};

void factor_vm::collect_resize_data_heap(data_heap* new_data) {
  // Resize the data heap and bump-copy all live objects linearly into the empty
  // new tenured space (Cheney scan), updating code-block literals and
  // cards_offset/decks_offset in a single code-heap pass.
  gc_event* event = current_gc->event;
  if (event)
    event->reset_timer();

  data_heap* old = data;
  set_data_heap(new_data);

  tenured_space* new_tenured = data->tenured;
  new_tenured->starts.clear_object_start_offsets();

  slot_visitor<grow_heap_copier> visitor(this, grow_heap_copier(new_tenured));

  visitor.visit_all_roots();

  // Single pass over live code blocks: copy header slots & embedded literals,
  // and patch RT_CARDS_OFFSET / RT_DECKS_OFFSET to the new data heap.
  cell dirty_min = ~(cell)0;
  cell dirty_max = 0;
  auto update_code_block = [&](code_block* compiled, cell size) {
    visitor.visit_code_block_objects(compiled);
    if (code->uninitialized_p(compiled))
      return;
    bool modified = false;
    auto visit_op = [&](instruction_operand op) {
      relocation_type rtype = op.rel.type();
      if (rtype == RT_LITERAL) {
        cell value = op.load_value(op.pointer);
        if (!immediate_p(value)) {
          cell forwarded = visitor.visit_pointer(value);
          if (forwarded != value) {
            op.store_value(forwarded);
            modified = true;
          }
        }
      } else if (rtype == RT_CARDS_OFFSET) {
        if (op.load_value(op.pointer) != (fixnum)cards_offset) {
          op.store_value(cards_offset);
          modified = true;
        }
      } else if (rtype == RT_DECKS_OFFSET) {
        if (op.load_value(op.pointer) != (fixnum)decks_offset) {
          op.store_value(decks_offset);
          modified = true;
        }
      }
    };
    compiled->each_instruction_operand(visit_op);
    if (modified) {
      cell b_start = (cell)compiled;
      cell b_end = b_start + size;
      if (b_start < dirty_min)
        dirty_min = b_start;
      if (b_end > dirty_max)
        dirty_max = b_end;
    }
  };
  each_code_block(update_code_block);
  if (dirty_max > dirty_min)
    factor::flush_icache(dirty_min, dirty_max - dirty_min);

  // Linear Cheney scan over the bump-copied objects in new_tenured.
  cell scan = new_tenured->start;
  while (scan < visitor.fixup.bump_here) {
    object* obj = (object*)scan;
    visitor.visit_object(obj);
    scan += obj->size();
  }

  new_tenured->initial_free_list(visitor.fixup.bump_here - new_tenured->start);

  data->reset_tenured();
  data->reset_aging();
  data->reset_nursery();
  code->clear_remembered_set();

  if (event)
    event->ended_phase(PHASE_DATA_COMPACTION);

  delete old;
}

void factor_vm::collect_growing_data_heap(cell requested_size) {
  collect_resize_data_heap(data->grow(&nursery, requested_size));
}

}
