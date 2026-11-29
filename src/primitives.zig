// primitives.zig - Factor VM primitive & internal C symbol registry
// Discovers exported primitives and C API symbols at comptime via reflection.

const std = @import("std");
const builtin = @import("builtin");

const c_api = @import("c_api.zig");
const callbacks = @import("callbacks.zig");
const callstack_mod = @import("callstack.zig");
const layouts = @import("layouts.zig");
const vm_mod = @import("vm.zig");

const FactorVM = vm_mod.FactorVM;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

// --- Primitive sub-modules ---

pub const code = @import("primitives/code.zig");
pub const ctx = @import("primitives/contexts.zig");
pub const diag = @import("primitives/diagnostics.zig");
pub const ffi = @import("primitives/alien.zig");
pub const io_prims = @import("primitives/io.zig");
pub const math_prims = @import("primitives/math.zig");
pub const misc = @import("primitives/misc.zig");
pub const obj = @import("primitives/objects.zig");

const primitive_modules = .{
    code,
    ctx,
    diag,
    ffi,
    io_prims,
    math_prims,
    misc,
    obj,
    callstack_mod,
};

// --- Re-exports used by other modules ---

pub const lookupMethod = code.lookupMethod;
pub const updateCodeHeapWords = code.updateCodeHeapWords;
pub const nanoCountMonotonic = misc.nanoCountMonotonic;

// --- Primitive function signature ---

pub const PrimitiveFn = *const fn (*VMAssemblyFields) callconv(.c) void;

const PrimitiveKV = struct { []const u8, PrimitiveFn };
const SymbolKV = struct { []const u8, *const anyopaque };

const primitive_entries: []const PrimitiveKV = blk: {
    @setEvalBranchQuota(20000);
    var entries: []const PrimitiveKV = &.{};
    for (primitive_modules) |Mod| {
        for (std.meta.declarations(Mod)) |name| {
            if (!std.mem.startsWith(u8, name, "primitive_")) continue;
            const decl = @field(Mod, name);
            if (@TypeOf(decl) != fn (*VMAssemblyFields) callconv(.c) void) {
                @compileError("primitive declaration '" ++ name ++ "' has unexpected signature");
            }
            entries = entries ++ &[_]PrimitiveKV{.{ name, &decl }};
        }
    }
    break :blk entries;
};

const internal_symbol_entries: []const SymbolKV = blk: {
    @setEvalBranchQuota(50000);
    var entries: []const SymbolKV = &.{};

    for (primitive_entries) |kv| {
        entries = entries ++ &[_]SymbolKV{.{ kv[0], @ptrCast(kv[1]) }};
    }

    for (std.meta.declarations(c_api)) |name| {
        const ptr = &@field(c_api, name);
        switch (@typeInfo(@TypeOf(ptr.*))) {
            .@"fn" => |fn_info| {
                if (std.meta.eql(fn_info.attrs.@"callconv", std.lang.CallingConvention.c)) {
                    entries = entries ++ &[_]SymbolKV{.{ name, @ptrCast(ptr) }};
                }
            },
            else => {},
        }
    }

    entries = entries ++ &[_]SymbolKV{
        .{ "stdin_read", @ptrCast(&c_api.stdin_read) },
        .{ "control_write", @ptrCast(&c_api.control_write) },
        .{ "size_read", @ptrCast(&c_api.size_read) },
        .{ "arm64_variadic_callbacks_supported", @ptrCast(&callbacks.arm64_variadic_callbacks_supported) },
    };

    if (builtin.os.tag == .windows) {
        const win_pw = @import("windows_process_wait.zig");
        entries = entries ++ &[_]SymbolKV{
            .{ "factor_register_process_wait", @ptrCast(&win_pw.factor_register_process_wait) },
            .{ "factor_unregister_process_wait", @ptrCast(&win_pw.factor_unregister_process_wait) },
        };
    }

    // Verify no duplicate symbol names at comptime.
    for (entries, 0..) |a, i| {
        for (entries[i + 1 ..]) |b| {
            if (std.mem.eql(u8, a[0], b[0])) {
                @compileError("duplicate internal VM symbol: " ++ a[0]);
            }
        }
    }

    break :blk entries;
};

const primitive_map = std.StaticStringMap(PrimitiveFn).initComptime(primitive_entries);
const internal_symbol_map = std.StaticStringMap(*const anyopaque).initComptime(internal_symbol_entries);

/// Exported pointer table anchoring every primitive and C API symbol so the
/// linker retains them in Release builds even if only resolved via dlsym.
pub export const vm_symbol_anchors: [internal_symbol_entries.len]*const anyopaque = blk: {
    var ptrs: [internal_symbol_entries.len]*const anyopaque = undefined;
    for (internal_symbol_entries, 0..) |kv, i| {
        ptrs[i] = kv[1];
    }
    break :blk ptrs;
};

pub fn lookupPrimitive(name: []const u8) ?PrimitiveFn {
    return primitive_map.get(name);
}

pub fn lookupInternalSymbol(name: []const u8) ?usize {
    const ptr = internal_symbol_map.get(name) orelse return null;
    return @intFromPtr(ptr);
}

// --- Tests ---

test {
    inline for (primitive_modules) |m| _ = m;
}

test "comptime symbol table registers primitives and C API exports" {
    try std.testing.expectEqual(@intFromPtr(&diag.primitive_minor_gc), lookupInternalSymbol("primitive_minor_gc"));
    try std.testing.expectEqual(@intFromPtr(&ffi.primitive_alien_signed_cell), lookupInternalSymbol("primitive_alien_signed_cell"));
    try std.testing.expectEqual(@intFromPtr(&c_api.begin_callback), lookupInternalSymbol("begin_callback"));
    try std.testing.expectEqual(@intFromPtr(&c_api.to_unsigned_8), lookupInternalSymbol("to_unsigned_8"));
    try std.testing.expectEqual(@intFromPtr(&c_api.stdin_read), lookupInternalSymbol("stdin_read"));
    try std.testing.expectEqual(@intFromPtr(&callbacks.arm64_variadic_callbacks_supported), lookupInternalSymbol("arm64_variadic_callbacks_supported"));
    try std.testing.expectEqual(@as(?usize, null), lookupInternalSymbol("no_such_vm_symbol"));

    try std.testing.expectEqual(@as(?PrimitiveFn, diag.primitive_minor_gc), lookupPrimitive("primitive_minor_gc"));
    try std.testing.expectEqual(@as(?PrimitiveFn, null), lookupPrimitive("begin_callback"));
}

test "primitive_special_object" {
    const allocator = std.testing.allocator;
    var vm = try FactorVM.init(allocator);
    defer vm.deinit();

    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();

    const special_index: usize = 0;
    vm.vm_asm.special_objects[special_index] = layouts.tagFixnum(42);

    vm.push(layouts.tagFixnum(@intCast(special_index)));
    ctx.primitive_special_object(&vm.vm_asm);

    const result = vm.pop();
    try std.testing.expectEqual(layouts.tagFixnum(42), result);
}

test "primitive_identity_hashcode" {
    const allocator = std.testing.allocator;
    var vm = try FactorVM.init(allocator);
    defer vm.deinit();

    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();

    vm.push(layouts.tagFixnum(42));
    obj.primitive_identity_hashcode(&vm.vm_asm);

    const result = vm.pop();
    try std.testing.expectEqual(layouts.tagFixnum(42), result);
}
