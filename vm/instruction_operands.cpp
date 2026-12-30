#include "master.hpp"

namespace factor {

static_assert(decode_signed_instruction_field(0x00000001, 25, 0, 2) == 4,
              "positive ARM branch displacement");
static_assert(decode_signed_instruction_field(0x03ffffff, 25, 0, 2) == -4,
              "negative ARM branch displacement");
static_assert(decode_signed_instruction_field(0x00ffffe0, 23, 5, 2) == -4,
              "negative ARM conditional branch displacement");

fixnum instruction_operand::load_value_slow(cell relative_to) {
  relocation_class klass = rel.klass();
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

void instruction_operand::store_value_slow(fixnum absolute_value) {
  relocation_class klass = rel.klass();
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
