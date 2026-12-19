#include "master.hpp"

namespace factor {

// push a new tuple on the stack, filling its slots with f
// Allocates memory
void factor_vm::primitive_tuple() {
  cell cap = tuple_capacity(untag<tuple_layout>(ctx->peek()));
  tuple* t = allot<tuple>(sizeof(tuple) + cap * sizeof(cell));
  t->layout = ctx->peek();

  memset_cell(t->data(), false_object, cap * sizeof(cell));

  ctx->replace(tag<tuple>(t));
}

// push a new tuple on the stack, filling its slots from the stack
// Allocates memory
void factor_vm::primitive_tuple_boa() {
  cell cap = tuple_capacity(untag<tuple_layout>(ctx->peek()));
  tuple* t = allot<tuple>(sizeof(tuple) + cap * sizeof(cell));
  t->layout = ctx->peek();

  cell ds_out = ctx->datastack - cap * sizeof(cell);
  copy_cells(t->data(), (cell*)ds_out, cap);
  ctx->datastack = ds_out;
  *(cell*)ds_out = tag<tuple>(t);
}

}
