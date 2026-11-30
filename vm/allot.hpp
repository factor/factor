namespace factor {

// It is up to the caller to fill in the object's fields in a
// meaningful fashion!

// Allocates memory
inline code_block* factor_vm::allot_code_block(cell size,
                                               code_block_type type) {
  cell block_size = size + sizeof(code_block);
  code_block* block = code->allocator->allot(block_size);

  if (block == NULL) {
    // If allocation failed, do a full GC and compact the code heap.
    // A full GC that occurs as a result of the data heap filling up does not
    // trigger a compaction. This setup ensures that most GCs do not compact
    // the code heap, but if the code fills up, it probably means it will be
    // fragmented after GC anyway, so its best to compact.
    primitive_compact_gc();
    block = code->allocator->allot(block_size);

    // Insufficient room even after code GC, give up
    if (block == NULL) {
      std::cout << "Code heap used:               " << code->allocator->occupied_space() << "\n";
      std::cout << "Code heap free:               " << code->allocator->free_space << "\n";
      std::cout << "Code heap free_block_count:   " << code->allocator->free_block_count << "\n";
      std::cout << "Code heap largest_free_block: " << code->allocator->largest_free_block() << "\n";
      std::cout << "Request       : " << block_size << "\n";
      fatal_error("Out of memory in allot_code_block", 0);
    }
  }

  // next time we do a minor GC, we have to trace this code block, since
  // the fields of the code_block struct might point into nursery or aging
  this->code->write_barrier(block);

  block->set_type(type);
  return block;
}

// Allocates memory
inline object* factor_vm::allot_large_object(cell type, cell size) {
  cell aligned_size = align(size, data_alignment);
  cell headroom = data->high_water_mark() + data_alignment;
  if (aligned_size < size || aligned_size > ~(cell)0 - headroom)
    fatal_error("Out of memory in allot_large_object", size);

  // Ensure tenured keeps strictly more than high_water_mark() contiguous bytes
  // after this allocation so !data->high_fragmentation_p() holds on next GC.
  cell required_free = aligned_size + headroom;
  if (!data->tenured->can_allot_p(required_free)) {
    if (required_free <= data->tenured->size)
      primitive_compact_gc();

    // If it still won't fit, drain nursery (required by data_heap::grow) and grow.
    if (!data->tenured->can_allot_p(required_free)) {
      if (data->nursery->occupied_space() > 0)
        primitive_minor_gc();
      gc(COLLECT_GROWING_DATA_HEAP_OP, aligned_size);
    }
  }
  object* obj = data->tenured->allot(aligned_size);
  if (!obj)
    fatal_error("Out of memory in allot_large_object", size);

  // Allows initialization code to store old->new pointers
  // without hitting the write barrier in the common case of
  // a nursery allocation. Pointer-free objects (byte_array, bignum)
  // never contain GC slots; strings only have GC slots in their header.
  if (type == STRING_TYPE)
    write_barrier(obj, sizeof(string));
  else if (type != BYTE_ARRAY_TYPE && type != BIGNUM_TYPE)
    write_barrier(obj, aligned_size);

  obj->initialize(type);
  return obj;
}

// Allocates memory
inline object* factor_vm::allot_object(cell type, cell size) {
  FACTOR_ASSERT(!current_gc);
  FACTOR_ASSERT(!gc_off);

  bump_allocator* data_nursery = data->nursery;
  cell aligned_size = align(size, data_alignment);
  cell here = data_nursery->here;

  // Single-check fast path: aligned_size < (end - here) implies both
  // aligned_size < nursery->size and here + aligned_size <= end without
  // overflow.
  if (aligned_size < (data_nursery->end - here)) {
    data_nursery->here = here + aligned_size;
    object* obj = (object*)here;
    obj->initialize(type);
    return obj;
  }

  // If the object is bigger than or equal to the nursery, allocate in tenured.
  if (size >= data_nursery->size)
    return allot_large_object(type, size);

  // Allocate in the nursery after a minor GC.
  if (data_nursery->here + aligned_size > data_nursery->end)
    primitive_minor_gc();

  object* obj = data_nursery->allot(aligned_size);
  obj->initialize(type);

  return obj;
}

}
