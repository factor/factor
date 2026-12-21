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
  if (type == CODE_BLOCK_PIC)
    this->code->add_live_pic(block);
  return block;
}

// Allocates memory
inline object* factor_vm::allot_object(cell type, cell size, bool mark_cards) {
  FACTOR_ASSERT(!current_gc);
  FACTOR_ASSERT(!gc_off);

  FACTOR_ASSERT(data->nursery == &nursery);
  cell aligned_size = align(size, data_alignment);
  cell here = nursery.here;

  // Single-check fast path: aligned_size < (end - here) implies both
  // aligned_size < nursery.size and here + aligned_size <= end without
  // overflow.
  if (FACTOR_LIKELY(aligned_size >= size &&
                    aligned_size < (nursery.end - here))) {
    nursery.here = here + aligned_size;
    object* obj = (object*)here;
    obj->initialize(type);
    return obj;
  }

  return allot_object_slow(type, size, mark_cards);
}

}
