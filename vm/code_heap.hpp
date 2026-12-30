namespace factor {

#if defined(WINDOWS) && defined(FACTOR_ARM64)
const cell seh_area_size = 4096;
#elif defined(WINDOWS) && defined(FACTOR_64)
const cell seh_area_size = 1024;
#else
const cell seh_area_size = 0;
#endif

#if defined(__APPLE__) && defined(FACTOR_ARM64)

// W^X protection for the MAP_JIT code and callback heaps. On Apple Silicon a
// thread's JIT pages are either writable or executable, never both at once.
//
// We track the current per-thread mode in a thread-local so that only the
// outermost writable region performs the hardware flip. This lets GC -- which
// writes the code heap during compaction and pointer updates -- flip for
// itself, yet nest safely inside the compile paths, which must stay writable
// across an internal GC. It replaces the old scheme that flipped W^X on every
// single primitive dispatch (two register writes per primitive, almost always
// wasted) and per alien read.
//
// Invariant: a function needs a jit_writable_scope if and only if it writes
// the code or callback heap directly -- compiling, relocating, installing
// inline caches, or freeing blocks. Allocation alone does NOT need one: any GC
// it triggers flips for itself.
extern thread_local bool jit_thread_writable;

inline void jit_set_writable() {
  pthread_jit_write_protect_np(0);
  jit_thread_writable = true;
}

inline void jit_set_executable() {
  pthread_jit_write_protect_np(1);
  jit_thread_writable = false;
}

// Make the code heap writable for the lifetime of the scope, restoring the
// previous mode on exit. Re-entrant: only the outermost scope flips, so any
// nesting (e.g. a GC triggered inside a compile) is safe and flip-free.
struct jit_writable_scope {
  bool flipped;
  jit_writable_scope() : flipped(!jit_thread_writable) {
    if (flipped)
      jit_set_writable();
  }
  ~jit_writable_scope() {
    if (flipped)
      jit_set_executable();
  }
  jit_writable_scope(const jit_writable_scope&) = delete;
  jit_writable_scope& operator=(const jit_writable_scope&) = delete;
};

struct lazy_jit_writable_scope {
  bool flipped;
  lazy_jit_writable_scope() : flipped(false) {}
  inline void ensure_writable() {
    if (!flipped && !jit_thread_writable) {
      jit_set_writable();
      flipped = true;
    }
  }
  ~lazy_jit_writable_scope() {
    if (flipped)
      jit_set_executable();
  }
  lazy_jit_writable_scope(const lazy_jit_writable_scope&) = delete;
  lazy_jit_writable_scope& operator=(const lazy_jit_writable_scope&) = delete;
};

// Force the code heap executable when entering Factor code from C (the
// c-to-factor boundary), and after a non-local unwind whose abandoned C frames
// never ran their scopes' destructors (unwind_native_frames). Mirrors the Zig
// VM's ensureExecutable / resetForUnwind; there is no depth to reset because we
// track a single mode rather than a nesting count.
inline void jit_force_executable() {
  if (jit_thread_writable)
    jit_set_executable();
}

struct jit_executable_scope {
  bool flipped;
  jit_executable_scope() : flipped(jit_thread_writable) {
    if (flipped)
      jit_set_executable();
  }
  ~jit_executable_scope() {
    if (flipped)
      jit_set_writable();
  }
  jit_executable_scope(const jit_executable_scope&) = delete;
  jit_executable_scope& operator=(const jit_executable_scope&) = delete;
};

#else

struct jit_writable_scope {
  jit_writable_scope() {}
};
struct lazy_jit_writable_scope {
  inline void ensure_writable() {}
};
struct jit_executable_scope {
  jit_executable_scope() {}
};
inline void jit_set_writable() {}
inline void jit_force_executable() {}

#endif

// Flush modified [start, end) ranges in the code or callback heap,
// coalescing gaps <= 4096 bytes so sparse patches avoid flushing megabytes
// of untouched code on ARM64 while dense patches flush in a single range.
inline void flush_icache_ranges(std::vector<std::pair<cell, cell>>& ranges) {
#if defined(FACTOR_X86) || defined(FACTOR_AMD64)
  (void)ranges;
  return;
#else
  if (ranges.empty())
    return;
  if (ranges.size() == 1) {
    factor::flush_icache(ranges[0].first, ranges[0].second - ranges[0].first);
    return;
  }
  std::sort(ranges.begin(), ranges.end());
  cell cur_start = ranges[0].first;
  cell cur_end = ranges[0].second;
  for (size_t i = 1; i < ranges.size(); i++) {
    if (ranges[i].first <= cur_end + 4096) {
      if (ranges[i].second > cur_end)
        cur_end = ranges[i].second;
    } else {
      factor::flush_icache(cur_start, cur_end - cur_start);
      cur_start = ranges[i].first;
      cur_end = ranges[i].second;
    }
  }
  factor::flush_icache(cur_start, cur_end - cur_start);
#endif
}

struct redefined_word_set {
  std::vector<cell> words;
  cell min_word;
  cell max_word;

  redefined_word_set() : min_word(0), max_word(0) {}

  void finalize() {
    if (words.empty()) {
      min_word = 0;
      max_word = 0;
      return;
    }
    std::sort(words.begin(), words.end());
    words.erase(std::unique(words.begin(), words.end()), words.end());
    min_word = words.front();
    max_word = words.back();
  }

  inline bool contains(cell w) const {
    if (words.empty() || w < min_word || w > max_word)
      return false;
    size_t n = words.size();
    if (n <= 16) {
      for (size_t i = 0; i < n; i++) {
        if (words[i] == w)
          return true;
      }
      return false;
    }
    return std::binary_search(words.begin(), words.end(), w);
  }
};

struct code_heap {
  // The actual memory area
  segment* seg;

  // Segment for the safepoint page, can't be executable on ARM64 MacOS
  segment* safepoint_seg;

  // Memory area reserved for safepoint guard page
  cell safepoint_page;

  // Memory area reserved for SEH. Only used on Windows
  char* seh_area;

  // Memory allocator
  free_list_allocator<code_block>* allocator;

  // Contiguous block-start bitmap (1 bit per data_alignment line) for O(1)
  // insert/erase and L1-friendly backward clz lookup in code_block_for_address.
  cell block_starts_size;
  cell* block_starts;

  // Code blocks are initialized in two steps in
  // primitive_modify_code_heap() because they might reference each
  // other. First they are all allocated and placed in this map with
  // their literal tables which are GC roots until the block is
  // initialized. Then they are all initialized by
  // initialize_code_block() which resolves relocations and updates
  // addresses. Uninitialized blocks instructions must not be visited
  // by GC.
  std::map<code_block*, cell> uninitialized_blocks;

  // Remembered sets: bitset deduplication + flat vectors of dirty blocks.
  cell* nursery_bits;
  cell* aging_bits;
  std::vector<code_block*> points_to_nursery;
  std::vector<code_block*> points_to_aging;

  // Compact list of live CODE_BLOCK_PIC blocks so selective PIC invalidation
  // inspects only PICs rather than scanning the entire code heap.
  std::vector<code_block*> live_pics;

  // Reverse call-site index (target code_block* -> caller code_blocks) built
  // lazily on the first selective update_code_heap_words() and invalidated on
  // compaction or image reload, turning O(N_units * N_blocks) word-reference
  // scans during bootstrap into O(K + affected callers).
  bool call_graph_valid;
  std::unordered_map<code_block*, std::vector<code_block*>> callers_of;
  std::unordered_set<code_block*> cold_pic_targets;
  std::vector<code_block*> orphaned_word_blocks;

  inline void invalidate_call_graph() {
    call_graph_valid = false;
    callers_of.clear();
    cold_pic_targets.clear();
    orphaned_word_blocks.clear();
  }

  inline void record_call_edge(code_block* target, code_block* caller,
                               bool maybe_cold_pic) {
    auto& callers = callers_of[target];
    if (callers.empty() || callers.back() != caller)
      callers.push_back(caller);
    if (maybe_cold_pic && TAG(target->owner) == QUOTATION_TYPE)
      cold_pic_targets.insert(target);
  }

  inline void add_live_pic(code_block* block) {
    live_pics.push_back(block);
  }

  inline void remove_live_pic(code_block* block) {
    for (size_t i = live_pics.size(); i > 0; i--) {
      if (live_pics[i - 1] == block) {
        live_pics[i - 1] = live_pics.back();
        live_pics.pop_back();
        return;
      }
    }
  }

  // Direct-mapped cache of return address -> (code_block, gc_info, callsite).
  // Invalidated in O(1) by incrementing callsite_cache_epoch on code mutations.
  static const cell callsite_cache_size = 512;
  struct callsite_cache_entry {
    cell addr;
    code_block* owner;
    gc_info* info;
    uint32_t callsite;
    uint32_t epoch;
#if !defined(FACTOR_ARM64) && !defined(FACTOR_RISCV64) && !defined(FACTOR_RISCV32)
    cell frame_size;
#endif
  };
  callsite_cache_entry callsite_cache[callsite_cache_size];
  uint32_t callsite_cache_epoch;

  inline void invalidate_callsite_cache() {
    if (++callsite_cache_epoch == 0) {
      memset(callsite_cache, 0, sizeof(callsite_cache));
      callsite_cache_epoch = 1;
    }
  }

  explicit code_heap(cell size, cell preferred_start = 0);
  ~code_heap();
  code_heap(const code_heap&) = delete;
  code_heap& operator=(const code_heap&) = delete;
  inline void add_block_start_no_invalidate(cell addr) {
    FACTOR_ASSERT(addr >= allocator->start && addr < allocator->end);
    cell line = (addr - allocator->start) / data_alignment;
    block_starts[line / mark_bits_granularity] |=
        (cell)1 << (line & mark_bits_mask);
  }
  void add_block_start(cell addr);
  void clear_block_starts_range(cell addr, cell range_size);
  bool has_block_start(cell addr) const;
  void write_barrier(code_block* compiled);
  void clear_points_to_nursery();
  void clear_remembered_set();
  bool uninitialized_p(code_block* compiled);
  void free(code_block* compiled);
  void free_without_pic_list_removal(code_block* compiled);
  void flush_icache();
  void set_safepoint_guard(bool locked);
  void verify_all_blocks_set();
  void initialize_all_blocks_set();

  void sweep();

  code_block* code_block_for_address(cell address);
  cell frame_predecessor(cell frame_top);

  bool safepoint_p(cell addr) {
    cell page_mask = ~(getpagesize() - 1);
    return (addr & page_mask) == safepoint_page;
  }
};

}
