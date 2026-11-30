#include "master.hpp"

namespace factor {

static inline cell search_lookup_alist(cell table, cell klass) {
  array* elements = untag<array>(table);
  for (fixnum index = array_capacity(elements) - 2; index >= 0; index -= 2) {
    if (array_nth(elements, index) == klass)
      return array_nth(elements, index + 1);
  }
  return false_object;
}

static inline cell search_lookup_hash(cell table, cell klass, cell hashcode) {
  array* buckets = untag<array>(table);
  cell bucket = array_nth(buckets, hashcode & (array_capacity(buckets) - 1));
  if (TAG(bucket) == ARRAY_TYPE)
    return search_lookup_alist(bucket, klass);
  return bucket;
}

static inline cell nth_superclass(tuple_layout* layout, fixnum echelon) {
  cell* ptr = (cell*)(layout + 1);
  return ptr[echelon * 2];
}

static inline cell nth_hashcode(tuple_layout* layout, fixnum echelon) {
  cell* ptr = (cell*)(layout + 1);
  return ptr[echelon * 2 + 1];
}

static inline cell lookup_tuple_method_layout(tuple_layout* layout,
                                              cell methods) {
  array* echelons = untag<array>(methods);

  fixnum echelon = std::min(untag_fixnum(layout->echelon),
                            (fixnum)array_capacity(echelons) - 1);

  while (echelon >= 0) {
    cell echelon_methods = array_nth(echelons, echelon);

    if (TAG(echelon_methods) == WORD_TYPE)
      return echelon_methods;
    else if (to_boolean(echelon_methods)) {
      cell klass = nth_superclass(layout, echelon);
      cell hashcode = untag_fixnum(nth_hashcode(layout, echelon));
      cell result = search_lookup_hash(echelon_methods, klass, hashcode);
      if (to_boolean(result))
        return result;
    }

    echelon--;
  }

  return false_object;
}

#if defined(__GNUC__) || defined(__clang__)
__attribute__((noinline, cold))
#endif
static void mega_cache_miss_not_found(factor_vm* vm, cell cache, cell klass,
                                      cell methods, context* current_ctx,
                                      cell* new_ds) {
  critical_error("Cannot find tuple method", methods);
  vm->update_method_cache(cache, klass, false_object);
  current_ctx->datastack = (cell)new_ds;
  *new_ds = false_object;
}

cell factor_vm::lookup_tuple_method(cell obj, cell methods) {
  tuple_layout* layout = untag<tuple_layout>(untag<tuple>(obj)->layout);
  cell result = lookup_tuple_method_layout(layout, methods);
  if (FACTOR_UNLIKELY(!to_boolean(result)))
    critical_error("Cannot find tuple method", methods);
  return result;
}

cell factor_vm::lookup_method(cell obj, cell methods) {
  cell tag = TAG(obj);
  cell method = array_nth(untag<array>(methods), tag);

  if (tag == TUPLE_TYPE && TAG(method) == ARRAY_TYPE) {
    method = lookup_tuple_method_layout(
        untag<tuple_layout>(untag<tuple>(obj)->layout), method);
    if (FACTOR_UNLIKELY(!to_boolean(method)))
      critical_error("Cannot find tuple method", methods);
  }
  return method;
}

void factor_vm::primitive_lookup_method() {
  cell* ds = (cell*)ctx->datastack;
  // Separate 64-bit loads avoid ARM64 ldp store-forwarding stalls against
  // the JIT's separate 64-bit datastack pushes.
  volatile cell* vds = ds;
  cell methods = vds[0];
  cell obj = vds[-1];
  ctx->datastack = (cell)(ds - 1);
  ds[-1] = lookup_method(obj, methods);
}

cell factor_vm::object_class(cell obj) {
  cell tag = TAG(obj);
  if (tag == TUPLE_TYPE)
    return untag<tuple>(obj)->layout;
  return tag_fixnum(tag);
}

static inline cell method_cache_hashcode(cell klass, array* array) {
  cell capacity = (array_capacity(array) >> 1) - 1;
  return ((klass >> TAG_BITS) & capacity) << 1;
}

void factor_vm::update_method_cache(cell cache, cell klass, cell method) {
  array* cache_elements = untag<array>(cache);
  cell hashcode = method_cache_hashcode(klass, cache_elements);
  // hashcode is always even and array data starts at a 2*cell-aligned address,
  // so slot[0] and slot[1] always reside on the same 256-byte card.
  // Separate 64-bit stores avoid ARM64 stp store-forwarding stalls against
  // the JIT's separate 64-bit ldr probes on the megamorphic cache.
  cell* slot = &cache_elements->data()[hashcode];
  volatile cell* vslot = slot;
  vslot[0] = klass;
  vslot[1] = method;
  write_barrier(slot);
}

void factor_vm::primitive_mega_cache_miss() {
  dispatch_stats.megamorphic_cache_misses++;

  context* current_ctx = ctx;
  cell* ds = (cell*)current_ctx->datastack;
  // Separate 64-bit loads avoid ARM64 ldp store-forwarding stalls against
  // the JIT's separate 64-bit datastack pushes.
  volatile cell* vds = ds;
  cell cache = vds[0];
  fixnum index = untag_fixnum(vds[-1]);
  cell methods = vds[-2];
  cell object = (ds - 3)[-index];

  cell tag = TAG(object);
  cell method = array_nth(untag<array>(methods), tag);
  cell klass;
  if (tag == TUPLE_TYPE) {
    klass = untag<tuple>(object)->layout;
    if (TAG(method) == ARRAY_TYPE) {
      cell tuple_methods = method;
      method = lookup_tuple_method_layout(untag<tuple_layout>(klass), tuple_methods);
      if (FACTOR_UNLIKELY(!to_boolean(method))) {
        mega_cache_miss_not_found(this, cache, klass, tuple_methods,
                                  current_ctx, ds - 2);
        return;
      }
    }
  } else {
    klass = tag_fixnum(tag);
  }

  array* cache_elements = untag<array>(cache);
  cell hashcode = method_cache_hashcode(klass, cache_elements);
  // Separate 64-bit stores avoid ARM64 stp store-forwarding stalls against
  // the JIT's separate 64-bit ldr probes on the megamorphic cache.
  cell* slot = &cache_elements->data()[hashcode];
  volatile cell* vslot = slot;
  vslot[0] = klass;
  vslot[1] = method;
  write_barrier(slot);

  cell* new_ds = ds - 2;
  current_ctx->datastack = (cell)new_ds;
  *new_ds = method;
}

void factor_vm::primitive_reset_dispatch_stats() {
  memset(&dispatch_stats, 0, sizeof(dispatch_statistics));
}

// Allocates memory
void factor_vm::primitive_dispatch_stats() {
  ctx->push(tag<byte_array>(byte_array_from_value(&dispatch_stats)));
}

}
