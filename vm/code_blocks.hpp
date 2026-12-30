namespace factor {

static const cell code_block_size_max = 0xFFFFF0;
static const cell stack_frame_size_max = (~(cell)0 >> 24) << 4;

// The compiled code heap is structured into blocks.
struct code_block {
  // header format (bits indexed with least significant as zero):
  // bit   0  : free?
  // bits  1-2: type (as a code_block_type)
  // if not free:
  //   bits  3-23: code size / 8
  //   bits 24-end: stack frame size / 16
  // if free:
  //   bits  3-end: code size / 8
  cell header;
  cell owner;      // tagged pointer to word, quotation or f
  cell parameters; // tagged pointer to array or f
  cell relocation; // tagged pointer to byte-array or f

  bool free_p() const { return (header & 1) == 1; }

  code_block_type type() const {
    return (code_block_type)((header >> 1) & 0x3);
  }

  void set_type(code_block_type type) {
    header = ((header & ~0x7) | (type << 1));
  }

  bool pic_p() const { return type() == CODE_BLOCK_PIC; }

  cell size() const {
    cell size;
    if (free_p())
      size = header & ~7;
    else
      size = header & 0xFFFFF8;
    FACTOR_ASSERT(size > 0);
    return size;
  }

  cell stack_frame_size() const {
    if (free_p())
      return 0;
    return (header >> 20) & ~(cell)0xF;
  }

  cell stack_frame_size_for_address(cell addr) const {
    cell natural_frame_size = stack_frame_size();
    // The first instruction in a code block is the prolog safepoint,
    // and a leaf procedure code block will record a frame size of zero.
    // If we're seeing a stack frame in either of these cases, it's a
    // fake "leaf frame" set up by the signal handler.
    if (natural_frame_size == 0 || addr == entry_point())
      return LEAF_FRAME_SIZE;
    return natural_frame_size;
  }

  void set_stack_frame_size(cell frame_size) {
    FACTOR_ASSERT(size() < 0xFFFFFF);
    FACTOR_ASSERT(!free_p());
    FACTOR_ASSERT(frame_size % 16 == 0);
    FACTOR_ASSERT(frame_size <= stack_frame_size_max);
    header = (header & 0xFFFFFF) | (frame_size << 20);
  }

  template <typename Fixup> cell size(Fixup fixup) const { (void)fixup; return size(); }

  cell entry_point() const { return (cell)(this + 1); }

  // GC info is stored at the end of the block
  gc_info* block_gc_info() const {
    return (gc_info*)((uint8_t*)this + size() - sizeof(gc_info));
  }

  void flush_icache() { factor::flush_icache((cell)this, size()); }

  template <typename Iterator> void each_instruction_operand(Iterator& iter) {
    if (!to_boolean(relocation))
      return;

    byte_array* rels = untag<byte_array>(relocation);
    const relocation_entry* entries = rels->data<relocation_entry>();
    cell index = 0;
    cell length = untag_fixnum(rels->capacity) / sizeof(relocation_entry);

    for (cell i = 0; i < length; i++) {
      relocation_entry rel = entries[i];
      iter(instruction_operand(rel, this, index));
      index += rel.number_of_parameters();
    }
  }

  cell offset(cell addr) const { return addr - entry_point(); }

  cell address_for_offset(cell offset) const {
    return entry_point() + offset;
  }

  cell scan(factor_vm* vm, cell addr) const;
  cell owner_quot() const;
};

static const cell code_length_max = code_block_size_max - sizeof(code_block);

VM_C_API void undefined_symbol(void);

inline code_block* word::code() const {
  FACTOR_ASSERT(entry_point != 0);
  return (code_block*)entry_point - 1;
}

inline code_block* quotation::code() const {
  FACTOR_ASSERT(entry_point != 0);
  return (code_block*)entry_point - 1;
}

template <typename T> inline T load_unaligned(cell address) {
  T value;
  memcpy(&value, (const void*)address, sizeof(value));
  return value;
}

template <typename T> inline void store_unaligned(cell address, T value) {
  memcpy((void*)address, &value, sizeof(value));
}

constexpr fixnum decode_signed_instruction_field(uint32_t instruction,
                                                 cell msb, cell lsb,
                                                 cell scaling) {
  cell width = msb - lsb + 1;
  uint32_t mask = width == 32 ? 0xffffffff : ((uint32_t)1 << width) - 1;
  fixnum value = (instruction >> lsb) & mask;

  uint32_t sign_bit = (uint32_t)1 << (width - 1);
  if (value & sign_bit)
    value -= (fixnum)1 << width;

  return value * ((fixnum)1 << scaling);
}

inline instruction_operand::instruction_operand(relocation_entry rel,
                                                code_block* compiled,
                                                cell index)
    : rel(rel),
      compiled(compiled),
      index(index),
      pointer(compiled->entry_point() + rel.offset()) {}

inline fixnum instruction_operand::load_value_masked(cell msb, cell lsb,
                                                     cell scaling) {
  uint32_t instruction = load_unaligned<uint32_t>(pointer - sizeof(uint32_t));
  return decode_signed_instruction_field(instruction, msb, lsb, scaling);
}

inline fixnum instruction_operand::load_value(cell relative_to) {
  relocation_class klass = rel.klass();
  if (FACTOR_LIKELY(klass == RC_ABSOLUTE_CELL))
    return load_unaligned<cell>(pointer - sizeof(cell));
#if defined(FACTOR_ARM64)
  if (FACTOR_LIKELY(klass == RC_RELATIVE_ARM_B)) {
    uint32_t insn = load_unaligned<uint32_t>(pointer - sizeof(uint32_t));
    int32_t disp = ((int32_t)(insn << 6)) >> 4;
    return (fixnum)relative_to - 4 + disp;
  }
#elif defined(FACTOR_AMD64) || defined(FACTOR_X86)
  if (FACTOR_LIKELY(klass == RC_RELATIVE))
    return load_unaligned<int32_t>(pointer - sizeof(uint32_t)) + relative_to;
#endif
  return load_value_slow(relative_to);
}

inline code_block* instruction_operand::load_code_block() {
  return ((code_block*)load_value(pointer) - 1);
}

inline void instruction_operand::store_value_masked(fixnum value, cell mask,
                                                    cell lsb, cell scaling) {
  cell address = pointer - sizeof(uint32_t);
  uint32_t instruction = load_unaligned<uint32_t>(address);
  fixnum scaled = value >> scaling;
  instruction =
      (uint32_t)((instruction & ~mask) | (((uint32_t)scaled << lsb) & mask));
  store_unaligned<uint32_t>(address, instruction);
}

inline cell instruction_operand::store_byte_width() const {
  relocation_class klass = rel.klass();
  if (FACTOR_LIKELY(klass == RC_ABSOLUTE_CELL))
    return sizeof(cell);
  switch (klass) {
    case RC_ABSOLUTE_1:
      return sizeof(uint8_t);
    case RC_ABSOLUTE_2:
      return sizeof(uint16_t);
    case RC_RELATIVE_RISCV:
      return 8;
    case RC_ABSOLUTE_RISCV_LI:
#if defined(FACTOR_RISCV32)
      return 8;
#else
      return 32;
#endif
    default:
      return sizeof(uint32_t);
  }
}

inline void instruction_operand::store_value(fixnum absolute_value) {
  relocation_class klass = rel.klass();
  if (FACTOR_LIKELY(klass == RC_ABSOLUTE_CELL)) {
    store_unaligned<cell>(pointer - sizeof(cell), absolute_value);
    return;
  }
#if defined(FACTOR_ARM64)
  if (FACTOR_LIKELY(klass == RC_RELATIVE_ARM_B)) {
    fixnum relative_value = absolute_value - pointer;
    FACTOR_ASSERT(relative_value + 4 < 0x8000000);
    FACTOR_ASSERT(relative_value + 4 >= -0x8000000);
    FACTOR_ASSERT((relative_value & 3) == 0);
    cell address = pointer - sizeof(uint32_t);
    uint32_t insn = load_unaligned<uint32_t>(address);
    insn = (insn & ~(uint32_t)rel_arm_b_mask) |
           ((uint32_t)((relative_value + 4) >> 2) & (uint32_t)rel_arm_b_mask);
    store_unaligned<uint32_t>(address, insn);
    return;
  }
#elif defined(FACTOR_AMD64) || defined(FACTOR_X86)
  if (FACTOR_LIKELY(klass == RC_RELATIVE)) {
    store_unaligned<int32_t>(pointer - sizeof(int32_t),
                             (int32_t)(absolute_value - pointer));
    return;
  }
#endif
  store_value_slow(absolute_value);
}

cell code_block_owner(code_block* compiled);

}
