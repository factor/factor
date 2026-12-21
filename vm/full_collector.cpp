#include "master.hpp"

namespace factor {

struct full_collection_copier : no_fixup {
  static const bool visits_code_blocks = true;
  static const bool deferred_range_mark = true;

  tenured_space* tenured;
  code_heap* code;
  std::vector<cell> *mark_stack;
  const cell tenured_start;
  const cell tenured_size;

  full_collection_copier(tenured_space* tenured,
                         code_heap* code,
                         std::vector<cell> *mark_stack)
      : tenured(tenured),
        code(code),
        mark_stack(mark_stack),
        tenured_start(tenured->start),
        tenured_size(tenured->size) {}

  // Boxed floats are always 16 bytes (one mark line) and contain no pointers.
  // Mark their single bit directly without pushing onto mark_stack or reading
  // the float's cache line.
  inline bool mark_tenured_float(object* obj) {
    static_assert(sizeof(boxed_float) == data_alignment,
                  "boxed_float must occupy exactly one mark line");
    if (((cell)obj - tenured_start) < tenured_size) {
      tenured->state.test_and_set_start_bit((cell)obj);
      return true;
    }
    return false;
  }

  inline object* fixup_data(object* obj) {
    if (((cell)obj - tenured_start) < tenured_size) {
      if (tenured->state.test_and_set_start_bit((cell)obj))
        mark_stack->push_back((cell)obj);
      return obj;
    }

    // Is there another forwarding pointer?
    if (obj->forwarding_pointer_p()) {
      do {
        obj = obj->forwarding_pointer();
      } while (obj->forwarding_pointer_p());

      if (((cell)obj - tenured_start) < tenured_size) {
        if (tenured->state.test_and_set_start_bit((cell)obj))
          mark_stack->push_back((cell)obj);
        return obj;
      }
    }

    cell size = obj->size();
    object* newpointer = tenured->allot(size);
    if (!newpointer)
      throw must_start_gc_again();
    copy_aligned_object(newpointer, obj, size);
    obj->forward_to(newpointer);

    tenured->state.set_marked_p((cell)newpointer, size);
    if (!newpointer->leaf_p())
      mark_stack->push_back((cell)newpointer);
    return newpointer;
  }

  code_block* fixup_code(code_block* compiled) {
    if (!code->allocator->state.marked_p((cell)compiled)) {
      code->allocator->state.set_marked_p((cell)compiled, compiled->size());
      mark_stack->push_back((cell)compiled + 1);
    }
    return compiled;
  }
};

void factor_vm::collect_mark_impl() {
  gc_event* event = current_gc->event;
  if (event)
    event->reset_timer();

  slot_visitor<full_collection_copier>
      visitor(this, full_collection_copier(data->tenured, code, &mark_stack));

  mark_stack.clear();

  code->allocator->state.clear_mark_bits(code->allocator->high_water_words());
  data->tenured->state.clear_mark_bits(data->tenured->high_water_words());

  visitor.visit_all_roots();
  visitor.visit_context_code_blocks();
  visitor.visit_uninitialized_code_blocks();

  visitor.visit_mark_stack(&mark_stack);

  data->reset_tenured();
  data->reset_aging();
  data->reset_nursery();
  code->clear_remembered_set();

  if (event)
    event->ended_phase(PHASE_MARKING);
}

void factor_vm::collect_data_sweep_impl() {
  gc_event* event = current_gc->event;
  if (event)
    event->reset_timer();
  data->tenured->sweep();
  if (event)
    event->ended_phase(PHASE_DATA_SWEEP);
}

void factor_vm::collect_code_sweep_impl() {
  gc_event* event = current_gc->event;
  // After a sweep, invalidate any code heap roots which are not
  // marked, so that if a block makes a tail call to a generic word,
  // and the PIC compiler triggers a GC, and the caller block gets GCd
  // as a result, the PIC code won't try to overwrite the call site
  mark_bits* state = &code->allocator->state;
  for (code_root* root : code_roots) {
    cell block = root->value & ~(data_alignment - 1);
    if (root->valid && !state->marked_p(block))
      root->valid = false;
  }

  if (event)
    event->reset_timer();
  code->sweep();
  if (event)
    event->ended_phase(PHASE_CODE_SWEEP);
}

void factor_vm::collect_full() {
  collect_mark_impl();

  cell live_bytes = 0;
  bool has_large_gap = false;
  data->tenured->state.marked_stats(data->high_water_mark(), live_bytes,
                                    has_large_gap,
                                    data->tenured->high_water_words());
  cell free_bytes = data->tenured->size - live_bytes;
  bool low_memory = free_bytes <= data->high_water_mark() ||
                    free_bytes < data->tenured->size / 4;

  if (low_memory) {
    // Full GC did not free up enough memory. Sweep code heap, then grow
    // (skipping data sweep since collect_growing_data_heap replaces tenured).
    collect_code_sweep_impl();
    set_current_gc_op(COLLECT_GROWING_DATA_HEAP_OP);
    collect_growing_data_heap(0);
    return;
  } else if (!has_large_gap) {
    // Enough free memory, but it is not contiguous. Compaction rebuilds
    // both data and code free lists, so skip both sweeps.
    set_current_gc_op(COLLECT_COMPACT_OP);
    collect_compact_impl();
    factor::flush_icache(code->allocator->start,
                         code->allocator->occupied_space());
    return;
  }

  collect_data_sweep_impl();
  collect_code_sweep_impl();
}

}
