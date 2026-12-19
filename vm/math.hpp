namespace factor {

static const fixnum fixnum_max =
    (((fixnum)1 << (WORD_SIZE - TAG_BITS - 1)) - 1);
static const fixnum fixnum_min = (-((fixnum)1 << (WORD_SIZE - TAG_BITS - 1)));
static const fixnum array_size_max = ((cell)1 << (WORD_SIZE - TAG_BITS - 2));

// Allocates memory
inline cell factor_vm::from_signed_cell(fixnum x) {
  if (x < fixnum_min || x > fixnum_max)
    return tag<bignum>(fixnum_to_bignum(x));
  return tag_fixnum(x);
}

// Allocates memory
inline cell factor_vm::from_unsigned_cell(cell x) {
  if (x > (cell)fixnum_max)
    return tag<bignum>(cell_to_bignum(x));
  return tag_fixnum(x);
}

// Allocates memory
inline cell factor_vm::allot_float(double n) {
  boxed_float* flo = allot<boxed_float>(sizeof(boxed_float));
  flo->n = n;
  return tag(flo);
}

inline cell factor_vm::allot_float_bits(uint64_t bits) {
  boxed_float* flo = allot<boxed_float>(sizeof(boxed_float));
  memcpy(&flo->n, &bits, sizeof(bits));
  return tag(flo);
}

// Allocates memory
inline bignum* factor_vm::float_to_bignum(cell tagged) {
  return double_to_bignum(untag_float(tagged));
}

inline double factor_vm::untag_float(cell tagged) {
  return untag<boxed_float>(tagged)->n;
}

inline double factor_vm::untag_float_check(cell tagged) {
  return untag_check<boxed_float>(tagged)->n;
}

inline fixnum factor_vm::float_to_fixnum(cell tagged) {
  double a = untag_float(tagged);
  if (FACTOR_LIKELY(a >= (double)fixnum_min && a < (double)(fixnum_max + 1)))
    return (fixnum)a;
  if (std::isnan(a))
    return 0;
  return a < 0 ? fixnum_min : fixnum_max;
}

inline double factor_vm::fixnum_to_float(cell tagged) {
  return (double)untag_fixnum(tagged);
}

inline cell factor_vm::unbox_array_size() {
  cell obj = ctx->pop();
  if (FACTOR_LIKELY(TAG(obj) == FIXNUM_TYPE)) {
    cell u = obj >> TAG_BITS;
    if (FACTOR_LIKELY(u < (cell)array_size_max))
      return u;
  }
  return unbox_array_size_slow(obj);
}

inline fixnum factor_vm::to_fixnum(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return untag_fixnum(tagged);
  return to_fixnum_slow(tagged);
}

inline fixnum factor_vm::to_fixnum_strict(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return untag_fixnum(tagged);
  return to_fixnum_strict_slow(tagged);
}

inline cell factor_vm::to_cell(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return (cell)untag_fixnum(tagged);
  return to_cell_slow(tagged);
}

inline int64_t factor_vm::to_signed_8(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return (int64_t)untag_fixnum(tagged);
  return to_signed_8_slow(tagged);
}

inline uint64_t factor_vm::to_unsigned_8(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return (uint64_t)untag_fixnum(tagged);
  return to_unsigned_8_slow(tagged);
}

inline int32_t factor_vm::to_signed_4(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return (int32_t)untag_fixnum(tagged);
  return to_signed_4_slow(tagged);
}

inline uint32_t factor_vm::to_unsigned_4(cell tagged) {
  if (FACTOR_LIKELY(TAG(tagged) == FIXNUM_TYPE))
    return (uint32_t)untag_fixnum(tagged);
  return to_unsigned_4_slow(tagged);
}

inline cell factor_vm::from_signed_8(int64_t n) {
  if (FACTOR_UNLIKELY(n < fixnum_min || n > fixnum_max))
    return tag<bignum>(int64_to_bignum(n));
  return tag_fixnum((fixnum)n);
}

inline cell factor_vm::from_unsigned_8(uint64_t n) {
  if (FACTOR_UNLIKELY(n > (uint64_t)fixnum_max))
    return tag<bignum>(uint64_to_bignum(n));
  return tag_fixnum((fixnum)n);
}

inline cell factor_vm::from_signed_4(int32_t n) {
#ifndef FACTOR_64
  if (FACTOR_UNLIKELY(n < fixnum_min || n > fixnum_max))
    return tag<bignum>(int32_to_bignum(n));
#endif
  return tag_fixnum((fixnum)n);
}

inline cell factor_vm::from_unsigned_4(uint32_t n) {
#ifndef FACTOR_64
  if (FACTOR_UNLIKELY(n > (uint32_t)fixnum_max))
    return tag<bignum>(uint32_to_bignum(n));
#endif
  return tag_fixnum((fixnum)n);
}

inline float factor_vm::to_float(cell value) {
  return (float)untag_float_check(value);
}

inline double factor_vm::to_double(cell value) {
  return untag_float_check(value);
}

VM_C_API cell from_signed_cell(fixnum integer, factor_vm* vm);
VM_C_API cell from_unsigned_cell(cell integer, factor_vm* vm);
VM_C_API cell from_signed_8(int64_t n, factor_vm* vm);
VM_C_API cell from_unsigned_8(uint64_t n, factor_vm* vm);
VM_C_API cell from_signed_4(int32_t n, factor_vm* vm);
VM_C_API cell from_unsigned_4(uint32_t n, factor_vm* vm);

VM_C_API int64_t to_signed_8(cell obj, factor_vm* parent);
VM_C_API uint64_t to_unsigned_8(cell obj, factor_vm* parent);
VM_C_API int32_t to_signed_4(cell obj, factor_vm* parent);
VM_C_API uint32_t to_unsigned_4(cell obj, factor_vm* parent);

VM_C_API fixnum to_fixnum(cell tagged, factor_vm* vm);
VM_C_API cell to_cell(cell tagged, factor_vm* vm);

VM_C_API void overflow_fixnum_add(fixnum x, fixnum y, factor_vm* parent);
VM_C_API void overflow_fixnum_subtract(fixnum x, fixnum y, factor_vm* parent);
VM_C_API void overflow_fixnum_multiply(fixnum x, fixnum y, factor_vm* parent);
VM_C_API void divide_by_zero(factor_vm* parent);

}
