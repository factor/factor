namespace factor {

static const cell image_magic = 0x0f0e0d0c;
// Integer arithmetic now normalizes results; old compiled code is incompatible.
static const cell image_version = 5;

// Flags in image_header::reserved_4 (when version4_escape == 0):
// - image_flag_pre_fixed: non-base aliens are pre-expired and DLL handles hold
//   dll_unopened_sentinel.
// - image_flag_start_map: a serialized tenured object_start_map for the saved
//   occupied range ((data_size + card_size - 1) / card_size bytes) immediately
//   follows the code heap.
// Old v5 VMs ignore reserved_4 and run full fixup_heaps normally.
static const cell image_flag_pre_fixed = 1;
static const cell image_flag_start_map = 2;

#if defined(FACTOR_64)
// Preferred high virtual addresses for zero-relocation image loading.
// Must be deck_size (256 KB) aligned with plenty of headroom between data and code.
static const cell preferred_data_heap_base = (cell)0x60000000000ULL;
static const cell preferred_code_heap_base = (cell)0x64000000000ULL;
#else
static const cell preferred_data_heap_base = 0;
static const cell preferred_code_heap_base = 0;
#endif

const size_t STRERROR_BUFFER_SIZE = 1024;

struct embedded_image_footer {
  cell magic;
  cell image_offset;
};

struct image_header {
  cell magic;
  cell version;
  // base address of data heap when image was saved
  cell data_relocation_base;
  // <>0 : size of data heap, ==0 : version4_escape
  union { cell data_size; cell version4_escape; };
  // base address of code heap when image was saved
  cell code_relocation_base;
  // size of code heap
  cell code_size;
  union { cell reserved_1; cell escaped_data_size; }; // undefined if data_size <>0, stores size of data heap otherwise
  union { cell reserved_2; cell compressed_data_size; }; // undefined if data_size <>0, compressed data heap size if smaller than data heap size
  union { cell reserved_3; cell compressed_code_size; }; // undefined if data_size <>0, compressed code heap size if smaller than code heap size
  cell reserved_4; // undefined if data_size <>0, 0 otherwise
  // Initial user environment
  cell special_objects[special_object_count];
};

struct vm_parameters {
  bool embedded_image;
  const vm_char* image_path;
  const vm_char* executable_path;
  cell datastack_size, retainstack_size, callstack_size;
  cell young_size, aging_size, tenured_size;
  cell code_size;
  bool fep;
  bool console;
  bool signals;
  cell max_pic_size;
  cell callback_size;

  vm_parameters();
  ~vm_parameters();
  void init_from_args(int argc, vm_char** argv);
};

}
