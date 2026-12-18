#include "master.hpp"

namespace factor {

factor_vm::factor_vm(THREADHANDLE thread)
    : ctx(NULL),
      spare_ctx(NULL),
      nursery(0, 0),
      cards_offset(0),
      decks_offset(0),
      signal_handler_addr(0),
      faulting_p(0),
      thread(thread),
      datastack_size(0),
      retainstack_size(0),
      callstack_size(0),
      callback_ids_len(0),
      callback_id(0),
      c_to_factor_func(NULL),
      sampling_profiler_p(false),
      samples_per_second(0),
      signal_resumable(false),
      signal_number(0),
      signal_fault_addr(0),
      signal_fault_pc(0),
      signal_fpu_status(0),
      signal_pipe_input(-1),
      signal_pipe_output(-1),
      current_sample(0, 0, 0, 0, 0),
      gc_off(false),
      data(NULL), code(NULL), startup_dlsym_cache(NULL), callbacks(NULL),
      current_gc(NULL),
      current_gc_p(false),
      current_jit_count(0),
      gc_events(NULL),
      fep_p(false),
      fep_help_was_shown(false),
      fep_disabled(false),
      full_output(false),
      max_pic_size(0),
      object_counter(0),
      last_nano_count(0),
      signal_callstack_seg(NULL),
      safepoint_fep_p(false),
      stop_on_ctrl_break(false)
#if defined(WINDOWS)
      ,
      thread_id(GetCurrentThreadId()),
      ctrl_break_thread(NULL),
      sampler_thread(NULL)
#endif
{
  for (cell i = 0; i < special_object_count; i++)
    special_objects[i] = false_object;
  primitive_reset_dispatch_stats();
}

factor_vm::~factor_vm() {
  if (atomic::load(&sampling_profiler_p)) {
    end_sampling_profiler_timer();
    atomic::store(&sampling_profiler_p, false);
  }
  unregister_thread_vm(this);
  if (current_vm_p() == this)
    register_vm_with_thread(NULL);
  if (TAG(special_objects[OBJ_EXECUTABLE]) == ALIEN_TYPE)
    free(alien_offset(special_objects[OBJ_EXECUTABLE]));
  if (TAG(special_objects[OBJ_IMAGE]) == ALIEN_TYPE)
    free(alien_offset(special_objects[OBJ_IMAGE]));
  close_console();
  FACTOR_ASSERT(!ctx);
  FACTOR_FOR_EACH(unused_contexts) {
    delete *iter;
  }
  FACTOR_FOR_EACH(active_contexts) {
    delete *iter;
  }
  if (callbacks)
    delete callbacks;
  if (data)
    delete data;
  if (code)
    delete code;
  delete gc_events;
  if (signal_callstack_seg) {
#ifndef WINDOWS
    stack_t disabled_stack = {};
    disabled_stack.ss_flags = SS_DISABLE;
    sigaltstack(&disabled_stack, NULL);
#endif
    delete signal_callstack_seg;
    signal_callstack_seg = NULL;
  }
#ifndef WINDOWS
  if (signal_pipe_input >= 0) {
    close(signal_pipe_input);
    signal_pipe_input = -1;
  }
  if (signal_pipe_output >= 0) {
    close(signal_pipe_output);
    signal_pipe_output = -1;
  }
#else
  if (thread) {
    CloseHandle(thread);
    thread = NULL;
  }
#endif
  FACTOR_FOR_EACH(function_descriptors) {
    delete[] * iter;
  }
}

// Compile-time ABI & layout contract verification against basis/vm/vm.factor
// and basis/compiler/constants/constants.factor.
static_assert(FIXNUM_TYPE == 0 && F_TYPE == 1,
              "immediate_p and zero-fill assume FIXNUM_TYPE == 0, F_TYPE == 1");
static_assert(TYPE_COUNT <= (1 << TAG_BITS),
              "type tags must fit in TAG_BITS");
static_assert(data_alignment == (1 << TAG_BITS),
              "data_alignment must equal 1 << TAG_BITS");
static_assert(card_size / data_alignment == 16,
              "update_card_for_sweep assumes 16 lines per card");
static_assert(deck_size % (data_alignment * mark_bits_granularity) == 0,
              "deck_size must be a multiple of mark_bits word coverage");
static_assert(RT_SAFEPOINT < 16 && RC_ABSOLUTE_RISCV_LI < 16,
              "relocation type/class must fit in 4-bit fields");
static_assert(sizeof(relocation_entry) == sizeof(uint32_t),
              "relocation_entry must be 4 bytes");
static_assert(sizeof(gc_info) == 12 &&
                  offsetof(gc_info, return_address_count) == 8,
              "gc_info layout must match compiler/vm.factor");
static_assert(sizeof(segment) >= 3 * sizeof(cell) &&
                  offsetof(segment, start) == 0 &&
                  offsetof(segment, size) == sizeof(cell) &&
                  offsetof(segment, end) == 2 * sizeof(cell),
              "segment ABI prefix mismatch");
static_assert(sizeof(bump_allocator) == 4 * sizeof(cell) &&
                  offsetof(bump_allocator, here) == 0 &&
                  offsetof(bump_allocator, end) == 2 * sizeof(cell),
              "bump_allocator ABI layout mismatch");
static_assert(offsetof(context, callstack_top) == 0 &&
                  offsetof(context, callstack_bottom) == sizeof(cell) &&
                  offsetof(context, datastack) == 2 * sizeof(cell) &&
                  offsetof(context, retainstack) == 3 * sizeof(cell) &&
                  offsetof(context, callstack_save) == 4 * sizeof(cell) &&
                  offsetof(context, callstack_seg) == 7 * sizeof(cell) &&
                  offsetof(context, context_objects) == 8 * sizeof(cell),
              "context ABI layout mismatch");
static_assert(sizeof(object) == sizeof(cell) &&
                  sizeof(array) == 2 * sizeof(cell) &&
                  sizeof(byte_array) == 16 &&
                  sizeof(boxed_float) == 16 &&
                  sizeof(string) == 4 * sizeof(cell) &&
                  sizeof(word) == 10 * sizeof(cell) &&
                  sizeof(quotation) == 5 * sizeof(cell) &&
                  sizeof(alien) == 5 * sizeof(cell) &&
                  sizeof(callstack) == 2 * sizeof(cell) &&
                  sizeof(tuple) == 2 * sizeof(cell) &&
                  sizeof(code_block) == 4 * sizeof(cell) &&
                  (sizeof(code_block) % data_alignment) == 0,
              "heap object ABI layout mismatch");
static_assert(sizeof(data_heap_room) == 14 * sizeof(cell) &&
                  sizeof(allocator_room) == 5 * sizeof(cell) &&
                  sizeof(dispatch_statistics) == 7 * sizeof(cell) &&
                  sizeof(gc_op) == sizeof(uint32_t),
              "VM diagnostic struct ABI layout mismatch");

}
