#include "master.hpp"

namespace factor {

// Size of the object pointed to by a tagged pointer
cell object_size(cell tagged) {
  if (immediate_p(tagged))
    return 0;
  return untag<object>(tagged)->size();
}

void factor_vm::primitive_special_object() {
  fixnum n = untag_fixnum(ctx->peek());
  ctx->replace(special_objects[n]);
}

void factor_vm::primitive_set_special_object() {
  fixnum n = untag_fixnum(ctx->pop());
  cell value = ctx->pop();
  special_objects[n] = value;
}

void factor_vm::primitive_identity_hashcode() {
  cell tagged = ctx->peek();
  object* obj = untag<object>(tagged);
  ctx->replace(tag_fixnum(obj->hashcode()));
}

void factor_vm::primitive_compute_identity_hashcode() {
  object* obj = untag<object>(ctx->pop());
  object_counter++;
  if (object_counter == 0)
    object_counter++;
  // Mix address and counter so low bits have good avalanche in power-of-2 tables.
  // Keep only the bits the header can hold; 0 means "not computed yet".
  cell h = (cell)obj ^ object_counter;
#ifdef FACTOR_64
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccdULL;
  h ^= h >> 33;
  h *= 0xc4ceb9fe1a85ec53ULL;
  h ^= h >> 33;
#else
  h ^= h >> 16;
  h *= 0x85ebca6bU;
  h ^= h >> 13;
  h *= 0xc2b2ae35U;
  h ^= h >> 16;
#endif
  cell hashcode = h & (~(cell)0 >> 6);
  obj->set_hashcode(hashcode == 0 ? 1 : hashcode);
}

void factor_vm::primitive_set_slot() {
  fixnum slot = untag_fixnum(ctx->pop());
  object* obj = untag<object>(ctx->pop());
  cell value = ctx->pop();

  cell* slot_ptr = &obj->slots()[slot];
  *slot_ptr = value;
  if (!immediate_p(value))
    write_barrier(slot_ptr);
}

// Allocates memory
void factor_vm::primitive_clone() {
  context* current_ctx = ctx;
  cell* ds = (cell*)current_ctx->datastack;
  cell tagged = *ds;
  if (immediate_p(tagged))
    return;
  cell type = TAG(tagged);
  object* old_obj = untag<object>(tagged);
  cell size = object_size_no_fixup(old_obj, type);
  cell here = nursery.here;
  object* new_obj;
  if (FACTOR_LIKELY(size < (nursery.end - here))) {
    nursery.here = here + size;
    new_obj = (object*)here;
  } else {
    new_obj = allot_object_slow(type, size);
    old_obj = untag<object>(ctx->peek());
    ds = (cell*)ctx->datastack;
  }
  copy_aligned_object(new_obj, old_obj, size);
  new_obj->set_hashcode(0);
  *ds = RETAG(new_obj, type);
}

// Allocates memory
void factor_vm::primitive_size() {
  ctx->replace(from_unsigned_cell(object_size(ctx->peek())));
}

struct slot_become_fixup : no_fixup {
  std::unordered_map<object*, object*>* become_map;
  cell min_old;
  cell max_old;
  object* single_new;
  bool modified;

  slot_become_fixup(std::unordered_map<object*, object*>* become_map,
                    cell min_old, cell max_old, object* single_new)
      : become_map(become_map),
        min_old(min_old),
        max_old(max_old),
        single_new(single_new),
        modified(false) {}

  object* fixup_data(object* old) {
    cell addr = (cell)old;
    if (addr < min_old || addr > max_old)
      return old;
    if (single_new) {
      modified = true;
      return single_new;
    }
    auto iter = become_map->find(old);
    if (iter != become_map->end()) {
      modified = true;
      return iter->second;
    }
    return old;
  }
};

// classes.tuple uses this to reshape tuples; tools.deploy.shaker uses this
// to coalesce equal but distinct quotations and wrappers.
// Calls gc
void factor_vm::primitive_become() {
  primitive_minor_gc();
  array* new_objects = untag_check<array>(ctx->pop());
  array* old_objects = untag_check<array>(ctx->pop());

  cell capacity = array_capacity(new_objects);
  if (capacity != array_capacity(old_objects))
    critical_error("bad parameters to become", 0);

  if (capacity == 0)
    return;

  // Build the forwarding map and track [min_old, max_old] for O(1) rejection
  std::unordered_map<object*, object*> become_map;
  become_map.reserve(capacity);
  cell min_old = ~(cell)0;
  cell max_old = 0;

  for (cell i = 0; i < capacity; i++) {
    cell old_ptr = array_nth(old_objects, i);
    cell new_ptr = array_nth(new_objects, i);
    if (old_ptr != new_ptr) {
      if (immediate_p(old_ptr) || immediate_p(new_ptr) ||
          TAG(old_ptr) != TAG(new_ptr))
        critical_error("bad parameters to become", 0);
      object* old_obj = untag<object>(old_ptr);
      cell addr = (cell)old_obj;
      if (addr < min_old) min_old = addr;
      if (addr > max_old) max_old = addr;
      become_map[old_obj] = untag<object>(new_ptr);
    }
  }

  if (become_map.empty())
    return;

  // Update all references to old objects to point to new objects
  {
    // Patches owners in the callback heap (visit_all_roots) and embedded
    // literals in every code block, so the JIT heaps must be writable across
    // the whole traversal.
    jit_writable_scope jit_writable;

    object* single_new =
        become_map.size() == 1 ? become_map.begin()->second : NULL;
    slot_visitor<slot_become_fixup> visitor(
        this, slot_become_fixup(&become_map, min_old, max_old, single_new));
    visitor.visit_all_roots();

    // If become replaced any callback owner word, re-patch its stub entry point.
    callbacks->update_all();

    auto object_become_func = [&](object* obj) {
      visitor.fixup.modified = false;
      visitor.visit_object(obj);
      if (visitor.fixup.modified)
        write_barrier(obj, obj->size());
    };
    each_object(object_become_func);

    std::vector<std::pair<cell, cell>> dirty_ranges;
    auto code_block_become_func = [&](code_block* compiled, cell size) {
      visitor.fixup.modified = false;
      visitor.visit_code_block_objects(compiled);
      if (visitor.visit_embedded_literals(compiled)) {
        cell s = (cell)compiled;
        dirty_ranges.emplace_back(s, s + size);
        visitor.fixup.modified = true;
      }
      if (visitor.fixup.modified)
        code->write_barrier(compiled);
    };
    each_code_block(code_block_become_func);
    flush_icache_ranges(dirty_ranges);
    code->invalidate_call_graph();
  }
}

}
