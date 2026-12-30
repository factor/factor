#include "master.hpp"

namespace factor {

#if defined(FACTOR_DEBUG) || defined(PIC_FREE_GUARD)
struct pic_free_liveness_checker {
  code_block* victim;
  bool live;
  cell live_addr;
  cell frames;
  void operator()(cell frame_top, cell frame_size, code_block* owner, cell addr) {
    (void)frame_top;
    (void)frame_size;
    frames++;
    if (owner == victim) {
      live = true;
      live_addr = addr;
    }
  }
};
#endif

void factor_vm::deallocate_inline_cache(void* old_entry_point) {
  code_block* old_block = (code_block*)old_entry_point - 1;

  // Free the old PIC since we know its unreachable
  if (old_block->pic_p()) {
#if defined(FACTOR_DEBUG) || defined(PIC_FREE_GUARD)
    pic_free_liveness_checker checker = { old_block, false, 0, 0 };
    iterate_callstack(ctx, checker);
    if (checker.live) {
      std::cout << "PIC-FREE-GUARD: freeing live on-stack PIC " << (void*)old_block
                << " of size " << old_block->size()
                << "; return address " << (void*)checker.live_addr
                << " sits on ctx->callstack (" << checker.frames << " frames)"
                << std::endl;
      fatal_error("deallocate_inline_cache freed a PIC live on the callstack",
                  (cell)old_block);
    }
#endif
    code->free(old_block);
  }
}

// Figure out what kind of type check the PIC needs based on the methods
// it contains
static cell determine_inline_cache_type(array* cache_entries) {
  for (cell i = 0; i < array_capacity(cache_entries); i += 2) {
    // Is it a tuple layout?
    if (TAG(array_nth(cache_entries, i)) == ARRAY_TYPE) {
      return PIC_TUPLE;
    }
  }
  return PIC_TAG;
}

void factor_vm::update_pic_count(cell type) {
  if (type == PIC_TAG)
    dispatch_stats.pic_tag_count++;
  else
    dispatch_stats.pic_tuple_count++;
}

struct inline_cache_jit : public jit {
  inline_cache_jit(cell generic_word, factor_vm* vm) : jit(generic_word, vm) {}

  void emit_check_and_jump(cell ic_type, cell i, cell klass, cell method);
  void emit_inline_cache(fixnum index, cell generic_word_, cell methods_,
                         cell cache_entries_, bool tail_call_p);
};

void inline_cache_jit::emit_check_and_jump(cell ic_type, cell i,
                                           cell klass, cell method_) {
  // Class equal?
  cell check_type = PIC_CHECK_TAG;
  if (TAG(klass) != FIXNUM_TYPE)
      check_type = PIC_CHECK_TUPLE;

  // The tag check can be skipped if it is the first one and we are
  // checking for the fixnum type which is 0. That is because the
  // AND instruction in the PIC_TAG template already sets the zero
  // flag.
  if (!(i == 0 && ic_type == PIC_TAG && klass == 0)) {
    emit_with_literal(parent->special_objects[check_type], klass);
  }

  // Yes? Jump to method
  emit_with_literal(parent->special_objects[PIC_HIT], method_);
}

// index: 0 = top of stack, 1 = item underneath, etc
// cache_entries: array of class/method pairs
void inline_cache_jit::emit_inline_cache(fixnum index, cell generic_word_,
                                         cell methods_, cell cache_entries_,
                                         bool tail_call_p) {
  array* entries = untag<array>(cache_entries_);
  cell ic_type = determine_inline_cache_type(entries);
  parent->update_pic_count(ic_type);

  // Put the tag of the object, or class of the tuple in a register.
  emit_with_literal(parent->special_objects[PIC_LOAD],
                    tag_fixnum(-index * sizeof(cell)));

  // Generate machine code to determine the object's class.
  emit(parent->special_objects[ic_type]);

  // Generate machine code to check, in turn, if the class is one of the cached
  // entries.
  for (cell i = 0; i < array_capacity(entries); i += 2) {
    cell klass = array_nth(entries, i);
    cell method = array_nth(entries, i + 1);

    emit_check_and_jump(ic_type, i, klass, method);
  }

  // If none of the above conditionals tested true, then execution "falls
  // through" to here.

  push(generic_word_);
  push(methods_);
  push(tag_fixnum(index));
  push(cache_entries_);

  // Leave the PIC before entering the miss handler. The shared resume word
  // owns the live frame, so replacing the call target may reclaim this PIC.
  cell resume = parent->special_objects[PIC_MISS_RESUME_WORD];
  if (!to_boolean(resume))
    fatal_error("Boot image lacks inline-cache-miss-resume", 0);
  emit_with_literal(
      parent->special_objects[tail_call_p ? PIC_MISS_TAIL_JUMP : PIC_MISS_JUMP],
      resume);
}

// Returns f when the (class, method) pair is already cached: rebuilding the
// PIC could not fix such a miss, so the caller sends the call site to the
// generic word's full dispatch instead of compiling an identical stub. A
// same-class method change is patched into the existing entries in place so
// the rebuilt PIC keeps its size instead of accumulating a duplicate class
// check that would shadow the new method.
// Allocates memory
cell factor_vm::add_inline_cache_entry(cell cache_entries_, cell klass_,
                                       cell method_) {
  data_root<array> cache_entries(cache_entries_, this);
  data_root<object> klass(klass_, this);
  data_root<word> method(method_, this);

  cell pic_size = array_capacity(cache_entries.untagged());
  for (cell i = 0; i < pic_size; i += 2) {
    if (array_nth(cache_entries.untagged(), i) == klass.value()) {
      if (array_nth(cache_entries.untagged(), i + 1) == method.value())
        return false_object;
      set_array_nth(cache_entries.untagged(), i + 1, method.value());
      return cache_entries.value();
    }
  }

  data_root<array> new_cache_entries(
      reallot_array(cache_entries.untagged(), pic_size + 2), this);
  set_array_nth(new_cache_entries.untagged(), pic_size, klass.value());
  set_array_nth(new_cache_entries.untagged(), pic_size + 1, method.value());
  return new_cache_entries.value();
}

void factor_vm::update_pic_transitions(cell pic_size) {
  if (pic_size >= max_pic_size)
    dispatch_stats.pic_to_mega_transitions++;
  else if (pic_size == 0)
    dispatch_stats.cold_call_to_ic_transitions++;
  else if (pic_size == 1)
    dispatch_stats.ic_to_pic_transitions++;
}

// The cache_entries parameter is empty (on cold call site) or has entries
// (on cache miss). Called from assembly with the actual return address.
// Compilation of the inline cache may trigger a GC, which may trigger a
// compaction;
// also, the block containing the return address may now be dead. Use a
// code_root to take care of the details.
// Allocates memory
cell factor_vm::inline_cache_miss(cell return_address_) {
  // Installs a new PIC stub and patches the call site; both write the code
  // heap. The PIC creation funnels through add_code_block/initialize_code_block
  // (which also guard), nesting safely under this scope.
  jit_writable_scope jit_writable;
  code_root return_address(return_address_, this);
  bool tail_call_site = tail_call_site_p(return_address.value);

#ifdef PIC_DEBUG
  FACTOR_PRINT("Inline cache miss at "
               << (tail_call_site ? "tail" : "non-tail")
               << " call site 0x" << std::hex << return_address.value
               << std::dec);
  print_callstack();
#endif

  data_root<array> cache_entries(ctx->pop(), this);
  fixnum index = untag_fixnum(ctx->pop());
  data_root<array> methods(ctx->pop(), this);
  data_root<word> generic_word(ctx->pop(), this);
  data_root<object> object(((cell*)ctx->datastack)[-index], this);

  cell pic_size = array_capacity(cache_entries.untagged()) / 2;

  cell xt = 0;
  cell resume_xt = 0;
  if (pic_size < max_pic_size) {
    cell klass = object_class(object.value());
    data_root<word> method(lookup_method(object.value(), methods.value()), this);

    cell added = add_inline_cache_entry(cache_entries.value(), klass, method.value());
    // f means the pair was already cached, so a rebuilt PIC would miss the
    // same way again; fall back to the generic's full dispatch entry point.
    if (to_boolean(added)) {
      update_pic_transitions(pic_size);
      data_root<array> new_cache_entries(added, this);

      inline_cache_jit jit(generic_word.value(), this);
      jit.emit_inline_cache(index, generic_word.value(), methods.value(),
                            new_cache_entries.value(), tail_call_site);
      code_block* compiled =
          jit.to_code_block(CODE_BLOCK_PIC, JIT_FRAME_SIZE, true);
      xt = compiled->entry_point();
      // Jump directly to the resolved method instead of re-executing the new PIC.
      resume_xt = method->entry_point;
    } else {
      update_pic_transitions(max_pic_size);
    }
  } else {
    update_pic_transitions(pic_size);
  }

  // Re-read from rooted generic_word after any allocating calls above.
  if (xt == 0) {
    xt = generic_word->entry_point;
    resume_xt = xt;
  }

  // Install the new stub.
  if (return_address.valid) {
    void* old_target = get_call_target(return_address.value);
    if ((cell)old_target != xt) {
      // Since each PIC is only referenced from a single call site,
      // if the old call target was a PIC, we can deallocate it immediately,
      // instead of leaving dead PICs around until the next GC. The miss ran
      // off-stack through inline-cache-miss-resume, so the PIC is not live.
      deallocate_inline_cache(old_target);
      set_call_target(return_address.value, xt);
      if (FACTOR_UNLIKELY(code->call_graph_valid)) {
        code_block* caller = code->code_block_for_address(return_address.value);
        code->record_call_edge(((code_block*)xt) - 1, caller, false);
      }

#ifdef PIC_DEBUG
      FACTOR_PRINT("Updated " << (tail_call_site ? "tail" : "non-tail")
                   << " call site 0x" << std::hex << return_address.value << std::dec
                   << " with 0x" << std::hex << (cell)xt << std::dec);
      print_callstack();
#endif
    }
  }

  return resume_xt;
}

// Allocates memory
VM_C_API cell inline_cache_miss(cell return_address, factor_vm* parent) {
  return parent->inline_cache_miss(return_address);
}

}
