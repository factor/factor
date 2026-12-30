namespace factor {

static const cell free_list_count = 32;
static const cell allocation_page_size = 1024;
static const cell small_block_max_size = free_list_count * data_alignment;
static const cell tlsf_fl_min = 9; // log2(512); all large blocks are > 512
static const cell tlsf_sl_bits = 5;
static const cell tlsf_sl_count = (cell)1 << tlsf_sl_bits;
#ifdef FACTOR_64
static const cell tlsf_fl_count = 40; // covers up to 2^48 (256 TiB)
#else
static const cell tlsf_fl_count = 23; // covers up to 2^31 (2 GiB)
#endif

struct free_heap_block {
  cell header;

  bool free_p() const { return (header & 1) == 1; }

  cell size() const {
    cell size = header & ~7;
    FACTOR_ASSERT(size > 0);
    return size;
  }

  void make_free(cell size) {
    FACTOR_ASSERT(size > 0);
    header = size | 1;
  }

  // Intrusive links stored in the free payload after `header`.
  // Small free blocks (>= 16B) use `small_next()` at offset sizeof(cell).
  // Large free blocks (>= 528B) use `large_prev()` at sizeof(cell) and
  // `large_next()` at 2*sizeof(cell).
  free_heap_block*& small_next() {
    return *(free_heap_block**)((cell)this + sizeof(cell));
  }
  free_heap_block*& large_prev() {
    return *(free_heap_block**)((cell)this + sizeof(cell));
  }
  free_heap_block*& large_next() {
    return *(free_heap_block**)((cell)this + 2 * sizeof(cell));
  }
};

struct allocator_room {
  cell size;
  cell occupied_space;
  cell total_free;
  cell contiguous_free;
  cell free_block_count;
};

template <typename Block> struct free_list_allocator {
  // Region of memory managed by this free list allocator.
  cell start;
  cell end;
  cell size;

  // Intrusive singly-linked lists for small blocks: bucket i holds size (i+1)*data_alignment.
  free_heap_block* small_blocks[free_list_count];
  uint32_t small_non_empty_mask;

  // TLSF intrusive doubly-linked lists for large blocks (> small_block_max_size).
  cell fl_bitmap;
  uint32_t sl_bitmap[tlsf_fl_count];
  free_heap_block* large_blocks[tlsf_fl_count][tlsf_sl_count];

  cell free_block_count;
  cell free_space;
  cell high_water;

  mark_bits state;

  inline cell high_water_words() const {
    if (high_water <= start)
      return 0;
    cell lines = (high_water - start + data_alignment - 1) / data_alignment;
    cell words = (lines + mark_bits_granularity - 1) / mark_bits_granularity;
    return words < state.bits_size ? words : state.bits_size;
  }

  // Initializing & freeing
  free_list_allocator(cell size, cell start);
  void initial_free_list(cell occupied);
  void clear_free_list();
  void add_to_free_list(free_heap_block* block);
  void free(Block* block);

  // TLSF helpers
  static void tlsf_mapping(cell block_size, cell& fl, cell& sl) {
    FACTOR_ASSERT(block_size > small_block_max_size);
    cell fl_raw = log2(block_size);
    fl = fl_raw - tlsf_fl_min;
    FACTOR_ASSERT(fl < tlsf_fl_count);
    sl = (block_size >> (fl_raw - tlsf_sl_bits)) & (tlsf_sl_count - 1);
  }

  void unlink_large_block(free_heap_block* block, cell fl, cell sl) {
    free_heap_block* prev = block->large_prev();
    free_heap_block* next = block->large_next();
    if (prev)
      prev->large_next() = next;
    else {
      large_blocks[fl][sl] = next;
      if (!next) {
        sl_bitmap[fl] &= ~((uint32_t)1 << sl);
        if (sl_bitmap[fl] == 0)
          fl_bitmap &= ~((cell)1 << fl);
      }
    }
    if (next)
      next->large_prev() = prev;
  }

  free_heap_block* find_large_block(cell requested_size);

  // Allocating
  free_heap_block* find_free_block(cell requested_size);
  free_heap_block* split_free_block(free_heap_block* block, cell requested_size);
  Block* allot_aligned(cell aligned_size);
  Block* allot(cell requested_size);

  // Data
  bool contains_p(Block* block);
  bool can_allot_p(cell requested_size);
  cell occupied_space();
  cell largest_free_block();
  bool has_block_greater_than(cell min_size);
  allocator_room as_allocator_room();

  // Iteration
  void sweep();
  template <typename Iterator> void sweep(Iterator& iter);
  template <typename Iterator, typename Fixup>
  void compact(Iterator& iter, Fixup fixup, const Block** finger);
  template <typename Iterator, typename Fixup>
  void iterate(Iterator& iter, Fixup fixup);
};

template <typename Block>
void free_list_allocator<Block>::clear_free_list() {
  memset(small_blocks, 0, sizeof(small_blocks));
  small_non_empty_mask = 0;
  cell fm = fl_bitmap;
  while (fm != 0) {
    cell fl = rightmost_set_bit(fm);
    fm &= fm - 1;
    uint32_t sm = sl_bitmap[fl];
    while (sm != 0) {
      cell sl = rightmost_set_bit((cell)sm);
      sm &= sm - 1;
      large_blocks[fl][sl] = NULL;
    }
    sl_bitmap[fl] = 0;
  }
  fl_bitmap = 0;
  free_block_count = 0;
  free_space = 0;
}

template <typename Block>
void free_list_allocator<Block>::add_to_free_list(free_heap_block* block) {
  cell block_size = block->size();

  free_block_count++;
  free_space += block_size;

  if (block_size <= small_block_max_size) {
    cell bucket = (block_size / data_alignment) - 1;
    block->small_next() = small_blocks[bucket];
    small_blocks[bucket] = block;
    small_non_empty_mask |= (uint32_t)1 << bucket;
  } else {
    cell fl, sl;
    tlsf_mapping(block_size, fl, sl);
    free_heap_block* head = large_blocks[fl][sl];
    block->large_prev() = NULL;
    block->large_next() = head;
    if (head)
      head->large_prev() = block;
    large_blocks[fl][sl] = block;
    sl_bitmap[fl] |= (uint32_t)1 << sl;
    fl_bitmap |= (cell)1 << fl;
  }
}

template <typename Block>
void free_list_allocator<Block>::initial_free_list(cell occupied) {
  clear_free_list();
  high_water = start + occupied;
  if (occupied != end - start) {
    free_heap_block* last_block = (free_heap_block*)(start + occupied);
    last_block->make_free(end - (cell)last_block);
    add_to_free_list(last_block);
  }
}

template <typename Block>
free_list_allocator<Block>::free_list_allocator(cell size, cell start)
    : start(start),
      end(start + size),
      size(size),
      fl_bitmap(0),
      high_water(start),
      state(size, start) {
  memset(sl_bitmap, 0, sizeof(sl_bitmap));
  memset(large_blocks, 0, sizeof(large_blocks));
  initial_free_list(0);
}

template <typename Block>
bool free_list_allocator<Block>::contains_p(Block* block) {
  return ((cell)block - start) < size;
}

template <typename Block>
bool free_list_allocator<Block>::can_allot_p(cell requested_size) {
  return largest_free_block() >= std::max(requested_size, allocation_page_size);
}

template <typename Block>
free_heap_block* free_list_allocator<Block>::split_free_block(
    free_heap_block* block,
    cell requested_size) {
  cell block_size = block->size();
  if (block_size != requested_size) {
    // split the block in two
    free_heap_block* split = (free_heap_block*)((cell)block + requested_size);
    split->make_free(block_size - requested_size);
    block->make_free(requested_size);
    add_to_free_list(split);
  }

  return block;
}

template <typename Block>
free_heap_block* free_list_allocator<Block>::find_large_block(cell requested_size) {
  if (fl_bitmap == 0 || requested_size > free_space)
    return NULL;

  cell search_size = requested_size > small_block_max_size
                         ? requested_size
                         : (small_block_max_size + data_alignment);
  if (log2(search_size) >= tlsf_fl_min + tlsf_fl_count)
    return NULL;
  cell fl, sl;
  tlsf_mapping(search_size, fl, sl);

  // 1. Check the exact (fl, sl) bucket first (bounded probe for tight fit).
  free_heap_block* exact_head = large_blocks[fl][sl];
  free_heap_block* exact_resume = NULL;
  if (exact_head) {
    free_heap_block* best = NULL;
    cell best_size = ~(cell)0;
    free_heap_block* cur = exact_head;
    for (int probes = 0; cur && probes < 8; probes++, cur = cur->large_next()) {
      cell s = cur->size();
      if (s >= requested_size && s < best_size) {
        best = cur;
        best_size = s;
        if (s == requested_size)
          break;
      }
    }
    if (best) {
      unlink_large_block(best, fl, sl);
      free_block_count--;
      free_space -= best_size;
      return best;
    }
    exact_resume = cur;
  }

  // 2. Round up to the next non-empty (fl, sl) bucket strictly above (fl, sl).
  // Every block in any higher bucket is guaranteed >= requested_size.
  uint32_t sl_mask = (sl + 1 < tlsf_sl_count)
                         ? (sl_bitmap[fl] & (~(uint32_t)0 << (sl + 1)))
                         : 0;
  cell target_fl = fl;
  cell target_sl = 0;
  if (sl_mask != 0) {
    target_sl = rightmost_set_bit((cell)sl_mask);
  } else {
    cell fl_mask = (fl + 1 < tlsf_fl_count)
                       ? (fl_bitmap & (~(cell)0 << (fl + 1)))
                       : 0;
    if (fl_mask == 0) {
      // No larger bucket exists: continue scanning the exact bucket past 8 entries.
      for (free_heap_block* cur = exact_resume; cur; cur = cur->large_next()) {
        cell s = cur->size();
        if (s >= requested_size) {
          unlink_large_block(cur, fl, sl);
          free_block_count--;
          free_space -= s;
          return cur;
        }
      }
      return NULL;
    }
    target_fl = rightmost_set_bit(fl_mask);
    target_sl = rightmost_set_bit((cell)sl_bitmap[target_fl]);
  }

  free_heap_block* block = large_blocks[target_fl][target_sl];
  FACTOR_ASSERT(block != NULL && block->size() >= requested_size);
  unlink_large_block(block, target_fl, target_sl);
  free_block_count--;
  free_space -= block->size();
  return block;
}

template <typename Block>
free_heap_block* free_list_allocator<Block>::find_free_block(cell requested_size) {
  // Check small free lists
  if (requested_size <= small_block_max_size) {
    cell bucket = (requested_size / data_alignment) - 1;
    free_heap_block* block = small_blocks[bucket];
    if (!block) {
      // Round up to a multiple of 'requested_size'
      cell large_block_size =
          ((allocation_page_size + requested_size - 1) / requested_size) *
          requested_size;

      // Allocate a page-sized large block and slice it into exact small blocks.
      free_heap_block* large_block = find_large_block(large_block_size);
      if (!large_block) {
        large_block = find_large_block(requested_size);
        if (large_block)
          return large_block;
        // Fallback: split a larger non-empty small-block bucket before failing.
        if (bucket + 1 < free_list_count) {
          uint32_t higher = small_non_empty_mask & (~(uint32_t)0 << (bucket + 1));
          if (higher != 0) {
            cell hb = rightmost_set_bit((cell)higher);
            free_heap_block* hb_block = small_blocks[hb];
            free_heap_block* next = hb_block->small_next();
            small_blocks[hb] = next;
            if (!next)
              small_non_empty_mask &= ~((uint32_t)1 << hb);
            free_block_count--;
            free_space -= (hb + 1) * data_alignment;
            return hb_block;
          }
        }
        return NULL;
      }

      large_block = split_free_block(large_block, large_block_size);

      // Slice into exact small blocks: chain pieces [0 .. num_blocks-2] in
      // LIFO order and return the last piece directly (matching original order).
      cell num_blocks = large_block_size / requested_size;
      if (num_blocks > 1) {
        free_heap_block* prev = NULL;
        for (cell i = 0; i + 1 < num_blocks; i++) {
          free_heap_block* piece =
              (free_heap_block*)((cell)large_block + i * requested_size);
          piece->make_free(requested_size);
          piece->small_next() = prev;
          prev = piece;
        }
        small_blocks[bucket] = prev;
        small_non_empty_mask |= (uint32_t)1 << bucket;
        free_block_count += num_blocks - 1;
        free_space += (num_blocks - 1) * requested_size;
      }
      free_heap_block* chosen =
          (free_heap_block*)((cell)large_block + (num_blocks - 1) * requested_size);
      chosen->make_free(requested_size);
      return chosen;
    }

    free_heap_block* next = block->small_next();
    small_blocks[bucket] = next;
    if (!next)
      small_non_empty_mask &= ~((uint32_t)1 << bucket);

    free_block_count--;
    free_space -= requested_size;

    return block;
  } else {
    return find_large_block(requested_size);
  }
}

template <typename Block>
inline Block* free_list_allocator<Block>::allot_aligned(cell aligned_size) {
  FACTOR_ASSERT(aligned_size >= data_alignment &&
                (aligned_size & (data_alignment - 1)) == 0);

  if (FACTOR_LIKELY(aligned_size <= small_block_max_size)) {
    cell bucket = (aligned_size / data_alignment) - 1;
    free_heap_block* block = small_blocks[bucket];
    if (FACTOR_LIKELY(block != NULL)) {
      free_heap_block* next = block->small_next();
      small_blocks[bucket] = next;
      if (!next)
        small_non_empty_mask &= ~((uint32_t)1 << bucket);
      free_block_count--;
      free_space -= aligned_size;
      cell block_end = (cell)block + aligned_size;
      if (block_end > high_water)
        high_water = block_end;
      return (Block*)block;
    }
  }

  free_heap_block* block = find_free_block(aligned_size);
  if (block) {
    block = split_free_block(block, aligned_size);
    cell block_end = (cell)block + aligned_size;
    if (block_end > high_water)
      high_water = block_end;
    return (Block*)block;
  }
  return NULL;
}

template <typename Block>
Block* free_list_allocator<Block>::allot(cell requested_size) {
  requested_size = align(requested_size, data_alignment);
  if (requested_size < data_alignment)
    requested_size = data_alignment;
  return allot_aligned(requested_size);
}

template <typename Block>
void free_list_allocator<Block>::free(Block* block) {
  free_heap_block* free_block = (free_heap_block*)block;
  free_block->make_free(block->size());
  add_to_free_list(free_block);
}

template <typename Block>
cell free_list_allocator<Block>::occupied_space() {
  return size - free_space;
}

template <typename Block>
cell free_list_allocator<Block>::largest_free_block() {
  if (fl_bitmap != 0) {
    cell top_fl = log2(fl_bitmap);
    cell top_sl = log2((cell)sl_bitmap[top_fl]);
    cell max_size = 0;
    for (free_heap_block* cur = large_blocks[top_fl][top_sl]; cur;
         cur = cur->large_next()) {
      cell s = cur->size();
      if (s > max_size)
        max_size = s;
      if (top_fl == 0)
        break; // fl == 0 buckets have exact 16-byte width
    }
    return max_size;
  }
  if (small_non_empty_mask != 0) {
    cell highest = log2((cell)small_non_empty_mask);
    return (highest + 1) * data_alignment;
  }
  return 0;
}

template <typename Block>
bool free_list_allocator<Block>::has_block_greater_than(cell min_size) {
  if (fl_bitmap != 0) {
    cell top_fl = log2(fl_bitmap);
    cell top_sl = log2((cell)sl_bitmap[top_fl]);
    cell fl_raw = top_fl + tlsf_fl_min;
    cell sl_shift = fl_raw - tlsf_sl_bits;
    cell lower_bound = ((cell)1 << fl_raw) + (top_sl << sl_shift);
    if (lower_bound > min_size)
      return true;
    cell upper_bound = lower_bound + (((cell)1 << sl_shift) - 1);
    if (upper_bound <= min_size)
      return false;
    for (free_heap_block* cur = large_blocks[top_fl][top_sl]; cur;
         cur = cur->large_next()) {
      if (cur->size() > min_size)
        return true;
    }
    return false;
  }
  if (small_non_empty_mask != 0) {
    cell highest = log2((cell)small_non_empty_mask);
    return (highest + 1) * data_alignment > min_size;
  }
  return false;
}

template <typename Block>
template <typename Iterator>
void free_list_allocator<Block>::sweep(Iterator& iter) {
  clear_free_list();

  const cell* bits = state.marked;
  const cell nwords = high_water_words();
  const cell total_lines = state.bits_size * mark_bits_granularity;
  cell run_start_line = 0;
  bool in_run = false;

  auto finish_run = [&](cell run_end_line) {
    cell block_addr = this->start + run_start_line * data_alignment;
    cell block_size = (run_end_line - run_start_line) * data_alignment;
    FACTOR_ASSERT(block_size > 0);
    free_heap_block* free_block = (free_heap_block*)block_addr;
    free_block->make_free(block_size);
    add_to_free_list(free_block);
    iter((Block*)block_addr, block_size);
  };

  for (cell idx = 0; idx < nwords; idx++) {
    cell w = bits[idx];
    if (w == ~(cell)0) {
      if (in_run) {
        finish_run(idx * mark_bits_granularity);
        in_run = false;
      }
      continue;
    }
    if (w == 0) {
      if (!in_run) {
        run_start_line = idx * mark_bits_granularity;
        in_run = true;
      }
      continue;
    }
    cell base_line = idx * mark_bits_granularity;
    cell bit = 0;
    while (bit < mark_bits_granularity) {
      if (in_run) {
        cell shifted = w >> bit;
        if (shifted == 0)
          break;
        cell set_off = rightmost_set_bit(shifted);
        finish_run(base_line + bit + set_off);
        in_run = false;
        bit += set_off;
      }
      cell inv = (~w) >> bit;
      if (inv == 0)
        break;
      cell zero_off = rightmost_set_bit(inv);
      run_start_line = base_line + bit + zero_off;
      in_run = true;
      bit += zero_off;
    }
  }
  if (in_run) {
    high_water = this->start + run_start_line * data_alignment;
    finish_run(total_lines);
  } else {
    cell tail_start_line = nwords * mark_bits_granularity;
    high_water = this->start + tail_start_line * data_alignment;
    if (tail_start_line < total_lines) {
      run_start_line = tail_start_line;
      finish_run(total_lines);
    }
  }
}

template <typename Block> void free_list_allocator<Block>::sweep() {
  auto null_sweep = [](Block* free_block, cell block_size) {
    (void)free_block;
    (void)block_size;
  };
  sweep(null_sweep);
}

// The forwarding map must be computed first by calling
// state.compute_forwarding().
template <typename Block>
template <typename Iterator, typename Fixup>
void free_list_allocator<Block>::compact(Iterator& iter, Fixup fixup,
                                         const Block** finger) {
  cell scan = this->start;
  cell scan_end = this->high_water;
  cell dest_addr = this->start;
  while (scan < scan_end) {
    if (!state.marked_p(scan)) {
      scan = state.next_marked_block_after(scan);
      if (scan >= scan_end)
        break;
    }
    Block* block = (Block*)scan;
    cell block_size = block->size(fixup);
    *finger = (Block*)(scan + block_size);
    if (dest_addr != scan) {
      if (dest_addr + block_size <= scan)
        copy_aligned_object((Block*)dest_addr, block, block_size);
      else
        memmove((Block*)dest_addr, block, block_size);
    }
    iter(block, (Block*)dest_addr, block_size);
    dest_addr += block_size;
    scan += block_size;
  }

  // Now update the free list; there will be a single free block at
  // the end. Callers still reading state.marked for forwarding lookups must
  // clear stale mark bits above the new high-water mark once forwarding ends.
  initial_free_list(dest_addr - start);
}

// During compaction we have to be careful and measure object sizes
// differently
template <typename Block>
template <typename Iterator, typename Fixup>
void free_list_allocator<Block>::iterate(Iterator& iter, Fixup fixup) {
  cell scan = this->start;
  while (scan != this->end) {
    Block* block = (Block*)scan;
    cell block_size = fixup.size(block);
    if (!block->free_p())
      iter(block, block_size);
    scan += block_size;
  }
}

template <typename Block>
allocator_room free_list_allocator<Block>::as_allocator_room() {
  allocator_room room;
  room.size = size;
  room.occupied_space = occupied_space();
  room.total_free = free_space;
  room.contiguous_free = largest_free_block();
  room.free_block_count = free_block_count;
  return room;
}

}
