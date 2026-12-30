namespace factor {

inline cell log2(cell x) {
#if defined(_MSC_VER)
  unsigned long n = 0;
#ifdef FACTOR_64
  _BitScanReverse64(&n, x);
#else
  _BitScanReverse(&n, x);
#endif
  return (cell)n;
#elif defined(__GNUC__)
#ifdef FACTOR_64
  return (63 - __builtin_clzll(x));
#else
  return (31 - __builtin_clz(x));
#endif
#else
#error Unsupported compiler
#endif
}

inline cell rightmost_set_bit(cell x) {
#if defined(_MSC_VER)
  unsigned long n = 0;
#ifdef FACTOR_64
  _BitScanForward64(&n, x);
#else
  _BitScanForward(&n, x);
#endif
  return n;
#elif defined(__GNUC__)
#ifdef FACTOR_64
  return __builtin_ctzll(x);
#else
  return __builtin_ctz(x);
#endif
#else
  return log2(x & (~x + 1));
#endif
}

inline cell rightmost_clear_bit(cell x) { return rightmost_set_bit(~x); }

inline cell popcount(cell x) {
#if defined(__GNUC__)
#ifdef FACTOR_64
  return __builtin_popcountll(x);
#else
  return __builtin_popcount(x);
#endif
#else
#ifdef FACTOR_64
  uint64_t k1 = 0x5555555555555555ll;
  uint64_t k2 = 0x3333333333333333ll;
  uint64_t k4 = 0x0f0f0f0f0f0f0f0fll;
  uint64_t kf = 0x0101010101010101ll;
  cell ks = 56;
#else
  uint32_t k1 = 0x55555555;
  uint32_t k2 = 0x33333333;
  uint32_t k4 = 0xf0f0f0f;
  uint32_t kf = 0x1010101;
  cell ks = 24;
#endif

  x = x - ((x >> 1) & k1);         // put count of each 2 bits into those 2 bits
  x = (x & k2) + ((x >> 2) & k2);  // put count of each 4 bits into those 4 bits
  x = (x + (x >> 4)) & k4;         // put count of each 8 bits into those 8 bits
  x = (x * kf) >> ks;  // returns 8 most significant bits of x + (x<<8) +
                       // (x<<16) + (x<<24) + ...

  return x;
#endif
}

inline bool bitmap_p(uint8_t* bitmap, cell index) {
  cell byte = index >> 3;
  cell bit = index & 7;
  return (bitmap[byte] & (1 << bit)) != 0;
}

inline cell gcd_cell(cell u, cell v) {
  if (u == 0)
    return v;
  if (v == 0)
    return u;
  cell shift = rightmost_set_bit(u | v);
  u >>= rightmost_set_bit(u);
  do {
    v >>= rightmost_set_bit(v);
    if (u > v) {
      cell t = u;
      u = v;
      v = t;
    }
    v -= u;
  } while (v != 0);
  return u << shift;
}

}
