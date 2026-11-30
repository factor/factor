#include "master.hpp"

namespace factor {

// Allocates memory (allot)
callstack* factor_vm::allot_callstack(cell size) {
  callstack* stack = allot<callstack>(callstack_object_size(size));
  stack->length = tag_fixnum(size);
  return stack;
}

// We ignore the two topmost frames, the 'callstack' primitive
// frame itself, and the frame calling the 'callstack' primitive,
// so that set-callstack doesn't get stuck in an infinite loop.

// This means that if 'callstack' is called in tail position, we
// will have popped a necessary frame... however this word is only
// called by continuation implementation, and user code shouldn't
// be calling it at all, so we leave it as it is for now.
cell factor_vm::second_from_top_stack_frame(context* stack_ctx) {
  cell frame_top = stack_ctx->callstack_top;
  for (cell i = 0; i < 2; ++i) {
    cell pred = code->frame_predecessor(frame_top);
    if (pred >= stack_ctx->callstack_bottom)
      return frame_top;
    frame_top = pred;
  }
  return frame_top;
}

// Allocates memory (allot_callstack)
cell factor_vm::capture_callstack(context* stack_ctx) {
  cell top = second_from_top_stack_frame(stack_ctx);
  cell bottom = stack_ctx->callstack_bottom;

  cell size = (bottom > top) ? (bottom - top) : 0;

  callstack* stack = allot_callstack(size);
  memcpy((void*)stack->top(), (void *)top, size);
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
  // Convert absolute frame pointers to relative offsets. This allows
  // moving the callstack through memory. They will be converted back
  // in set-callstack.
  cell dst = stack->top();
  while (top < bottom) {
    *(cell*)dst = *(cell*)top - top;
    top = *(cell*)top;
    dst += *(cell*)dst;
  }
#endif
  return tag<callstack>(stack);
}

// Allocates memory (capture_callstack)
void factor_vm::primitive_callstack_for() {
  context* other_ctx = (context*)pinned_alien_offset(ctx->peek());
  if (!other_ctx)
    type_error(ALIEN_TYPE, ctx->peek());
  ctx->replace(capture_callstack(other_ctx));
}

// Allocates memory (frames.trim()), iterate_callstack_object()
void factor_vm::primitive_callstack_to_array() {
  data_root<callstack> callstack(ctx->peek(), this);
  check_tagged(callstack);
  // Allocates memory here.
  growable_array frames(this);

  auto stack_frame_accumulator = [&](cell frame_top,
                                     cell size,
                                     code_block* owner,
                                     cell addr) {
    (void)frame_top;
    (void)size;
    data_root<object> executing_quot(owner->owner_quot(), this);
    data_root<object> executing(owner->owner, this);
    data_root<object> scan(owner->scan(this, addr), this);

    frames.add(executing.value());
    frames.add(executing_quot.value());
    frames.add(scan.value());
  };
  iterate_callstack_object(callstack.untagged(), stack_frame_accumulator);

  frames.trim();

  ctx->replace(frames.elements.value());
}

// Some primitives implementing a limited form of callstack mutation.
// Used by the single stepper.
void factor_vm::primitive_innermost_stack_frame_executing() {
  callstack* stack = untag_check<callstack>(ctx->peek());
  if (untag_fixnum(stack->length) <= 0)
    general_error(ERROR_CALLSTACK_UNDERFLOW, false_object, false_object);
  cell frame = stack->top();
  cell addr = *(cell*)(frame + FRAME_RETURN_ADDRESS);
  ctx->replace(code->code_block_for_address(addr)->owner_quot());
}

void factor_vm::primitive_innermost_stack_frame_scan() {
  callstack* stack = untag_check<callstack>(ctx->peek());
  if (untag_fixnum(stack->length) <= 0)
    general_error(ERROR_CALLSTACK_UNDERFLOW, false_object, false_object);
  cell frame = stack->top();
  cell addr = *(cell*)(frame + FRAME_RETURN_ADDRESS);
  ctx->replace(code->code_block_for_address(addr)->scan(this, addr));
}

// Allocates memory (jit_compile_quotation)
void factor_vm::primitive_set_innermost_stack_frame_quotation() {
  data_root<callstack> stack(ctx->pop(), this);
  data_root<quotation> quot(ctx->pop(), this);

  check_tagged(stack);
  check_tagged(quot);
  if (untag_fixnum(stack->length) <= 0)
    general_error(ERROR_CALLSTACK_UNDERFLOW, false_object, false_object);

  jit_compile_quotation(quot.value(), true);

  cell inner = stack->top() + FRAME_RETURN_ADDRESS;
  cell addr = *(cell*)inner;
  code_block* block = code->code_block_for_address(addr);
  cell offset = block->offset(addr);
  if (offset >= quot->code()->size())
    general_error(ERROR_CALLSTACK_UNDERFLOW, false_object, false_object);
  *(cell*)inner = quot->entry_point + offset;
}

// Allocates memory (allot_alien)
void factor_vm::primitive_callstack_bounds() {
  ctx->push(allot_alien(ctx->callstack_seg->start));
  ctx->push(allot_alien(ctx->callstack_seg->end));
}

}
