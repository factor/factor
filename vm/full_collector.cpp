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

  FACTOR_NOINLINE object* copy_young_object(object* obj) {
    cell hdr = obj->header;
    if (hdr & 2) {
      do {
        obj = (object*)UNTAG(hdr);
        hdr = obj->header;
      } while (hdr & 2);

      if (((cell)obj - tenured_start) < tenured_size) {
        if (tenured->state.test_and_set_start_bit((cell)obj))
          mark_stack->push_back((cell)obj);
        return obj;
      }
    }

    cell obj_type = (hdr >> 2) & TAG_MASK;
    cell size = object_size_no_fixup(obj, obj_type);
    object* newpointer = tenured->allot_aligned(size);
    if (FACTOR_UNLIKELY(!newpointer))
      throw must_start_gc_again();
    copy_aligned_object(newpointer, obj, size);
    obj->forward_to(newpointer);

    tenured->state.set_marked_p((cell)newpointer, size);
    bool is_leaf = (obj_type == FLOAT_TYPE || obj_type == BIGNUM_TYPE ||
                    obj_type == BYTE_ARRAY_TYPE ||
                    (obj_type == STRING_TYPE &&
                     newpointer->slots()[2] == false_object &&
                     immediate_p(newpointer->slots()[3])));
    if (!is_leaf)
      mark_stack->push_back((cell)newpointer);
    return newpointer;
  }

  FACTOR_ALWAYS_INLINE object* fixup_data(object* obj) {
    if (FACTOR_LIKELY(((cell)obj - tenured_start) < tenured_size)) {
      if (tenured->state.test_and_set_start_bit((cell)obj))
        mark_stack->push_back((cell)obj);
      return obj;
    }
    return copy_young_object(obj);
  }

  code_block* fixup_code(code_block* compiled) {
    if (code->allocator->state.test_and_set_start_bit((cell)compiled))
      mark_stack->push_back((cell)compiled + 1);
    return compiled;
  }
};

// Lock-free parallel full-GC marker over an all-tenured heap (zero young objects).
// Every heap and code pointer is read-only; workers only set bits in tenured and
// code mark bitmaps via relaxed atomic fetch-or (with a plain-load pre-check).
struct parallel_marker {
  static constexpr size_t chunk_size = 256;
  static constexpr size_t donate_threshold = 512;

  code_heap* code;
  mark_bits* tenured_state;
  mark_bits* code_state;
  cell t_start;
  cell t_size;
  cell* t_marked;
  bool has_uninit;

  std::mutex pool_mtx;
  std::condition_variable pool_cv;
  std::vector<std::vector<cell>> global_chunks;
  std::atomic<int> idle_count{0};
  int active_workers;
  bool all_done;

  std::vector<cell> initial_stacks[gc_par_threads];
  std::vector<callstack*> deferred_callstacks[gc_par_threads];

  parallel_marker(code_heap* code, mark_bits* tenured_state,
                  mark_bits* code_state)
      : code(code),
        tenured_state(tenured_state),
        code_state(code_state),
        t_start(tenured_state->start),
        t_size(tenured_state->size),
        t_marked(tenured_state->marked),
        has_uninit(!code->uninitialized_blocks.empty()),
        active_workers(gc_par_threads),
        all_done(false) {}

  inline void mark_data_slot(cell value, std::vector<cell>& local) {
    if (immediate_p(value))
      return;
    cell untagged = UNTAG(value);
    cell off = untagged - t_start;
    FACTOR_ASSERT(off < t_size);
    cell line = off / data_alignment;
    cell word_idx = line / mark_bits_granularity;
    cell bit_mask = (cell)1 << (line & mark_bits_mask);
    if ((mark_bits::atomic_load_word(&t_marked[word_idx]) & bit_mask) == 0) {
      cell prev = mark_bits::atomic_fetch_or_word(&t_marked[word_idx], bit_mask);
      if ((prev & bit_mask) == 0 && TAG(value) != FLOAT_TYPE)
        local.push_back(untagged);
    }
  }

  inline void mark_code_ptr(code_block* cb, std::vector<cell>& local) {
    if (code_state->atomic_test_and_set_start_bit((cell)cb))
      local.push_back((cell)cb | 1);
  }

  void run_worker(int tid) {
    std::vector<cell> local;
    local.swap(initial_stacks[tid]);
    if (local.capacity() < 2048)
      local.reserve(2048);
    std::vector<callstack*>& my_callstacks = deferred_callstacks[tid];

    static const size_t pf_cap = 16;
    static const size_t pf_mask = pf_cap - 1;
    cell pf_buf[pf_cap];
    size_t pf_head = 0;
    size_t pf_tail = 0;

    for (;;) {
      while (true) {
        if (FACTOR_UNLIKELY(local.size() >= donate_threshold &&
                            idle_count.load(std::memory_order_relaxed) > 0)) {
          std::vector<cell> chunk(local.end() - chunk_size, local.end());
          local.resize(local.size() - chunk_size);
          {
            std::lock_guard<std::mutex> lock(pool_mtx);
            global_chunks.push_back(std::move(chunk));
          }
          pool_cv.notify_one();
        }

        while ((pf_tail - pf_head) < pf_cap && !local.empty()) {
          cell p = local.back();
          local.pop_back();
#if defined(__GNUC__) || defined(__clang__)
          __builtin_prefetch((const void*)(p & ~(cell)1));
#endif
          pf_buf[pf_tail++ & pf_mask] = p;
        }
        if (pf_head == pf_tail)
          break;

        cell ptr = pf_buf[pf_head++ & pf_mask];
        if (ptr & 1) {
          code_block* compiled = (code_block*)(ptr - 1);
          cell csize = compiled->size();
          if (csize > data_alignment) {
            code_state->atomic_set_marked_p((cell)compiled + data_alignment,
                                            csize - data_alignment);
          }
          mark_data_slot(compiled->owner, local);
          mark_data_slot(compiled->parameters, local);
          cell rel_val = compiled->relocation;
          if (to_boolean(rel_val)) {
            cell rel_untagged = UNTAG(rel_val);
            FACTOR_ASSERT((rel_untagged - t_start) < t_size);
            if (tenured_state->atomic_test_and_set_start_bit(rel_untagged)) {
              cell rel_size = align(sizeof(byte_array) +
                                        array_capacity((byte_array*)rel_untagged),
                                    data_alignment);
              if (rel_size > data_alignment) {
                tenured_state->atomic_set_marked_p(
                    rel_untagged + data_alignment, rel_size - data_alignment);
              }
            }
          }
          if (!has_uninit || !code->uninitialized_p(compiled)) {
            if (to_boolean(rel_val)) {
              byte_array* rels = untag<byte_array>(rel_val);
              const relocation_entry* entries = rels->data<relocation_entry>();
              cell index = 0;
              cell length = untag_fixnum(rels->capacity) / sizeof(relocation_entry);
              for (cell i = 0; i < length; i++) {
                relocation_entry rel = entries[i];
                relocation_type rtype = rel.type();
                if (rtype == RT_LITERAL) {
                  instruction_operand op(rel, compiled, index);
                  mark_data_slot(op.load_value(op.pointer), local);
                } else if (rtype == RT_ENTRY_POINT ||
                           rtype == RT_ENTRY_POINT_PIC ||
                           rtype == RT_ENTRY_POINT_PIC_TAIL) {
                  instruction_operand op(rel, compiled, index);
                  mark_code_ptr(op.load_code_block(), local);
                }
                index += rel.number_of_parameters();
              }
            }
          }
        } else {
          object* obj = (object*)ptr;
          cell obj_type = obj->type();
          cell size, first_slot, slot_end;
          object_layout_no_fixup(obj, obj_type, size, first_slot, slot_end);

          if (size > data_alignment) {
            tenured_state->atomic_set_marked_p(ptr + data_alignment,
                                               size - data_alignment);
          }

          if (FACTOR_UNLIKELY(obj_type == CALLSTACK_TYPE)) {
            my_callstacks.push_back((callstack*)obj);
          } else {
            if (slot_end > first_slot) {
              cell* scan = (cell*)obj + first_slot;
              cell* scan_end = (cell*)obj + slot_end;
              for (; scan < scan_end; scan++)
                mark_data_slot(*scan, local);
            }
            if (obj_type == WORD_TYPE) {
              word* w = (word*)obj;
              if (w->entry_point)
                mark_code_ptr(w->code(), local);
            } else if (obj_type == QUOTATION_TYPE) {
              quotation* q = (quotation*)obj;
              if (q->entry_point)
                mark_code_ptr(q->code(), local);
            }
          }
        }
      }

      std::unique_lock<std::mutex> lock(pool_mtx);
      if (!global_chunks.empty()) {
        local = std::move(global_chunks.back());
        global_chunks.pop_back();
        continue;
      }
      active_workers--;
      if (active_workers == 0) {
        all_done = true;
        lock.unlock();
        pool_cv.notify_all();
        return;
      }
      idle_count.fetch_add(1, std::memory_order_relaxed);
      pool_cv.wait(lock, [&]() { return all_done || !global_chunks.empty(); });
      idle_count.fetch_sub(1, std::memory_order_relaxed);
      if (all_done)
        return;
      local = std::move(global_chunks.back());
      global_chunks.pop_back();
      active_workers++;
    }
  }

  static void worker_job(gc_par_job* j) {
    static_cast<parallel_marker*>(j->a)->run_worker((int)j->start);
  }
};

void factor_vm::collect_mark_impl() {
  gc_event* event = current_gc->event;
  if (event)
    event->reset_timer();

  // When tenured space is large enough to benefit from parallel marking, first
  // promote any live nursery/aging objects into tenured so the main marking
  // traversal is 100% read-only on the data & code heaps and can run lock-free
  // across gc_worker_pool threads.
  static constexpr cell par_mark_min_tenured = (cell)4 * 1024 * 1024;
  if (data->tenured->occupied_space() >= par_mark_min_tenured) {
    gc_worker_pool& pool = gc_worker_pool::instance();
    if (auto guard = pool.try_acquire()) {
      if (data->nursery->occupied_space() > 0 ||
          data->aging->occupied_space() > 0) {
        mark_stack.clear();
        slot_visitor<from_tenured_refs_copier> promo(
            this, from_tenured_refs_copier(data->tenured, &mark_stack));
        promo.visit_all_roots();
        promo.visit_cards(data->tenured, card_points_to_aging, 0xff);
        promo.visit_code_heap_roots(&code->points_to_aging);
        promo.visit_mark_stack(&mark_stack);
        data->reset_nursery();
        data->reset_aging();
        code->clear_remembered_set();
      }

      mark_stack.clear();
      code->allocator->state.clear_mark_bits(code->allocator->high_water_words());
      data->tenured->state.clear_mark_bits(data->tenured->high_water_words());

      slot_visitor<full_collection_copier> visitor(
          this, full_collection_copier(data->tenured, code, &mark_stack));
      visitor.visit_all_roots();
      visitor.visit_context_code_blocks();
      visitor.visit_uninitialized_code_blocks();

      // Seed enough work on the main thread before waking workers so all
      // threads start with balanced stacks.
      parallel_marker marker(code, &data->tenured->state,
                             &code->allocator->state);
      cell seed_target = (cell)gc_par_threads * 64;
      while (!mark_stack.empty() && mark_stack.size() < seed_target) {
        cell ptr = mark_stack.back();
        mark_stack.pop_back();
        if (ptr & 1) {
          code_block* compiled = (code_block*)(ptr - 1);
          cell csize = compiled->size();
          if (csize > data_alignment) {
            code->allocator->state.set_marked_p((cell)compiled + data_alignment,
                                                csize - data_alignment);
          }
          visitor.visit_handle(&compiled->owner);
          visitor.visit_handle(&compiled->parameters);
          cell rel_val = compiled->relocation;
          if (to_boolean(rel_val)) {
            cell rel_untagged = UNTAG(rel_val);
            if (data->tenured->state.test_and_set_start_bit(rel_untagged)) {
              cell rel_size = align(sizeof(byte_array) +
                                        array_capacity((byte_array*)rel_untagged),
                                    data_alignment);
              if (rel_size > data_alignment) {
                data->tenured->state.set_marked_p(
                    rel_untagged + data_alignment, rel_size - data_alignment);
              }
            }
          }
          if (!marker.has_uninit || !code->uninitialized_p(compiled)) {
            auto visit_op = [&](instruction_operand op) {
              relocation_type rtype = op.rel.type();
              if (rtype == RT_LITERAL) {
                cell val = op.load_value(op.pointer);
                if (!immediate_p(val))
                  visitor.visit_pointer(val);
              } else if (rtype == RT_ENTRY_POINT ||
                         rtype == RT_ENTRY_POINT_PIC ||
                         rtype == RT_ENTRY_POINT_PIC_TAIL) {
                visitor.fixup.fixup_code(op.load_code_block());
              }
            };
            compiled->each_instruction_operand(visit_op);
          }
        } else {
          object* obj = (object*)ptr;
          cell obj_type = obj->type();
          cell size, first_slot, slot_end;
          object_layout_no_fixup(obj, obj_type, size, first_slot, slot_end);
          if (size > data_alignment) {
            data->tenured->state.set_marked_p(ptr + data_alignment,
                                              size - data_alignment);
          }
          if (obj_type == CALLSTACK_TYPE) {
            callstack* stack = (callstack*)obj;
            visitor.visit_callstack_object(stack);
            call_frame_code_block_visitor<full_collection_copier> cfv(visitor.fixup);
            iterate_callstack_object(stack, cfv, visitor.fixup);
          } else {
            if (slot_end > first_slot) {
              cell* base = (cell*)obj;
              visitor.visit_object_array(base + first_slot, base + slot_end);
            }
            if (obj_type == WORD_TYPE) {
              word* w = (word*)obj;
              if (w->entry_point)
                visitor.fixup.fixup_code(w->code());
            } else if (obj_type == QUOTATION_TYPE) {
              quotation* q = (quotation*)obj;
              if (q->entry_point)
                visitor.fixup.fixup_code(q->code());
            }
          }
        }
      }

      if (!mark_stack.empty()) {
        // Round-robin distribute seeded items across worker stacks.
        for (int t = 0; t < gc_par_threads; t++)
          marker.initial_stacks[t].reserve(mark_stack.size() / gc_par_threads + 64);
        for (size_t i = 0; i < mark_stack.size(); i++)
          marker.initial_stacks[i % gc_par_threads].push_back(mark_stack[i]);
        mark_stack.clear();

        for (int t = 0; t < gc_par_threads; t++)
          pool.jobs[t] = {&marker, NULL, (cell)t, 0, 0};
        pool.dispatch(parallel_marker::worker_job);
        marker.run_worker(0);
        pool.wait();

        // Visit any deferred callstacks on the main thread (uses data_roots).
        for (int t = 0; t < gc_par_threads; t++) {
          for (callstack* stack : marker.deferred_callstacks[t]) {
            visitor.visit_callstack_object(stack);
            call_frame_code_block_visitor<full_collection_copier> cfv(visitor.fixup);
            iterate_callstack_object(stack, cfv, visitor.fixup);
          }
        }
        if (!mark_stack.empty())
          visitor.visit_mark_stack(&mark_stack);
      }

      data->reset_tenured();
      data->reset_aging();
      data->reset_nursery();
      code->clear_remembered_set();

      if (event)
        event->ended_phase(PHASE_MARKING);
      return;
    }
  }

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
