#include "master.hpp"

namespace factor {

// Allocates memory
byte_array* factor_vm::allot_byte_array(cell size) {
  byte_array* array = allot_uninitialized_array<byte_array>(size);
  memset(array + 1, 0, size);
  return array;
}

// Allocates memory
void factor_vm::primitive_byte_array() {
  cell size = unbox_array_size();
  ctx->push(tag<byte_array>(allot_byte_array(size)));
}

// Allocates memory
void factor_vm::primitive_uninitialized_byte_array() {
  cell obj = ctx->peek();
  cell size;
  if (TAG(obj) == FIXNUM_TYPE && (obj >> TAG_BITS) < array_size_max) {
    size = obj >> TAG_BITS;
  } else {
    size = unbox_array_size();
    ctx->push(false_object);
  }
  ctx->replace(tag<byte_array>(allot_uninitialized_array<byte_array>(size)));
}

// Allocates memory
void factor_vm::primitive_resize_byte_array() {
  data_root<byte_array> array(ctx->pop(), this);
  check_tagged(array);
  cell capacity = unbox_array_size();
  ctx->push(tag<byte_array>(reallot_array(array.untagged(), capacity)));
}

}
