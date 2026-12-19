#include "master.hpp"

namespace factor {

// Allocates memory
byte_array* factor_vm::allot_byte_array(cell size) {
  byte_array* array = allot_uninitialized_array<byte_array>(size);
  memset(array + 1, 0, size);
  return array;
}

static inline cell peek_array_size(factor_vm* vm) {
  cell obj = vm->ctx->peek();
  if (FACTOR_LIKELY(TAG(obj) == FIXNUM_TYPE)) {
    cell u = obj >> TAG_BITS;
    if (FACTOR_LIKELY(u < (cell)array_size_max))
      return u;
  }
  return vm->unbox_array_size_slow(obj);
}

// Allocates memory
void factor_vm::primitive_byte_array() {
  cell size = peek_array_size(this);
  ctx->replace(tag<byte_array>(allot_byte_array(size)));
}

// Allocates memory
void factor_vm::primitive_uninitialized_byte_array() {
  cell size = peek_array_size(this);
  ctx->replace(tag<byte_array>(allot_uninitialized_array<byte_array>(size)));
}

// Allocates memory
void factor_vm::primitive_resize_byte_array() {
  tagged<byte_array> array(ctx->pop());
  check_tagged(array);
  cell capacity = unbox_array_size();
  ctx->push(tag<byte_array>(reallot_array(array.untagged(), capacity)));
}

}
