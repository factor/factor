namespace factor {

#if defined(__GNUC__) || defined(__clang__)
#define FACTOR_LIKELY(x) __builtin_expect(!!(x), 1)
#define FACTOR_UNLIKELY(x) __builtin_expect(!!(x), 0)
#define FACTOR_NOINLINE __attribute__((noinline))
#define FACTOR_ALWAYS_INLINE __attribute__((always_inline)) inline
#define FACTOR_COLD __attribute__((cold))
#define FACTOR_RESTRICT __restrict__
#elif defined(_MSC_VER)
#define FACTOR_LIKELY(x) (x)
#define FACTOR_UNLIKELY(x) (x)
#define FACTOR_NOINLINE __declspec(noinline)
#define FACTOR_ALWAYS_INLINE __forceinline
#define FACTOR_COLD
#define FACTOR_RESTRICT __restrict
#else
#define FACTOR_LIKELY(x) (x)
#define FACTOR_UNLIKELY(x) (x)
#define FACTOR_NOINLINE
#define FACTOR_ALWAYS_INLINE inline
#define FACTOR_COLD
#define FACTOR_RESTRICT
#endif

// Poor mans range-based for loops.
#define FACTOR_FOR_EACH(iterable)                               \
  for (auto iter = (iterable).begin(),    \
           _end = (iterable).end();                             \
       iter != _end;                                            \
       iter++)

inline static void memset_2(void* dst, uint16_t pattern, size_t size) {
  if (size <= 256) {
    uint16_t* start = (uint16_t*)dst;
    uint16_t* end = (uint16_t*)((cell)dst + size);
    while (start < end) {
      *start++ = pattern;
    }
    return;
  }
#ifdef __APPLE__
  uint32_t word_pattern = (uint32_t)pattern | ((uint32_t)pattern << 16);
  memset_pattern4(dst, &word_pattern, size);
#else
  if (pattern == 0)
    memset(dst, 0, size);
  else {
    uint16_t* start = (uint16_t*)dst;
    uint16_t* end = (uint16_t*)((cell)dst + size);
    while (start < end) {
      *start = pattern;
      start++;
    }
  }
#endif
}

FACTOR_NOINLINE FACTOR_COLD static void memset_cells_slow(cell* dst,
                                                          cell pattern,
                                                          cell count) {
  size_t size = (size_t)count * sizeof(cell);
#ifdef __APPLE__
#ifdef FACTOR_64
  memset_pattern8(dst, &pattern, size);
#else
  memset_pattern4(dst, &pattern, size);
#endif
#else
  if (pattern == 0)
    memset(dst, 0, size);
  else {
    cell* start = dst;
    cell* end = dst + count;
    while (start < end) {
      *start++ = pattern;
    }
  }
#endif
}

inline static void memset_cells(cell* FACTOR_RESTRICT dst, cell pattern,
                                cell count) {
  if (FACTOR_LIKELY(count <= 8)) {
    switch (count) {
      case 8: dst[7] = pattern; // fallthrough
      case 7: dst[6] = pattern; // fallthrough
      case 6: dst[5] = pattern; // fallthrough
      case 5: dst[4] = pattern; // fallthrough
      case 4: dst[3] = pattern; // fallthrough
      case 3: dst[2] = pattern; // fallthrough
      case 2: dst[1] = pattern; // fallthrough
      case 1: dst[0] = pattern; // fallthrough
      case 0: return;
      default: break;
    }
  }
  if (FACTOR_LIKELY(count <= 32)) {
    cell* p = dst;
    cell* end = dst + count;
    while (p + 4 <= end) {
      p[0] = pattern;
      p[1] = pattern;
      p[2] = pattern;
      p[3] = pattern;
      p += 4;
    }
    while (p < end)
      *p++ = pattern;
    return;
  }
  memset_cells_slow(dst, pattern, count);
}

inline static void memset_cell(void* dst, cell pattern, size_t size) {
  memset_cells((cell*)dst, pattern, (cell)(size / sizeof(cell)));
}

FACTOR_NOINLINE FACTOR_COLD static void copy_cells_slow(
    cell* FACTOR_RESTRICT dst, const cell* FACTOR_RESTRICT src, cell count) {
  memcpy(dst, src, (size_t)count * sizeof(cell));
}

// Explicit small-size switches prevent Clang LoopIdiomRecognize from turning
// hot 1..8-cell copies into PLT memcpy/_platform_memmove calls.
inline static void copy_cells(cell* FACTOR_RESTRICT dst,
                              const cell* FACTOR_RESTRICT src,
                              cell count) {
  if (FACTOR_LIKELY(count <= 8)) {
    switch (count) {
      case 0: return;
      case 1: dst[0] = src[0]; return;
      case 2: memcpy(dst, src, 2 * sizeof(cell)); return;
      case 3: memcpy(dst, src, 3 * sizeof(cell)); return;
      case 4: memcpy(dst, src, 4 * sizeof(cell)); return;
      case 5: memcpy(dst, src, 5 * sizeof(cell)); return;
      case 6: memcpy(dst, src, 6 * sizeof(cell)); return;
      case 7: memcpy(dst, src, 7 * sizeof(cell)); return;
      case 8: memcpy(dst, src, 8 * sizeof(cell)); return;
      default: break;
    }
  }
  copy_cells_slow(dst, src, count);
}

FACTOR_NOINLINE FACTOR_COLD static void copy_aligned_object_slow(
    void* FACTOR_RESTRICT dst, const void* FACTOR_RESTRICT src, cell size) {
  memcpy(dst, src, size);
}

// Heap objects are always 16-byte aligned and sized in multiples of 16 bytes.
// Explicit fixed-size memcpy cases lower to inline ARM64 LDP/STP (or x86
// XMM moves) instead of PLT calls to _platform_memmove.
inline static void copy_aligned_object(void* FACTOR_RESTRICT dst,
                                       const void* FACTOR_RESTRICT src,
                                       cell size) {
  FACTOR_ASSERT((size & (data_alignment - 1)) == 0);
  if (FACTOR_LIKELY(size <= 128)) {
    switch (size) {
      case 16:  memcpy(dst, src, 16); return;
      case 32:  memcpy(dst, src, 32); return;
      case 48:  memcpy(dst, src, 48); return;
      case 64:  memcpy(dst, src, 64); return;
      case 80:  memcpy(dst, src, 80); return;
      case 96:  memcpy(dst, src, 96); return;
      case 112: memcpy(dst, src, 112); return;
      case 128: memcpy(dst, src, 128); return;
      default: break;
    }
  }
  copy_aligned_object_slow(dst, src, size);
}

void* fill_function_descriptor(void* ptr, void* code);
void* function_descriptor_field(void* ptr, size_t idx);

vm_char* safe_strdup(const vm_char* str);
cell read_cell_hex();
VM_C_API void* factor_memcpy(void* dst, void* src, size_t len);

}
