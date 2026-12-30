// Copyright (C) 1989-94 Massachusetts Institute of Technology
// Portions copyright (C) 2004-2008 Slava Pestov

// This material was developed by the Scheme project at the Massachusetts
// Institute of Technology, Department of Electrical Engineering and
// Computer Science.  Permission to copy and modify this software, to
// redistribute either the original software or a modified version, and
// to use this software for any purpose is granted, subject to the
// following restrictions and understandings.

// 1. Any copy made of this software must include this copyright notice
// in full.

// 2. Users of this software agree to make their best efforts (a) to
// return to the MIT Scheme project any improvements or extensions that
// they make, so that these may be included in future releases; and (b)
// to inform MIT of noteworthy uses of this software.

// 3. All materials developed as a consequence of the use of this
// software shall duly acknowledge such use, in accordance with the usual
// standards of acknowledging credit in academic research.

// 4. MIT has made no warrantee or representation that the operation of
// this software will be error-free, and MIT is under no obligation to
// provide any services, by way of maintenance, update, or otherwise.

// 5. In conjunction with products arising from the use of this material,
// there shall be no use of the name of the Massachusetts Institute of
// Technology nor of any adaptation thereof in any advertising,
// promotional, or sales literature without prior written consent from
// MIT in each case.

// Changes for Scheme 48:
// *  - Converted to ANSI.
// *  - Added bitwise operations.
// *  - Added s48 to the beginning of all externally visible names.
// *  - Cached the bignum representations of -1, 0, and 1.

// Changes for Factor:
// *  - Adapt bignumint.h for Factor memory manager
// *  - Add more bignum <-> C type conversions
// *  - Remove unused functions
// *  - Add local variable GC root recording
// *  - Remove s48 prefix from function names
// *  - Various fixes for Win64
// *  - Port to C++
// *  - Added bignum_gcd implementation

#include "master.hpp"
#include <memory>

namespace factor {

// Exports

int factor_vm::bignum_equal_p(bignum* x, bignum* y) {
  if (x == y)
    return 1;
  return ((BIGNUM_ZERO_P(x))
              ? (BIGNUM_ZERO_P(y))
              : ((!(BIGNUM_ZERO_P(y))) &&
                 ((BIGNUM_NEGATIVE_P(x)) ? (BIGNUM_NEGATIVE_P(y))
                                         : (!(BIGNUM_NEGATIVE_P(y)))) &&
                 (bignum_equal_p_unsigned(x, y))));
}

enum bignum_comparison factor_vm::bignum_compare(bignum* x, bignum* y) {
  if (x == y)
    return BIGNUM_COMPARISON_EQUAL;
  return ((BIGNUM_ZERO_P(x)) ? ((BIGNUM_ZERO_P(y)) ? BIGNUM_COMPARISON_EQUAL
                                                   : (BIGNUM_NEGATIVE_P(y))
                                    ? BIGNUM_COMPARISON_GREATER
                                    : BIGNUM_COMPARISON_LESS)
                             : (BIGNUM_ZERO_P(y))
              ? ((BIGNUM_NEGATIVE_P(x)) ? BIGNUM_COMPARISON_LESS
                                        : BIGNUM_COMPARISON_GREATER)
              : (BIGNUM_NEGATIVE_P(x))
              ? ((BIGNUM_NEGATIVE_P(y)) ? (bignum_compare_unsigned(y, x))
                                        : (BIGNUM_COMPARISON_LESS))
              : ((BIGNUM_NEGATIVE_P(y)) ? (BIGNUM_COMPARISON_GREATER)
                                        : (bignum_compare_unsigned(x, y))));
}

// Allocates memory
bignum* factor_vm::bignum_add(bignum* x, bignum* y) {
  return (
      (BIGNUM_ZERO_P(x)) ? (y) : (BIGNUM_ZERO_P(y))
          ? (x)
          : ((BIGNUM_NEGATIVE_P(x))
                 ? ((BIGNUM_NEGATIVE_P(y)) ? (bignum_add_unsigned(x, y, 1))
                                           : (bignum_subtract_unsigned(y, x)))
                 : ((BIGNUM_NEGATIVE_P(y)) ? (bignum_subtract_unsigned(x, y))
                                           : (bignum_add_unsigned(x, y, 0)))));
}

// Allocates memory
bignum* factor_vm::bignum_subtract(bignum* x, bignum* y) {
  return ((BIGNUM_ZERO_P(x))
              ? ((BIGNUM_ZERO_P(y)) ? (y) : (bignum_new_sign(
                                                y, (!(BIGNUM_NEGATIVE_P(y))))))
              : ((BIGNUM_ZERO_P(y))
                     ? (x)
                     : ((BIGNUM_NEGATIVE_P(x))
                            ? ((BIGNUM_NEGATIVE_P(y))
                                   ? (bignum_subtract_unsigned(y, x))
                                   : (bignum_add_unsigned(x, y, 1)))
                            : ((BIGNUM_NEGATIVE_P(y))
                                   ? (bignum_add_unsigned(x, y, 0))
                                   : (bignum_subtract_unsigned(x, y))))));
}

#ifdef BIGNUM_HAVE_TWODIGIT
static const bignum_length_type KARATSUBA_THRESHOLD = 32;

#ifdef FACTOR_64
// Möller–Granlund 2-by-1 reciprocal division (Algorithm 2 & 4, IEEE TC 2011).
// Precondition: (d >> 63) == 1. Computes floor((2^128 - 1) / d) - 2^64 with
// zero hardware or software division instructions.
static inline uint64_t invert_limb_64(uint64_t d) {
  FACTOR_ASSERT((d >> 63) == 1);
  struct InvertLimbTable {
    uint16_t data[256];
  };
  static constexpr InvertLimbTable vtab = []() constexpr {
    InvertLimbTable t{};
    for (int i = 0; i < 256; i++)
      t.data[i] = (uint16_t)(((1U << 19) - 3U * (1U << 8)) / (256U + i));
    return t;
  }();
  uint64_t d0 = d & 1;
  uint64_t d9 = d >> 55;
  uint64_t d40 = (d >> 24) + 1;
  uint64_t d63 = (d >> 1) + d0;
  uint64_t v0 = vtab.data[d9 - 256];
  uint64_t v1 = (v0 << 11) - ((v0 * v0 * d40) >> 40) - 1;
  uint64_t v2 = (v1 << 13) + ((v1 * ((UINT64_C(1) << 60) - v1 * d40)) >> 47);
  uint64_t e = (UINT64_C(0) - v2 * d63) + (v2 >> 1) * d0;
  uint64_t v3 = (v2 << 31) + (uint64_t)(((bignum_utwodigit_type)v2 * e) >> 65);
  bignum_utwodigit_type prod = (bignum_utwodigit_type)v3 * d;
  uint64_t hi = (uint64_t)(prod >> 64);
  uint64_t lo = (uint64_t)prod;
  if (hi < ~d || ~lo >= d)
    v3 += 1;
  return v3;
}

// Divides (u1 * 2^64 + u0) by normalized d (d >= 2^63) using precomputed
// inv = invert_limb_64(d), requiring u1 < d. Returns quotient and stores
// remainder in *rem_out.
static inline uint64_t udiv_qrnnd_preinv(uint64_t u1, uint64_t u0,
                                         uint64_t d, uint64_t inv,
                                         uint64_t* rem_out) {
  FACTOR_ASSERT((d >> 63) == 1 && u1 < d);
  bignum_utwodigit_type prod =
      (bignum_utwodigit_type)inv * u1 + (((bignum_utwodigit_type)u1 << 64) | u0);
  uint64_t q1 = (uint64_t)(prod >> 64);
  uint64_t q0 = (uint64_t)prod;
  q1 += 1;
  uint64_t r = u0 - q1 * d;
  if (r > q0) {
    q1 -= 1;
    r += d;
  }
  if (r >= d) {
    q1 += 1;
    r -= d;
  }
  *rem_out = r;
  return q1;
}
#endif

static inline bignum_length_type effective_len(const bignum_digit_type* x,
                                               bignum_length_type n) {
  while (n > 0 && x[n - 1] == 0)
    n--;
  return n;
}

static void schoolbook_mul_digits(const bignum_digit_type* FACTOR_RESTRICT x,
                                  bignum_length_type nx,
                                  const bignum_digit_type* FACTOR_RESTRICT y,
                                  bignum_length_type ny,
                                  bignum_digit_type* FACTOR_RESTRICT r) {
  // First outer pass writes r[0..ny] directly so callers need not pre-zero r.
  bignum_utwodigit_type x0 = (cell)x[0];
  if (x0 == 0) {
    memset(r, 0, (size_t)(ny + 1) * sizeof(bignum_digit_type));
  } else {
    bignum_utwodigit_type carry = 0;
    for (bignum_length_type j = 0; j < ny; j++) {
      carry += x0 * (cell)y[j];
      r[j] = (bignum_digit_type)(carry & BIGNUM_DIGIT_MASK);
      carry >>= BIGNUM_DIGIT_LENGTH;
    }
    r[ny] = (bignum_digit_type)carry;
  }
  for (bignum_length_type i = 1; i < nx; i++) {
    bignum_utwodigit_type xi = (cell)x[i];
    bignum_digit_type* FACTOR_RESTRICT pr = r + i;
    if (xi == 0) {
      pr[ny] = 0;
      continue;
    }
    bignum_utwodigit_type carry = 0;
    for (bignum_length_type j = 0; j < ny; j++) {
      carry += (cell)pr[j] + xi * (cell)y[j];
      pr[j] = (bignum_digit_type)(carry & BIGNUM_DIGIT_MASK);
      carry >>= BIGNUM_DIGIT_LENGTH;
    }
    pr[ny] = (bignum_digit_type)carry;
  }
}

static void schoolbook_square_digits(const bignum_digit_type* FACTOR_RESTRICT x,
                                     bignum_length_type n,
                                     bignum_digit_type* FACTOR_RESTRICT z) {
  for (bignum_length_type i = 0; i < n; i++) {
    bignum_utwodigit_type f = (cell)x[i];
    if (f == 0)
      continue;
    bignum_digit_type* FACTOR_RESTRICT pz = z + (i << 1);
    bignum_utwodigit_type carry = (cell)*pz + f * f;
    *pz++ = (bignum_digit_type)(carry & BIGNUM_DIGIT_MASK);
    carry >>= BIGNUM_DIGIT_LENGTH;

    f <<= 1;
    for (bignum_length_type j = i + 1; j < n; j++) {
      carry += (cell)*pz + (bignum_utwodigit_type)(cell)x[j] * f;
      *pz++ = (bignum_digit_type)(carry & BIGNUM_DIGIT_MASK);
      carry >>= BIGNUM_DIGIT_LENGTH;
    }
    if (carry) {
      carry += (cell)*pz;
      *pz++ = (bignum_digit_type)(carry & BIGNUM_DIGIT_MASK);
      carry >>= BIGNUM_DIGIT_LENGTH;
    }
    if (carry)
      *pz += (bignum_digit_type)(carry & BIGNUM_DIGIT_MASK);
  }
}

static bignum_digit_type add_digits(const bignum_digit_type* FACTOR_RESTRICT a,
                                    bignum_length_type na,
                                    const bignum_digit_type* FACTOR_RESTRICT b,
                                    bignum_length_type nb,
                                    bignum_digit_type* FACTOR_RESTRICT out) {
  // Requires na >= nb.
  cell carry = 0;
  bignum_length_type i = 0;
  for (; i < nb; i++) {
    cell sum = (cell)a[i] + (cell)b[i] + carry;
    out[i] = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
    carry = sum >> BIGNUM_DIGIT_LENGTH;
  }
  for (; i < na; i++) {
    cell sum = (cell)a[i] + carry;
    out[i] = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
    carry = sum >> BIGNUM_DIGIT_LENGTH;
  }
  return (bignum_digit_type)carry;
}

static void add_into_digits(bignum_digit_type* FACTOR_RESTRICT dst,
                            bignum_length_type ndst,
                            const bignum_digit_type* FACTOR_RESTRICT src,
                            bignum_length_type nsrc, bignum_length_type shift) {
  cell carry = 0;
  bignum_length_type i = 0;
  for (; i < nsrc; i++) {
    cell sum = (cell)dst[shift + i] + (cell)src[i] + carry;
    dst[shift + i] = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
    carry = sum >> BIGNUM_DIGIT_LENGTH;
  }
  bignum_length_type pos = shift + i;
  while (carry && pos < ndst) {
    cell sum = (cell)dst[pos] + carry;
    dst[pos] = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
    carry = sum >> BIGNUM_DIGIT_LENGTH;
    pos++;
  }
}

static void sub_from_digits(bignum_digit_type* FACTOR_RESTRICT dst,
                            bignum_length_type ndst,
                            const bignum_digit_type* FACTOR_RESTRICT src,
                            bignum_length_type nsrc) {
  cell borrow = 0;
  bignum_length_type i = 0;
  for (; i < nsrc; i++) {
    cell diff = (cell)dst[i] - (cell)src[i] - borrow;
    dst[i] = (bignum_digit_type)(diff & BIGNUM_DIGIT_MASK);
    borrow = diff >> (WORD_SIZE - 1);
  }
  while (borrow && i < ndst) {
    cell diff = (cell)dst[i] - borrow;
    dst[i] = (bignum_digit_type)(diff & BIGNUM_DIGIT_MASK);
    borrow = diff >> (WORD_SIZE - 1);
    i++;
  }
}

static int cmp_digits(const bignum_digit_type* a, bignum_length_type na,
                      const bignum_digit_type* b, bignum_length_type nb) {
  na = effective_len(a, na);
  nb = effective_len(b, nb);
  if (na != nb)
    return na > nb ? 1 : -1;
  for (bignum_length_type i = na - 1; i >= 0; i--) {
    if (a[i] != b[i])
      return a[i] > b[i] ? 1 : -1;
  }
  return 0;
}

static bignum_length_type abs_diff_digits(
    const bignum_digit_type* a, bignum_length_type na,
    const bignum_digit_type* b, bignum_length_type nb,
    bignum_digit_type* FACTOR_RESTRICT out) {
  if (cmp_digits(a, na, b, nb) < 0) {
    std::swap(a, b);
    std::swap(na, nb);
  }
  cell borrow = 0;
  bignum_length_type i = 0;
  for (; i < nb; i++) {
    cell diff = (cell)a[i] - (cell)b[i] - borrow;
    out[i] = (bignum_digit_type)(diff & BIGNUM_DIGIT_MASK);
    borrow = diff >> (WORD_SIZE - 1);
  }
  for (; i < na; i++) {
    cell diff = (cell)a[i] - borrow;
    out[i] = (bignum_digit_type)(diff & BIGNUM_DIGIT_MASK);
    borrow = diff >> (WORD_SIZE - 1);
  }
  return effective_len(out, na);
}

static bignum_length_type karatsuba_scratch_size(bignum_length_type n) {
  if (n < KARATSUBA_THRESHOLD)
    return 0;
  return 6 * n + 64;
}

static void karatsuba_mul_digits(const bignum_digit_type* x,
                                 bignum_length_type nx,
                                 const bignum_digit_type* y,
                                 bignum_length_type ny,
                                 bignum_digit_type* r,
                                 bignum_digit_type* scratch) {
  nx = effective_len(x, nx);
  ny = effective_len(y, ny);
  if (nx == 0 || ny == 0)
    return;
  if (nx < ny) {
    std::swap(x, y);
    std::swap(nx, ny);
  }
  if (ny < KARATSUBA_THRESHOLD) {
    schoolbook_mul_digits(x, nx, y, ny, r);
    return;
  }
  // Unbalanced operands: split x into ny-sized chunks.
  if (nx >= 2 * ny) {
    bignum_digit_type* chunk_buf = scratch;
    bignum_digit_type* deeper = scratch + 2 * ny;
    bignum_length_type offset = 0;
    while (offset < nx) {
      bignum_length_type chunk = std::min(ny, nx - offset);
      memset(chunk_buf, 0, (size_t)(chunk + ny) * sizeof(bignum_digit_type));
      karatsuba_mul_digits(x + offset, chunk, y, ny, chunk_buf, deeper);
      bignum_length_type clen = effective_len(chunk_buf, chunk + ny);
      add_into_digits(r, nx + ny, chunk_buf, clen, offset);
      offset += chunk;
    }
    return;
  }

  bignum_length_type k = nx / 2;
  const bignum_digit_type* x0 = x;
  bignum_length_type nx0 = k;
  const bignum_digit_type* x1 = x + k;
  bignum_length_type nx1 = nx - k;

  const bignum_digit_type* y0 = y;
  bignum_length_type ny0 = k;
  const bignum_digit_type* y1 = y + k;
  bignum_length_type ny1 = ny - k;

  bignum_length_type sx_len = std::max(nx0, nx1) + 1;
  bignum_length_type sy_len = std::max(ny0, ny1) + 1;
  bignum_length_type z1_len = sx_len + sy_len;

  bignum_digit_type* sum_x = scratch;
  bignum_digit_type* sum_y = sum_x + sx_len;
  bignum_digit_type* z1_buf = sum_y + sy_len;
  bignum_digit_type* deeper = z1_buf + z1_len;

  // z0 = x0 * y0 in r[0..2k)
  karatsuba_mul_digits(x0, nx0, y0, ny0, r, deeper);
  // z2 = x1 * y1 in r[2k..nx+ny)
  karatsuba_mul_digits(x1, nx1, y1, ny1, r + 2 * k, deeper);

  // sum_x = x0 + x1, sum_y = y0 + y1
  if (nx0 >= nx1)
    sum_x[nx0] = add_digits(x0, nx0, x1, nx1, sum_x);
  else
    sum_x[nx1] = add_digits(x1, nx1, x0, nx0, sum_x);

  if (ny0 >= ny1)
    sum_y[ny0] = add_digits(y0, ny0, y1, ny1, sum_y);
  else
    sum_y[ny1] = add_digits(y1, ny1, y0, ny0, sum_y);

  bignum_length_type esx = effective_len(sum_x, sx_len);
  bignum_length_type esy = effective_len(sum_y, sy_len);
  memset(z1_buf, 0, (size_t)z1_len * sizeof(bignum_digit_type));
  karatsuba_mul_digits(sum_x, esx, sum_y, esy, z1_buf, deeper);

  sub_from_digits(z1_buf, z1_len, r, 2 * k);
  sub_from_digits(z1_buf, z1_len, r + 2 * k, nx1 + ny1);

  bignum_length_type ez1 = effective_len(z1_buf, z1_len);
  add_into_digits(r, nx + ny, z1_buf, ez1, k);
}

static void karatsuba_square_digits(const bignum_digit_type* x,
                                    bignum_length_type n,
                                    bignum_digit_type* r,
                                    bignum_digit_type* scratch) {
  n = effective_len(x, n);
  if (n == 0)
    return;
  if (n < KARATSUBA_THRESHOLD) {
    schoolbook_square_digits(x, n, r);
    return;
  }

  bignum_length_type k = n / 2;
  const bignum_digit_type* x0 = x;
  bignum_length_type n0 = k;
  const bignum_digit_type* x1 = x + k;
  bignum_length_type n1 = n - k;

  // Scratch: [diff (n1) | zd (2*n1) | mid (2*n1 + 1) | deeper...]
  bignum_digit_type* diff = scratch;
  bignum_digit_type* zd = diff + n1;
  bignum_digit_type* mid = zd + 2 * n1;
  bignum_length_type mid_len = 2 * n1 + 1;
  bignum_digit_type* deeper = mid + mid_len;

  // z0 = x0^2 in r[0..2k), z2 = x1^2 in r[2k..2n)
  karatsuba_square_digits(x0, n0, r, deeper);
  karatsuba_square_digits(x1, n1, r + 2 * k, deeper);

  // zd = |x1 - x0|^2
  bignum_length_type dlen = abs_diff_digits(x1, n1, x0, n0, diff);
  memset(zd, 0, (size_t)(2 * n1) * sizeof(bignum_digit_type));
  karatsuba_square_digits(diff, dlen, zd, deeper);

  // mid = z0 + z2 - zd = 2 * x0 * x1
  mid[2 * n1] = add_digits(r + 2 * k, 2 * n1, r, 2 * n0, mid);
  sub_from_digits(mid, mid_len, zd, 2 * dlen);

  bignum_length_type emid = effective_len(mid, mid_len);
  add_into_digits(r, 2 * n, mid, emid, k);
}

// Allocates memory
bignum* factor_vm::bignum_square(bignum* x_) {
  bignum_length_type length = BIGNUM_LENGTH(x_);
  if (length == 0)
    return BIGNUM_ZERO();
  if (length == 1) {
    bignum_digit_type d = BIGNUM_REF(x_, 0);
    if (d == 1)
      return BIGNUM_ONE(0);
    bignum_utwodigit_type prod =
        (bignum_utwodigit_type)(cell)d * (bignum_utwodigit_type)(cell)d;
    bignum_digit_type hi = (bignum_digit_type)(prod >> BIGNUM_DIGIT_LENGTH);
    bignum* z = allot_bignum(hi ? 2 : 1, 0);
    BIGNUM_REF(z, 0) = (bignum_digit_type)(prod & BIGNUM_DIGIT_MASK);
    if (hi)
      BIGNUM_REF(z, 1) = hi;
    return z;
  }
  data_root<bignum> x(x_, this);
  bignum* z = allot_bignum_zeroed(length + length, 0);

  bignum_digit_type* scan_z = BIGNUM_START_PTR(z);
  bignum_digit_type* scan_x = BIGNUM_START_PTR(x);

  if (length < KARATSUBA_THRESHOLD) {
    schoolbook_square_digits(scan_x, length, scan_z);
  } else {
    bignum_length_type scratch_len = karatsuba_scratch_size(length);
    bignum_digit_type stack_scratch[1536];
    if (scratch_len <= (bignum_length_type)(sizeof(stack_scratch) / sizeof(stack_scratch[0]))) {
      karatsuba_square_digits(scan_x, length, scan_z, stack_scratch);
    } else {
      std::unique_ptr<bignum_digit_type[]> heap_scratch(
          new bignum_digit_type[scratch_len]);
      karatsuba_square_digits(scan_x, length, scan_z, heap_scratch.get());
    }
  }
  return (bignum_trim(z));
}
#else
bignum* factor_vm::bignum_square(bignum* x_) {
  return bignum_multiply(x_, x_);
}
#endif

// Allocates memory
bignum* factor_vm::bignum_multiply(bignum* x, bignum* y) {
  bignum_length_type x_length = (BIGNUM_LENGTH(x));
  bignum_length_type y_length = (BIGNUM_LENGTH(y));
  if (x_length == 0)
    return (x);
  if (y_length == 0)
    return (y);
  int negative_p = ((BIGNUM_NEGATIVE_P(x)) ? (!(BIGNUM_NEGATIVE_P(y)))
                                           : (BIGNUM_NEGATIVE_P(y)));
  if (x_length == 1) {
    bignum_digit_type digit = (BIGNUM_REF(x, 0));
    if (digit == 1)
      return (bignum_maybe_new_sign(y, negative_p));
#ifdef BIGNUM_HAVE_TWODIGIT
    if (y_length == 1) {
      bignum_digit_type yd = BIGNUM_REF(y, 0);
      if (yd == 1)
        return (bignum_maybe_new_sign(x, negative_p));
      bignum_utwodigit_type prod =
          (bignum_utwodigit_type)digit * (bignum_utwodigit_type)yd;
      bignum_digit_type hi = (bignum_digit_type)(prod >> BIGNUM_DIGIT_LENGTH);
      bignum* r = allot_bignum(hi ? 2 : 1, negative_p);
      BIGNUM_REF(r, 0) = (bignum_digit_type)(prod & BIGNUM_DIGIT_MASK);
      if (hi)
        BIGNUM_REF(r, 1) = hi;
      return r;
    }
    return (bignum_multiply_unsigned_small_factor(y, digit, negative_p));
#else
    if (digit < BIGNUM_RADIX_ROOT)
      return (bignum_multiply_unsigned_small_factor(y, digit, negative_p));
#endif
  }
  if (y_length == 1) {
    bignum_digit_type digit = (BIGNUM_REF(y, 0));
    if (digit == 1)
      return (bignum_maybe_new_sign(x, negative_p));
#ifdef BIGNUM_HAVE_TWODIGIT
    return (bignum_multiply_unsigned_small_factor(x, digit, negative_p));
#else
    if (digit < BIGNUM_RADIX_ROOT)
      return (bignum_multiply_unsigned_small_factor(x, digit, negative_p));
#endif
  }
#ifdef BIGNUM_HAVE_TWODIGIT
  if (x == y) {
    return bignum_square(x);
  }
#endif
  return (bignum_multiply_unsigned(x, y, negative_p));
}

// Allocates memory
void factor_vm::bignum_divide(bignum* numerator, bignum* denominator,
                              bignum** quotient, bignum** remainder) {
  if (BIGNUM_ZERO_P(denominator)) {
    divide_by_zero_error();
  }
  if (BIGNUM_ZERO_P(numerator)) {
    (*quotient) = numerator;
    (*remainder) = numerator;
  } else {
    int r_negative_p = (BIGNUM_NEGATIVE_P(numerator));
    int q_negative_p =
        ((BIGNUM_NEGATIVE_P(denominator)) ? (!r_negative_p) : r_negative_p);
    switch (bignum_compare_unsigned(numerator, denominator)) {
      case BIGNUM_COMPARISON_EQUAL: {
        (*quotient) = (BIGNUM_ONE(q_negative_p));
        (*remainder) = (BIGNUM_ZERO());
        break;
      }
      case BIGNUM_COMPARISON_LESS: {
        (*quotient) = (BIGNUM_ZERO());
        (*remainder) = numerator;
        break;
      }
      case BIGNUM_COMPARISON_GREATER: {
        if ((BIGNUM_LENGTH(denominator)) == 1) {
          bignum_digit_type digit = (BIGNUM_REF(denominator, 0));
          if (digit == 1) {
            (*quotient) = (bignum_maybe_new_sign(numerator, q_negative_p));
            (*remainder) = (BIGNUM_ZERO());
            break;
          }
#if defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT)
          bignum_divide_unsigned_medium_denominator(
              numerator, digit, quotient, remainder, q_negative_p,
              r_negative_p);
          break;
#else
          if (digit < BIGNUM_RADIX_ROOT) {
            bignum_divide_unsigned_small_denominator(numerator, digit, quotient,
                                                     remainder, q_negative_p,
                                                     r_negative_p);
            break;
          } else {
            bignum_divide_unsigned_medium_denominator(
                numerator, digit, quotient, remainder, q_negative_p,
                r_negative_p);
            break;
          }
#endif
        }
        bignum_divide_unsigned_large_denominator(
            numerator, denominator, quotient, remainder, q_negative_p,
            r_negative_p);
        break;
      }
    }
  }
}

// Allocates memory
bignum* factor_vm::bignum_quotient(bignum* numerator, bignum* denominator) {
  if (BIGNUM_ZERO_P(denominator)) {
    divide_by_zero_error();
  }
  if (BIGNUM_ZERO_P(numerator))
    return numerator;
  {
    int q_negative_p =
        ((BIGNUM_NEGATIVE_P(denominator)) ? (!(BIGNUM_NEGATIVE_P(numerator)))
                                          : (BIGNUM_NEGATIVE_P(numerator)));
    switch (bignum_compare_unsigned(numerator, denominator)) {
      case BIGNUM_COMPARISON_EQUAL:
        return (BIGNUM_ONE(q_negative_p));
      case BIGNUM_COMPARISON_LESS:
        return (BIGNUM_ZERO());
      case BIGNUM_COMPARISON_GREATER:
      default: // to appease gcc -Wall
               {
        bignum* quotient;
        if ((BIGNUM_LENGTH(denominator)) == 1) {
          bignum_digit_type digit = (BIGNUM_REF(denominator, 0));
          if (digit == 1)
            return (bignum_maybe_new_sign(numerator, q_negative_p));
#if defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT)
          bignum_divide_unsigned_medium_denominator(
              numerator, digit, (&quotient), NULL, q_negative_p, 0);
#else
          if (digit < BIGNUM_RADIX_ROOT)
            bignum_divide_unsigned_small_denominator(
                numerator, digit, (&quotient), NULL, q_negative_p, 0);
          else
            bignum_divide_unsigned_medium_denominator(
                numerator, digit, (&quotient), NULL, q_negative_p, 0);
#endif
        } else
          bignum_divide_unsigned_large_denominator(
              numerator, denominator, (&quotient), NULL, q_negative_p, 0);
        return (quotient);
      }
    }
  }
}

// Allocates memory
bignum* factor_vm::bignum_remainder(bignum* numerator, bignum* denominator) {
  if (BIGNUM_ZERO_P(denominator)) {
    divide_by_zero_error();
  }
  if (BIGNUM_ZERO_P(numerator))
    return numerator;
  switch (bignum_compare_unsigned(numerator, denominator)) {
    case BIGNUM_COMPARISON_EQUAL:
      return (BIGNUM_ZERO());
    case BIGNUM_COMPARISON_LESS:
      return numerator;
    case BIGNUM_COMPARISON_GREATER:
    default: // to appease gcc -Wall
             {
      bignum* remainder;
      if ((BIGNUM_LENGTH(denominator)) == 1) {
        bignum_digit_type digit = (BIGNUM_REF(denominator, 0));
        if (digit == 1)
          return (BIGNUM_ZERO());
        return bignum_digit_to_bignum(bignum_mod_digit(numerator, digit),
                                      BIGNUM_NEGATIVE_P(numerator));
      } else
        bignum_divide_unsigned_large_denominator(
            numerator, denominator, NULL, (&remainder), 0,
            (BIGNUM_NEGATIVE_P(numerator)));
      return (remainder);
    }
  }
}

// cell_to_bignum, fixnum_to_bignum, int64_to_bignum, uint64_to_bignum
// int32_to_bignum, int64_to_bignum
// Allocates memory
#define FOO_TO_BIGNUM_SIGNED(name, type, utype)                       \
  bignum* factor_vm::name##_to_bignum(type n) {                       \
    int negative_p;                                                   \
    /* Special cases win when these small constants are cached. */    \
    if (n == 0)                                                       \
      return (BIGNUM_ZERO());                                         \
    if (n == 1)                                                       \
      return (BIGNUM_ONE(0));                                         \
    if (n < (type) 0 && n == (type) -1)                               \
      return (BIGNUM_ONE(1));                                         \
    {                                                                 \
      /* The magnitude of the signed minimum requires unsigned negation. */ \
      negative_p = n < (type) 0;                                      \
      utype accumulator = static_cast<utype>(n);                      \
      if (negative_p)                                                 \
        accumulator = utype(0) - accumulator;                         \
      if (accumulator < BIGNUM_RADIX)                                 \
      {                                                               \
        bignum* result = allot_bignum(1, negative_p);                 \
        bignum_digit_type* scan = (BIGNUM_START_PTR(result));         \
        *scan = (accumulator & BIGNUM_DIGIT_MASK);                    \
        return (result);                                              \
      } else {                                                        \
        bignum_digit_type result_digits[BIGNUM_DIGITS_FOR(type)];     \
        bignum_digit_type* end_digits = result_digits;                \
        do {                                                          \
          (*end_digits++) = (accumulator & BIGNUM_DIGIT_MASK);        \
          accumulator >>= BIGNUM_DIGIT_LENGTH;                        \
        } while (accumulator != 0);                                   \
        bignum* result =                                              \
           (allot_bignum((end_digits - result_digits), negative_p));  \
        bignum_digit_type* scan_digits = result_digits;               \
        bignum_digit_type* scan_result = (BIGNUM_START_PTR(result));  \
        while (scan_digits < end_digits)                              \
          (*scan_result++) = (*scan_digits++);                        \
        return (result);                                              \
      }                                                               \
    }                                                                 \
  }

// Allocates memory
#define FOO_TO_BIGNUM_UNSIGNED(name, type, utype)                     \
  bignum* factor_vm::name##_to_bignum(type n) {                       \
    /* Special cases win when these small constants are cached. */    \
    if (n == 0)                                                       \
      return (BIGNUM_ZERO());                                         \
    if (n == 1)                                                       \
      return (BIGNUM_ONE(0));                                         \
    {                                                                 \
      utype accumulator = n;                                          \
      if (accumulator < BIGNUM_RADIX)                                 \
      {                                                               \
        bignum* result = allot_bignum(1, false);                      \
        bignum_digit_type* scan = (BIGNUM_START_PTR(result));         \
        *scan = (accumulator & BIGNUM_DIGIT_MASK);                    \
        return (result);                                              \
      } else {                                                        \
        bignum_digit_type result_digits[BIGNUM_DIGITS_FOR(type)];     \
        bignum_digit_type* end_digits = result_digits;                \
        do {                                                          \
          (*end_digits++) = (accumulator & BIGNUM_DIGIT_MASK);        \
          accumulator >>= BIGNUM_DIGIT_LENGTH;                        \
        } while (accumulator != 0);                                   \
        bignum* result =                                              \
           (allot_bignum((end_digits - result_digits), false));       \
        bignum_digit_type* scan_digits = result_digits;               \
        bignum_digit_type* scan_result = (BIGNUM_START_PTR(result));  \
        while (scan_digits < end_digits)                              \
          (*scan_result++) = (*scan_digits++);                        \
        return (result);                                              \
      }                                                               \
    }                                                                 \
  }

FOO_TO_BIGNUM_SIGNED(fixnum, fixnum, cell)
FOO_TO_BIGNUM_UNSIGNED(cell, cell, cell)
FOO_TO_BIGNUM_SIGNED(int64, int64_t, uint64_t)
FOO_TO_BIGNUM_UNSIGNED(uint64, uint64_t, uint64_t)
#ifndef FACTOR_64
FOO_TO_BIGNUM_SIGNED(int32, int32_t, uint32_t)
FOO_TO_BIGNUM_UNSIGNED(uint32, uint32_t, uint32_t)
#endif

// cannot allocate memory
// bignum_to_cell, bignum_to_fixnum, bignum_to_int64, bignum_to_uint64
// bignum_to_int32, bignum_to_uint32
#define BIGNUM_TO_FOO(name, type, utype)                                       \
  type bignum_to_##name(bignum* bn) {                                          \
    bignum_length_type len = BIGNUM_LENGTH(bn);                                \
    if (len == 0)                                                              \
      return (0);                                                              \
    bignum_length_type max_digits = (bignum_length_type)BIGNUM_DIGITS_FOR(utype); \
    if (len > max_digits)                                                      \
      len = max_digits;                                                        \
    utype accumulator = 0;                                                     \
    bignum_digit_type* start = (BIGNUM_START_PTR(bn));                         \
    bignum_digit_type* scan = (start + len);                                   \
    while (start < scan)                                                       \
      accumulator = ((accumulator << BIGNUM_DIGIT_LENGTH) + (utype)(*--scan)); \
    if (BIGNUM_NEGATIVE_P(bn))                                                 \
      accumulator = utype(0) - accumulator;                                    \
    return static_cast<type>(accumulator);                                     \
  }

BIGNUM_TO_FOO(cell, cell, cell)
BIGNUM_TO_FOO(fixnum, fixnum, cell)
BIGNUM_TO_FOO(int64, int64_t, uint64_t)
BIGNUM_TO_FOO(uint64, uint64_t, uint64_t)
#ifndef FACTOR_64
BIGNUM_TO_FOO(int32, int32_t, uint32_t)
BIGNUM_TO_FOO(uint32, uint32_t, uint32_t)
#endif

bool bignum_fits_fixnum_p(bignum* bn) {
  fixnum len = BIGNUM_LENGTH(bn);
  if (len == 0)
    return true;
  if (len > 1)
    return false;
  bignum_digit_type dig = BIGNUM_START_PTR(bn)[0];
  return (BIGNUM_NEGATIVE_P(bn) && dig <= -fixnum_min) ||
      (!BIGNUM_NEGATIVE_P(bn) && dig <= fixnum_max);
}

cell bignum_maybe_to_fixnum(bignum* bn) {
  fixnum len = BIGNUM_LENGTH(bn);
  if (len == 0)
    return tag_fixnum(0);
  if (len == 1) {
    bignum_digit_type dig = BIGNUM_START_PTR(bn)[0];
    if (BIGNUM_NEGATIVE_P(bn)) {
      if (dig <= -fixnum_min)
        return tag_fixnum(-dig);
    } else if (dig <= fixnum_max) {
      return tag_fixnum(dig);
    }
  }
  return tag<bignum>(bn);
}

// May allocate memory on error (general_error)
fixnum factor_vm::bignum_to_fixnum_strict(bignum* bn) {
  if (!bignum_fits_fixnum_p(bn)) {
    general_error(ERROR_OUT_OF_FIXNUM_RANGE, tag<bignum>(bn), false_object);
  }
  fixnum fix = bignum_to_fixnum(bn);
  FACTOR_ASSERT(fix <= fixnum_max && fix >= fixnum_min);
  return fix;
}

// Allocates memory
bignum* factor_vm::double_to_bignum(double x) {
  uint64_t bits;
  memcpy(&bits, &x, sizeof(bits));
  int negative_p = (int)(bits >> 63);
  int biased_exp = (int)((bits >> 52) & 0x7FF);
  if (biased_exp == 0x7FF)
    return BIGNUM_ZERO(); // NaN or Inf
  int exp = biased_exp - 1023;
  if (exp < 0)
    return BIGNUM_ZERO(); // |x| < 1.0 (includes +-0.0 and subnormals)
  if (exp == 0)
    return BIGNUM_ONE(negative_p); // 1.0 <= |x| < 2.0

  uint64_t mant = (UINT64_C(1) << 52) | (bits & ((UINT64_C(1) << 52) - 1));
  if (exp <= 52) {
    uint64_t val = mant >> (52 - exp);
#ifdef FACTOR_64
    bignum* result = allot_bignum(1, negative_p);
    BIGNUM_REF(result, 0) = (bignum_digit_type)val;
    return result;
#else
    bignum_length_type len = (val >= (uint64_t)BIGNUM_RADIX) ? 2 : 1;
    bignum* result = allot_bignum(len, negative_p);
    BIGNUM_REF(result, 0) = (bignum_digit_type)(val & BIGNUM_DIGIT_MASK);
    if (len == 2)
      BIGNUM_REF(result, 1) = (bignum_digit_type)(val >> BIGNUM_DIGIT_LENGTH);
    return result;
#endif
  }

  int shift = exp - 52;
  bignum_length_type length = (exp / (int)BIGNUM_DIGIT_LENGTH) + 1;
  bignum* result = allot_bignum_zeroed(length, negative_p);
  bignum_digit_type* digits = BIGNUM_START_PTR(result);
  int digit_idx = shift / (int)BIGNUM_DIGIT_LENGTH;
  int bit_off = shift % (int)BIGNUM_DIGIT_LENGTH;
  digits[digit_idx] = (bignum_digit_type)((mant << bit_off) & BIGNUM_DIGIT_MASK);
  uint64_t rest = mant >> ((int)BIGNUM_DIGIT_LENGTH - bit_off);
  while (rest != 0) {
    digits[++digit_idx] = (bignum_digit_type)(rest & BIGNUM_DIGIT_MASK);
    rest >>= BIGNUM_DIGIT_LENGTH;
  }
  return result;
}

// Comparisons

int factor_vm::bignum_equal_p_unsigned(bignum* x, bignum* y) {
  bignum_length_type length = BIGNUM_LENGTH(x);
  if (length != BIGNUM_LENGTH(y))
    return 0;
  if (length == 0)
    return 1;
  if (length == 1)
    return BIGNUM_REF(x, 0) == BIGNUM_REF(y, 0);
  return memcmp(BIGNUM_START_PTR(x), BIGNUM_START_PTR(y),
                (size_t)length * sizeof(bignum_digit_type)) == 0
             ? 1
             : 0;
}

enum bignum_comparison factor_vm::bignum_compare_unsigned(bignum* x,
                                                          bignum* y) {
  bignum_length_type x_length = (BIGNUM_LENGTH(x));
  bignum_length_type y_length = (BIGNUM_LENGTH(y));
  if (x_length < y_length)
    return BIGNUM_COMPARISON_LESS;
  if (x_length > y_length)
    return BIGNUM_COMPARISON_GREATER;
  {
    bignum_digit_type* start_x = (BIGNUM_START_PTR(x));
    bignum_digit_type* scan_x = (start_x + x_length);
    bignum_digit_type* scan_y = ((BIGNUM_START_PTR(y)) + y_length);
    while (start_x < scan_x) {
      bignum_digit_type digit_x = (*--scan_x);
      bignum_digit_type digit_y = (*--scan_y);
      if (digit_x < digit_y)
        return BIGNUM_COMPARISON_LESS;
      if (digit_x > digit_y)
        return BIGNUM_COMPARISON_GREATER;
    }
  }
  return BIGNUM_COMPARISON_EQUAL;
}

// Addition

// Allocates memory
bignum* factor_vm::bignum_add_unsigned(bignum* x_, bignum* y_, int negative_p) {
  data_root<bignum> x(x_, this);
  data_root<bignum> y(y_, this);
  if (BIGNUM_LENGTH(y) > BIGNUM_LENGTH(x)) {
    swap(x, y);
  }
  bignum_length_type x_length = BIGNUM_LENGTH(x);
  bignum_length_type y_length = BIGNUM_LENGTH(y);

  // Pre-check whether addition can carry out of the top limb so we allocate
  // exact length in the common case (avoiding a tenured-space reallot copy).
  bool may_carry_out;
  if (y_length < x_length) {
    may_carry_out = (BIGNUM_REF(x, x_length - 1) == BIGNUM_DIGIT_MASK);
  } else {
    cell top_sum = (cell)BIGNUM_REF(x, x_length - 1) +
                   (cell)BIGNUM_REF(y, x_length - 1) + 1;
    may_carry_out = (top_sum >= (cell)BIGNUM_RADIX);
  }

  bignum* r = allot_bignum(x_length + (may_carry_out ? 1 : 0), negative_p);

  const bignum_digit_type* scan_x = BIGNUM_START_PTR(x);
  const bignum_digit_type* end_x = scan_x + x_length;
  const bignum_digit_type* scan_y = BIGNUM_START_PTR(y);
  const bignum_digit_type* end_y = scan_y + y_length;
  bignum_digit_type* scan_r = BIGNUM_START_PTR(r);

  cell carry = 0;
  while (scan_y < end_y) {
    cell sum = (cell)(*scan_x++) + (cell)(*scan_y++) + carry;
    *scan_r++ = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
    carry = sum >> BIGNUM_DIGIT_LENGTH;
  }
  if (carry != 0) {
    while (scan_x < end_x) {
      cell sum = (cell)(*scan_x++) + 1;
      if (sum < (cell)BIGNUM_RADIX) {
        *scan_r++ = (bignum_digit_type)sum;
        carry = 0;
        break;
      }
      *scan_r++ = 0;
    }
  }
  if (scan_x < end_x) {
    memcpy(scan_r, scan_x, (size_t)(end_x - scan_x) * sizeof(bignum_digit_type));
  }
  if (carry != 0) {
    BIGNUM_ASSERT(may_carry_out);
    BIGNUM_REF(r, x_length) = 1;
    return r;
  }
  return may_carry_out ? bignum_shorten_length(r, x_length) : r;
}

// Subtraction

// Allocates memory
bignum* factor_vm::bignum_subtract_unsigned(bignum* x_, bignum* y_) {
  int negative_p = 0;
  switch (bignum_compare_unsigned(x_, y_)) {
    case BIGNUM_COMPARISON_EQUAL:
      return BIGNUM_ZERO();
    case BIGNUM_COMPARISON_LESS:
      std::swap(x_, y_);
      negative_p = 1;
      break;
    case BIGNUM_COMPARISON_GREATER:
      negative_p = 0;
      break;
  }
  data_root<bignum> x(x_, this);
  data_root<bignum> y(y_, this);
  bignum_length_type x_length = BIGNUM_LENGTH(x);
  bignum_length_type y_length = BIGNUM_LENGTH(y);

  bignum* r = allot_bignum(x_length, negative_p);

  const bignum_digit_type* scan_x = BIGNUM_START_PTR(x);
  const bignum_digit_type* end_x = scan_x + x_length;
  const bignum_digit_type* scan_y = BIGNUM_START_PTR(y);
  const bignum_digit_type* end_y = scan_y + y_length;
  bignum_digit_type* scan_r = BIGNUM_START_PTR(r);

  cell borrow = 0;
  while (scan_y < end_y) {
    cell diff = (cell)(*scan_x++) - (cell)(*scan_y++) - borrow;
    *scan_r++ = (bignum_digit_type)(diff & BIGNUM_DIGIT_MASK);
    borrow = diff >> (WORD_SIZE - 1);
  }
  if (borrow != 0) {
    while (scan_x < end_x) {
      bignum_digit_type xd = *scan_x++;
      if (xd != 0) {
        *scan_r++ = xd - 1;
        borrow = 0;
        break;
      }
      *scan_r++ = BIGNUM_DIGIT_MASK;
    }
  }
  BIGNUM_ASSERT(borrow == 0);
  if (scan_x < end_x) {
    memcpy(scan_r, scan_x, (size_t)(end_x - scan_x) * sizeof(bignum_digit_type));
  }
  return bignum_trim(r);
}

// Multiplication
// Maximum value for product_low or product_high:
// ((R * R) + (R * (R - 2)) + (R - 1))
// Maximum value for carry: ((R * (R - 1)) + (R - 1))
// where R == BIGNUM_RADIX_ROOT

// Allocates memory
bignum* factor_vm::bignum_multiply_unsigned(bignum* x_, bignum* y_,
                                            int negative_p) {

  data_root<bignum> x(x_, this);
  data_root<bignum> y(y_, this);

  if (BIGNUM_LENGTH(y) > BIGNUM_LENGTH(x)) {
    swap(x, y);
  }
  bignum_length_type x_length = BIGNUM_LENGTH(x);
  bignum_length_type y_length = BIGNUM_LENGTH(y);

#ifdef BIGNUM_HAVE_TWODIGIT
  if (y_length < KARATSUBA_THRESHOLD) {
    bignum* r = allot_bignum(x_length + y_length, negative_p);
    schoolbook_mul_digits(BIGNUM_START_PTR(x), x_length, BIGNUM_START_PTR(y),
                          y_length, BIGNUM_START_PTR(r));
    return bignum_trim(r);
  }
  bignum* r = allot_bignum_zeroed(x_length + y_length, negative_p);
  const bignum_digit_type* xp = BIGNUM_START_PTR(x);
  const bignum_digit_type* yp = BIGNUM_START_PTR(y);
  bignum_digit_type* rp = BIGNUM_START_PTR(r);
  bignum_length_type scratch_len =
      x_length >= 2 * y_length
          ? 2 * y_length + karatsuba_scratch_size(y_length)
          : karatsuba_scratch_size(x_length);
  bignum_digit_type stack_scratch[1536];
  if (scratch_len <= (bignum_length_type)(sizeof(stack_scratch) / sizeof(stack_scratch[0]))) {
    karatsuba_mul_digits(xp, x_length, yp, y_length, rp, stack_scratch);
  } else {
    std::unique_ptr<bignum_digit_type[]> heap_scratch(
        new bignum_digit_type[scratch_len]);
    karatsuba_mul_digits(xp, x_length, yp, y_length, rp, heap_scratch.get());
  }
  return bignum_trim(r);
#else
  bignum* r = (allot_bignum_zeroed((x_length + y_length), negative_p));
  {
    bignum_digit_type carry;
    bignum_digit_type y_digit_low;
    bignum_digit_type y_digit_high;
    bignum_digit_type x_digit_low;
    bignum_digit_type x_digit_high;
    bignum_digit_type product_low;
    bignum_digit_type* scan_r;
    bignum_digit_type* scan_y;

    bignum_digit_type* scan_x = BIGNUM_START_PTR(x);
    bignum_digit_type* end_x = (scan_x + x_length);
    bignum_digit_type* start_y = BIGNUM_START_PTR(y);
    bignum_digit_type* end_y = (start_y + y_length);
    bignum_digit_type* start_r = (BIGNUM_START_PTR(r));
#define x_digit x_digit_high
#define y_digit y_digit_high
#define product_high carry
    while (scan_x < end_x) {
      x_digit = (*scan_x++);
      x_digit_low = (HD_LOW(x_digit));
      x_digit_high = (HD_HIGH(x_digit));
      carry = 0;
      scan_y = start_y;
      scan_r = (start_r++);
      while (scan_y < end_y) {
        y_digit = (*scan_y++);
        y_digit_low = (HD_LOW(y_digit));
        y_digit_high = (HD_HIGH(y_digit));
        product_low =
            ((*scan_r) + (x_digit_low * y_digit_low) + (HD_LOW(carry)));
        product_high =
            ((x_digit_high * y_digit_low) + (x_digit_low * y_digit_high) +
             (HD_HIGH(product_low)) + (HD_HIGH(carry)));
        (*scan_r++) = (HD_CONS((HD_LOW(product_high)), (HD_LOW(product_low))));
        carry = ((x_digit_high * y_digit_high) + (HD_HIGH(product_high)));
      }
      (*scan_r) += carry;
    }
    return (bignum_trim(r));
#undef x_digit
#undef y_digit
#undef product_high
  }
#endif
}

// Allocates memory
bignum* factor_vm::bignum_multiply_unsigned_small_factor(bignum* x_,
                                                         bignum_digit_type y,
                                                         int negative_p) {
  data_root<bignum> x(x_, this);
  bignum_length_type length_x = BIGNUM_LENGTH(x);
#ifdef BIGNUM_HAVE_TWODIGIT
  // Single-pass fused multiply-and-copy for any 1-limb factor < BIGNUM_RADIX.
  bignum_utwodigit_type top_max =
      (bignum_utwodigit_type)BIGNUM_REF(x, length_x - 1) *
          (bignum_utwodigit_type)y +
      (bignum_utwodigit_type)(y - 1);
  bool may_carry_out = (top_max >> BIGNUM_DIGIT_LENGTH) != 0;
  bignum* p = allot_bignum(length_x + (may_carry_out ? 1 : 0), negative_p);
  const bignum_digit_type* src = BIGNUM_START_PTR(x);
  bignum_digit_type* dst = BIGNUM_START_PTR(p);
  bignum_utwodigit_type carry = 0;
  bignum_utwodigit_type f = (bignum_utwodigit_type)y;
  for (bignum_length_type i = 0; i < length_x; i++) {
    bignum_utwodigit_type prod = (bignum_utwodigit_type)src[i] * f + carry;
    dst[i] = (bignum_digit_type)(prod & BIGNUM_DIGIT_MASK);
    carry = prod >> BIGNUM_DIGIT_LENGTH;
  }
  if (carry != 0) {
    BIGNUM_ASSERT(may_carry_out);
    dst[length_x] = (bignum_digit_type)carry;
    return p;
  }
  return may_carry_out ? bignum_shorten_length(p, length_x) : p;
#else
  bignum* p = allot_bignum(length_x + 1, negative_p);
  bignum_destructive_copy(x.untagged(), p);
  BIGNUM_REF(p, length_x) = 0;
  bignum_destructive_scale_up(p, y);
  return bignum_trim(p);
#endif
}

void factor_vm::bignum_destructive_scale_up(bignum* bn,
                                            bignum_digit_type factor) {
  bignum_digit_type* scan = BIGNUM_START_PTR(bn);
  bignum_digit_type* end = scan + BIGNUM_LENGTH(bn);
#ifdef BIGNUM_HAVE_TWODIGIT
  bignum_utwodigit_type carry = 0;
  bignum_utwodigit_type f = (bignum_utwodigit_type)factor;
  while (scan < end) {
    bignum_utwodigit_type prod = (bignum_utwodigit_type)(*scan) * f + carry;
    *scan++ = (bignum_digit_type)(prod & BIGNUM_DIGIT_MASK);
    carry = prod >> BIGNUM_DIGIT_LENGTH;
  }
  BIGNUM_ASSERT(carry == 0);
#else
  bignum_digit_type carry = 0;
  bignum_digit_type two_digits;
  bignum_digit_type product_low;
#define product_high carry
  BIGNUM_ASSERT((factor > 1) && (factor < BIGNUM_RADIX_ROOT));
  while (scan < end) {
    two_digits = (*scan);
    product_low = ((factor * (HD_LOW(two_digits))) + (HD_LOW(carry)));
    product_high = ((factor * (HD_HIGH(two_digits))) + (HD_HIGH(product_low)) +
                    (HD_HIGH(carry)));
    (*scan++) = (HD_CONS((HD_LOW(product_high)), (HD_LOW(product_low))));
    carry = (HD_HIGH(product_high));
  }
  BIGNUM_ASSERT(carry == 0);
#undef product_high
#endif
}

// Division

// For help understanding this algorithm, see:
// Knuth, Donald E., "The Art of Computer Programming",
// volume 2, "Seminumerical Algorithms"
// section 4.3.1, "Multiple-Precision Arithmetic".

static inline void normalize_digits(const bignum_digit_type* FACTOR_RESTRICT src,
                                    bignum_length_type src_len,
                                    bignum_digit_type* FACTOR_RESTRICT dst,
                                    bignum_length_type dst_len,
                                    int shift_left) {
  int shift_right = BIGNUM_DIGIT_LENGTH - shift_left;
  cell mask = ((cell)1 << shift_right) - 1;
  cell carry = 0;
  for (bignum_length_type i = 0; i < src_len; i++) {
    cell digit = (cell)src[i];
    dst[i] = (bignum_digit_type)(((digit & mask) << shift_left) | carry);
    carry = digit >> shift_right;
  }
  if (src_len < dst_len)
    dst[src_len] = (bignum_digit_type)carry;
  else
    BIGNUM_ASSERT(carry == 0);
}

static inline void unnormalize_digits(bignum_digit_type* digits,
                                      bignum_length_type len,
                                      int shift_right) {
  int shift_left = BIGNUM_DIGIT_LENGTH - shift_right;
  cell mask = ((cell)1 << shift_right) - 1;
  cell carry = 0;
  for (bignum_length_type i = len; i > 0; i--) {
    cell digit = (cell)digits[i - 1];
    digits[i - 1] = (bignum_digit_type)((digit >> shift_right) | carry);
    carry = (digit & mask) << shift_left;
  }
  BIGNUM_ASSERT(carry == 0);
}

static inline bignum_digit_type divide_subtract_digits(
    const bignum_digit_type* FACTOR_RESTRICT v_start,
    const bignum_digit_type* v_end, bignum_digit_type guess,
    bignum_digit_type* FACTOR_RESTRICT u_start) {
  if (guess == 0)
    return 0;

  const bignum_digit_type* v_scan = v_start;
  bignum_digit_type* u_scan = u_start;

#if defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT)
  uint64_t g = (uint64_t)guess;
  uint64_t borrow = 0;
  while (v_scan < v_end) {
    bignum_utwodigit_type prod =
        (bignum_utwodigit_type)(uint64_t)(*v_scan++) * g + borrow;
    uint64_t prod_low = (uint64_t)prod & (uint64_t)BIGNUM_DIGIT_MASK;
    uint64_t prod_high = (uint64_t)(prod >> BIGNUM_DIGIT_LENGTH);
    uint64_t diff = (uint64_t)(*u_scan) - prod_low;
    *u_scan++ = (bignum_digit_type)(diff & (uint64_t)BIGNUM_DIGIT_MASK);
    borrow = prod_high + (diff >> 63);
  }
  if (borrow == 0)
    return guess;
  bignum_digit_type final_diff = (*u_scan) - (bignum_digit_type)borrow;
  if (final_diff >= 0) {
    *u_scan = final_diff;
    return guess;
  }
  *u_scan = final_diff + BIGNUM_RADIX;
#else
  bignum_digit_type carry = 0;
  {
    bignum_digit_type gl = (HD_LOW(guess));
    bignum_digit_type gh = (HD_HIGH(guess));
    bignum_digit_type v;
    bignum_digit_type pl;
    bignum_digit_type vl;
#define vh v
#define ph carry
#define diff pl
    while (v_scan < v_end) {
      v = (*v_scan++);
      vl = (HD_LOW(v));
      vh = (HD_HIGH(v));
      pl = ((vl * gl) + (HD_LOW(carry)));
      ph = ((vl * gh) + (vh * gl) + (HD_HIGH(pl)) + (HD_HIGH(carry)));
      diff = ((*u_scan) - (HD_CONS((HD_LOW(ph)), (HD_LOW(pl)))));
      if (diff < 0) {
        (*u_scan++) = (diff + BIGNUM_RADIX);
        carry = ((vh * gh) + (HD_HIGH(ph)) + 1);
      } else {
        (*u_scan++) = diff;
        carry = ((vh * gh) + (HD_HIGH(ph)));
      }
    }
    if (carry == 0)
      return (guess);
    diff = ((*u_scan) - carry);
    if (diff < 0)
      (*u_scan) = (diff + BIGNUM_RADIX);
    else {
      (*u_scan) = diff;
      return (guess);
    }
#undef vh
#undef ph
#undef diff
  }
#endif
  // Subtraction generated borrow, implying guess is one too large.
  // Add v back in to bring it back down.
  v_scan = v_start;
  u_scan = u_start;
  cell add_carry = 0;
  while (v_scan < v_end) {
    cell sum = (cell)(*v_scan++) + (cell)(*u_scan) + add_carry;
    *u_scan++ = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
    add_carry = sum >> BIGNUM_DIGIT_LENGTH;
  }
  if (add_carry)
    *u_scan = (bignum_digit_type)(((cell)(*u_scan) + 1) & BIGNUM_DIGIT_MASK);
  return guess - 1;
}

static void divide_digits_normalized(factor_vm* vm,
                                     bignum_digit_type* u_start,
                                     bignum_length_type u_length,
                                     const bignum_digit_type* v_start,
                                     bignum_length_type v_length,
                                     bignum_digit_type* q_start) {
  (void)vm;
  bignum_digit_type* u_scan = u_start + u_length;
  bignum_digit_type* u_scan_limit = u_start + v_length;
  bignum_digit_type* u_scan_start = u_scan - v_length;
  const bignum_digit_type* v_end = v_start + v_length;
  bignum_digit_type* q_scan =
      (q_start != NULL) ? (q_start + (u_length - v_length)) : NULL;
  bignum_digit_type v1 = v_end[-1];
  bignum_digit_type v2 = v_end[-2];

#if defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT)
  // v1 is normalized to BIGNUM_DIGIT_LENGTH (62 bits), so v1 << 2 has bit 63 set.
  const uint64_t v1_norm = (uint64_t)v1 << 2;
  const uint64_t v1_inv = invert_limb_64(v1_norm);
  const bignum_utwodigit_type v2_128 = (uint64_t)v2;

  while (u_scan_limit < u_scan) {
    uint64_t uj = (uint64_t)(*--u_scan);
    uint64_t uj1 = (uint64_t)u_scan[-1];
    uint64_t uj2 = (uint64_t)u_scan[-2];

    uint64_t guess;
    uint64_t rhat;
    if (uj != (uint64_t)v1) {
      uint64_t r_norm;
      guess = udiv_qrnnd_preinv(uj, uj1 << 2, v1_norm, v1_inv, &r_norm);
      rhat = r_norm >> 2;
    } else {
      guess = (uint64_t)(BIGNUM_RADIX - 1);
      rhat = uj1 + (uint64_t)v1;
    }

    while (rhat < (uint64_t)BIGNUM_RADIX) {
      bignum_utwodigit_type prod = guess * v2_128;
      bignum_utwodigit_type comparand =
          ((bignum_utwodigit_type)rhat << BIGNUM_DIGIT_LENGTH) | uj2;
      if (prod <= comparand)
        break;
      guess -= 1;
      rhat += (uint64_t)v1;
    }

    bignum_digit_type qj =
        divide_subtract_digits(v_start, v_end, (bignum_digit_type)guess,
                               --u_scan_start);
    if (q_scan != NULL)
      *--q_scan = qj;
  }
#else
  bignum_digit_type ph; // high half of double-digit product
  bignum_digit_type pl; // low half of double-digit product
  bignum_digit_type guess;
  bignum_digit_type gh; // high half-digit of guess
  bignum_digit_type ch; // high half of double-digit comparand
  bignum_digit_type v2l = (HD_LOW(v2));
  bignum_digit_type v2h = (HD_HIGH(v2));
  bignum_digit_type cl; // low half of double-digit comparand
#define gl ph           // low half-digit of guess
#define uj pl
#define qj ph
  bignum_digit_type gm; // memory loc for reference parameter
  while (u_scan_limit < u_scan) {
    uj = (*--u_scan);
    if (uj != v1) {
      cl = (u_scan[-2]);
      ch = (vm->bignum_digit_divide(uj, (u_scan[-1]), v1, (&gm)));
      guess = gm;
    } else {
      cl = (u_scan[-2]);
      ch = ((u_scan[-1]) + v1);
      guess = (BIGNUM_RADIX - 1);
    }
    while (1) {
      gl = (HD_LOW(guess));
      gh = (HD_HIGH(guess));
      pl = (v2l * gl);
      ph = ((v2l * gh) + (v2h * gl) + (HD_HIGH(pl)));
      pl = (HD_CONS((HD_LOW(ph)), (HD_LOW(pl))));
      ph = ((v2h * gh) + (HD_HIGH(ph)));
      if ((ch > ph) || ((ch == ph) && (cl >= pl)))
        break;
      guess -= 1;
      ch += v1;
      if (ch >= BIGNUM_RADIX)
        break;
    }
    qj = divide_subtract_digits(v_start, v_end, guess, --u_scan_start);
    if (q_scan != NULL)
      *--q_scan = qj;
  }
#undef gl
#undef uj
#undef qj
#endif
}

// Allocates memory
void factor_vm::bignum_divide_unsigned_large_denominator(
    bignum* numerator_, bignum* denominator_,
    bignum** quotient, bignum** remainder,
    int q_negative_p, int r_negative_p) {

  data_root<bignum> numerator(numerator_, this);
  data_root<bignum> denominator(denominator_, this);

  bignum_length_type orig_n = BIGNUM_LENGTH(numerator);
  bignum_length_type length_n = orig_n + 1;
  bignum_length_type length_d = BIGNUM_LENGTH(denominator);

  BIGNUM_ASSERT(length_d > 1);
  bignum_digit_type v1 = BIGNUM_REF(denominator.untagged(), length_d - 1);
  int shift = (BIGNUM_DIGIT_LENGTH - 1) - (int)log2((cell)v1);

  // Allocate only the Factor outputs requested; keep temporary u/v off the GC heap.
  data_root<bignum> u_bn(false_object, this);
  data_root<bignum> q(false_object, this);
  if (remainder != NULL)
    u_bn.set_untagged(allot_bignum(length_n, r_negative_p));
  if (quotient != NULL)
    q.set_untagged(allot_bignum(length_n - length_d, q_negative_p));

  bignum_digit_type u_stack[257];
  std::vector<bignum_digit_type> u_heap;
  bignum_digit_type* u_ptr;
  if (remainder != NULL) {
    u_ptr = BIGNUM_START_PTR(u_bn.untagged());
  } else if (length_n <= 257) {
    u_ptr = u_stack;
  } else {
    u_heap.resize((size_t)length_n);
    u_ptr = u_heap.data();
  }

  const bignum_digit_type* n_ptr = BIGNUM_START_PTR(numerator.untagged());
  const bignum_digit_type* d_ptr = BIGNUM_START_PTR(denominator.untagged());
  bignum_digit_type* q_ptr =
      (quotient != NULL) ? BIGNUM_START_PTR(q.untagged()) : NULL;

  if (shift == 0) {
    memcpy(u_ptr, n_ptr, (size_t)orig_n * sizeof(bignum_digit_type));
    u_ptr[orig_n] = 0;
    divide_digits_normalized(this, u_ptr, length_n, d_ptr, length_d, q_ptr);
  } else {
    bignum_digit_type v_stack[256];
    std::vector<bignum_digit_type> v_heap;
    bignum_digit_type* v_ptr = v_stack;
    if (length_d > 256) {
      v_heap.resize((size_t)length_d);
      v_ptr = v_heap.data();
    }
    normalize_digits(n_ptr, orig_n, u_ptr, length_n, shift);
    normalize_digits(d_ptr, length_d, v_ptr, length_d, shift);
    divide_digits_normalized(this, u_ptr, length_n, v_ptr, length_d, q_ptr);
    if (remainder != NULL)
      unnormalize_digits(u_ptr, length_d, shift);
  }

  if (quotient != NULL)
    q.set_untagged(bignum_trim(q.untagged()));
  if (remainder != NULL)
    u_bn.set_untagged(bignum_trim(u_bn.untagged()));

  // Re-derive both pointers only after all trimming allocations have finished.
  if (quotient != NULL)
    *quotient = q.untagged();
  if (remainder != NULL)
    *remainder = u_bn.untagged();
}

// Does not allocate memory. Computes |n_digits[0..length_n)| mod denominator for 1 < denominator < BIGNUM_RADIX.
static bignum_digit_type mod_digits_by_digit(const bignum_digit_type* n_digits,
                                             bignum_length_type length_n,
                                             bignum_digit_type denominator) {
  if (length_n == 0 || denominator == 1)
    return 0;
  if (length_n == 1)
    return (bignum_digit_type)((cell)n_digits[0] % (cell)denominator);
  if (((cell)denominator & ((cell)denominator - 1)) == 0)
    return (bignum_digit_type)((cell)n_digits[0] & ((cell)denominator - 1));

#if defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT)
  const int shift = 63 - (int)log2((cell)denominator);
  const uint64_t d_norm = (uint64_t)denominator << shift;
  const uint64_t d_inv = invert_limb_64(d_norm);
  const int rshift_digit = 64 - shift;
  const int lshift_rem = shift - 2;

  uint64_t rem = 0;
  bignum_length_type i = length_n;
  if ((uint64_t)n_digits[i - 1] < (uint64_t)denominator)
    rem = (uint64_t)n_digits[--i];
  for (; i > 0; i--) {
    uint64_t digit = (uint64_t)n_digits[i - 1];
    uint64_t u1 = (rem << lshift_rem) | (digit >> rshift_digit);
    uint64_t u0 = digit << shift;
    uint64_t r_norm;
    (void)udiv_qrnnd_preinv(u1, u0, d_norm, d_inv, &r_norm);
    rem = r_norm >> shift;
  }
  return (bignum_digit_type)rem;
#elif defined(BIGNUM_HAVE_TWODIGIT)
  // 32-bit: DIGIT_LENGTH == 30, so (rem << 30) | digit fits in uint64_t.
  uint64_t rem = 0;
  uint64_t d = (uint64_t)denominator;
  bignum_length_type i = length_n;
  if ((uint64_t)n_digits[i - 1] < d)
    rem = (uint64_t)n_digits[--i];
  for (; i > 0; i--) {
    uint64_t combined = (rem << BIGNUM_DIGIT_LENGTH) | (uint64_t)n_digits[i - 1];
    rem = combined % d;
  }
  return (bignum_digit_type)rem;
#else
  bignum_digit_type r = 0;
  for (bignum_length_type i = length_n; i > 0; i--) {
    bignum_digit_type digit = n_digits[i - 1];
    r = (HD_CONS(r, HD_HIGH(digit))) % denominator;
    r = (HD_CONS(r, HD_LOW(digit))) % denominator;
  }
  return r;
#endif
}

// Does not allocate memory. Computes |numerator| mod denominator for 1 < denominator < BIGNUM_RADIX.
bignum_digit_type factor_vm::bignum_mod_digit(bignum* numerator,
                                              bignum_digit_type denominator) {
  bignum_length_type length_n = BIGNUM_LENGTH(numerator);
  if (length_n == 0 || denominator == 1)
    return 0;
#if !defined(BIGNUM_HAVE_TWODIGIT)
  if (denominator >= BIGNUM_RADIX_ROOT) {
    // Remainder-only division already dispatches here. Keep the remainder
    // normalized so its low shift bits can take the next digit's high bits.
    const int shift = BIGNUM_DIGIT_LENGTH - 1 - log2((cell)denominator);
    const bignum_digit_type divisor = denominator << shift;
    bignum_digit_type rem = 0;
    for (bignum_length_type i = length_n; i > 0; --i) {
      cell digit = BIGNUM_REF(numerator, i - 1);
      cell high = rem | (digit >> (BIGNUM_DIGIT_LENGTH - shift));
      cell low = (digit << shift) & BIGNUM_DIGIT_MASK;
      bignum_digit_type quotient;
      rem = bignum_digit_divide(high, low, divisor, &quotient);
    }
    return rem >> shift;
  }
#endif
  return mod_digits_by_digit(BIGNUM_START_PTR(numerator), length_n, denominator);
}

// Allocates memory (only for quotient when quotient != NULL).
void factor_vm::bignum_divide_unsigned_medium_raw(
    bignum* numerator_, bignum_digit_type denominator, bignum** quotient,
    bignum_digit_type* rem_out, int q_negative_p) {

  bignum_length_type length_n = BIGNUM_LENGTH(numerator_);

  if (length_n == 1) {
    cell n0 = (cell)BIGNUM_REF(numerator_, 0);
    cell d = (cell)denominator;
    if (rem_out != NULL)
      *rem_out = (bignum_digit_type)(n0 % d);
    if (quotient != NULL)
      *quotient = bignum_digit_to_bignum((bignum_digit_type)(n0 / d), q_negative_p);
    return;
  }

  // Power-of-two divisor fast path: right shift + bitmask, zero divisions.
  if (((cell)denominator & ((cell)denominator - 1)) == 0) {
    int k = (int)log2((cell)denominator);
    if (rem_out != NULL)
      *rem_out = (bignum_digit_type)((cell)BIGNUM_REF(numerator_, 0) &
                                     ((cell)denominator - 1));
    if (quotient != NULL) {
      data_root<bignum> numerator(numerator_, this);
      bignum_digit_type top = BIGNUM_REF(numerator, length_n - 1) >> k;
      bignum_length_type q_len = top ? length_n : length_n - 1;
      bignum* qb = allot_bignum(q_len, q_negative_p);
      const bignum_digit_type* src = BIGNUM_START_PTR(numerator.untagged());
      bignum_digit_type* dst = BIGNUM_START_PTR(qb);
      int lshift = BIGNUM_DIGIT_LENGTH - k;
      for (bignum_length_type i = 0; i < length_n - 1; i++) {
        dst[i] = (bignum_digit_type)(
            (((cell)src[i] >> k) | ((cell)src[i + 1] << lshift)) &
            (cell)BIGNUM_DIGIT_MASK);
      }
      if (top)
        dst[length_n - 1] = top;
      *quotient = qb;
    }
    return;
  }

  if (quotient == NULL) {
    if (rem_out != NULL)
      *rem_out = bignum_mod_digit(numerator_, denominator);
    return;
  }

#if defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT)
  // Single-pass Möller–Granlund precomputed reciprocal division:
  // works for every 2 <= denominator < BIGNUM_RADIX with zero hardware divs.
  const int shift = 63 - (int)log2((cell)denominator);
  const uint64_t d_norm = (uint64_t)denominator << shift;
  const uint64_t d_inv = invert_limb_64(d_norm);
  const int rshift_digit = 64 - shift;
  const int lshift_rem = shift - 2;

  bool skip_top = (uint64_t)BIGNUM_REF(numerator_, length_n - 1) < (uint64_t)denominator;
  bignum_length_type q_len = skip_top ? length_n - 1 : length_n;

  data_root<bignum> numerator(numerator_, this);
  bignum* q = allot_bignum(q_len, q_negative_p);
  const bignum_digit_type* n_digits = BIGNUM_START_PTR(numerator.untagged());
  bignum_digit_type* q_digits = BIGNUM_START_PTR(q);
  uint64_t rem = skip_top ? (uint64_t)n_digits[length_n - 1] : 0;
  for (bignum_length_type i = q_len; i > 0; i--) {
    uint64_t digit = (uint64_t)n_digits[i - 1];
    uint64_t u1 = (rem << lshift_rem) | (digit >> rshift_digit);
    uint64_t u0 = digit << shift;
    uint64_t r_norm;
    q_digits[i - 1] =
        (bignum_digit_type)udiv_qrnnd_preinv(u1, u0, d_norm, d_inv, &r_norm);
    rem = r_norm >> shift;
  }
  if (rem_out != NULL)
    *rem_out = (bignum_digit_type)rem;
  *quotient = bignum_trim(q);
#else
  data_root<bignum> numerator(numerator_, this);
  int shift = 0;
  // Because `bignum_digit_divide' requires a normalized denominator.
  while (denominator < (BIGNUM_RADIX / 2)) {
    denominator <<= 1;
    shift += 1;
  }

  bignum_length_type length_q = (shift == 0) ? length_n : length_n + 1;
  bignum* q = allot_bignum(length_q, q_negative_p);
  if (shift == 0) {
    bignum_destructive_copy(numerator.untagged(), q);
  } else {
    normalize_digits(BIGNUM_START_PTR(numerator.untagged()), length_n,
                     BIGNUM_START_PTR(q), length_q, shift);
  }
  bignum_digit_type r = 0;
  bignum_digit_type* start = BIGNUM_START_PTR(q);
  bignum_digit_type* scan = start + length_q;
  bignum_digit_type qj;

  while (start < scan) {
    r = bignum_digit_divide(r, *--scan, denominator, &qj);
    *scan = qj;
  }

  if (rem_out != NULL)
    *rem_out = (shift != 0) ? (r >> shift) : r;
  *quotient = bignum_trim(q);
#endif
}

// Allocates memory
void factor_vm::bignum_divide_unsigned_medium_denominator(
    bignum* numerator_, bignum_digit_type denominator, bignum** quotient,
    bignum** remainder, int q_negative_p, int r_negative_p) {
  bignum_digit_type rem_val = 0;
  bignum* q_val = NULL;
  bignum_divide_unsigned_medium_raw(numerator_, denominator,
                                    quotient != NULL ? &q_val : NULL,
                                    remainder != NULL ? &rem_val : NULL,
                                    q_negative_p);
  if (remainder != NULL) {
    if (quotient != NULL) {
      data_root<bignum> q_root(q_val, this);
      *remainder = bignum_digit_to_bignum(rem_val, r_negative_p);
      *quotient = q_root.untagged();
    } else {
      *remainder = bignum_digit_to_bignum(rem_val, r_negative_p);
    }
  } else if (quotient != NULL) {
    *quotient = q_val;
  }
}

// This is a reduced version of the division algorithm, applied to the
// case of dividing two bignum digits by one bignum digit. It is
// assumed that the numerator, denominator are normalized.

#if !(defined(FACTOR_64) && defined(BIGNUM_HAVE_TWODIGIT))
#define BDD_STEP(qn, j)                                          \
  {                                                              \
    uj = (u[j]);                                                 \
    if (uj != v1) {                                              \
      uj_uj1 = (HD_CONS(uj, (u[j + 1])));                        \
      guess = (uj_uj1 / v1);                                     \
      comparand = (HD_CONS((uj_uj1 % v1), (u[j + 2])));          \
    } else {                                                     \
      guess = (BIGNUM_RADIX_ROOT - 1);                           \
      comparand = (HD_CONS(((u[j + 1]) + v1), (u[j + 2])));      \
    }                                                            \
    while ((guess * v2) > comparand) {                           \
      guess -= 1;                                                \
      comparand += (v1 << BIGNUM_HALF_DIGIT_LENGTH);             \
      if (comparand >= BIGNUM_RADIX)                             \
        break;                                                   \
    }                                                            \
    qn = (bignum_digit_divide_subtract(v1, v2, guess, (&u[j]))); \
  }

bignum_digit_type factor_vm::bignum_digit_divide(
    bignum_digit_type uh, bignum_digit_type ul, bignum_digit_type v,
    bignum_digit_type* q) // return value
    {
  bignum_digit_type guess;
  bignum_digit_type comparand;
  bignum_digit_type v1 = (HD_HIGH(v));
  bignum_digit_type v2 = (HD_LOW(v));
  bignum_digit_type uj;
  bignum_digit_type uj_uj1;
  bignum_digit_type q1;
  bignum_digit_type q2;
  bignum_digit_type u[4];
  if (uh == 0) {
    if (ul < v) {
      (*q) = 0;
      return (ul);
    } else if (ul == v) {
      (*q) = 1;
      return (0);
    }
  }
  (u[0]) = (HD_HIGH(uh));
  (u[1]) = (HD_LOW(uh));
  (u[2]) = (HD_HIGH(ul));
  (u[3]) = (HD_LOW(ul));
  v1 = (HD_HIGH(v));
  v2 = (HD_LOW(v));
  BDD_STEP(q1, 0);
  BDD_STEP(q2, 1);
  (*q) = (HD_CONS(q1, q2));
  return (HD_CONS((u[2]), (u[3])));
}

#undef BDD_STEP

#define BDDS_MULSUB(vn, un, carry_in)    \
  {                                      \
    product = ((vn * guess) + carry_in); \
    diff = (un - (HD_LOW(product)));     \
    if (diff < 0) {                      \
      un = (diff + BIGNUM_RADIX_ROOT);   \
      carry = ((HD_HIGH(product)) + 1);  \
    } else {                             \
      un = diff;                         \
      carry = (HD_HIGH(product));        \
    }                                    \
  }

#define BDDS_ADD(vn, un, carry_in)    \
  {                                   \
    sum = (vn + un + carry_in);       \
    if (sum < BIGNUM_RADIX_ROOT) {    \
      un = sum;                       \
      carry = 0;                      \
    } else {                          \
      un = (sum - BIGNUM_RADIX_ROOT); \
      carry = 1;                      \
    }                                 \
  }

bignum_digit_type factor_vm::bignum_digit_divide_subtract(
    bignum_digit_type v1, bignum_digit_type v2, bignum_digit_type guess,
    bignum_digit_type* u) {
  {
    bignum_digit_type product;
    bignum_digit_type diff;
    bignum_digit_type carry;
    BDDS_MULSUB(v2, (u[2]), 0);
    BDDS_MULSUB(v1, (u[1]), carry);
    if (carry == 0)
      return (guess);
    diff = ((u[0]) - carry);
    if (diff < 0)
      (u[0]) = (diff + BIGNUM_RADIX);
    else {
      (u[0]) = diff;
      return (guess);
    }
  }
  {
    bignum_digit_type sum;
    bignum_digit_type carry;
    BDDS_ADD(v2, (u[2]), 0);
    BDDS_ADD(v1, (u[1]), carry);
    if (carry == 1)
      (u[0]) += 1;
  }
  return (guess - 1);
}

#undef BDDS_MULSUB
#undef BDDS_ADD

// Allocates memory
void factor_vm::bignum_divide_unsigned_small_denominator(
    bignum* numerator_, bignum_digit_type denominator, bignum** quotient,
    bignum** remainder, int q_negative_p, int r_negative_p) {
  data_root<bignum> numerator(numerator_, this);

  bignum* q_ = bignum_new_sign(numerator.untagged(), q_negative_p);
  data_root<bignum> q(q_, this);

  bignum_digit_type r = bignum_destructive_scale_down(q.untagged(), denominator);

  q.set_untagged(bignum_trim(q.untagged()));

  if (remainder != ((bignum**)0))
    (*remainder) = bignum_digit_to_bignum(r, r_negative_p);

  (*quotient) = q.untagged();

  return;
}

// Given (denominator > 1), it is fairly easy to show that
// (quotient_high < BIGNUM_RADIX_ROOT), after which it is easy to see
// that all digits are < BIGNUM_RADIX.

bignum_digit_type factor_vm::bignum_destructive_scale_down(
    bignum* bn, bignum_digit_type denominator) {
  bignum_digit_type numerator;
  bignum_digit_type remainder = 0;
  bignum_digit_type two_digits;
#define quotient_high remainder
  bignum_digit_type* start = (BIGNUM_START_PTR(bn));
  bignum_digit_type* scan = (start + (BIGNUM_LENGTH(bn)));
  BIGNUM_ASSERT((denominator > 1) && (denominator < BIGNUM_RADIX_ROOT));
  while (start < scan) {
    two_digits = (*--scan);
    numerator = (HD_CONS(remainder, (HD_HIGH(two_digits))));
    quotient_high = (numerator / denominator);
    numerator = (HD_CONS((numerator % denominator), (HD_LOW(two_digits))));
    (*scan) = (HD_CONS(quotient_high, (numerator / denominator)));
    remainder = (numerator % denominator);
  }
  return (remainder);
#undef quotient_high
}
#endif

// Allocates memory
bignum* factor_vm::bignum_digit_to_bignum(bignum_digit_type digit,
                                          int negative_p) {
  if (digit == 0)
    return (BIGNUM_ZERO());
  if (digit == 1)
    return (BIGNUM_ONE(negative_p));
  bignum* result = (allot_bignum(1, negative_p));
  (BIGNUM_REF(result, 0)) = digit;
  return (result);
}

// Allocates memory
bignum* factor_vm::allot_bignum(bignum_length_type length, int negative_p) {
  if (length < 0 || length >= array_size_max - 1)
    general_error(ERROR_ARRAY_SIZE, from_signed_cell(length),
                  tag_fixnum(array_size_max - 1));
  bignum* result = allot_uninitialized_array<bignum>(length + 1);
  BIGNUM_SET_NEGATIVE_P(result, negative_p);
  return (result);
}

// Allocates memory
bignum* factor_vm::allot_bignum_zeroed(bignum_length_type length,
                                       int negative_p) {
  bignum* result = allot_bignum(length, negative_p);
  if (length > 0)
    memset_cells((cell*)BIGNUM_START_PTR(result), 0, (cell)length);
  return (result);
}

// Allocates memory
bignum* factor_vm::bignum_shorten_length(bignum* bn,
                                         bignum_length_type length) {
  bignum_length_type current_length = (BIGNUM_LENGTH(bn));
  BIGNUM_ASSERT((length >= 0) && (length <= current_length));
  if (length == 0)
    return BIGNUM_ZERO();
  if (length < current_length)
    bn = reallot_array(bn, length + 1);
  return bn;
}

// Allocates memory
bignum* factor_vm::bignum_trim(bignum* bn) {
  bignum_digit_type* start = (BIGNUM_START_PTR(bn));
  bignum_digit_type* end = (start + (BIGNUM_LENGTH(bn)));
  bignum_digit_type* scan = end;
  while (scan > start && scan[-1] == 0)
    scan--;
  bignum_length_type length = (scan - start);
  if (length == 0)
    return BIGNUM_ZERO();
  if (scan < end)
    bn = reallot_array(bn, length + 1);
  return bn;
}

// Copying

// Allocates memory
bignum* factor_vm::bignum_new_sign(bignum* x_, int negative_p) {
  if (BIGNUM_ZERO_P(x_))
    return BIGNUM_ZERO();
  data_root<bignum> x(x_, this);
  bignum* result = allot_bignum(BIGNUM_LENGTH(x), negative_p);
  bignum_destructive_copy(x.untagged(), result);
  return result;
}

// Allocates memory
bignum* factor_vm::bignum_maybe_new_sign(bignum* x_, int negative_p) {
  if ((BIGNUM_NEGATIVE_P(x_)) ? negative_p : (!negative_p))
    return x_;
  else {
    return bignum_new_sign(x_, negative_p);
  }
}

void factor_vm::bignum_destructive_copy(bignum* source, bignum* target) {
  bignum_length_type length = BIGNUM_LENGTH(source);
  if (length > 0)
    memcpy(BIGNUM_START_PTR(target), BIGNUM_START_PTR(source),
           (size_t)length * sizeof(bignum_digit_type));
}

// * Added bitwise operations (and oddp).

// Allocates memory
bignum* factor_vm::bignum_bitwise_not(bignum* x_) {
  bignum_length_type size = BIGNUM_LENGTH(x_);
  if (size == 0)
    return BIGNUM_ONE(1);

  int carry = 1;
  int is_negative = BIGNUM_NEGATIVE_P(x_);
  data_root<bignum> x(x_, this);
  bignum* y = allot_bignum(size, is_negative ? 0 : 1);

  const bignum_digit_type* scan_x = BIGNUM_START_PTR(x);
  const bignum_digit_type* end_x = scan_x + size;
  bignum_digit_type* scan_y = BIGNUM_START_PTR(y);

  if (is_negative) {
    while (scan_x < end_x) {
      if (*scan_x == 0) {
        *scan_y++ = BIGNUM_DIGIT_MASK;
        scan_x++;
      } else {
        *scan_y++ = *scan_x++ - 1;
        carry = 0;
        break;
      }
    }
  } else {
    while (scan_x < end_x) {
      if (*scan_x == BIGNUM_DIGIT_MASK) {
        *scan_y++ = 0;
        scan_x++;
      } else {
        *scan_y++ = *scan_x++ + 1;
        carry = 0;
        break;
      }
    }
  }

  if (scan_x < end_x) {
    memcpy(scan_y, scan_x, (size_t)(end_x - scan_x) * sizeof(bignum_digit_type));
  }

  if (carry) {
    // Only happens when !is_negative and every limb of x was BIGNUM_DIGIT_MASK,
    // so every low limb of the result is 0 and the top limb is 1.
    bignum* ret = allot_bignum_zeroed(size + 1, 1);
    BIGNUM_REF(ret, size) = 1;
    return ret;
  } else {
    return bignum_trim(y);
  }
}

// Allocates memory
bignum* factor_vm::bignum_arithmetic_shift(bignum* arg1_, fixnum n) {
  if (BIGNUM_NEGATIVE_P(arg1_) && n < 0) {
    data_root<bignum> arg1(arg1_, this);
    bignum_length_type len = BIGNUM_LENGTH(arg1);
    cell rshift = (cell)0 - (cell)n;
    cell digit_offset_u = rshift / BIGNUM_DIGIT_LENGTH;
    if (digit_offset_u >= (cell)len)
      return BIGNUM_ONE(1);

    bignum_length_type digit_offset = (bignum_length_type)digit_offset_u;
    int bit_offset = (int)(rshift % BIGNUM_DIGIT_LENGTH);
    bignum_length_type res_len = len - digit_offset;

    // Single pass: (-M) >> s = -((M >> s) + (any shifted-out bit != 0)).
    // When bit_offset > 0, top shifted limb < RADIX/2 so + carry <= RADIX/2 < RADIX
    // and can never carry into res_len.
    bignum_length_type alloc_len = (bit_offset == 0) ? (res_len + 1) : res_len;
    bignum* result = allot_bignum(alloc_len, 1);
    const bignum_digit_type* src = BIGNUM_START_PTR(arg1);
    bignum_digit_type* dst = BIGNUM_START_PTR(result);

    bignum_digit_type carry = 0;
    for (bignum_length_type i = 0; i < digit_offset; i++) {
      if (src[i] != 0) {
        carry = 1;
        break;
      }
    }
    if (!carry && bit_offset > 0) {
      cell low_mask = ((cell)1 << bit_offset) - 1;
      if (((cell)src[digit_offset] & low_mask) != 0)
        carry = 1;
    }

    const bignum_digit_type* scan1 = src + digit_offset;
    if (bit_offset == 0) {
      bignum_length_type i = 0;
      if (carry != 0) {
        for (; i < res_len; i++) {
          cell sum = (cell)scan1[i] + 1;
          if (sum < (cell)BIGNUM_RADIX) {
            dst[i] = (bignum_digit_type)sum;
            carry = 0;
            i++;
            break;
          }
          dst[i] = 0;
        }
      }
      if (i < res_len) {
        memcpy(dst + i, scan1 + i,
               (size_t)(res_len - i) * sizeof(bignum_digit_type));
      }
      if (carry != 0) {
        dst[res_len] = 1;
        return result;
      }
      return bignum_shorten_length(result, res_len);
    }

    int lshift = (int)BIGNUM_DIGIT_LENGTH - bit_offset;
    for (bignum_length_type i = 0; i < res_len - 1; i++) {
      cell shifted =
          (((cell)scan1[i] >> bit_offset) | ((cell)scan1[i + 1] << lshift)) &
          (cell)BIGNUM_DIGIT_MASK;
      cell sum = shifted + (cell)carry;
      dst[i] = (bignum_digit_type)(sum & BIGNUM_DIGIT_MASK);
      carry = (bignum_digit_type)(sum >> BIGNUM_DIGIT_LENGTH);
    }
    cell last = ((cell)scan1[res_len - 1] >> bit_offset) + (cell)carry;
    dst[res_len - 1] = (bignum_digit_type)last;
    return (last == 0) ? bignum_shorten_length(result, res_len - 1) : result;
  }
  return bignum_magnitude_ash(arg1_, n);
}

#define AND_OP 0
#define IOR_OP 1
#define XOR_OP 2

// Allocates memory
bignum* factor_vm::bignum_bitwise_and(bignum* arg1, bignum* arg2) {
  return ((BIGNUM_NEGATIVE_P(arg1)) ? (BIGNUM_NEGATIVE_P(arg2))
              ? bignum_negneg_bitwise_op(AND_OP, arg1, arg2)
              : bignum_posneg_bitwise_op(AND_OP, arg2, arg1)
              : (BIGNUM_NEGATIVE_P(arg2))
              ? bignum_posneg_bitwise_op(AND_OP, arg1, arg2)
              : bignum_pospos_bitwise_op(AND_OP, arg1, arg2));
}

// Allocates memory
bignum* factor_vm::bignum_bitwise_ior(bignum* arg1, bignum* arg2) {
  return ((BIGNUM_NEGATIVE_P(arg1)) ? (BIGNUM_NEGATIVE_P(arg2))
              ? bignum_negneg_bitwise_op(IOR_OP, arg1, arg2)
              : bignum_posneg_bitwise_op(IOR_OP, arg2, arg1)
              : (BIGNUM_NEGATIVE_P(arg2))
              ? bignum_posneg_bitwise_op(IOR_OP, arg1, arg2)
              : bignum_pospos_bitwise_op(IOR_OP, arg1, arg2));
}

// Allocates memory
bignum* factor_vm::bignum_bitwise_xor(bignum* arg1, bignum* arg2) {
  return ((BIGNUM_NEGATIVE_P(arg1)) ? (BIGNUM_NEGATIVE_P(arg2))
              ? bignum_negneg_bitwise_op(XOR_OP, arg1, arg2)
              : bignum_posneg_bitwise_op(XOR_OP, arg2, arg1)
              : (BIGNUM_NEGATIVE_P(arg2))
              ? bignum_posneg_bitwise_op(XOR_OP, arg1, arg2)
              : bignum_pospos_bitwise_op(XOR_OP, arg1, arg2));
}

// Allocates memory
// ash for the magnitude
// assume arg1 is a big number, n is a fixnum
bignum* factor_vm::bignum_magnitude_ash(bignum* arg1_, fixnum n) {
  if (BIGNUM_ZERO_P(arg1_) || n == 0)
    return arg1_;

  data_root<bignum> arg1(arg1_, this);
  bignum_length_type len = BIGNUM_LENGTH(arg1);
  int neg = BIGNUM_NEGATIVE_P(arg1);

  if (n > 0) {
    bignum_length_type digit_offset = (bignum_length_type)((cell)n / BIGNUM_DIGIT_LENGTH);
    int bit_offset = (int)((cell)n % BIGNUM_DIGIT_LENGTH);
    bignum_digit_type top_carry =
        (bit_offset == 0)
            ? 0
            : (bignum_digit_type)((cell)BIGNUM_REF(arg1, len - 1) >>
                                  ((int)BIGNUM_DIGIT_LENGTH - bit_offset));
    bignum_length_type out_len = len + digit_offset + (top_carry != 0 ? 1 : 0);

    bignum* result = allot_bignum(out_len, neg);
    bignum_digit_type* dst = BIGNUM_START_PTR(result);
    const bignum_digit_type* src = BIGNUM_START_PTR(arg1);

    if (digit_offset > 0)
      memset(dst, 0, (size_t)digit_offset * sizeof(bignum_digit_type));

    if (bit_offset == 0) {
      memcpy(dst + digit_offset, src, (size_t)len * sizeof(bignum_digit_type));
      return result;
    }

    int rshift = (int)BIGNUM_DIGIT_LENGTH - bit_offset;
    bignum_digit_type* scanr = dst + digit_offset;
    cell carry = 0;
    for (bignum_length_type i = 0; i < len; i++) {
      cell digit = (cell)src[i];
      scanr[i] = (bignum_digit_type)(((digit << bit_offset) | carry) &
                                     (cell)BIGNUM_DIGIT_MASK);
      carry = digit >> rshift;
    }
    if (top_carry != 0)
      scanr[len] = (bignum_digit_type)carry;
    return result;
  }

  cell rshift_amt = (cell)0 - (cell)n;
  cell digit_offset_u = rshift_amt / BIGNUM_DIGIT_LENGTH;
  if (digit_offset_u >= (cell)len)
    return BIGNUM_ZERO();

  bignum_length_type digit_offset = (bignum_length_type)digit_offset_u;
  int bit_offset = (int)(rshift_amt % BIGNUM_DIGIT_LENGTH);
  bignum_length_type rem_len = len - digit_offset;

  if (bit_offset == 0) {
    bignum* result = allot_bignum(rem_len, neg);
    memcpy(BIGNUM_START_PTR(result), BIGNUM_START_PTR(arg1) + digit_offset,
           (size_t)rem_len * sizeof(bignum_digit_type));
    return result;
  }

  bignum_digit_type top = (bignum_digit_type)((cell)BIGNUM_REF(arg1, len - 1) >> bit_offset);
  bignum_length_type out_len = (top != 0) ? rem_len : (rem_len - 1);
  if (out_len == 0)
    return BIGNUM_ZERO();

  bignum* result = allot_bignum(out_len, neg);
  bignum_digit_type* dst = BIGNUM_START_PTR(result);
  const bignum_digit_type* src = BIGNUM_START_PTR(arg1) + digit_offset;
  int lshift = (int)BIGNUM_DIGIT_LENGTH - bit_offset;
  for (bignum_length_type i = 0; i < rem_len - 1; i++) {
    dst[i] = (bignum_digit_type)(
        (((cell)src[i] >> bit_offset) | ((cell)src[i + 1] << lshift)) &
        (cell)BIGNUM_DIGIT_MASK);
  }
  if (top != 0)
    dst[rem_len - 1] = top;
  return result;
}

// Allocates memory
bignum* factor_vm::bignum_pospos_bitwise_op(int op, bignum* arg1_,
                                            bignum* arg2_) {
  bignum_length_type len1 = BIGNUM_LENGTH(arg1_);
  bignum_length_type len2 = BIGNUM_LENGTH(arg2_);
  if (len1 == 0)
    return (op == AND_OP) ? BIGNUM_ZERO() : arg2_;
  if (len2 == 0)
    return (op == AND_OP) ? BIGNUM_ZERO() : arg1_;

  data_root<bignum> arg1(arg1_, this);
  data_root<bignum> arg2(arg2_, this);
  if (len1 < len2) {
    swap(arg1, arg2);
    std::swap(len1, len2);
  }

  bignum_length_type max_length = (op == AND_OP) ? len2 : len1;
  bignum* result = allot_bignum(max_length, 0);

  const bignum_digit_type* s1 = BIGNUM_START_PTR(arg1);
  const bignum_digit_type* s2 = BIGNUM_START_PTR(arg2);
  bignum_digit_type* sr = BIGNUM_START_PTR(result);

  if (op == AND_OP) {
    for (bignum_length_type i = 0; i < len2; i++)
      sr[i] = s1[i] & s2[i];
  } else if (op == IOR_OP) {
    for (bignum_length_type i = 0; i < len2; i++)
      sr[i] = s1[i] | s2[i];
    if (len1 > len2)
      memcpy(sr + len2, s1 + len2, (size_t)(len1 - len2) * sizeof(bignum_digit_type));
  } else {
    for (bignum_length_type i = 0; i < len2; i++)
      sr[i] = s1[i] ^ s2[i];
    if (len1 > len2)
      memcpy(sr + len2, s1 + len2, (size_t)(len1 - len2) * sizeof(bignum_digit_type));
  }
  return bignum_trim(result);
}

// Allocates memory
bignum* factor_vm::bignum_posneg_bitwise_op(int op, bignum* arg1_,
                                            bignum* arg2_) {
  data_root<bignum> arg1(arg1_, this);
  data_root<bignum> arg2(arg2_, this);

  int neg_p = (op == IOR_OP || op == XOR_OP);

  bignum_length_type len1 = BIGNUM_LENGTH(arg1);
  bignum_length_type len2 = BIGNUM_LENGTH(arg2);
  bignum_length_type max_length =
      (op == AND_OP)
          ? len1
          : (op == IOR_OP)
                ? len2
                : ((len1 > len2 ? len1 : len2) + 1);

  bignum* result = allot_bignum(max_length, neg_p);

  bignum_digit_type* scanr = BIGNUM_START_PTR(result);
  const bignum_digit_type* scan1 = BIGNUM_START_PTR(arg1);
  const bignum_digit_type* scan2 = BIGNUM_START_PTR(arg2);
  bignum_digit_type* endr = scanr + max_length;
  const bignum_digit_type* end1 = scan1 + len1;
  const bignum_digit_type* end2 = scan2 + len2;

  bignum_digit_type carry2 = 1;

  while (scanr < endr) {
    bignum_digit_type digit1 = (scan1 < end1) ? *scan1++ : 0;
    bignum_digit_type digit2 =
        (~((scan2 < end2) ? *scan2++ : 0) & BIGNUM_DIGIT_MASK) + carry2;
    if (digit2 < BIGNUM_RADIX)
      carry2 = 0;
    else {
      digit2 -= BIGNUM_RADIX;
      carry2 = 1;
    }

    *scanr++ =
        (op == AND_OP) ? digit1 & digit2 : (op == IOR_OP) ? digit1 | digit2
                                                          : digit1 ^ digit2;
  }

  if (neg_p)
    bignum_negate_magnitude(result);

  return bignum_trim(result);
}

// Allocates memory
bignum* factor_vm::bignum_negneg_bitwise_op(int op, bignum* arg1_,
                                            bignum* arg2_) {
  data_root<bignum> arg1(arg1_, this);
  data_root<bignum> arg2(arg2_, this);

  int neg_p = (op == AND_OP || op == IOR_OP);

  bignum_length_type len1 = BIGNUM_LENGTH(arg1);
  bignum_length_type len2 = BIGNUM_LENGTH(arg2);
  bignum_length_type max_length =
      (op == IOR_OP)
          ? (len1 < len2 ? len1 : len2)
          : (op == XOR_OP)
                ? (len1 > len2 ? len1 : len2)
                : ((len1 > len2 ? len1 : len2) + 1);

  bignum* result = allot_bignum(max_length, neg_p);

  bignum_digit_type* scanr = BIGNUM_START_PTR(result);
  const bignum_digit_type* scan1 = BIGNUM_START_PTR(arg1);
  const bignum_digit_type* scan2 = BIGNUM_START_PTR(arg2);
  bignum_digit_type* endr = scanr + max_length;
  const bignum_digit_type* end1 = scan1 + len1;
  const bignum_digit_type* end2 = scan2 + len2;

  bignum_digit_type carry1 = 1;
  bignum_digit_type carry2 = 1;

  while (scanr < endr) {
    bignum_digit_type digit1 =
        (~((scan1 < end1) ? *scan1++ : 0) & BIGNUM_DIGIT_MASK) + carry1;
    bignum_digit_type digit2 =
        (~((scan2 < end2) ? *scan2++ : 0) & BIGNUM_DIGIT_MASK) + carry2;

    if (digit1 < BIGNUM_RADIX)
      carry1 = 0;
    else {
      digit1 -= BIGNUM_RADIX;
      carry1 = 1;
    }

    if (digit2 < BIGNUM_RADIX)
      carry2 = 0;
    else {
      digit2 -= BIGNUM_RADIX;
      carry2 = 1;
    }

    *scanr++ =
        (op == AND_OP) ? digit1 & digit2 : (op == IOR_OP) ? digit1 | digit2
                                                          : digit1 ^ digit2;
  }

  if (neg_p)
    bignum_negate_magnitude(result);

  return bignum_trim(result);
}

void factor_vm::bignum_negate_magnitude(bignum* arg) {
  bignum_digit_type* scan;
  bignum_digit_type* end;
  bignum_digit_type digit;
  bignum_digit_type carry;

  scan = BIGNUM_START_PTR(arg);
  end = scan + BIGNUM_LENGTH(arg);

  carry = 1;

  while (scan < end) {
    digit = (~ * scan & BIGNUM_DIGIT_MASK) + carry;

    if (digit < BIGNUM_RADIX)
      carry = 0;
    else {
      digit = (digit - BIGNUM_RADIX);
      carry = 1;
    }

    *scan++ = digit;
  }
}

int factor_vm::bignum_logbitp(fixnum shift, bignum* arg) {
  if (!BIGNUM_NEGATIVE_P(arg))
    return bignum_unsigned_logbitp(shift, arg);
  if (shift < 0)
    return 1;
  bignum_length_type len = BIGNUM_LENGTH(arg);
  fixnum index = shift / BIGNUM_DIGIT_LENGTH;
  if (index >= len)
    return 1;
  int p = shift % BIGNUM_DIGIT_LENGTH;
  bool borrow = true;
  const bignum_digit_type* digits = BIGNUM_START_PTR(arg);
  for (fixnum i = 0; i < index; i++) {
    if (digits[i] != 0) {
      borrow = false;
      break;
    }
  }
  bignum_digit_type d = digits[index];
  bignum_digit_type tc =
      borrow ? ((d == 0) ? 0 : (~(d - 1) & BIGNUM_DIGIT_MASK))
             : (~d & BIGNUM_DIGIT_MASK);
  return (tc & (((bignum_digit_type)1) << p)) ? 1 : 0;
}

int factor_vm::bignum_unsigned_logbitp(fixnum shift, bignum* bn) {
  bignum_length_type len = (BIGNUM_LENGTH(bn));
  if (shift < 0)
    return 0;
  fixnum index = shift / BIGNUM_DIGIT_LENGTH;
  if (index >= len)
    return 0;
  bignum_digit_type digit = (BIGNUM_REF(bn, index));
  int p = shift % BIGNUM_DIGIT_LENGTH;
  bignum_digit_type mask = ((fixnum)1) << p;
  return (digit & mask) ? 1 : 0;
}

#ifndef BIGNUM_HAVE_TWODIGIT
// Allocates memory.
bignum* factor_vm::bignum_gcd(bignum* a_, bignum* b_) {
  data_root<bignum> a(a_, this);
  data_root<bignum> b(b_, this);

  // Copies of a and b that are both positive.
  data_root<bignum> ac(bignum_maybe_new_sign(a.untagged(), 0), this);
  data_root<bignum> bc(bignum_maybe_new_sign(b.untagged(), 0), this);

  if (bignum_compare(ac.untagged(), bc.untagged()) == BIGNUM_COMPARISON_LESS) {
    swap(ac, bc);
  }

  while (BIGNUM_LENGTH(bc) != 0) {
    data_root<bignum> d(bignum_remainder(ac.untagged(), bc.untagged()), this);
    ac = bc;
    bc = d;
  }
  return ac.untagged();
}
#else
static inline int compare_digits(const bignum_digit_type* ap,
                                 bignum_length_type na,
                                 const bignum_digit_type* bp,
                                 bignum_length_type nb) {
  if (na < nb) return -1;
  if (na > nb) return 1;
  for (bignum_length_type i = na; i > 0; i--) {
    if (ap[i - 1] < bp[i - 1]) return -1;
    if (ap[i - 1] > bp[i - 1]) return 1;
  }
  return 0;
}

// Allocates memory
bignum* factor_vm::bignum_gcd(bignum* a_, bignum* b_) {
  bignum_length_type size_a = BIGNUM_LENGTH(a_);
  bignum_length_type size_b = BIGNUM_LENGTH(b_);

  // Zero-clone fast paths for 0 and 1-limb inputs.
  if (size_a == 0)
    return bignum_maybe_new_sign(b_, 0);
  if (size_b == 0)
    return bignum_maybe_new_sign(a_, 0);
  if (size_a == 1 && size_b == 1) {
    cell g = gcd_cell((cell)BIGNUM_REF(a_, 0), (cell)BIGNUM_REF(b_, 0));
    return bignum_digit_to_bignum((bignum_digit_type)g, 0);
  }
  if (size_a == 1 || size_b == 1) {
    bignum* big = (size_a == 1) ? b_ : a_;
    bignum_digit_type small = (size_a == 1) ? BIGNUM_REF(a_, 0) : BIGNUM_REF(b_, 0);
    if (small == 1)
      return BIGNUM_ONE(0);
    cell rem = (cell)bignum_mod_digit(big, small);
    cell g = gcd_cell((cell)small, rem);
    return bignum_digit_to_bignum((bignum_digit_type)g, 0);
  }

  // Copy operands into stack workspace (<= 256 limbs) or heap vector (zero Factor-heap churn)
  bignum_length_type lmax = (size_a > size_b) ? size_a : size_b;
  bignum_digit_type stack_buf[512];
  std::vector<bignum_digit_type> heap_buf;
  bignum_digit_type* raw = stack_buf;
  if (lmax > 256) {
    heap_buf.resize((size_t)lmax * 2);
    raw = heap_buf.data();
  }
  bignum_digit_type* ap = raw;
  bignum_digit_type* bp = raw + lmax;
  memcpy(ap, BIGNUM_START_PTR(a_), (size_t)size_a * sizeof(bignum_digit_type));
  memcpy(bp, BIGNUM_START_PTR(b_), (size_t)size_b * sizeof(bignum_digit_type));

  // Initial reduction: make sure that 0 <= b <= a.
  if (compare_digits(ap, size_a, bp, size_b) < 0) {
    std::swap(ap, bp);
    std::swap(size_a, size_b);
  }

  bignum_twodigit_type s, t, A, B, C, D;
  unsigned long nbits;
  int k;
  bignum_digit_type *scan_a, *scan_b, *scan_c, *scan_d;
  bignum_digit_type *a_end, *b_end;

  while (size_a > 1) {
    if (size_b <= 1) {
      if (size_b == 0) {
        bignum* res = allot_bignum(size_a, 0);
        memcpy(BIGNUM_START_PTR(res), ap, (size_t)size_a * sizeof(bignum_digit_type));
        return res;
      }
      bignum_digit_type small = bp[0];
      if (small == 1)
        return BIGNUM_ONE(0);
      cell rem = (cell)mod_digits_by_digit(ap, size_a, small);
      return bignum_digit_to_bignum((bignum_digit_type)gcd_cell((cell)small, rem), 0);
    }

    nbits = log2(ap[size_a - 1]);
    cell x_c = ((cell)ap[size_a - 1] << (BIGNUM_DIGIT_LENGTH - nbits)) |
               ((cell)ap[size_a - 2] >> nbits);
    cell y_c = ((size_b >= size_a - 1 ? (cell)bp[size_a - 2] >> nbits : 0) |
                (size_b >= size_a
                     ? (cell)bp[size_a - 1] << (BIGNUM_DIGIT_LENGTH - nbits)
                     : 0));

    // inner loop of Lehmer's algorithm;
    cell A_c = 1;
    cell B_c = 0;
    cell C_c = 0;
    cell D_c = 1;
    for (k = 0;; k++) {
      cell yc = y_c - C_c;
      if (yc == 0)
        break;

      cell num = x_c + (A_c - 1);
      cell r = num - yc;
      if (r < yc) {
        // q_c == 1 (~41.5% of Lehmer steps): no division and no multiplies.
        // Since x_c, y_c < 2^(word_bits - 1) and x_k >= y_k >= 1, B_c + D_c
        // and A_c + C_c cannot overflow cell.
        if (y_c > x_c)
          break;
        cell t_c = x_c - y_c;
        cell s_c = B_c + D_c;
        if (s_c > t_c)
          break;
        cell t2 = A_c + C_c;
        x_c = y_c;
        y_c = t_c;
        A_c = D_c;
        B_c = C_c;
        C_c = s_c;
        D_c = t2;
        continue;
      }

      cell q_c;
      r -= yc;
      if (r < yc) {
        q_c = 2;
      } else {
        r -= yc;
        if (r < yc) {
          q_c = 3;
        } else {
          r -= yc;
          if (r < yc) {
            q_c = 4;
          } else {
            q_c = num / yc;
          }
        }
      }
      bignum_utwodigit_type qy = (bignum_utwodigit_type)q_c * y_c;
      if (qy > x_c)
        break;
      cell t_c = x_c - (cell)qy;
      bignum_utwodigit_type s_wide =
          (bignum_utwodigit_type)B_c + (bignum_utwodigit_type)q_c * D_c;
      if (s_wide > t_c)
        break;
      cell s_c = (cell)s_wide;

      x_c = y_c;
      y_c = t_c;

      cell t2 = (cell)((bignum_utwodigit_type)A_c +
                       (bignum_utwodigit_type)q_c * C_c);

      A_c = D_c;
      B_c = C_c;
      C_c = s_c;
      D_c = t2;
    }
    A = (bignum_twodigit_type)A_c;
    B = (bignum_twodigit_type)B_c;
    C = (bignum_twodigit_type)C_c;
    D = (bignum_twodigit_type)D_c;

    if (k == 0) {
      // Rare Euclidean fallback step: a = b, b = a mod b (zero Factor-heap allocations).
      bignum_length_type u_len = size_a + 1;
      bignum_digit_type u_stack[257];
      bignum_digit_type v_stack[256];
      std::vector<bignum_digit_type> u_heap;
      std::vector<bignum_digit_type> v_heap;
      bignum_digit_type* u_ptr = u_stack;
      if (u_len > 257) {
        u_heap.resize((size_t)u_len);
        u_ptr = u_heap.data();
      }
      int shift = (BIGNUM_DIGIT_LENGTH - 1) - (int)log2((cell)bp[size_b - 1]);
      if (shift == 0) {
        memcpy(u_ptr, ap, (size_t)size_a * sizeof(bignum_digit_type));
        u_ptr[size_a] = 0;
        divide_digits_normalized(this, u_ptr, u_len, bp, size_b, NULL);
      } else {
        bignum_digit_type* v_ptr = v_stack;
        if (size_b > 256) {
          v_heap.resize((size_t)size_b);
          v_ptr = v_heap.data();
        }
        normalize_digits(ap, size_a, u_ptr, u_len, shift);
        normalize_digits(bp, size_b, v_ptr, size_b, shift);
        divide_digits_normalized(this, u_ptr, u_len, v_ptr, size_b, NULL);
        unnormalize_digits(u_ptr, size_b, shift);
      }
      bignum_length_type size_r = effective_len(u_ptr, size_b);
      if (size_r > 0)
        memcpy(ap, u_ptr, (size_t)size_r * sizeof(bignum_digit_type));
      std::swap(ap, bp);
      size_a = size_b;
      size_b = size_r;
      continue;
    }

    // a, b = A*b - B*a, D*a - C*b if k is odd
    // a, b = A*a - B*b, D*b - C*a if k is even
    scan_a = ap;
    scan_b = bp;
    scan_c = scan_a;
    scan_d = scan_b;
    a_end = scan_a + size_a;
    b_end = scan_b + size_b;
    s = 0;
    t = 0;
    if (k & 1) {
      while (scan_b < b_end) {
        s += (A * *scan_b) - (B * *scan_a);
        t += (D * *scan_a++) - (C * *scan_b++);
        *scan_c++ = (bignum_digit_type)(s & BIGNUM_DIGIT_MASK);
        *scan_d++ = (bignum_digit_type)(t & BIGNUM_DIGIT_MASK);
        s >>= BIGNUM_DIGIT_LENGTH;
        t >>= BIGNUM_DIGIT_LENGTH;
      }
      while (scan_a < a_end) {
        s -= (B * *scan_a);
        t += (D * *scan_a++);
        *scan_c++ = (bignum_digit_type)(s & BIGNUM_DIGIT_MASK);
        s >>= BIGNUM_DIGIT_LENGTH;
        t >>= BIGNUM_DIGIT_LENGTH;
      }
    } else {
      while (scan_b < b_end) {
        s += (A * *scan_a) - (B * *scan_b);
        t += (D * *scan_b++) - (C * *scan_a++);
        *scan_c++ = (bignum_digit_type)(s & BIGNUM_DIGIT_MASK);
        *scan_d++ = (bignum_digit_type)(t & BIGNUM_DIGIT_MASK);
        s >>= BIGNUM_DIGIT_LENGTH;
        t >>= BIGNUM_DIGIT_LENGTH;
      }
      while (scan_a < a_end) {
        s += (A * *scan_a);
        t -= (C * *scan_a++);
        *scan_c++ = (bignum_digit_type)(s & BIGNUM_DIGIT_MASK);
        s >>= BIGNUM_DIGIT_LENGTH;
        t >>= BIGNUM_DIGIT_LENGTH;
      }
    }
    BIGNUM_ASSERT(s == 0);
    BIGNUM_ASSERT(t == 0);

    // update size_a and size_b to remove any zeros at end
    while (size_a > 0 && *(--scan_a) == 0)
      size_a--;
    while (size_b > 0 && *(--scan_b) == 0)
      size_b--;

    BIGNUM_ASSERT(size_a >= size_b);
  }

  cell xx = (size_a > 0) ? (cell)ap[0] : 0;
  cell yy = (size_b > 0) ? (cell)bp[0] : 0;
  return bignum_digit_to_bignum((bignum_digit_type)gcd_cell(xx, yy), 0);
}
#endif

}
