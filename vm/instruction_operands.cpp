#include "master.hpp"

namespace factor {

static_assert(decode_signed_instruction_field(0x00000001, 25, 0, 2) == 4,
              "positive ARM branch displacement");
static_assert(decode_signed_instruction_field(0x03ffffff, 25, 0, 2) == -4,
              "negative ARM branch displacement");
static_assert(decode_signed_instruction_field(0x00ffffe0, 23, 5, 2) == -4,
              "negative ARM conditional branch displacement");

}
