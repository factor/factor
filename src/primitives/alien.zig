const std = @import("std");
const builtin = @import("builtin");
const platform = @import("../platform.zig");

const bignum = @import("../bignum.zig");
const code_blocks = @import("../code_blocks.zig");
const float_mod = @import("../float.zig");
const layouts = @import("../layouts.zig");
const math_mod = @import("../fixnum.zig");
const vm_mod = @import("../vm.zig");

const Cell = layouts.Cell;
const Fixnum = layouts.Fixnum;
const FactorVM = vm_mod.FactorVM;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

fn toFixnum(vm: *FactorVM, tagged: Cell) Fixnum {
    const tag = layouts.typeTag(tagged);
    switch (tag) {
        .fixnum => {
            return layouts.untagFixnum(tagged);
        },
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(tagged));
            return bignum.toFixnum(bn);
        },
        else => vm.typeError(.fixnum, tagged),
    }
}

pub var null_dll: ?*anyopaque = null;

// Sentinel stored in Dll.handle in saved images for lazy dlopen on first use.
pub const dll_unopened_sentinel: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));

fn dlopenByteArray(path_ba: *const layouts.ByteArray) ?*anyopaque {
    const path_len = layouts.untagFixnumUnsigned(path_ba.capacity);
    const path_data = path_ba.data();
    var rtld_mode: platform.RTLD = .{};
    rtld_mode.LAZY = true;
    rtld_mode.GLOBAL = true;

    var stack_buf: [1026]u8 align(2) = undefined;
    if (path_len + 2 <= stack_buf.len) {
        @memcpy(stack_buf[0..path_len], path_data[0..path_len]);
        stack_buf[path_len] = 0;
        stack_buf[path_len + 1] = 0; // UTF-16LE 2-byte NUL on Windows
        return platform.dlopen(@ptrCast(&stack_buf), rtld_mode);
    }

    const alloc_len = std.math.add(usize, path_len, 2) catch return null;
    const heap_buf = std.heap.c_allocator.alignedAlloc(u8, .@"2", alloc_len) catch return null;
    defer std.heap.c_allocator.free(heap_buf);
    @memcpy(heap_buf[0..path_len], path_data[0..path_len]);
    heap_buf[path_len] = 0;
    heap_buf[path_len + 1] = 0;
    return platform.dlopen(@ptrCast(heap_buf.ptr), rtld_mode);
}

pub fn ensureDllOpen(dll: *layouts.Dll) void {
    if (dll.handle != dll_unopened_sentinel) return;
    dll.handle = null;
    if (dll.path != layouts.false_object and layouts.hasTag(dll.path, .byte_array)) {
        const path_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(dll.path));
        dll.handle = dlopenByteArray(path_ba);
        // A newly opened RTLD_GLOBAL library can change what a symbol resolves to.
        if (dll.handle != null) code_blocks.clearDlsymCache();
    }
}

pub fn initFfi() void {
    var rtld_mode: platform.RTLD = .{};
    rtld_mode.LAZY = true;

    // Pre-load libm so dlsym(NULL, "pow") etc. work at runtime.
    // Zig statically resolves math builtins, so libm isn't in NEEDED — load it explicitly.
    var global_mode = rtld_mode;
    global_mode.GLOBAL = true;
    if (builtin.os.tag == .linux) _ = platform.dlopen("libm.so.6", global_mode);

    null_dll = platform.dlopen(null, rtld_mode);
}

// --- Alien/FFI Primitives ---

// Get a pinned alien's address (alien with base == f)
fn pinnedAlienOffset(vm: *FactorVM, obj: Cell) ?[*]u8 {
    switch (@as(layouts.TypeTag, @fromBackingInt(@intCast(layouts.TAG(obj))))) {
        .alien => {
            const alien: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(obj));
            if (alien.expired != layouts.false_object) {
                vm.expiredError(obj);
            }
            if (alien.base != layouts.false_object) {
                vm.typeError(.alien, obj);
            }
            return @ptrFromInt(alien.address);
        },
        .f => return null,
        else => {
            vm.typeError(.alien, obj);
        },
    }
}

pub export fn primitive_alien_address(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const obj = vm.peek();
    switch (@as(layouts.TypeTag, @fromBackingInt(@intCast(layouts.TAG(obj))))) {
        .alien => {
            const alien: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(obj));
            if (alien.expired != layouts.false_object) {
                vm.expiredError(obj);
            }
            if (alien.base != layouts.false_object) {
                // A non-pinned (displaced) alien has no stable address.
                // Matches C++ pinned_alien_offset: type_error(ALIEN_TYPE, obj).
                vm.typeError(.alien, obj);
            }
            const max_fixnum: Cell = @intCast(std.math.maxInt(Fixnum) >> @intCast(layouts.tag_bits));
            if (alien.address <= max_fixnum) {
                vm.replace(layouts.tagFixnum(@intCast(alien.address)));
            } else {
                vm.replace(math_mod.fromUnsignedCell(vm, alien.address));
            }
        },
        .f => {
            vm.replace(layouts.tagFixnum(0));
        },
        else => {
            vm.typeError(.alien, obj);
        },
    }
}

pub export fn primitive_displaced_alien(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( displacement alien -- displaced-alien )
    const alien = vm.pop();
    const displacement_cell = vm.pop();

    // Displacement may be a fixnum or a bignum (C++ uses to_cell). The old
    // fixnum-only path silently dropped bignum displacements to 0.
    const displacement: Cell = math_mod.toUnsignedCell(vm, displacement_cell);

    // Validate alien type - must be byte_array, alien, or f (false)
    const tag = layouts.typeTag(alien);
    if (tag != .byte_array and
        tag != .alien and
        alien != layouts.false_object)
    {
        vm.typeError(.alien, alien);
    }

    // If displacement is 0, return original
    if (displacement == 0) {
        vm.push(alien);
        return;
    }

    // Fast path for pinned alien (base == f): no GC rooting needed.
    if (alien == layouts.false_object) {
        vm.push(vm.allotPinnedAlien(displacement));
        return;
    }

    // Root the alien before potential GC from allocation
    var rooted_alien = alien;
    vm.data_roots.appendAssumeCapacity(&rooted_alien);
    defer _ = vm.data_roots.pop();

    const tagged = vm.allotObject(.alien, @sizeOf(layouts.Alien)) orelse
        vm.memoryError();
    const new_alien: *layouts.Alien = @ptrFromInt(layouts.UNTAG(tagged));

    // Use rooted_alien which may have been updated by GC
    if (layouts.hasTag(rooted_alien, .alien)) {
        const src_alien: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(rooted_alien));
        new_alien.base = src_alien.base;
        new_alien.expired = src_alien.expired;
        // Negative offsets arrive as unsigned cells. Pointer arithmetic wraps
        // modulo the cell width, just as in the C++ VM.
        new_alien.displacement = src_alien.displacement +% displacement;
    } else {
        new_alien.base = rooted_alien;
        new_alien.expired = layouts.false_object;
        new_alien.displacement = displacement;
    }

    new_alien.updateAddress();
    vm.push(tagged);
}

test "displaced alien accepts negative offsets from a pinned address" {
    const vm = try FactorVM.init(std.testing.allocator);
    const heap = try @import("../data_heap.zig").DataHeap.init(std.testing.allocator, 4096, 4096, 8192);
    defer heap.deinit();
    defer vm.deinit();
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    vm.setDataHeap(heap);

    vm.push(layouts.tagFixnum(-1));
    vm.push(vm.allotAlien(layouts.false_object, 4096));
    primitive_displaced_alien(&vm.vm_asm);
    const result: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(vm.pop()));
    try std.testing.expectEqual(@as(Cell, 4095), result.displacement);
    try std.testing.expectEqual(@as(Cell, 4095), result.address);

    const base = vm.allotByteArray(8);
    vm.push(layouts.tagFixnum(-1));
    vm.push(base);
    primitive_displaced_alien(&vm.vm_asm);
    const displaced: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(vm.pop()));
    try std.testing.expectEqual(layouts.UNTAG(base) + @sizeOf(layouts.ByteArray) - 1, displaced.address);
}

// Helper to pop alien pointer with offset
// Stack effect: ( alien offset -- )
// Returns a valid pointer or raises a Factor-level memory error (never returns null).
inline fn alienPointer(vm: *FactorVM) [*]u8 {
    const offset_cell = vm.pop();
    const offset: Fixnum = if (layouts.hasTag(offset_cell, .fixnum))
        @bitCast(layouts.untagFixnumFast(offset_cell))
    else
        @call(.never_inline, toFixnum, .{ vm, offset_cell });
    const obj = vm.pop();
    if (vm.alienOffset(obj)) |ptr| {
        const addr = @intFromPtr(ptr) +% @as(usize, @bitCast(offset));
        return @ptrFromInt(addr);
    }
    vm.generalError(.memory, layouts.tagFixnum(0), layouts.false_object);
}

inline fn alienIntGetter(comptime T: type, vm_asm: *VMAssemblyFields) void {
    const vm = vm_asm.getVM();
    const ptr = alienPointer(vm);
    const value = @as(*align(1) const T, @ptrCast(ptr)).*;
    if (@bitSizeOf(T) < 32) {
        vm.push(layouts.tagFixnum(@intCast(value)));
    } else if (T == i32 or T == i64) {
        vm.push(math_mod.fromSignedCell(vm, value));
    } else if (T == u32) {
        vm.push(math_mod.fromUnsignedCell(vm, value));
    } else if (T == u64) {
        vm.push(math_mod.fromUnsigned64(vm, value));
    } else {
        @compileError("unsupported alien integer type");
    }
}

inline fn alienIntSetter(comptime T: type, vm_asm: *VMAssemblyFields) void {
    const vm = vm_asm.getVM();
    const ptr = alienPointer(vm);
    const value_cell = vm.pop();
    const typed_ptr: *align(1) T = @ptrCast(ptr);
    if (@bitSizeOf(T) <= 32) {
        const value: Fixnum = if (layouts.hasTag(value_cell, .fixnum))
            layouts.untagFixnum(value_cell)
        else
            @call(.never_inline, toFixnum, .{ vm, value_cell });
        if (@typeInfo(T).int.signedness == .signed) {
            typed_ptr.* = @truncate(value);
        } else {
            typed_ptr.* = @truncate(@as(u64, @bitCast(@as(i64, value))));
        }
    } else {
        const value = math_mod.toSignedCell(vm, value_cell);
        typed_ptr.* = if (T == i64) value else @bitCast(value);
    }
}

inline fn alienFloatGetter(comptime T: type, vm_asm: *VMAssemblyFields) void {
    const vm = vm_asm.getVM();
    const ptr = alienPointer(vm);
    const value: f64 = @floatCast(@as(*align(1) const T, @ptrCast(ptr)).*);
    const boxed = float_mod.allocBoxedFloat(vm, value) catch vm.memoryError();
    vm.push(@intFromPtr(boxed) | @backingInt(layouts.TypeTag.float));
}

inline fn alienFloatSetter(comptime T: type, vm_asm: *VMAssemblyFields) void {
    const vm = vm_asm.getVM();
    const ptr = alienPointer(vm);
    const value_cell = vm.pop();
    vm.checkTag(value_cell, .float);
    const boxed: *const layouts.BoxedFloat = @ptrFromInt(layouts.UNTAG(value_cell));
    @as(*align(1) T, @ptrCast(ptr)).* = @floatCast(boxed.n);
}

pub export fn primitive_alien_signed_1(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(i8, vm_asm);
}
pub export fn primitive_set_alien_signed_1(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(i8, vm_asm);
}
pub export fn primitive_alien_signed_2(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(i16, vm_asm);
}
pub export fn primitive_set_alien_signed_2(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(i16, vm_asm);
}
pub export fn primitive_alien_signed_4(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(i32, vm_asm);
}
pub export fn primitive_set_alien_signed_4(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(i32, vm_asm);
}
pub export fn primitive_alien_signed_8(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(i64, vm_asm);
}
pub export fn primitive_set_alien_signed_8(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(i64, vm_asm);
}

pub export fn primitive_alien_unsigned_1(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(u8, vm_asm);
}
pub export fn primitive_set_alien_unsigned_1(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(u8, vm_asm);
}
pub export fn primitive_alien_unsigned_2(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(u16, vm_asm);
}
pub export fn primitive_set_alien_unsigned_2(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(u16, vm_asm);
}
pub export fn primitive_alien_unsigned_4(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(u32, vm_asm);
}
pub export fn primitive_set_alien_unsigned_4(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(u32, vm_asm);
}
pub export fn primitive_alien_unsigned_8(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntGetter(u64, vm_asm);
}
pub export fn primitive_set_alien_unsigned_8(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienIntSetter(u64, vm_asm);
}

pub export fn primitive_alien_float(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienFloatGetter(f32, vm_asm);
}
pub export fn primitive_set_alien_float(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienFloatSetter(f32, vm_asm);
}
pub export fn primitive_alien_double(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienFloatGetter(f64, vm_asm);
}
pub export fn primitive_set_alien_double(vm_asm: *VMAssemblyFields) callconv(.c) void {
    alienFloatSetter(f64, vm_asm);
}

pub export fn primitive_alien_cell(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ptr = alienPointer(vm);
    const value = @as(*align(1) const Cell, @ptrCast(ptr)).*;
    if (value == 0) {
        vm.push(layouts.false_object);
        return;
    }
    vm.push(vm.allotPinnedAlien(value));
}

pub export fn primitive_set_alien_cell(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ptr = alienPointer(vm);
    const value_cell = vm.pop();
    const typed_ptr: *align(1) Cell = @ptrCast(ptr);
    if (pinnedAlienOffset(vm, value_cell)) |alien_ptr| {
        typed_ptr.* = @intFromPtr(alien_ptr);
    } else {
        typed_ptr.* = 0;
    }
}

// Signed/unsigned cell primitives — read/write cell-sized integers (not alien pointers).
pub const primitive_alien_signed_cell = if (@sizeOf(Cell) == 4) primitive_alien_signed_4 else primitive_alien_signed_8;
pub const primitive_set_alien_signed_cell = if (@sizeOf(Cell) == 4) primitive_set_alien_signed_4 else primitive_set_alien_signed_8;
pub const primitive_alien_unsigned_cell = if (@sizeOf(Cell) == 4) primitive_alien_unsigned_4 else primitive_alien_unsigned_8;
pub const primitive_set_alien_unsigned_cell = if (@sizeOf(Cell) == 4) primitive_set_alien_unsigned_4 else primitive_set_alien_unsigned_8;

comptime {
    @export(&primitive_alien_signed_cell, .{ .name = "primitive_alien_signed_cell", .linkage = .strong });
    @export(&primitive_set_alien_signed_cell, .{ .name = "primitive_set_alien_signed_cell", .linkage = .strong });
    @export(&primitive_alien_unsigned_cell, .{ .name = "primitive_alien_unsigned_cell", .linkage = .strong });
    @export(&primitive_set_alien_unsigned_cell, .{ .name = "primitive_set_alien_unsigned_cell", .linkage = .strong });
}

test "alien integer cells use native width without overwriting the next cell" {
    const vm = try FactorVM.init(std.testing.allocator);
    const heap = try @import("../data_heap.zig").DataHeap.init(std.testing.allocator, 4096, 4096, 8192);
    defer heap.deinit();
    defer vm.deinit();
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    vm.setDataHeap(heap);

    var cells = [_]Cell{ std.math.maxInt(Cell), 0x5a5a5a5a };
    const address = @intFromPtr(&cells[0]);
    vm.push(vm.allotAlien(layouts.false_object, address));
    vm.push(layouts.tagFixnum(0));
    primitive_alien_unsigned_cell(&vm.vm_asm);
    try std.testing.expectEqual(std.math.maxInt(Cell), math_mod.toUnsignedCell(vm, vm.pop()));

    vm.push(vm.allotAlien(layouts.false_object, address));
    vm.push(layouts.tagFixnum(0));
    primitive_alien_signed_cell(&vm.vm_asm);
    try std.testing.expectEqual(@as(i64, -1), math_mod.toSignedCell(vm, vm.pop()));

    inline for (.{ primitive_set_alien_signed_cell, primitive_set_alien_unsigned_cell }) |setter| {
        vm.push(layouts.tagFixnum(-23));
        vm.push(vm.allotAlien(layouts.false_object, address));
        vm.push(layouts.tagFixnum(0));
        setter(&vm.vm_asm);
        try std.testing.expectEqual(@as(Cell, @bitCast(@as(Fixnum, -23))), cells[0]);
        try std.testing.expectEqual(@as(Cell, 0x5a5a5a5a), cells[1]);
    }
}

pub export fn primitive_dlopen(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const path_cell = vm.pop();

    vm.checkTag(path_cell, .byte_array);

    const path_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(path_cell));
    const handle = dlopenByteArray(path_ba);

    // A newly opened RTLD_GLOBAL library can change what a symbol resolves to.
    if (handle != null) code_blocks.clearDlsymCache();

    // Root the path byte-array across the dll allocation: allotObject can GC and
    // move it, and it is no longer referenced from the data stack after the pop
    // above, so storing the pre-allocation pointer would dangle (matches the C++
    // data_root<byte_array> path in vm/alien.cpp).
    var rooted_path = path_cell;
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&rooted_path);
    defer _ = vm.data_roots.pop();

    const tagged = vm.allotObject(.dll, @sizeOf(layouts.Dll)) orelse {
        if (handle) |h| _ = platform.dlclose(h);
        vm.memoryError();
    };
    const dll: *layouts.Dll = @ptrFromInt(layouts.UNTAG(tagged));
    dll.path = rooted_path;
    dll.handle = handle;
    vm.push(tagged);
}

pub export fn primitive_dlsym(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const library_cell = vm.pop();
    const name_cell = vm.peek();

    vm.checkTag(name_cell, .byte_array);

    const name_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(name_cell));
    const name_len = layouts.untagFixnumUnsigned(name_ba.capacity);
    const name_data = name_ba.data();

    var stack_buf: [256]u8 = undefined;
    var heap_buf: ?[]u8 = null;
    defer if (heap_buf) |b| std.heap.c_allocator.free(b);

    const c_name_slice: []u8 = if (name_len < stack_buf.len)
        stack_buf[0 .. name_len + 1]
    else blk: {
        const alloc_len = std.math.add(usize, name_len, 1) catch {
            vm.replace(layouts.false_object);
            return;
        };
        const b = std.heap.c_allocator.alloc(u8, alloc_len) catch {
            vm.replace(layouts.false_object);
            return;
        };
        heap_buf = b;
        break :blk b;
    };
    @memcpy(c_name_slice[0..name_len], name_data[0..name_len]);
    c_name_slice[name_len] = 0;

    const sym_addr: ?*anyopaque = blk: {
        if (library_cell == layouts.false_object) {
            const name_slice = std.mem.sliceTo(c_name_slice[0..name_len], 0);
            if (@import("../primitives.zig").lookupInternalSymbol(name_slice)) |addr| {
                break :blk @ptrFromInt(addr);
            }
            break :blk platform.dlsym(null_dll, @ptrCast(c_name_slice.ptr));
        }
        vm.checkTag(library_cell, .dll);
        const dll: *layouts.Dll = @ptrFromInt(layouts.UNTAG(library_cell));
        ensureDllOpen(dll);
        if (dll.handle == null) break :blk null;
        break :blk platform.dlsym(dll.handle, @ptrCast(c_name_slice.ptr));
    };

    if (heap_buf) |b| {
        std.heap.c_allocator.free(b);
        heap_buf = null;
    }

    if (sym_addr) |addr| {
        vm.replace(vm.allotPinnedAlien(@intFromPtr(addr)));
    } else {
        vm.replace(layouts.false_object);
    }
}

pub export fn primitive_dlclose(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const dll_cell = vm.pop();

    vm.checkTag(dll_cell, .dll);

    const dll: *layouts.Dll = @ptrFromInt(layouts.UNTAG(dll_cell));
    if (dll.handle == dll_unopened_sentinel) {
        dll.handle = null;
    } else if (dll.handle) |handle| {
        _ = platform.dlclose(handle);
        dll.handle = null;
        // Cached addresses into the closed library are now dangling.
        code_blocks.clearDlsymCache();
    }
}

pub export fn primitive_dll_validp(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const library = vm.peek();

    const objects = @import("../objects.zig");
    const canonical_true = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.canonical_true)];

    if (library == layouts.false_object) {
        vm.replace(canonical_true);
        return;
    }

    vm.checkTag(library, .dll);

    const dll: *layouts.Dll = @ptrFromInt(layouts.UNTAG(library));
    ensureDllOpen(dll);
    vm.replace(if (dll.handle != null) canonical_true else layouts.false_object);
}

pub export fn primitive_current_callback(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    if (vm.callback_ids.items.len > 0) {
        vm.push(layouts.tagFixnum(vm.callback_ids.items[vm.callback_ids.items.len - 1]));
    } else {
        vm.push(layouts.tagFixnum(0));
    }
}

pub export fn primitive_callback(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( word return-rewind -- alien )
    const return_rewind_cell = vm.pop();
    const word_cell = vm.pop();
    vm.checkTag(word_cell, .word);

    const return_rewind: Cell = math_mod.toUnsignedCell(vm, return_rewind_cell);

    const callback_heap = vm.callbacks orelse {
        vm.generalError(.callback_space_overflow, layouts.false_object, layouts.false_object);
    };

    const vm_ptr: Cell = @intFromPtr(&vm.vm_asm);

    const stub = callback_heap.add(word_cell, return_rewind, vm_ptr, vm) orelse {
        vm.generalError(.callback_space_overflow, layouts.false_object, layouts.false_object);
    };

    vm.push(vm.allotPinnedAlien(stub.entryPoint()));
}

pub export fn primitive_free_callback(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const alien_cell = vm.pop();

    if (vm.alienOffset(alien_cell)) |entry_point| {
        const entry_addr: usize = @intFromPtr(entry_point);
        if (entry_addr < @sizeOf(code_blocks.CodeBlock)) return;
        const code_block_addr = entry_addr - @sizeOf(code_blocks.CodeBlock);
        const stub: *code_blocks.CodeBlock = @ptrFromInt(code_block_addr);

        if (vm.callbacks) |callback_heap| {
            callback_heap.free(stub);
        }
    }
}

test "cached OBJ_CONTEXT alien is reused across context pooling and updated by GC" {
    const data_heap_mod = @import("../data_heap.zig");
    const gc_mod = @import("../gc.zig");
    const contexts_mod = @import("../contexts.zig");
    const testing = std.testing;
    const allocator = testing.allocator;

    const vm = try FactorVM.init(allocator);
    defer vm.deinit();
    const heap = try data_heap_mod.DataHeap.init(allocator, 64 * 1024, 64 * 1024, 256 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);
    var gc_inst = gc_mod.GarbageCollector.init(allocator, vm, heap);
    vm.gc = &gc_inst;
    defer {
        vm.gc = null;
        gc_inst.deinit();
    }

    const main_ctx = try vm.newContext();
    const cb_ctx = try vm.newContext();
    vm.vm_asm.ctx = cb_ctx;
    vm.vm_asm.spare_ctx = main_ctx;

    // First initContext allocates the OBJ_CONTEXT alien in the nursery.
    vm.initContext(cb_ctx);
    const first_alien = cb_ctx.context_objects[contexts_mod.Context.obj_context];
    try testing.expect(layouts.hasTag(first_alien, .alien));

    // Pool cb_ctx into unused_contexts, switch back to main_ctx, and run a
    // minor GC — the cached alien must be promoted/updated, not dangling.
    vm.deleteContext();
    vm.vm_asm.ctx = main_ctx;
    vm.minorGc();

    // Pop cb_ctx back out of unused_contexts; initContext must reuse the
    // promoted alien with zero nursery allocation.
    const reused = try vm.newContext();
    try testing.expectEqual(cb_ctx, reused);
    const nursery_before = vm.vm_asm.nursery.here;
    vm.initContext(reused);
    try testing.expectEqual(nursery_before, vm.vm_asm.nursery.here);

    const updated_alien = reused.context_objects[contexts_mod.Context.obj_context];
    try testing.expect(layouts.hasTag(updated_alien, .alien));
    try testing.expect(updated_alien != first_alien); // promoted out of nursery
    const alien_ptr: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(updated_alien));
    try testing.expectEqual(@intFromPtr(reused), alien_ptr.address);
    try testing.expectEqual(layouts.false_object, alien_ptr.expired);
}
