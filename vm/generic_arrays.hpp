namespace factor {

template <typename Array> cell array_capacity(const Array* array) {
  FACTOR_ASSERT(array->type() == Array::type_number);
  return array->capacity >> TAG_BITS;
}

template <typename Array> cell array_size(cell capacity) {
  return sizeof(Array) + capacity * Array::element_size;
}

template <typename Array> cell array_size(Array* array) {
  return array_size<Array>(array_capacity(array));
}

// Allocates memory
template <typename Array>
Array* factor_vm::allot_uninitialized_array(cell capacity, bool mark_cards) {
  Array* array = allot<Array>(
      array_size<Array>(capacity),
      Array::type_number == ARRAY_TYPE ? mark_cards : false);
  array->capacity = tag_fixnum(capacity);
  return array;
}

template <typename Array>
bool factor_vm::reallot_array_in_place_p(Array* array, cell capacity) {
  return data->nursery->contains_p(array) &&
      capacity <= array_capacity(array);
}

// Allocates memory (sometimes)
template <typename Array>
Array* factor_vm::reallot_array(Array* array_, cell capacity) {
  cell old_capacity = array_capacity(array_);
  if (old_capacity == capacity)
    return array_;

  if (reallot_array_in_place_p(array_, capacity)) {
    array_->capacity = tag_fixnum(capacity);
    return array_;
  }

  cell to_copy = old_capacity < capacity ? old_capacity : capacity;
  data_root<Array> array(array_, this);
  Array* new_array = allot_uninitialized_array<Array>(capacity, false);

  if (Array::type_number == ARRAY_TYPE) {
    copy_cells((cell*)(new_array + 1), (const cell*)(array.untagged() + 1),
               to_copy);
    if (capacity > to_copy)
      memset_cells((cell*)(new_array + 1) + to_copy, 0, capacity - to_copy);
  } else {
    memcpy(new_array + 1, array.untagged() + 1, to_copy * Array::element_size);
    if (capacity > to_copy)
      memset((char*)(new_array + 1) + to_copy * Array::element_size, 0,
             (capacity - to_copy) * Array::element_size);
  }

  if (Array::type_number == ARRAY_TYPE && !nursery.contains_p(new_array) &&
      to_copy > 0)
    write_barrier(new_array, array_size<Array>(to_copy));

  return new_array;
}

}
