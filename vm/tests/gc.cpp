#include "../master.hpp"
#include <atomic>
#include <thread>
#ifndef WINDOWS
#include <sys/wait.h>
#endif

using namespace factor;

static void check(bool condition, const char* message) {
  if (!condition) {
    std::cerr << message << std::endl;
    ::exit(1);
  }
}

// No image or Factor code is needed to exercise the collector.
struct test_vm : factor_vm {
  explicit test_vm(cell tenured_size = 16 * deck_size) : factor_vm(THREADHANDLE()) {
    std::fill(special_objects, special_objects + special_object_count,
              false_object);
    set_data_heap(new data_heap(&nursery, deck_size, deck_size, tenured_size));
    jit_writable_scope writable;
    code = new code_heap(deck_size);
    callbacks = new callback_heap(deck_size, this);
    ctx = new context(deck_size, deck_size, deck_size);
    add_active_context(ctx);
  }

  ~test_vm() { ctx = NULL; }
};

static byte_array* tenured_bytes(test_vm& vm) {
  // Bypass the small-block pools so consecutive allocations are in order.
  const cell size = 1024;
  byte_array* bytes = (byte_array*)vm.data->tenured->allot(size);
  check(bytes != NULL, "tenured allocation failed");
  bytes->initialize(BYTE_ARRAY_TYPE);
  bytes->capacity = tag_fixnum(size - sizeof(byte_array));
  memset(bytes + 1, 0, size - sizeof(byte_array));
  return bytes;
}

static void test_become_alien() {
  test_vm vm;
  data_root<byte_array> base(tenured_bytes(vm), &vm);
  data_root<alien> displaced(vm.allot_alien(base.value(), 7), &vm);
  vm.gc(COLLECT_FULL_OP, 0);
  data_root<byte_array> replacement(vm.allot_byte_array(100), &vm);
  data_root<factor::array> old_objects(vm.allot_array(1, base.value()), &vm);
  data_root<factor::array> new_objects(vm.allot_array(1, replacement.value()), &vm);
  vm.ctx->push(old_objects.value());
  vm.ctx->push(new_objects.value());
  vm.primitive_become();
  check(displaced->base == replacement.value(), "become did not replace alien base");
  check(displaced->address == (cell)replacement->data<uint8_t>() + 7,
        "become left a stale alien address");
  vm.gc(COLLECT_AGING_OP, 0);
  check(displaced->address == (cell)replacement->data<uint8_t>() + 7,
        "card scanning left a stale alien address");
}

static void test_compact_alien() {
  test_vm vm;
  tenured_bytes(vm); // A hole before the live base forces it to move.
  data_root<byte_array> base(tenured_bytes(vm), &vm);
  data_root<alien> displaced(vm.allot_alien(base.value(), 7), &vm);
  vm.gc(COLLECT_FULL_OP, 0);
  cell old_base = base.value();
  vm.gc(COLLECT_COMPACT_OP, 0);
  check(base.value() != old_base, "compaction did not move the test base");
  check(displaced->base == base.value(), "alien base was not forwarded");
  check(displaced->address == (cell)base->data<uint8_t>() + 7,
        "compaction left a stale alien address");
  base->data<uint8_t>()[7] = 99;
  check(*(uint8_t*)vm.alien_offset(displaced.value()) == 99,
        "displaced alien no longer aliases its base");

  vm.gc(COLLECT_GROWING_DATA_HEAP_OP, 0);
  check(displaced->address == (cell)base->data<uint8_t>() + 7,
        "heap growth left a stale alien address");
}

struct failing_fixup : no_fixup {
  cell visits = 0;
  cell fail_at;

  explicit failing_fixup(cell fail_at) : fail_at(fail_at) {}

  object* fixup_data(object* obj) {
    if (++visits == fail_at)
      throw must_start_gc_again();
    return (object*)((cell)obj + 0x1000);
  }
};

static void test_derived_roots(cell fail_at) {
  alignas(data_alignment) uint8_t storage[128] = {};
  code_block* block = (code_block*)storage;
  block->header = sizeof(storage);
  gc_info* info = block->block_gc_info();
  info->gc_root_count = 4;
  info->derived_root_count = 4;
  info->return_address_count = 1;
  info->return_addresses()[0] = 4;
  std::fill(info->base_pointer_map(), info->base_pointer_map() + 4, UINT32_MAX);
  info->base_pointer_map()[1] = 0;
  info->base_pointer_map()[3] = 2;
  info->gc_info_bitmap()[0] = 0x5; // Base roots in slots 0 and 2.

  cell stack[] = {0x10009, 0x10031, 0x20009, 0x20002};
  cell offsets[] = {stack[1] - stack[0], stack[3] - stack[2]};
  slot_visitor<failing_fixup> visitor(NULL, failing_fixup(fail_at));
  call_frame_slot_visitor<failing_fixup> visit_frame(&visitor);
  bool failed = false;
  try {
    visit_frame((cell)stack, sizeof(stack), block, block->address_for_offset(4));
  } catch (const must_start_gc_again&) {
    failed = true;
  }
  check(failed == (fail_at != 0), "unexpected collection failure");
  check(stack[1] - stack[0] == offsets[0] && stack[3] - stack[2] == offsets[1],
        "collection failure corrupted derived roots");

  // The higher-generation retry must see pointers, not the temporary offsets.
  visitor.fixup.fail_at = 0;
  visit_frame((cell)stack, sizeof(stack), block, block->address_for_offset(4));
  check(stack[1] - stack[0] == offsets[0] && stack[3] - stack[2] == offsets[1],
        "collection retry corrupted derived roots");
}

static void test_tuple_bounds(cell capacity) {
  test_vm vm;
  data_root<tuple_layout> layout((tuple_layout*)vm.allot_array(3, false_object), &vm);
  layout->size = tag_fixnum(capacity);
  cell* boundary = (cell*)(vm.nursery.here + align(factor::tuple_size(layout.untagged()),
                                                 data_alignment));
  *boundary = 0x12345678;
  vm.ctx->push(layout.value());
  vm.primitive_tuple();
  check(*boundary == 0x12345678, "tuple initialization wrote past its allocation");
  factor::tuple* result = untag<factor::tuple>(vm.ctx->pop());
  for (cell i = 0; i < capacity; i++)
    check(result->data()[i] == false_object, "tuple slot was not initialized");
}

static void test_gc_events() {
  test_vm vm;
  for (cell i = 0; i < 3; i++) {
    vm.primitive_enable_gc_events();
    vm.gc(COLLECT_NURSERY_OP, 0);
    vm.primitive_enable_gc_events();
    check(vm.gc_events->empty(), "enabling GC events did not reset recording");
    vm.gc(COLLECT_NURSERY_OP, 0);
    vm.primitive_disable_gc_events();
    check(vm.gc_events == NULL, "GC recording was not disabled");
    check(array_capacity(untag<factor::array>(vm.ctx->pop())) == 1,
          "GC events were not returned");
    vm.primitive_disable_gc_events();
    check(vm.ctx->pop() == false_object, "disabling inactive recording failed");
  }
  // Also exercise VM destruction while recording is enabled, for leak checks.
  vm.primitive_enable_gc_events();
  vm.gc(COLLECT_NURSERY_OP, 0);
}

#ifndef WINDOWS
static void test_image_start_map_serialization() {
  char tmpl[] = "/tmp/factor-start-map-XXXXXX";
  int fd = mkstemp(tmpl);
  check(fd >= 0, "mkstemp failed for start map test");
  close(fd);
  std::string path(tmpl);
  std::string tmp_path = path + ".tmp";

  std::vector<card> expected_offsets;
  cell expected_cards = 0;

  // Build a small tenured heap with mixed object sizes spanning multiple cards,
  // compact it, and save an image (which should serialize the start map).
  {
    test_vm vm;
    data_root<factor::array> root(vm.allot_array(32, false_object), &vm);
    for (cell i = 0; i < 32; i++) {
      cell sz = (i % 5 == 0) ? 400 : (16 * (i % 7 + 1));
      byte_array* ba = vm.allot_byte_array(sz);
      vm.set_array_nth(root.untagged(), i, tag<byte_array>(ba));
    }
    vm.special_objects[OBJ_CANONICAL_TRUE] = root.value();
    vm.gc(COLLECT_COMPACT_OP, 0);
    // Simulate a VM that hasn't initialized tenured starts yet before save_image.
    vm.data->tenured->starts_valid = false;
    check(vm.save_image(tmp_path.c_str(), path.c_str(), false),
          "save_image failed in start map test");
    cell occupied = vm.data->tenured->occupied_space();
    expected_cards = (occupied + card_size - 1) / card_size;
    check(expected_cards > 1, "start map test image too small");
    expected_offsets.assign(vm.data->tenured->starts.object_start_offsets,
                            vm.data->tenured->starts.object_start_offsets +
                                expected_cards);
  }

  // Verify the saved header sets image_flag_start_map.
  image_header hdr = {};
  {
    FILE* f = fopen(path.c_str(), "rb");
    check(f != NULL, "failed to open saved test image");
    check(fread(&hdr, sizeof(hdr), 1, f) == 1, "failed to read saved header");
    fclose(f);
    check((hdr.reserved_4 & image_flag_start_map) != 0,
          "save_image did not set image_flag_start_map");
  }

  // Reload the image and verify starts_valid is already true (when loaded at
  // preferred base) and matches a freshly reconstructed map byte-for-byte.
  auto reload_and_verify = [&](const std::string& img_path, bool expect_preloaded) {
    factor_vm vm{THREADHANDLE()};
    vm_parameters p;
    p.image_path = safe_strdup(img_path.c_str());
    p.young_size = deck_size;
    p.aging_size = deck_size;
    p.tenured_size = 16 * deck_size;
    p.code_size = deck_size;
    vm.load_image(&p);
    bool at_preferred = (vm.data->tenured->start == hdr.data_relocation_base &&
                         vm.code->allocator->start == hdr.code_relocation_base);
    if (at_preferred && expect_preloaded) {
      check(vm.data->tenured->starts_valid,
            "serialized start map was not loaded eagerly");
      check(memcmp(vm.data->tenured->starts.object_start_offsets,
                   expected_offsets.data(), expected_cards) == 0,
            "loaded start map differs from saved start map");
      cell total_cards = vm.data->tenured->size / card_size;
      for (cell i = expected_cards; i < total_cards; i++) {
        check(vm.data->tenured->starts.object_start_offsets[i] ==
                  card_starts_inside_object,
              "tail card in loaded start map was not cleared");
      }
      // Reconstruct from scratch and compare byte-for-byte.
      std::vector<card> loaded(
          vm.data->tenured->starts.object_start_offsets,
          vm.data->tenured->starts.object_start_offsets + total_cards);
      vm.data->tenured->starts_valid = false;
      vm.data->tenured->ensure_starts_valid();
      check(memcmp(loaded.data(), vm.data->tenured->starts.object_start_offsets,
                   total_cards) == 0,
            "loaded start map differs from reconstructed start map");
    } else if (at_preferred && !expect_preloaded) {
      check(!vm.data->tenured->starts_valid,
            "fallback image unexpectedly marked starts_valid");
      vm.data->tenured->ensure_starts_valid();
      check(memcmp(vm.data->tenured->starts.object_start_offsets,
                   expected_offsets.data(), expected_cards) == 0,
            "reconstructed fallback start map differs");
    }
  };

  reload_and_verify(path, true);

  // Test fallback when image_flag_start_map is absent (older v5 image).
  {
    FILE* f = fopen(path.c_str(), "r+b");
    check(f != NULL, "failed to reopen test image for old-flag test");
    image_header old_hdr = hdr;
    old_hdr.reserved_4 &= ~image_flag_start_map;
    check(fwrite(&old_hdr, sizeof(old_hdr), 1, f) == 1,
          "failed to write old-flag header");
    fclose(f);
    reload_and_verify(path, false);
  }

  // Test fallback when start map contains an invalid (unaligned) offset byte.
  {
    FILE* f = fopen(path.c_str(), "r+b");
    check(f != NULL, "failed to reopen test image for corrupt-map test");
    check(fwrite(&hdr, sizeof(hdr), 1, f) == 1, "failed to restore header");
    check(fseek(f, (long)(sizeof(hdr) + hdr.compressed_data_size +
                          hdr.compressed_code_size),
                SEEK_SET) == 0,
          "fseek to start map failed");
    unsigned char bad = 1; // unaligned offset (< card_starts_inside_object)
    check(fwrite(&bad, 1, 1, f) == 1, "failed to corrupt start map byte");
    fclose(f);
    reload_and_verify(path, false);
  }

  unlink(path.c_str());
  unlink(tmp_path.c_str());
}
#endif

static void test_gc_event_retry_telemetry() {
  test_vm vm;

  // 1. Direct accumulation check for ended_phase across retries.
  gc_event direct(COLLECT_NURSERY_OP, &vm);
  direct.reset_timer();
  direct.temp_time -= 50000;
  direct.ended_phase(PHASE_CARD_SCAN);
  cell first_scan = direct.times[PHASE_CARD_SCAN];
  check(first_scan >= 50000, "ended_phase did not record first phase duration");
  direct.reset_timer();
  direct.temp_time -= 25000;
  direct.ended_phase(PHASE_CARD_SCAN);
  check(direct.times[PHASE_CARD_SCAN] >= first_scan + 25000,
        "ended_phase overwrote instead of accumulating on retry");

  // 2. Force nursery -> aging -> to_tenured retries with a small heap,
  // triggering mid-phase interruption during card scanning and Cheney copy.
  data_root<factor::array> holder(vm.allot_array(128, false_object), &vm);
  // Move holder to tenured space so its mutated slots dirty tenured cards.
  vm.gc(COLLECT_FULL_OP, 0);
  // Mark tenured starts lazy to also exercise starts_init_time accounting.
  vm.data->tenured->starts_valid = false;

  // Fill aging space nearly completely so the next nursery collection overflows
  // aging mid-collection and retries into aging / to_tenured.
  std::vector<data_root<byte_array>*> pinned;
  const cell chunk = 16384;
  while (vm.data->aging->free_space() > chunk) {
    byte_array* ba = vm.allot_byte_array(chunk - sizeof(byte_array));
    pinned.push_back(new data_root<byte_array>(ba, &vm));
    vm.gc(COLLECT_NURSERY_OP, 0);
  }
  // Allocate nursery objects referenced only via dirty tenured cards in holder
  // so that visit_cards / cheneys_algorithm runs out of aging space and throws
  // must_start_gc_again.
  for (cell i = 0; i < 64; i++) {
    cell ba = tag<byte_array>(vm.allot_byte_array(2048));
    if (vm.nursery.here + 4096 >= vm.nursery.end)
      break;
    vm.set_array_nth(holder.untagged(), i, ba);
  }

  vm.primitive_enable_gc_events();
  vm.gc(COLLECT_NURSERY_OP, 0);
  check(vm.gc_events && vm.gc_events->size() == 1,
        "expected a single GC event for retried collection");
  gc_event ev = (*vm.gc_events)[0];
  check(ev.op == COLLECT_AGING_OP || ev.op == COLLECT_TO_TENURED_OP,
        "forced promotion did not trigger retry");
  check(ev.total_time > 0, "retried GC event missing total_time");
  check(ev.starts_init_time > 0, "lazy tenured starts init was not timed");
  check(ev.interrupted_time > 0, "interrupted retry phase was not timed");
  check(ev.times[PHASE_CARD_SCAN] > 0, "completed card scan was not timed");
  check(ev.starts_init_time <= ev.times[PHASE_CARD_SCAN] + ev.interrupted_time,
        "starts_init_time exceeded card scan + interrupted time");
  cell phase_sum = ev.root_scan_time + ev.times[PHASE_CARD_SCAN] +
                   ev.times[PHASE_CODE_SCAN] + ev.cheney_copy_time +
                   ev.interrupted_time + ev.times[PHASE_MARKING] +
                   ev.times[PHASE_DATA_SWEEP] + ev.times[PHASE_CODE_SWEEP] +
                   ev.times[PHASE_DATA_COMPACTION];
  check(phase_sum <= ev.total_time,
        "accumulated GC phase times exceeded total_time");
  vm.primitive_disable_gc_events();
  vm.ctx->pop();

  for (data_root<byte_array>* r : pinned)
    delete r;
}

static void test_code_blocks_retry() {
  test_vm vm;
  const cell block_count = vm.nursery.size / (6 * sizeof(cell)) + 2;
  {
    jit_writable_scope writable;
    delete vm.code;
    vm.code = new code_heap(align(block_count * 48, deck_size) + deck_size);
    for (cell i = 0; i < block_count; i++) {
      code_block* block = vm.code->allocator->allot(48);
      check(block != NULL, "test code heap filled up");
      block->set_type(CODE_BLOCK_UNOPTIMIZED);
      block->owner = block->parameters = block->relocation = false_object;
      memset(block->block_gc_info(), 0, sizeof(gc_info));
    }
    vm.code->initialize_all_blocks_set();
  }

  // Leave enough space for GC's promotion reserve, but not its reserve plus
  // the large result array. Its allocation must collect all the dead code.
  cell size = vm.data->tenured->size - 3 * deck_size;
  byte_array* garbage = (byte_array*)vm.data->tenured->allot(size);
  garbage->initialize(BYTE_ARRAY_TYPE);
  garbage->capacity = tag_fixnum(size - sizeof(byte_array));
  memset_cell(garbage + 1, 0x12345679, size - sizeof(byte_array));
  vm.primitive_code_blocks();
  check(array_capacity(untag<factor::array>(vm.ctx->pop())) == 0,
        "code-blocks did not retry after collecting dead code");

  // The discarded tenured result is still subject to remembered-card scans.
  factor::array* discarded = (factor::array*)vm.data->tenured->first_object();
  check(discarded && discarded->type() == ARRAY_TYPE,
        "missing discarded code-blocks result");
  for (cell i = 0; i < array_capacity(discarded); i++)
    check(discarded->data()[i] == false_object,
          "code-blocks retry left uninitialized pointer slots in tenured space");
  vm.gc(COLLECT_AGING_OP, 0);

  // Verify the tenured code-blocks result array has its write barrier set when
  // code blocks reference young-generation objects.
  vm.gc(COLLECT_FULL_OP, 0);
  const cell live_blocks = vm.nursery.size / (6 * sizeof(cell)) + 2;
  data_root<factor::array> holders(vm.allot_array(live_blocks, false_object), &vm);
  {
    jit_writable_scope writable;
    delete vm.code;
    vm.code = new code_heap(align(live_blocks * 48, deck_size) + deck_size);
    for (cell i = 0; i < live_blocks; i++) {
      code_block* block = vm.code->allocator->allot(48);
      check(block != NULL, "test code heap filled up");
      block->set_type(CODE_BLOCK_UNOPTIMIZED);
      block->owner = block->parameters = block->relocation = false_object;
      memset(block->block_gc_info(), 0, sizeof(gc_info));
      quotation* quot = vm.allot<quotation>(sizeof(quotation));
      quot->array = false_object;
      quot->cached_effect = false_object;
      quot->cache_counter = false_object;
      quot->entry_point = block->entry_point();
      vm.set_array_nth(holders.untagged(), i, tag<quotation>(quot));
    }
    vm.code->initialize_all_blocks_set();
  }
  vm.gc(COLLECT_FULL_OP, 0);

  // Attach a nursery object to the last code block's owner slot.
  data_root<byte_array> young_owner(vm.allot_byte_array(16), &vm);
  young_owner->data<uint8_t>()[0] = 0x5a;
  check(vm.nursery.contains_p(young_owner.untagged()),
        "expected young_owner to reside in nursery");
  code_block* target_block =
      untag<quotation>(holders->data()[live_blocks - 1])->code();
  {
    jit_writable_scope writable;
    target_block->owner = young_owner.value();
    vm.code->write_barrier(target_block);
  }

  vm.primitive_code_blocks();
  data_root<factor::array> snapshot(untag<factor::array>(vm.ctx->pop()), &vm);
  check(vm.data->tenured->contains_p(snapshot.untagged()),
        "expected large code-blocks snapshot in tenured space");
  cell old_young_addr = young_owner.value();
  vm.gc(COLLECT_NURSERY_OP, 0);
  check(young_owner.value() != old_young_addr,
        "nursery GC did not move young_owner");

  bool found = false;
  for (cell i = 0; i < live_blocks; i++) {
    cell slot = snapshot->data()[i * 6];
    if (slot != false_object) {
      check(slot == young_owner.value(),
            "code-blocks tenured array missed write barrier on young owner");
      check(untag<byte_array>(slot)->data<uint8_t>()[0] == 0x5a,
            "code-blocks young owner payload corrupted after nursery GC");
      found = true;
    }
  }
  check(found, "did not find young owner in code-blocks snapshot");
}

static void test_gc_worker_pool_safety() {
  gc_worker_pool& pool = gc_worker_pool::instance();
  {
    auto lock1 = pool.try_acquire();
    check(lock1.owns_lock(), "first try_acquire on gc_worker_pool failed");
    std::atomic<bool> second_acquired(true);
    std::thread other([&]() {
      auto lock2 = pool.try_acquire();
      second_acquired.store(lock2.owns_lock(), std::memory_order_relaxed);
    });
    other.join();
    check(!second_acquired.load(),
          "gc_worker_pool allowed concurrent acquisition across threads");
  }
#ifndef WINDOWS
  // After fork(), the child must safely decline parallel pool use and exit
  // cleanly without hanging or calling std::terminate() in ~gc_worker_pool().
  pid_t pid = fork();
  check(pid >= 0, "fork failed");
  if (pid == 0) {
    auto lock = pool.try_acquire();
    if (lock.owns_lock())
      _exit(2);
    ::exit(0);
  }
  int status = 0;
  check(waitpid(pid, &status, 0) == pid, "waitpid failed");
  check(WIFEXITED(status) && WEXITSTATUS(status) == 0,
        "gc_worker_pool failed or terminated in forked child");
#endif
}

static void test_code_heap_executable_mode_init() {
  jit_executable_scope exec;
  code_heap heap(deck_size);
  check(heap.allocator->free_space == heap.allocator->size,
        "code_heap allocator failed to initialize from executable W^X mode");
}

static void test_card_scan_after_dead_tenured_prefix() {
  test_vm vm;
  tenured_bytes(vm);
  data_root<factor::array> survivor(vm.allot_array(1, false_object), &vm);
  vm.gc(COLLECT_FULL_OP, 0);
  tenured_space* tenured = vm.data->tenured;
  check(tenured->contains_p(survivor.untagged()),
        "full collection did not promote the survivor");
  cell card = ((cell)survivor.untagged() - tenured->start) / card_size;
  check(card > 0, "survivor was not placed after the dead prefix");
  check(tenured->starts.find_object_containing_card(card) == tenured->start,
        "object start lookup walked below the first tenured card");

  data_root<byte_array> young(vm.allot_byte_array(16), &vm);
  young->data<uint8_t>()[0] = 42;
  vm.set_array_nth(survivor.untagged(), 0, young.value());
  vm.gc(COLLECT_NURSERY_OP, 0);
  byte_array* referent = untag<byte_array>(survivor->data()[0]);
  check(referent == young.untagged() && referent->data<uint8_t>()[0] == 42,
        "card scan lost the survivor's young referent");
}

#ifdef __APPLE__
static void test_nano_count_timebase() {
  uint64_t before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  uint64_t nanos = nano_count();
  uint64_t after = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  check(nanos + 1000 >= before && nanos <= after + 1000,
        "nano_count does not follow the Mach timebase");
}
#endif

#if defined(FACTOR_AMD64) && !defined(WINDOWS)
static void test_safepoint_page_reach() {
  code_heap code((cell)1 << 31);
  for (cell addr : {code.allocator->start, code.seg->end}) {
    fixnum displacement = (fixnum)code.safepoint_page - (fixnum)addr;
    check(displacement == (int32_t)displacement,
          "safepoint page is out of RIP-relative reach of the code heap");
  }
}
#endif

#ifndef WINDOWS
static FILE* code_heap_image(cell size) {
  FILE* file = tmpfile();
  check(file != NULL, "tmpfile failed");
  std::vector<cell> image(size / sizeof(cell));
  ((free_heap_block*)image.data())->make_free(size);
  check(fwrite(image.data(), 1, size, file) == size, "image write failed");
  rewind(file);
  return file;
}

static void test_image_code_heap_capacity() {
  jit_writable_scope writable;
  vm_parameters p;
  p.code_size = 4 * (cell)getpagesize();
  cell capacity = code_heap(p.code_size).allocator->size;
  image_header h = {};

  h.code_size = h.compressed_code_size = capacity;
  FILE* file = code_heap_image(h.code_size);
  {
    test_vm vm;
    delete vm.code;
    vm.load_code_heap(file, &h, &p);
    check(vm.code->allocator->occupied_space() == capacity,
          "image did not fill the code heap");
  }
  fclose(file);

  h.code_size = h.compressed_code_size = capacity + data_alignment;
  file = code_heap_image(h.code_size);
  FILE* log = tmpfile();
  check(log != NULL, "tmpfile failed");
  pid_t pid = fork();
  check(pid >= 0, "fork failed");
  if (pid == 0) {
    dup2(fileno(log), STDERR_FILENO);
    init_mvm();
    test_vm vm;
    delete vm.code;
    vm.load_code_heap(file, &h, &p);
    _exit(0);
  }
  int status;
  check(waitpid(pid, &status, 0) == pid, "waitpid failed");
  char line[128];
  rewind(log);
  check(fgets(line, sizeof(line), log) &&
            strstr(line, "Code heap too small to fit image"),
        "code heap image larger than the allocator was not rejected");
  fclose(log);
  fclose(file);

  // Unaligned code_size must be rejected before initial_free_list().
  h.code_size = h.compressed_code_size = data_alignment / 2;
  file = tmpfile();
  check(file != NULL, "tmpfile failed");
  log = tmpfile();
  check(log != NULL, "tmpfile failed");
  pid = fork();
  check(pid >= 0, "fork failed");
  if (pid == 0) {
    dup2(fileno(log), STDERR_FILENO);
    init_mvm();
    test_vm vm;
    delete vm.code;
    vm.load_code_heap(file, &h, &p);
    _exit(0);
  }
  check(waitpid(pid, &status, 0) == pid, "waitpid failed");
  rewind(log);
  check(fgets(line, sizeof(line), log) &&
            strstr(line, "unaligned code heap size"),
        "unaligned code heap size was not rejected");
  fclose(log);
  fclose(file);
}
#endif

static void test_thread_vm_registry() {
  init_mvm();
  const size_t count = 16;
  std::atomic<bool> start(false);
  std::vector<factor_vm*> vms(count);
  std::vector<std::thread> threads;
  for (size_t i = 0; i < count; i++)
    threads.emplace_back([&, i]() {
      while (!start) {}
      vms[i] = new_factor_vm();
    });
  start = true;
  for (std::thread& thread : threads)
    thread.join();
  check(thread_vms.size() == count, "concurrent VM registration lost an entry");
  for (factor_vm* vm : vms) {
    std::fill(vm->special_objects, vm->special_objects + special_object_count,
              false_object);
    delete vm;
  }
  check(thread_vms.empty(), "deleted VMs are still registered to their threads");
}

#ifdef WINDOWS
static void test_windows_exceptions_the_handler_cannot_resume() {
  test_vm vm;
  init_mvm();
  register_vm_with_thread(&vm);
  for (DWORD flags : {(DWORD)EXCEPTION_NONCONTINUABLE, (DWORD)EXCEPTION_UNWINDING,
                      (DWORD)EXCEPTION_EXIT_UNWIND}) {
    EXCEPTION_RECORD record = {};
    record.ExceptionCode = 0xe06d7363;
    record.ExceptionFlags = flags;
    CONTEXT context = {};
    check(exception_handler(&record, NULL, &context, NULL) ==
              ExceptionContinueSearch,
          "Windows handler redirected an exception it cannot resume");
  }
  register_vm_with_thread(NULL);
}
#endif

static void test_stack_frame_size_header() {
  code_block block;
  for (cell frame_size : {(cell)0xFF0, (cell)0x1000, (cell)0x1010,
                          stack_frame_size_max}) {
    if (frame_size > stack_frame_size_max)
      continue;
    block.header = code_block_size_max;
    block.set_stack_frame_size(frame_size);
    check(block.stack_frame_size() == frame_size,
          "code block header truncated the stack frame size");
    check(block.size() == code_block_size_max,
          "stack frame size clobbered the code block size");
  }
}

static void test_arm64_relocations() {
  struct {
    code_block block;
    uint32_t instruction;
  } buffer;
  buffer.instruction = 0xf100001f; // CMP X0, #0
  instruction_operand op(
      relocation_entry(RT_UNTAGGED, RC_ABSOLUTE_ARM_CMP, 4), &buffer.block, 0);
  for (fixnum value : {0, 2047, 2048, 4095}) {
    op.store_value(value);
    check(op.load_value(op.pointer) == value,
          "ARM64 CMP immediate was sign-extended");
  }
  buffer.instruction = 0xf8400000; // LDUR X0, [X0]
  op.rel = relocation_entry(RT_UNTAGGED, RC_ABSOLUTE_ARM_LDUR, 4);
  for (fixnum value : {-256, -1, 0, 255}) {
    op.store_value(value);
    check(op.load_value(op.pointer) == value,
          "ARM64 LDUR immediate lost its sign");
  }
  buffer.instruction = 0x54000000; // B.EQ
  op.rel = relocation_entry(RT_HERE, RC_RELATIVE_ARM_B_COND_LDR, 4);
  for (fixnum offset : {-0x100000, -4, 0, 0xffffc}) {
    cell target = op.pointer - 4 + offset;
    op.store_value(target);
    check((cell)op.load_value(op.pointer) == target,
          "ARM64 conditional branch boundary did not round trip");
  }
}

#if defined(FACTOR_RISCV32)
static void test_riscv32_cell_relocation() {
  struct {
    code_block block;
    uint32_t code[2];
    uint32_t guard[6];
  } buffer = {};
  buffer.code[0] = 0x537;
  buffer.code[1] = 0x50513;
  std::fill(buffer.guard, buffer.guard + 6, 0xdeadbeef);
  instruction_operand op(
      relocation_entry(RT_UNTAGGED, RC_ABSOLUTE_RISCV_LI, 8), &buffer.block, 0);
  for (cell value : {cell(0), cell(2048), cell(0x7ffff800),
                    cell(0x80000000), cell(0xffffffff)}) {
    op.store_value(fixnum(value));
    check(cell(op.load_value(0)) == value,
          "RV32 literal relocation did not round trip a cell");
    for (uint32_t guard : buffer.guard)
      check(guard == 0xdeadbeef, "RV32 literal relocation overwrote its 8-byte stub");
  }
  op.rel = relocation_entry(RT_HERE, RC_RELATIVE_RISCV, 8);
  buffer.code[0] = 0x297;
  buffer.code[1] = 0x280e7;
  for (cell offset : {cell(0), cell(-4), cell(2048), cell(0x7ffff800),
                     cell(0x80000000), cell(0xffffffff)}) {
    cell target = buffer.block.entry_point() + offset;
    op.store_value(fixnum(target));
    check(cell(op.load_value(op.pointer)) == target,
          "RV32 AUIPC relocation did not wrap its 32-bit displacement");
  }
}
#endif

static void test_full_gc_code_root_alignment() {
  test_vm vm;
  code_block* dead_block = NULL;
  code_block* live_block = NULL;
  {
    jit_writable_scope writable;
    // Allocate a 1040-byte (65 * 16) large dead block so the next large block
    // sits immediately after it at an odd 16-byte line ((addr & 0x10) != 0).
    dead_block = vm.code->allocator->allot(1040);
    check(dead_block != NULL, "dead test code block allocation failed");
    dead_block->set_type(CODE_BLOCK_UNOPTIMIZED);
    dead_block->owner = dead_block->parameters = dead_block->relocation =
        false_object;
    memset(dead_block->block_gc_info(), 0, sizeof(gc_info));

    live_block = vm.code->allocator->allot(1024);
    check(live_block != NULL, "live test code block allocation failed");
    live_block->set_type(CODE_BLOCK_UNOPTIMIZED);
    live_block->owner = live_block->parameters = live_block->relocation =
        false_object;
    memset(live_block->block_gc_info(), 0, sizeof(gc_info));
    vm.code->initialize_all_blocks_set();
  }
  check(((cell)live_block & data_alignment) != 0,
        "expected live_block on an odd 16-byte mark line");

  // Keep live_block alive via a rooted quotation; dead_block is unreachable.
  data_root<quotation> quot(vm.allot<quotation>(sizeof(quotation)), &vm);
  quot->array = false_object;
  quot->cached_effect = false_object;
  quot->cache_counter = false_object;
  quot->entry_point = live_block->entry_point();

  // Root the live code block's address (as inline_cache_miss / jit do).
  code_root live_root((cell)live_block, &vm);
  vm.gc(COLLECT_FULL_OP, 0);
  check(live_root.valid,
        "full GC falsely invalidated a live code_root on an odd 16-byte line");
}

static void test_vm_abi_prefix_offsets() {
  test_vm vm;
  const char* base = reinterpret_cast<const char*>(&vm);
  check(reinterpret_cast<const char*>(&vm.ctx) - base == 0 * sizeof(cell),
        "vm.ctx offset mismatch");
  check(reinterpret_cast<const char*>(&vm.spare_ctx) - base == 1 * sizeof(cell),
        "vm.spare_ctx offset mismatch");
  check(reinterpret_cast<const char*>(&vm.nursery.here) - base == 2 * sizeof(cell),
        "vm.nursery.here offset mismatch");
  check(reinterpret_cast<const char*>(&vm.nursery.end) - base == 4 * sizeof(cell),
        "vm.nursery.end offset mismatch");
  check(reinterpret_cast<const char*>(&vm.cards_offset) - base == 6 * sizeof(cell),
        "vm.cards_offset offset mismatch");
  check(reinterpret_cast<const char*>(&vm.decks_offset) - base == 7 * sizeof(cell),
        "vm.decks_offset offset mismatch");
  check(reinterpret_cast<const char*>(&vm.signal_handler_addr) - base == 8 * sizeof(cell),
        "vm.signal_handler_addr offset mismatch");
  check(reinterpret_cast<const char*>(&vm.faulting_p) - base == 9 * sizeof(cell),
        "vm.faulting_p offset mismatch");
  check(sizeof(vm.faulting_p) == sizeof(cell),
        "vm.faulting_p must be cell-sized");
  check(reinterpret_cast<const char*>(&vm.special_objects) - base == 10 * sizeof(cell),
        "vm.special_objects offset mismatch");

  // Also verify derived heap-object field offsets shared with JIT/compiler.
  boxed_float bf;
  check(reinterpret_cast<const char*>(&bf.n) - reinterpret_cast<const char*>(&bf) == 8,
        "boxed_float.n offset mismatch");
  word w;
  check(reinterpret_cast<const char*>(&w.entry_point) - reinterpret_cast<const char*>(&w) ==
            9 * sizeof(cell),
        "word.entry_point offset mismatch");
  quotation q;
  check(reinterpret_cast<const char*>(&q.entry_point) - reinterpret_cast<const char*>(&q) ==
            4 * sizeof(cell),
        "quotation.entry_point offset mismatch");
  alien al;
  check(reinterpret_cast<const char*>(&al.address) - reinterpret_cast<const char*>(&al) ==
            4 * sizeof(cell),
        "alien.address offset mismatch");
  callstack cs;
  check(reinterpret_cast<const char*>(&cs.length) - reinterpret_cast<const char*>(&cs) ==
            sizeof(cell),
        "callstack.length offset mismatch");
  factor::tuple tup;
  check(reinterpret_cast<const char*>(&tup.layout) - reinterpret_cast<const char*>(&tup) ==
            sizeof(cell),
        "tuple.layout offset mismatch");
}

static void test_check_datastack_underflow() {
  test_vm vm;
  vm.special_objects[OBJ_CANONICAL_TRUE] = tag_fixnum(1);
  data_root<factor::array> saved(vm.allot_array(0, false_object), &vm);
  // Temporarily unlock datastack guard page so we can place an underflowed
  // stack pointer 1 cell below empty (height == -1 after popping 3 args).
  vm.ctx->datastack_seg->set_border_locked(false);
  vm.ctx->datastack = vm.ctx->datastack_seg->start - 2 * sizeof(cell);
  vm.ctx->push(saved.value());
  vm.ctx->push(tag_fixnum(0)); // in
  // Previously unsigned division wrapped -sizeof(cell)/sizeof(cell) to a huge
  // positive fixnum; passing that wrapped value as `out` falsely succeeded!
  fixnum wrapped = (fixnum)((cell)(-(fixnum)sizeof(cell)) / sizeof(cell));
  vm.ctx->push(tag_fixnum(wrapped)); // out
  vm.primitive_check_datastack();
  check(vm.ctx->pop() == false_object,
        "primitive_check_datastack accepted an underflowed datastack");
  vm.ctx->reset_datastack();
  vm.ctx->datastack_seg->set_border_locked(true);
}

static void test_bignum_ops() {
  test_vm vm;
  vm.special_objects[OBJ_BIGNUM_ZERO] = tag<bignum>(vm.allot_bignum(0, 0));
  bignum* pos_one = vm.allot_bignum(1, 0);
  BIGNUM_REF(pos_one, 0) = 1;
  vm.special_objects[OBJ_BIGNUM_POS_ONE] = tag<bignum>(pos_one);
  bignum* neg_one = vm.allot_bignum(1, 1);
  BIGNUM_REF(neg_one, 0) = 1;
  vm.special_objects[OBJ_BIGNUM_NEG_ONE] = tag<bignum>(neg_one);

  // Verify negative bignum_logbitp matches two's-complement ~bignum_unsigned_logbitp(~x).
  // Test powers of 2 (trailing zero limbs), power-of-2 +/- 1, and random multi-limb values.
  for (fixnum shift : {0, 1, 61, 62, 63, 124, 125}) {
    data_root<bignum> base(
        vm.bignum_arithmetic_shift(untag<bignum>(vm.special_objects[OBJ_BIGNUM_POS_ONE]),
                                   shift),
        &vm);
    for (fixnum delta : {-1, 0, 1, 3}) {
      data_root<bignum> d(vm.fixnum_to_bignum(delta), &vm);
      data_root<bignum> mag(vm.bignum_add(base.untagged(), d.untagged()), &vm);
      if (BIGNUM_ZERO_P(mag) || BIGNUM_NEGATIVE_P(mag))
        continue;
      data_root<bignum> neg_val(vm.bignum_new_sign(mag.untagged(), 1), &vm);
      data_root<bignum> inv(vm.bignum_bitwise_not(neg_val.untagged()), &vm);
      for (fixnum b : {fixnum(-64), fixnum(-1)}) {
        check(vm.bignum_logbitp(b, neg_val.untagged()) == 1,
              "negative bignum_logbitp with negative shift mismatch");
      }
      for (fixnum b = 0; b <= shift + 70; b += (b < 130 ? 1 : 17)) {
        int got = vm.bignum_logbitp(b, neg_val.untagged());
        int expected = !vm.bignum_unsigned_logbitp(b, inv.untagged());
        check(got == expected, "negative bignum_logbitp mismatch");
      }
      // Also verify 1-pass negative right-shift against ~((~x) >> s).
      for (fixnum s : {1, 2, 17, 61, 62, 63, 124, 200}) {
        data_root<bignum> got_sh(
            vm.bignum_arithmetic_shift(neg_val.untagged(), -s), &vm);
        data_root<bignum> ref_sh(
            vm.bignum_bitwise_not(
                vm.bignum_magnitude_ash(inv.untagged(), -s)),
            &vm);
        check(vm.bignum_equal_p(got_sh.untagged(), ref_sh.untagged()),
              "negative bignum_arithmetic_shift mismatch");
      }
    }
  }

  // Verify Karatsuba multiply & 3-square Karatsuba square against identity (a+b)^2 = a^2 + 2ab + b^2
  // across lengths > KARATSUBA_THRESHOLD (32 digits), both balanced and unbalanced.
  data_root<bignum> a(vm.allot_bignum(80, 0), &vm);
  data_root<bignum> b(vm.allot_bignum(75, 0), &vm);
  for (fixnum i = 0; i < 80; i++)
    BIGNUM_REF(a.untagged(), i) = ((i * 2654435761LL + 1234567LL) & BIGNUM_DIGIT_MASK);
  for (fixnum i = 0; i < 75; i++)
    BIGNUM_REF(b.untagged(), i) = ((i * 11400714819323198485ULL + 7) & BIGNUM_DIGIT_MASK);

  data_root<bignum> sum(vm.bignum_add(a.untagged(), b.untagged()), &vm);
  data_root<bignum> lhs(vm.bignum_square(sum.untagged()), &vm);
  data_root<bignum> a2(vm.bignum_square(a.untagged()), &vm);
  data_root<bignum> b2(vm.bignum_square(b.untagged()), &vm);
  data_root<bignum> ab(vm.bignum_multiply(a.untagged(), b.untagged()), &vm);
  data_root<bignum> two_ab(vm.bignum_arithmetic_shift(ab.untagged(), 1), &vm);
  data_root<bignum> rhs(vm.bignum_add(vm.bignum_add(a2.untagged(), b2.untagged()),
                                      two_ab.untagged()),
                        &vm);
  check(vm.bignum_equal_p(lhs.untagged(), rhs.untagged()),
        "Karatsuba multiply/square identity (a+b)^2 = a^2 + 2ab + b^2 failed");

  // Also test unbalanced multiply (160 digits * 40 digits) via (x1 + x2)*y = x1*y + x2*y
  data_root<bignum> big(vm.allot_bignum(160, 0), &vm);
  data_root<bignum> med(vm.allot_bignum(40, 0), &vm);
  for (fixnum i = 0; i < 160; i++)
    BIGNUM_REF(big.untagged(), i) = ((i * 6364136223846793005ULL + 1) & BIGNUM_DIGIT_MASK);
  for (fixnum i = 0; i < 40; i++)
    BIGNUM_REF(med.untagged(), i) = ((i * 1442695040888963407ULL + 3) & BIGNUM_DIGIT_MASK);
  data_root<bignum> p1(vm.bignum_multiply(big.untagged(), med.untagged()), &vm);
  data_root<bignum> p2(vm.bignum_multiply(med.untagged(), big.untagged()), &vm);
  check(vm.bignum_equal_p(p1.untagged(), p2.untagged()),
        "Karatsuba unbalanced multiply commutativity failed");

  // Verify bitwise AND across pos/pos, pos/neg, neg/neg with large & small operands
  data_root<bignum> mask(vm.fixnum_to_bignum(0xff), &vm);
  data_root<bignum> neg_big(vm.bignum_new_sign(big.untagged(), 1), &vm);
  data_root<bignum> neg_med(vm.bignum_new_sign(med.untagged(), 1), &vm);
  data_root<bignum> and_pp(vm.bignum_bitwise_and(big.untagged(), mask.untagged()), &vm);
  check(BIGNUM_LENGTH(and_pp) <= 1 &&
            (BIGNUM_LENGTH(and_pp) == 0 ? 0 : BIGNUM_REF(and_pp, 0)) ==
                (BIGNUM_REF(big, 0) & 0xff),
        "pos-pos bignum_bitwise_and mismatch");
  data_root<bignum> and_pn(vm.bignum_bitwise_and(mask.untagged(), neg_big.untagged()), &vm);
  check(BIGNUM_LENGTH(and_pn) <= 1, "pos-neg bignum_bitwise_and length mismatch");
  // neg-neg: (-a) & (-b) == ~((~(-a)) | (~(-b)))
  data_root<bignum> and_nn(vm.bignum_bitwise_and(neg_big.untagged(), neg_med.untagged()), &vm);
  data_root<bignum> ref_nn(
      vm.bignum_bitwise_not(vm.bignum_bitwise_ior(
          vm.bignum_bitwise_not(neg_big.untagged()),
          vm.bignum_bitwise_not(neg_med.untagged()))),
      &vm);
  check(vm.bignum_equal_p(and_nn.untagged(), ref_nn.untagged()),
        "neg-neg bignum_bitwise_and mismatch");

  // Division identity checks: single-digit (boundary & medium) and multi-digit
  bignum_digit_type single_divs[] = {
      1, 2, 3, (bignum_digit_type)1 << 31, ((bignum_digit_type)1 << 55) + 1234567,
      BIGNUM_RADIX / 2, BIGNUM_RADIX - 1};
  for (bignum_digit_type dv : single_divs) {
    data_root<bignum> d(vm.cell_to_bignum((cell)dv), &vm);
    bignum *q_raw = NULL, *r_raw = NULL;
    vm.bignum_divide(big.untagged(), d.untagged(), &q_raw, &r_raw);
    data_root<bignum> q(q_raw, &vm);
    data_root<bignum> r(r_raw, &vm);
    check(vm.bignum_compare(r.untagged(), d.untagged()) == BIGNUM_COMPARISON_LESS,
          "single-digit division remainder >= divisor");
    data_root<bignum> prod(vm.bignum_multiply(q.untagged(), d.untagged()), &vm);
    data_root<bignum> recon(vm.bignum_add(prod.untagged(), r.untagged()), &vm);
    check(vm.bignum_equal_p(big.untagged(), recon.untagged()),
          "single-digit division q*d+r != n");
  }
  {
    bignum *q_raw = NULL, *r_raw = NULL;
    vm.bignum_divide(big.untagged(), med.untagged(), &q_raw, &r_raw);
    data_root<bignum> q(q_raw, &vm);
    data_root<bignum> r(r_raw, &vm);
    check(vm.bignum_compare(r.untagged(), med.untagged()) == BIGNUM_COMPARISON_LESS,
          "multi-digit division remainder >= divisor");
    data_root<bignum> prod(vm.bignum_multiply(q.untagged(), med.untagged()), &vm);
    data_root<bignum> recon(vm.bignum_add(prod.untagged(), r.untagged()), &vm);
    check(vm.bignum_equal_p(big.untagged(), recon.untagged()),
          "multi-digit division q*d+r != n");
  }

  // gcd_cell edge cases and bignum_gcd algebraic identities
  check(gcd_cell(0, 0) == 0, "gcd_cell(0, 0) != 0");
  check(gcd_cell(0, 42) == 42, "gcd_cell(0, 42) != 42");
  check(gcd_cell(42, 0) == 42, "gcd_cell(42, 0) != 42");
  check(gcd_cell(1, 999999937ULL) == 1, "gcd_cell(1, p) != 1");
  check(gcd_cell(48, 18) == 6, "gcd_cell(48, 18) != 6");
  check(gcd_cell(1073741824ULL, 536870912ULL) == 536870912ULL,
        "gcd_cell powers of 2 mismatch");
  check(gcd_cell(123456789012345ULL * 3, 123456789012345ULL * 5) ==
            123456789012345ULL,
        "gcd_cell large 64-bit mismatch");

  {
    data_root<bignum> g(vm.bignum_gcd(big.untagged(), med.untagged()), &vm);
    data_root<bignum> scale(vm.allot_bignum(20, 0), &vm);
    for (fixnum i = 0; i < 20; i++)
      BIGNUM_REF(scale.untagged(), i) =
          ((i * 2862933555777941757ULL + 17) & BIGNUM_DIGIT_MASK);
    data_root<bignum> s_big(vm.bignum_multiply(big.untagged(), scale.untagged()), &vm);
    data_root<bignum> s_med(vm.bignum_multiply(med.untagged(), scale.untagged()), &vm);
    data_root<bignum> sg(vm.bignum_gcd(s_big.untagged(), s_med.untagged()), &vm);
    data_root<bignum> expected(vm.bignum_multiply(g.untagged(), scale.untagged()), &vm);
    check(vm.bignum_equal_p(sg.untagged(), expected.untagged()),
          "bignum_gcd(k*a, k*b) != k*gcd(a, b)");

    // Consecutive large Fibonacci numbers exercise q_c == 1 heavily and have gcd == 1.
    data_root<bignum> f0(vm.fixnum_to_bignum(1), &vm);
    data_root<bignum> f1(vm.fixnum_to_bignum(1), &vm);
    for (int i = 0; i < 400; i++) {
      data_root<bignum> f2(vm.bignum_add(f0.untagged(), f1.untagged()), &vm);
      f0.set_value(f1.value());
      f1.set_value(f2.value());
    }
    data_root<bignum> fg(vm.bignum_gcd(f1.untagged(), f0.untagged()), &vm);
    check(vm.bignum_equal_p(fg.untagged(),
                            untag<bignum>(vm.special_objects[OBJ_BIGNUM_POS_ONE])),
          "bignum_gcd(F_401, F_400) != 1");
  }
}

static void test_parallel_full_gc_mark() {
  test_vm vm(20 * 1024 * 1024);
  // Build a > 5 MB tenured object graph (exceeding the 4 MB parallel mark
  // threshold) mixing live arrays, byte arrays, and unreachable garbage, plus
  // live nursery roots pointing into tenured space.
  const cell num_live_groups = 128;
  const cell num_dead_groups = 64;
  data_root<factor::array> root_arr(vm.allot_array(num_live_groups, false_object), &vm);

  for (cell i = 0; i < num_live_groups; i++) {
    data_root<factor::array> node(vm.allot_array(4, false_object), &vm);
    data_root<byte_array> payload(vm.allot_byte_array(32768), &vm);
    payload->data<uint8_t>()[0] = (uint8_t)(i & 0xff);
    payload->data<uint8_t>()[32767] = (uint8_t)((i * 7 + 3) & 0xff);
    vm.set_array_nth(node.untagged(), 0, tag_fixnum(i));
    vm.set_array_nth(node.untagged(), 1, payload.value());
    vm.set_array_nth(node.untagged(), 2, tag_fixnum(i * 13 + 5));
    vm.set_array_nth(root_arr.untagged(), i, node.value());
  }
  data_root<factor::array> dead_arr(vm.allot_array(num_dead_groups, false_object), &vm);
  for (cell i = 0; i < num_dead_groups; i++) {
    byte_array* garbage = vm.allot_byte_array(32768);
    garbage->data<uint8_t>()[0] = 0xaa;
    vm.set_array_nth(dead_arr.untagged(), i, tag<byte_array>(garbage));
  }

  // Push everything to tenured first, then drop dead_arr so those tenured
  // byte arrays become unreachable garbage, and add fresh nursery links.
  vm.gc(COLLECT_TO_TENURED_OP, 0);
  dead_arr.set_value(false_object);
  check(vm.data->tenured->occupied_space() >= 4 * 1024 * 1024,
        "expected >= 4 MB tenured occupancy for parallel mark test");

  data_root<factor::array> nursery_arr(vm.allot_array(4, false_object), &vm);
  vm.set_array_nth(nursery_arr.untagged(), 0,
                   array_nth(root_arr.untagged(), 0));
  vm.set_array_nth(nursery_arr.untagged(), 1,
                   array_nth(root_arr.untagged(), num_live_groups - 1));

  cell before_occ = vm.data->tenured->occupied_space();
  vm.gc(COLLECT_FULL_OP, 0);
  cell after_occ = vm.data->tenured->occupied_space();
  check(after_occ < before_occ,
        "parallel full GC did not reclaim unreachable tenured garbage");

  for (cell i = 0; i < num_live_groups; i++) {
    factor::array* node = untag<factor::array>(array_nth(root_arr.untagged(), i));
    check(untag_fixnum(array_nth(node, 0)) == (fixnum)i,
          "parallel full GC corrupted live array tag slot");
    check(untag_fixnum(array_nth(node, 2)) == (fixnum)(i * 13 + 5),
          "parallel full GC corrupted live array value slot");
    byte_array* payload = untag<byte_array>(array_nth(node, 1));
    check(payload->data<uint8_t>()[0] == (uint8_t)(i & 0xff) &&
              payload->data<uint8_t>()[32767] == (uint8_t)((i * 7 + 3) & 0xff),
          "parallel full GC corrupted live byte_array payload");
  }
  check(array_nth(nursery_arr.untagged(), 0) == array_nth(root_arr.untagged(), 0),
        "parallel full GC lost nursery-to-tenured reference");

  // Also verify compacting GC using parallel mark + fused compaction pass.
  vm.gc(COLLECT_COMPACT_OP, 0);
  for (cell i = 0; i < num_live_groups; i++) {
    factor::array* node = untag<factor::array>(array_nth(root_arr.untagged(), i));
    byte_array* payload = untag<byte_array>(array_nth(node, 1));
    check(payload->data<uint8_t>()[0] == (uint8_t)(i & 0xff) &&
              payload->data<uint8_t>()[32767] == (uint8_t)((i * 7 + 3) & 0xff),
          "compacting GC after parallel mark corrupted live payload");
  }
}

static void test_reverse_call_site_index() {
  test_vm vm;

  auto make_dummy_word = [&]() -> word* {
    word* w = vm.allot<word>(sizeof(word));
    w->hashcode = tag_fixnum(1);
    w->name = false_object;
    w->vocabulary = false_object;
    w->def = false_object;
    w->props = false_object;
    w->pic_def = false_object;
    w->pic_tail_def = false_object;
    w->subprimitive = false_object;
    w->entry_point = 0;
    return w;
  };

  auto alloc_block = [&](cell owner, byte_array* reloc) -> code_block* {
    jit_writable_scope writable;
    code_block* cb = vm.code->allocator->allot(128);
    check(cb != NULL, "test code block allocation failed");
    cb->set_type(CODE_BLOCK_OPTIMIZED);
    cb->owner = owner;
    cb->parameters = false_object;
    cb->relocation = reloc ? tag<byte_array>(reloc) : false_object;
    memset(cb + 1, 0, cb->size() - sizeof(code_block));
    vm.code->add_block_start((cell)cb);
    return cb;
  };

  data_root<word> w1(make_dummy_word(), &vm);
  data_root<word> w2(make_dummy_word(), &vm);
  data_root<word> caller_word(make_dummy_word(), &vm);

  code_block* cb1_v1 = alloc_block(w1.value(), NULL);
  code_block* cb2_v1 = alloc_block(w2.value(), NULL);
  w1->entry_point = cb1_v1->entry_point();
  w2->entry_point = cb2_v1->entry_point();

  // Build a caller block with an RC_ABSOLUTE_CELL RT_ENTRY_POINT pointing to cb1_v1.
  // Relocation offsets point to the end of the operand, so offset == sizeof(cell).
  data_root<byte_array> reloc(
      vm.allot_uninitialized_array<byte_array>(sizeof(relocation_entry)), &vm);
  relocation_entry entry(RT_ENTRY_POINT, RC_ABSOLUTE_CELL, sizeof(cell));
  memcpy(reloc->data<uint8_t>(), &entry, sizeof(relocation_entry));

  code_block* caller_cb = alloc_block(caller_word.value(), reloc.untagged());
  caller_word->entry_point = caller_cb->entry_point();
  {
    jit_writable_scope writable;
    instruction_operand op(entry, caller_cb, 0);
    op.store_value(cb1_v1->entry_point());
  }

  // First selective update builds the reverse call graph.
  check(!vm.code->call_graph_valid, "call_graph_valid should start false");
  redefined_word_set rset1;
  rset1.words.push_back(w2.value());
  rset1.finalize();
  vm.update_code_heap_words(false, &rset1, NULL);
  check(vm.code->call_graph_valid,
        "first selective update_code_heap_words did not build call graph");

  // Now redefine w1 to cb1_v2 and run indexed update_code_heap_words.
  code_block* cb1_v2 = alloc_block(w1.value(), NULL);
  std::vector<code_block*> old_targets = { cb1_v1 };
  w1->entry_point = cb1_v2->entry_point();
  redefined_word_set rset2;
  rset2.words.push_back(w1.value());
  rset2.finalize();
  vm.update_code_heap_words(false, &rset2, &old_targets);

  {
    instruction_operand op(entry, caller_cb, 0);
    check((cell)op.load_value(op.pointer) == cb1_v2->entry_point(),
          "indexed update_code_heap_words did not patch caller to cb1_v2");
  }

  // Redefine w1 a second time to verify the newly recorded edge cb1_v2 -> caller_cb works.
  code_block* cb1_v3 = alloc_block(w1.value(), NULL);
  old_targets = { cb1_v2 };
  w1->entry_point = cb1_v3->entry_point();
  vm.update_code_heap_words(false, &rset2, &old_targets);
  {
    instruction_operand op(entry, caller_cb, 0);
    check((cell)op.load_value(op.pointer) == cb1_v3->entry_point(),
          "second indexed update_code_heap_words did not patch caller to cb1_v3");
  }

  // Compaction must invalidate the call graph cleanly.
  vm.gc(COLLECT_COMPACT_OP, 0);
  check(!vm.code->call_graph_valid,
        "compacting GC did not invalidate reverse call graph");
}

int main(int argc, char** argv) {
  if (argc == 1 || strcmp(argv[1], "full-gc-code-root") == 0)
    test_full_gc_code_root_alignment();
  if (argc == 1 || strcmp(argv[1], "abi-prefix") == 0)
    test_vm_abi_prefix_offsets();
  if (argc == 1 || strcmp(argv[1], "check-datastack") == 0)
    test_check_datastack_underflow();
  if (argc == 1 || strcmp(argv[1], "bignum-ops") == 0)
    test_bignum_ops();
  if (argc == 1 || strcmp(argv[1], "parallel-full-gc") == 0)
    test_parallel_full_gc_mark();
  if (argc == 1 || strcmp(argv[1], "reverse-call-graph") == 0)
    test_reverse_call_site_index();
  if (argc == 1 || strcmp(argv[1], "arm64-relocations") == 0)
    test_arm64_relocations();
  if (argc == 1 || strcmp(argv[1], "stack-frame-size") == 0)
    test_stack_frame_size_header();
#if defined(FACTOR_RISCV32)
  if (argc == 1 || strcmp(argv[1], "riscv32-relocations") == 0)
    test_riscv32_cell_relocation();
#endif
  if (argc == 1 || strcmp(argv[1], "alien") == 0)
    test_compact_alien();
  if (argc == 1 || strcmp(argv[1], "become") == 0)
    test_become_alien();
  if (argc == 1 || strcmp(argv[1], "derived") == 0) {
    test_derived_roots(0);
    test_derived_roots(1);
    test_derived_roots(2);
  }
  if (argc == 1 || strcmp(argv[1], "tuple") == 0) {
    test_tuple_bounds(0);
    test_tuple_bounds(1);
    test_tuple_bounds(2);
    test_tuple_bounds(3);
  }
  if (argc == 1 || strcmp(argv[1], "events") == 0) {
    test_gc_events();
    test_gc_event_retry_telemetry();
  }
  if (argc == 1 || strcmp(argv[1], "code-blocks") == 0)
    test_code_blocks_retry();
  if (argc == 1 || strcmp(argv[1], "gc-worker-pool") == 0)
    test_gc_worker_pool_safety();
  if (argc == 1 || strcmp(argv[1], "code-heap-wx") == 0)
    test_code_heap_executable_mode_init();
  if (argc == 1 || strcmp(argv[1], "card-scan") == 0)
    test_card_scan_after_dead_tenured_prefix();
  if (argc == 1 || strcmp(argv[1], "thread-vms") == 0)
    test_thread_vm_registry();
#if defined(FACTOR_AMD64) && !defined(WINDOWS)
  if (argc == 1 || strcmp(argv[1], "safepoint-reach") == 0)
    test_safepoint_page_reach();
#endif
#ifndef WINDOWS
  if (argc == 1 || strcmp(argv[1], "image-code-heap") == 0)
    test_image_code_heap_capacity();
  if (argc == 1 || strcmp(argv[1], "image-start-map") == 0)
    test_image_start_map_serialization();
#endif
#ifdef WINDOWS
  if (argc == 1 || strcmp(argv[1], "windows-exceptions") == 0)
    test_windows_exceptions_the_handler_cannot_resume();
#endif
#ifdef __APPLE__
  if (argc == 1 || strcmp(argv[1], "nano-count") == 0)
    test_nano_count_timebase();
#endif
  std::cout << "GC tests passed" << std::endl;
}
