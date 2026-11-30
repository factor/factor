namespace factor {

struct jit {
  data_root<object> owner;
  std::vector<uint8_t>* code;
  std::vector<uint8_t>* relocation;
  data_root<object> parameters_elements;
  cell parameters_count;
  data_root<object> literals_elements;
  cell literals_count;
  factor_vm* parent;

  jit(cell owner, factor_vm* parent);
  ~jit();

  void emit_relocation(cell relocation_template);
  void emit(cell code_template);

  void add_to_growable(data_root<object>& elements, cell& count, cell elt);
  void append_to_growable(data_root<object>& elements, cell& count,
                          array* source);
  cell trim_growable(data_root<object>& elements, cell count);

  // Allocates memory
  void parameter(cell p) {
    add_to_growable(parameters_elements, parameters_count, p);
  }

  // Allocates memory
  void literal(cell lit) {
    add_to_growable(literals_elements, literals_count, lit);
  }
  // Allocates memory
  void emit_with_literal(cell code_template_, cell literal_);

  // Allocates memory
  void push(cell lit) {
    emit_with_literal(parent->special_objects[JIT_PUSH_LITERAL], lit);
  }

  bool emit_subprimitive(cell word_, bool tail_call_p, bool stack_frame_p);

  code_block* to_code_block(code_block_type type, cell frame_size,
                            bool relocate = false);

private:
  jit(const jit&);
  void operator=(const jit&);
};

}
