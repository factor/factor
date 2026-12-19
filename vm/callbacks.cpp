#include "master.hpp"

namespace factor {

bool return_takes_param_p() {
#if defined(FACTOR_X86) || defined(FACTOR_AMD64)
  return true;
#else
  return false;
#endif
}

callback_heap::callback_heap(cell size, factor_vm* parent) {
  seg = new segment(size, true);
  if (!seg)
    fatal_error("Out of memory in callback_heap constructor", size);
  jit_writable_scope jit_writable;
  allocator = new free_list_allocator<code_block>(size, seg->start);
  this->parent = parent;
}

callback_heap::~callback_heap() {
  delete allocator;
  allocator = NULL;
  delete seg;
  seg = NULL;
}

// A fixnum marker survives GC without adding another callback heap root.
// In particular, do not store a template pointer in parameters: callback GC
// visitors intentionally visit only owner.
static bool variadic_callback_p(code_block* stub) {
  return stub->parameters == tag_fixnum(1);
}

VM_C_API bool arm64_variadic_callbacks_supported() {
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  return true;
#else
  return false;
#endif
}

instruction_operand callback_heap::callback_operand(code_block* stub,
                                                    cell index) {
  tagged<array> code_template(parent->special_objects[CALLBACK_STUB]);
  if (variadic_callback_p(stub))
    code_template = tagged<array>(array_nth(code_template.untagged(), 2));
  tagged<byte_array> relocation_template(
      array_nth(code_template.untagged(), 0));

  relocation_entry entry(relocation_template->data<relocation_entry>()[index]);
  return instruction_operand(entry, stub, 0);
}

void callback_heap::store_callback_operand(code_block* stub, cell index,
                                           cell value) {
  instruction_operand op = callback_operand(stub, index);
  op.store_value(value);
}

void callback_heap::update(code_block* stub) {
  word* w = untag<word>(stub->owner);
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  instruction_operand op = callback_operand(stub, 6);
#else
  instruction_operand op = callback_operand(stub, 1);
#endif
  if (op.load_value(op.pointer) != (fixnum)w->entry_point) {
    op.store_value(w->entry_point);
    stub->flush_icache();
  }
}

void callback_heap::update_all() {
  if (live_stubs.empty())
    return;
  tagged<array> base_template(parent->special_objects[CALLBACK_STUB]);
  const relocation_entry* base_rels =
      untag<byte_array>(array_nth(base_template.untagged(), 0))
          ->data<relocation_entry>();
  const relocation_entry* var_rels = NULL;
  if (array_capacity(base_template.untagged()) >= 3) {
    array* var_template = untag<array>(array_nth(base_template.untagged(), 2));
    var_rels = untag<byte_array>(array_nth(var_template, 0))
                   ->data<relocation_entry>();
  }
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  const cell ep_rel_idx = 6;
#else
  const cell ep_rel_idx = 1;
#endif
  std::vector<std::pair<cell, cell>> dirty_ranges;
  for (code_block* stub : live_stubs) {
    word* w = untag<word>(stub->owner);
    const relocation_entry* rels =
        (variadic_callback_p(stub) && var_rels) ? var_rels : base_rels;
    instruction_operand op(rels[ep_rel_idx], stub, 0);
    if (op.load_value(op.pointer) != (fixnum)w->entry_point) {
      op.store_value(w->entry_point);
      cell s = (cell)stub;
      dirty_ranges.emplace_back(s, s + stub->size());
    }
  }
  flush_icache_ranges(dirty_ranges);
}

// Unlike ordinary code, callback stubs are pinned and are freed explicitly.
// The size-segregated allocator does not merge blocks on free. Mixed ordinary
// and variadic templates can therefore exhaust one size class while most of
// the heap is free. Rebuild the free lists without moving any live stub.
static void coalesce_callback_free_blocks(
    free_list_allocator<code_block>* allocator) {
  allocator->clear_free_list();
  cell scan = allocator->start;
  while (scan < allocator->end) {
    free_heap_block* block = (free_heap_block*)scan;
    cell size = block->size();
    if (block->free_p()) {
      cell next = scan + size;
      while (next < allocator->end) {
        free_heap_block* following = (free_heap_block*)next;
        if (!following->free_p())
          break;
        cell following_size = following->size();
        size += following_size;
        next += following_size;
      }
      block->make_free(size);
      allocator->add_to_free_list(block);
    }
    scan += size;
  }
}

code_block* callback_heap::add(cell owner, cell return_rewind) {
  // Allocates a stub in the MAP_JIT callback heap, memcpy's the template code
  // in and stores its relocations (via update() below).
  jit_writable_scope jit_writable;
  // The first two elements contain relocations and machine code. ARM64's
  // optional third element contains the corresponding variadic template.
  tagged<array> code_template(parent->special_objects[CALLBACK_STUB]);
  bool variadic = false;
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  variadic = return_rewind == (cell)-1;
  if (variadic) {
    if (array_capacity(code_template.untagged()) < 3)
      parent->general_error(ERROR_FFI, false_object, false_object);
    code_template = tagged<array>(array_nth(code_template.untagged(), 2));
  }
#endif
  tagged<byte_array> insns(array_nth(code_template.untagged(), 1));
  cell size = array_capacity(insns.untagged());

  cell bump = align(size + sizeof(code_block), data_alignment);
  code_block* stub = allocator->allot(bump);
  if (!stub) {
    // This writes only free-block headers, under the existing writable scope.
    coalesce_callback_free_blocks(allocator);
    stub = allocator->allot(bump);
  }
  if (!stub) {
    parent->general_error(ERROR_CALLBACK_SPACE_OVERFLOW,
                          false_object,
                          false_object);
  }
  stub->header = bump & ~7;
  stub->owner = owner;
  stub->parameters = variadic ? tag_fixnum(1) : false_object;
  stub->relocation = false_object;

  memcpy((void*)stub->entry_point(), insns->data<void>(), size);

#if defined(FACTOR_ARM64) && defined(WINDOWS)
  uint32_t* instructions = (uint32_t*)stub->entry_point();
  for (cell i = 0; i < size / sizeof(uint32_t); i++) {
    if (instructions[i] == 0xa900bd2e || instructions[i] == 0xa900b92f) {
      instructions[i] = 0xa900ba4f;
    }

    if (i + 4 < size / sizeof(uint32_t) &&
        instructions[i] == 0x910003e9 &&
        instructions[i + 1] == 0xf9001289 &&
        instructions[i + 2] == 0xf940064e &&
        instructions[i + 3] == 0xf9400a4f &&
        instructions[i + 4] == 0xa9bf3fee) {
      instructions[i] = 0xf940064e;
      instructions[i + 1] = 0xf9400a4f;
      instructions[i + 2] = 0xa9bf3fee;
      instructions[i + 3] = 0x910003e9;
      instructions[i + 4] = 0xf9001289;
    }
  }
#endif

  // Resolve template relocations once instead of re-fetching CALLBACK_STUB per operand.
  const relocation_entry* rels =
      untag<byte_array>(array_nth(code_template.untagged(), 0))
          ->data<relocation_entry>();
  auto store_rel = [&](cell idx, cell val) {
    instruction_operand(rels[idx], stub, 0).store_value(val);
  };

  // Store VM pointer in relocations.
  store_rel(0, (cell)parent);
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  store_rel(1, parent->code->safepoint_page);
  store_rel(2, (cell)&factor::trampoline);
  store_rel(3, (cell)&factor::trampoline2);
  store_rel(4, (cell)&factor::inline_cache_miss);
  store_rel(5, (cell)&parent->dispatch_stats.megamorphic_cache_hits);
  store_rel(6, untag<word>(owner)->entry_point);
#else
  store_rel(1, untag<word>(owner)->entry_point);
  store_rel(2, (cell)parent);
#endif

  // On x86, the RET instruction takes an argument which depends on
  // the callback's calling convention
  if (return_takes_param_p())
    store_rel(3, return_rewind);

  stub->flush_icache();
  live_stubs.push_back(stub);
  return stub;
}

void callback_heap::free(code_block* stub) {
  for (size_t i = 0; i < live_stubs.size(); i++) {
    if (live_stubs[i] == stub) {
      live_stubs[i] = live_stubs.back();
      live_stubs.pop_back();
      break;
    }
  }
  allocator->free(stub);
}

void callback_heap::clear() {
  // The free-list header overwrites the first stub's owner. Drop all
  // callback roots before the final compacting GC visits or patches them.
  live_stubs.clear();
  allocator->initial_free_list(0);
}

// Allocates memory (add(), allot_alien())
void factor_vm::primitive_callback() {
  cell return_rewind = to_cell(ctx->pop());
  tagged<word> w(ctx->pop());
  check_tagged(w);

  cell func = callbacks->add(w.value(), return_rewind)->entry_point();
  CODE_TO_FUNCTION_POINTER_CALLBACK(this, func);
  ctx->push(allot_alien(func));
}

void factor_vm::primitive_free_callback() {
  void* entry_point = alien_offset(ctx->pop());
  if (!entry_point || (cell)entry_point < sizeof(code_block))
    return;
  code_block* stub = (code_block*)entry_point - 1;
  if (!callbacks->allocator->contains_p(stub) || stub->free_p())
    return;
  // Writes a free-list header into the MAP_JIT callback heap.
  jit_writable_scope jit_writable;
  callbacks->free(stub);
}

// Allocates memory
void factor_vm::primitive_callback_room() {
  allocator_room room = callbacks->allocator->as_allocator_room();
  ctx->push(tag<byte_array>(byte_array_from_value(&room)));
}

}
