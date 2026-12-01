#include "master.hpp"

namespace factor {

struct full_collection_copier : no_fixup {
  static const bool visits_code_blocks = true;

  tenured_space* tenured;
  code_heap* code;
  std::vector<cell> *mark_stack;

  full_collection_copier(tenured_space* tenured,
                         code_heap* code,
                         std::vector<cell> *mark_stack)
      : tenured(tenured), code(code), mark_stack(mark_stack) { }

  object* fixup_data(object* obj) {
    if (tenured->contains_p(obj)) {
      if (!tenured->state.marked_p((cell)obj)) {
        tenured->state.set_marked_p((cell)obj, obj->size());
        if (!obj->leaf_p())
          mark_stack->push_back((cell)obj);
      }
      return obj;
    }

    // Is there another forwarding pointer?
    if (obj->forwarding_pointer_p()) {
      do {
        obj = obj->forwarding_pointer();
      } while (obj->forwarding_pointer_p());

      if (tenured->contains_p(obj)) {
        if (!tenured->state.marked_p((cell)obj)) {
          tenured->state.set_marked_p((cell)obj, obj->size());
          if (!obj->leaf_p())
            mark_stack->push_back((cell)obj);
        }
        return obj;
      }
    }

    cell size = obj->size();
    object* newpointer = tenured->allot(size);
    if (!newpointer)
      throw must_start_gc_again();
    memcpy(newpointer, obj, size);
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

  code->allocator->state.clear_mark_bits();
  data->tenured->state.clear_mark_bits();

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
  collect_data_sweep_impl();

  if (data->low_memory_p()) {
    // Full GC did not free up enough memory. Sweep code heap, then grow.
    collect_code_sweep_impl();
    set_current_gc_op(COLLECT_GROWING_DATA_HEAP_OP);
    collect_growing_data_heap(0);
    return;
  } else if (data->high_fragmentation_p()) {
    // Enough free memory, but it is not contiguous. Compaction rebuilds
    // the code free list and block_starts bitmap, so skip code->sweep().
    set_current_gc_op(COLLECT_COMPACT_OP);
    collect_compact_impl();
    factor::flush_icache(code->allocator->start,
                         code->allocator->occupied_space());
    return;
  }

  collect_code_sweep_impl();
}

}
