#include "master.hpp"

namespace factor {

struct compaction_fixup {
  static const bool translated_code_block_map = false;
  static const bool deferred_range_mark = false;

  const cell data_start;
  const cell* const data_marked;
  const cell* const data_forwarding;
  const cell code_start;
  const cell* const code_marked;
  const cell* const code_forwarding;
  const object** data_finger;
  const code_block** code_finger;
  const cell first_free_data;
  const cell first_free_code;

  compaction_fixup(mark_bits* data_forwarding_map,
                   mark_bits* code_forwarding_map,
                   const object** data_finger,
                   const code_block** code_finger,
                   cell first_free_data,
                   cell first_free_code)
      : data_start(data_forwarding_map->start),
        data_marked(data_forwarding_map->marked),
        data_forwarding(data_forwarding_map->forwarding),
        code_start(code_forwarding_map->start),
        code_marked(code_forwarding_map->marked),
        code_forwarding(code_forwarding_map->forwarding),
        data_finger(data_finger),
        code_finger(code_finger),
        first_free_data(first_free_data),
        first_free_code(first_free_code) {}

  inline object* fixup_data(object* obj) {
    cell orig = (cell)obj;
    if (orig < first_free_data)
      return obj;
    cell line = (orig - data_start) / data_alignment;
    cell word_idx = line / mark_bits_granularity;
    cell bit_off = line & mark_bits_mask;
    cell mask = ((cell)1 << bit_off) - 1;
    cell new_line = data_forwarding[word_idx] + popcount(data_marked[word_idx] & mask);
    return (object*)(new_line * data_alignment + data_start);
  }

  inline code_block* fixup_code(code_block* compiled) {
    cell orig = (cell)compiled;
    if (orig < first_free_code)
      return compiled;
    cell line = (orig - code_start) / data_alignment;
    cell word_idx = line / mark_bits_granularity;
    cell bit_off = line & mark_bits_mask;
    cell mask = ((cell)1 << bit_off) - 1;
    cell new_line = code_forwarding[word_idx] + popcount(code_marked[word_idx] & mask);
    return (code_block*)(new_line * data_alignment + code_start);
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

  cell tenured_hw_words = tenured->high_water_words();
  cell code_hw_words = code->allocator->high_water_words();

  // Figure out where blocks are going to go
  data_forwarding_map->compute_forwarding(tenured_hw_words);
  code_forwarding_map->compute_forwarding(code_hw_words);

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
    // pointers inside objects in a single fused pass (avoiding separate
    // base_size calls and duplicate tuple-layout translations).
    cell scan = tenured->start;
    cell scan_end = tenured->high_water;
    cell dest_addr = tenured->start;
    cell next_card_boundary = tenured->start;
    while (scan < scan_end) {
      if (!data_forwarding_map->marked_p(scan)) {
        scan = data_forwarding_map->next_marked_block_after(scan);
        if (scan >= scan_end)
          break;
      }
      object* old_obj = (object*)scan;
      cell obj_type = old_obj->type();
      cell block_size;
      cell first_slot = 1;
      cell slot_end = 1;
      switch (obj_type) {
        case ARRAY_TYPE: {
          cell cap = array_capacity((array*)old_obj);
          block_size =
              align(sizeof(array) + cap * sizeof(cell), data_alignment);
          first_slot = 2;
          slot_end = 2 + cap;
          break;
        }
        case TUPLE_TYPE: {
          tuple_layout* lay = (tuple_layout*)fixup.translate_data(
              untag<object>(((tuple*)old_obj)->layout));
          cell tsz = untag_fixnum(lay->size);
          block_size =
              align(sizeof(tuple) + tsz * sizeof(cell), data_alignment);
          first_slot = 1;
          slot_end = 2 + tsz;
          break;
        }
        case STRING_TYPE:
          block_size = align(
              sizeof(string) + untag_fixnum(((string*)old_obj)->length),
              data_alignment);
          first_slot = 2;
          slot_end = 4;
          break;
        case BYTE_ARRAY_TYPE:
          block_size = align(
              sizeof(byte_array) + array_capacity((byte_array*)old_obj),
              data_alignment);
          break;
        case BIGNUM_TYPE:
          block_size = align(
              sizeof(bignum) + array_capacity((bignum*)old_obj) * sizeof(cell),
              data_alignment);
          break;
        case FLOAT_TYPE:
          block_size = align(sizeof(boxed_float), data_alignment);
          break;
        case WORD_TYPE:
          block_size = align(sizeof(word), data_alignment);
          slot_end = 9;
          break;
        case QUOTATION_TYPE:
          block_size = align(sizeof(quotation), data_alignment);
          slot_end = 4;
          break;
        case WRAPPER_TYPE:
          block_size = align(sizeof(wrapper), data_alignment);
          slot_end = 2;
          break;
        case DLL_TYPE:
          block_size = align(sizeof(dll), data_alignment);
          slot_end = 2;
          break;
        case ALIEN_TYPE:
          block_size = align(sizeof(alien), data_alignment);
          slot_end = 3;
          break;
        case CALLSTACK_TYPE:
          block_size = align(
              sizeof(callstack) + untag_fixnum(((callstack*)old_obj)->length),
              data_alignment);
          break;
        default:
          critical_error("Invalid header in collect_compact_impl", scan);
          block_size = data_alignment;
          break;
      }
      data_finger = (object*)(scan + block_size);
      object* new_addr = (object*)dest_addr;
      if (dest_addr != scan) {
        if (dest_addr + block_size <= scan)
          copy_aligned_object(new_addr, old_obj, block_size);
        else
          memmove(new_addr, old_obj, block_size);
      }
      if (slot_end > first_slot) {
        cell* base = (cell*)new_addr;
        forwarder.visit_object_array(base + first_slot, base + slot_end);
      }
      if (obj_type == WORD_TYPE) {
        word* w = (word*)new_addr;
        if (w->entry_point)
          w->entry_point = fixup.fixup_code(w->code())->entry_point();
      } else if (obj_type == QUOTATION_TYPE) {
        quotation* q = (quotation*)new_addr;
        if (q->entry_point)
          q->entry_point = fixup.fixup_code(q->code())->entry_point();
      } else if (obj_type == ALIEN_TYPE) {
        ((alien*)new_addr)->update_address();
      } else if (obj_type == CALLSTACK_TYPE) {
        callstack* stack = (callstack*)new_addr;
        forwarder.visit_callstack_object(stack);
        call_frame_code_block_visitor<compaction_fixup> call_frame_visitor(fixup);
        iterate_callstack_object(stack, call_frame_visitor, fixup);
      }
      if (FACTOR_UNLIKELY(dest_addr >= next_card_boundary)) {
        tenured->starts.set_object_start_offset(dest_addr);
        next_card_boundary = (dest_addr & ~addr_card_mask) + card_size;
      }
      dest_addr += block_size;
      scan += block_size;
    }
    tenured->initial_free_list(dest_addr - tenured->start);

    // Visit roots and active callstack code blocks while code->block_starts
    // still reflects the pre-compaction code block addresses, so we can
    // rebuild block_starts in a single pass during code compaction below.
    forwarder.visit_all_roots();
    forwarder.visit_context_code_blocks();

    // Slide everything in the code heap up, update data and code heap
    // pointers inside code blocks, and rebuild block_starts in one pass.
    if (code_hw_words > 0)
      memset(code->block_starts, 0, code_hw_words * sizeof(cell));
    code->live_pics.clear();
    auto compact_code_func = [&](code_block* old_addr,
                                 code_block* new_addr,
                                 cell size) {
      (void)size;
      code->add_block_start_no_invalidate((cell)new_addr);
      if (new_addr->pic_p())
        code->add_live_pic(new_addr);
      forwarder.visit_code_block_objects(new_addr);
      cell old_entry_point = old_addr->entry_point();
      forwarder.visit_instruction_operands(new_addr, old_entry_point);
    };
    code->allocator->compact(compact_code_func, fixup, &code_finger);
  }

  update_code_roots_for_compaction();

  data_forwarding_map->free_forwarding();
  code_forwarding_map->free_forwarding();

  // Clear stale mark bits above the new post-compaction high-water marks now
  // that all forwarding lookups (roots, code blocks, code_roots) are done.
  cell new_tenured_hw_words = tenured->high_water_words();
  if (tenured_hw_words > new_tenured_hw_words) {
    memset(&data_forwarding_map->marked[new_tenured_hw_words], 0,
           (tenured_hw_words - new_tenured_hw_words) * sizeof(cell));
  }
  cell new_code_hw_words = code->allocator->high_water_words();
  if (code_hw_words > new_code_hw_words) {
    memset(&code_forwarding_map->marked[new_code_hw_words], 0,
           (code_hw_words - new_code_hw_words) * sizeof(cell));
  }

  // Each callback has a relocation with a pointer to a code block in
  // the code heap. Since the code heap has now been compacted, those
  // pointers are invalid and we need to update them.
  callbacks->update_all();

  code->invalidate_callsite_cache();
  code->invalidate_call_graph();
#ifdef FACTOR_DEBUG
  code->verify_all_blocks_set();
#endif

  if (event)
    event->ended_phase(PHASE_DATA_COMPACTION);
}

void factor_vm::collect_compact(cell requested_size) {
  collect_mark_impl();

  tenured_space* ten = data->tenured;
  cell tsz = ten->size;
  cell live_bytes = 0;
  bool dummy_gap = false;
  ten->state.marked_stats(0, live_bytes, dummy_gap, ten->high_water_words());

  cell hwm = data->high_water_mark();
  cell required_free =
      requested_size > 0 ? (requested_size + hwm + data_alignment) : (hwm + 1);
  bool need_grow = (tsz < live_bytes) || (tsz - live_bytes < required_free);

  cell headroom = 2 * hwm + (cell)32 * 1024 * 1024;
  cell half_sz = align(tsz / 2, deck_size);
  bool need_shrink = !need_grow && requested_size == 0 &&
                     tsz >= (cell)256 * 1024 * 1024 && live_bytes < tsz / 3 &&
                     half_sz >= headroom && live_bytes <= half_sz - headroom;

  if (need_grow || need_shrink) {
    // Check whether code heap is already contiguously packed with no dead blocks
    // (required by save_image/allot_code_block when requested_size == 0).
    cell code_live_bytes = 0;
    code->allocator->state.marked_stats(0, code_live_bytes, dummy_gap,
                                        code->allocator->high_water_words());
    bool code_already_compact =
        (code_live_bytes == code->allocator->occupied_space()) &&
        (code->allocator->high_water ==
         code->allocator->start + code_live_bytes);

    if (requested_size > 0 || code_already_compact) {
      // Skip tenured compaction completely: sweep dead code blocks first so
      // collect_resize_data_heap does not copy dead code literals, then resize.
      if (!code_already_compact)
        collect_code_sweep_impl();
      if (need_grow) {
        set_current_gc_op(COLLECT_GROWING_DATA_HEAP_OP);
        collect_growing_data_heap(requested_size);
      } else {
        collect_resize_data_heap(data->resize(&nursery, half_sz));
      }
      return;
    }
  }

  collect_compact_impl();

  // Compaction did not free up enough memory. Grow the data heap.
  if (data->high_fragmentation_p() ||
      (requested_size > 0 && !data->tenured->can_allot_p(required_free))) {
    set_current_gc_op(COLLECT_GROWING_DATA_HEAP_OP);
    collect_growing_data_heap(requested_size);
  } else {
    // Shrink oversized tenured space with strong hysteresis:
    // only shrink when size >= 256MB, occupied < size/3, and half fits with >= 2*hwm + 32MB headroom.
    ten = data->tenured;
    tsz = ten->size;
    cell occ = ten->occupied_space();
    headroom = 2 * data->high_water_mark() + (cell)32 * 1024 * 1024;
    half_sz = align(tsz / 2, deck_size);
    if (tsz >= (cell)256 * 1024 * 1024 && occ < tsz / 3 &&
        half_sz >= headroom && occ <= half_sz - headroom) {
      collect_resize_data_heap(data->resize(&nursery, half_sz));
    }
  }

  // Always flush the compacted code heap, including after the grow path whose
  // resize pass only flushes blocks with updated literal/card/deck operands.
  factor::flush_icache(code->allocator->start,
                       code->allocator->occupied_space());
}

struct grow_heap_copier : no_fixup {
  tenured_space* new_tenured;
  const cell new_start;
  const cell new_size;
  cell bump_here;
  cell next_card_boundary;

  explicit grow_heap_copier(tenured_space* new_tenured)
      : new_tenured(new_tenured),
        new_start(new_tenured->start),
        new_size(new_tenured->size),
        bump_here(new_tenured->start),
        next_card_boundary(new_tenured->start) {}

  FACTOR_NOINLINE object* copy_object(object* obj) {
    cell hdr = obj->header;
    if (hdr & 2) {
      do {
        obj = (object*)UNTAG(hdr);
        hdr = obj->header;
      } while (hdr & 2);
      if (((cell)obj - new_start) < new_size)
        return obj;
    }

    cell size = object_size_no_fixup(obj, (hdr >> 2) & TAG_MASK);
    cell dest = bump_here;
    FACTOR_ASSERT(dest + size <= new_tenured->end);
    bump_here = dest + size;

    object* newpointer = (object*)dest;
    copy_aligned_object(newpointer, obj, size);
    obj->forward_to(newpointer);
    if (FACTOR_UNLIKELY(dest >= next_card_boundary)) {
      new_tenured->starts.set_object_start_offset(dest);
      next_card_boundary = (dest & ~addr_card_mask) + card_size;
    }
    return newpointer;
  }

  FACTOR_ALWAYS_INLINE object* fixup_data(object* obj) {
    if (FACTOR_LIKELY(((cell)obj - new_start) < new_size))
      return obj;
    return copy_object(obj);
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
  new_tenured->starts_valid = true;

  slot_visitor<grow_heap_copier> visitor(this, grow_heap_copier(new_tenured));

  visitor.visit_all_roots();

  // Single pass over live code blocks: copy header slots & embedded literals,
  // and patch RT_CARDS_OFFSET / RT_DECKS_OFFSET to the new data heap.
  std::vector<std::pair<cell, cell>> dirty_ranges;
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
      dirty_ranges.emplace_back(b_start, b_start + size);
    }
  };
  each_code_block(update_code_block);
  flush_icache_ranges(dirty_ranges);

  // Linear Cheney scan over the bump-copied objects in new_tenured.
  struct bump_cursor {
    cell& here;
  } cursor{visitor.fixup.bump_here};
  visitor.cheneys_algorithm(&cursor, new_tenured->start);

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
