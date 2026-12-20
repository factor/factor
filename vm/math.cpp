#include "master.hpp"
#include <sstream>
#include <iomanip>
#include <stdexcept>

namespace factor {

void factor_vm::primitive_bignum_to_fixnum() {
  ctx->replace(tag_fixnum(bignum_to_fixnum(untag<bignum>(ctx->peek()))));
}

void factor_vm::primitive_bignum_to_fixnum_strict() {
  ctx->replace(tag_fixnum(bignum_to_fixnum_strict(untag<bignum>(ctx->peek()))));
}

void factor_vm::primitive_float_to_fixnum() {
  ctx->replace(tag_fixnum(float_to_fixnum(ctx->peek())));
}

// Allocates memory on fixnum_min / -1 overflow or divide-by-zero error.
// Division can only overflow when we are dividing the most negative fixnum
// by -1.
void factor_vm::primitive_fixnum_divint() {
  fixnum y = untag_fixnum(ctx->pop());
  fixnum x = untag_fixnum(ctx->peek());
  if (y == 0)
    divide_by_zero_error();
  fixnum result = x / y;
  if (result == -fixnum_min)
    ctx->replace(from_signed_cell(-fixnum_min));
  else
    ctx->replace(tag_fixnum(result));
}

// Allocates memory on fixnum_min / -1 overflow or divide-by-zero error.
void factor_vm::primitive_fixnum_divmod() {
  cell* s0 = (cell*)(ctx->datastack);
  cell* s1 = (cell*)(ctx->datastack - sizeof(cell));
  fixnum y = untag_fixnum(*s0);
  fixnum x = untag_fixnum(*s1);
  if (y == 0)
    divide_by_zero_error();
  if (y == -1 && x == fixnum_min) {
    *s1 = from_signed_cell(-fixnum_min);
    *s0 = tag_fixnum(0);
  } else {
    *s1 = tag_fixnum(x / y);
    *s0 = tag_fixnum(x % y);
  }
}

VM_C_API void divide_by_zero(factor_vm* parent) {
  parent->divide_by_zero_error();
}

// Allocates memory
void factor_vm::primitive_fixnum_shift() {
  fixnum y = untag_fixnum(ctx->pop());
  fixnum x = untag_fixnum(ctx->peek());

  if (x == 0)
    return;
  else if (y < 0) {
    if (y < -WORD_SIZE + 1)
      y = -WORD_SIZE + 1;
    ctx->replace(tag_fixnum(x >> -y));
    return;
  } else if (y < WORD_SIZE - TAG_BITS) {
    if (x > 0) {
      cell max_magnitude = (cell)fixnum_max >> y;
      if ((cell)x <= max_magnitude) {
        ctx->replace(tag_fixnum((fixnum)((cell)x << y)));
        return;
      }
    } else {
      cell magnitude = (cell)(-x);
      cell max_magnitude =
          ((cell)1 << (WORD_SIZE - TAG_BITS - 1)) >> y;
      if (magnitude <= max_magnitude) {
        ctx->replace(tag_fixnum(-(fixnum)(magnitude << y)));
        return;
      }
    }
  }

  // Construct shifted bignum directly without an intermediate fixnum_to_bignum allocation.
  int neg = (x < 0);
  cell mag = neg ? (cell)(-x) : (cell)x;
  bignum_length_type digit_offset = (bignum_length_type)((cell)y / BIGNUM_DIGIT_LENGTH);
  int bit_offset = (int)((cell)y % BIGNUM_DIGIT_LENGTH);
  cell hi = (bit_offset == 0) ? 0 : (mag >> ((int)BIGNUM_DIGIT_LENGTH - bit_offset));
  bignum_length_type out_len = digit_offset + (hi != 0 ? 2 : 1);
  bignum* result = allot_bignum(out_len, neg);
  bignum_digit_type* dst = BIGNUM_START_PTR(result);
  if (digit_offset > 0)
    memset(dst, 0, (size_t)digit_offset * sizeof(bignum_digit_type));
  dst[digit_offset] = (bignum_digit_type)((mag << bit_offset) & (cell)BIGNUM_DIGIT_MASK);
  if (hi != 0)
    dst[digit_offset + 1] = (bignum_digit_type)hi;
  ctx->replace(tag<bignum>(result));
}

// Allocates memory
void factor_vm::primitive_fixnum_to_bignum() {
  ctx->replace(tag<bignum>(fixnum_to_bignum(untag_fixnum(ctx->peek()))));
}

// Allocates memory
void factor_vm::primitive_float_to_bignum() {
  ctx->replace(tag<bignum>(float_to_bignum(ctx->peek())));
}

#define POP_BIGNUMS(x, y)                \
  bignum* y = untag<bignum>(ctx->pop()); \
  bignum* x = untag<bignum>(ctx->peek());

void factor_vm::primitive_bignum_eq() {
  POP_BIGNUMS(x, y);
  ctx->replace(tag_boolean(bignum_equal_p(x, y)));
}

// Fast path for 1-limb bignum add/subtract whose result fits in a fixnum,
// avoiding an unnecessary nursery bignum allocation that would immediately be
// discarded by bignum_maybe_to_fixnum.
static inline bool try_bignum_add_sub_fixnum(bignum* x, bignum* y,
                                             bool negate_y, cell* out) {
  bignum_length_type lx = BIGNUM_LENGTH(x);
  bignum_length_type ly = BIGNUM_LENGTH(y);
  if (lx > 1 || ly > 1)
    return false;
  cell dx = lx ? (cell)BIGNUM_START_PTR(x)[0] : 0;
  cell dy = ly ? (cell)BIGNUM_START_PTR(y)[0] : 0;
  bool nx = lx && BIGNUM_NEGATIVE_P(x);
  bool ny = ly && (BIGNUM_NEGATIVE_P(y) != negate_y);
  cell mag;
  bool neg;
  if (nx == ny) {
    mag = dx + dy;
    neg = nx;
  } else if (dx >= dy) {
    mag = dx - dy;
    neg = nx;
  } else {
    mag = dy - dx;
    neg = ny;
  }
  if (!neg) {
    if (mag <= (cell)fixnum_max) {
      *out = tag_fixnum((fixnum)mag);
      return true;
    }
  } else {
    if (mag <= (cell)fixnum_max + 1) {
      *out = tag_fixnum((fixnum)(0 - mag));
      return true;
    }
  }
  return false;
}

// Allocates memory
void factor_vm::primitive_bignum_add() {
  POP_BIGNUMS(x, y);
  cell fast;
  if (try_bignum_add_sub_fixnum(x, y, false, &fast)) {
    ctx->replace(fast);
    return;
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_add(x, y)));
}

// Allocates memory
void factor_vm::primitive_bignum_subtract() {
  POP_BIGNUMS(x, y);
  cell fast;
  if (try_bignum_add_sub_fixnum(x, y, true, &fast)) {
    ctx->replace(fast);
    return;
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_subtract(x, y)));
}

// Allocates memory
void factor_vm::primitive_bignum_multiply() {
  POP_BIGNUMS(x, y);
  ctx->replace(bignum_maybe_to_fixnum(bignum_multiply(x, y)));
}

// Allocates memory
void factor_vm::primitive_bignum_divint() {
  POP_BIGNUMS(x, y);
  ctx->replace(bignum_maybe_to_fixnum(bignum_quotient(x, y)));
}

static inline cell bignum_digit_to_integer(factor_vm* vm,
                                           bignum_digit_type digit,
                                           int negative_p) {
  if (digit == 0)
    return tag_fixnum(0);
  if (negative_p) {
    if (digit <= -fixnum_min)
      return tag_fixnum(-digit);
    return tag<bignum>(vm->bignum_digit_to_bignum(digit, 1));
  }
  if (digit <= fixnum_max)
    return tag_fixnum(digit);
  return tag<bignum>(vm->bignum_digit_to_bignum(digit, 0));
}

// Allocates memory
void factor_vm::primitive_bignum_divmod() {
  cell* s0 = (cell*)(ctx->datastack);
  cell* s1 = (cell*)(ctx->datastack - sizeof(cell));
  bignum* y = untag<bignum>(*s0);
  bignum* x = untag<bignum>(*s1);
  // Fast path for single-limb divisors: avoids allocating a throwaway remainder bignum.
  if (BIGNUM_LENGTH(y) == 1 && !BIGNUM_ZERO_P(x)) {
    bignum_digit_type d = BIGNUM_REF(y, 0);
    int r_neg = BIGNUM_NEGATIVE_P(x);
    int q_neg = r_neg != BIGNUM_NEGATIVE_P(y);
    if (d == 1) {
      *s1 = bignum_maybe_to_fixnum(bignum_maybe_new_sign(x, q_neg));
      *s0 = tag_fixnum(0);
      return;
    }
    bignum* q;
    bignum_digit_type rem;
    bignum_divide_unsigned_medium_raw(x, d, &q, &rem, q_neg);
    *s1 = bignum_maybe_to_fixnum(q);
    *s0 = bignum_digit_to_integer(this, rem, r_neg);
    return;
  }
  bignum* q, *r;
  bignum_divide(x, y, &q, &r);
  *s1 = bignum_maybe_to_fixnum(q);
  *s0 = bignum_maybe_to_fixnum(r);
}

void factor_vm::primitive_bignum_mod() {
  POP_BIGNUMS(x, y);
  // Zero-alloc fast path for single-limb divisors (e.g. big 10 mod).
  if (BIGNUM_LENGTH(y) == 1) {
    bignum_digit_type d = BIGNUM_REF(y, 0);
    if (d == 1 || BIGNUM_ZERO_P(x)) {
      ctx->replace(tag_fixnum(0));
      return;
    }
    bignum_digit_type rem = bignum_mod_digit(x, d);
    ctx->replace(bignum_digit_to_integer(this, rem, BIGNUM_NEGATIVE_P(x)));
    return;
  }
  cell val = bignum_maybe_to_fixnum(bignum_remainder(x, y));
  ctx->replace(val);
}

void factor_vm::primitive_bignum_gcd() {
  POP_BIGNUMS(x, y);
  // Zero-alloc fast path for single-limb GCD when result fits in a fixnum.
  bignum_length_type lx = BIGNUM_LENGTH(x);
  bignum_length_type ly = BIGNUM_LENGTH(y);
  if (lx > 0 && ly > 0 && (lx == 1 || ly == 1)) {
    cell a, b;
    if (lx == 1 && ly == 1) {
      a = (cell)BIGNUM_REF(x, 0);
      b = (cell)BIGNUM_REF(y, 0);
    } else if (lx == 1) {
      a = (cell)BIGNUM_REF(x, 0);
      if (a == 0) {
        ctx->replace(bignum_maybe_to_fixnum(bignum_gcd(x, y)));
        return;
      }
      b = (a == 1) ? 0 : (cell)bignum_mod_digit(y, (bignum_digit_type)a);
    } else {
      a = (cell)BIGNUM_REF(y, 0);
      if (a == 0) {
        ctx->replace(bignum_maybe_to_fixnum(bignum_gcd(x, y)));
        return;
      }
      b = (a == 1) ? 0 : (cell)bignum_mod_digit(x, (bignum_digit_type)a);
    }
    a = gcd_cell(a, b);
    ctx->replace(bignum_digit_to_integer(this, (bignum_digit_type)a, 0));
    return;
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_gcd(x, y)));
}

void factor_vm::primitive_bignum_and() {
  POP_BIGNUMS(x, y);
  // Zero-alloc fast path when either operand is a 1-limb non-negative mask
  // (e.g., big 0xff bitand). For a negative operand, digit 0 of two's complement
  // -|v| is (0 - digit0) & DIGIT_MASK (exact because low limb borrows only from higher limbs).
  bignum* mask_bn = NULL;
  bignum* other = NULL;
  if (!BIGNUM_NEGATIVE_P(y) && BIGNUM_LENGTH(y) <= 1) {
    mask_bn = y;
    other = x;
  } else if (!BIGNUM_NEGATIVE_P(x) && BIGNUM_LENGTH(x) <= 1) {
    mask_bn = x;
    other = y;
  }
  if (mask_bn != NULL) {
    if (BIGNUM_ZERO_P(mask_bn) || BIGNUM_ZERO_P(other)) {
      ctx->replace(tag_fixnum(0));
      return;
    }
    cell mask = (cell)BIGNUM_REF(mask_bn, 0);
    cell low = (cell)BIGNUM_REF(other, 0);
    if (BIGNUM_NEGATIVE_P(other))
      low = (0 - low) & (cell)BIGNUM_DIGIT_MASK;
    cell res = low & mask;
    if (res <= (cell)fixnum_max) {
      ctx->replace(tag_fixnum((fixnum)res));
      return;
    }
    ctx->replace(tag<bignum>(bignum_digit_to_bignum((bignum_digit_type)res, 0)));
    return;
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_bitwise_and(x, y)));
}

static inline bool bignum_fits_cell(bignum* bn) {
  if (BIGNUM_NEGATIVE_P(bn))
    return false;
  bignum_length_type len = BIGNUM_LENGTH(bn);
  if (len <= 1)
    return true;
  if (len == 2) {
    // 2 limbs fit in an unsigned cell when limb[1] fits in the remaining high bits
    constexpr cell max_hi = ((cell)1 << (WORD_SIZE - BIGNUM_DIGIT_LENGTH)) - 1;
    return (cell)BIGNUM_REF(bn, 1) <= max_hi;
  }
  return false;
}

static inline cell bignum_to_cell_fast(bignum* bn) {
  bignum_length_type len = BIGNUM_LENGTH(bn);
  if (len == 0)
    return 0;
  cell v = (cell)BIGNUM_REF(bn, 0);
  if (len > 1)
    v |= (cell)BIGNUM_REF(bn, 1) << BIGNUM_DIGIT_LENGTH;
  return v;
}

void factor_vm::primitive_bignum_or() {
  POP_BIGNUMS(x, y);
  if (bignum_fits_cell(x) && bignum_fits_cell(y)) {
    ctx->replace(from_unsigned_cell(bignum_to_cell_fast(x) | bignum_to_cell_fast(y)));
    return;
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_bitwise_ior(x, y)));
}

void factor_vm::primitive_bignum_xor() {
  POP_BIGNUMS(x, y);
  if (bignum_fits_cell(x) && bignum_fits_cell(y)) {
    ctx->replace(from_unsigned_cell(bignum_to_cell_fast(x) ^ bignum_to_cell_fast(y)));
    return;
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_bitwise_xor(x, y)));
}

// Allocates memory
void factor_vm::primitive_bignum_shift() {
  fixnum y = untag_fixnum(ctx->pop());
  bignum* x = untag<bignum>(ctx->peek());
  if (bignum_fits_cell(x)) {
    if (y < 0) {
      cell rsh = (cell)(-y);
      ctx->replace(rsh >= WORD_SIZE
                       ? tag_fixnum(0)
                       : from_unsigned_cell(bignum_to_cell_fast(x) >> rsh));
      return;
    }
    if (y > 0 && (cell)y < WORD_SIZE) {
      cell ux = bignum_to_cell_fast(x);
      if ((ux >> (WORD_SIZE - (cell)y)) == 0) {
        ctx->replace(from_unsigned_cell(ux << (cell)y));
        return;
      }
    }
  }
  ctx->replace(bignum_maybe_to_fixnum(bignum_arithmetic_shift(x, y)));
}

void factor_vm::primitive_bignum_less() {
  POP_BIGNUMS(x, y);
  ctx->replace(tag_boolean(bignum_compare(x, y) == BIGNUM_COMPARISON_LESS));
}

void factor_vm::primitive_bignum_lesseq() {
  POP_BIGNUMS(x, y);
  ctx->replace(tag_boolean(bignum_compare(x, y) != BIGNUM_COMPARISON_GREATER));
}

void factor_vm::primitive_bignum_greater() {
  POP_BIGNUMS(x, y);
  ctx->replace(tag_boolean(bignum_compare(x, y) == BIGNUM_COMPARISON_GREATER));
}

void factor_vm::primitive_bignum_greatereq() {
  POP_BIGNUMS(x, y);
  ctx->replace(tag_boolean(bignum_compare(x, y) != BIGNUM_COMPARISON_LESS));
}

void factor_vm::primitive_bignum_not() {
  ctx->replace(bignum_maybe_to_fixnum(bignum_bitwise_not(untag<bignum>(ctx->peek()))));
}

void factor_vm::primitive_bignum_bitp() {
  cell bit_obj = ctx->pop();
  bignum* x = untag<bignum>(ctx->peek());
  if (TAG(bit_obj) == FIXNUM_TYPE) {
    ctx->replace(tag_boolean(bignum_logbitp(untag_fixnum(bit_obj), x)));
    return;
  }
  bignum* b = untag_check<bignum>(bit_obj);
  if (BIGNUM_NEGATIVE_P(b)) {
    ctx->replace(tag_boolean(BIGNUM_NEGATIVE_P(x)));
  } else if (BIGNUM_ZERO_P(b)) {
    ctx->replace(tag_boolean(bignum_logbitp(0, x)));
  } else if (BIGNUM_LENGTH(b) == 1) {
    cell bit = (cell)BIGNUM_REF(b, 0);
    ctx->replace(tag_boolean(bignum_logbitp((fixnum)bit, x)));
  } else {
    // On 32-bit, a 2-limb bignum in [2^30, 2^31) can still index into a huge bignum.
#ifndef FACTOR_64
    if (BIGNUM_LENGTH(b) == 2 && (cell)BIGNUM_REF(b, 1) <= 1) {
      cell bit = ((cell)BIGNUM_REF(b, 1) << BIGNUM_DIGIT_LENGTH) |
                 (cell)BIGNUM_REF(b, 0);
      if (bit <= (cell)INTPTR_MAX) {
        ctx->replace(tag_boolean(bignum_logbitp((fixnum)bit, x)));
        return;
      }
    }
#endif
    ctx->replace(tag_boolean(BIGNUM_NEGATIVE_P(x)));
  }
}

void factor_vm::primitive_bignum_log2() {
  bignum* x = untag<bignum>(ctx->peek());
  bignum_length_type len = BIGNUM_LENGTH(x);
  if (len == 0) {
    ctx->replace(tag_fixnum(0));
    return;
  }
  bignum_length_type index = len - 1;
  bignum_digit_type top = BIGNUM_REF(x, index);
  // index < array_size_max - 1 (< 2^26 on 32-bit), so index * DIGIT_LENGTH
  // fits comfortably in cell on both 32-bit and 64-bit.
  cell bits = (cell)index * BIGNUM_DIGIT_LENGTH + log2((cell)top);
  ctx->replace(from_unsigned_cell(bits));
}

// Allocates memory
void factor_vm::primitive_fixnum_to_float() {
  ctx->replace(allot_float(fixnum_to_float(ctx->peek())));
}

static inline char first_alien_byte(factor_vm* vm, cell obj) {
  if (obj == false_object)
    return '\0';
  if (TAG(obj) == BYTE_ARRAY_TYPE) {
    byte_array* ba = untag<byte_array>(obj);
    return array_capacity(ba) > 0 ? ba->data<char>()[0] : '\0';
  }
  char* p = vm->alien_offset(obj);
  return p ? p[0] : '\0';
}

static inline const char* alien_c_string(factor_vm* vm, cell obj) {
  if (obj == false_object)
    return "";
  if (TAG(obj) == BYTE_ARRAY_TYPE) {
    byte_array* ba = untag<byte_array>(obj);
    if (array_capacity(ba) == 0)
      return "";
  }
  const char* p = vm->alien_offset(obj);
  return p ? p : "";
}

// Allocates memory
void factor_vm::primitive_format_float() {
  cell locale_obj = ctx->pop();
  cell format_obj = ctx->pop();
  fixnum precision = to_fixnum_strict(ctx->pop());
  fixnum width = to_fixnum_strict(ctx->pop());
  cell fill_obj = ctx->pop();
  double value = untag_float_check(ctx->peek());

  const char* locale = alien_c_string(this, locale_obj);
  char format_ch = first_alien_byte(this, format_obj);
  char fill_ch_raw = first_alien_byte(this, fill_obj);

  // Fast path for the common "C"/"POSIX" locale: avoid constructing
  // std::ostringstream and std::locale on every call.
  if ((strcmp(locale, "C") == 0 || strcmp(locale, "POSIX") == 0) &&
      (format_ch == 'f' || format_ch == 'e' || format_ch == 'g' ||
       format_ch == 'E' || format_ch == 'F' || format_ch == 'G' ||
       format_ch == '\0') &&
      precision >= -1 && precision <= 512 && width <= 512) {
    char fmt_spec;
    switch (format_ch) {
      case 'f': fmt_spec = 'f'; break;
      case 'e': fmt_spec = 'e'; break;
      default:  fmt_spec = isupper((unsigned char)format_ch) ? 'G' : 'g'; break;
    }
    int prec = (precision >= 0) ? static_cast<int>(precision) : 6;
    char fmt_buf[8] = {'%', '.', '*', fmt_spec, '\0'};
    char stack_buf[640];
    int n = snprintf(stack_buf, sizeof(stack_buf), fmt_buf, prec, value);
    if (n >= 0 && (size_t)n < sizeof(stack_buf)) {
      // C++ ostringstream outputs "inf"/"nan" lowercase unless std::uppercase.
      size_t num_len = (size_t)n;
      size_t total_len = (width > (fixnum)num_len) ? (size_t)width : num_len;
      size_t pad = total_len - num_len;
      char fill_ch = (fill_ch_raw != '\0') ? fill_ch_raw : ' ';
      byte_array* array = allot_uninitialized_array<byte_array>(total_len);
      char* dst = array->data<char>();
      if (pad > 0)
        memset(dst, fill_ch, pad);
      memcpy(dst + pad, stack_buf, num_len);
      ctx->replace(tag<byte_array>(array));
      return;
    }
  }

  static thread_local std::string cached_locale_name;
  static thread_local std::locale cached_locale;
  static thread_local bool has_cached_locale = false;

  std::ostringstream localized_stream;
  try {
    if (!has_cached_locale || cached_locale_name != locale) {
      cached_locale = std::locale(locale);
      cached_locale_name = locale;
      has_cached_locale = true;
    }
    localized_stream.imbue(cached_locale);
  } catch (const runtime_error&) {
    byte_array* array = allot_byte_array(0);
    ctx->replace(tag<byte_array>(array));
    return;
  }
  switch (format_ch) {
    case 'f': localized_stream << std::fixed; break;
    case 'e': localized_stream << std::scientific; break;
  }
  if (isupper((unsigned char)format_ch)) {
    localized_stream << std::uppercase;
  }
  if (fill_ch_raw != '\0') {
    localized_stream << std::setfill(fill_ch_raw);
  }
  if (width >= 0) {
    if (width >= array_size_max || width > std::numeric_limits<int>::max())
      general_error(ERROR_ARRAY_SIZE, from_signed_cell(width),
                    tag_fixnum(array_size_max));
    localized_stream << std::setw(static_cast<int>(width));
  }
  if (precision >= 0) {
    int clamped_precision = precision > std::numeric_limits<int>::max()
                                ? std::numeric_limits<int>::max()
                                : static_cast<int>(precision);
    localized_stream << std::setprecision(clamped_precision);
  }
  localized_stream << value;
  const std::string& tmp = localized_stream.str();
  const char* cstr = tmp.c_str();
  size_t size = tmp.length();
  if (size >= (size_t)array_size_max)
    general_error(ERROR_ARRAY_SIZE, from_unsigned_cell(size),
                  tag_fixnum(array_size_max));
  byte_array* array = allot_uninitialized_array<byte_array>(size);
  memcpy(array->data<char>(), cstr, size);
  ctx->replace(tag<byte_array>(array));
}

#define POP_FLOATS(x, y)              \
  double y = untag_float(ctx->pop()); \
  double x = untag_float(ctx->peek());

void factor_vm::primitive_float_eq() {
  POP_FLOATS(x, y);
  ctx->replace(tag_boolean(x == y));
}

// Allocates memory
void factor_vm::primitive_float_add() {
  POP_FLOATS(x, y);
  ctx->replace(allot_float(x + y));
}

// Allocates memory
void factor_vm::primitive_float_subtract() {
  POP_FLOATS(x, y);
  ctx->replace(allot_float(x - y));
}

// Allocates memory
void factor_vm::primitive_float_multiply() {
  POP_FLOATS(x, y);
  ctx->replace(allot_float(x * y));
}

// Allocates memory
void factor_vm::primitive_float_divfloat() {
  POP_FLOATS(x, y);
  ctx->replace(allot_float(x / y));
}

enum class float_comparison { less, lesseq, greater, greatereq };

static bool compare_float(factor_vm* vm, float_comparison op, bool ordered) {
  boxed_float* yf = untag<boxed_float>(vm->ctx->pop());
  boxed_float* xf = untag<boxed_float>(vm->ctx->peek());
  double x = xf->n, y = yf->n;
  if (FACTOR_UNLIKELY(!(x == x) || !(y == y))) {
    uint64_t x_bits, y_bits;
    memcpy(&x_bits, &xf->n, sizeof(x_bits));
    memcpy(&y_bits, &yf->n, sizeof(y_bits));
    bool x_nan = (x_bits & 0x7fffffffffffffffULL) > 0x7ff0000000000000ULL;
    bool y_nan = (y_bits & 0x7fffffffffffffffULL) > 0x7ff0000000000000ULL;
    if (ordered || (x_nan && !(x_bits & 0x0008000000000000ULL)) ||
        (y_nan && !(y_bits & 0x0008000000000000ULL))) {
      // Volatile arithmetic raises invalid using the platform's FP control
      // state. A quiet comparison must only do this for signaling NaNs.
      volatile double snan = bits_double(0x7ff0000000000001ULL);
      volatile double result = snan + snan;
      (void)result;
    }
    return false;
  }
  switch (op) {
    case float_comparison::less: return x < y;
    case float_comparison::lesseq: return x <= y;
    case float_comparison::greater: return x > y;
    case float_comparison::greatereq: return x >= y;
  }
  return false;
}

#define FLOAT_COMPARISON(name, op, ordered) \
  void factor_vm::primitive_##name() { \
    ctx->replace(tag_boolean(compare_float(this, float_comparison::op, ordered))); \
  }

FLOAT_COMPARISON(float_less, less, true)
FLOAT_COMPARISON(float_lesseq, lesseq, true)
FLOAT_COMPARISON(float_greater, greater, true)
FLOAT_COMPARISON(float_greatereq, greatereq, true)
FLOAT_COMPARISON(float_unordered_less, less, false)
FLOAT_COMPARISON(float_unordered_lesseq, lesseq, false)
FLOAT_COMPARISON(float_unordered_greater, greater, false)
FLOAT_COMPARISON(float_unordered_greatereq, greatereq, false)

#undef FLOAT_COMPARISON

// Allocates memory
void factor_vm::primitive_float_bits() {
  uint64_t bits;
  memcpy(&bits, &untag_check<boxed_float>(ctx->peek())->n, sizeof(bits));
  ctx->replace(from_unsigned_cell(narrow_float_bits(bits)));
}

// Allocates memory
void factor_vm::primitive_bits_float() {
  ctx->replace(allot_float_bits(widen_float_bits((uint32_t)to_cell(ctx->peek()))));
}

void factor_vm::primitive_double_bits() {
  uint64_t bits;
  memcpy(&bits, &untag_check<boxed_float>(ctx->peek())->n, sizeof(bits));
  ctx->replace(from_unsigned_8(bits));
}

// Allocates memory
void factor_vm::primitive_bits_double() {
  ctx->replace(allot_float_bits(to_unsigned_8(ctx->peek())));
}

cell factor_vm::unbox_array_size_slow(cell obj) {
  fixnum n = to_fixnum_strict(obj);
  if (n >= 0 && n < (fixnum)array_size_max)
    return n;
  general_error(ERROR_ARRAY_SIZE, obj, tag_fixnum(array_size_max));
  return 0; // can't happen
}

// May allocate memory on type_error or out-of-fixnum-range error.
#define CELL_TO_FOO(name, type, converter)              \
  type factor_vm::name##_slow(cell tagged) {            \
    if (TAG(tagged) == BIGNUM_TYPE)                     \
      return (type)converter(untag<bignum>(tagged));    \
    type_error(FIXNUM_TYPE, tagged);                    \
    return 0; /* can't happen */                        \
  }                                                     \
  VM_C_API type name(cell tagged, factor_vm* parent) {  \
    return parent->name(tagged);                        \
  }

CELL_TO_FOO(to_fixnum, fixnum, bignum_to_fixnum)
CELL_TO_FOO(to_fixnum_strict, fixnum, bignum_to_fixnum_strict)
CELL_TO_FOO(to_cell, cell, bignum_to_cell)
CELL_TO_FOO(to_signed_8, int64_t, bignum_to_int64)
CELL_TO_FOO(to_unsigned_8, uint64_t, bignum_to_uint64)
#ifdef FACTOR_64
CELL_TO_FOO(to_signed_4, int32_t, bignum_to_int64)
CELL_TO_FOO(to_unsigned_4, uint32_t, bignum_to_uint64)
#else
CELL_TO_FOO(to_signed_4, int32_t, bignum_to_int32)
CELL_TO_FOO(to_unsigned_4, uint32_t, bignum_to_uint32)
#endif

// Allocates memory
VM_C_API cell from_signed_cell(fixnum integer, factor_vm* parent) {
  return parent->from_signed_cell(integer);
}

// Allocates memory
VM_C_API cell from_unsigned_cell(cell integer, factor_vm* parent) {
  return parent->from_unsigned_cell(integer);
}

VM_C_API cell from_signed_8(int64_t n, factor_vm* parent) {
  return parent->from_signed_8(n);
}

VM_C_API cell from_unsigned_8(uint64_t n, factor_vm* parent) {
  return parent->from_unsigned_8(n);
}

VM_C_API cell from_signed_4(int32_t n, factor_vm* parent) {
  return parent->from_signed_4(n);
}

VM_C_API cell from_unsigned_4(uint32_t n, factor_vm* parent) {
  return parent->from_unsigned_4(n);
}

// The fixnum+, fixnum- and fixnum* primitives are defined in cpu_*.S. On
// overflow, they call these functions.
// Allocates memory
inline void factor_vm::overflow_fixnum_add(fixnum x, fixnum y) {
  fixnum sum = untag_fixnum(x) + untag_fixnum(y);
  int neg = sum < 0;
  bignum* ret = allot_bignum(1, neg);
  BIGNUM_REF(ret, 0) = (bignum_digit_type)(neg ? -(cell)sum : (cell)sum);
  ctx->replace(tag<bignum>(ret));
}

VM_C_API void overflow_fixnum_add(fixnum x, fixnum y, factor_vm* parent) {
  parent->overflow_fixnum_add(x, y);
}

// Allocates memory
inline void factor_vm::overflow_fixnum_subtract(fixnum x, fixnum y) {
  fixnum diff = untag_fixnum(x) - untag_fixnum(y);
  int neg = diff < 0;
  bignum* ret = allot_bignum(1, neg);
  BIGNUM_REF(ret, 0) = (bignum_digit_type)(neg ? -(cell)diff : (cell)diff);
  ctx->replace(tag<bignum>(ret));
}

VM_C_API void overflow_fixnum_subtract(fixnum x, fixnum y, factor_vm* parent) {
  parent->overflow_fixnum_subtract(x, y);
}

// Allocates memory
inline void factor_vm::overflow_fixnum_multiply(fixnum x, fixnum y) {
#ifdef BIGNUM_HAVE_TWODIGIT
  bignum_twodigit_type prod = (bignum_twodigit_type)x * (bignum_twodigit_type)y;
  int negative_p = prod < 0;
  bignum_utwodigit_type mag =
      negative_p ? -(bignum_utwodigit_type)prod : (bignum_utwodigit_type)prod;
  bignum_digit_type low = (bignum_digit_type)(mag & BIGNUM_DIGIT_MASK);
  bignum_digit_type high = (bignum_digit_type)(mag >> BIGNUM_DIGIT_LENGTH);
  bignum* ret;
  if (high == 0) {
    ret = allot_bignum(1, negative_p);
    BIGNUM_REF(ret, 0) = low;
  } else {
    ret = allot_bignum(2, negative_p);
    BIGNUM_REF(ret, 0) = low;
    BIGNUM_REF(ret, 1) = high;
  }
  ctx->replace(tag<bignum>(ret));
#else
  data_root<bignum> bx(fixnum_to_bignum(x), this);
  data_root<bignum> by(fixnum_to_bignum(y), this);
  cell ret = tag<bignum>(bignum_multiply(bx.untagged(), by.untagged()));
  ctx->replace(ret);
#endif
}

VM_C_API void overflow_fixnum_multiply(fixnum x, fixnum y, factor_vm* parent) {
  parent->overflow_fixnum_multiply(x, y);
}

}
