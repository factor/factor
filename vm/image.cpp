#include "master.hpp"

namespace factor {

bool factor_arg(const vm_char* str, const vm_char* arg, cell* value) {
  int val;
  if (SSCANF(str, arg, &val) > 0 && val >= 0) {
    *value = (cell)val;
    return true;
  }
  return false;
}

vm_parameters::vm_parameters() {
  embedded_image = false;
  image_path = NULL;
  executable_path = NULL;

  datastack_size = 32 * sizeof(cell);
  retainstack_size = 32 * sizeof(cell);

#if defined(FACTOR_PPC)
  callstack_size = 256 * sizeof(cell);
#else
  callstack_size = 128 * sizeof(cell);
#endif

  code_size = 128;
#ifdef FACTOR_64
  young_size = 4;
  aging_size = 4;
#else
  young_size = 1;
  aging_size = 2;
#endif
  tenured_size = 24 * sizeof(cell);

  max_pic_size = 3;

  fep = false;
  signals = true;

#ifdef WINDOWS
  console = GetConsoleWindow() != NULL;
#else
  console = true;
#endif

  callback_size = 256;
}

vm_parameters::~vm_parameters() {
  free((vm_char *)image_path);
  free((vm_char *)executable_path);
}

void vm_parameters::init_from_args(int argc, vm_char** argv) {
  int i = 0;

  for (i = 1; i < argc; i++) {
    vm_char* arg = argv[i];
    if (STRCMP(arg, STRING_LITERAL("--")) == 0)
      break;
    else if (factor_arg(arg, STRING_LITERAL("-datastack=%d"),
                        &datastack_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-retainstack=%d"),
                        &retainstack_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-callstack=%d"),
                        &callstack_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-young=%d"),
                        &young_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-aging=%d"),
                        &aging_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-tenured=%d"),
                        &tenured_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-codeheap=%d"),
                        &code_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-pic=%d"),
                        &max_pic_size))
      ;
    else if (factor_arg(arg, STRING_LITERAL("-callbacks=%d"),
                        &callback_size))
      ;
    else if (STRNCMP(arg, STRING_LITERAL("-i="), 3) == 0) {
      // In case you specify -i more than once.
      if (image_path) {
        free((vm_char *)image_path);
      }
      image_path = safe_strdup(arg + 3);
    }
    else if (STRCMP(arg, STRING_LITERAL("-fep")) == 0)
      fep = true;
    else if (STRCMP(arg, STRING_LITERAL("-no-signals")) == 0)
      signals = false;
  }
}

void factor_vm::load_data_heap(FILE* file, image_header* h, vm_parameters* p,
                               bool pre_fixed, lib::zstd::zstd_lib* zstd_in) {
  cell preferred_tenured_start = preferred_data_heap_base;
#if defined(FACTOR_64)
  if (pre_fixed && h->data_relocation_base != 0 &&
      (h->data_relocation_base % deck_size) == 0) {
    preferred_tenured_start = h->data_relocation_base;
  }
#endif

  if ((h->data_size & (data_alignment - 1)) != 0)
    fatal_error("Bad image: unaligned data heap size", h->data_size);

  if (h->data_size > std::numeric_limits<cell>::max() - h->data_size / 2)
    fatal_error("Data heap size overflow", h->data_size);
  cell min_tenured = h->data_size + h->data_size / 2;
  if (p->young_size > std::numeric_limits<cell>::max() - p->aging_size ||
      p->young_size + p->aging_size > std::numeric_limits<cell>::max() - deck_size)
    fatal_error("Data heap headroom overflow", p->young_size);
  cell headroom = p->young_size + p->aging_size + deck_size;
  if (h->data_size > std::numeric_limits<cell>::max() - headroom)
    fatal_error("Data heap size overflow", h->data_size);
  min_tenured = std::max(min_tenured, h->data_size + headroom);
  p->tenured_size = std::max(min_tenured, p->tenured_size);

  data_heap* d = new data_heap(&nursery, p->young_size, p->aging_size,
                               p->tenured_size, preferred_tenured_start,
                               pre_fixed);
  set_data_heap(d);

  if (h->data_size != 0) {
    bool uncompress = h->data_size != h->compressed_data_size;
    if (uncompress && h->compressed_data_size == 0)
      fatal_error("Bad image: empty compressed data heap", h->data_size);
    cell uncompressed_data_size = uncompress ? align_page(h->data_size) : 0;
    if (uncompress && uncompressed_data_size < h->data_size)
      fatal_error("Data heap size overflow", h->data_size);
    auto temp = uncompress &&
                (uncompressed_data_size > data->tenured->size ||
                 h->compressed_data_size > data->tenured->size - uncompressed_data_size);
    auto buf = temp ? malloc(h->compressed_data_size) : (char*)data->tenured->start+uncompressed_data_size;
    if (!buf) fatal_error("Out of memory in load_data_heap", 0);

    size_t bytes_read = raw_fread(buf, 1, h->compressed_data_size, file);

    if (bytes_read != h->compressed_data_size) {
      std::cout << "truncated image: " << bytes_read << " bytes read, ";
      std::cout << h->compressed_data_size << " bytes expected\n";
      fatal_error("load_data_heap failed", 0);
    }

    if (uncompress) {
      lib::zstd::zstd_lib local_zstd;
      lib::zstd::zstd_lib* zstd = zstd_in ? zstd_in : &local_zstd;
      zstd->open();
      size_t result = zstd->decompress((void*)data->tenured->start, h->data_size, buf, h->compressed_data_size);
      if (zstd->is_error(result)) {
        std::cout << "data heap decompression: " << zstd->get_error_name(result) << '\n';
        fatal_error("load_data_heap failed", 0);
      }
      if (result != h->data_size) {
        std::cout << "data heap decompression size mismatch: " << result
                  << " bytes decompressed, " << h->data_size << " bytes expected\n";
        fatal_error("load_data_heap failed", 0);
      }
    }

    if (temp) free(buf);
  }

  data->tenured->initial_free_list(h->data_size);
}

void factor_vm::load_code_heap(FILE* file, image_header* h, vm_parameters* p,
                               bool pre_fixed, lib::zstd::zstd_lib* zstd_in) {
  cell preferred_code_start = preferred_code_heap_base;
#if defined(FACTOR_64)
  if (pre_fixed && h->code_relocation_base > seh_area_size &&
      ((h->code_relocation_base - seh_area_size) % getpagesize()) == 0) {
    preferred_code_start = h->code_relocation_base;
  }
#else
  (void)pre_fixed;
#endif

  code = new code_heap(p->code_size, preferred_code_start);

  if ((h->code_size & (data_alignment - 1)) != 0)
    fatal_error("Bad image: unaligned code heap size", h->code_size);

  if (h->code_size > code->allocator->size)
    fatal_error("Code heap too small to fit image", h->code_size);

  jit_writable_scope jit_writable;

  if (h->code_size != 0) {
    auto uncompress = h->code_size != h->compressed_code_size;
    if (uncompress && h->compressed_code_size == 0)
      fatal_error("Bad image: empty compressed code heap", h->code_size);
    cell uncompressed_code_size = uncompress ? align_page(h->code_size) : 0;
    if (uncompress && uncompressed_code_size < h->code_size)
      fatal_error("Code heap size overflow", h->code_size);

#if defined(__APPLE__) && defined(FACTOR_ARM64)
    if (!uncompress) {
      // Apple Silicon MAP_JIT pages cannot be passed directly to read(2);
      // stream in 512 KB chunks instead of allocating a full-size copy buffer.
      const size_t chunk_size = 512 * 1024;
      void* chunk = malloc(chunk_size);
      if (!chunk) fatal_error("Out of memory in load_code_heap", 0);
      size_t remaining = h->code_size;
      char* dst = (char*)code->allocator->start;
      while (remaining > 0) {
        size_t to_read = std::min(remaining, chunk_size);
        size_t got = raw_fread(chunk, 1, to_read, file);
        if (got != to_read) {
          free(chunk);
          std::cout << "truncated image: " << (h->code_size - remaining + got)
                    << " bytes read, " << h->code_size << " bytes expected\n";
          fatal_error("load_code_heap failed", 0);
        }
        memcpy(dst, chunk, got);
        dst += got;
        remaining -= got;
      }
      free(chunk);
    } else
#endif
    {
#if defined(__APPLE__) && defined(FACTOR_ARM64)
      auto temp = true;
#else
      auto temp = uncompress &&
                  (uncompressed_code_size > code->allocator->size ||
                   h->compressed_code_size > code->allocator->size - uncompressed_code_size);
#endif

      auto buf = temp ? malloc(h->compressed_code_size) : (char*)code->allocator->start+uncompressed_code_size;
      if (!buf) fatal_error("Out of memory in load_code_heap", 0);

      size_t bytes_read = raw_fread(buf, 1, h->compressed_code_size, file);

      if (bytes_read != h->compressed_code_size) {
        std::cout << "truncated image: " << bytes_read << " bytes read, ";
        std::cout << h->compressed_code_size << " bytes expected\n";
        fatal_error("load_code_heap failed", 0);
      }

      if (uncompress) {
        lib::zstd::zstd_lib local_zstd;
        lib::zstd::zstd_lib* zstd = zstd_in ? zstd_in : &local_zstd;
        zstd->open();
        // jit_writable_scope is already active above, so user-space
        // decompression can write directly into code->allocator->start
        // (including Apple Silicon MAP_JIT pages, unlike read(2)).
        size_t result = zstd->decompress((void*)code->allocator->start,
                                         h->code_size, buf,
                                         h->compressed_code_size);
        if (zstd->is_error(result)) {
          std::cout << "code heap decompression: " << zstd->get_error_name(result) << '\n';
          fatal_error("load_code_heap failed", 0);
        }
        if (result != h->code_size) {
          std::cout << "code heap decompression size mismatch: " << result
                    << " bytes decompressed, " << h->code_size << " bytes expected\n";
          fatal_error("load_code_heap failed", 0);
        }
      }

      if (temp) free(buf);
    }
  }

  code->allocator->initial_free_list(h->code_size);
}

struct startup_fixup {
  static const bool translated_code_block_map = true;
  static const bool deferred_range_mark = false;

  cell data_offset;
  cell code_offset;

  startup_fixup(cell data_offset, cell code_offset)
      : data_offset(data_offset), code_offset(code_offset) {}

  object* fixup_data(object* obj) {
    return (object*)((cell)obj + data_offset);
  }

  code_block* fixup_code(code_block* obj) {
    return (code_block*)((cell)obj + code_offset);
  }

  object* translate_data(const object* obj) {
    return fixup_data((object*)obj);
  }

  code_block* translate_code(const code_block* compiled) {
    return fixup_code((code_block*)compiled);
  }

  cell size(const object* obj) {
    return obj->size(*this);
  }

  cell size(code_block* compiled) {
    return compiled->size(*this);
  }
};

// Forward-shifting fixup for save_image: slots are updated by +data_delta,
// while translate_data stays identity because objects still reside at their
// live unshifted addresses while being iterated.
struct save_image_fixup {
  static const bool translated_code_block_map = true;
  static const bool deferred_range_mark = false;

  cell data_delta;

  save_image_fixup(cell data_delta) : data_delta(data_delta) {}

  object* fixup_data(object* obj) {
    return (object*)((cell)obj + data_delta);
  }

  code_block* fixup_code(code_block* obj) {
    return obj;
  }

  object* translate_data(const object* obj) {
    return (object*)obj;
  }

  code_block* translate_code(const code_block* compiled) {
    return (code_block*)compiled;
  }

  cell size(const object* obj) {
    return obj->size(*this);
  }

  cell size(code_block* compiled) {
    return compiled->size(*this);
  }
};

void factor_vm::fixup_heaps(cell data_offset, cell code_offset,
                            bool pre_fixed) {
  jit_writable_scope jit_writable;
  startup_dlsym_table dlsym_table;
  startup_dlsym_cache = &dlsym_table;

  if (pre_fixed && data_offset == 0 && code_offset == 0) {
    // Fast zero-relocation path: tenured objects, special_objects, aliens, and
    // lazy DLL sentinels are already valid at their loaded addresses, and
    // object_start_map will be populated lazily on the first GC that needs it.
    // We only build block_starts and patch external runtime relocations.
    const cell sp_page = code->safepoint_page;
    const cell cards_off = cards_offset;
    const cell decks_off = decks_offset;
    const cell vm_addr = (cell)this;
    const cell ic_miss_addr = (cell)&factor::inline_cache_miss;
    const cell mega_hits_addr = (cell)&dispatch_stats.megamorphic_cache_hits;
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
    const cell tramp_addr = (cell)&factor::trampoline;
    const cell tramp2_addr = (cell)&factor::trampoline2;
#endif
    code->live_pics.clear();
    auto fast_updater = [&](code_block* compiled, cell size) {
      (void)size;
      code->add_block_start_no_invalidate((cell)compiled);
      if (compiled->pic_p())
        code->add_live_pic(compiled);
      if (!to_boolean(compiled->relocation))
        return;

      byte_array* rels = untag<byte_array>(compiled->relocation);
      array* parameters = to_boolean(compiled->parameters)
                              ? untag<array>(compiled->parameters)
                              : NULL;
      cell index = 0;
      cell length = untag_fixnum(rels->capacity) / sizeof(relocation_entry);
      relocation_entry* entries = rels->data<relocation_entry>();

      for (cell i = 0; i < length; i++) {
        relocation_entry rel = entries[i];
        relocation_type rtype = rel.type();
        cell target = 0;
        bool patch = true;
        switch (rtype) {
          case RT_LITERAL:
          case RT_ENTRY_POINT:
          case RT_ENTRY_POINT_PIC:
          case RT_ENTRY_POINT_PIC_TAIL:
          case RT_HERE:
          case RT_UNTAGGED:
          case RT_THIS:
            patch = false;
            break;
          case RT_SAFEPOINT:
            target = sp_page;
            break;
          case RT_CARDS_OFFSET:
            target = cards_off;
            break;
          case RT_DECKS_OFFSET:
            target = decks_off;
            break;
          case RT_VM:
            target = vm_addr + untag_fixnum(array_nth(parameters, index));
            break;
          case RT_INLINE_CACHE_MISS:
            target = ic_miss_addr;
            break;
          case RT_MEGAMORPHIC_CACHE_HITS:
            target = mega_hits_addr;
            break;
          case RT_DLSYM:
            target = compute_dlsym_address(parameters, index, false);
            break;
#ifdef FACTOR_PPC
          case RT_DLSYM_TOC:
            target = compute_dlsym_address(parameters, index, true);
            break;
#endif
#if defined(FACTOR_ARM64) || defined(FACTOR_RISCV64) || defined(FACTOR_RISCV32)
          case RT_TRAMPOLINE:
            target = tramp_addr;
            break;
          case RT_TRAMPOLINE2:
            target = tramp2_addr;
            break;
#endif
          default: {
            instruction_operand op(rel, compiled, index);
            target = compute_external_address(op);
            break;
          }
        }
        if (patch) {
          instruction_operand op(rel, compiled, index);
          if (op.load_value(op.pointer) != (fixnum)target)
            op.store_value(target);
        }
        index += rel.number_of_parameters();
      }
    };
    code->allocator->iterate(fast_updater, no_fixup());
    code->invalidate_callsite_cache();
    startup_dlsym_cache = NULL;
    return;
  }

  if (!data->tenured->starts_valid) {
    data->tenured->starts.clear_object_start_offsets();
    data->tenured->starts_valid = true;
  }

  startup_fixup fixup(data_offset, code_offset);
  slot_visitor<startup_fixup> visitor(this, fixup);
  visitor.visit_all_roots();

  // Populate code block starts before scanning tenured objects so any
  // CALLSTACK_TYPE objects can resolve their owning code blocks.
  code->live_pics.clear();
  auto record_block_start = [&](code_block* compiled, cell size) {
    (void)size;
    code->add_block_start_no_invalidate((cell)compiled);
    if (compiled->pic_p())
      code->add_live_pic(compiled);
  };
  code->allocator->iterate(record_block_start, no_fixup());

  auto start_object_updater = [&](object *obj, cell size) {
    (void)size;
    data->tenured->starts.record_object_start_offset(obj);
    visitor.visit_slots(obj);
    switch (obj->type()) {
      case ALIEN_TYPE: {
        alien* ptr = (alien*)obj;
        if (to_boolean(ptr->base))
          ptr->update_address();
        else
          ptr->expired = special_objects[OBJ_CANONICAL_TRUE];
        break;
      }
      case DLL_TYPE: {
        ((dll*)obj)->handle = dll_unopened_sentinel();
        break;
      }
      default: {
        visitor.visit_object_code_block(obj);
        break;
      }
    }
  };
  data->tenured->iterate(start_object_updater, fixup);

  auto updater = [&](code_block* compiled, cell size) {
    (void)size;
    visitor.visit_code_block_objects(compiled);
    cell rel_base = compiled->entry_point() - fixup.code_offset;
    visitor.visit_instruction_operands(compiled, rel_base);
  };
  code->allocator->iterate(updater, fixup);
  code->invalidate_callsite_cache();
  startup_dlsym_cache = NULL;
}

bool factor_vm::read_embedded_image_footer(FILE* file,
                                           embedded_image_footer* footer) {
  // This probe runs before the VM can report Factor I/O errors.
  if (FSEEK(file, -(file_offset)sizeof(embedded_image_footer), SEEK_END) != 0)
    return false;
  return raw_fread(footer, sizeof(embedded_image_footer), 1, file) == 1 &&
         footer->magic == image_magic;
}

char *threadsafe_strerror(int errnum) {
  char *buf = (char *) malloc(STRERROR_BUFFER_SIZE);
  if (!buf) {
    fatal_error("Out of memory in threadsafe_strerror, errno", errnum);
  }
  THREADSAFE_STRERROR(errnum, buf, STRERROR_BUFFER_SIZE);
  return buf;
}

// Read an image file from disk, only done once during startup
// This function also initializes the data and code heaps
void factor_vm::load_image(vm_parameters* p) {

  FILE* file = OPEN_READ(p->image_path);
  if (file == NULL) {
    std::cout << "Cannot open image file: " << AS_UTF8(p->image_path) << std::endl;
    char *msg = threadsafe_strerror(errno);
    std::cout << "strerror: " << msg << std::endl;
    free(msg);
    exit(1);
  }
  if (p->embedded_image) {
    embedded_image_footer footer;
    if (!read_embedded_image_footer(file, &footer)) {
      std::cout << "No embedded image" << std::endl;
      exit(1);
    }
    if (footer.image_offset > (cell)std::numeric_limits<file_offset>::max() ||
        FSEEK(file, (file_offset)footer.image_offset, SEEK_SET) != 0)
      fatal_error("Cannot seek to embedded image", footer.image_offset);
  }

  image_header h;
  if (raw_fread(&h, sizeof(image_header), 1, file) != 1)
    fatal_error("Cannot read image header", 0);

  if (h.magic != image_magic)
    fatal_error("Bad image: magic number check failed", h.magic);

  if (h.version != image_version)
    fatal_error("Bad image: version number check failed", h.version);

  bool pre_fixed = false;
  bool has_start_map = false;
  if (!h.version4_escape) {
    h.data_size = h.escaped_data_size;
    pre_fixed = (h.reserved_4 & image_flag_pre_fixed) != 0;
    has_start_map = (h.reserved_4 & image_flag_start_map) != 0;
  } else {
    h.compressed_data_size = h.data_size;
    h.compressed_code_size = h.code_size;
  }

  {
    lib::zstd::zstd_lib zstd;
    load_data_heap(file, &h, p, pre_fixed, &zstd);
    load_code_heap(file, &h, p, pre_fixed, &zstd);
  }

  cell data_offset = data->tenured->start - h.data_relocation_base;
  cell code_offset = code->allocator->start - h.code_relocation_base;

  if (has_start_map && pre_fixed && data_offset == 0 && code_offset == 0 &&
      h.data_size > 0) {
    cell start_map_cards = (h.data_size + card_size - 1) / card_size;
    cell total_cards = data->tenured->size / card_size;
    if (start_map_cards <= total_cards) {
      card* offsets = data->tenured->starts.object_start_offsets;
      if (raw_fread(offsets, 1, start_map_cards, file) == start_map_cards) {
        bool valid = true;
        cell last_card_limit = h.data_size - (start_map_cards - 1) * card_size;
        for (cell i = 0; i < start_map_cards; i++) {
          card b = offsets[i];
          if (b != card_starts_inside_object &&
              ((b & (data_alignment - 1)) != 0 ||
               (i == start_map_cards - 1 && b >= last_card_limit))) {
            valid = false;
            break;
          }
        }
        if (valid) {
          if (start_map_cards < total_cards) {
            memset(offsets + start_map_cards, card_starts_inside_object,
                   total_cards - start_map_cards);
          }
          data->tenured->starts_valid = true;
        }
      }
    }
  }

  raw_fclose(file);

  // Certain special objects in the image are known to the runtime
  memcpy(special_objects, h.special_objects, sizeof(special_objects));

  fixup_heaps(data_offset, code_offset, pre_fixed);
  if (h.code_size > 0)
    factor::flush_icache(code->allocator->start, h.code_size);
}

// Save the current image to disk. We don't throw any exceptions here
// because if the 'then-die' argument is t it is not safe to do
// so. Instead we signal failure by returning false.
bool factor_vm::save_image(const vm_char* saving_filename,
                           const vm_char* filename,
                           bool then_die) {
  image_header h = {};

  h.magic = image_magic;
  h.version = image_version;
  h.data_relocation_base = data->tenured->start;
  h.compressed_data_size = h.escaped_data_size = data->tenured->occupied_space();
  h.code_relocation_base = code->allocator->start;
  h.compressed_code_size = h.code_size = code->allocator->occupied_space();

  for (cell i = 0; i < special_object_count; i++)
    h.special_objects[i] =
        (save_special_p(i) ? special_objects[i] : false_object);

  FILE* file = OPEN_WRITE(saving_filename);
  if (file == NULL)
    return false;

  bool pre_fix = false;
  cell data_delta = 0;
  std::vector<alien*> newly_expired_aliens;
  std::vector<std::pair<dll*, void*>> saved_dll_handles;

  cell start_map_cards = 0;
  if (h.escaped_data_size > 0) {
    pre_fix = true;
    data->tenured->ensure_starts_valid();
    start_map_cards = (h.escaped_data_size + card_size - 1) / card_size;
    h.reserved_4 = image_flag_pre_fixed | image_flag_start_map;
    if (preferred_data_heap_base != 0) {
      data_delta = preferred_data_heap_base - data->tenured->start;
      h.data_relocation_base = preferred_data_heap_base;
    }

    if (data_delta != 0) {
      for (cell i = 0; i < special_object_count; i++) {
        if (!immediate_p(h.special_objects[i]))
          h.special_objects[i] += data_delta;
      }

      save_image_fixup save_fixup(data_delta);
      slot_visitor<save_image_fixup> save_visitor(this, save_fixup);

      // Shift embedded RT_LITERALs while compiled->relocation is still a live
      // pointer, then shift code block header slots.
      auto code_shifter = [&](code_block* compiled, cell size) {
        (void)size;
        save_visitor.visit_embedded_literals(compiled);
        save_visitor.visit_code_block_objects(compiled);
      };
      code->allocator->iterate(code_shifter, no_fixup());

      cell shifted_canonical_true = h.special_objects[OBJ_CANONICAL_TRUE];
      auto data_shifter = [&](object* obj, cell size) {
        (void)size;
        if (obj->type() == ALIEN_TYPE) {
          alien* ptr = (alien*)obj;
          if (!then_die && !to_boolean(ptr->base) && !to_boolean(ptr->expired))
            newly_expired_aliens.push_back(ptr);
        }
        save_visitor.visit_slots(obj);
        switch (obj->type()) {
          case ALIEN_TYPE: {
            alien* ptr = (alien*)obj;
            if (to_boolean(ptr->base))
              ptr->update_address();
            else
              ptr->expired = shifted_canonical_true;
            break;
          }
          case DLL_TYPE: {
            dll* d = (dll*)obj;
            if (!then_die)
              saved_dll_handles.push_back(std::make_pair(d, d->handle));
            d->handle = dll_unopened_sentinel();
            break;
          }
          default:
            break;
        }
      };
      data->tenured->iterate(data_shifter, save_fixup);
    } else {
      cell canonical_true = h.special_objects[OBJ_CANONICAL_TRUE];
      auto data_preparer = [&](object* obj, cell size) {
        (void)size;
        switch (obj->type()) {
          case ALIEN_TYPE: {
            alien* ptr = (alien*)obj;
            if (!to_boolean(ptr->base)) {
              if (!then_die && !to_boolean(ptr->expired))
                newly_expired_aliens.push_back(ptr);
              ptr->expired = canonical_true;
            }
            break;
          }
          case DLL_TYPE: {
            dll* d = (dll*)obj;
            if (!then_die)
              saved_dll_handles.push_back(std::make_pair(d, d->handle));
            d->handle = dll_unopened_sentinel();
            break;
          }
          default:
            break;
        }
      };
      data->tenured->iterate(data_preparer, no_fixup());
    }
  }

  bool write_ok = true;
  int saved_errno = 0;
  if (raw_fwrite(&h, 1, sizeof(image_header), file) != sizeof(image_header) ||
      (h.escaped_data_size > 0 &&
       raw_fwrite((void*)data->tenured->start, 1, h.escaped_data_size, file) != h.escaped_data_size) ||
      (h.code_size > 0 &&
       raw_fwrite((void*)code->allocator->start, 1, h.code_size, file) != h.code_size) ||
      (start_map_cards > 0 &&
       raw_fwrite(data->tenured->starts.object_start_offsets, 1, start_map_cards, file) != start_map_cards)) {
    saved_errno = errno;
    write_ok = false;
  }
  if (raw_fclose(file) == -1 && write_ok) {
    saved_errno = errno;
    write_ok = false;
  }

  if (pre_fix && !then_die) {
    if (data_delta != 0) {
      startup_fixup undo_fixup((cell)0 - data_delta, 0);
      slot_visitor<startup_fixup> undo_visitor(this, undo_fixup);

      auto data_unshifter = [&](object* obj, cell size) {
        (void)size;
        undo_visitor.visit_slots(obj);
        if (obj->type() == ALIEN_TYPE) {
          alien* ptr = (alien*)obj;
          if (to_boolean(ptr->base))
            ptr->update_address();
        }
      };
      data->tenured->iterate(data_unshifter, undo_fixup);

      auto code_unshifter = [&](code_block* compiled, cell size) {
        (void)size;
        undo_visitor.visit_code_block_objects(compiled);
        undo_visitor.visit_embedded_literals(compiled);
      };
      code->allocator->iterate(code_unshifter, no_fixup());
      if (h.code_size > 0)
        factor::flush_icache(code->allocator->start, h.code_size);
    }

    for (alien* ptr : newly_expired_aliens)
      ptr->expired = false_object;
    for (const auto& entry : saved_dll_handles)
      entry.first->handle = entry.second;
  }

  if (!write_ok) {
    errno = saved_errno;
    return false;
  }
  if (!move_file(saving_filename, filename))
    return false;
  return true;
}

// Allocates memory
void factor_vm::primitive_save_image() {
  // We unbox this before doing anything else. This is the only point
  // where we might throw an error, so we have to throw an error here since
  // later steps destroy the current image.
  bool then_die = to_boolean(ctx->pop());
  byte_array* path2 = untag_check<byte_array>(ctx->pop());
  byte_array* path1 = untag_check<byte_array>(ctx->pop());

  // Copy the paths to non-gc memory to avoid them hanging around in
  // the saved image.
  vm_char* path1_saved = safe_strdup(path1->data<vm_char>());
  vm_char* path2_saved = safe_strdup(path2->data<vm_char>());

  // Clearing the callback heap below and the compacting GC further down both
  // write the MAP_JIT code/callback heaps, so hold one writable region across
  // the rest of the function. The compact GC's own guard nests as a no-op.
  jit_writable_scope jit_writable;

  if (then_die) {
    // strip out special_objects data which is set on startup anyway
    for (cell i = 0; i < special_object_count; i++)
      if (!save_special_p(i))
        special_objects[i] = false_object;

    // dont trace objects only reachable from context stacks so we don't
    // get volatile data saved in the image.
    clear_active_contexts();
    FACTOR_FOR_EACH(unused_contexts) {
      for (cell i = 0; i < context_object_count; i++)
        (*iter)->context_objects[i] = false_object;
    }
    code->uninitialized_blocks.clear();

    // Clearing the callback heap writes a free-list header into MAP_JIT memory,
    // hence the writable scope above.
    callbacks->clear();
  }

  // do a full GC to push everything remaining into tenured space
  primitive_compact_gc();

  // Save the image
  bool ret = save_image(path1_saved, path2_saved, then_die);
  if (then_die) {
    exit(ret ? 0 : 1);
  }
  free(path1_saved);
  free(path2_saved);

  if (!ret) {
    general_error(ERROR_IO, tag_fixnum(errno), false_object);
  }
}

bool factor_vm::embedded_image_p(const vm_char* vm_path) {
  bool owned = false;
  if (!vm_path) {
    vm_path = vm_executable_path();
    owned = true;
  }
  if (!vm_path)
    return false;
  FILE* file = OPEN_READ(vm_path);
  if (!file) {
    if (owned)
      free((vm_char *)vm_path);
    return false;
  }
  embedded_image_footer footer;
  bool embedded_p = read_embedded_image_footer(file, &footer);
  fclose(file);
  if (owned)
    free((vm_char *)vm_path);
  return embedded_p;
}

}
