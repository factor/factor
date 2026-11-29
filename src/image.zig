// image.zig - Factor boot image loading and saving
// Image format documentation

const std = @import("std");
const platform = @import("platform.zig");
const builtin = @import("builtin");

const alien_prims = @import("primitives/alien.zig");
const bump_allocator = @import("bump_allocator.zig");
const c_api = @import("c_api.zig");
const code_blocks_mod = @import("code_blocks.zig");
const data_heap = @import("data_heap.zig");
const free_list = @import("free_list.zig");
const gc_mod = @import("gc.zig");
const icache = @import("icache.zig");
const io_mod = @import("io.zig");
const jit_protect = @import("jit_protect.zig");
const layouts = @import("layouts.zig");
const object_start_map = @import("object_start_map.zig");
const objects = @import("objects.zig");
const segments = @import("segments.zig");
const slot_visitor = @import("slot_visitor.zig");
const trampolines = @import("trampolines.zig");
const vm_mod = @import("vm.zig");
const write_barrier = @import("write_barrier.zig");

const Cell = layouts.Cell;
const Io = std.Io;

// Track mapped dummy pages to avoid duplicate mappings
var mapped_pages: std.AutoHashMap(Cell, void) = undefined;
var mapped_pages_initialized: bool = false;

// Workaround for Factor JIT code that reads expired alien.address
// values without checking the expired flag
fn mapDummyMemoryIfNeeded(address: Cell, allocator: std.mem.Allocator) void {
    // Only map addresses in the suspicious range (0x7fc0_0000_0000 - 0x7fd0_0000_0000)
    // These are addresses from previous VM runs that are no longer valid
    if (address < 0x7fc000000000 or address >= 0x7fd000000000) {
        return;
    }

    // Initialize hash map on first use
    if (!mapped_pages_initialized) {
        mapped_pages = std.AutoHashMap(Cell, void).init(allocator);
        mapped_pages_initialized = true;
    }

    // Round down to page boundary (64KB alignment like macOS uses)
    const page_size: Cell = 64 * 1024; // 64KB
    const page_addr = address & ~(page_size - 1);

    if (mapped_pages.contains(page_addr)) {
        return;
    }

    // Try to mmap at this specific address
    const result = platform.mmap(
        @ptrFromInt(page_addr),
        page_size,
        .{ .READ = true, .WRITE = true },
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .FIXED = true },
        -1,
        0,
    );

    if (result != platform.MAP_FAILED) {
        // Workaround tracking: if put fails, worst case is a redundant mmap next call
        mapped_pages.put(page_addr, {}) catch {};
    }
}

// Image format constants
pub const image_magic: Cell = 0x0f0e0d0c;
// Integer arithmetic now normalizes results; old compiled code is incompatible.
pub const image_version: Cell = 5;

// Flag in ImageHeader.reserved_4 (when data_size == 0) indicating that non-base
// aliens are pre-expired and DLL handles hold dll_unopened_sentinel.
// Old v5 VMs ignore reserved_4 and run full fixupHeaps normally.
pub const image_flag_pre_fixed: Cell = 1;

// Preferred high virtual addresses for zero-relocation startup on 64-bit Unix.
// Must match C++ vm/image.hpp so images saved by either VM load with zero
// relocation on both VMs.
pub const preferred_data_heap_base: Cell = if (builtin.os.tag != .windows and @sizeOf(Cell) == 8) 0x60000000000 else 0;
pub const preferred_code_heap_base: Cell = if (builtin.os.tag != .windows and @sizeOf(Cell) == 8) 0x64000000000 else 0;

// Embedded image footer (for executables with appended images)
pub const EmbeddedImageFooter = extern struct {
    magic: Cell,
    image_offset: Cell,
};

/// True if the file at `path` ends with a valid embedded-image footer — i.e.
/// it is a deployed Factor binary with its image appended. Mirrors C++
/// factor_vm::embedded_image_p (vm/image.cpp). Used by main() to prefer a
/// deployed binary's own image when no -i= is given.
pub fn hasEmbeddedImage(path: [*:0]const u8) bool {
    const file = io_mod.safeFopen(path, "rb") catch return false;
    defer io_mod.safeFclose(file) catch {};

    const footer_size = @sizeOf(EmbeddedImageFooter);
    io_mod.safeFseek(file, -@as(i64, @intCast(footer_size)), 2) catch return false;

    var footer_bytes: [footer_size]u8 = undefined;
    const items_read = io_mod.safeFread(@ptrCast(&footer_bytes), 1, footer_size, file) catch return false;
    if (items_read != footer_size) return false;

    const footer: EmbeddedImageFooter = std.mem.bytesToValue(EmbeddedImageFooter, &footer_bytes);
    return footer.magic == image_magic;
}

pub const ImageHeader = extern struct {
    magic: Cell,
    version: Cell,
    // base address of data heap when image was saved
    data_relocation_base: Cell,
    // size of data heap (or version4_escape if 0 for compressed)
    data_size: Cell,
    // base address of code heap when image was saved
    code_relocation_base: Cell,
    // size of code heap
    code_size: Cell,
    // reserved fields (used for compression info in v4)
    reserved_1: Cell, // escaped_data_size if data_size==0
    reserved_2: Cell, // compressed_data_size
    reserved_3: Cell, // compressed_code_size
    reserved_4: Cell,
    // Initial special objects
    special_objects: [objects.special_object_count]Cell,
};

// VM parameters for initialization.
// All *size fields are stored in **bytes** (post unit conversion).
// CLI flags use the same units as the C++ VM (see initFromArgs):
//   stacks/callbacks: kilobytes  →  << 10, page-aligned
//   young/aging/tenured/codeheap: megabytes → << 20
pub const VMParameters = struct {
    embedded_image: bool = false,
    image_path: ?[]const u8 = null,
    executable_path: ?[]const u8 = null,
    // Defaults match C++ vm_parameters after init_factor unit conversion
    // (vm/image.cpp constructor + vm/factor.cpp init_factor shifts).
    datastack_size: Cell = alignPageBytes(32 * @sizeOf(Cell) * 1024), // 256KB
    retainstack_size: Cell = alignPageBytes(32 * @sizeOf(Cell) * 1024), // 256KB
    callstack_size: Cell = alignPageBytes(128 * @sizeOf(Cell) * 1024), // 1MB
    young_size: Cell = 2 * 1024 * 1024, // 2MB  (cell/4 MB on 64-bit)
    aging_size: Cell = 4 * 1024 * 1024, // 4MB  (cell/2 MB on 64-bit)
    tenured_size: Cell = 192 * 1024 * 1024, // 192MB (24*cell MB on 64-bit)
    code_size: Cell = 128 * 1024 * 1024, // 128MB
    fep: bool = false,
    console: bool = true,
    signals: bool = true,
    max_pic_size: Cell = 3,
    callback_size: Cell = alignPageBytes(256 * 1024), // 256KB

    /// Parse C++-compatible heap/runtime flags from argv.
    /// Stops at `--`. Unknown flags (e.g. `-e=`, `-run=`) are left for Factor.
    /// Returns the `-i=` image path if present.
    pub fn initFromArgs(self: *VMParameters, args: []const [:0]const u8) ?[]const u8 {
        var image_path: ?[]const u8 = null;
        // Skip argv[0]
        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            const arg = args[i];
            if (std.mem.eql(u8, arg, "--")) break;

            if (parseUsizeFlag(arg, "-datastack=")) |n| {
                self.datastack_size = alignPageBytes(n << 10);
            } else if (parseUsizeFlag(arg, "-retainstack=")) |n| {
                self.retainstack_size = alignPageBytes(n << 10);
            } else if (parseUsizeFlag(arg, "-callstack=")) |n| {
                self.callstack_size = alignPageBytes(n << 10);
            } else if (parseUsizeFlag(arg, "-young=")) |n| {
                self.young_size = n << 20;
            } else if (parseUsizeFlag(arg, "-aging=")) |n| {
                self.aging_size = n << 20;
            } else if (parseUsizeFlag(arg, "-tenured=")) |n| {
                self.tenured_size = n << 20;
            } else if (parseUsizeFlag(arg, "-codeheap=")) |n| {
                self.code_size = n << 20;
            } else if (parseUsizeFlag(arg, "-callbacks=")) |n| {
                self.callback_size = alignPageBytes(n << 10);
            } else if (parseUsizeFlag(arg, "-pic=")) |n| {
                self.max_pic_size = n;
            } else if (std.mem.startsWith(u8, arg, "-i=")) {
                image_path = arg[3..];
            } else if (std.mem.eql(u8, arg, "-fep")) {
                self.fep = true;
            } else if (std.mem.eql(u8, arg, "-no-signals")) {
                self.signals = false;
            }
        }
        return image_path;
    }
};

fn alignPageBytes(n: Cell) Cell {
    const page: Cell = @intCast(std.heap.page_size_min);
    return (n + page - 1) & ~(page - 1);
}

fn parseUsizeFlag(arg: []const u8, prefix: []const u8) ?Cell {
    if (!std.mem.startsWith(u8, arg, prefix)) return null;
    return std.fmt.parseInt(Cell, arg[prefix.len..], 10) catch null;
}

pub const ImageError = error{
    FileNotFound,
    ReadError,
    BadMagic,
    BadVersion,
    CompressedNotSupported,
    InvalidSize,
    OutOfMemory,
    AllocationFailed,
};

/// Upper bound on the data/code size fields read from an image header. Real
/// images are well under this; the cap exists so a hostile/corrupt header
/// cannot overflow the size arithmetic below (tenured_size = data_size*3/2,
/// alignCell(code_size, page)) and drive an out-of-bounds read of the file
/// body past the mapped heap. 1 TiB is safely below the point where any of
/// that arithmetic wraps a 64-bit cell.
pub const max_image_heap_size: Cell = if (@sizeOf(Cell) == 8) 1 << 40 else 1 << 28;

const DlsymKey = struct { symbol: Cell, library: Cell };

// Image loader
pub const ImageLoader = struct {
    const Self = @This();

    test "ARM64 saved callstack relocation follows relative frame links" {
        if (builtin.cpu.arch != .aarch64 and builtin.cpu.arch != .riscv64 and builtin.cpu.arch != .riscv32) return error.SkipZigTest;
        var vm: vm_mod.FactorVM = undefined;
        vm.code = null;
        var loader: Self = undefined;
        loader.vm = &vm;
        // The first frame spans 32 bytes, including two ordinary spill cells.
        // Metadata-based stepping with the leaf fallback would relocate them.
        var storage: [2 + 48 / @sizeOf(Cell)]Cell = @splat(0);
        storage[1] = layouts.tagFixnum(48);
        storage[2] = 32;
        storage[3] = 0x1000;
        const outer_frame = 2 + 32 / @sizeOf(Cell);
        for (storage[4..outer_frame], 0..) |*slot, index| slot.* = 0xaaaa + index;
        storage[outer_frame] = 16;
        storage[outer_frame + 1] = 0x2000;
        var expected = storage;
        expected[3] = 0x5000;
        expected[outer_frame + 1] = 0x6000;
        loader.fixupCallstackObject(@ptrCast(&storage), 0x4000);
        try std.testing.expectEqualSlices(Cell, &expected, &storage);
    }

    vm: *vm_mod.FactorVM,
    io: Io,
    header: ImageHeader,
    params: VMParameters,

    // Allocated heap regions
    data_region: ?[]u8 = null,
    code_region: ?[]u8 = null,
    // Full mmap region for code - needed for munmap
    code_mmap_region: ?[]align(std.heap.page_size_min) u8 = null,
    // Separate non-executable mapping for the safepoint guard page. Kept apart
    // from the code region because the code heap is MAP_JIT on Apple Silicon and
    // mprotect() (used to arm/disarm the safepoint) is rejected on JIT memory.
    safepoint_mmap_region: ?[]align(std.heap.page_size_min) u8 = null,
    // Note: nursery_region, aging_region, cards, decks are now part of DataHeap
    // and are freed by DataHeap.deinit()
    // Real DataHeap pointer (for proper cleanup of mark bits etc)
    data_heap_ptr: ?*data_heap.DataHeap = null,
    // Code heap free list allocator
    code_free_list: ?*free_list.FreeListAllocator = null,

    // Cached dlopen(null) handle for symbol resolution
    null_dll_handle: ?*anyopaque = null,

    // Cache for dlsym lookups during image fixup (avoids redundant dlsym calls)
    dlsym_cache: std.AutoHashMapUnmanaged(DlsymKey, Cell) = .empty,
    code_writable_open: bool = false,
    pre_fixed: bool = false,

    pub fn init(vm: *vm_mod.FactorVM, io: Io, params: VMParameters) Self {
        return Self{
            .vm = vm,
            .io = io,
            .header = undefined,
            .params = params,
        };
    }

    fn readEmbeddedImageFooter(file: *std.c.FILE, footer: *EmbeddedImageFooter) !bool {
        const footer_size = @sizeOf(EmbeddedImageFooter);
        io_mod.safeFseek(file, -@as(i64, @intCast(footer_size)), 2) catch return false;

        var footer_bytes: [@sizeOf(EmbeddedImageFooter)]u8 = undefined;
        const items_read = io_mod.safeFread(@ptrCast(&footer_bytes), 1, footer_size, file) catch return false;

        if (items_read != footer_size) return false;

        footer.* = std.mem.bytesToValue(EmbeddedImageFooter, &footer_bytes);
        return true;
    }

    pub fn loadImage(self: *Self, path: []const u8) !void {
        var path_buf: [4096]u8 = undefined;
        if (path.len >= path_buf.len) return ImageError.FileNotFound;
        @memcpy(path_buf[0..path.len], path);
        path_buf[path.len] = 0;
        const file = io_mod.safeFopen(path_buf[0..path.len :0].ptr, "rb") catch return ImageError.FileNotFound;
        defer io_mod.safeFclose(file) catch @panic("fclose failed");

        if (self.params.embedded_image) {
            var footer: EmbeddedImageFooter = undefined;
            const has_footer = readEmbeddedImageFooter(file, &footer) catch {
                return ImageError.BadMagic;
            };

            if (!has_footer or footer.magic != image_magic) {
                return ImageError.BadMagic;
            }

            // Reject an offset that would trap the @intCast (i64 fseek arg) or
            // seek absurdly far; a hostile appended footer controls this value.
            if (footer.image_offset > std.math.maxInt(i64)) {
                return ImageError.InvalidSize;
            }
            io_mod.safeFseek(file, @intCast(footer.image_offset), 0) catch return ImageError.ReadError;
        }

        try self.loadImageFromFile(file);
    }

    fn loadImageFromFile(self: *Self, file: *std.c.FILE) !void {
        // Read header
        var header_bytes: [@sizeOf(ImageHeader)]u8 = undefined;
        const header_read = io_mod.safeFread(@ptrCast(&header_bytes), 1, @sizeOf(ImageHeader), file) catch {
            return ImageError.ReadError;
        };
        if (header_read != @sizeOf(ImageHeader)) {
            return ImageError.ReadError;
        }
        self.header = std.mem.bytesToValue(ImageHeader, &header_bytes);

        // Validate magic number
        if (self.header.magic != image_magic) {
            return ImageError.BadMagic;
        }

        // Validate version
        if (self.header.version != image_version) {
            return ImageError.BadVersion;
        }

        // If version4_escape (data_size field) is 0, use escaped_data_size from reserved_1
        // Otherwise, compressed sizes are in data_size/code_size fields
        if (self.header.data_size == 0) {
            // !version4_escape: data_size was 0, so actual size is in reserved_1 (escaped_data_size)
            self.header.data_size = self.header.reserved_1; // escaped_data_size
            self.pre_fixed = (self.header.reserved_4 & image_flag_pre_fixed) != 0;
            // In this mode, compressed_data_size and compressed_code_size are in reserved fields
            // (already in reserved_2 and reserved_3)
        } else {
            // version4_escape: data_size is non-zero, contains compressed_data_size
            // Copy these to the reserved fields for consistent access
            self.header.reserved_2 = self.header.data_size; // compressed_data_size = data_size
            self.header.reserved_3 = self.header.code_size; // compressed_code_size = code_size
            self.pre_fixed = false;
        }

        // Check for compression - if compressed size != uncompressed size
        const data_compressed = self.header.data_size != self.header.reserved_2;
        const code_compressed = self.header.code_size != self.header.reserved_3;
        if (data_compressed or code_compressed) {
            return ImageError.CompressedNotSupported;
        }

        // Reject an oversized/corrupt header before any size arithmetic or read.
        if (self.header.data_size > max_image_heap_size or
            self.header.code_size > max_image_heap_size)
        {
            return ImageError.InvalidSize;
        }

        // Load data heap
        try self.loadDataHeap(file);

        // Load code heap
        try self.loadCodeHeap(file);

        // Copy special objects
        @memcpy(&self.vm.vm_asm.special_objects, &self.header.special_objects);

        try self.initDataHeapAllocators();
        try self.initCodeHeapAllocators();

        // Fix up pointers (relocation). Fuses tenured object_start_map build into
        // fixupDataHeap and code scan_literals/scan_code_ptrs into fixupCodeHeap.
        // Use wrapping subtraction since new address may be lower than original
        const data_offset = @intFromPtr(self.data_region.?.ptr) -% self.header.data_relocation_base;
        const code_offset = if (self.code_region) |cr| @intFromPtr(cr.ptr) -% self.header.code_relocation_base else 0;

        self.fixupHeaps(data_offset, code_offset);

        // Now make code heap executable
        self.makeCodeExecutable();

        if (comptime @import("builtin").mode == .debug) {
            self.validateHeapSetup();
        }
    }

    fn validateHeapSetup(self: *Self) void {
        const heap = self.data_heap_ptr orelse return;

        const segment_start = heap.segment.start;
        const segment_end = heap.segment.end;
        const segment_size = segment_end - segment_start;

        const cards_ptr = @intFromPtr(heap.cards.cards.ptr);
        const cards_len = heap.cards.cards.len;
        const card_size: Cell = 256; // card_bits = 8

        // Expected card count for segment
        const expected_cards = (segment_size + card_size - 1) / card_size;
        std.debug.assert(cards_len >= expected_cards);

        // Verify nursery is within segment
        const nursery_start = self.vm.vm_asm.nursery.start;
        const nursery_end = self.vm.vm_asm.nursery.end;
        std.debug.assert(nursery_start >= segment_start and nursery_end <= segment_end);

        // Verify cards_offset formula: card for segment_start should be cards_ptr
        const cards_offset = self.vm.vm_asm.cards_offset;
        const test_card_addr: Cell = @bitCast(cards_offset +% (segment_start >> 8));
        std.debug.assert(test_card_addr == cards_ptr);

        // Card for segment_end - 1 should be within range
        const last_card_addr: Cell = @bitCast(cards_offset +% ((segment_end - 1) >> 8));
        std.debug.assert(last_card_addr < cards_ptr + cards_len);
    }

    fn loadDataHeap(self: *Self, file: *std.c.FILE) !void {
        const data_size = self.header.data_size;

        // Create a proper DataHeap with all generations in a single contiguous Segment.
        // in one mmap, with guard pages. The write barrier's card_offset formula only works
        // when all heap addresses are within the card table's coverage.
        const young_size = self.params.young_size;
        const aging_size = self.params.aging_size;
        const tenured_size = layouts.alignCell(@max((data_size * 3) / 2, self.params.tenured_size), layouts.data_alignment);

        const preferred_tenured_start: Cell = if (self.pre_fixed and self.header.data_relocation_base != 0 and (self.header.data_relocation_base % vm_mod.deck_size) == 0)
            self.header.data_relocation_base
        else
            preferred_data_heap_base;

        const heap = try data_heap.DataHeap.initWithOptions(
            self.vm.allocator,
            young_size,
            aging_size,
            tenured_size,
            preferred_tenured_start,
            self.pre_fixed,
        );
        self.data_heap_ptr = heap;

        // Set up the VM's data heap pointer and vm_asm (nursery, cards_offset, etc.)
        self.vm.setDataHeap(heap);

        // Store card/deck arrays for cleanup tracking
        self.vm.cards_array = heap.cards.cards;
        self.vm.decks_array = heap.decks.decks;

        const tenured_start = heap.tenured.start;

        // The image body must fit inside the tenured region we actually mapped.
        // Guards against a header whose data_size exceeds the (possibly wrapped)
        // tenured_size computed above — otherwise the fread streams the file
        // body past tenured into aging/nursery/guard space.
        if (data_size > heap.tenured.size) {
            return ImageError.InvalidSize;
        }

        // Read image data into the tenured portion of the heap
        const tenured_slice_ptr: [*]u8 = @ptrFromInt(tenured_start);
        const tenured_slice = tenured_slice_ptr[0..data_size];
        const bytes_read = try io_mod.safeFread(@ptrCast(tenured_slice.ptr), 1, data_size, file);

        if (bytes_read != data_size) {
            return ImageError.ReadError;
        }

        // Re-initialize the tenured free list allocator to account for occupied image data.
        // DataHeap.init() created one big free block covering all of tenured.
        // We need the first data_size bytes to be occupied, with a free block after.
        heap.tenured.free_list.deinit(); // Discard initial free list (entire space was free)
        heap.tenured.free_list.* = free_list.FreeListAllocator.initForImageLoad(
            self.vm.allocator,
            tenured_start,
            heap.tenured.size,
            data_size,
        );

        // NOTE: Don't call scanAndFixGaps here - the image is properly compacted with no gaps.
        // Any apparent gaps during scanning would be misalignment artifacts due to un-relocated
        // tuple layout pointers (fixup hasn't run yet).

        self.data_region = tenured_slice_ptr[0..heap.tenured.size];
    }

    fn loadCodeHeap(self: *Self, file: *std.c.FILE) !void {
        const code_size = self.header.code_size;

        // IMPORTANT: Always allocate a code heap, even if the image has no code!
        // The code heap is needed for:
        // 1. JIT compilation of new quotations
        // 2. Signal handlers that check vm.code for dispatch
        // 3. Callback trampolines

        // Heap capacity comes from -codeheap=N (megabytes) via VMParameters,
        // matching C++ load_code_heap(p->code_size). Default is 128MB.
        const page_size = std.heap.page_size_min;
        const heap_size = layouts.alignCell(self.params.code_size, page_size);

        // Image body must fit; C++ fatals with "Code heap too small to fit image".
        if (code_size > heap_size) {
            std.debug.print("Code heap too small to fit image: need {d} bytes, have {d} (use -codeheap=N megabytes)\n", .{ code_size, heap_size });
            return ImageError.InvalidSize;
        }

        // ARM64 BL/B instructions encode ±128MB relative offsets.
        if (comptime builtin.cpu.arch == .aarch64) {
            if (heap_size > 0x8000000) {
                @panic("Code heap too large for ARM64 (max 128MB)");
            }
        }

        const total_size = page_size + heap_size;

        // MAP_JIT is specific to Apple Silicon. Linux ARM64 and x86_64
        // use ordinary executable anonymous mappings.
        const is_arm64 = builtin.cpu.arch == .aarch64;
        const needs_map_jit = builtin.os.tag == .macos and is_arm64;
        const map_flags: platform.MAP = if (needs_map_jit)
            .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .JIT = true }
        else
            .{ .TYPE = .PRIVATE, .ANONYMOUS = true };
        const preferred_code_start: Cell = if (self.pre_fixed and self.header.code_relocation_base != 0 and (self.header.code_relocation_base % page_size) == 0)
            self.header.code_relocation_base
        else
            preferred_code_heap_base;
        const code_hint: ?*align(std.heap.page_size_min) anyopaque = if (preferred_code_start > page_size and ((preferred_code_start - page_size) & (std.heap.page_size_min - 1)) == 0)
            @ptrFromInt(preferred_code_start - page_size)
        else
            null;

        const full_region = platform.mmap(
            code_hint,
            total_size,
            .{ .READ = true, .WRITE = true, .EXEC = true },
            map_flags,
            -1,
            0,
        );
        if (full_region == platform.MAP_FAILED) {
            return ImageError.OutOfMemory;
        }

        // Store the full mmap region so we can munmap it correctly later
        const region_bytes: [*]align(std.heap.page_size_min) u8 = @ptrCast(@alignCast(full_region));
        self.code_mmap_region = region_bytes[0..total_size];

        const safepoint_page = if (builtin.cpu.arch == .x86_64) @intFromPtr(region_bytes) else blk: {
            // Safepoint guard page: a dedicated, NON-executable mapping. It must live
            // outside the code heap because the code heap is mapped MAP_JIT on Apple
            // Silicon, and arm/disarm uses mprotect(), which the kernel rejects
            // (EACCES) on JIT memory. The C++ VM does the same: a separate
            // non-executable safepoint segment (vm/code_heap.cpp).
            const safepoint_region = platform.mmap(
                null,
                page_size,
                .{ .READ = true, .WRITE = true },
                .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
                -1,
                0,
            );
            if (safepoint_region == platform.MAP_FAILED) {
                _ = platform.munmap(@ptrCast(region_bytes), total_size);
                self.code_mmap_region = null;
                return ImageError.OutOfMemory;
            }
            const safepoint_bytes: [*]align(std.heap.page_size_min) u8 = @ptrCast(@alignCast(safepoint_region));
            self.safepoint_mmap_region = safepoint_bytes[0..page_size];
            break :blk @intFromPtr(safepoint_region);
        };

        // The leading page of the code region is the safepoint page on x86-64 and
        // unused padding elsewhere; code starts one page in.
        const code_start = region_bytes + page_size;

        // On Apple Silicon (ARM64), MAP_JIT memory is write-protected by default.
        // Route through jit_protect so bookkeeping stays in sync with hardware.
        if (jit_protect.is_arm64_macos) {
            jit_protect.jitWritable();
            self.code_writable_open = true;
        }
        errdefer if (self.code_writable_open) {
            jit_protect.jitExecutable();
            self.code_writable_open = false;
        };

        if (code_size > 0) {
            self.code_region = code_start[0..code_size];

            // Read code heap contents
            if (comptime jit_protect.is_arm64_macos) {
                // On macOS ARM64 with MAP_JIT, stream through a cache-resident chunk
                // buffer instead of allocating a full code_size temporary buffer.
                var chunk_buf: [64 * 1024]u8 = undefined;
                var offset: usize = 0;
                while (offset < code_size) {
                    const to_read = @min(chunk_buf.len, code_size - offset);
                    const bytes_read = try io_mod.safeFread(@ptrCast(&chunk_buf), 1, to_read, file);
                    if (bytes_read != to_read) {
                        return ImageError.ReadError;
                    }
                    @memcpy(self.code_region.?[offset .. offset + to_read], chunk_buf[0..to_read]);
                    offset += to_read;
                }
            } else {
                // On x86_64 and Linux ARM64, read directly into the code region
                const bytes_read = try io_mod.safeFread(@ptrCast(self.code_region.?.ptr), 1, code_size, file);

                if (bytes_read != code_size) {
                    return ImageError.ReadError;
                }
            }
        } else {
            // Empty code heap in image, but we still have allocated space
            self.code_region = code_start[0..0]; // Empty slice but with valid pointer
        }

        // Set up the CodeHeap struct in the VM
        // We allocate it with the VM's allocator
        const code_heap_struct = self.vm.allocator.create(vm_mod.CodeHeap) catch {
            return ImageError.OutOfMemory;
        };
        code_heap_struct.* = .{
            .seg = null, // We don't use segment struct here
            .safepoint_page = safepoint_page,
            .code_start = @intFromPtr(code_start),
            .code_size = heap_size, // Total heap size (not just loaded code)
            .allocator = self.vm.allocator,
            .remembered_sets = write_barrier.CodeHeapRememberedSets.init(self.vm.allocator),
            .marks = null,
        };
        self.vm.code = code_heap_struct;

        // Store the loaded image code size in the header for later use
        // (initCodeHeapAllocators will use this to set up free space)

        // Build the all_blocks index by scanning the code heap
        // This is done in initializeAllBlocksSet() below after fixup

        // Keep code writable for now - we'll make it executable after fixup
        // See makeCodeExecutable() called after fixupHeaps()
    }

    pub fn makeCodeExecutable(self: *Self) void {
        if (self.code_region) |cr| {
            const full_heap_size = if (self.vm.code) |code| code.code_size else cr.len;
            const aligned_code_size = layouts.alignCell(full_heap_size, std.heap.page_size_min);

            if (comptime jit_protect.is_arm64_macos) {
                if (self.code_writable_open) {
                    jit_protect.jitExecutable();
                    self.code_writable_open = false;
                }
            } else {
                // The mmap already requested RWX, but call mprotect to be sure
                const code_page_ptr: *align(std.heap.page_size_min) anyopaque = @ptrCast(@alignCast(cr.ptr));
                _ = platform.mprotect(code_page_ptr, aligned_code_size, .{ .READ = true, .WRITE = true, .EXEC = true });
            }
        }
    }

    fn fixupHeaps(self: *Self, data_offset: Cell, code_offset: Cell) void {
        if (self.pre_fixed and data_offset == 0 and code_offset == 0) {
            // Fast zero-relocation path: special_objects, tenured objects,
            // pre-expired aliens, and lazy DLL sentinels are already valid at
            // their loaded addresses, and tenured.object_start will be rebuilt
            // lazily on the first GC that needs it.
            self.fixupCodeHeapFast();
        } else {
            if (self.vm.data) |heap| {
                heap.tenured.starts_valid = true;
            }

            // Fix up special objects array
            for (&self.vm.vm_asm.special_objects) |*obj| {
                if (!layouts.isImmediate(obj.*)) {
                    obj.* = self.fixupPointer(obj.*, data_offset, code_offset);
                }
            }

            // Fix up all objects in data heap
            self.fixupDataHeap(data_offset, code_offset);

            // Fix up all code blocks in code heap
            self.fixupCodeHeap(data_offset, code_offset);
        }

        // Free the dlsym cache — only needed during fixup
        self.dlsym_cache.deinit(self.vm.allocator);
        self.dlsym_cache = .empty;
    }

    fn fixupPointer(self: *Self, ptr: Cell, data_offset: Cell, code_offset: Cell) Cell {
        const type_tag = layouts.TAG(ptr);
        const untagged = layouts.UNTAG(ptr);

        // Data heap object types have tags 2-13 (array through dll)
        if (type_tag >= @backingInt(layouts.TypeTag.array) and type_tag <= @backingInt(layouts.TypeTag.dll)) {
            return layouts.RETAG(untagged +% data_offset, type_tag);
        }

        // Fixnum (tag 0) and false_object are immediates — no fixup needed.
        // Only check code range for the rare case of untagged code pointers.
        if (type_tag == 0 or ptr == layouts.false_object) {
            return ptr;
        }

        if (self.isCodeAddress(untagged)) {
            return layouts.RETAG(untagged +% code_offset, type_tag);
        }

        return ptr;
    }

    fn isCodeAddress(self: *const Self, addr: Cell) bool {
        const code_start = self.header.code_relocation_base;
        const code_end = code_start + self.header.code_size;
        return addr >= code_start and addr < code_end;
    }

    fn fixupDataHeap(self: *Self, data_offset: Cell, code_offset: Cell) void {
        // Walk through all objects in the data heap, fix up their slot pointers,
        // and simultaneously populate tenured.object_start in a single pass.
        const data_start = @intFromPtr(self.data_region.?.ptr);
        const data_end = data_start + self.header.data_size;
        const osm = if (self.vm.data) |heap| blk: {
            heap.tenured.object_start.clear();
            break :blk &heap.tenured.object_start;
        } else null;

        var current = data_start;
        while (current < data_end) {
            if (osm) |m| m.recordObjectStart(current);
            const obj: *layouts.Object = @ptrFromInt(current);

            if (obj.isFree()) {
                const free_size = obj.header & ~@as(Cell, 7);
                if (free_size == 0) break;
                current += free_size;
                continue;
            }

            const obj_type = obj.getType();
            const size = objectSize(obj, obj_type, data_offset);

            self.fixupObjectSlots(obj, obj_type, data_offset, code_offset);

            current += layouts.alignCell(size, layouts.data_alignment);
        }
    }

    fn fixupObjectSlots(self: *Self, obj: *layouts.Object, obj_type: layouts.TypeTag, data_offset: Cell, code_offset: Cell) void {
        switch (obj_type) {
            .array => {
                const arr: *layouts.Array = @ptrCast(obj);
                const capacity_raw = arr.capacity;
                // Check if capacity looks like a fixnum
                if (!layouts.hasTag(capacity_raw, .fixnum)) {
                    return; // Skip this "array"
                }
                const capacity = layouts.untagFixnumUnsigned(capacity_raw);
                const arr_data = arr.data();
                for (0..capacity) |i| {
                    if (!layouts.isImmediate(arr_data[i])) {
                        arr_data[i] = self.fixupPointer(arr_data[i], data_offset, code_offset);
                    }
                }
            },
            .tuple => {
                const tup: *layouts.Tuple = @ptrCast(obj);
                // Get slot count BEFORE fixing layout pointer (using old address with offset)
                const old_layout_addr = layouts.UNTAG(tup.layout);
                var slot_count: Cell = 0;
                if (old_layout_addr != 0) {
                    const layout: *layouts.TupleLayout = @ptrFromInt(old_layout_addr +% data_offset);
                    slot_count = layouts.untagFixnumUnsigned(layout.size);
                }
                // Fix layout pointer
                if (!layouts.isImmediate(tup.layout)) {
                    tup.layout = self.fixupPointer(tup.layout, data_offset, code_offset);
                }
                // Fix slot data
                const data = tup.data();
                for (0..slot_count) |i| {
                    if (!layouts.isImmediate(data[i])) {
                        data[i] = self.fixupPointer(data[i], data_offset, code_offset);
                    }
                }
            },
            .word => {
                const w: *layouts.Word = @ptrCast(obj);
                // Fix tagged slots
                if (!layouts.isImmediate(w.name)) w.name = self.fixupPointer(w.name, data_offset, code_offset);
                if (!layouts.isImmediate(w.vocabulary)) w.vocabulary = self.fixupPointer(w.vocabulary, data_offset, code_offset);
                if (!layouts.isImmediate(w.def)) w.def = self.fixupPointer(w.def, data_offset, code_offset);
                if (!layouts.isImmediate(w.props)) w.props = self.fixupPointer(w.props, data_offset, code_offset);
                if (!layouts.isImmediate(w.pic_def)) w.pic_def = self.fixupPointer(w.pic_def, data_offset, code_offset);
                if (!layouts.isImmediate(w.pic_tail_def)) w.pic_tail_def = self.fixupPointer(w.pic_tail_def, data_offset, code_offset);
                if (!layouts.isImmediate(w.subprimitive)) w.subprimitive = self.fixupPointer(w.subprimitive, data_offset, code_offset);
                // entry_point is untagged code pointer
                if (w.entry_point != 0) w.entry_point +%= code_offset;
            },
            .quotation => {
                const q: *layouts.Quotation = @ptrCast(obj);
                if (!layouts.isImmediate(q.array)) q.array = self.fixupPointer(q.array, data_offset, code_offset);
                if (!layouts.isImmediate(q.cached_effect)) q.cached_effect = self.fixupPointer(q.cached_effect, data_offset, code_offset);
                if (q.entry_point != 0) {
                    // The code_block's entry_point returns the address right after the header.
                    // q.entry_point includes code_offset.
                    q.entry_point +%= code_offset;
                }
            },
            .wrapper => {
                const w: *layouts.Wrapper = @ptrCast(obj);
                if (!layouts.isImmediate(w.object)) w.object = self.fixupPointer(w.object, data_offset, code_offset);
            },
            .string => {
                const s: *layouts.String = @ptrCast(obj);
                if (!layouts.isImmediate(s.aux)) s.aux = self.fixupPointer(s.aux, data_offset, code_offset);
            },
            .alien => {
                const a: *layouts.Alien = @ptrCast(obj);
                // Fix base pointer
                if (!layouts.isImmediate(a.base)) {
                    a.base = self.fixupPointer(a.base, data_offset, code_offset);
                }
                // Fix expired flag
                if (!layouts.isImmediate(a.expired)) {
                    a.expired = self.fixupPointer(a.expired, data_offset, code_offset);
                }
                // Update computed address after fixing base
                if (a.base != layouts.false_object) {
                    a.updateAddress();
                } else {
                    // Mark as expired - the old address is no longer valid
                    // the expired flag before using the alien, but JIT-compiled FFI code often
                    // reads alien.address directly. The old addresses may still be mapped.
                    if (a.address != 0) {
                        // Try to map dummy memory at this address to prevent crashes
                        // when Factor JIT code accesses it without checking expired
                        mapDummyMemoryIfNeeded(a.address, self.vm.allocator);
                    }
                    a.expired = self.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.canonical_true)];
                }
            },
            .dll => {
                const d: *layouts.Dll = @ptrCast(obj);
                if (!layouts.isImmediate(d.path)) d.path = self.fixupPointer(d.path, data_offset, code_offset);
                d.handle = null;
                if (d.path != layouts.false_object and layouts.hasTag(d.path, .byte_array)) {
                    const path_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(d.path));
                    const path_len = layouts.untagFixnumUnsigned(path_ba.capacity);
                    const path_data = path_ba.data();

                    // Create null-terminated path
                    var path_buf: [1024]u8 align(2) = undefined;
                    if (path_len < path_buf.len) {
                        @memcpy(path_buf[0..path_len], path_data[0..path_len]);
                        path_buf[path_len] = 0;

                        // Try to load the DLL
                        d.handle = platform.dlopen(@ptrCast(&path_buf), .{ .LAZY = true, .GLOBAL = true });
                    }
                }
            },
            .callstack => {
                // Callstack contains stack frames with return addresses that need fixing
                self.fixupCallstackObject(obj, code_offset);
            },
            // Types with no pointer slots to fix
            .bignum, .byte_array, .float, .fixnum, .f => {},
        }
    }

    // Fix up return addresses in a callstack object
    // ARM64 objects contain relative frame links; other architectures
    // derive frame sizes from the owning code blocks.
    fn fixupCallstackObject(self: *Self, obj: *layouts.Object, code_offset: Cell) void {
        const cs: *layouts.Callstack = @ptrCast(obj);
        const frame_length = layouts.untagFixnumUnsigned(cs.length);

        if (frame_length == 0) return;

        // Offset of the return address within a stack frame. x86-64 stores it at
        // the top of the frame (0); arm64 stores it at offset 8 (saved LR after
        // the saved FP). Must match cpu-{x86.64,arm.64}.hpp FRAME_RETURN_ADDRESS,
        // otherwise the frame chain is fixed up at the wrong slot and set-callstack
        // walks a corrupt chain.
        const FRAME_RETURN_ADDRESS = @import("contexts.zig").FRAME_RETURN_ADDRESS;
        const LEAF_FRAME_SIZE: Cell = 16;

        var frame_offset: Cell = 0;

        while (frame_offset < frame_length) {
            const frame_top = cs.frameTopAt(frame_offset);

            // Read the old (unrelocated) return address
            const ret_addr_ptr: *Cell = @ptrFromInt(frame_top + FRAME_RETURN_ADDRESS);
            const old_addr = ret_addr_ptr.*;

            if (old_addr == 0) {
                // End of callstack or invalid frame
                break;
            }

            // Translate the address by adding code_offset
            const fixed_addr = old_addr +% code_offset;

            if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
                const frame_size = @as(*const Cell, @ptrFromInt(frame_top)).*;
                std.debug.assert(frame_size >= 16 and frame_size % 16 == 0);
                std.debug.assert(frame_size <= frame_length - frame_offset);
                ret_addr_ptr.* = fixed_addr;
                frame_offset += frame_size;
                continue;
            }

            // Look up the code block using the TRANSLATED address
            // (all_blocks was populated with final addresses before fixup)
            var frame_size: Cell = LEAF_FRAME_SIZE;

            if (self.vm.code) |code| {
                if (code.codeBlockForAddress(fixed_addr)) |block| {
                    frame_size = block.stackFrameSizeForAddress(fixed_addr);
                } else {
                    // Code block not found - this could happen if the callstack
                    // references code that doesn't exist. Use leaf frame size.
                }
            }

            if (frame_size == 0) {
                frame_size = LEAF_FRAME_SIZE;
            }

            // Write back the translated return address
            ret_addr_ptr.* = fixed_addr;

            // Move to next frame
            frame_offset += frame_size;
        }
    }

    fn fixupCodeHeapFast(self: *Self) void {
        if (self.code_region == null) return;

        const code_heap = self.vm.code;
        if (code_heap) |code| {
            const had_flags = code.scan_literals != null and code.scan_code_ptrs != null;
            code.ensureScanFlags(self.vm.allocator) catch {};
            if (had_flags) code.clearScanFlags();
        }

        const code_start = @intFromPtr(self.code_region.?.ptr);
        const code_end = code_start + self.header.code_size;

        var current = code_start;
        while (current < code_end) {
            const block = CodeBlock.fromAddress(current);

            if (block.isFree()) {
                const free_size = block.size();
                if (free_size == 0) break;
                current += free_size;
                continue;
            }

            const block_size = block.size();
            std.debug.assert(current + block_size <= code_end);

            const scan_flags = self.fixupInstructionOperandsFast(block);
            if (code_heap) |code| {
                const idx: usize = @intCast((current - code.code_start) / layouts.data_alignment);
                if (scan_flags.has_literals) {
                    if (code.scan_literals) |*set| set.set(idx);
                }
                if (scan_flags.has_code_ptrs) {
                    if (code.scan_code_ptrs) |*set| set.set(idx);
                }
            }

            current += block_size;
        }
    }

    fn fixupInstructionOperandsFast(self: *Self, block: *CodeBlock) code_blocks_mod.CodeBlockScanFlags {
        if (block.relocation == layouts.false_object) return .{ .has_literals = false, .has_code_ptrs = false };
        const relocation_ptr = layouts.UNTAG(block.relocation);
        if (relocation_ptr == 0) return .{ .has_literals = false, .has_code_ptrs = false };

        const rel_array: *const layouts.ByteArray = @ptrFromInt(relocation_ptr);
        const rel_capacity = layouts.untagFixnumUnsigned(rel_array.capacity);
        const entry_count = rel_capacity / @sizeOf(RelocationEntry);
        if (entry_count == 0) return .{ .has_literals = false, .has_code_ptrs = false };

        const entries: [*]const RelocationEntry = @ptrCast(@alignCast(rel_array.data()));

        var param_index: Cell = 0;
        var has_literals = false;
        var has_code_ptrs = false;

        for (0..entry_count) |i| {
            const entry = entries[i];
            const rel_type = entry.getType();
            switch (rel_type) {
                .literal => {
                    has_literals = true;
                },
                .entry_point, .entry_point_pic, .entry_point_pic_tail => {
                    has_code_ptrs = true;
                },
                .here, .this, .untagged => {},
                else => {
                    const rel_class = entry.getClass();
                    const offset = entry.getOffset();
                    const pointer = block.entryPoint() + offset;

                    const new_value: Cell = switch (rel_type) {
                        .dlsym => blk: {
                            const params_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(block.parameters));
                            const key = DlsymKey{
                                .symbol = params_arr.data()[param_index],
                                .library = params_arr.data()[param_index + 1],
                            };
                            if (self.dlsym_cache.get(key)) |cached| {
                                break :blk cached;
                            }
                            const result = resolveDlsym(block, param_index);
                            self.dlsym_cache.put(self.vm.allocator, key, result) catch {};
                            break :blk result;
                        },
                        .trampoline => if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) @intFromPtr(&trampolines.trampoline) else unreachable,
                        .trampoline2 => if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) @intFromPtr(&trampolines.trampoline2) else unreachable,
                        .megamorphic_cache_hits => @intFromPtr(&self.vm.dispatch_stats.megamorphic_cache_hits),
                        .vm => blk: {
                            const offset_value = getParameter(block, param_index);
                            std.debug.assert(layouts.hasTag(offset_value, .fixnum));
                            const vm_offset: isize = layouts.untagFixnum(offset_value);
                            const base: isize = @bitCast(@intFromPtr(&self.vm.vm_asm));
                            break :blk @bitCast(base + vm_offset);
                        },
                        .cards_offset => @bitCast(self.vm.vm_asm.cards_offset),
                        .decks_offset => @bitCast(self.vm.vm_asm.decks_offset),
                        .inline_cache_miss => @intFromPtr(&c_api.inline_cache_miss),
                        .safepoint => if (self.vm.code) |code| code.safepoint_page else unreachable,
                        else => unreachable,
                    };

                    storeRelocValue(pointer, rel_class, new_value);
                },
            }
            param_index += entry.numberOfParameters();
        }

        return .{ .has_literals = has_literals, .has_code_ptrs = has_code_ptrs };
    }

    fn fixupCodeHeap(self: *Self, data_offset: Cell, code_offset: Cell) void {
        // Walk through code blocks, fix up embedded pointers, and populate
        // scan_literals / scan_code_ptrs in the same pass (skipping rebuildScanFlags).
        if (self.code_region == null) return;

        const code_heap = self.vm.code;
        if (code_heap) |code| {
            const had_flags = code.scan_literals != null and code.scan_code_ptrs != null;
            code.ensureScanFlags(self.vm.allocator) catch {};
            if (had_flags) code.clearScanFlags();
        }

        const code_start = @intFromPtr(self.code_region.?.ptr);
        const code_end = code_start + self.header.code_size;

        var current = code_start;
        while (current < code_end) {
            const block = CodeBlock.fromAddress(current);

            if (block.isFree()) {
                const free_size = block.size();
                if (free_size == 0) break;
                current += free_size;
                continue;
            }

            const block_size = block.size();
            std.debug.assert(current + block_size <= code_end);

            // Fix up code block's tagged fields
            if (!layouts.isImmediate(block.owner)) {
                block.owner = self.fixupPointer(block.owner, data_offset, code_offset);
            }
            if (!layouts.isImmediate(block.parameters)) {
                block.parameters = self.fixupPointer(block.parameters, data_offset, code_offset);
            }
            if (!layouts.isImmediate(block.relocation)) {
                block.relocation = self.fixupPointer(block.relocation, data_offset, code_offset);
            }

            // Process relocation entries to fix embedded pointers in code
            // The relocation base is where the code WAS before loading
            const rel_base = block.entryPoint() -% code_offset;
            const scan_flags = self.fixupInstructionOperands(block, rel_base, data_offset, code_offset);
            if (code_heap) |code| {
                const idx: usize = @intCast((current - code.code_start) / layouts.data_alignment);
                if (scan_flags.has_literals) {
                    if (code.scan_literals) |*set| set.set(idx);
                }
                if (scan_flags.has_code_ptrs) {
                    if (code.scan_code_ptrs) |*set| set.set(idx);
                }
            }

            current += block_size;
        }
    }

    fn fixupInstructionOperands(self: *Self, block: *CodeBlock, rel_base: Cell, data_offset: Cell, code_offset: Cell) code_blocks_mod.CodeBlockScanFlags {
        if (self.vm.code) |code| {
            if (code.isBlockUninitialized(block)) {
                return .{ .has_literals = false, .has_code_ptrs = false };
            }
        }

        // Skip if no relocation data
        if (block.relocation == layouts.false_object) return .{ .has_literals = false, .has_code_ptrs = false };

        // Get the relocation byte array (already fixed up)
        const relocation_ptr = layouts.UNTAG(block.relocation);
        if (relocation_ptr == 0) return .{ .has_literals = false, .has_code_ptrs = false };

        const rel_array: *layouts.ByteArray = @ptrFromInt(relocation_ptr);
        const rel_capacity = layouts.untagFixnumUnsigned(rel_array.capacity);
        const entry_count = rel_capacity / @sizeOf(RelocationEntry);

        if (entry_count == 0) return .{ .has_literals = false, .has_code_ptrs = false };

        const entries: [*]RelocationEntry = @ptrCast(@alignCast(rel_array.data()));

        var param_index: Cell = 0;
        var has_literals = false;
        var has_code_ptrs = false;

        for (0..entry_count) |i| {
            const entry = entries[i];
            const rel_type = entry.getType();
            const rel_class = entry.getClass();
            const offset = entry.getOffset();

            // Compute the address in code where this value is stored
            const pointer = block.entryPoint() + offset;
            const old_offset = rel_base + offset;

            const old_value = loadRelocValue(pointer, rel_class, old_offset);

            const new_value: Cell = switch (rel_type) {
                .literal => blk: {
                    has_literals = true;
                    // Data heap literal - fix if non-immediate
                    if (!layouts.isImmediate(old_value)) {
                        break :blk self.fixupPointer(old_value, data_offset, code_offset);
                    }
                    break :blk old_value;
                },
                .entry_point, .entry_point_pic, .entry_point_pic_tail => blk: {
                    has_code_ptrs = true;
                    const tag = layouts.TAG(old_value);
                    const code_addr = layouts.UNTAG(old_value);
                    break :blk layouts.RETAG(code_addr +% code_offset, tag);
                },
                .here => blk: {
                    // Code block references - the value encodes a code address
                    // with the offset from entry point in the tag bits
                    const tag = layouts.TAG(old_value);
                    const code_addr = layouts.UNTAG(old_value);
                    break :blk layouts.RETAG(code_addr +% code_offset, tag);
                },
                .this => blk: {
                    // Reference to current code block's entry point
                    break :blk block.entryPoint();
                },
                .untagged => old_value, // Untagged numbers don't need relocation
                .dlsym => blk: {
                    // DLL symbol - look up via cache to avoid redundant dlsym calls
                    const params_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(block.parameters));
                    const key = DlsymKey{
                        .symbol = params_arr.data()[param_index],
                        .library = params_arr.data()[param_index + 1],
                    };
                    if (self.dlsym_cache.get(key)) |cached| {
                        break :blk cached;
                    }
                    const result = resolveDlsym(block, param_index);
                    self.dlsym_cache.put(self.vm.allocator, key, result) catch {};
                    break :blk result;
                },
                .trampoline => if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) @intFromPtr(&trampolines.trampoline) else unreachable,
                .trampoline2 => if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) @intFromPtr(&trampolines.trampoline2) else unreachable,
                .megamorphic_cache_hits => @intFromPtr(&self.vm.dispatch_stats.megamorphic_cache_hits),
                .vm => blk: {
                    // VM address + offset from parameter
                    // CRITICAL: Factor code expects pointer to VMAssemblyFields, not FactorVM
                    // The vm_asm contains the fields Factor JIT code accesses
                    const offset_value = getParameter(block, param_index);
                    std.debug.assert(layouts.hasTag(offset_value, .fixnum));
                    const vm_offset: isize = layouts.untagFixnum(offset_value);
                    const base: isize = @bitCast(@intFromPtr(&self.vm.vm_asm));
                    break :blk @bitCast(base + vm_offset);
                },
                .cards_offset => @bitCast(self.vm.vm_asm.cards_offset),
                .decks_offset => @bitCast(self.vm.vm_asm.decks_offset),
                .inline_cache_miss => @intFromPtr(&c_api.inline_cache_miss),
                .safepoint => if (self.vm.code) |code| code.safepoint_page else unreachable,
            };

            // Bounds check: ensure the write stays within the code block
            const block_end = @intFromPtr(block) + block.size();
            const write_size: Cell = switch (rel_class) {
                .absolute_cell => @sizeOf(Cell),
                .absolute => @sizeOf(u32),
                .absolute_2 => @sizeOf(u16),
                .absolute_1 => 1,
                .relative => @sizeOf(i32),
                else => @sizeOf(u32), // ARM types
            };
            std.debug.assert(pointer <= block_end and pointer - write_size < block_end);

            // Store the new value
            storeRelocValue(pointer, rel_class, new_value);

            // Update parameter index for types that consume parameters
            param_index += entry.numberOfParameters();
        }

        return .{ .has_literals = has_literals, .has_code_ptrs = has_code_ptrs };
    }

    // Initialize data heap allocators after image load.
    // The DataHeap was already created in loadDataHeap with a proper contiguous Segment.
    fn initDataHeapAllocators(self: *Self) ImageError!void {
        const heap = self.data_heap_ptr orelse return ImageError.OutOfMemory;

        // Create GarbageCollector instance
        const gc_instance = self.vm.allocator.create(gc_mod.GarbageCollector) catch {
            return ImageError.OutOfMemory;
        };
        gc_instance.* = gc_mod.GarbageCollector.init(self.vm.allocator, self.vm, heap);
        self.vm.gc = gc_instance;
    }

    // Initialize code heap free list allocator after image load
    fn initCodeHeapAllocators(self: *Self) ImageError!void {
        // The code heap already has allocated space from loadCodeHeap
        // We need to initialize a free list for the remaining space
        if (self.vm.code) |code| {
            const loaded_code_size = self.header.code_size;
            const total_heap_size = code.code_size;

            // Code heap mark bits are allocated lazily by full GC (gc.zig) when needed.

            // Allocate and initialize a new FreeListAllocator for the code heap
            const alloc_ptr = self.vm.allocator.create(free_list.FreeListAllocator) catch {
                return ImageError.OutOfMemory;
            };
            // Initialize with empty free list (we'll scan for free blocks below)
            alloc_ptr.* = free_list.FreeListAllocator.initEmpty(self.vm.allocator, code.code_start, total_heap_size);
            // Store in code heap
            code.free_list = alloc_ptr;

            // Scan the loaded code once: record free blocks AND populate all_blocks_sorted
            // in ascending address order (eliminating initializeAllBlocksSet's two extra walks).
            code.pending_blocks.clearRetainingCapacity();
            code.all_blocks_sorted.clearRetainingCapacity();
            if (loaded_code_size > 0) {
                code.all_blocks_sorted.ensureTotalCapacity(self.vm.allocator, loaded_code_size / 200 + 64) catch {};
            }
            var scan_addr = code.code_start;
            const loaded_end = code.code_start + loaded_code_size;

            while (scan_addr < loaded_end) {
                const block: *code_blocks_mod.CodeBlock = @ptrFromInt(scan_addr);
                const block_size = block.size();
                if (block_size == 0) break;

                if (block.isFree()) {
                    alloc_ptr.addFreeBlockUnsorted(scan_addr, block_size);
                } else {
                    code.all_blocks_sorted.append(self.vm.allocator, scan_addr) catch return ImageError.OutOfMemory;
                }

                scan_addr += block_size;
            }

            // Add the remaining heap space (after loaded code) as a single large free block
            const remaining_space = total_heap_size - loaded_code_size;
            if (remaining_space >= free_list.min_block_size) {
                alloc_ptr.addFreeBlockUnsorted(loaded_end, remaining_space);
            }
            alloc_ptr.sortLargeBlocks();
            code.verifyAllBlocksSet();

            // Validate free list integrity after initialization
            alloc_ptr.validateFreeList();

            code.free_list = alloc_ptr;
            self.code_free_list = alloc_ptr; // Store for cleanup
        }
    }

    pub fn deinit(self: *Self) void {
        if (self.code_free_list) |alloc| {
            alloc.deinit();
            self.vm.allocator.destroy(alloc);
            self.code_free_list = null;
        }
        if (self.vm.code) |code| {
            code.deinit();
            self.vm.allocator.destroy(code);
            self.vm.code = null;
        }

        if (self.code_writable_open) {
            jit_protect.jitExecutable();
            self.code_writable_open = false;
        }

        if (self.vm.gc) |gc_inst| {
            gc_inst.deinit();
            self.vm.allocator.destroy(gc_inst);
            self.vm.gc = null;
        }

        // Free the DataHeap - this handles segment, cards, decks, marks, object_start
        if (self.data_heap_ptr) |heap| {
            if (self.vm.data) |current| {
                const current_heap: *data_heap.DataHeap = @ptrCast(@alignCast(current));
                if (current_heap == heap) {
                    // Still using original heap - call deinit which cleans everything
                    heap.deinit();
                } else {
                    // Heap was replaced (e.g., grown by GC); the current one needs cleanup
                    current_heap.deinit();
                }
                self.vm.data = null;
            }
            self.data_heap_ptr = null;
        }

        // Clear card/deck array refs (already freed by DataHeap.deinit)
        self.vm.cards_array = null;
        self.vm.decks_array = null;

        // Use the full mmap region for munmap
        if (self.code_mmap_region) |region| {
            _ = platform.munmap(@ptrCast(region.ptr), region.len);
            self.code_mmap_region = null;
            self.code_region = null; // code_region is a slice of code_mmap_region
        }

        // Free the separate safepoint guard page mapping.
        if (self.safepoint_mmap_region) |region| {
            _ = platform.munmap(@ptrCast(region.ptr), region.len);
            self.safepoint_mmap_region = null;
        }

        if (mapped_pages_initialized) {
            mapped_pages.deinit();
            mapped_pages_initialized = false;
        }
    }
};

test "image loader releases free list and collector allocations" {
    const allocator = std.testing.allocator;
    const vm = try vm_mod.FactorVM.init(allocator);
    defer vm.deinit();

    var loader = ImageLoader.init(vm, std.testing.io, .{});
    defer loader.deinit();

    var code_storage: [4096]u8 align(layouts.data_alignment) = undefined;
    const code_allocator = try allocator.create(free_list.FreeListAllocator);
    code_allocator.* = free_list.FreeListAllocator.init(allocator, @intFromPtr(&code_storage), code_storage.len);
    loader.code_free_list = code_allocator;

    const heap = try data_heap.DataHeap.init(allocator, 4096, 4096, 8192);
    loader.data_heap_ptr = heap;
    vm.setDataHeap(heap);
    const collector = try allocator.create(gc_mod.GarbageCollector);
    collector.* = gc_mod.GarbageCollector.init(allocator, vm, heap);
    vm.gc = collector;

    loader.deinit();
    try std.testing.expect(loader.code_free_list == null);
    try std.testing.expect(loader.data_heap_ptr == null);
    try std.testing.expect(vm.gc == null);
    try std.testing.expect(vm.data == null);
}

test "x86-64 safepoint page is within RIP-relative reach of the code heap" {
    if (builtin.cpu.arch != .x86_64) return error.SkipZigTest;
    const vm = try vm_mod.FactorVM.init(std.testing.allocator);
    defer vm.deinit();

    var loader = ImageLoader.init(vm, std.testing.io, .{ .code_size = (1 << 31) - std.heap.page_size_min });
    defer loader.deinit();
    loader.header.code_size = 0;
    try loader.loadCodeHeap(undefined);

    const code = vm.code.?;
    for ([_]Cell{ code.code_start, code.code_start + code.code_size }) |addr| {
        const displacement = @as(i64, @bitCast(code.safepoint_page)) - @as(i64, @bitCast(addr));
        try std.testing.expect(std.math.cast(i32, displacement) != null);
    }
}

fn objectSize(obj: *layouts.Object, obj_type: layouts.TypeTag, data_offset: Cell) Cell {
    return switch (obj_type) {
        .array => blk: {
            const arr: *layouts.Array = @ptrCast(obj);
            break :blk @sizeOf(layouts.Array) + layouts.untagFixnumUnsigned(arr.capacity) * @sizeOf(Cell);
        },
        .bignum => blk: {
            const bn: *layouts.Bignum = @ptrCast(obj);
            break :blk @sizeOf(layouts.Bignum) + layouts.untagFixnumUnsigned(bn.capacity) * @sizeOf(Cell);
        },
        .byte_array => blk: {
            const ba: *layouts.ByteArray = @ptrCast(obj);
            break :blk @sizeOf(layouts.ByteArray) + layouts.untagFixnumUnsigned(ba.capacity);
        },
        .string => blk: {
            const str: *layouts.String = @ptrCast(obj);
            break :blk @sizeOf(layouts.String) + layouts.untagFixnumUnsigned(str.length);
        },
        .tuple => blk: {
            const tup: *layouts.Tuple = @ptrCast(obj);
            // Layout pointer is not yet fixed up - we need to apply offset to access it
            const old_layout_addr = layouts.UNTAG(tup.layout);
            if (old_layout_addr != 0) {
                // Apply data offset to get actual layout address
                const layout: *layouts.TupleLayout = @ptrFromInt(old_layout_addr +% data_offset);
                break :blk @sizeOf(layouts.Tuple) + layouts.untagFixnumUnsigned(layout.size) * @sizeOf(Cell);
            }
            break :blk @sizeOf(layouts.Tuple);
        },
        .quotation => @sizeOf(layouts.Quotation),
        .word => @sizeOf(layouts.Word),
        .wrapper => @sizeOf(layouts.Wrapper),
        .float => @sizeOf(layouts.BoxedFloat),
        .alien => @sizeOf(layouts.Alien),
        .dll => @sizeOf(layouts.Dll),
        .callstack => blk: {
            const cs: *layouts.Callstack = @ptrCast(obj);
            break :blk @sizeOf(layouts.Callstack) + layouts.untagFixnumUnsigned(cs.length);
        },
        .fixnum, .f => @sizeOf(layouts.Object), // Should not appear as heap objects
    };
}

// Get a parameter from a code block's parameters array
fn getParameter(block: *CodeBlock, param_index: Cell) Cell {
    std.debug.assert(block.parameters != layouts.false_object);
    std.debug.assert(layouts.hasTag(block.parameters, .array));
    const params: *const layouts.Array = @ptrFromInt(layouts.UNTAG(block.parameters));
    std.debug.assert(param_index < layouts.untagFixnumUnsigned(params.capacity));
    return params.data()[param_index];
}

fn resolveDlsym(block: *CodeBlock, param_index: Cell) Cell {
    std.debug.assert(block.parameters != layouts.false_object);
    std.debug.assert(layouts.hasTag(block.parameters, .array));
    const params: *const layouts.Array = @ptrFromInt(layouts.UNTAG(block.parameters));
    std.debug.assert(param_index + 1 < layouts.untagFixnumUnsigned(params.capacity));
    return code_blocks_mod.computeDlsymAddress(params, param_index);
}

// Extract the symbol name from an alien (or byte-array) containing a C string
pub fn extractSymbolName(alien_or_ba: Cell) [:0]const u8 {
    const tag = layouts.typeTag(alien_or_ba);

    switch (tag) {
        .byte_array => {
            const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(alien_or_ba));
            // Validate capacity is a tagged fixnum
            if (!layouts.hasTag(ba.capacity, .fixnum)) {
                return "";
            }
            const len = layouts.untagFixnumUnsigned(ba.capacity);
            if (len == 0) return "";
            const data = ba.data();
            // Find null terminator
            var end: usize = 0;
            while (end < len and data[end] != 0) : (end += 1) {}
            const slice = data[0..end];
            return @ptrCast(slice);
        },
        .alien => {
            const alien: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(alien_or_ba));
            // The address field contains the computed address
            if (alien.address == 0) return "";
            const ptr: [*:0]const u8 = @ptrFromInt(alien.address);
            return std.mem.sliceTo(ptr, 0);
        },
        else => return "",
    }
}

// Relocation types, classes, entries, and CodeBlock are defined in code_blocks.zig
const RelocationType = code_blocks_mod.RelocationType;
const RelocationClass = code_blocks_mod.RelocationClass;
const RelocationEntry = code_blocks_mod.RelocationEntry;
pub const CodeBlock = code_blocks_mod.CodeBlock;
fn loadRelocValue(pointer: Cell, rel_class: RelocationClass, relative_to: Cell) Cell {
    const operand = code_blocks_mod.InstructionOperand.atPointer(pointer, rel_class);
    return @bitCast(operand.loadValueRelative(relative_to));
}

fn storeRelocValue(pointer: Cell, rel_class: RelocationClass, value: Cell) void {
    var operand = code_blocks_mod.InstructionOperand.atPointer(pointer, rel_class);
    operand.storeValue(@bitCast(value));
}

inline fn shiftDataPointer(ptr: Cell, data_delta: Cell) Cell {
    const type_tag = layouts.TAG(ptr);
    if (type_tag >= @backingInt(layouts.TypeTag.array) and type_tag <= @backingInt(layouts.TypeTag.dll)) {
        return layouts.RETAG(layouts.UNTAG(ptr) +% data_delta, type_tag);
    }
    return ptr;
}

const SaveShiftSlotFixup = struct {
    delta: Cell,
    pub fn visitSlot(self: *@This(), slot: *Cell) void {
        if (!layouts.isImmediate(slot.*)) {
            slot.* = shiftDataPointer(slot.*, self.delta);
        }
    }
};

fn shiftCodeBlockEmbeddedLiterals(block: *CodeBlock, data_delta: Cell) void {
    if (block.relocation == layouts.false_object) return;
    const reloc_ptr = layouts.UNTAG(block.relocation);
    if (reloc_ptr == 0) return;

    const rel_array: *const layouts.ByteArray = @ptrFromInt(reloc_ptr);
    const entry_count = layouts.untagFixnumUnsigned(rel_array.capacity) / @sizeOf(RelocationEntry);
    if (entry_count == 0) return;

    const entries: [*]const RelocationEntry = @ptrCast(@alignCast(rel_array.data()));
    const entry_point = block.entryPoint();
    for (0..entry_count) |i| {
        const entry = entries[i];
        if (entry.getType() == .literal) {
            const rel_class = entry.getClass();
            const pointer = entry_point + entry.getOffset();
            const old_value = loadRelocValue(pointer, rel_class, pointer);
            if (!layouts.isImmediate(old_value)) {
                const new_value = shiftDataPointer(old_value, data_delta);
                if (new_value != old_value) {
                    storeRelocValue(pointer, rel_class, new_value);
                }
            }
        }
    }
}

fn shiftCodeHeapForSave(heap_code: *vm_mod.CodeHeap, code_size: Cell, data_delta: Cell) void {
    if (code_size == 0) return;
    var scope = jit_protect.Scope.init();
    defer scope.deinit();

    var current = heap_code.code_start;
    const code_end = heap_code.code_start + code_size;
    while (current < code_end) {
        const block = CodeBlock.fromAddress(current);
        const block_size = block.size();
        if (block_size == 0) break;
        if (!block.isFree()) {
            // Shift embedded literals first while block.relocation still points to live memory.
            if (!heap_code.isBlockUninitialized(block)) {
                shiftCodeBlockEmbeddedLiterals(block, data_delta);
            }
            if (!layouts.isImmediate(block.owner)) block.owner = shiftDataPointer(block.owner, data_delta);
            if (!layouts.isImmediate(block.parameters)) block.parameters = shiftDataPointer(block.parameters, data_delta);
            if (!layouts.isImmediate(block.relocation)) block.relocation = shiftDataPointer(block.relocation, data_delta);
        }
        current += block_size;
    }
}

fn unshiftCodeHeapAfterSave(heap_code: *vm_mod.CodeHeap, code_size: Cell, data_delta: Cell) void {
    if (code_size == 0) return;
    const neg_delta = @as(Cell, 0) -% data_delta;
    {
        var scope = jit_protect.Scope.init();
        defer scope.deinit();

        var current = heap_code.code_start;
        const code_end = heap_code.code_start + code_size;
        while (current < code_end) {
            const block = CodeBlock.fromAddress(current);
            const block_size = block.size();
            if (block_size == 0) break;
            if (!block.isFree()) {
                // Restore block.relocation first so shiftCodeBlockEmbeddedLiterals reads live memory.
                if (!layouts.isImmediate(block.owner)) block.owner = shiftDataPointer(block.owner, neg_delta);
                if (!layouts.isImmediate(block.parameters)) block.parameters = shiftDataPointer(block.parameters, neg_delta);
                if (!layouts.isImmediate(block.relocation)) block.relocation = shiftDataPointer(block.relocation, neg_delta);
                if (!heap_code.isBlockUninitialized(block)) {
                    shiftCodeBlockEmbeddedLiterals(block, neg_delta);
                }
            }
            current += block_size;
        }
    }
    icache.flushICache(heap_code.code_start, code_size);
}

fn shiftObjectSlotsForSave(
    obj: *layouts.Object,
    obj_type: layouts.TypeTag,
    heap_code: *vm_mod.CodeHeap,
    data_delta: Cell,
    layout_translate_delta: Cell,
) void {
    switch (obj_type) {
        .array => {
            const arr: *layouts.Array = @ptrCast(obj);
            if (!layouts.hasTag(arr.capacity, .fixnum)) return;
            const cap = layouts.untagFixnumUnsigned(arr.capacity);
            const arr_data = arr.data();
            for (0..cap) |i| {
                if (!layouts.isImmediate(arr_data[i])) {
                    arr_data[i] = shiftDataPointer(arr_data[i], data_delta);
                }
            }
        },
        .tuple => {
            const tup: *layouts.Tuple = @ptrCast(obj);
            const old_layout_addr = layouts.UNTAG(tup.layout);
            var slot_count: Cell = 0;
            if (old_layout_addr != 0) {
                const layout: *const layouts.TupleLayout = @ptrFromInt(old_layout_addr +% layout_translate_delta);
                slot_count = layouts.untagFixnumUnsigned(layout.size);
            }
            if (!layouts.isImmediate(tup.layout)) {
                tup.layout = shiftDataPointer(tup.layout, data_delta);
            }
            const data = tup.data();
            for (0..slot_count) |i| {
                if (!layouts.isImmediate(data[i])) {
                    data[i] = shiftDataPointer(data[i], data_delta);
                }
            }
        },
        .word => {
            const w: *layouts.Word = @ptrCast(obj);
            if (!layouts.isImmediate(w.name)) w.name = shiftDataPointer(w.name, data_delta);
            if (!layouts.isImmediate(w.vocabulary)) w.vocabulary = shiftDataPointer(w.vocabulary, data_delta);
            if (!layouts.isImmediate(w.def)) w.def = shiftDataPointer(w.def, data_delta);
            if (!layouts.isImmediate(w.props)) w.props = shiftDataPointer(w.props, data_delta);
            if (!layouts.isImmediate(w.pic_def)) w.pic_def = shiftDataPointer(w.pic_def, data_delta);
            if (!layouts.isImmediate(w.pic_tail_def)) w.pic_tail_def = shiftDataPointer(w.pic_tail_def, data_delta);
            if (!layouts.isImmediate(w.subprimitive)) w.subprimitive = shiftDataPointer(w.subprimitive, data_delta);
        },
        .quotation => {
            const q: *layouts.Quotation = @ptrCast(obj);
            if (!layouts.isImmediate(q.array)) q.array = shiftDataPointer(q.array, data_delta);
            if (!layouts.isImmediate(q.cached_effect)) q.cached_effect = shiftDataPointer(q.cached_effect, data_delta);
        },
        .wrapper => {
            const w: *layouts.Wrapper = @ptrCast(obj);
            if (!layouts.isImmediate(w.object)) w.object = shiftDataPointer(w.object, data_delta);
        },
        .string => {
            const s: *layouts.String = @ptrCast(obj);
            if (!layouts.isImmediate(s.aux)) s.aux = shiftDataPointer(s.aux, data_delta);
        },
        .alien => {
            const a: *layouts.Alien = @ptrCast(obj);
            if (!layouts.isImmediate(a.base)) a.base = shiftDataPointer(a.base, data_delta);
            if (!layouts.isImmediate(a.expired)) a.expired = shiftDataPointer(a.expired, data_delta);
        },
        .dll => {
            const d: *layouts.Dll = @ptrCast(obj);
            if (!layouts.isImmediate(d.path)) d.path = shiftDataPointer(d.path, data_delta);
        },
        .callstack => {
            var fixup = SaveShiftSlotFixup{ .delta = data_delta };
            slot_visitor.visitCallstackObjectRoots(SaveShiftSlotFixup, &fixup, heap_code, @ptrCast(obj));
        },
        .bignum, .byte_array, .float, .fixnum, .f => {},
    }
}

const SavedDllHandle = struct {
    dll: *layouts.Dll,
    handle: ?*anyopaque,
};

// Save the current heap to an image file
pub fn saveImage(vm: *vm_mod.FactorVM, temp_path: [:0]const u8, final_path: [:0]const u8, then_die: bool) !bool {
    // Get heap information - cast from opaque pointers to real types
    const heap_data_ptr = vm.data orelse return error.AllocationFailed;
    const heap_data: *data_heap.DataHeap = @ptrCast(@alignCast(heap_data_ptr));
    const heap_code = vm.code orelse return error.AllocationFailed;

    // Create image header
    var header: ImageHeader = std.mem.zeroes(ImageHeader);
    header.magic = image_magic;
    header.version = image_version;

    // Data heap info - use tenured space (v4 escape mode matching C++ save_image)
    const tenured_start = heap_data.tenured.start;
    const data_size = heap_data.tenured.usedBytes();
    header.data_relocation_base = tenured_start;
    header.data_size = 0; // !version4_escape
    header.reserved_1 = data_size; // escaped_data_size
    header.reserved_2 = data_size; // compressed_data_size
    header.reserved_4 = 0;

    // Code heap info
    // Use codeHeapExtent() instead of occupiedSpace() because the Zig VM does
    // not compact the code heap, so free blocks may be interleaved among
    // occupied ones. occupiedSpace() sums only non-free bytes, but we need the
    // full byte range up to the last occupied block so the image includes any
    // free blocks in the middle that the code heap walker will traverse.
    header.code_relocation_base = heap_code.code_start;
    const code_size = heap_code.codeHeapExtent();
    header.code_size = code_size;
    header.reserved_3 = code_size; // compressed_code_size

    // Copy only persistent special objects (matching C++ save_image)
    for (0..objects.special_object_count) |i| {
        header.special_objects[i] = if (objects.isSaveSpecial(i))
            vm.vm_asm.special_objects[i]
        else
            layouts.false_object;
    }

    // Open temporary file for writing before mutating heaps
    const file = io_mod.safeFopen(temp_path, "wb") catch {
        return false;
    };
    var file_open = true;
    defer if (file_open) {
        // Preserve the write error for the caller while releasing the stream.
        const saved_errno = io_mod.getErrno();
        io_mod.safeFclose(file) catch {};
        io_mod.setErrno(saved_errno);
    };

    var newly_expired_aliens: std.ArrayListUnmanaged(*layouts.Alien) = .empty;
    defer newly_expired_aliens.deinit(vm.allocator);
    var saved_dll_handles: std.ArrayListUnmanaged(SavedDllHandle) = .empty;
    defer saved_dll_handles.deinit(vm.allocator);

    var pre_fix = false;
    var data_delta: Cell = 0;

    if (data_size > 0) {
        pre_fix = true;
        header.reserved_4 = image_flag_pre_fixed;
        if (preferred_data_heap_base != 0) {
            data_delta = preferred_data_heap_base -% tenured_start;
            header.data_relocation_base = preferred_data_heap_base;
        }

        if (data_delta != 0) {
            for (&header.special_objects) |*slot| {
                if (!layouts.isImmediate(slot.*)) {
                    slot.* = shiftDataPointer(slot.*, data_delta);
                }
            }

            shiftCodeHeapForSave(heap_code, code_size, data_delta);

            const shifted_canonical_true = header.special_objects[@backingInt(objects.SpecialObject.canonical_true)];
            var current = tenured_start;
            const data_end = tenured_start + data_size;
            while (current < data_end) {
                const obj: *layouts.Object = @ptrFromInt(current);
                if (obj.isFree()) {
                    const free_size = obj.header & ~@as(Cell, 7);
                    if (free_size == 0) break;
                    current += free_size;
                    continue;
                }
                const obj_type = obj.getType();
                const size = objectSize(obj, obj_type, 0);

                if (obj_type == .alien) {
                    const a: *layouts.Alien = @ptrCast(obj);
                    if (!then_die and a.base == layouts.false_object and a.expired == layouts.false_object) {
                        newly_expired_aliens.append(vm.allocator, a) catch {};
                    }
                }
                shiftObjectSlotsForSave(obj, obj_type, heap_code, data_delta, 0);
                switch (obj_type) {
                    .alien => {
                        const a: *layouts.Alien = @ptrCast(obj);
                        if (a.base != layouts.false_object) {
                            a.updateAddress();
                        } else {
                            a.expired = shifted_canonical_true;
                        }
                    },
                    .dll => {
                        const d: *layouts.Dll = @ptrCast(obj);
                        if (!then_die) {
                            saved_dll_handles.append(vm.allocator, .{ .dll = d, .handle = d.handle }) catch {};
                        }
                        d.handle = alien_prims.dll_unopened_sentinel;
                    },
                    else => {},
                }
                current += layouts.alignCell(size, layouts.data_alignment);
            }
        } else {
            const canonical_true = header.special_objects[@backingInt(objects.SpecialObject.canonical_true)];
            var current = tenured_start;
            const data_end = tenured_start + data_size;
            while (current < data_end) {
                const obj: *layouts.Object = @ptrFromInt(current);
                if (obj.isFree()) {
                    const free_size = obj.header & ~@as(Cell, 7);
                    if (free_size == 0) break;
                    current += free_size;
                    continue;
                }
                const obj_type = obj.getType();
                const size = objectSize(obj, obj_type, 0);
                switch (obj_type) {
                    .alien => {
                        const a: *layouts.Alien = @ptrCast(obj);
                        if (a.base == layouts.false_object) {
                            if (!then_die and a.expired == layouts.false_object) {
                                newly_expired_aliens.append(vm.allocator, a) catch {};
                            }
                            a.expired = canonical_true;
                        }
                    },
                    .dll => {
                        const d: *layouts.Dll = @ptrCast(obj);
                        if (!then_die) {
                            saved_dll_handles.append(vm.allocator, .{ .dll = d, .handle = d.handle }) catch {};
                        }
                        d.handle = alien_prims.dll_unopened_sentinel;
                    },
                    else => {},
                }
                current += layouts.alignCell(size, layouts.data_alignment);
            }
        }
    }

    // Always restore live heaps before returning when !then_die (even on write error).
    defer if (pre_fix and !then_die) {
        if (data_delta != 0) {
            const neg_delta = @as(Cell, 0) -% data_delta;
            var current = tenured_start;
            const data_end = tenured_start + data_size;
            while (current < data_end) {
                const obj: *layouts.Object = @ptrFromInt(current);
                if (obj.isFree()) {
                    const free_size = obj.header & ~@as(Cell, 7);
                    if (free_size == 0) break;
                    current += free_size;
                    continue;
                }
                const obj_type = obj.getType();
                const size = objectSize(obj, obj_type, neg_delta);
                shiftObjectSlotsForSave(obj, obj_type, heap_code, neg_delta, neg_delta);
                if (obj_type == .alien) {
                    const a: *layouts.Alien = @ptrCast(obj);
                    if (a.base != layouts.false_object) {
                        a.updateAddress();
                    }
                }
                current += layouts.alignCell(size, layouts.data_alignment);
            }

            unshiftCodeHeapAfterSave(heap_code, code_size, data_delta);
        }

        for (newly_expired_aliens.items) |a| {
            a.expired = layouts.false_object;
        }
        for (saved_dll_handles.items) |entry| {
            entry.dll.handle = entry.handle;
        }
    };

    // Write header
    const header_bytes = std.mem.asBytes(&header);
    _ = io_mod.safeFwrite(@ptrCast(header_bytes.ptr), 1, header_bytes.len, file) catch {
        return false;
    };

    // Write data heap
    if (data_size > 0) {
        const data_ptr: [*]const u8 = @ptrFromInt(tenured_start);
        _ = io_mod.safeFwrite(@ptrCast(data_ptr), 1, data_size, file) catch {
            return false;
        };
    }

    // Write code heap
    if (code_size > 0) {
        const code_ptr: [*]const u8 = @ptrFromInt(heap_code.code_start);
        _ = io_mod.safeFwrite(@ptrCast(code_ptr), 1, code_size, file) catch {
            return false;
        };
    }

    // Closing flushes buffered writes and releases Windows' open-file handle.
    // Do not publish an image whose final buffered write failed.
    file_open = false;
    io_mod.safeFclose(file) catch return false;

    // Move temp file to final location
    const C = struct {
        extern "c" fn rename([*:0]const u8, [*:0]const u8) c_int;
    };
    if (C.rename(temp_path, final_path) != 0) {
        return false;
    }

    return true;
}
