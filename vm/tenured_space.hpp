namespace factor {

struct tenured_space : free_list_allocator<object> {
  object_start_map starts;
  bool starts_valid;

  tenured_space(cell size, cell start, bool lazy_starts = false)
      : free_list_allocator<object>(size, start),
        starts(size, start, !lazy_starts),
        starts_valid(!lazy_starts) {}

  cell ensure_starts_valid(bool measure = false) {
    if (starts_valid)
      return 0;
    uint64_t t0 = measure ? nano_count() : 0;
    starts.clear_object_start_offsets();
    cell next_card_boundary = this->start;
    auto recorder = [&](object* obj, cell) {
      cell addr = (cell)obj;
      if (FACTOR_UNLIKELY(addr >= next_card_boundary)) {
        starts.set_object_start_offset(addr);
        next_card_boundary = (addr & ~addr_card_mask) + card_size;
      }
    };
    iterate(recorder, no_fixup());
    starts_valid = true;
    return measure ? (cell)(nano_count() - t0) : 0;
  }

  inline object* allot_aligned(cell aligned_size) {
    object* obj = free_list_allocator<object>::allot_aligned(aligned_size);
    if (FACTOR_LIKELY(obj != NULL)) {
      if (starts_valid)
        starts.record_object_start_offset(obj);
      return obj;
    }
    return NULL;
  }

  object* allot(cell dsize) {
    object* obj = free_list_allocator<object>::allot(dsize);
    if (obj) {
      if (starts_valid)
        starts.record_object_start_offset(obj);
      return obj;
    }
    return NULL;
  }

  cell next_allocated_object_after(cell scan) {
    while (scan != this->end && ((object*)scan)->free_p()) {
      free_heap_block* free_block = (free_heap_block*)scan;
      scan = (cell)free_block + free_block->size();
    }
    return scan == this->end ? 0 : scan;
  }

  cell first_object() {
    return next_allocated_object_after(this->start);
  }

  cell next_object_after(cell scan) {
    cell data_size = ((object*)scan)->size();
    return next_allocated_object_after(scan + data_size);
  }

  void sweep() {
    cell hw_words = this->high_water_words();
    if (starts_valid && hw_words >= gc_par_min_words) {
      gc_worker_pool& pool = gc_worker_pool::instance();
      if (auto guard = pool.try_acquire()) {
        cell chunk = hw_words / gc_par_workers;
        for (int w = 0; w < gc_par_workers; w++) {
          cell st = (cell)w * chunk;
          cell en = (w == gc_par_workers - 1) ? hw_words : st + chunk;
          pool.jobs[w + 1] = {&starts, &this->state, st, en, 0};
        }
        pool.dispatch(object_start_map::sweep_job);
        free_list_allocator<object>::sweep();
        pool.wait();
        return;
      }
    }
    free_list_allocator<object>::sweep();
    if (starts_valid)
      starts.update_for_sweep(&this->state, hw_words);
  }
};

}
