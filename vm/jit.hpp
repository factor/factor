namespace factor {

struct jit {
  data_root<object> owner;
  std::vector<uint8_t>* code;
  std::vector<uint8_t>* relocation;
  std::vector<cell>* parameters;
  std::vector<cell>* literals;
  factor_vm* parent;

  jit(cell owner, factor_vm* parent);
  ~jit();

  void emit_relocation(cell relocation_template);
  void emit(cell code_template);

  void append_cells(std::vector<cell>* dst, array* source);

  void parameter(cell p) { parameters->push_back(p); }
  void literal(cell lit) { literals->push_back(lit); }

  void emit_with_literal(cell code_template_, cell literal_);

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
