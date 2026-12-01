const std = @import("std");
const layouts = @import("layouts.zig");
const bignum = @import("bignum.zig");
const vm_mod = @import("vm.zig");
const Cell = layouts.Cell;
const Fixnum = layouts.Fixnum;

// Maximum fixnum value (signed)
pub const fixnum_max: Fixnum = (@as(Fixnum, 1) << @as(layouts.CellShift, @intCast(layouts.word_size - layouts.tag_bits - 1))) - 1;
pub const fixnum_min: Fixnum = -fixnum_max - 1;

// Fixnum division (no overflow possible except div by zero)
pub fn div(a: Fixnum, b: Fixnum) ?Fixnum {
    if (b == 0) return null;
    // Handle special case: MIN / -1 overflows
    if (a == fixnum_min and b == -1) return null;
    return @divTrunc(a, b);
}

pub fn shiftRight(a: Fixnum, shift: Fixnum) Fixnum {
    std.debug.assert(shift >= 0);
    if (shift >= layouts.word_size) {
        return if (a < 0) -1 else 0;
    }
    return a >> @intCast(shift);
}

// Conversion operations
pub fn toFloat(a: Fixnum) f64 {
    return @floatFromInt(a);
}

// Convert a float to a fixnum the way the C++ VM's `(fixnum)untag_float` does:
// always produce a fixnum, with NaN -> 0. The previous version returned an
// optional and let @intFromFloat run on NaN/out-of-range inputs, which is
// illegal behavior in Zig (a NaN passes both range comparisons since every
// comparison with NaN is false), so `0/0. float>fixnum` aborted the VM. We
// clamp to the fixnum range (arm64 fcvtzs saturates similarly) so the result is
// always a valid tagged fixnum and @intFromFloat only ever sees an in-range,
// truncated value.
pub fn floatToFixnum(a: f64) Fixnum {
    if (std.math.isNan(a)) return 0;
    const t = @trunc(a);
    if (t <= @as(f64, @floatFromInt(fixnum_min))) return fixnum_min;
    if (t >= @as(f64, @floatFromInt(fixnum_max))) return fixnum_max;
    return @intFromFloat(t);
}

const FactorVM = vm_mod.FactorVM;

// Helper: convert fixnum to bignum (delegates to bignum.fromFixnum, which
// reuses cached singletons 0, 1, -1).
pub fn toBignum(vm: *FactorVM, n: Fixnum) !*layouts.Bignum {
    return bignum.fromFixnum(vm, n);
}

// Convert unsigned Cell to a Factor value (fixnum or bignum)
pub fn fromUnsignedCell(vm: *FactorVM, n: Cell) Cell {
    const max_fixnum: Cell = @intCast(fixnum_max);
    if (n <= max_fixnum) {
        return layouts.tagFixnum(@intCast(n));
    }
    const bn = bignum.fromUint64(vm, n) catch vm.memoryError();
    return layouts.tagBignum(bn);
}

pub fn fromUnsigned64(vm: *FactorVM, n: u64) Cell {
    if (n <= fixnum_max) return layouts.tagFixnum(@intCast(n));
    const bn = bignum.fromUint64(vm, n) catch vm.memoryError();
    return layouts.tagBignum(bn);
}

// Convert signed i64 to a Factor value (fixnum or bignum)
pub fn fromSignedCell(vm: *FactorVM, n: i64) Cell {
    if (n >= fixnum_min and n <= fixnum_max) {
        return layouts.tagFixnum(@intCast(n));
    }
    const bn = bignum.fromInt64(vm, n) catch vm.memoryError();
    return layouts.tagBignum(bn);
}

// Convert Factor integer to unsigned (two's complement, matching C++ to_cell)
pub fn toUnsignedCell(vm: *FactorVM, n: Cell) Cell {
    const tag = layouts.typeTag(n);
    switch (tag) {
        .fixnum => return @bitCast(layouts.untagFixnum(n)),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return bignum.toCell(bn);
        },
        else => vm.typeError(.fixnum, n),
    }
}

// Convert Factor integer to signed (handles fixnums and bignums)
pub fn toSignedCell(vm: *FactorVM, n: Cell) i64 {
    const tag = layouts.typeTag(n);
    switch (tag) {
        .fixnum => {
            return layouts.untagFixnum(n);
        },
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return bignum.toInt64(bn);
        },
        else => vm.typeError(.fixnum, n),
    }
}

// Tests
test "fixnum_max values" {
    // On 64-bit, fixnum uses 60 bits (64 - 4 tag bits)
    // Actually 62 bits for signed (63 - 1 sign bit)
    try std.testing.expect(fixnum_max > 0);
    try std.testing.expect(fixnum_min < 0);
    try std.testing.expect(fixnum_max == -fixnum_min - 1);
}

test "fixnum division" {
    try std.testing.expectEqual(@as(?Fixnum, 2), div(6, 3));
    try std.testing.expectEqual(@as(?Fixnum, -2), div(6, -3));
    try std.testing.expectEqual(@as(?Fixnum, 2), div(7, 3)); // Truncated
    try std.testing.expectEqual(@as(?Fixnum, null), div(1, 0));
}

test "fixnum shifts" {
    try std.testing.expectEqual(@as(Fixnum, 2), shiftRight(8, 2));
    try std.testing.expectEqual(@as(Fixnum, -1), shiftRight(-1, 10)); // Sign extension
}

test "toBignum, bignum.fromFixnum and from_signed_8 accept the most negative i64" {
    if (@sizeOf(Cell) != 8) return error.SkipZigTest;
    const data_heap_mod = @import("data_heap.zig");
    const c_api = @import("c_api.zig");
    const testing = std.testing;
    const allocator = testing.allocator;

    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();
    // vm.gc stays null, so the nursery must hold every allocation below.
    const heap = try data_heap_mod.DataHeap.init(allocator, 256 * 1024, 64 * 1024, 64 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);

    const min = std.math.minInt(i64);
    const max = std.math.maxInt(i64);

    // Negating minInt(i64) to take its magnitude used to overflow (a panic in
    // Debug, undefined behaviour in release). The magnitude 2^63 needs two
    // 62-bit digits, like the other values here.
    for ([_]i64{ min, min + 1, -(@as(i64, 1) << 62), max }) |n| {
        const bn = try toBignum(vm, n);
        try testing.expectEqual(n < 0, bn.isNegative());
        try testing.expectEqual(@as(Cell, 2), bn.length());
        try testing.expectEqual(n, bignum.toInt64(bn));

        const bn2 = try bignum.fromFixnum(vm, n);
        try testing.expect(bignum.equal(bn, bn2));

        // The FFI return-value path for signed 64-bit C results.
        const tagged = c_api.from_signed_8(n, &vm.vm_asm);
        try testing.expect(layouts.hasTag(tagged, .bignum));
        const bn3: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(tagged));
        try testing.expectEqual(n, bignum.toInt64(bn3));
    }
}

test "32-bit VM FFI conversions preserve signed and unsigned 64-bit values" {
    if (@sizeOf(Cell) != 4) return error.SkipZigTest;
    const data_heap_mod = @import("data_heap.zig");
    const c_api = @import("c_api.zig");
    const vm = try FactorVM.init(std.testing.allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();
    const heap = try data_heap_mod.DataHeap.init(std.testing.allocator, 256 * 1024, 64 * 1024, 64 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);
    for ([_]i64{ std.math.minInt(i64), std.math.minInt(i32), -1, 0, std.math.maxInt(i32), std.math.maxInt(i64) }) |value| {
        const tagged = c_api.from_signed_8(value, &vm.vm_asm);
        try std.testing.expectEqual(value, c_api.to_signed_8(tagged, &vm.vm_asm));
        try std.testing.expectEqual(@as(u64, @bitCast(value)), c_api.to_unsigned_8(tagged, &vm.vm_asm));
    }
    for ([_]u64{ 0, std.math.maxInt(u32), 0x8000000000000000, std.math.maxInt(u64) }) |value| {
        const tagged = c_api.from_unsigned_8(value, &vm.vm_asm);
        try std.testing.expectEqual(value, c_api.to_unsigned_8(tagged, &vm.vm_asm));
    }
}
