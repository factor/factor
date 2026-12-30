namespace factor {

// Size sans alignment.
template <typename Fixup>
cell object::base_size(Fixup fixup) const {
  switch (type()) {
    case ARRAY_TYPE:
      return array_size((array*)this);
    case BIGNUM_TYPE:
      return array_size((bignum*)this);
    case BYTE_ARRAY_TYPE:
      return array_size((byte_array*)this);
    case STRING_TYPE:
      return string_size(string_capacity((string*)this));
    case TUPLE_TYPE: {
      tuple_layout* layout = (tuple_layout*)fixup.translate_data(
          untag<object>(((tuple*)this)->layout));
      return tuple_size(layout);
    }
    case QUOTATION_TYPE:
      return sizeof(quotation);
    case WORD_TYPE:
      return sizeof(word);
    case FLOAT_TYPE:
      return sizeof(boxed_float);
    case DLL_TYPE:
      return sizeof(dll);
    case ALIEN_TYPE:
      return sizeof(alien);
    case WRAPPER_TYPE:
      return sizeof(wrapper);
    case CALLSTACK_TYPE: {
      cell callstack_length = untag_fixnum(((callstack*)this)->length);
      return callstack_object_size(callstack_length);
    }
    default:
      critical_error("Invalid header in base_size", (cell)this);
      return 0;
  }
}

// Size of the object pointed to by an untagged pointer
template <typename Fixup>
cell object::size(Fixup fixup) const {
  if (free_p())
    return ((free_heap_block*)this)->size();
  return align(base_size(fixup), data_alignment);
}

inline cell object::size() const { return size(no_fixup()); }

// The number of slots (cells) in an object which should be scanned by
// the GC. The number can vary in arrays and tuples, in all other
// types the number is a constant.
template <typename Fixup>
inline cell object::slot_count(Fixup fixup) const {
  if (free_p())
    return 0;

  cell t = type();
  if (t == ARRAY_TYPE) {
    // capacity + n slots
    return 1 + array_capacity((array*)this);
  } else if (t == TUPLE_TYPE) {
    tuple_layout* layout = (tuple_layout*)fixup.translate_data(
        untag<object>(((tuple*)this)->layout));
    // layout + n slots
    return 1 + tuple_capacity(layout);
  } else {
    switch (t) {
      // these objects do not refer to other objects at all
      case FLOAT_TYPE:
      case BIGNUM_TYPE:
      case BYTE_ARRAY_TYPE:
      case CALLSTACK_TYPE: return 0;
      case QUOTATION_TYPE: return 3;
      case ALIEN_TYPE: return 2;
      case WRAPPER_TYPE: return 1;
      case STRING_TYPE: return 3;
      case WORD_TYPE: return 8;
      case DLL_TYPE: return 1;
      default:
        critical_error("Invalid header in slot_count", (cell)this);
        return 0; // can't happen
    }
  }
}

inline cell object::slot_count() const {
  return slot_count(no_fixup());
}

// Slot visitors iterate over the slots of an object, applying a functor to
// each one that is a non-immediate slot. The pointer is untagged first.
// The functor returns a new untagged object pointer. The return value may
// or may not equal the old one, however the new pointer receives the same
// tag before being stored back to the original location.

// Slots storing immediate values are left unchanged and the visitor does
// not inspect them.

// This is used by GC's copying, sweep and compact phases, and the
// implementation of the become primitive.

// Iteration is driven by visit_*() methods. Only one of them defines GC
// roots:
//  - visit_all_roots()

// Code block visitors iterate over sets of code blocks, applying a functor
// to each one. The functor returns a new code_block pointer, which may or
// may not equal the old one. This is stored back to the original location.

// This is used by GC's sweep and compact phases, and the implementation of
// the modify-code-heap primitive.

// Iteration is driven by visit_*() methods. Some of them define GC roots:
//  - visit_context_code_blocks()
//  - visit_callback_code_blocks()

template <typename Fixup> struct slot_visitor {
  factor_vm* parent;
  Fixup fixup;
  cell cards_scanned;
  cell decks_scanned;

  slot_visitor(factor_vm* parent, Fixup fixup)
  : parent(parent),
    fixup(fixup),
    cards_scanned(0),
    decks_scanned(0) {}

  cell visit_pointer(cell pointer);
  void visit_handle(cell* handle);
  void visit_object_array(cell* start, cell* end);
  bool visit_object_array_precise_aging(cell* start, cell* end,
                                        cell aging_start, cell aging_size);
  void visit_slots(object* ptr);
  void visit_stack_elements(segment* region, cell* top);
  void visit_all_roots();
  void visit_callstack_object(callstack* stack);
  void visit_call_frame_roots(cell frame_top, gc_info* info, cell callsite);
  void visit_callstack(context* ctx);
  void visit_context(context *ctx);
  void visit_object_code_block(object* obj);
  void visit_context_code_blocks();
  void visit_uninitialized_code_blocks();
  void visit_object(object* obj);
  void visit_mark_stack(std::vector<cell>* mark_stack);


  template <bool PreciseAging = false, typename SourceGeneration>
  void visit_cards(SourceGeneration* gen, card mask, card unmask,
                   cell aging_start = 0, cell aging_end = 0);


  template <typename TargetGeneration>
  void cheneys_algorithm(TargetGeneration* gen, cell scan);

  // Visits the data pointers in code blocks in the remembered set.
  void visit_code_heap_roots(std::vector<code_block*>* remembered_set);

  // Visits pointers embedded in instructions in code blocks.
  void visit_instruction_operands(code_block* block, cell rel_base);
  bool visit_embedded_literals(code_block* compiled);

  // Visits data pointers in code blocks.
  void visit_code_block_objects(code_block* compiled);
};

template <typename Fixup>
FACTOR_ALWAYS_INLINE cell slot_visitor<Fixup>::visit_pointer(cell pointer) {
  object* untagged = fixup.fixup_data(untag<object>(pointer));
  return RETAG(untagged, TAG(pointer));
}

template <typename Fixup>
FACTOR_ALWAYS_INLINE void slot_visitor<Fixup>::visit_handle(cell* handle) {
  cell value = *handle;
  if (!immediate_p(value)) {
    if constexpr (Fixup::deferred_range_mark) {
      if (TAG(value) == FLOAT_TYPE &&
          fixup.mark_tenured_float(untag<object>(value)))
        return;
    }
    cell forwarded = visit_pointer(value);
    if (forwarded != value)
      *handle = forwarded;
  }
}

template <typename Fixup>
inline void slot_visitor<Fixup>::visit_object_array(cell* start, cell* end) {
  while (start < end)
    visit_handle(start++);
}

// Fast inline aligned size for a non-free object (no fixup needed).
// Avoids out-of-line calls to object::size<no_fixup>() in hot GC & clone paths.
inline cell object_size_no_fixup(const object* obj, cell obj_type) {
  switch (obj_type) {
    case ARRAY_TYPE:
      return align(sizeof(array) + array_capacity((const array*)obj) * sizeof(cell),
                   data_alignment);
    case TUPLE_TYPE: {
      tuple_layout* lay = (tuple_layout*)UNTAG(((const tuple*)obj)->layout);
      return align(sizeof(tuple) + untag_fixnum(lay->size) * sizeof(cell),
                   data_alignment);
    }
    case STRING_TYPE:
      return align(sizeof(string) + untag_fixnum(((const string*)obj)->length),
                   data_alignment);
    case FLOAT_TYPE:
      return align(sizeof(boxed_float), data_alignment);
    case BYTE_ARRAY_TYPE:
      return align(sizeof(byte_array) + array_capacity((const byte_array*)obj),
                   data_alignment);
    case BIGNUM_TYPE:
      return align(sizeof(bignum) + array_capacity((const bignum*)obj) * sizeof(cell),
                   data_alignment);
    case QUOTATION_TYPE:
      return align(sizeof(quotation), data_alignment);
    case WORD_TYPE:
      return align(sizeof(word), data_alignment);
    case ALIEN_TYPE:
      return align(sizeof(alien), data_alignment);
    case WRAPPER_TYPE:
      return align(sizeof(wrapper), data_alignment);
    case DLL_TYPE:
      return align(sizeof(dll), data_alignment);
    case CALLSTACK_TYPE:
      return align(sizeof(callstack) + untag_fixnum(((const callstack*)obj)->length),
                   data_alignment);
    default:
      critical_error("Invalid header in object_size_no_fixup", (cell)obj);
      return 0;
  }
}

// Fused size + scannable slot range for a non-free object (no fixup needed).
// first_slot and slot_end are cell offsets from obj; slots [first_slot, slot_end)
// contain all pointer-bearing slots (skipping guaranteed-fixnum capacity/length).
inline void object_layout_no_fixup(object* obj, cell obj_type,
                                   cell& size, cell& first_slot,
                                   cell& slot_end) {
  switch (obj_type) {
    case ARRAY_TYPE: {
      cell cap = array_capacity((array*)obj);
      size = align(sizeof(array) + cap * sizeof(cell), data_alignment);
      first_slot = 2;
      slot_end = 2 + cap;
      return;
    }
    case TUPLE_TYPE: {
      tuple_layout* lay = (tuple_layout*)UNTAG(((tuple*)obj)->layout);
      cell tsz = untag_fixnum(lay->size);
      size = align(sizeof(tuple) + tsz * sizeof(cell), data_alignment);
      first_slot = 1;
      slot_end = 2 + tsz;
      return;
    }
    case BIGNUM_TYPE:
      size = align(sizeof(bignum) + array_capacity((bignum*)obj) * sizeof(cell),
                   data_alignment);
      first_slot = 1;
      slot_end = 1;
      return;
    case BYTE_ARRAY_TYPE:
      size = align(sizeof(byte_array) + array_capacity((byte_array*)obj),
                   data_alignment);
      first_slot = 1;
      slot_end = 1;
      return;
    case STRING_TYPE:
      size = align(sizeof(string) + untag_fixnum(((string*)obj)->length),
                   data_alignment);
      first_slot = 2;
      slot_end = 4;
      return;
    case CALLSTACK_TYPE:
      size = align(sizeof(callstack) + untag_fixnum(((callstack*)obj)->length),
                   data_alignment);
      first_slot = 1;
      slot_end = 1;
      return;
    case QUOTATION_TYPE:
      size = align(sizeof(quotation), data_alignment);
      first_slot = 1;
      slot_end = 4;
      return;
    case WORD_TYPE:
      size = align(sizeof(word), data_alignment);
      first_slot = 1;
      slot_end = 9;
      return;
    case FLOAT_TYPE:
      size = align(sizeof(boxed_float), data_alignment);
      first_slot = 1;
      slot_end = 1;
      return;
    case ALIEN_TYPE:
      size = align(sizeof(alien), data_alignment);
      first_slot = 1;
      slot_end = 3;
      return;
    case WRAPPER_TYPE:
      size = align(sizeof(wrapper), data_alignment);
      first_slot = 1;
      slot_end = 2;
      return;
    case DLL_TYPE:
      size = align(sizeof(dll), data_alignment);
      first_slot = 1;
      slot_end = 2;
      return;
    default:
      critical_error("Invalid header in object_layout_no_fixup", (cell)obj);
      size = 0;
      first_slot = 1;
      slot_end = 1;
      return;
  }
}

template <typename Fixup>
bool slot_visitor<Fixup>::visit_object_array_precise_aging(cell* start,
                                                           cell* end,
                                                           cell aging_start,
                                                           cell aging_size) {
  while (start < end) {
    cell value = *start;
    if (!immediate_p(value)) {
      cell forwarded = visit_pointer(value);
      if (forwarded != value) {
        *start = forwarded;
        // Forwarded from nursery into aging: guaranteed aging ref.
        visit_object_array(start + 1, end);
        return true;
      }
      if (((cell)untag<object>(forwarded) - aging_start) < aging_size) {
        visit_object_array(start + 1, end);
        return true;
      }
    }
    start++;
  }
  return false;
}

template <typename Fixup> void slot_visitor<Fixup>::visit_slots(object* obj) {
  if (obj->type() == CALLSTACK_TYPE)
    visit_callstack_object((callstack*)obj);
  else {
    cell* start = (cell*)obj + 1;
    cell* end = start + obj->slot_count(fixup);
    visit_object_array(start, end);
  }
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_stack_elements(segment* region, cell* top) {
  visit_object_array((cell*)region->start, top + 1);
}

template <typename Fixup> void slot_visitor<Fixup>::visit_all_roots() {
  FACTOR_FOR_EACH(parent->data_roots) {
    visit_handle(*iter);
  }
  FACTOR_FOR_EACH(parent->data_root_ranges) {
    visit_object_array(iter->first, iter->second);
  }
  fixnum jit_depth = atomic::load(&parent->current_jit_count);
  if (jit_depth > 0) {
    size_t limit = std::min((size_t)jit_depth, parent->jit_buffers.size());
    for (size_t ji = 0; ji < limit; ji++) {
      auto& scratch = parent->jit_buffers[ji];
      if (!scratch.parameters.empty()) {
        visit_object_array(scratch.parameters.data(),
                           scratch.parameters.data() + scratch.parameters.size());
      }
      if (!scratch.literals.empty()) {
        visit_object_array(scratch.literals.data(),
                           scratch.literals.data() + scratch.literals.size());
      }
    }
  }

  if (!parent->callbacks->live_stubs.empty()) {
    lazy_jit_writable_scope jit_writable;
    for (code_block* stub : parent->callbacks->live_stubs) {
      cell value = stub->owner;
      if (!immediate_p(value)) {
        cell forwarded = visit_pointer(value);
        if (forwarded != value) {
          jit_writable.ensure_writable();
          stub->owner = forwarded;
        }
      }
    }
  }

  FACTOR_FOR_EACH(parent->code->uninitialized_blocks) {
    visit_handle(&iter->second);
  }

  FACTOR_FOR_EACH(parent->samples) {
    visit_handle(&iter->thread);
  }

  visit_object_array(parent->special_objects,
                     parent->special_objects + special_object_count);

  FACTOR_FOR_EACH(parent->active_contexts) {
    visit_context(*iter);
  }

  // Keep cached context objects (OBJ_NAMESTACK, OBJ_CATCHSTACK, OBJ_CONTEXT)
  // on pooled unused contexts up to date across GC without touching their
  // stale stacks.
  FACTOR_FOR_EACH(parent->unused_contexts) {
    visit_object_array((*iter)->context_objects,
                       (*iter)->context_objects + context_object_count);
  }
}

// primitive_minor_gc() is invoked by inline GC checks, and it needs to
// visit spill slots which references objects in the heap.

// So for each call frame:
//  - trace roots in spill slots

template <typename Fixup> struct call_frame_slot_visitor {
  slot_visitor<Fixup>* visitor;

  call_frame_slot_visitor(slot_visitor<Fixup>* visitor)
      : visitor(visitor) {}

  // frame top -> [return address]
  //              [spill area]
  //              ...
  //              [entry_point]
  //              [size]

  void operator()(cell frame_top, cell size, code_block* owner, cell addr) {
    (void)size;
    cell return_address = owner->offset(addr);

    code_block* compiled =
        Fixup::translated_code_block_map ? owner
                                         : visitor->fixup.translate_code(owner);
    gc_info* info = compiled->block_gc_info();

    FACTOR_ASSERT(return_address < compiled->size());
    cell callsite = info->return_address_index(return_address);
    if (callsite == (cell)-1)
      return;

#ifdef DEBUG_GC_MAPS
    FACTOR_PRINT("call frame code block " << compiled << " with offset "
                 << return_address);
#endif
    visitor->visit_call_frame_roots(frame_top, info, callsite);
  }
};

template <typename Fixup>
void slot_visitor<Fixup>::visit_call_frame_roots(cell frame_top, gc_info* info,
                                                 cell callsite) {
  cell* stack_pointer = (cell*)frame_top;
  uint8_t* bitmap = info->gc_info_bitmap();

  // Subtract old value of base pointer from every derived pointer.
  for (cell spill_slot = 0; spill_slot < info->derived_root_count;
       spill_slot++) {
    uint32_t base_pointer = info->lookup_base_pointer(callsite, spill_slot);
    if (base_pointer != (uint32_t)-1) {
#ifdef DEBUG_GC_MAPS
      FACTOR_PRINT("visiting derived root " << spill_slot
                   << " with base pointer " << base_pointer);
#endif
      stack_pointer[spill_slot] -= stack_pointer[base_pointer];
    }
  }

  auto restore_derived_roots = [&]() {
    for (cell spill_slot = 0; spill_slot < info->derived_root_count;
         spill_slot++) {
      uint32_t base_pointer = info->lookup_base_pointer(callsite, spill_slot);
      if (base_pointer != (uint32_t)-1)
        stack_pointer[spill_slot] += stack_pointer[base_pointer];
    }
  };

  // Update all GC roots, including base pointers.
  cell callsite_gc_roots = info->callsite_gc_roots(callsite);
  try {
    for (cell spill_slot = 0; spill_slot < info->gc_root_count; spill_slot++) {
      if (bitmap_p(bitmap, callsite_gc_roots + spill_slot)) {
#ifdef DEBUG_GC_MAPS
        FACTOR_PRINT("visiting GC root " << spill_slot);
#endif
        visit_handle(stack_pointer + spill_slot);
      }
    }
  } catch (...) {
    // A copying collection can run out of space after forwarding only some
    // bases. Restore pointers using their current bases before GC retries.
    restore_derived_roots();
    throw;
  }
  restore_derived_roots();
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_callstack_object(callstack* stack) {
  call_frame_slot_visitor<Fixup> call_frame_visitor(this);
  parent->iterate_callstack_object(stack, call_frame_visitor, fixup);
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_callstack(context* ctx) {
  call_frame_slot_visitor<Fixup> call_frame_visitor(this);
  if constexpr (std::is_base_of<no_fixup, Fixup>::value) {
    cell top = ctx->callstack_top;
    cell bottom = ctx->callstack_bottom;
    code_heap* ch = parent->code;
    uint32_t epoch = ch->callsite_cache_epoch;
    while (top < bottom) {
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
      cell addr = *(cell*)(top + FRAME_RETURN_ADDRESS);
#else
      cell addr = *(cell*)top;
#endif
      FACTOR_ASSERT(addr != 0);
      cell slot = ((addr >> 2) ^ (addr >> 11)) & (code_heap::callsite_cache_size - 1);
      auto& entry = ch->callsite_cache[slot];
      gc_info* info;
      cell callsite;
#if !defined(FACTOR_ARM64) && !defined(FACTOR_RISCV64) && !defined(FACTOR_RISCV32)
      cell frame_size;
#endif
      if (entry.addr == addr && entry.epoch == epoch) {
        fixup.translate_code(entry.owner);
        info = entry.info;
        callsite = (entry.callsite == (uint32_t)-1) ? (cell)-1 : (cell)entry.callsite;
#if !defined(FACTOR_ARM64) && !defined(FACTOR_RISCV64) && !defined(FACTOR_RISCV32)
        frame_size = entry.frame_size;
#endif
      } else {
        code_block* owner = ch->code_block_for_address(addr);
        fixup.translate_code(owner);
        info = owner->block_gc_info();
        cell return_address = owner->offset(addr);
        FACTOR_ASSERT(return_address < owner->size());
        callsite = info->return_address_index(return_address);
        entry.addr = addr;
        entry.owner = owner;
        entry.info = info;
        entry.callsite = (callsite == (cell)-1) ? (uint32_t)-1 : (uint32_t)callsite;
#if !defined(FACTOR_ARM64) && !defined(FACTOR_RISCV64) && !defined(FACTOR_RISCV32)
        frame_size = owner->stack_frame_size_for_address(addr);
        entry.frame_size = frame_size;
#endif
        entry.epoch = epoch;
      }
      if (callsite != (cell)-1)
        visit_call_frame_roots(top, info, callsite);
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
      top = *(cell*)top;
#else
      top += frame_size;
#endif
    }
    FACTOR_ASSERT(top == bottom);
    return;
  }
  parent->iterate_callstack(ctx, call_frame_visitor, fixup);
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_context(context* ctx) {
  visit_callstack(ctx);

  cell ds_ptr = ctx->datastack;
  cell rs_ptr = ctx->retainstack;
  segment* ds_seg = ctx->datastack_seg;
  segment* rs_seg = ctx->retainstack_seg;
  visit_stack_elements(ds_seg, (cell*)ds_ptr);
  visit_stack_elements(rs_seg, (cell*)rs_ptr);
  visit_object_array(ctx->context_objects,
                     ctx->context_objects + context_object_count);

  // Clear out the space not visited with a known pattern. That makes
  // it easier to see if uninitialized reads are made.
  ctx->fill_stack_seg(ds_ptr, ds_seg, 0xbaadbadd);
  ctx->fill_stack_seg(rs_ptr, rs_seg, 0xdaabdabb);
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_code_block_objects(code_block* compiled) {
  visit_handle(&compiled->owner);
  visit_handle(&compiled->parameters);
  visit_handle(&compiled->relocation);
}

// Returns true if any embedded literal was actually rewritten, so callers
// can skip the icache flush for blocks whose instructions did not change.
template <typename Fixup>
bool slot_visitor<Fixup>::visit_embedded_literals(code_block* compiled) {
  if (parent->code->uninitialized_p(compiled))
    return false;

  bool modified = false;
  auto update_literal_refs = [&](instruction_operand op) {
    if (op.rel.type() == RT_LITERAL) {
      cell value = op.load_value(op.pointer);
      if (!immediate_p(value)) {
        cell forwarded = visit_pointer(value);
        if (forwarded != value) {
          op.store_value(forwarded);
          modified = true;
        }
      }
    }
  };
  compiled->each_instruction_operand(update_literal_refs);
  return modified;
}

template <typename Fixup> struct call_frame_code_block_visitor {
  Fixup fixup;

  call_frame_code_block_visitor(Fixup fixup) : fixup(fixup) {}

  void operator()(cell frame_top, cell size, code_block* owner, cell addr) {
    (void)size;
    code_block* compiled =
        Fixup::translated_code_block_map ? owner : fixup.fixup_code(owner);
    cell fixed_addr = compiled->address_for_offset(owner->offset(addr));

    *(cell*)(frame_top + FRAME_RETURN_ADDRESS) = fixed_addr;
  }
};

template <typename Fixup>
void slot_visitor<Fixup>::visit_object_code_block(object* obj) {
  switch (obj->type()) {
    case WORD_TYPE: {
      word* w = (word*)obj;
      if (w->entry_point)
        w->entry_point = fixup.fixup_code(w->code())->entry_point();
      break;
    }
    case QUOTATION_TYPE: {
      quotation* q = (quotation*)obj;
      if (q->entry_point)
        q->entry_point = fixup.fixup_code(q->code())->entry_point();
      break;
    }
    case CALLSTACK_TYPE: {
      callstack* stack = (callstack*)obj;
      call_frame_code_block_visitor<Fixup> call_frame_visitor(fixup);
      parent->iterate_callstack_object(stack, call_frame_visitor, fixup);
      break;
    }
  }
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_context_code_blocks() {
  call_frame_code_block_visitor<Fixup> call_frame_visitor(fixup);
  FACTOR_FOR_EACH(parent->active_contexts) {
    parent->iterate_callstack(*iter, call_frame_visitor, fixup);
  }
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_uninitialized_code_blocks() {
  if (parent->code->uninitialized_blocks.empty())
    return;
  std::map<code_block*, cell> new_uninitialized_blocks;
  FACTOR_FOR_EACH(parent->code->uninitialized_blocks) {
    new_uninitialized_blocks.insert(
        std::make_pair(fixup.fixup_code(iter->first), iter->second));
  }
  parent->code->uninitialized_blocks.swap(new_uninitialized_blocks);
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_object(object *ptr) {
  visit_slots(ptr);
  if (ptr->type() == ALIEN_TYPE)
    ((alien*)ptr)->update_address();
}

// Pops items from the mark stack and visits them until the stack is
// empty. Used when doing a full collection and when collecting to
// tenured space.
template <typename Fixup>
void slot_visitor<Fixup>::visit_mark_stack(std::vector<cell>* mark_stack) {
  mark_bits* tenured_state =
      Fixup::deferred_range_mark ? &parent->data->tenured->state : NULL;
  mark_bits* code_state =
      Fixup::deferred_range_mark ? &parent->code->allocator->state : NULL;
  const cell t_start = Fixup::deferred_range_mark ? tenured_state->start : 0;
  const cell t_size = Fixup::deferred_range_mark ? tenured_state->size : 0;
  cell* const t_marked = Fixup::deferred_range_mark ? tenured_state->marked : NULL;
  std::vector<std::pair<cell, cell>> dirty_code_ranges;

  // Small FIFO prefetch ring hides DRAM/L3 pointer-chasing latency even when
  // popped objects immediately push new children onto the LIFO mark_stack.
  static const size_t pf_cap = 16;
  static const size_t pf_mask = pf_cap - 1;
  cell pf_buf[pf_cap];
  size_t pf_head = 0;
  size_t pf_tail = 0;

  while (true) {
    while ((pf_tail - pf_head) < pf_cap && !mark_stack->empty()) {
      cell p = mark_stack->back();
      mark_stack->pop_back();
#if defined(__GNUC__) || defined(__clang__)
      __builtin_prefetch((const void*)(p & ~(cell)1));
#endif
      pf_buf[pf_tail++ & pf_mask] = p;
    }
    if (pf_head == pf_tail)
      break;
    cell ptr = pf_buf[pf_head++ & pf_mask];

    if (ptr & 1) {
      code_block* compiled = (code_block*)(ptr - 1);
      if constexpr (Fixup::deferred_range_mark) {
        cell csize = compiled->size();
        if (csize > data_alignment) {
          code_state->set_marked_p((cell)compiled + data_alignment,
                                   csize - data_alignment);
        }
        visit_handle(&compiled->owner);
        visit_handle(&compiled->parameters);
        // Relocation is always a pointer-free byte_array (or f). If tenured,
        // mark its full bit range inline instead of pushing onto mark_stack,
        // since we immediately read it below while it is hot in L1.
        cell rel_val = compiled->relocation;
        if (to_boolean(rel_val)) {
          cell rel_untagged = UNTAG(rel_val);
          if (FACTOR_LIKELY((rel_untagged - t_start) < t_size)) {
            if (tenured_state->test_and_set_start_bit(rel_untagged)) {
              cell rel_size = ((byte_array*)rel_untagged)->size();
              if (rel_size > data_alignment) {
                tenured_state->set_marked_p(rel_untagged + data_alignment,
                                            rel_size - data_alignment);
              }
            }
          } else {
            compiled->relocation = visit_pointer(rel_val);
          }
        }
      } else {
        visit_code_block_objects(compiled);
      }
      if (!parent->code->uninitialized_p(compiled)) {
        bool modified = false;
        auto visit_embedded = [&](instruction_operand op) {
          relocation_type type = op.rel.type();
          if (type == RT_LITERAL) {
            cell value = op.load_value(op.pointer);
            if (!immediate_p(value)) {
              cell forwarded = visit_pointer(value);
              if (forwarded != value) {
                op.store_value(forwarded);
                modified = true;
              }
            }
          } else if (type == RT_ENTRY_POINT ||
                     type == RT_ENTRY_POINT_PIC ||
                     type == RT_ENTRY_POINT_PIC_TAIL) {
            code_block* old_block = op.load_code_block();
            code_block* new_block = fixup.fixup_code(old_block);
            if (new_block != old_block) {
              op.store_value(new_block->entry_point());
              modified = true;
            }
          }
        };
        compiled->each_instruction_operand(visit_embedded);
        if (modified) {
          cell s = (cell)compiled;
          dirty_code_ranges.emplace_back(s, s + compiled->size());
        }
      }
    } else {
      object* obj = (object*)ptr;
      cell obj_type = obj->type();
      cell size, first_slot, slot_end;
      object_layout_no_fixup(obj, obj_type, size, first_slot, slot_end);

      if constexpr (Fixup::deferred_range_mark) {
        if (size > data_alignment) {
          cell start_line = (ptr + data_alignment - t_start) / data_alignment;
          cell nlines = (size - data_alignment) / data_alignment;
          cell word_idx = start_line / mark_bits_granularity;
          cell bit_off = start_line & mark_bits_mask;
          if (FACTOR_LIKELY(bit_off + nlines <= mark_bits_granularity)) {
            cell mask = (nlines == mark_bits_granularity)
                            ? ~(cell)0
                            : (((cell)1 << nlines) - 1) << bit_off;
            t_marked[word_idx] |= mask;
          } else {
            tenured_state->set_bitmap_range(t_marked, ptr + data_alignment,
                                            size - data_alignment);
          }
        }
      }

      if (obj_type == CALLSTACK_TYPE) {
        callstack* stack = (callstack*)obj;
        visit_callstack_object(stack);
        if (Fixup::visits_code_blocks) {
          call_frame_code_block_visitor<Fixup> call_frame_visitor(fixup);
          parent->iterate_callstack_object(stack, call_frame_visitor, fixup);
        }
      } else {
        if (slot_end > first_slot) {
          cell* base = (cell*)obj;
          if constexpr (Fixup::deferred_range_mark) {
            cell* scan = base + first_slot;
            cell* scan_end = base + slot_end;
            for (; scan < scan_end; scan++) {
              cell value = *scan;
              if (immediate_p(value))
                continue;
              cell untagged = UNTAG(value);
              cell off = untagged - t_start;
              if (FACTOR_LIKELY(off < t_size)) {
                cell line = off / data_alignment;
                cell word_idx = line / mark_bits_granularity;
                cell bit_mask = (cell)1 << (line & mark_bits_mask);
                cell w = t_marked[word_idx];
                if (!(w & bit_mask)) {
                  t_marked[word_idx] = w | bit_mask;
                  if (TAG(value) != FLOAT_TYPE)
                    mark_stack->push_back(untagged);
                }
              } else {
                cell forwarded = visit_pointer(value);
                if (forwarded != value)
                  *scan = forwarded;
              }
            }
          } else {
            visit_object_array(base + first_slot, base + slot_end);
          }
        }
        if (obj_type == ALIEN_TYPE) {
          ((alien*)obj)->update_address();
        } else if (Fixup::visits_code_blocks) {
          if (obj_type == WORD_TYPE) {
            word* w = (word*)obj;
            if (w->entry_point)
              w->entry_point = fixup.fixup_code(w->code())->entry_point();
          } else if (obj_type == QUOTATION_TYPE) {
            quotation* q = (quotation*)obj;
            if (q->entry_point)
              q->entry_point = fixup.fixup_code(q->code())->entry_point();
          }
        }
      }
    }
  }
  flush_icache_ranges(dirty_code_ranges);
}

// Visits the instruction operands in a code block. If the operand is
// a pointer to a code block or data object, then the fixup is applied
// to it. Otherwise, if it is an external addess, that address is
// recomputed. If it is an untagged number literal (RT_UNTAGGED) or an
// immediate value, then nothing is done with it.
template <typename Fixup>
void slot_visitor<Fixup>::visit_instruction_operands(code_block* block,
                                                     cell rel_base) {
  if (parent->code->uninitialized_p(block))
    return;
  bool block_moved = (rel_base != block->entry_point());
  auto visit_func = [&](instruction_operand op) {
    relocation_type rtype = op.rel.type();
    switch (rtype) {
      case RT_LITERAL: {
        cell old_value = op.load_value(rel_base + op.rel.offset());
        if (!immediate_p(old_value)) {
          cell new_value = visit_pointer(old_value);
          if (new_value != old_value || (block_moved && op.rel.relative_p()))
            op.store_value(new_value);
        }
        break;
      }
      case RT_ENTRY_POINT:
      case RT_ENTRY_POINT_PIC:
      case RT_ENTRY_POINT_PIC_TAIL:
      case RT_HERE: {
        cell old_value = op.load_value(rel_base + op.rel.offset());
        cell offset = TAG(old_value);
        code_block* compiled = (code_block*)UNTAG(old_value);
        cell new_value = RETAG(fixup.fixup_code(compiled), offset);
        if (new_value != old_value || (block_moved && op.rel.relative_p()))
          op.store_value(new_value);
        break;
      }
      case RT_UNTAGGED:
        break;
      case RT_DLSYM: {
        if (Fixup::translated_code_block_map) {
          op.store_value(parent->compute_external_address(op));
        } else if (block_moved && op.rel.relative_p()) {
          // External C symbol addresses do not change during compaction;
          // re-store the already-resolved address to update PC-relative offsets.
          op.store_value(op.load_value(rel_base + op.rel.offset()));
        }
        break;
      }
      default:
        if (Fixup::translated_code_block_map ||
            (block_moved && (rtype == RT_THIS || op.rel.relative_p())))
          op.store_value(parent->compute_external_address(op));
        break;
    }
  };
  block->each_instruction_operand(visit_func);
}

template <typename Fixup>
template <bool PreciseAging, typename SourceGeneration>
void slot_visitor<Fixup>::visit_cards(SourceGeneration* gen,
                                      card mask, card unmask,
                                      cell aging_start, cell aging_end) {
  card_deck* decks = parent->data->decks;
  card_deck* cards = parent->data->cards;
  cell heap_base = parent->data->start;

  cell first_deck = (gen->start - heap_base) / deck_size;
  cell last_deck = (gen->end - heap_base) / deck_size;
  cell gen_start_card = (gen->start - heap_base) / card_size;
  cell aging_size = PreciseAging ? (aging_end - aging_start) : 0;

  // Cached object bounds across consecutive dirty cards (fast path for large
  // spanning objects like arrays and tuples).
  cell cached_start = 0;
  cell cached_end = 0;
  cell cached_slots_end = 0;
  bool cached_is_callstack = false;

  const uint64_t mask_word = (uint64_t)mask * 0x0101010101010101ULL;
  const uint64_t aging_mask_word =
      (uint64_t)card_points_to_aging * 0x0101010101010101ULL;

  cell di = first_deck;
  while (di < last_deck) {
    // Skip clean 16-deck and 8-deck chunks in the outer deck loop.
    while (di + 16 <= last_deck) {
      uint64_t w0, w1;
      memcpy(&w0, &decks[di], sizeof(w0));
      memcpy(&w1, &decks[di + 8], sizeof(w1));
      if (((w0 | w1) & mask_word) != 0)
        break;
      di += 16;
    }
    if (di >= last_deck)
      break;
    if (di + 8 <= last_deck) {
      uint64_t w;
      memcpy(&w, &decks[di], sizeof(w));
      uint64_t m = w & mask_word;
      if (m == 0) {
        di += 8;
        continue;
      }
#if defined(__BYTE_ORDER__) && (__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__)
      di += (cell)(__builtin_ctzll(m) >> 3);
#endif
    }

    if (decks[di] & mask) {
      decks[di] &= ~unmask;
      decks_scanned++;

      cell first_card = cards_per_deck * di;
      cell last_card = first_card + cards_per_deck;
      bool deck_has_aging = false;

      // cards_per_deck (1024) is a multiple of 8; skip clean 8-card chunks.
      for (cell ci = first_card; ci < last_card; ci += 8) {
        uint64_t word;
        memcpy(&word, &cards[ci], sizeof(word));
        uint64_t dirty = word & mask_word;
        if (dirty == 0) {
          if (PreciseAging && (word & aging_mask_word) != 0)
            deck_has_aging = true;
          continue;
        }
        // Check if any non-dirty card in this 8-card word retains aging bit
        // (mask == card_points_to_nursery == 0x80, card_points_to_aging == 0x40).
        if (PreciseAging &&
            ((~(word >> 1)) & word & aging_mask_word) != 0) {
          deck_has_aging = true;
        }

#if defined(__BYTE_ORDER__) && (__BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__)
        FACTOR_ASSERT((mask & (mask - 1)) == 0);
        while (dirty != 0) {
          cell j = (cell)(__builtin_ctzll(dirty) >> 3);
          dirty &= dirty - 1;
          cell idx = ci + j;
#else
        for (cell j = 0; j < 8; j++) {
          cell idx = ci + j;
          if (!(cards[idx] & mask))
            continue;
#endif

          if (!PreciseAging)
            cards[idx] &= ~unmask;
          cards_scanned++;

          cell start_addr = heap_base + idx * card_size;
          cell end_addr = start_addr + card_size;
          bool has_aging_ref = false;

          // Spanning-object fast path: single cached object covers entire card.
          if (cached_start != 0 && cached_start < start_addr &&
              cached_end >= end_addr) {
            if (cached_is_callstack) {
              // Whole callstack was already visited when first encountered;
              // conservatively retain aging mark across all spanned cards.
              has_aging_ref = true;
            } else if (cached_slots_end > start_addr) {
              cell* scan_start = (cell*)start_addr;
              cell* scan_end =
                  (cell*)std::min(cached_slots_end, end_addr);
              if (PreciseAging) {
                has_aging_ref = visit_object_array_precise_aging(
                    scan_start, scan_end, aging_start, aging_size);
              } else {
                visit_object_array(scan_start, scan_end);
              }
            }
            if (PreciseAging) {
              if (has_aging_ref) {
                cards[idx] = card_points_to_aging;
                deck_has_aging = true;
              } else {
                cards[idx] = 0;
              }
            }
            continue;
          }

          cell start;
          if (cached_start != 0 && cached_end > start_addr) {
            start = cached_start;
          } else if (cached_start != 0 && cached_end == start_addr) {
            start = gen->next_allocated_object_after(cached_end);
          } else {
            gc_event* event =
                (parent && parent->current_gc) ? parent->current_gc->event : NULL;
            cell init_ns = gen->ensure_starts_valid(event != NULL);
            if (FACTOR_UNLIKELY(init_ns != 0) && event)
              event->starts_init_time += init_ns;
            start = gen->starts.find_object_containing_card(
                idx - gen_start_card);
          }

          if (!start) {
            if (PreciseAging) {
              cards[idx] = 0;
              if (!deck_has_aging)
                decks[di] &= ~card_points_to_aging;
            }
            // At end of generation, no need to scan more cards.
            return;
          }

          while (start && start < end_addr) {
            object* obj = (object*)start;
            cell obj_size;
            cell obj_end;
            cell slots_end = start + sizeof(cell);
            bool is_callstack = false;
            if (obj->free_p()) {
              obj_size = ((free_heap_block*)obj)->size();
              obj_end = start + obj_size;
            } else {
              cell obj_type = obj->type();
              cell first_slot, slot_end;
              object_layout_no_fixup(obj, obj_type, obj_size, first_slot,
                                     slot_end);
              obj_end = start + obj_size;
              // Skip objects that end before this dirty card (preceding clean card).
              if (obj_end <= start_addr) {
                start = gen->next_allocated_object_after(obj_end);
                continue;
              }
              if (obj_type == CALLSTACK_TYPE) {
                is_callstack = true;
                // Avoid re-scanning if this callstack started on an earlier dirty card.
                if (start != cached_start || !cached_is_callstack)
                  visit_callstack_object((callstack*)start);
                has_aging_ref = true;
              } else {
                slots_end = start + slot_end * sizeof(cell);
                if (slot_end > first_slot && slots_end > start_addr) {
                  cell* scan_start =
                      std::max((cell*)start + first_slot, (cell*)start_addr);
                  cell* scan_end =
                      std::min((cell*)slots_end, (cell*)end_addr);
                  if (scan_start < scan_end) {
                    if (PreciseAging) {
                      if (visit_object_array_precise_aging(
                              scan_start, scan_end, aging_start, aging_size))
                        has_aging_ref = true;
                    } else {
                      visit_object_array(scan_start, scan_end);
                    }
                  }
                }
                if (obj_type == ALIEN_TYPE) {
                  ((alien*)start)->update_address();
                }
              }
            }

            cached_start = start;
            cached_end = obj_end;
            cached_slots_end = slots_end;
            cached_is_callstack = is_callstack;

            if (obj_end >= end_addr)
              break;
            start = gen->next_allocated_object_after(obj_end);
          }

          if (PreciseAging) {
            if (has_aging_ref) {
              cards[idx] = card_points_to_aging;
              deck_has_aging = true;
            } else {
              cards[idx] = 0;
            }
          }

          if (!start) {
            if (PreciseAging && !deck_has_aging)
              decks[di] &= ~card_points_to_aging;
            // At end of generation, no need to scan more cards.
            return;
          }
        }
      }

      if (PreciseAging && !deck_has_aging)
        decks[di] &= ~card_points_to_aging;
    }
    di++;
  }
}

template <typename Fixup>
void slot_visitor<Fixup>::visit_code_heap_roots(std::vector<code_block*>* remembered_set) {
  if (remembered_set->empty())
    return;
  jit_writable_scope jit_writable;
  std::vector<std::pair<cell, cell>> dirty_ranges;
  for (code_block* compiled : *remembered_set) {
    if (compiled->free_p())
      continue;
    // visit_code_block_objects only touches header cells (owner, parameters,
    // relocation), which are data reads, so only instruction changes from
    // embedded literals require an icache flush.
    visit_code_block_objects(compiled);
    if (visit_embedded_literals(compiled)) {
      cell s = (cell)compiled;
      dirty_ranges.emplace_back(s, s + compiled->size());
    }
  }
  flush_icache_ranges(dirty_ranges);
}

template <typename Fixup>
template <typename TargetGeneration>
void slot_visitor<Fixup>::cheneys_algorithm(TargetGeneration* gen, cell scan) {
  while (scan && scan < gen->here) {
    object* obj = (object*)scan;
    cell obj_type = obj->type();
    cell size, first_slot, slot_end;
    object_layout_no_fixup(obj, obj_type, size, first_slot, slot_end);
    if (obj_type == CALLSTACK_TYPE) {
      visit_callstack_object((callstack*)obj);
    } else {
      if (slot_end > first_slot) {
        cell* base = (cell*)obj;
        visit_object_array(base + first_slot, base + slot_end);
      }
      if (obj_type == ALIEN_TYPE)
        ((alien*)obj)->update_address();
    }
    scan += size;
  }
}

}
