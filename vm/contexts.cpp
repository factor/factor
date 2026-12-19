#include "master.hpp"

namespace factor {

context::context(cell ds_size, cell rs_size, cell cs_size)
    : callstack_top(0),
      callstack_bottom(0),
      datastack(0),
      retainstack(0),
      callstack_save(0),
      datastack_seg(new segment(ds_size, false)),
      retainstack_seg(new segment(rs_size, false)),
      // GC unlocks this reserve while the Factor callstack remains in place.
      // A single 4 KiB page is insufficient for native symbol lookup during
      // compaction on macOS x64, even with an optimized VM.
      callstack_seg(new segment(cs_size, false, 64 * 1024)),
      active_index(INACTIVE_CONTEXT_INDEX) {
  for (cell i = 0; i < context_object_count; i++)
    context_objects[i] = false_object;
  reset();
}

void context::reset_datastack() {
  datastack = datastack_seg->start - sizeof(cell);
  fill_stack_seg(datastack, datastack_seg, 0x11111111);
}

void context::reset_retainstack() {
  retainstack = retainstack_seg->start - sizeof(cell);
  fill_stack_seg(retainstack, retainstack_seg, 0x22222222);
}

void context::reset_callstack() {
  callstack_top = callstack_bottom = CALLSTACK_BOTTOM(this);
}

void context::reset_context_objects() {
  // Preserve OBJ_CONTEXT (and validated OBJ_NAMESTACK/OBJ_CATCHSTACK from
  // end_callback) across pooled context reuse so callbacks avoid allocating
  // fresh aliens/vectors on every invocation. Non-callback delete_context()
  // and reset_context() explicitly clear namestack/catchstack to false_object.
  context_objects[OBJ_IN_CALLBACK_P] = false_object;
}

void context::fill_stack_seg(cell top_ptr, segment* seg, cell pattern) {
#ifdef FACTOR_DEBUG
  cell clear_start = top_ptr + sizeof(cell);
  cell clear_size = seg->end - clear_start;
  memset_cell((void*)clear_start, pattern, clear_size);
#else
  (void)top_ptr;
  (void)seg;
  (void)pattern;
#endif
}

vm_error_type context::address_to_error(cell addr) {
  if (datastack_seg->underflow_p(addr))
    return ERROR_DATASTACK_UNDERFLOW;
  if (datastack_seg->overflow_p(addr))
    return ERROR_DATASTACK_OVERFLOW;
  if (retainstack_seg->underflow_p(addr))
    return ERROR_RETAINSTACK_UNDERFLOW;
  if (retainstack_seg->overflow_p(addr))
    return ERROR_RETAINSTACK_OVERFLOW;
  // These are flipped because the callstack grows downwards.
  if (callstack_seg->underflow_p(addr))
    return ERROR_CALLSTACK_OVERFLOW;
  if (callstack_seg->overflow_p(addr))
    return ERROR_CALLSTACK_UNDERFLOW;
  return ERROR_MEMORY;
}

void context::reset() {
  reset_datastack();
  reset_retainstack();
  reset_callstack();
  reset_context_objects();
}

void context::fix_stacks() {
  if (datastack + sizeof(cell) < datastack_seg->start ||
      datastack + stack_reserved >= datastack_seg->end)
    reset_datastack();

  if (retainstack + sizeof(cell) < retainstack_seg->start ||
      retainstack + stack_reserved >= retainstack_seg->end)
    reset_retainstack();
}

context::~context() {
  delete datastack_seg;
  delete retainstack_seg;
  delete callstack_seg;
}

context* factor_vm::new_context() {
  context* new_context;

  if (unused_contexts.empty()) {
    new_context = new context(datastack_size, retainstack_size, callstack_size);
  } else {
    new_context = unused_contexts.back();
    unused_contexts.pop_back();
    new_context->reset();
  }

  add_active_context(new_context);

  return new_context;
}

// Allocates memory
void factor_vm::init_context(context* new_ctx) {
  cell existing = new_ctx->context_objects[OBJ_CONTEXT];
  if (existing == false_object || untag<alien>(existing)->expired != false_object)
    new_ctx->context_objects[OBJ_CONTEXT] = allot_alien((cell)new_ctx);
}

// Allocates memory (init_context(), but not parent->new_context()
VM_C_API context* new_context(factor_vm* parent) {
  context* new_context = parent->new_context();
  parent->init_context(new_context);
  return new_context;
}

static bool is_reusable_vector(cell obj, fixnum expected_len, cell expected_elem0,
                               bool check_elem0) {
  if (TAG(obj) != TUPLE_TYPE)
    return false;
  tuple* t = untag<tuple>(obj);
  tuple_layout* layout = untag<tuple_layout>(t->layout);
  if (layout->size != tag_fixnum(2))
    return false;
  cell* slots = t->data();
  if (slots[1] != tag_fixnum(expected_len))
    return false;
  if (TAG(slots[0]) != ARRAY_TYPE)
    return false;
  array* arr = untag<array>(slots[0]);
  cell cap = array_capacity(arr);
  if (cap < (cell)expected_len || cap > 4)
    return false;
  if (check_elem0 && array_nth(arr, 0) != expected_elem0)
    return false;
  // Clear any unused backing slots (immediates, so no write barrier needed)
  // to avoid retaining dead objects inside unused_contexts, without dirtying
  // tenured cache lines that are already false_object.
  cell* elems = arr->data();
  for (cell i = (cell)expected_len; i < cap; i++) {
    if (elems[i] != false_object)
      elems[i] = false_object;
  }
  return true;
}

static void pool_current_context(factor_vm* vm) {
  vm->unused_contexts.push_back(vm->ctx);
  vm->remove_active_context(vm->ctx);

  // Evict from the front (oldest pooled context), NEVER the back: end_callback
  // is still executing on ctx's callstack until CALLBACK_STUB restores C SP.
  while (vm->unused_contexts.size() > 32) {
    context* stale_context = vm->unused_contexts.front();
    vm->unused_contexts.pop_front();
    delete stale_context;
  }
}

void factor_vm::delete_context() {
  ctx->context_objects[OBJ_NAMESTACK] = false_object;
  ctx->context_objects[OBJ_CATCHSTACK] = false_object;
  ctx->context_objects[OBJ_IN_CALLBACK_P] = false_object;
  pool_current_context(this);
}

VM_C_API void delete_context(factor_vm* parent) {
  parent->delete_context();
}

// Allocates memory (init_context())
VM_C_API void reset_context(factor_vm* parent) {

  // The function is used by (start-context-and-delete) which expects
  // the top two datastack items to be preserved after the context has
  // been resetted.

  context* ctx = parent->ctx;
  cell existing = ctx->context_objects[OBJ_CONTEXT];
  if (FACTOR_LIKELY(existing != false_object &&
                    untag<alien>(existing)->expired == false_object)) {
    cell arg1 = ctx->pop();
    cell arg2 = ctx->pop();
    ctx->context_objects[OBJ_NAMESTACK] = false_object;
    ctx->context_objects[OBJ_CATCHSTACK] = false_object;
    ctx->reset();
    ctx->push(arg2);
    ctx->push(arg1);
    return;
  }
  data_root<object> arg1(ctx->pop(), parent);
  data_root<object> arg2(ctx->pop(), parent);
  ctx->context_objects[OBJ_NAMESTACK] = false_object;
  ctx->context_objects[OBJ_CATCHSTACK] = false_object;
  ctx->reset();
  parent->init_context(ctx);
  ctx->push(arg2.value());
  ctx->push(arg1.value());
}

// Allocates memory
cell factor_vm::begin_callback(cell quot_) {
  // ctx was just promoted from spare_ctx, which new_context() already reset.
  // Only callstack_top was touched by the trampoline frame entering
  // begin_callback; reset it before init_context() can trigger GC.
  FACTOR_ASSERT(ctx->datastack == ctx->datastack_seg->start - sizeof(cell));
  FACTOR_ASSERT(ctx->retainstack == ctx->retainstack_seg->start - sizeof(cell));
  FACTOR_ASSERT(ctx->callstack_bottom == CALLSTACK_BOTTOM(ctx));
  ctx->callstack_top = ctx->callstack_bottom;

  spare_ctx = new_context();
  int id = callback_id++;
  push_callback_id(id);
  special_objects[OBJ_CURRENT_CALLBACK] = tag_fixnum(id);

  // alien-callback passes 0 (XZR) for quot_; only c_to_factor passes a heap
  // quotation that needs GC rooting across init_context().
  if (immediate_p(quot_)) {
    init_context(ctx);
    return quot_;
  }

  data_root<object> quot(quot_, this);
  init_context(ctx);
  return quot.value();
}

// Allocates memory
cell begin_callback(factor_vm* parent, cell quot) {
  return parent->begin_callback(quot);
}

void factor_vm::end_callback() {
  pop_callback_id();
  special_objects[OBJ_CURRENT_CALLBACK] =
      callback_ids_empty() ? false_object : tag_fixnum(callback_ids_back());
  if (!is_reusable_vector(ctx->context_objects[OBJ_NAMESTACK], 1,
                          special_objects[OBJ_GLOBAL], true))
    ctx->context_objects[OBJ_NAMESTACK] = false_object;
  if (!is_reusable_vector(ctx->context_objects[OBJ_CATCHSTACK], 0,
                          false_object, false))
    ctx->context_objects[OBJ_CATCHSTACK] = false_object;
  ctx->context_objects[OBJ_IN_CALLBACK_P] = false_object;
  pool_current_context(this);
}

void end_callback(factor_vm* parent) { parent->end_callback(); }

void factor_vm::primitive_current_callback() {
  ctx->push(tag_fixnum(callback_ids_back()));
}

void factor_vm::primitive_context_object() {
  fixnum n = untag_fixnum(ctx->peek());
  ctx->replace(ctx->context_objects[n]);
}

void factor_vm::primitive_set_context_object() {
  fixnum n = untag_fixnum(ctx->pop());
  cell value = ctx->pop();
  ctx->context_objects[n] = value;
}

void factor_vm::primitive_context_object_for() {
  cell alien_cell = ctx->pop();
  context* other_ctx = (context*)pinned_alien_offset(alien_cell);
  if (!other_ctx)
    type_error(ALIEN_TYPE, alien_cell);
  fixnum n = untag_fixnum(ctx->peek());
  ctx->replace(other_ctx->context_objects[n]);
}

// Allocates memory
cell factor_vm::stack_to_array(cell bottom, cell top, vm_error_type error) {
  fixnum depth = (fixnum)(top - bottom + sizeof(cell));

  if (depth < 0) {
    general_error(error, false_object, false_object);
  }
  array* a = allot_uninitialized_array<array>(depth / sizeof(cell));
  memcpy(a + 1, (void*)bottom, depth);
  return tag<array>(a);
}

// Allocates memory
cell factor_vm::datastack_to_array(context* stack_ctx) {
  return stack_to_array(stack_ctx->datastack_seg->start,
                        stack_ctx->datastack,
                        ERROR_DATASTACK_UNDERFLOW);
}

// Allocates memory
void factor_vm::primitive_datastack_for() {
  cell alien_ctx = ctx->pop();
  context* other_ctx = (context*)pinned_alien_offset(alien_ctx);
  if (!other_ctx)
    type_error(ALIEN_TYPE, alien_ctx);
  ctx->push(datastack_to_array(other_ctx));
}

// Allocates memory
cell factor_vm::retainstack_to_array(context* stack_ctx) {
  return stack_to_array(stack_ctx->retainstack_seg->start,
                        stack_ctx->retainstack,
                        ERROR_RETAINSTACK_UNDERFLOW);
}

// Allocates memory
void factor_vm::primitive_retainstack_for() {
  context* other_ctx = (context*)pinned_alien_offset(ctx->peek());
  if (!other_ctx)
    type_error(ALIEN_TYPE, ctx->peek());
  ctx->replace(retainstack_to_array(other_ctx));
}

// returns pointer to top of stack
static cell array_to_stack(factor_vm* vm, array* array, segment* seg,
                           vm_error_type overflow_error) {
  cell cap = array_capacity(array);
  if (cap > seg->size / sizeof(cell))
    vm->general_error(overflow_error, false_object, false_object);
  cell depth = cap * sizeof(cell);
  memcpy((void*)seg->start, array + 1, depth);
  return seg->start + depth - sizeof(cell);
}

void factor_vm::primitive_set_datastack() {
  array* arr = untag_check<array>(ctx->pop());
  ctx->datastack =
      array_to_stack(this, arr, ctx->datastack_seg, ERROR_DATASTACK_OVERFLOW);
}

void factor_vm::primitive_set_retainstack() {
  array* arr = untag_check<array>(ctx->pop());
  ctx->retainstack =
      array_to_stack(this, arr, ctx->retainstack_seg, ERROR_RETAINSTACK_OVERFLOW);
}

// Used to implement call(
void factor_vm::primitive_check_datastack() {
  fixnum out = to_fixnum(ctx->pop());
  fixnum in = to_fixnum(ctx->pop());
  array* saved_datastack = untag_check<array>(ctx->pop());
  fixnum saved_height = array_capacity(saved_datastack);
  fixnum current_height =
      ((fixnum)ctx->datastack - (fixnum)ctx->datastack_seg->start +
       (fixnum)sizeof(cell)) /
      (fixnum)sizeof(cell);
  if (in < 0 || out < 0 || in > saved_height || out > current_height ||
      current_height - out != saved_height - in)
    ctx->push(false_object);
  else {
    cell* ds_bot = (cell*)ctx->datastack_seg->start;
    fixnum preserved = saved_height - in;
    if (preserved > 0 &&
        memcmp(ds_bot, saved_datastack->data(),
               (cell)preserved * sizeof(cell)) != 0) {
      ctx->push(false_object);
      return;
    }
    ctx->push(special_objects[OBJ_CANONICAL_TRUE]);
  }
}

void factor_vm::primitive_load_locals() {
  cell ds = ctx->datastack;
  cell count = (cell)untag_fixnum(*(cell*)ds);
  cell bytes = sizeof(cell) * count;
  cell ds_src = ds - bytes;
  copy_cells((cell*)(ctx->retainstack + sizeof(cell)), (cell*)ds_src, count);
  ctx->datastack = ds_src - sizeof(cell);
  ctx->retainstack += bytes;
}

}
