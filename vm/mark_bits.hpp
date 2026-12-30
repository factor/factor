namespace factor {

const int mark_bits_granularity = sizeof(cell) * 8;
const int mark_bits_mask = sizeof(cell) * 8 - 1;

struct mark_bits {
  cell size;
  cell start;
  cell bits_size;
  cell* marked;
  cell* forwarding;

  void clear_mark_bits(cell max_words = ~(cell)0) {
    cell limit = max_words < bits_size ? max_words : bits_size;
    if (limit > 0)
      memset(marked, 0, limit * sizeof(cell));
  }

  mark_bits(cell size, cell start)
      : size(size),
        start(start),
        bits_size(size / data_alignment / mark_bits_granularity),
        marked((cell*)calloc(bits_size, sizeof(cell))),
        forwarding(NULL) {
    if (!marked)
      fatal_error("Out of memory in mark_bits", bits_size * sizeof(cell));
  }

  void free_forwarding() {
    free(forwarding);
    forwarding = NULL;
  }

  ~mark_bits() {
    free(marked);
    marked = NULL;
    free(forwarding);
    forwarding = NULL;
  }

  mark_bits(const mark_bits&) = delete;
  mark_bits& operator=(const mark_bits&) = delete;

  cell block_line(cell address) {
    FACTOR_ASSERT(address >= start && address <= start + size);
    return (address - start) / data_alignment;
  }

  cell line_block(cell line) {
    return line * data_alignment + start;
  }

  std::pair<cell, cell> bitmap_deref(const cell address) {
    cell line_number = block_line(address);
    cell word_index = (line_number / mark_bits_granularity);
    cell word_shift = (line_number & mark_bits_mask);
    return std::make_pair(word_index, word_shift);
  }

  bool bitmap_elt(cell* bits, const cell address) {
    std::pair<cell, cell> position = bitmap_deref(address);
    return (bits[position.first] & ((cell)1 << position.second)) != 0;
  }

  void set_bitmap_range(cell* bits, const cell address, const cell data_size) {
    std::pair<cell, cell> bitmap_start = bitmap_deref(address);
    std::pair<cell, cell> end = bitmap_deref(address + data_size);

    cell start_mask = ((cell)1 << bitmap_start.second) - 1;
    cell end_mask = ((cell)1 << end.second) - 1;

    if (bitmap_start.first == end.first)
      bits[bitmap_start.first] |= start_mask ^ end_mask;
    else {
      FACTOR_ASSERT(bitmap_start.first < bits_size);
      bits[bitmap_start.first] |= ~start_mask;

      if (end.first > bitmap_start.first + 1)
        memset(&bits[bitmap_start.first + 1], 0xff,
               (end.first - bitmap_start.first - 1) * sizeof(cell));

      if (end_mask != 0) {
        FACTOR_ASSERT(end.first < bits_size);
        bits[end.first] |= end_mask;
      }
    }
  }

  bool marked_p(const cell address) {
    FACTOR_ASSERT((address & (data_alignment - 1)) == 0);
    return bitmap_elt(marked, address);
  }

  // Test and set the single start bit for an object; returns true if newly marked.
  inline bool test_and_set_start_bit(const cell address) {
    FACTOR_ASSERT((address & (data_alignment - 1)) == 0);
    cell line = block_line(address);
    cell word_index = line / mark_bits_granularity;
    cell mask = (cell)1 << (line & mark_bits_mask);
    cell word = marked[word_index];
    if (word & mask)
      return false;
    marked[word_index] = word | mask;
    return true;
  }

  static inline cell atomic_load_word(const cell* ptr) {
#if defined(_MSC_VER)
#ifdef FACTOR_64
    return (cell)__iso_volatile_load64((const volatile __int64*)ptr);
#else
    return (cell)__iso_volatile_load32((const volatile __int32*)ptr);
#endif
#else
    return __atomic_load_n(ptr, __ATOMIC_RELAXED);
#endif
  }

  static inline cell atomic_fetch_or_word(cell* ptr, cell mask) {
#if defined(_MSC_VER)
#ifdef FACTOR_64
    return (cell)_InterlockedOr64((volatile __int64*)ptr, (__int64)mask);
#else
    return (cell)_InterlockedOr((volatile long*)ptr, (long)mask);
#endif
#else
    return __atomic_fetch_or(ptr, mask, __ATOMIC_RELAXED);
#endif
  }

  inline bool atomic_test_and_set_start_bit(const cell address) {
    FACTOR_ASSERT((address & (data_alignment - 1)) == 0);
    cell line = block_line(address);
    cell word_index = line / mark_bits_granularity;
    cell mask = (cell)1 << (line & mark_bits_mask);
    if (atomic_load_word(&marked[word_index]) & mask)
      return false;
    return (atomic_fetch_or_word(&marked[word_index], mask) & mask) == 0;
  }

  inline void atomic_set_marked_p(const cell address, const cell dsize) {
    FACTOR_ASSERT((address & (data_alignment - 1)) == 0);
    cell start_line = block_line(address);
    cell nlines = dsize / data_alignment;
    cell word_idx = start_line / mark_bits_granularity;
    cell bit_off = start_line & mark_bits_mask;
    if (FACTOR_LIKELY(bit_off + nlines <= mark_bits_granularity)) {
      cell mask = (nlines == mark_bits_granularity)
                      ? ~(cell)0
                      : (((cell)1 << nlines) - 1) << bit_off;
      atomic_fetch_or_word(&marked[word_idx], mask);
      return;
    }
    cell end_line = start_line + nlines;
    cell end_word = end_line / mark_bits_granularity;
    cell end_bit = end_line & mark_bits_mask;
    cell start_mask = ((cell)1 << bit_off) - 1;
    cell end_mask = ((cell)1 << end_bit) - 1;
    atomic_fetch_or_word(&marked[word_idx], ~start_mask);
    if (end_word > word_idx + 1)
      memset(&marked[word_idx + 1], 0xff,
             (end_word - word_idx - 1) * sizeof(cell));
    if (end_mask != 0)
      atomic_fetch_or_word(&marked[end_word], end_mask);
  }

  inline void set_marked_p(const cell address, const cell dsize) {
    FACTOR_ASSERT((address & (data_alignment - 1)) == 0);
    cell start_line = block_line(address);
    cell nlines = dsize / data_alignment;
    cell word_idx = start_line / mark_bits_granularity;
    cell bit_off = start_line & mark_bits_mask;
    if (FACTOR_LIKELY(bit_off + nlines <= mark_bits_granularity)) {
      cell mask = (nlines == mark_bits_granularity)
                      ? ~(cell)0
                      : (((cell)1 << nlines) - 1) << bit_off;
      marked[word_idx] |= mask;
      return;
    }
    set_bitmap_range(marked, address, dsize);
  }

  // Compute live bytes and whether a contiguous unmarked gap strictly larger
  // than min_gap_bytes exists (single linear scan over marked[0..limit)).
  void marked_stats(cell min_gap_bytes, cell& live_bytes, bool& has_large_gap,
                    cell max_words = ~(cell)0) {
    const cell min_gap_lines = min_gap_bytes / data_alignment;
    const cell limit = max_words < bits_size ? max_words : bits_size;
    cell live_lines = 0;
    cell cur_zero_lines = 0;
    bool large_gap = false;

    for (cell i = 0; i < limit; i++) {
      cell w = marked[i];
      if (w == 0) {
        cur_zero_lines += mark_bits_granularity;
        if (cur_zero_lines > min_gap_lines)
          large_gap = true;
      } else if (w == ~(cell)0) {
        live_lines += mark_bits_granularity;
        cur_zero_lines = 0;
      } else {
        live_lines += popcount(w);
        if (!large_gap) {
          cell tz = rightmost_set_bit(w);
          if (cur_zero_lines + tz > min_gap_lines)
            large_gap = true;
          cur_zero_lines = (mark_bits_granularity - 1) - log2(w);
        }
      }
    }
    if (limit < bits_size)
      cur_zero_lines += (bits_size - limit) * mark_bits_granularity;
    if (cur_zero_lines > min_gap_lines)
      large_gap = true;

    live_bytes = live_lines * data_alignment;
    has_large_gap = large_gap;
  }

  static void fwd_sum_job(gc_par_job* j) {
    const cell* bits = static_cast<const cell*>(j->a);
    cell acc = 0;
    for (cell i = j->start; i < j->end; i++)
      acc += popcount(bits[i]);
    j->acc = acc;
  }

  static void fwd_write_job(gc_par_job* j) {
    const cell* bits = static_cast<const cell*>(j->a);
    cell* fw = static_cast<cell*>(j->b);
    cell acc = j->acc;
    for (cell i = j->start; i < j->end; i++) {
      fw[i] = acc;
      acc += popcount(bits[i]);
    }
  }

  // The eventual destination of a block after compaction is just the number
  // of marked blocks before it. Live blocks must be marked on entry.
  void compute_forwarding(cell max_words = ~(cell)0) {
    const cell limit = max_words < bits_size ? max_words : bits_size;
    if (!forwarding) {
      forwarding = (cell*)malloc(bits_size * sizeof(cell));
      if (!forwarding)
        fatal_error("Out of memory in mark_bits", bits_size * sizeof(cell));
    }
    if (limit >= gc_par_min_words) {
      gc_worker_pool& pool = gc_worker_pool::instance();
      if (auto guard = pool.try_acquire()) {
        cell chunk = limit / gc_par_threads;
        for (int t = 0; t < gc_par_threads; t++) {
          cell st = (cell)t * chunk;
          cell en = (t == gc_par_threads - 1) ? limit : st + chunk;
          pool.jobs[t] = {marked, forwarding, st, en, 0};
        }
        // Pass 1: parallel popcount sums
        pool.dispatch(fwd_sum_job);
        fwd_sum_job(&pool.jobs[0]);
        pool.wait();
        // Prefix sum of chunk totals
        cell running = 0;
        for (int t = 0; t < gc_par_threads; t++) {
          cell csum = pool.jobs[t].acc;
          pool.jobs[t].acc = running;
          running += csum;
        }
        // Pass 2: parallel forwarding table writes
        pool.dispatch(fwd_write_job);
        fwd_write_job(&pool.jobs[0]);
        pool.wait();
        return;
      }
    }
    cell accum = 0;
    for (cell index = 0; index < limit; index++) {
      forwarding[index] = accum;
      accum += popcount(marked[index]);
    }
  }

  // Fast path for data_alignment-aligned blocks (offset == 0).
  inline cell forward_block_aligned(const cell original) {
    FACTOR_ASSERT((original & (data_alignment - 1)) == 0);
    FACTOR_ASSERT(marked_p(original));
    cell line = block_line(original);
    cell word_idx = line / mark_bits_granularity;
    cell bit_off = line & mark_bits_mask;
    cell mask = ((cell)1 << bit_off) - 1;
    cell new_line_number =
        forwarding[word_idx] + popcount(marked[word_idx] & mask);
    cell new_block = line_block(new_line_number);
    FACTOR_ASSERT(new_block <= original);
    return new_block;
  }

  // We have the popcount for every mark_bits_granularity entries; look
  // up and compute the rest
  cell forward_block(const cell original) {
    FACTOR_ASSERT(marked_p(original));
    std::pair<cell, cell> position = bitmap_deref(original);
    cell offset = original & (data_alignment - 1);

    cell approx_popcount = forwarding[position.first];
    cell mask = ((cell)1 << position.second) - 1;

    cell new_line_number =
        approx_popcount + popcount(marked[position.first] & mask);
    cell new_block = line_block(new_line_number) + offset;
    FACTOR_ASSERT(new_block <= original);
    return new_block;
  }

  cell next_unmarked_block_after(const cell original) {
    std::pair<cell, cell> position = bitmap_deref(original);
    cell bit_index = position.second;

    for (cell index = position.first; index < bits_size; index++) {
      cell inverted = (~marked[index]) >> bit_index;
      if (inverted) {
        // Found an unmarked block on this page. Stop, it's hammer time
        cell clear_bit = rightmost_set_bit(inverted);
        return line_block(index * mark_bits_granularity + bit_index +
                          clear_bit);
      }
      // No unmarked blocks on this page. Keep looking
      bit_index = 0;
    }

    // No unmarked blocks were found
    return this->start + this->size;
  }

  cell next_marked_block_after(const cell original) {
    std::pair<cell, cell> position = bitmap_deref(original);
    cell bit_index = position.second;

    for (cell index = position.first; index < bits_size; index++) {
      cell mask = (marked[index] >> bit_index);
      if (mask) {
        // Found an marked block on this page. Stop, it's hammer time
        cell set_bit = rightmost_set_bit(mask);
        return line_block(index * mark_bits_granularity + bit_index + set_bit);
      }
      // No marked blocks on this page. Keep looking
      bit_index = 0;
    }

    // No marked blocks were found
    return this->start + this->size;
  }

  cell unmarked_block_size(cell original) {
    cell next_marked = next_marked_block_after(original);
    return next_marked - original;
  }
};

}
