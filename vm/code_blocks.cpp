#include "master.hpp"

namespace factor {

cell code_block_owner(code_block* compiled) {
  cell owner = compiled->owner;

  // Cold generic word call sites point to quotations that call the
  // inline-cache-miss and inline-cache-miss-tail primitives.
  if (TAG(owner) != QUOTATION_TYPE)
    return owner;

  quotation* quot = untag<quotation>(owner);
  array* elements = untag<array>(quot->array);

  FACTOR_ASSERT(array_capacity(elements) == 5);
  wrapper* wrap = untag<wrapper>(array_nth(elements, 0));
  return wrap->object;
}

static cell compute_entry_point_address(cell obj) {
  switch (TAG(obj)) {
    case WORD_TYPE:
      return untag<word>(obj)->entry_point;
    case QUOTATION_TYPE:
      return untag<quotation>(obj)->entry_point;
    default:
      critical_error("Expected word or quotation", obj);
      return 0;
  }
}

static cell compute_here_address(cell arg, cell offset, code_block* compiled) {
  fixnum n = untag_fixnum(arg);
  if (n >= 0)
    return compiled->entry_point() + offset + n;
  return compiled->entry_point() - n;
}

cell code_block::owner_quot() const {
  if (type() != CODE_BLOCK_OPTIMIZED && TAG(owner) == WORD_TYPE)
    return untag<word>(owner)->def;
  return owner;
}

// If the code block is an unoptimized quotation, we can calculate the
// scan offset. In all other cases -1 is returned.
// Allocates memory (quot_code_offset_to_scan)
cell code_block::scan(factor_vm* vm, cell addr) const {
  if (type() != CODE_BLOCK_UNOPTIMIZED) {
    return tag_fixnum(-1);
  }

  cell ptr = owner;
  if (TAG(ptr) == WORD_TYPE)
    ptr = untag<word>(ptr)->def;
  if (TAG(ptr) != QUOTATION_TYPE)
    return tag_fixnum(-1);
  cell ofs = offset(addr);
  return tag_fixnum(vm->quot_code_offset_to_scan(ptr, ofs));
}

cell factor_vm::compute_entry_point_pic_address(word* w, cell tagged_quot) {
  if (!to_boolean(tagged_quot) || max_pic_size == 0)
    return w->entry_point;
  quotation* q = untag<quotation>(tagged_quot);
  if (quotation_compiled_p(q))
    return q->entry_point;
  return w->entry_point;
}

cell factor_vm::compute_entry_point_pic_address(cell w_) {
  tagged<word> w(w_);
  return compute_entry_point_pic_address(w.untagged(), w->pic_def);
}

cell factor_vm::compute_entry_point_pic_tail_address(cell w_) {
  tagged<word> w(w_);
  return compute_entry_point_pic_address(w.untagged(), w->pic_tail_def);
}

// Relocate new code blocks completely; updating references to literals,
// dlsyms, and words. For all other words in the code heap, we only need
// to update references to other words, without worrying about literals
// or dlsyms.
// Returns true if the PIC references any word in the set, either as a
// literal (the generic word pushed for the miss handler) or as the owner of
// a called code block (a cached method). Such a PIC may dispatch stale
// methods after the redefinition, so it must be thrown away.
bool factor_vm::pic_references_words(code_block* compiled,
                                     const redefined_word_set& words) {
  if (!to_boolean(compiled->relocation))
    return false;
  byte_array* rels = untag<byte_array>(compiled->relocation);
  cell index = 0;
  cell length = array_capacity(rels) / sizeof(relocation_entry);
  relocation_entry* entries = rels->data<relocation_entry>();
  for (cell i = 0; i < length; i++) {
    relocation_entry rel = entries[i];
    switch (rel.type()) {
      case RT_LITERAL: {
        instruction_operand op(rel, compiled, index);
        cell value = op.load_value(op.pointer);
        if (TAG(value) == WORD_TYPE && words.contains(value))
          return true;
        break;
      }
      case RT_ENTRY_POINT:
      case RT_ENTRY_POINT_PIC:
      case RT_ENTRY_POINT_PIC_TAIL: {
        instruction_operand op(rel, compiled, index);
        cell owner = op.load_code_block()->owner;
        if (TAG(owner) == WORD_TYPE && words.contains(owner))
          return true;
        break;
      }
      default:
        break;
    }
    index += rel.number_of_parameters();
  }
  return false;
}

bool factor_vm::update_word_references(
    code_block* compiled,
    bool reset_inline_caches,
    const std::unordered_set<code_block*>* stale_pics,
    const redefined_word_set* redefined_words,
    bool flush_icache_p,
    cell* dirty_start_out,
    cell* dirty_end_out) {
  // Most blocks already point at the correct entry points, so only store
  // when the value changes and only flush the icache when a store happened.
  bool modified = false;
  cell min_dirty = ~(cell)0;
  cell max_dirty = 0;
  bool record_edges = code->call_graph_valid;
  auto store_if_changed = [&](instruction_operand& op, fixnum old_val, cell value,
                              bool maybe_cold_pic) {
    if (old_val != (fixnum)value) {
      op.store_value(value);
      modified = true;
      cell op_start = op.pointer - op.store_byte_width();
      cell op_end = op.pointer;
      if (op_start < min_dirty)
        min_dirty = op_start;
      if (op_end > max_dirty)
        max_dirty = op_end;
      if (record_edges && value != 0)
        code->record_call_edge(((code_block*)value) - 1, compiled,
                               maybe_cold_pic);
    }
  };
  // With a stale_pics set (selective invalidation), a call site is reset
  // when its target PIC is in stale_pics (or is not a PIC). Invalidated PICs
  // are freed after this pass finishes so dest->owner is always read live.
  bool selective = (stale_pics != NULL);
  bool has_stale_pics = selective && !stale_pics->empty();
  auto visit_func = [&](instruction_operand op) {

    switch (op.rel.type()) {
      case RT_ENTRY_POINT: {
        fixnum old_val = op.load_value(op.pointer);
        code_block* dest = ((code_block*)old_val) - 1;
        cell owner = dest->owner;
        if (to_boolean(owner)) {
          if (redefined_words && TAG(owner) == WORD_TYPE &&
              !redefined_words->contains(owner))
            break;
          store_if_changed(op, old_val, compute_entry_point_address(owner),
                           false);
        }
        break;
      }
      case RT_ENTRY_POINT_PIC: {
        fixnum old_val = op.load_value(op.pointer);
        code_block* dest = ((code_block*)old_val) - 1;
        bool is_pic = dest->pic_p();
        if (!is_pic ||
            (selective ? (has_stale_pics && stale_pics->count(dest) > 0)
                       : reset_inline_caches)) {
          cell owner = code_block_owner(dest);
          if (to_boolean(owner)) {
            if (!is_pic && redefined_words && TAG(owner) == WORD_TYPE &&
                !redefined_words->contains(owner))
              break;
            store_if_changed(op, old_val, compute_entry_point_pic_address(owner),
                             true);
          }
        }
        break;
      }
      case RT_ENTRY_POINT_PIC_TAIL: {
        fixnum old_val = op.load_value(op.pointer);
        code_block* dest = ((code_block*)old_val) - 1;
        bool is_pic = dest->pic_p();
        if (!is_pic ||
            (selective ? (has_stale_pics && stale_pics->count(dest) > 0)
                       : reset_inline_caches)) {
          cell owner = code_block_owner(dest);
          if (to_boolean(owner)) {
            if (!is_pic && redefined_words && TAG(owner) == WORD_TYPE &&
                !redefined_words->contains(owner))
              break;
            store_if_changed(op, old_val,
                             compute_entry_point_pic_tail_address(owner), true);
          }
        }
        break;
      }
      default:
        break;
    }
  };
  compiled->each_instruction_operand(visit_func);
  if (modified) {
    if (dirty_start_out)
      *dirty_start_out = min_dirty;
    if (dirty_end_out)
      *dirty_end_out = max_dirty;
    if (flush_icache_p)
      factor::flush_icache(min_dirty, max_dirty - min_dirty);
  }
  return modified;
}

struct internal_vm_symbol {
  const char* name;
  cell addr;
};

static cell lookup_internal_vm_symbol(const char* name) {
  static const std::vector<internal_vm_symbol> table = []() {
    std::vector<internal_vm_symbol> syms = {
#define PRIM_ENTRY(n) {"primitive_" #n, (cell)&factor::primitive_##n},
        EACH_PRIMITIVE(PRIM_ENTRY)
#undef PRIM_ENTRY
#define ALIEN_PRIM_ENTRY(n, type, from, to)                              \
  {"primitive_alien_" #n, (cell)&factor::primitive_alien_##n},           \
      {"primitive_set_alien_" #n, (cell)&factor::primitive_set_alien_##n},
            EACH_ALIEN_PRIMITIVE(ALIEN_PRIM_ENTRY)
#undef ALIEN_PRIM_ENTRY
                {"begin_callback", (cell)&factor::begin_callback},
        {"delete_context", (cell)&factor::delete_context},
        {"divide_by_zero", (cell)&factor::divide_by_zero},
        {"end_callback", (cell)&factor::end_callback},
        {"err_no", (cell)&factor::err_no},
        {"factor_memcpy", (cell)&factor::factor_memcpy},
        {"from_signed_4", (cell)&factor::from_signed_4},
        {"from_signed_8", (cell)&factor::from_signed_8},
        {"from_signed_cell", (cell)&factor::from_signed_cell},
        {"from_unsigned_4", (cell)&factor::from_unsigned_4},
        {"from_unsigned_8", (cell)&factor::from_unsigned_8},
        {"from_unsigned_cell", (cell)&factor::from_unsigned_cell},
        {"inline_cache_miss", (cell)&factor::inline_cache_miss},
        {"lazy_jit_compile", (cell)&factor::lazy_jit_compile},
        {"new_context", (cell)&factor::new_context},
        {"overflow_fixnum_add", (cell)&factor::overflow_fixnum_add},
        {"overflow_fixnum_multiply", (cell)&factor::overflow_fixnum_multiply},
        {"overflow_fixnum_subtract", (cell)&factor::overflow_fixnum_subtract},
        {"reset_context", (cell)&factor::reset_context},
        {"set_err_no", (cell)&factor::set_err_no},
        {"to_cell", (cell)&factor::to_cell},
        {"to_fixnum", (cell)&factor::to_fixnum},
        {"to_signed_4", (cell)&factor::to_signed_4},
        {"to_signed_8", (cell)&factor::to_signed_8},
        {"to_unsigned_4", (cell)&factor::to_unsigned_4},
        {"to_unsigned_8", (cell)&factor::to_unsigned_8},
        {"undefined_symbol", (cell)&factor::undefined_symbol},
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
        {"trampoline", (cell)&factor::trampoline},
        {"trampoline2", (cell)&factor::trampoline2},
#endif
    };
    std::sort(syms.begin(), syms.end(),
              [](const internal_vm_symbol& a, const internal_vm_symbol& b) {
                return strcmp(a.name, b.name) < 0;
              });
    return syms;
  }();

  auto it = std::lower_bound(
      table.begin(), table.end(), name,
      [](const internal_vm_symbol& entry, const char* key) {
        return strcmp(entry.name, key) < 0;
      });
  if (it != table.end() && strcmp(it->name, name) == 0)
    return it->addr;
  return 0;
}

// Look up an external library symbol referenced by a compiled code block
cell factor_vm::compute_dlsym_address(array* parameters,
                                      cell index,
                                      bool toc) {
  cell symbol = array_nth(parameters, index);
  cell library = array_nth(parameters, index + 1);
  dll* d = to_boolean(library) ? untag<dll>(library) : NULL;

  cell undef = (cell)factor::undefined_symbol;
  undef = toc ? FUNCTION_TOC_POINTER(undef) : FUNCTION_CODE_POINTER(undef);
  if (d != NULL) {
    ensure_dll_open(d);
    if (!d->handle)
      return undef;
  }

  FACTOR_ASSERT(TAG(symbol) == BYTE_ARRAY_TYPE);
  void* handle = d ? d->handle : NULL;
  if (startup_dlsym_cache) {
    cell cached_val;
    if (startup_dlsym_cache->find(symbol, handle, toc, cached_val))
      return cached_val;
  }

  symbol_char* name = alien_offset(symbol);

  if (d == NULL) {
    cell internal = lookup_internal_vm_symbol(name);
    if (internal) {
      cell sym = toc ? FUNCTION_TOC_POINTER(internal)
                     : FUNCTION_CODE_POINTER(internal);
      if (startup_dlsym_cache)
        startup_dlsym_cache->insert(symbol, handle, toc, sym);
      return sym;
    }
  }

  // dlsym walks the dyld export trie on every call, and the same handful of
  // symbols are re-resolved for every code block that references them.
  byte_array* name_bytes = untag<byte_array>(symbol);
  std::string key((const char*)name, untag_fixnum(name_bytes->capacity));
  key.push_back(toc ? '\1' : '\0');
  key.append((const char*)&handle, sizeof(handle));
  auto cached = dlsym_cache.find(key);
  if (cached != dlsym_cache.end()) {
    if (startup_dlsym_cache)
      startup_dlsym_cache->insert(symbol, handle, toc, cached->second);
    return cached->second;
  }

  cell sym = ffi_dlsym(d, name);
  sym = toc ? FUNCTION_TOC_POINTER(sym) : FUNCTION_CODE_POINTER(sym);
  if (!sym)
    return undef;
  dlsym_cache[key] = sym;
  if (startup_dlsym_cache)
    startup_dlsym_cache->insert(symbol, handle, toc, sym);
  return sym;
}

cell factor_vm::lookup_external_address(relocation_type rel_type,
                                        code_block *compiled,
                                        array* parameters,
                                        cell index) {
  switch (rel_type) {
    case RT_DLSYM:
      return compute_dlsym_address(parameters, index, false);
    case RT_THIS:
      return compiled->entry_point();
    case RT_MEGAMORPHIC_CACHE_HITS:
      return (cell)&dispatch_stats.megamorphic_cache_hits;
    case RT_VM:
      return (cell)this + untag_fixnum(array_nth(parameters, index));
    case RT_CARDS_OFFSET:
      return cards_offset;
    case RT_DECKS_OFFSET:
      return decks_offset;
#ifdef FACTOR_PPC
    case RT_DLSYM_TOC:
      return compute_dlsym_address(parameters, index, true);
#endif
    case RT_INLINE_CACHE_MISS:
      return (cell)&factor::inline_cache_miss;
    case RT_SAFEPOINT:
      return code->safepoint_page;
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
    case RT_TRAMPOLINE:
      return (cell)&factor::trampoline;
    case RT_TRAMPOLINE2:
      return (cell)&factor::trampoline2;
#endif
    default:
      return static_cast<cell>(-1);
  }
}

cell factor_vm::compute_external_address(instruction_operand op) {
  code_block* compiled = op.compiled;
  array* parameters = to_boolean(compiled->parameters)
      ? untag<array>(compiled->parameters)
      : NULL;
  cell idx = op.index;
  relocation_type rel_type = op.rel.type();

  cell ext_addr = lookup_external_address(rel_type, compiled, parameters, idx);
  if (ext_addr == (cell)-1) {
    ostringstream ss;
    print_obj(ss, compiled->owner);
    ss << ": ";
    cell arg;
    if (rel_type == RT_DLSYM) {
      ss << "Bad symbol specifier in compute_external_address";
      arg = array_nth(parameters, idx);
    } else {
      ss << "Bad rel type in compute_external_address";
      arg = rel_type;
    }
    critical_error(ss.str().c_str(), arg);
  }
  return ext_addr;
}

struct initial_code_block_visitor {
  factor_vm* parent;
  const cell* lit_data;
  cell literal_index;
  bool record_edges;

  initial_code_block_visitor(factor_vm* parent, const cell* lit_data,
                             bool record_edges)
      : parent(parent),
        lit_data(lit_data),
        literal_index(0),
        record_edges(record_edges) {}

  cell next_literal() {
    return lit_data[literal_index++];
  }

  fixnum compute_operand_value(instruction_operand op) {
    switch (op.rel.type()) {
      case RT_LITERAL:
        return next_literal();
      case RT_ENTRY_POINT:
        return compute_entry_point_address(next_literal());
      case RT_ENTRY_POINT_PIC:
        return parent->compute_entry_point_pic_address(next_literal());
      case RT_ENTRY_POINT_PIC_TAIL:
        return parent->compute_entry_point_pic_tail_address(next_literal());
      case RT_HERE:
        return compute_here_address(next_literal(), op.rel.offset(), op.compiled);
      case RT_UNTAGGED:
        return untag_fixnum(next_literal());
      default:
        return parent->compute_external_address(op);
    }
  }

  void operator()(instruction_operand op) {
    fixnum val = compute_operand_value(op);
    op.store_value(val);
    if (record_edges && val != 0) {
      relocation_type rtype = op.rel.type();
      if (rtype == RT_ENTRY_POINT) {
        parent->code->record_call_edge(((code_block*)val) - 1, op.compiled,
                                       false);
      } else if (rtype == RT_ENTRY_POINT_PIC ||
                 rtype == RT_ENTRY_POINT_PIC_TAIL) {
        parent->code->record_call_edge(((code_block*)val) - 1, op.compiled,
                                       true);
      }
    }
  }
};

void factor_vm::record_code_block_call_edges(code_block* block) {
  if (!to_boolean(block->relocation))
    return;
  byte_array* rels = untag<byte_array>(block->relocation);
  const relocation_entry* entries = rels->data<relocation_entry>();
  cell index = 0;
  cell length = untag_fixnum(rels->capacity) / sizeof(relocation_entry);
  for (cell i = 0; i < length; i++) {
    relocation_entry rel = entries[i];
    relocation_type rtype = rel.type();
    if (rtype == RT_ENTRY_POINT) {
      instruction_operand op(rel, block, index);
      fixnum val = op.load_value(op.pointer);
      if (val != 0)
        code->record_call_edge(((code_block*)val) - 1, block, false);
    } else if (rtype == RT_ENTRY_POINT_PIC || rtype == RT_ENTRY_POINT_PIC_TAIL) {
      instruction_operand op(rel, block, index);
      fixnum val = op.load_value(op.pointer);
      if (val != 0)
        code->record_call_edge(((code_block*)val) - 1, block, true);
    }
    index += rel.number_of_parameters();
  }
}

// Perform all fixups on a code block from a raw literal slice.
void factor_vm::initialize_code_block_literals(code_block* compiled,
                                               const cell* lit_data,
                                               bool flush_icache_p) {
  // Resolves relocations by writing instruction operands into the code heap.
  jit_writable_scope jit_writable;
  initial_code_block_visitor visitor(this, lit_data, code->call_graph_valid);
  compiled->each_instruction_operand(visitor);
  if (flush_icache_p)
    compiled->flush_icache();

  // next time we do a minor GC, we have to trace this code block, since
  // the newly-installed instruction operands might point to literals in
  // nursery or aging
  code->write_barrier(compiled);
}

// Perform all fixups on a code block
void factor_vm::initialize_code_block(code_block* compiled, cell literals,
                                      bool flush_icache_p) {
  const cell* lit_data =
      to_boolean(literals) ? untag<array>(literals)->data() : NULL;
  initialize_code_block_literals(compiled, lit_data, flush_icache_p);
}

// Fixup labels. This is done at compile time, not image load time
void factor_vm::fixup_labels(array* labels, code_block* compiled) {
  cell size = array_capacity(labels);

  for (cell i = 0; i < size; i += 3) {
    relocation_class rel_class =
        (relocation_class) untag_fixnum(array_nth(labels, i));
    cell offset = untag_fixnum(array_nth(labels, i + 1));
    cell target = untag_fixnum(array_nth(labels, i + 2));

    relocation_entry new_entry(RT_HERE, rel_class, offset);

    instruction_operand op(new_entry, compiled, 0);
    op.store_value(target + compiled->entry_point());
  }
}

void factor_vm::code_length_error(cell code_length) {
  general_error(ERROR_ARRAY_SIZE, tag_fixnum(code_length),
                tag_fixnum(code_length_max + 1));
}

void factor_vm::initialize_uninitialized_code_blocks() {
  if (code->uninitialized_blocks.empty())
    return;
  jit_writable_scope jit_writable;
  std::vector<std::pair<cell, cell>> dirty_ranges;
  dirty_ranges.reserve(code->uninitialized_blocks.size());
  FACTOR_FOR_EACH(code->uninitialized_blocks) {
    code_block* cb = iter->first;
    initialize_code_block(cb, iter->second, false);
    cell cb_start = (cell)cb;
    dirty_ranges.emplace_back(cb_start, cb_start + cb->size());
  }
  flush_icache_ranges(dirty_ranges);
  code->uninitialized_blocks.clear();
}

// Might GC
// Allocates memory
code_block* factor_vm::add_code_block(code_block_type type, cell code_,
                                      cell labels_, cell owner_,
                                      cell relocation_, cell parameters_,
                                      cell literals_,
                                      cell frame_size_untagged) {
  data_root<byte_array> instructions(code_, this);
  data_root<object> labels(labels_, this);
  data_root<object> owner(owner_, this);
  data_root<byte_array> relocation(relocation_, this);
  data_root<array> parameters(parameters_, this);
  data_root<array> literals(literals_, this);

  cell code_length = array_capacity(instructions.untagged());
  if (code_length > code_length_max) {
    initialize_uninitialized_code_blocks();
    code_length_error(code_length);
  }

  // Everything below writes into the MAP_JIT code heap: allot_code_block writes
  // the block header (and may run a compacting GC, which flips for itself and
  // nests safely under this scope), then we memcpy the instructions and fix up
  // labels.
  jit_writable_scope jit_writable;
  code_block* compiled = allot_code_block(code_length, type);

  compiled->owner = owner.value();

  // slight space optimization
  if (relocation.type() == BYTE_ARRAY_TYPE &&
      array_capacity(relocation.untagged()) == 0)
    compiled->relocation = false_object;
  else
    compiled->relocation = relocation.value();

  if (parameters.type() == ARRAY_TYPE &&
      array_capacity(parameters.untagged()) == 0)
    compiled->parameters = false_object;
  else
    compiled->parameters = parameters.value();

  // code
  memcpy(compiled + 1, instructions.untagged() + 1, code_length);

  // fixup labels
  if (to_boolean(labels.value()))
    fixup_labels(labels.as<array>().untagged(), compiled);

  compiled->set_stack_frame_size(frame_size_untagged);

  // Once we are ready, fill in literal and word references in this code
  // block's instruction operands. In most cases this is done right after this
  // method returns, except when compiling words with the non-optimizing
  // compiler at the beginning of bootstrap
  this->code->uninitialized_blocks.insert(
      std::make_pair(compiled, literals.value()));
  this->code->add_block_start((cell)compiled);

  return compiled;
}

// Fast path for the non-optimizing JIT & inline cache compilers: copies machine
// code directly from a C++ scratch buffer (avoiding transient Factor arrays)
// and optionally relocates immediately inside the same W^X scope.
code_block* factor_vm::add_code_block_from_buffer(
    code_block_type type, const uint8_t* code_data, cell code_length,
    cell owner_, const uint8_t* reloc_data, cell reloc_length,
    cell parameters_, cell literals_, const cell* raw_literals,
    cell frame_size_untagged, bool relocate) {
  data_root<object> owner(owner_, this);
  data_root<object> parameters(parameters_, this);
  data_root<object> literals(literals_, this);

  if (code_length > code_length_max) {
    initialize_uninitialized_code_blocks();
    code_length_error(code_length);
  }

  // Allocate relocation byte_array BEFORE allot_code_block so a GC triggered
  // here cannot touch an unrooted half-built code block.
  data_root<object> relocation(false_object, this);
  if (reloc_length > 0) {
    byte_array* reloc_ba = allot_uninitialized_array<byte_array>(reloc_length);
    memcpy(reloc_ba->data<uint8_t>(), reloc_data, reloc_length);
    relocation.set_value(tag<byte_array>(reloc_ba));
  }

  jit_writable_scope jit_writable;
  code_block* compiled = allot_code_block(code_length, type);

  compiled->owner = owner.value();
  compiled->relocation = relocation.value();

  if (parameters.type() == ARRAY_TYPE &&
      array_capacity(parameters.as<array>().untagged()) == 0)
    compiled->parameters = false_object;
  else
    compiled->parameters = parameters.value();

  memcpy(compiled + 1, code_data, code_length);
  compiled->set_stack_frame_size(frame_size_untagged);
  this->code->add_block_start((cell)compiled);

  if (relocate) {
    // Note: when raw_literals is provided, it points into jit_buffers[depth].literals
    // which visit_all_roots() already updated across any GC above.
    const cell* lit_data = raw_literals
        ? raw_literals
        : (to_boolean(literals.value())
               ? untag<array>(literals.value())->data()
               : NULL);
    initialize_code_block_literals(compiled, lit_data);
  } else {
    this->code->uninitialized_blocks.insert(
        std::make_pair(compiled, literals.value()));
  }

  return compiled;
}

// References to undefined symbols are patched up to call this function on
// image load. It finds the symbol and library, and throws an error.
void factor_vm::undefined_symbol() {
  cell frame = ctx->callstack_top;
  cell return_address = *(cell*)(frame + FRAME_RETURN_ADDRESS);
  code_block* compiled = code->code_block_for_address(return_address);

  // Find the RT_DLSYM relocation for this call site.
  cell symbol = false_object;
  cell library = false_object;

#if defined(FACTOR_ARM64)
  // On ARM64, the call sequence is `LDR IP0, [PC, #imm19]; BLR TRAMPOLINE`.
  // Decode the LDR at return_address - 8 to get the exact 8-byte literal slot
  // whether it sits in an inline pool or an end-of-block literal pool.
  cell exact_pointer = 0;
  uint32_t ldr_insn = *(uint32_t*)(return_address - 8);
  if ((ldr_insn & 0xff00001f) == 0x58000010) {
    int32_t imm19 = (int32_t)((ldr_insn >> 5) & 0x7ffff);
    if (imm19 & 0x40000)
      imm19 -= 0x80000;
    exact_pointer = (cell)((fixnum)(return_address - 8) + (fixnum)imm19 * 4 + 8);
  }
#endif

  auto find_symbol_at_address_visitor = [&](instruction_operand op) {
#if defined(FACTOR_ARM64)
    bool match = exact_pointer
                     ? (op.pointer == exact_pointer)
                     : (op.pointer <= return_address + 0xc);
#else
    bool match = (op.pointer <= return_address);
#endif
    if (op.rel.type() == RT_DLSYM && match) {
      array* parameters = untag<array>(compiled->parameters);
      cell index = op.index;
      symbol = array_nth(parameters, index);
      library = array_nth(parameters, index + 1);
    }
  };
  compiled->each_instruction_operand(find_symbol_at_address_visitor);

  if (!to_boolean(symbol))
    critical_error("Can't find RT_DLSYM at return address", return_address);
  else
    general_error(ERROR_UNDEFINED_SYMBOL, symbol, library);
}

void undefined_symbol() {
  return current_vm()->undefined_symbol();
}
}
