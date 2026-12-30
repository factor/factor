#include "master.hpp"

namespace factor {

// Allocates memory
array* factor_vm::allot_array_slow(cell capacity, cell fill_) {
  if (immediate_p(fill_)) {
    array* new_array = allot_uninitialized_array<array>(capacity, false);
    memset_cells(new_array->data(), fill_, capacity);
    return new_array;
  }
  data_root<object> fill(fill_, this);
  array* new_array = allot_uninitialized_array<array>(capacity);
  memset_cells(new_array->data(), fill.value(), capacity);
  return new_array;
}

// Allocates memory
array* factor_vm::allot_array(cell capacity, cell fill_) {
  if (FACTOR_LIKELY(capacity < (cell)array_size_max)) {
    cell aligned_size = align(sizeof(array) + capacity * sizeof(cell), data_alignment);
    cell here = nursery.here;
    if (FACTOR_LIKELY(aligned_size < (nursery.end - here))) {
      nursery.here = here + aligned_size;
      array* new_array = (array*)here;
      new_array->initialize(ARRAY_TYPE);
      new_array->capacity = tag_fixnum(capacity);
      memset_cells(new_array->data(), fill_, capacity);
      return new_array;
    }
  }
  return allot_array_slow(capacity, fill_);
}

// Allocates memory
void factor_vm::primitive_array() {
  context* current_ctx = ctx;
  cell* ds = (cell*)current_ctx->datastack;
  cell fill = ds[0];
  cell cap_obj = ds[-1];
  if (FACTOR_LIKELY(TAG(cap_obj) == FIXNUM_TYPE)) {
    cell capacity = cap_obj >> TAG_BITS;
    if (FACTOR_LIKELY(capacity < (cell)array_size_max)) {
      cell aligned_size = align(sizeof(array) + capacity * sizeof(cell), data_alignment);
      cell here = nursery.here;
      if (FACTOR_LIKELY(aligned_size < (nursery.end - here))) {
        nursery.here = here + aligned_size;
        array* new_array = (array*)here;
        new_array->initialize(ARRAY_TYPE);
        new_array->capacity = cap_obj;
        memset_cells(new_array->data(), fill, capacity);
        current_ctx->datastack = (cell)(ds - 1);
        ds[-1] = tag<array>(new_array);
        return;
      }
      current_ctx->datastack = (cell)(ds - 2);
      array* new_array = allot_array_slow(capacity, fill);
      ctx->push(tag<array>(new_array));
      return;
    }
  }
  current_ctx->datastack = (cell)(ds - 2);
  cell capacity = unbox_array_size_slow(cap_obj);
  array* new_array = allot_array(capacity, fill);
  ctx->push(tag<array>(new_array));
}

// Allocates memory
cell factor_vm::allot_array_4(cell v1_, cell v2_, cell v3_, cell v4_) {
  cell aligned_size = align(array_size<array>(4), data_alignment);
  array* a;
  if (FACTOR_LIKELY(aligned_size < (nursery.end - nursery.here))) {
    cell here = nursery.here;
    nursery.here = here + aligned_size;
    a = (array*)here;
    a->initialize(ARRAY_TYPE);
    a->capacity = tag_fixnum(4);
    cell* d = a->data();
    d[0] = v1_;
    d[1] = v2_;
    d[2] = v3_;
    d[3] = v4_;
    return tag<array>(a);
  }
  data_root<object> v1(v1_, this);
  data_root<object> v2(v2_, this);
  data_root<object> v3(v3_, this);
  data_root<object> v4(v4_, this);
  a = allot_uninitialized_array<array>(4);
  cell* d = a->data();
  d[0] = v1.value();
  d[1] = v2.value();
  d[2] = v3.value();
  d[3] = v4.value();
  return tag<array>(a);
}

// Allocates memory
void factor_vm::primitive_resize_array() {
  tagged<array> a(ctx->pop());
  check_tagged(a);
  cell capacity = unbox_array_size();
  ctx->push(tag<array>(reallot_array(a.untagged(), capacity)));
}

// Allocates memory
cell factor_vm::std_vector_to_array(std::vector<cell>& elements) {

  cell element_count = elements.size();
  if (element_count == 0)
    return tag<array>(allot_uninitialized_array<array>(0, false));

  data_root_ranges.push_back(
      std::make_pair(&elements[0], &elements[0] + element_count));
  tagged<array> objects(allot_uninitialized_array<array>(element_count));
  data_root_ranges.pop_back();
  memcpy(objects->data(), &elements[0], element_count * sizeof(cell));
  return objects.value();
}

// Allocates memory
void growable_array::reallot_array(cell capacity) {
  array *a_old = elements.untagged();
  array *a_new = elements.parent->reallot_array(a_old, capacity);
  elements.set_untagged(a_new);
}

// Allocates memory
void growable_array::add(cell elt_) {
  factor_vm* parent = elements.parent;
  if (FACTOR_UNLIKELY(count == array_capacity(elements.untagged()))) {
    data_root<object> elt(elt_, parent);
    reallot_array(std::max((cell)1, 2 * count));
    elt_ = elt.value();
  }
  parent->set_array_nth(elements.untagged(), count++, elt_);
}

// Allocates memory
void growable_array::trim() {
  reallot_array(count);
}

}
