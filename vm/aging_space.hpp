namespace factor {

struct aging_space : bump_allocator {
  object_start_map starts;
  cell next_card_boundary;

  aging_space(cell size, cell start)
      : bump_allocator(size, start),
        starts(size, start),
        next_card_boundary(start) {}

  cell ensure_starts_valid(bool = false) { return 0; }

  void flush() {
    bump_allocator::flush();
    next_card_boundary = start;
  }

  inline object* allot_aligned(cell aligned) {
    FACTOR_ASSERT((aligned & (data_alignment - 1)) == 0);
    cell h = here;
    if (FACTOR_UNLIKELY(h + aligned > end))
      return NULL;

    here = h + aligned;
    if (FACTOR_UNLIKELY(h >= next_card_boundary)) {
      starts.set_object_start_offset(h);
      next_card_boundary = (h & ~addr_card_mask) + card_size;
    }
    return (object*)h;
  }

  object* allot(cell dsize) {
    return allot_aligned(align(dsize, data_alignment));
  }

  inline cell next_allocated_object_after(cell addr) {
    return addr < here ? addr : 0;
  }

  cell next_object_after(cell scan) {
    cell data_size = ((object*)scan)->size();
    return next_allocated_object_after(scan + data_size);
  }

  cell first_object() {
    if (start != here)
      return start;
    return 0;
  }
};

}
