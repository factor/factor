#include "master.hpp"

namespace factor {

gc_event::gc_event(gc_op op, factor_vm* parent)
    : op(op),
      data_heap_after{},
      code_heap_after{},
      cards_scanned(0),
      decks_scanned(0),
      code_blocks_scanned(0),
      start_time(0),
      total_time(0),
      times{0},
      temp_time(0),
      root_scan_time(0),
      cheney_copy_time(0),
      starts_init_time(0),
      interrupted_time(0) {
  data_heap_before = parent->data_room();
  code_heap_before = parent->code->allocator->as_allocator_room();
  start_time = nano_count();
}

void gc_event::reset_timer() { temp_time = nano_count(); }

void gc_event::ended_phase(gc_phase phase) {
  times[phase] += (cell)(nano_count() - temp_time);
}

void gc_event::ended_gc(factor_vm* parent) {
  data_heap_after = parent->data_room();
  code_heap_after = parent->code->allocator->as_allocator_room();
  total_time = (cell)(nano_count() - start_time);
}

gc_state::gc_state(gc_op op, factor_vm* parent) : op(op) {
  if (parent->gc_events) {
    event = new (event_storage) gc_event(op, parent);
  } else
    event = NULL;
}

gc_state::~gc_state() {
  if (event) {
    event->~gc_event();
    event = NULL;
  }
}

void factor_vm::start_gc_again() {
  if (current_gc->op == COLLECT_NURSERY_OP) {
    // Nursery collection can fail if aging does not have enough
    // free space to fit all live objects from nursery.
    current_gc->op = COLLECT_AGING_OP;
  } else if (current_gc->op == COLLECT_AGING_OP) {
    // Aging collection can fail if the aging semispace cannot fit
    // all the live objects from the other aging semispace and the
    // nursery.
    current_gc->op = COLLECT_TO_TENURED_OP;
  } else {
    // Nothing else should fail mid-collection due to insufficient
    // space in the target generation.
    critical_error("in start_gc_again, bad GC op", current_gc->op);
  }
}

void factor_vm::set_current_gc_op(gc_op op) {
  current_gc->op = op;
  if (gc_events)
    current_gc->event->op = op;
}

void factor_vm::gc(gc_op op, cell requested_size) {
  FACTOR_ASSERT(!gc_off);
  FACTOR_ASSERT(!current_gc);

  // Important invariant: tenured space must have enough contiguous free
  // space to fit the entire contents of the aging space and nursery. This is
  // because when doing a full collection, objects from younger generations
  // are promoted before any unreachable tenured objects are freed.
  FACTOR_ASSERT(!data->high_fragmentation_p());

  // Guard transitions can themselves overflow a nearly full native stack.
  // Only unlock the callstack guard pages when the live callstack is close to
  // the low border (within 64 KiB) or during compaction (which can invoke
  // native symbol lookup), avoiding 4 mprotect syscalls per ordinary nursery GC.
  static const cell gc_stack_headroom = 65536;
  bool need_unlock = false;
  if (ctx) {
    segment* seg = ctx->callstack_seg;
    need_unlock = (op == COLLECT_COMPACT_OP) ||
                  (ctx->callstack_top <= seg->start) ||
                  ((ctx->callstack_top - seg->start) < gc_stack_headroom);
    if (need_unlock)
      seg->set_border_locked(false);
  }
  gc_state state(op, this);
  current_gc = &state;
  atomic::store(&current_gc_p, true);

  // Keep trying to GC higher and higher generations until we don't run
  // out of space in the target generation.
  //
  // W^X discipline: ordinary nursery GCs rarely touch MAP_JIT (callbacks are
  // usually empty and points_to_nursery is usually empty), so collect_nursery
  // opens jit_writable_scope lazily only when it actually writes MAP_JIT.
  // Higher-generation collectors open jit_writable_scope up front.
  for (;;) {
    try {
      if (gc_events)
        current_gc->event->op = current_gc->op;

      if (ctx && !need_unlock &&
          (current_gc->op == COLLECT_FULL_OP ||
           current_gc->op == COLLECT_COMPACT_OP ||
           current_gc->op == COLLECT_GROWING_DATA_HEAP_OP)) {
        need_unlock = true;
        ctx->callstack_seg->set_border_locked(false);
      }

      switch (current_gc->op) {
        case COLLECT_NURSERY_OP:
          collect_nursery();
          break;
        case COLLECT_AGING_OP: {
          jit_writable_scope jit_writable;
          // We end up here if the above fails.
          collect_aging();
          if (data->high_fragmentation_p()) {
            // Change GC op so that if we fail again, we crash.
            if (ctx && !need_unlock) {
              need_unlock = true;
              ctx->callstack_seg->set_border_locked(false);
            }
            set_current_gc_op(COLLECT_FULL_OP);
            collect_full();
          }
          break;
        }
        case COLLECT_TO_TENURED_OP: {
          jit_writable_scope jit_writable;
          // We end up here if the above fails.
          collect_to_tenured();
          if (data->high_fragmentation_p()) {
            // Change GC op so that if we fail again, we crash.
            if (ctx && !need_unlock) {
              need_unlock = true;
              ctx->callstack_seg->set_border_locked(false);
            }
            set_current_gc_op(COLLECT_FULL_OP);
            collect_full();
          }
          break;
        }
        case COLLECT_FULL_OP: {
          jit_writable_scope jit_writable;
          collect_full();
          break;
        }
        case COLLECT_COMPACT_OP: {
          jit_writable_scope jit_writable;
          collect_compact(requested_size);
          break;
        }
        case COLLECT_GROWING_DATA_HEAP_OP: {
          jit_writable_scope jit_writable;
          collect_growing_data_heap(requested_size);
          break;
        }
        default:
          critical_error("in gc, bad GC op", current_gc->op);
          break;
      }

      break;
    }
    catch (const must_start_gc_again&) {
      // We come back here if the target generation is full.
      start_gc_again();
    }
  }

  if (gc_events) {
    current_gc->event->ended_gc(this);
    gc_events->push_back(*current_gc->event);
  }

  atomic::store(&current_gc_p, false);
  current_gc = NULL;

  // Check the invariant again, just in case.
  FACTOR_ASSERT(!data->high_fragmentation_p());

  // Relocking can fault before this call returns if a native frame occupies
  // the guard page. Collection and its bookkeeping must already be finished.
  if (need_unlock)
    ctx->callstack_seg->set_border_locked(true);
}

void factor_vm::primitive_minor_gc() {
  gc(COLLECT_NURSERY_OP, 0);
}

void factor_vm::primitive_full_gc() {
  gc(COLLECT_FULL_OP, 0);
}

void factor_vm::primitive_compact_gc() {
  gc(COLLECT_COMPACT_OP, 0);
}

void factor_vm::primitive_enable_gc_events() {
  if (gc_events)
    gc_events->clear();
  else
    gc_events = new std::vector<gc_event>();
}

// Allocates memory (byte_array_from_value, result.add)
// XXX: Remember that growable_array has a data_root already
void factor_vm::primitive_disable_gc_events() {
  if (gc_events) {
    growable_array result(this);

    std::vector<gc_event>* events = gc_events;
    this->gc_events = NULL;

    FACTOR_FOR_EACH(*events) {
      gc_event event = *iter;
      byte_array* obj = byte_array_from_value(&event);
      result.add(tag<byte_array>(obj));
    }

    result.trim();
    ctx->push(result.elements.value());

    delete events;
  } else
    ctx->push(false_object);
}

}
