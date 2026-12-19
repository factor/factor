#include "master.hpp"

namespace factor {

// gets the address of an object representing a C pointer, with the
// intention of storing the pointer across code which may potentially GC.
char* factor_vm::pinned_alien_offset(cell obj) {
  switch (TAG(obj)) {
    case ALIEN_TYPE: {
      alien* ptr = untag<alien>(obj);
      if (to_boolean(ptr->expired))
        general_error(ERROR_EXPIRED, obj, false_object);
      if (to_boolean(ptr->base))
        type_error(ALIEN_TYPE, obj);
      return (char*)ptr->address;
    }
    case F_TYPE:
      return NULL;
    default:
      type_error(ALIEN_TYPE, obj);
      return NULL; // can't happen
  }
}

// make an alien
// Allocates memory
cell factor_vm::allot_alien(cell delegate_, cell displacement) {
  if (displacement == 0)
    return delegate_;
  if (delegate_ == false_object)
    return allot_alien(displacement);

  cell aligned_size = align(sizeof(alien), data_alignment);
  alien* new_alien;
  if (FACTOR_LIKELY(aligned_size < (nursery.end - nursery.here))) {
    cell here = nursery.here;
    nursery.here = here + aligned_size;
    new_alien = (alien*)here;
    new_alien->initialize(ALIEN_TYPE);
  } else {
    data_root<object> delegate(delegate_, this);
    new_alien = allot<alien>(sizeof(alien));
    delegate_ = delegate.value();
  }

  if (TAG(delegate_) == ALIEN_TYPE) {
    alien* delegate_alien = untag<alien>(delegate_);
    displacement += delegate_alien->displacement;
    new_alien->base = delegate_alien->base;
    new_alien->expired = delegate_alien->expired;
  } else {
    new_alien->base = delegate_;
    new_alien->expired = false_object;
  }

  new_alien->displacement = displacement;
  new_alien->update_address();

  return tag<alien>(new_alien);
}

// Allocates memory
cell factor_vm::allot_alien(cell address) {
  if (address == 0)
    return false_object;

  alien* new_alien = allot<alien>(sizeof(alien));
  new_alien->base = false_object;
  new_alien->expired = false_object;
  new_alien->displacement = address;
  new_alien->address = address;
  return tag<alien>(new_alien);
}

// make an alien pointing at an offset of another alien
// Allocates memory
void factor_vm::primitive_displaced_alien() {
  cell ds = ctx->datastack;
  cell alien_obj = *(cell*)ds;
  cell disp_obj = *(cell*)(ds - sizeof(cell));
  cell ds_out = ds - sizeof(cell);
  ctx->datastack = ds_out;
  cell displacement = to_cell(disp_obj);

  switch (TAG(alien_obj)) {
    case BYTE_ARRAY_TYPE:
    case ALIEN_TYPE:
    case F_TYPE:
      *(cell*)ds_out = allot_alien(alien_obj, displacement);
      break;
    default:
      type_error(ALIEN_TYPE, alien_obj);
      break;
  }
}

// address of an object representing a C pointer. Explicitly throw an error
// if the object is a byte array, as a sanity check.
// Allocates memory (from_unsigned_cell can allocate)
void factor_vm::primitive_alien_address() {
  ctx->replace(from_unsigned_cell((cell)pinned_alien_offset(ctx->peek())));
}

static inline void* alien_resolve_2(factor_vm* parent, cell base_obj,
                                    cell off_obj) {
  if (FACTOR_LIKELY(TAG(off_obj) == FIXNUM_TYPE)) {
    fixnum off = untag_fixnum(off_obj);
    cell bt = TAG(base_obj);
    if (bt == BYTE_ARRAY_TYPE) {
      return (void*)((cell)untag<byte_array>(base_obj)->data<char>() +
                     (cell)off);
    }
    if (bt == ALIEN_TYPE) {
      return (void*)(untag<alien>(base_obj)->address + (cell)off);
    }
  }
  fixnum offset = parent->to_fixnum(off_obj);
  return (void*)((cell)parent->alien_offset(base_obj) + (cell)offset);
}

template <typename T> static T read_unaligned(const void* pointer) {
  T value;
  memcpy(&value, pointer, sizeof(value));
  return value;
}

template <typename T> static void write_unaligned(void* pointer, T value) {
  memcpy(pointer, &value, sizeof(value));
}

// define words to read/write values at an alien address with fused datastack updates
#define DEFINE_ALIEN_ACCESSOR(name, type, from, to)                          \
  VM_C_API void primitive_alien_##name(factor_vm * parent) {                 \
    context* ctx = parent->ctx;                                              \
    cell ds = ctx->datastack;                                                \
    cell off_obj = *(cell*)ds;                                               \
    cell base_obj = *(cell*)(ds - sizeof(cell));                             \
    cell ds_out = ds - sizeof(cell);                                         \
    ctx->datastack = ds_out;                                                 \
    void* ptr = alien_resolve_2(parent, base_obj, off_obj);                  \
    type value = read_unaligned<type>(ptr);                                  \
    *(cell*)ds_out = parent->from(value);                                    \
  }                                                                          \
  VM_C_API void primitive_set_alien_##name(factor_vm * parent) {             \
    context* ctx = parent->ctx;                                              \
    cell ds = ctx->datastack;                                                \
    cell off_obj = *(cell*)ds;                                               \
    cell base_obj = *(cell*)(ds - sizeof(cell));                             \
    cell val_obj = *(cell*)(ds - 2 * sizeof(cell));                          \
    ctx->datastack = ds - 3 * sizeof(cell);                                  \
    void* ptr = alien_resolve_2(parent, base_obj, off_obj);                  \
    type value = (type)parent->to(val_obj);                                  \
    write_unaligned(ptr, value);                                             \
  }

EACH_ALIEN_PRIMITIVE(DEFINE_ALIEN_ACCESSOR)

// open a native library and push a handle
// Allocates memory
void factor_vm::primitive_dlopen() {
  data_root<byte_array> path(ctx->pop(), this);
  check_tagged(path);
  data_root<dll> library(allot<dll>(sizeof(dll)), this);
  library->path = path.value();
  ffi_dlopen(library.untagged());
  // A newly opened library can change what a symbol resolves to.
  dlsym_cache.clear();
  ctx->push(library.value());
}

// look up a symbol in a native library
// Allocates memory
void factor_vm::primitive_dlsym() {
  cell library = ctx->pop();
  byte_array* name = untag_check<byte_array>(ctx->peek());
  symbol_char* sym = name->data<symbol_char>();

  if (to_boolean(library)) {
    dll* d = untag_check<dll>(library);
    ensure_dll_open(d);

    if (d->handle == NULL)
      ctx->replace(false_object);
    else
      ctx->replace(allot_alien(ffi_dlsym(d, sym)));
  } else
    ctx->replace(allot_alien(ffi_dlsym(NULL, sym)));
}

// close a native library handle
void factor_vm::primitive_dlclose() {
  dll* d = untag_check<dll>(ctx->pop());
  if (d->handle == dll_unopened_sentinel()) {
    d->handle = NULL;
  } else if (d->handle != NULL) {
    ffi_dlclose(d);
    // Cached addresses into the closed library are now dangling.
    dlsym_cache.clear();
  }
}

void factor_vm::primitive_dll_validp() {
  cell library = ctx->peek();
  if (to_boolean(library)) {
    dll* d = untag_check<dll>(library);
    ensure_dll_open(d);
    ctx->replace(tag_boolean(d->handle != NULL));
  } else
    ctx->replace(special_objects[OBJ_CANONICAL_TRUE]);
}

// gets the address of an object representing a C pointer
char* factor_vm::alien_offset(cell obj) {
  switch (TAG(obj)) {
    case BYTE_ARRAY_TYPE:
      return untag<byte_array>(obj)->data<char>();
    case ALIEN_TYPE:
      return (char*)untag<alien>(obj)->address;
    case F_TYPE:
      return NULL;
    default:
      type_error(ALIEN_TYPE, obj);
      return NULL; // can't happen
  }
}

}
