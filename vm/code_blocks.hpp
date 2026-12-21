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
  switch (klass) {
    case RC_ABSOLUTE:
      return load_unaligned<uint32_t>(pointer - sizeof(uint32_t));
    case RC_ABSOLUTE_2:
      return load_unaligned<uint16_t>(pointer - sizeof(uint16_t));
    case RC_ABSOLUTE_1:
      return load_unaligned<uint8_t>(pointer - sizeof(uint8_t));
    case RC_RELATIVE:
      return load_unaligned<int32_t>(pointer - sizeof(uint32_t)) + relative_to;
    case RC_RELATIVE_ARM_B:
      return load_value_masked(25, 0, 2) + relative_to - 4;
    case RC_RELATIVE_ARM_B_COND_LDR:
      return load_value_masked(23, 5, 2) + relative_to - 4;
    case RC_ABSOLUTE_ARM_LDUR:
      return load_value_masked(20, 12, 0);
    case RC_ABSOLUTE_ARM_CMP:
      return (load_unaligned<uint32_t>(pointer - sizeof(uint32_t)) >> 10) & 0xfff;
    case RC_RELATIVE_RISCV:
      return relative_to - 8 + riscv_pair_displacement((uint32_t*)(pointer - 8));
    case RC_RELATIVE_RISCV_JAL:
      return relative_to - 4 + riscv_jal_displacement(load_unaligned<uint32_t>(pointer - 4));
    case RC_RELATIVE_RISCV_BRANCH:
      return relative_to - 4 + riscv_branch_displacement(load_unaligned<uint32_t>(pointer - 4));
    case RC_ABSOLUTE_RISCV_I:
      return riscv_signed_field(load_unaligned<uint32_t>(pointer - 4) >> 20, 12);
    case RC_ABSOLUTE_RISCV_LI:
#if defined(FACTOR_RISCV32)
      return riscv_load_li32((uint32_t*)(pointer - 8));
#else
      return riscv_load_li((uint32_t*)(pointer - 32));
#endif
    default:
      critical_error("Bad rel class", klass);
      return 0;
  }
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
  fixnum relative_value = absolute_value - pointer;
  switch (klass) {
    case RC_ABSOLUTE:
      store_unaligned<uint32_t>(pointer - sizeof(uint32_t),
                                (uint32_t)absolute_value);
      break;
    case RC_ABSOLUTE_2:
      store_unaligned<uint16_t>(pointer - sizeof(uint16_t),
                                (uint16_t)absolute_value);
      break;
    case RC_ABSOLUTE_1:
      store_unaligned<uint8_t>(pointer - sizeof(uint8_t),
                               (uint8_t)absolute_value);
      break;
    case RC_RELATIVE:
      store_unaligned<int32_t>(pointer - sizeof(int32_t),
                               (int32_t)relative_value);
      break;
    case RC_RELATIVE_ARM_B:
      FACTOR_ASSERT(relative_value + 4 < 0x8000000);
      FACTOR_ASSERT(relative_value + 4 >= -0x8000000);
      FACTOR_ASSERT((relative_value & 3) == 0);
      store_value_masked(relative_value + 4, rel_arm_b_mask, 0, 2);
      break;
    case RC_RELATIVE_ARM_B_COND_LDR:
      FACTOR_ASSERT(relative_value + 4 < 0x100000);
      FACTOR_ASSERT(relative_value + 4 >= -0x100000);
      FACTOR_ASSERT((relative_value & 3) == 0);
      store_value_masked(relative_value + 4, rel_arm_b_cond_ldr_mask, 5, 2);
      break;
    case RC_ABSOLUTE_ARM_LDUR:
      FACTOR_ASSERT(absolute_value >= -256);
      FACTOR_ASSERT(absolute_value <= 255);
      store_value_masked(absolute_value, rel_arm_ldur_mask, 12, 0);
      break;
    case RC_ABSOLUTE_ARM_CMP:
      FACTOR_ASSERT(absolute_value >= 0);
      FACTOR_ASSERT(absolute_value <= 4095);
      store_value_masked(absolute_value, rel_arm_cmp_mask, 10, 0);
      break;
    case RC_RELATIVE_RISCV:
#if defined(FACTOR_RISCV32)
      riscv_store_pair32((uint32_t*)(pointer - 8), cell(relative_value) + 8);
#else
      riscv_store_pair((uint32_t*)(pointer - 8), relative_value + 8);
#endif
      break;
    case RC_RELATIVE_RISCV_JAL:
      store_unaligned<uint32_t>(
          pointer - 4,
          (load_unaligned<uint32_t>(pointer - 4) & 0xfff) |
              riscv_jal_bits(relative_value + 4));
      break;
    case RC_RELATIVE_RISCV_BRANCH:
      store_unaligned<uint32_t>(
          pointer - 4,
          (load_unaligned<uint32_t>(pointer - 4) & 0x01fff07f) |
              riscv_branch_bits(relative_value + 4));
      break;
    case RC_ABSOLUTE_RISCV_I:
      FACTOR_ASSERT(absolute_value >= -2048 && absolute_value <= 2047);
      store_value_masked(absolute_value, 0xfff00000, 20, 0);
      break;
    case RC_ABSOLUTE_RISCV_LI:
#if defined(FACTOR_RISCV32)
      riscv_store_li32((uint32_t*)(pointer - 8), absolute_value);
#else
      riscv_store_li((uint32_t*)(pointer - 32), absolute_value);
#endif
      break;
    default:
      critical_error("Bad rel class", klass);
      break;
  }
}

}
