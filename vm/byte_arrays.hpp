namespace factor {

// Allocates memory
template <typename Type>
byte_array* factor_vm::byte_array_from_value(Type* value) {
  byte_array* bytes = allot_uninitialized_array<byte_array>(sizeof(Type));
  memcpy(bytes->data<char>(), value, sizeof(Type));
  return bytes;
}

}
