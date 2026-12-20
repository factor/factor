#include "master.hpp"

namespace factor {

// Simple code generator used by:
// - quotation compiler (quotations.cpp),
// - megamorphic caches (dispatch.cpp),
// - polymorphic inline caches (inline_cache.cpp)

jit::jit(cell owner, factor_vm* vm)
    : owner(owner, vm),
      code(NULL),
      relocation(NULL),
      parameters(NULL),
      literals(NULL),
      parent(vm) {
  fixnum depth = atomic::fetch_add(&parent->current_jit_count, 1);
  FACTOR_ASSERT(depth >= 0);
  if ((size_t)depth >= parent->jit_buffers.size()) {
    parent->jit_buffers.resize((size_t)depth + 1);
  }
  auto& scratch = parent->jit_buffers[(size_t)depth];
  scratch.code.clear();
  scratch.relocation.clear();
  scratch.parameters.clear();
  scratch.literals.clear();
  code = &scratch.code;
  relocation = &scratch.relocation;
  parameters = &scratch.parameters;
  literals = &scratch.literals;
}

jit::~jit() {
  parameters->clear();
  literals->clear();
  fixnum old_count = atomic::fetch_subtract(&parent->current_jit_count, 1);
  FACTOR_ASSERT(old_count >= 1);
  (void)old_count;
}

void jit::append_cells(std::vector<cell>* dst, array* source) {
  cell src_cap = array_capacity(source);
  if (src_cap == 0)
    return;
  const cell* data = source->data();
  dst->insert(dst->end(), data, data + src_cap);
}

void jit::emit_relocation(cell relocation_template_) {
  byte_array* reloc_ba = untag<byte_array>(relocation_template_);
  cell capacity = array_capacity(reloc_ba) / sizeof(relocation_entry);
  if (capacity == 0)
    return;

  size_t old_size = relocation->size();
  relocation->resize(old_size + capacity * sizeof(relocation_entry));
  const relocation_entry* relocations = reloc_ba->data<relocation_entry>();
  relocation_entry* output =
      reinterpret_cast<relocation_entry*>(relocation->data() + old_size);
  uint32_t code_offset = (uint32_t)code->size();
  for (cell i = 0; i < capacity; i++) {
    output[i] = relocation_entry(relocations[i].value + code_offset);
  }
}

void jit::emit(cell code_template_) {
  array* code_template = untag<array>(code_template_);
  emit_relocation(array_nth(code_template, 0));

  byte_array* insns = untag<byte_array>(array_nth(code_template, 1));
  cell size = array_capacity(insns);

  if (size > 0) {
    const uint8_t* data = insns->data<uint8_t>();
    code->insert(code->end(), data, data + size);
  }
}

void jit::emit_with_literal(cell code_template_, cell argument_) {
  literal(argument_);
  emit(code_template_);
}

bool jit::emit_subprimitive(cell word_, bool tail_call_p, bool stack_frame_p) {
  word* w = untag<word>(word_);
  array* code_template = untag<array>(w->subprimitive);
  append_cells(parameters, untag<array>(array_nth(code_template, 0)));
  append_cells(literals, untag<array>(array_nth(code_template, 1)));
  emit(array_nth(code_template, 2));

  if (array_capacity(code_template) == 5) {
    if (tail_call_p) {
      if (stack_frame_p)
        emit(parent->special_objects[JIT_EPILOG]);
      emit(array_nth(code_template, 4));
      return true;
    } else
      emit(array_nth(code_template, 3));
  }
  return false;
}

// Allocates memory (exact-sized params/lits arrays + add_code_block_from_buffer)
code_block* jit::to_code_block(code_block_type type, cell frame_size,
                               bool relocate) {
  // Emit dummy GC info (aligned to data_alignment with trailing 4 zero bytes)
  size_t pad = alignment_for((cell)code->size() + 4, data_alignment);
  code->resize(code->size() + pad + sizeof(uint32_t), 0);

  cell params_cell = false_object;
  if (!parameters->empty()) {
    cell pcnt = (cell)parameters->size();
    array* parr = parent->allot_uninitialized_array<array>(pcnt, false);
    memcpy(parr->data(), parameters->data(), pcnt * sizeof(cell));
    if (!parent->nursery.contains_p(parr))
      parent->write_barrier((object*)parr->data(), pcnt * sizeof(cell));
    params_cell = tag<array>(parr);
  }
  data_root<object> params_root(params_cell, parent);

  cell lits_cell = false_object;
  const cell* raw_lits = NULL;
  if (!literals->empty()) {
    if (relocate) {
      // jit_buffers[depth].literals is already traced as a GC root, so
      // immediate relocation avoids allocating a throwaway Factor array.
      raw_lits = literals->data();
    } else {
      cell lcnt = (cell)literals->size();
      array* larr = parent->allot_uninitialized_array<array>(lcnt, false);
      memcpy(larr->data(), literals->data(), lcnt * sizeof(cell));
      if (!parent->nursery.contains_p(larr))
        parent->write_barrier((object*)larr->data(), lcnt * sizeof(cell));
      lits_cell = tag<array>(larr);
    }
  }

  return parent->add_code_block_from_buffer(
      type, code->data(), (cell)code->size(), owner.value(),
      relocation->data(), (cell)relocation->size(),
      params_root.value(), lits_cell, raw_lits, frame_size, relocate);
}

}
