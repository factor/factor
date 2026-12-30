#include "master.hpp"

namespace factor {

#if defined(__APPLE__) && defined(FACTOR_ARM64)
// Current W^X mode of this thread's JIT pages. False = executable (the state
// Factor code runs in), true = writable. See code_heap.hpp.
thread_local bool jit_thread_writable = false;
#endif

code_heap::code_heap(cell size, cell preferred_start) {
  if (size > ((uint64_t)1 << (sizeof(cell) * 8 - 5)))
    fatal_error("Heap too large", size);
#if defined(FACTOR_ARM64)
  if (size > 0x8000000)
    fatal_error("Heap too large", size);
#endif
#if defined(WINDOWS) && defined(FACTOR_AMD64)
  // The Windows x64 function table stores the exclusive heap end as a
  // 32-bit RVA. Check the rounded allocation size before it can truncate.
  if (align_page(size) > UINT32_MAX)
    fatal_error("Heap too large", size);
#endif
  cell seg_hint = 0;
  if (preferred_start != 0) {
#ifdef FACTOR_AMD64
    cell prefix = getpagesize() + seh_area_size;
#else
    cell prefix = seh_area_size;
#endif
    if (preferred_start > prefix)
      seg_hint = preferred_start - prefix;
  }
  seg = new segment(align_page(size), true, 0, seg_hint);
  if (!seg)
    fatal_error("Out of memory in code_heap constructor", size);

#ifdef FACTOR_AMD64
  safepoint_seg = NULL;
  safepoint_page = seg->start;
  seh_area = (char*)seg->start + getpagesize();
#else
  safepoint_seg = new segment(align_page(getpagesize()), false);
  if (!safepoint_seg)
    fatal_error("Out of memory in code_heap constructor", size);
  safepoint_page = safepoint_seg->start;
  seh_area = (char*)seg->start;
#endif

  // See os-windows-*.64.cpp for seh_area usage
  cell start = (cell)seh_area + seh_area_size;

  // Initializing the allocator writes a free-list header into MAP_JIT memory.
  {
    jit_writable_scope writable;
    allocator = new free_list_allocator<code_block>(seg->end - start, start);
  }

  block_starts_size =
      (allocator->size / data_alignment + mark_bits_granularity - 1) /
      mark_bits_granularity;
  block_starts = (cell*)calloc(block_starts_size, sizeof(cell));
  nursery_bits = (cell*)calloc(block_starts_size, sizeof(cell));
  aging_bits = (cell*)calloc(block_starts_size, sizeof(cell));
  if (!block_starts || !nursery_bits || !aging_bits)
    fatal_error("Out of memory in code_heap bitmaps",
                block_starts_size * sizeof(cell));
  memset(callsite_cache, 0, sizeof(callsite_cache));
  callsite_cache_epoch = 1;
  call_graph_valid = false;
}

code_heap::~code_heap() {
  std::free(block_starts);
  block_starts = NULL;
  std::free(nursery_bits);
  nursery_bits = NULL;
  std::free(aging_bits);
  aging_bits = NULL;
  delete allocator;
  allocator = NULL;
  delete seg;
  seg = NULL;
  delete safepoint_seg;
  safepoint_seg = NULL;
}

void code_heap::add_block_start(cell addr) {
  add_block_start_no_invalidate(addr);
}

void code_heap::clear_block_starts_range(cell addr, cell range_size) {
  FACTOR_ASSERT(addr >= allocator->start && addr + range_size <= allocator->end);
  cell start_line = (addr - allocator->start) / data_alignment;
  cell end_line = (addr + range_size - allocator->start) / data_alignment;
  if (start_line >= end_line)
    return;
  cell start_word = start_line / mark_bits_granularity;
  cell start_bit = start_line & mark_bits_mask;
  cell end_word = end_line / mark_bits_granularity;
  cell end_bit = end_line & mark_bits_mask;
  cell start_mask = ((cell)1 << start_bit) - 1;
  cell end_mask = ((cell)1 << end_bit) - 1;
  if (start_word == end_word) {
    block_starts[start_word] &= ~(start_mask ^ end_mask);
  } else {
    block_starts[start_word] &= start_mask;
    if (end_word > start_word + 1)
      memset(&block_starts[start_word + 1], 0,
             (end_word - start_word - 1) * sizeof(cell));
    if (end_mask != 0)
      block_starts[end_word] &= ~end_mask;
  }
  invalidate_callsite_cache();
}

bool code_heap::has_block_start(cell addr) const {
  if (addr < allocator->start || addr >= allocator->end)
    return false;
  cell line = (addr - allocator->start) / data_alignment;
  return (block_starts[line / mark_bits_granularity] &
          ((cell)1 << (line & mark_bits_mask))) != 0;
}

void code_heap::write_barrier(code_block* compiled) {
  cell line = ((cell)compiled - allocator->start) / data_alignment;
  cell word = line / mark_bits_granularity;
  cell bit = (cell)1 << (line & mark_bits_mask);
  if ((nursery_bits[word] & bit) == 0) {
    nursery_bits[word] |= bit;
    points_to_nursery.push_back(compiled);
  }
  if ((aging_bits[word] & bit) == 0) {
    aging_bits[word] |= bit;
    points_to_aging.push_back(compiled);
  }
}

void code_heap::clear_points_to_nursery() {
  if (points_to_nursery.empty())
    return;
  if (points_to_nursery.size() * 8 < block_starts_size) {
    for (code_block* compiled : points_to_nursery) {
      cell line = ((cell)compiled - allocator->start) / data_alignment;
      nursery_bits[line / mark_bits_granularity] &=
          ~((cell)1 << (line & mark_bits_mask));
    }
  } else {
    memset(nursery_bits, 0, block_starts_size * sizeof(cell));
  }
  points_to_nursery.clear();
}

void code_heap::clear_remembered_set() {
  clear_points_to_nursery();
  if (points_to_aging.empty())
    return;
  if (points_to_aging.size() * 8 < block_starts_size) {
    for (code_block* compiled : points_to_aging) {
      cell line = ((cell)compiled - allocator->start) / data_alignment;
      aging_bits[line / mark_bits_granularity] &=
          ~((cell)1 << (line & mark_bits_mask));
    }
  } else {
    memset(aging_bits, 0, block_starts_size * sizeof(cell));
  }
  points_to_aging.clear();
}

bool code_heap::uninitialized_p(code_block* compiled) {
  return !uninitialized_blocks.empty() && uninitialized_blocks.count(compiled) > 0;
}

void code_heap::free_without_pic_list_removal(code_block* compiled) {
  FACTOR_ASSERT(!uninitialized_p(compiled));
  cell addr = (cell)compiled;
  cell line = (addr - allocator->start) / data_alignment;
  cell word = line / mark_bits_granularity;
  cell mask = ~((cell)1 << (line & mark_bits_mask));
  // Keep nursery_bits/aging_bits set until the next GC clears the remembered
  // sets so rapid PIC churn reusing this address does not append duplicates.
  // visit_code_heap_roots skips blocks where free_p() is true.
  block_starts[word] &= mask;
  if (call_graph_valid) {
    callers_of.erase(compiled);
    cold_pic_targets.erase(compiled);
  }
  // PIC blocks never push call frames onto the callstack, so freeing a PIC
  // cannot invalidate cached callsite entries.
  if (!compiled->pic_p())
    invalidate_callsite_cache();
  // Writes a free-list header into the MAP_JIT code heap.
  jit_writable_scope jit_writable;
  allocator->free(compiled);
}

void code_heap::free(code_block* compiled) {
  if (compiled->pic_p())
    remove_live_pic(compiled);
  free_without_pic_list_removal(compiled);
}

void code_heap::flush_icache() { factor::flush_icache(seg->start, seg->size); }

void code_heap::set_safepoint_guard(bool locked) {
  if (!set_memory_locked(safepoint_page, getpagesize(), locked)) {
    fatal_error("Cannot (un)protect safepoint guard page", safepoint_page);
  }
}

void code_heap::sweep() {
  cell hw_words = allocator->high_water_words();
  allocator->sweep();
  const cell* marked = allocator->state.marked;
  FACTOR_ASSERT(hw_words <= block_starts_size);
  for (cell i = 0; i < hw_words; i++)
    block_starts[i] &= marked[i];
  size_t write_idx = 0;
  for (size_t i = 0; i < live_pics.size(); i++) {
    code_block* pic = live_pics[i];
    if (allocator->state.marked_p((cell)pic))
      live_pics[write_idx++] = pic;
  }
  live_pics.resize(write_idx);
  if (call_graph_valid) {
    for (auto it = callers_of.begin(); it != callers_of.end();) {
      if (!allocator->state.marked_p((cell)it->first))
        it = callers_of.erase(it);
      else
        ++it;
    }
    for (auto it = cold_pic_targets.begin(); it != cold_pic_targets.end();) {
      if (!allocator->state.marked_p((cell)*it))
        it = cold_pic_targets.erase(it);
      else
        ++it;
    }
    size_t orphan_write = 0;
    for (size_t i = 0; i < orphaned_word_blocks.size(); i++) {
      code_block* orphan = orphaned_word_blocks[i];
      if (allocator->state.marked_p((cell)orphan))
        orphaned_word_blocks[orphan_write++] = orphan;
    }
    orphaned_word_blocks.resize(orphan_write);
  }
  invalidate_callsite_cache();
#ifdef FACTOR_DEBUG
  verify_all_blocks_set();
#endif
}

void code_heap::verify_all_blocks_set() {
  auto all_blocks_set_verifier = [&](code_block* block, cell size) {
    (void)block;
    (void)size;
    FACTOR_ASSERT(has_block_start((cell)block));
  };
  allocator->iterate(all_blocks_set_verifier, no_fixup());
}

code_block* code_heap::code_block_for_address(cell address) {
  FACTOR_ASSERT(address >= allocator->start && address < allocator->end);
  cell line = (address - allocator->start) / data_alignment;
  cell word_idx = line / mark_bits_granularity;
  cell bit_idx = line & mark_bits_mask;

  cell mask = (~(cell)0) >> (mark_bits_granularity - 1 - bit_idx);
  cell w = block_starts[word_idx] & mask;
  if (w != 0) {
    code_block* found = (code_block*)(allocator->start +
        (word_idx * mark_bits_granularity + log2(w)) * data_alignment);
    FACTOR_ASSERT(found->entry_point() <= address);
    return found;
  }

  while (word_idx > 0) {
    word_idx--;
    w = block_starts[word_idx];
    if (w != 0) {
      code_block* found = (code_block*)(allocator->start +
          (word_idx * mark_bits_granularity + log2(w)) * data_alignment);
      FACTOR_ASSERT(found->entry_point() <= address);
      return found;
    }
  }

  critical_error("code_block_for_address: block not found", address);
  return NULL;
}

cell code_heap::frame_predecessor(cell frame_top) {
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  return *(cell*)frame_top;
#else
  cell addr = *(cell*)frame_top;
  FACTOR_ASSERT(allocator->contains_p((code_block*)addr));
  code_block* owner = code_block_for_address(addr);
  cell frame_size = owner->stack_frame_size_for_address(addr);
  return frame_top + frame_size;
#endif
}

// Recomputes the block_starts bitmap of live code blocks
void code_heap::initialize_all_blocks_set() {
  memset(block_starts, 0, block_starts_size * sizeof(cell));
  live_pics.clear();
  auto all_blocks_set_inserter = [&](code_block* block, cell size) {
    (void)size;
    add_block_start_no_invalidate((cell)block);
    if (block->pic_p())
      add_live_pic(block);
  };
  allocator->iterate(all_blocks_set_inserter, no_fixup());
  invalidate_callsite_cache();
  invalidate_call_graph();
#ifdef FACTOR_DEBUG
  verify_all_blocks_set();
#endif
}

// Update pointers to words referenced from all code blocks.
// Only needed after redefining an existing word.
// If generic words were redefined, inline caches need to be reset.
// When redefined_words is given, only PICs referencing one of those words
// are invalidated instead of every PIC in the code heap.
void factor_vm::update_code_heap_words(
    bool reset_inline_caches,
    const redefined_word_set* redefined_words,
    const std::vector<code_block*>* old_targets) {
  // Patches call sites in affected code blocks.
  jit_writable_scope jit_writable;

  // Initialize any newly-compiled blocks up front so the walk below does not
  // need to probe uninitialized_blocks on every block in the code heap.
  initialize_uninitialized_code_blocks();

  std::unordered_set<code_block*> stale_pics;
  std::vector<code_block*> blanket_pics;
  const std::unordered_set<code_block*>* stale_ptr = NULL;

  if (reset_inline_caches && redefined_words) {
    stale_ptr = &stale_pics;
    size_t write_idx = 0;
    for (size_t i = 0; i < code->live_pics.size(); i++) {
      code_block* pic = code->live_pics[i];
      if (pic_references_words(pic, *redefined_words))
        stale_pics.insert(pic);
      else
        code->live_pics[write_idx++] = pic;
    }
    code->live_pics.resize(write_idx);
  } else if (reset_inline_caches && !redefined_words) {
    blanket_pics.swap(code->live_pics);
  }

  std::vector<std::pair<cell, cell>> dirty_ranges;
  if (code->call_graph_valid && redefined_words && old_targets) {
    // Indexed path: only visit code blocks with recorded call edges to an
    // affected target (old entry points of redefined words, cold-PIC
    // quotations of redefined words, orphaned word blocks, or stale PICs).
    std::vector<code_block*> affected_targets;
    affected_targets.reserve(old_targets->size() + stale_pics.size() + 8);

    for (code_block* target : *old_targets) {
      if (code->callers_of.find(target) != code->callers_of.end())
        affected_targets.push_back(target);
    }
    for (code_block* pic : stale_pics) {
      if (code->callers_of.find(pic) != code->callers_of.end())
        affected_targets.push_back(pic);
    }
    for (code_block* cold : code->cold_pic_targets) {
      cell owner = code_block_owner(cold);
      if (TAG(owner) == WORD_TYPE && redefined_words->contains(owner))
        affected_targets.push_back(cold);
    }
    if (!code->orphaned_word_blocks.empty()) {
      size_t write_idx = 0;
      for (code_block* orphan : code->orphaned_word_blocks) {
        if (!code->has_block_start((cell)orphan) || orphan->free_p())
          continue;
        cell owner = orphan->owner;
        if (TAG(owner) == WORD_TYPE && redefined_words->contains(owner))
          affected_targets.push_back(orphan);
        code->orphaned_word_blocks[write_idx++] = orphan;
      }
      code->orphaned_word_blocks.resize(write_idx);
    }

    std::vector<code_block*> callers_to_visit;
    for (code_block* target : affected_targets) {
      auto it = code->callers_of.find(target);
      if (it == code->callers_of.end())
        continue;
      auto& vec = it->second;
      size_t write_idx = 0;
      for (code_block* caller : vec) {
        if (!code->has_block_start((cell)caller) || caller->free_p())
          continue;
        vec[write_idx++] = caller;
        if (stale_ptr && caller->pic_p() && !stale_pics.empty() &&
            stale_pics.count(caller))
          continue;
        callers_to_visit.push_back(caller);
      }
      vec.resize(write_idx);
    }

    if (callers_to_visit.size() > 1) {
      std::sort(callers_to_visit.begin(), callers_to_visit.end());
      callers_to_visit.erase(
          std::unique(callers_to_visit.begin(), callers_to_visit.end()),
          callers_to_visit.end());
    }

    for (code_block* caller : callers_to_visit) {
      cell dirty_start = 0, dirty_end = 0;
      if (update_word_references(caller, reset_inline_caches, stale_ptr,
                                 redefined_words, false, &dirty_start,
                                 &dirty_end)) {
        dirty_ranges.emplace_back(dirty_start, dirty_end);
      }
    }
#ifdef FACTOR_DEBUG
    auto verifier = [&](code_block* block, cell size) {
      (void)size;
      if (stale_ptr && block->pic_p() && !stale_pics.empty() &&
          stale_pics.count(block))
        return;
      FACTOR_ASSERT(!update_word_references(block, reset_inline_caches,
                                            stale_ptr, redefined_words, false));
    };
    each_code_block(verifier);
#endif
  } else {
    bool build_graph = (redefined_words != NULL);
    code->invalidate_call_graph();
    auto word_updater = [&](code_block* block, cell size) {
      (void)size;
      if (reset_inline_caches && !redefined_words && block->pic_p())
        return;
      if (stale_ptr && block->pic_p() && !stale_pics.empty() &&
          stale_pics.count(block))
        return;
      cell dirty_start = 0, dirty_end = 0;
      if (update_word_references(block, reset_inline_caches, stale_ptr,
                                 redefined_words, false, &dirty_start,
                                 &dirty_end)) {
        dirty_ranges.emplace_back(dirty_start, dirty_end);
      }
      if (build_graph)
        record_code_block_call_edges(block);
    };
    each_code_block(word_updater);
    if (build_graph)
      code->call_graph_valid = true;
  }
  flush_icache_ranges(dirty_ranges);

  // Free invalidated PICs only after all call sites have been patched so
  // code_block_owner() never reads from freed memory.
  for (code_block* pic : stale_pics)
    code->free_without_pic_list_removal(pic);
  for (code_block* pic : blanket_pics)
    code->free_without_pic_list_removal(pic);

  // Update live C-to-Factor callback stubs so redefined words don't leave
  // callbacks jumping into stale/freed code blocks.
  if (callbacks)
    callbacks->update_all();
}

// Allocates memory
void factor_vm::primitive_modify_code_heap() {
  bool reset_inline_caches = to_boolean(ctx->pop());
  bool update_existing_words = to_boolean(ctx->pop());
  data_root<array> alist(ctx->pop(), this);
  check_tagged(alist);

  cell count = array_capacity(alist.untagged());

  if (count == 0)
    return;

  for (cell i = 0; i < count; i++) {
    array* pair = untag_check<array>(array_nth(alist.untagged(), i));
    if (array_capacity(pair) < 2)
      general_error(ERROR_ARRAY_SIZE, tag_fixnum(array_capacity(pair)), tag_fixnum(2));
    untag_check<word>(array_nth(pair, 0));
    tagged<object> definition(array_nth(pair, 1));
    switch (definition.type()) {
      case QUOTATION_TYPE:
        break;
      case ARRAY_TYPE: {
        array* compiled_data = definition.as<array>().untagged();
        if (array_capacity(compiled_data) < 6)
          general_error(ERROR_ARRAY_SIZE, tag_fixnum(array_capacity(compiled_data)), tag_fixnum(6));
        byte_array* instructions = untag_check<byte_array>(array_nth(compiled_data, 4));
        cell code_length = array_capacity(instructions);
        if (code_length > code_length_max)
          code_length_error(code_length);
        cell frame_size_cell = array_nth(compiled_data, 5);
        if (TAG(frame_size_cell) != FIXNUM_TYPE)
          type_error(FIXNUM_TYPE, frame_size_cell);
        fixnum frame_size = untag_fixnum(frame_size_cell);
        if (frame_size < 0 || (frame_size % 16) != 0 ||
            (cell)frame_size > stack_frame_size_max)
          general_error(ERROR_ARRAY_SIZE, frame_size_cell,
                        tag_fixnum(stack_frame_size_max + 1));
      } break;
      default:
        type_error(QUOTATION_TYPE, definition.value());
        break;
    }
  }

  // Capture pre-redefinition target code blocks before the compile loop
  // overwrites word->entry_point. If a compaction happens during the loop,
  // code->call_graph_valid becomes false and old_targets is ignored.
  std::vector<code_block*> old_targets;
  if (code->call_graph_valid) {
    old_targets.reserve(count);
    for (cell i = 0; i < count; i++) {
      array* pair = untag<array>(array_nth(alist.untagged(), i));
      word* w = untag<word>(array_nth(pair, 0));
      if (w->entry_point)
        old_targets.push_back(w->code());
    }
  }

  // Compiles and patches many blocks; hold one writable region across the
  // whole unit so the per-block funnel scopes below are flip-free no-ops.
  jit_writable_scope jit_writable;

  for (cell i = 0; i < count; i++) {
    data_root<array> pair(array_nth(alist.untagged(), i), this);

    data_root<word> word(array_nth(pair.untagged(), 0), this);
    data_root<object> definition(array_nth(pair.untagged(), 1), this);

    switch (definition.type()) {
      case QUOTATION_TYPE:
        jit_compile_word(word.value(), definition.value(), false);
        break;
      case ARRAY_TYPE: {
        array* compiled_data = definition.as<array>().untagged();
        cell parameters = array_nth(compiled_data, 0);
        cell literals = array_nth(compiled_data, 1);
        cell relocation = array_nth(compiled_data, 2);
        cell labels = array_nth(compiled_data, 3);
        cell instructions = array_nth(compiled_data, 4);
        cell frame_size = untag_fixnum(array_nth(compiled_data, 5));

        code_block* compiled =
            add_code_block(CODE_BLOCK_OPTIMIZED, instructions, labels, word.value(),
                           relocation, parameters, literals, frame_size);

        word->entry_point = compiled->entry_point();
      } break;
      default:
        type_error(QUOTATION_TYPE, definition.value());
        break;
    }
  }

  if (update_existing_words) {
    // Collect the words being (re)defined in this compilation unit. Built
    // after the compile loop above since jit_compile_word can trigger GC,
    // which would move the word objects; nothing below allocates.
    redefined_word_set redefined_words;
    redefined_words.words.reserve(count);
    for (cell i = 0; i < count; i++) {
      array* pair = untag<array>(array_nth(alist.untagged(), i));
      redefined_words.words.push_back(array_nth(pair, 0));
    }
    redefined_words.finalize();
    update_code_heap_words(reset_inline_caches, &redefined_words,
                           code->call_graph_valid ? &old_targets : NULL);
  } else {
    // Fast path for compilation units that only define new words.
    if (code->call_graph_valid && !old_targets.empty()) {
      for (code_block* old_cb : old_targets) {
        if (code->callers_of.find(old_cb) != code->callers_of.end())
          code->orphaned_word_blocks.push_back(old_cb);
      }
    }
    initialize_uninitialized_code_blocks();
  }
  FACTOR_ASSERT(code->uninitialized_blocks.size() == 0);
}

// Allocates memory
void factor_vm::primitive_code_room() {
  allocator_room room = code->allocator->as_allocator_room();
  ctx->push(tag<byte_array>(byte_array_from_value(&room)));
}

void factor_vm::primitive_strip_stack_traces() {
  jit_writable_scope jit_writable;
  auto stack_trace_stripper = [](code_block* block, cell size) {
    (void)size;
    block->owner = false_object;
  };
  each_code_block(stack_trace_stripper);
  code->invalidate_call_graph();
}

// Allocates memory
void factor_vm::primitive_code_blocks() {
  // Allocate before capturing any fields. The allocation may collect and
  // compact the code heap, so a malloc-side snapshot of raw entry points can
  // be stale by the time it is copied. If that collection also reclaims code,
  // retry with the new count; the fill pass itself never allocates.
  for (;;) {
    cell block_count = 0;
    auto code_block_counter = [&](code_block* block, cell size) {
      (void)block;
      (void)size;
      block_count++;
    };
    each_code_block(code_block_counter);

    // A retry can discard this array with unused slots. Large arrays live in
    // tenured space, where remembered-card scans also visit unreachable objects.
    tagged<array> objects(allot_array(block_count * 6, false_object));
    cell count = 0;
    bool count_changed = false;
    auto code_block_accumulator = [&](code_block* block, cell size) {
      (void)size;
      if (count + 6 > block_count * 6) {
        count_changed = true;
        return;
      }

      cell* data = objects->data();
      data[count++] = block->owner;
      data[count++] = block->parameters;
      data[count++] = block->relocation;
      data[count++] = tag_fixnum(block->type());
      data[count++] = tag_fixnum(block->size());

      // Entry points are heap-aligned, so library code can treat this cell as
      // a fixnum and shift it back to an address without allocating here.
      cell entry_point = block->entry_point();
      FACTOR_ASSERT((entry_point & (data_alignment - 1)) == 0);
      FACTOR_ASSERT((entry_point & TAG_MASK) == FIXNUM_TYPE);
      data[count++] = entry_point;
    };
    each_code_block(code_block_accumulator);

    // allot_array(..., false_object) skips marking cards because false_object
    // is immediate, so tenured results need a barrier for young block slots.
    if (!nursery.contains_p(objects.untagged()) && count > 0)
      write_barrier(objects.untagged(), sizeof(array) + count * sizeof(cell));

    if (!count_changed && count == block_count * 6) {
      ctx->push(objects.value());
      return;
    }
  }
}

}
