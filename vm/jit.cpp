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
      parameters_elements(false_object, vm),
      parameters_count(0),
      literals_elements(false_object, vm),
      literals_count(0),
      computing_offset_p(false),
      position(0),
      offset(0),
      parent(vm) {
  fixnum depth = atomic::fetch_add(&parent->current_jit_count, 1);
  FACTOR_ASSERT(depth >= 0);
  if ((size_t)depth >= parent->jit_buffers.size()) {
    parent->jit_buffers.resize((size_t)depth + 1);
  }
  auto& scratch = parent->jit_buffers[(size_t)depth];
  scratch.code.clear();
  scratch.relocation.clear();
  code = &scratch.code;
  relocation = &scratch.relocation;
}

jit::~jit() {
  fixnum old_count = atomic::fetch_subtract(&parent->current_jit_count, 1);
  FACTOR_ASSERT(old_count >= 1);
  (void)old_count;
}

void jit::add_to_growable(data_root<object>& elements, cell& count, cell elt_) {
  data_root<object> elt(elt_, parent);
  if (!to_boolean(elements.value())) {
    elements.set_value(tag<array>(parent->allot_array(10, false_object)));
  } else {
    array* arr = elements.as<array>().untagged();
    if (count == array_capacity(arr)) {
      elements.set_value(
          tag<array>(parent->reallot_array(arr, count * 2)));
    }
  }
  parent->set_array_nth(elements.as<array>().untagged(), count++, elt.value());
}

void jit::append_to_growable(data_root<object>& elements, cell& count,
                             array* source_) {
  cell src_cap = array_capacity(source_);
  if (src_cap == 0)
    return;
  data_root<array> source(source_, parent);
  cell needed = count + src_cap;
  if (!to_boolean(elements.value())) {
    elements.set_value(
        tag<array>(parent->allot_array(std::max((cell)10, needed), false_object)));
  } else {
    array* arr = elements.as<array>().untagged();
    cell cur_cap = array_capacity(arr);
    if (needed > cur_cap) {
      cell new_cap = std::max(cur_cap * 2, needed);
      elements.set_value(tag<array>(parent->reallot_array(arr, new_cap)));
    }
  }
  array* dest = elements.as<array>().untagged();
  cell* dest_start = dest->data() + count;
  memcpy(dest_start, source->data(), src_cap * sizeof(cell));
  if (!parent->nursery.contains_p(dest))
    parent->write_barrier((object*)dest_start, src_cap * sizeof(cell));
  count = needed;
}

cell jit::trim_growable(data_root<object>& elements, cell count) {
  if (count == 0 || !to_boolean(elements.value()))
    return false_object;
  array* arr = elements.as<array>().untagged();
  if (array_capacity(arr) != count) {
    elements.set_value(tag<array>(parent->reallot_array(arr, count)));
  }
  return elements.value();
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
  cell code_offset = (cell)code->size();
  for (cell i = 0; i < capacity; i++) {
    relocation_entry entry = relocations[i];
    output[i] = relocation_entry(entry.type(), entry.klass(),
                                 entry.offset() + code_offset);
  }
}

void jit::emit(cell code_template_) {
  array* code_template = untag<array>(code_template_);
  emit_relocation(array_nth(code_template, 0));

  byte_array* insns = untag<byte_array>(array_nth(code_template, 1));
  cell size = array_capacity(insns);

  if (computing_offset_p) {
    if (offset == 0) {
      position--;
      computing_offset_p = false;
    } else if (offset < size) {
      position++;
      computing_offset_p = false;
    } else
      offset -= size;
  }

  if (size > 0) {
    size_t old_size = code->size();
    code->resize(old_size + size);
    memcpy(code->data() + old_size, insns->data<uint8_t>(), size);
  }
}

// Allocates memory
void jit::emit_with_literal(cell code_template_, cell argument_) {
  data_root<array> code_template(code_template_, parent);
  literal(argument_);
  emit(code_template.value());
}

// Allocates memory
void jit::emit_with_parameter(cell code_template_, cell argument_) {
  data_root<array> code_template(code_template_, parent);
  parameter(argument_);
  emit(code_template.value());
}

// Allocates memory
bool jit::emit_subprimitive(cell word_, bool tail_call_p, bool stack_frame_p) {
  data_root<word> word(word_, parent);
  data_root<array> code_template(word->subprimitive, parent);
  append_to_growable(parameters_elements, parameters_count,
                     untag<array>(array_nth(code_template.untagged(), 0)));
  append_to_growable(literals_elements, literals_count,
                     untag<array>(array_nth(code_template.untagged(), 1)));
  emit(array_nth(code_template.untagged(), 2));

  if (array_capacity(code_template.untagged()) == 5) {
    if (tail_call_p) {
      if (stack_frame_p)
        emit(parent->special_objects[JIT_EPILOG]);
      emit(array_nth(code_template.untagged(), 4));
      return true;
    } else
      emit(array_nth(code_template.untagged(), 3));
  }
  return false;
}

// Facility to convert compiled code offsets to quotation offsets.
void jit::compute_position(cell offset_) {
  computing_offset_p = true;
  position = 0;
  offset = offset_;
}

// Allocates memory (trim, add_code_block_from_buffer)
code_block* jit::to_code_block(code_block_type type, cell frame_size,
                               bool relocate) {
  // Emit dummy GC info (aligned to data_alignment with trailing 4 zero bytes)
  size_t pad = alignment_for((cell)code->size() + 4, data_alignment);
  code->resize(code->size() + pad + sizeof(uint32_t), 0);

  trim_growable(parameters_elements, parameters_count);
  trim_growable(literals_elements, literals_count);
  cell params_cell =
      parameters_count ? parameters_elements.value() : false_object;
  cell lits_cell =
      literals_count ? literals_elements.value() : false_object;

  return parent->add_code_block_from_buffer(
      type, code->data(), (cell)code->size(), owner.value(),
      relocation->data(), (cell)relocation->size(),
      params_cell, lits_cell, frame_size, relocate);
}

}
