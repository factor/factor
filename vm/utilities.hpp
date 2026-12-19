namespace factor {

#if defined(__GNUC__) || defined(__clang__)
#define FACTOR_LIKELY(x) __builtin_expect(!!(x), 1)
#define FACTOR_UNLIKELY(x) __builtin_expect(!!(x), 0)
#define FACTOR_NOINLINE __attribute__((noinline))
#define FACTOR_COLD __attribute__((cold))
#define FACTOR_RESTRICT __restrict__
#elif defined(_MSC_VER)
#define FACTOR_LIKELY(x) (x)
#define FACTOR_UNLIKELY(x) (x)
#define FACTOR_NOINLINE __declspec(noinline)
#define FACTOR_COLD
#define FACTOR_RESTRICT __restrict
#else
#define FACTOR_LIKELY(x) (x)
#define FACTOR_UNLIKELY(x) (x)
#define FACTOR_NOINLINE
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

inline static void memset_cell(void* dst, cell pattern, size_t size) {
  if (size <= 256) {
    cell* start = (cell*)dst;
    cell* end = (cell*)((cell)dst + size);
    while (start < end) {
      *start++ = pattern;
    }
    return;
  }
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
    cell* start = (cell*)dst;
    cell* end = (cell*)((cell)dst + size);
    while (start < end) {
      *start = pattern;
      start++;
    }
  }
#endif
}

inline static void copy_cells(cell* FACTOR_RESTRICT dst,
                              const cell* FACTOR_RESTRICT src,
                              cell count) {
  if (FACTOR_LIKELY(count <= 8)) {
    for (cell i = 0; i < count; i++)
      dst[i] = src[i];
  } else {
    memcpy(dst, src, count * sizeof(cell));
  }
}

inline static void copy_aligned_object(void* FACTOR_RESTRICT dst,
                                       const void* FACTOR_RESTRICT src,
                                       cell size) {
  if (FACTOR_LIKELY(size <= 64)) {
    cell* FACTOR_RESTRICT d = (cell*)dst;
    const cell* FACTOR_RESTRICT s = (const cell*)src;
    cell n = size / sizeof(cell);
    for (cell i = 0; i < n; i++)
      d[i] = s[i];
  } else {
    memcpy(dst, src, size);
  }
}

void* fill_function_descriptor(void* ptr, void* code);
void* function_descriptor_field(void* ptr, size_t idx);

vm_char* safe_strdup(const vm_char* str);
cell read_cell_hex();
VM_C_API void* factor_memcpy(void* dst, void* src, size_t len);

}
