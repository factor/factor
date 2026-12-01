// primitives/math.zig - Number type conversions, fixnum/bignum/float arithmetic

const std = @import("std");
const builtin = @import("builtin");
const bignum = @import("../bignum.zig");
const float_mod = @import("../float.zig");
const layouts = @import("../layouts.zig");
const fixnum = @import("../fixnum.zig");
const objects = @import("../objects.zig");
const vm_mod = @import("../vm.zig");

const Cell = layouts.Cell;
const Fixnum = layouts.Fixnum;
const FactorVM = vm_mod.FactorVM;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

// --- Number Type Conversion Primitives ---

pub export fn primitive_fixnum_to_bignum(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const n = layouts.untagFixnum(ctx.peek());
    const bn = fixnum.toBignum(vm, n) catch {
        vm.memoryError();
    };
    ctx.replace(layouts.tagBignum(bn));
}

pub export fn primitive_bignum_to_fixnum(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const bn_cell = ctx.peek();
    if (layouts.hasTag(bn_cell, .fixnum)) return;
    if (!layouts.hasTag(bn_cell, .bignum)) {
        vm.typeError(.bignum, bn_cell);
    }
    const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(bn_cell));
    const result = bignum.toFixnum(bn);
    ctx.replace(layouts.tagFixnum(result));
}

pub export fn primitive_bignum_to_fixnum_strict(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const bn_cell = ctx.peek();
    if (!layouts.hasTag(bn_cell, .bignum)) {
        vm.typeError(.bignum, bn_cell);
    }
    const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(bn_cell));
    if (!bignum.fitsFixnum(bn)) {
        vm.fixnumRangeError(bn_cell);
    }
    const result = bignum.toFixnum(bn);
    ctx.replace(layouts.tagFixnum(result));
}

pub export fn primitive_fixnum_to_float(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const n = layouts.untagFixnum(ctx.peek());
    const f = fixnum.toFloat(n);
    const boxed = float_mod.allocBoxedFloat(vm, f) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

pub export fn primitive_float_to_fixnum(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    const float_cell = ctx.peek();
    const f = float_mod.untagFloat(float_cell);
    // Always yields a fixnum (matches C++ float_to_fixnum's `( float -- fixnum )`
    // contract); NaN -> 0, out-of-range saturates. Callers that want bignum
    // promotion use >integer, not this primitive.
    ctx.replace(layouts.tagFixnum(fixnum.floatToFixnum(f)));
}

pub export fn primitive_float_to_bignum(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const float_cell = ctx.peek();
    vm.checkTag(float_cell, .float);
    const f = float_mod.untagFloat(float_cell);
    const bn = bignum.fromDouble(vm, f) catch vm.memoryError();
    ctx.replace(layouts.tagBignum(bn));
}

// --- Fixnum Arithmetic Primitives ---

pub export fn primitive_fixnum_divint(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    const b = layouts.untagFixnum(ctx.pop());
    const a = layouts.untagFixnum(ctx.peek());

    if (b == 0) {
        const vm = vm_asm.getVM();
        vm.divideByZeroError();
    }

    if (fixnum.div(a, b)) |result| {
        ctx.replace(layouts.tagFixnum(result));
    } else {
        // Overflow (MIN / -1) - promote to bignum
        if (a == fixnum.fixnum_min and b == -1) {
            const vm = vm_asm.getVM();
            const bn = fixnum.toBignum(vm, -fixnum.fixnum_min) catch vm.memoryError();
            ctx.replace(layouts.tagBignum(bn));
        } else {
            unreachable;
        }
    }
}

pub export fn primitive_fixnum_divmod(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    const ds = ctx.datastack;
    const b_ptr: *Cell = @ptrFromInt(ds);
    const a_ptr: *Cell = @ptrFromInt(ds - @sizeOf(Cell));

    const b = layouts.untagFixnum(b_ptr.*);
    const a = layouts.untagFixnum(a_ptr.*);

    if (b == -1 and a == fixnum.fixnum_min) {
        // Special case: overflow
        const vm = vm_asm.getVM();
        const bn = fixnum.toBignum(vm, -fixnum.fixnum_min) catch vm.memoryError();
        a_ptr.* = layouts.tagBignum(bn);
        b_ptr.* = layouts.tagFixnum(0);
    } else if (b != 0) {
        const quot = @divTrunc(a, b);
        const rem = @rem(a, b);
        a_ptr.* = layouts.tagFixnum(quot);
        b_ptr.* = layouts.tagFixnum(rem);
    } else {
        const vm = vm_asm.getVM();
        vm.divideByZeroError();
    }
}

pub export fn primitive_fixnum_shift(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    const shift_amt = layouts.untagFixnum(ctx.pop());
    const value = layouts.untagFixnum(ctx.peek());
    if (value == 0) {
        return; // 0 shifted is still 0
    }

    if (shift_amt < 0) {
        // Right shift
        const result = fixnum.shiftRight(value, -shift_amt);
        ctx.replace(layouts.tagFixnum(result));
    } else {
        const max_shift: Fixnum = @intCast(layouts.word_size - layouts.tag_bits);
        if (shift_amt < max_shift) {
            const amount: std.math.Log2Int(Cell) = @intCast(shift_amt);
            // The negative fixnum range includes one extra magnitude. Keep
            // its boundary results as fixnums instead of promoting them.
            if (value >= (fixnum.fixnum_min >> amount) and
                value <= (fixnum.fixnum_max >> amount))
            {
                ctx.replace(layouts.tagFixnum(value << amount));
                return;
            }
        }

        ctx.replace(fixnumShiftOverflow(vm_asm.getVM(), value, shift_amt));
    }
}

noinline fn fixnumShiftOverflow(vm: *FactorVM, value: Fixnum, shift_amt: Fixnum) Cell {
    // Construct the shifted bignum directly in one allocation without an
    // intermediate fixnum -> bignum temporary (mirrors vm/math.cpp).
    const negative = value < 0;
    const mag: Cell = @abs(value);
    const shift: Cell = @intCast(shift_amt);
    const digit_bits: Cell = bignum.DIGIT_BITS;
    const digit_offset: Cell = shift / digit_bits;
    const bit_offset: std.math.Log2Int(Cell) = @intCast(shift % digit_bits);
    const hi: Cell = if (bit_offset == 0) 0 else mag >> @intCast(digit_bits - bit_offset);
    const out_len = std.math.add(Cell, digit_offset, if (hi != 0) @as(Cell, 2) else @as(Cell, 1)) catch vm.memoryError();
    const shifted = bignum.allocBignum(vm, out_len, negative) catch vm.memoryError();
    const dst = shifted.digits();
    if (digit_offset > 0) {
        @memset(dst[0..digit_offset], 0);
    }
    dst[digit_offset] = (mag << bit_offset) & bignum.DIGIT_MASK;
    if (hi != 0) {
        dst[digit_offset + 1] = hi;
    }
    return layouts.tagBignum(shifted);
}

// --- Bignum Arithmetic Primitives ---

// Convert cell to tagged bignum cell, converting fixnum if needed.
// Called on the slow path when compiler constant folding passes fixnums
// to bignum-specific primitives.
fn ensureBignumCell(vm: *FactorVM, cell_val: Cell) Cell {
    const tag = layouts.typeTag(cell_val);
    if (tag == .bignum) return cell_val;
    if (tag == .fixnum) {
        const bn = fixnum.toBignum(vm, layouts.untagFixnum(cell_val)) catch vm.memoryError();
        return layouts.tagBignum(bn);
    }
    vm.typeError(.bignum, cell_val);
}

// Map a bignum-operation error to the matching Factor error. Division routines
// return error.DivisionByZero, which must surface as a divide-by-zero condition
// (not a memory error) to match the C++ VM's divide_by_zero_error (vm/bignum.cpp
// bignum_divide/quotient/remainder).
fn bignumOpError(vm: *FactorVM, err: anyerror) noreturn {
    switch (err) {
        error.DivisionByZero => vm.divideByZeroError(),
        else => vm.memoryError(),
    }
}

// Binary bignum arithmetic slow path: handles fixnum args from compiler
// constant folding. Converts to bignums with proper GC rooting so neither
// operand can dangle if converting the other triggers a nursery GC.
noinline fn binaryBignumSlow(
    vm: *FactorVM,
    a_cell: Cell,
    b_cell: Cell,
    comptime opFn: fn (*FactorVM, *const bignum.Bignum, *const bignum.Bignum) anyerror!*bignum.Bignum,
) *bignum.Bignum {
    var b_rooted = b_cell;
    vm.data_roots.appendAssumeCapacity(&b_rooted);
    defer _ = vm.data_roots.pop();

    var a_tagged = ensureBignumCell(vm, a_cell);
    vm.data_roots.appendAssumeCapacity(&a_tagged);
    defer _ = vm.data_roots.pop();

    const b_tagged = ensureBignumCell(vm, b_rooted);
    const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_tagged));
    const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_tagged));
    return opFn(vm, a, b) catch |e| bignumOpError(vm, e);
}

// Zero-alloc O(1) comparison of a bignum against a fixnum.
fn compareBignumFixnum(bn: *const bignum.Bignum, f: Fixnum) bignum.Comparison {
    const len = bn.length();
    if (len == 0) {
        if (f == 0) return .equal;
        return if (f > 0) .less else .greater;
    }
    const bn_neg = bn.isNegative();
    if (f == 0) return if (bn_neg) .less else .greater;
    const f_neg = f < 0;
    if (bn_neg != f_neg) return if (bn_neg) .less else .greater;
    if (len > 1) return if (bn_neg) .less else .greater;
    const bn_mag = bn.getDigit(0);
    const f_mag: Cell = @abs(f);
    if (bn_mag == f_mag) return .equal;
    const mag_gt = bn_mag > f_mag;
    return if (mag_gt != bn_neg) .greater else .less;
}

// Binary bignum comparison slow path: handles fixnum args with zero allocations.
noinline fn binaryBignumCmpSlow(vm: *FactorVM, a_cell: Cell, b_cell: Cell) bignum.Comparison {
    const a_tag = layouts.typeTag(a_cell);
    const b_tag = layouts.typeTag(b_cell);
    if (a_tag == .fixnum and b_tag == .fixnum) {
        const a = layouts.untagFixnum(a_cell);
        const b = layouts.untagFixnum(b_cell);
        return if (a < b) .less else if (a > b) .greater else .equal;
    }
    if (a_tag == .bignum and b_tag == .fixnum) {
        return compareBignumFixnum(@ptrFromInt(layouts.UNTAG(a_cell)), layouts.untagFixnum(b_cell));
    }
    if (a_tag == .fixnum and b_tag == .bignum) {
        return switch (compareBignumFixnum(@ptrFromInt(layouts.UNTAG(b_cell)), layouts.untagFixnum(a_cell))) {
            .less => .greater,
            .equal => .equal,
            .greater => .less,
        };
    }
    if (a_tag != .bignum) vm.typeError(.bignum, a_cell);
    vm.typeError(.bignum, b_cell);
}

inline fn tryBignumAddSubFixnum(a: *const bignum.Bignum, b: *const bignum.Bignum, negate_b: bool) ?Cell {
    const la = a.length();
    const lb = b.length();
    if (la > 1 or lb > 1) return null;

    const da: Cell = if (la != 0) a.getDigit(0) else 0;
    const db: Cell = if (lb != 0) b.getDigit(0) else 0;
    const na = la != 0 and a.isNegative();
    const nb = lb != 0 and (b.isNegative() != negate_b);

    var mag: Cell = undefined;
    var neg: bool = undefined;
    if (na == nb) {
        mag = da + db;
        neg = na;
    } else if (da >= db) {
        mag = da - db;
        neg = na;
    } else {
        mag = db - da;
        neg = nb;
    }

    const max_fixnum: Cell = @intCast(fixnum.fixnum_max);
    if (!neg) {
        if (mag <= max_fixnum) return layouts.tagFixnum(@intCast(mag));
    } else {
        if (mag <= max_fixnum + 1) return layouts.tagFixnum(@bitCast(0 -% mag));
    }
    return null;
}

pub export fn primitive_bignum_add(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
        const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
        if (tryBignumAddSubFixnum(a, b, false)) |fast| {
            ctx.replace(fast);
            return;
        }
        const result = bignum.add(vm, a, b) catch vm.memoryError();
        ctx.replace(bignum.maybeToFixnum(result));
        return;
    }
    const result = binaryBignumSlow(vm, a_cell, b_cell, bignum.add);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_subtract(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
        const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
        if (tryBignumAddSubFixnum(a, b, true)) |fast| {
            ctx.replace(fast);
            return;
        }
        const result = bignum.subtract(vm, a, b) catch vm.memoryError();
        ctx.replace(bignum.maybeToFixnum(result));
        return;
    }
    const result = binaryBignumSlow(vm, a_cell, b_cell, bignum.subtract);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_multiply(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    const result = if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum)
        bignum.multiply(vm, @ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell))) catch vm.memoryError()
    else
        binaryBignumSlow(vm, a_cell, b_cell, bignum.multiply);
    std.debug.assert(result.length() == 0 or result.getDigit(result.length() - 1) != 0);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_divint(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    const result = if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum)
        bignum.quotient(vm, @ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell))) catch |e| bignumOpError(vm, e)
    else
        binaryBignumSlow(vm, a_cell, b_cell, bignum.quotient);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_divmod(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const ds = ctx.datastack;
    const b_ptr: *Cell = @ptrFromInt(ds);
    const a_ptr: *Cell = @ptrFromInt(ds - @sizeOf(Cell));

    var a_val = a_ptr.*;
    var b_val = b_ptr.*;
    if (layouts.typeTag(a_val) != .bignum or layouts.typeTag(b_val) != .bignum) {
        a_val = ensureBignumCell(vm, a_val);
        // Reload b_ptr.* in case converting a_val triggered GC and moved b.
        b_val = b_ptr.*;
        vm.data_roots.appendAssumeCapacity(&a_val);
        defer _ = vm.data_roots.pop();
        b_val = ensureBignumCell(vm, b_val);
    }
    const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_val));
    const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_val));

    const div_result = bignum.divmod(vm, a, b) catch |e| bignumOpError(vm, e);

    a_ptr.* = bignum.maybeToFixnum(div_result.quotient);
    b_ptr.* = bignum.maybeToFixnum(div_result.remainder);
}

pub export fn primitive_bignum_and(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    const a_tag = layouts.typeTag(a_cell);
    const b_tag = layouts.typeTag(b_cell);

    // Zero-alloc fast path: any bignum AND non-negative fixnum (or 1-limb positive bignum).
    // For a negative bignum, digit 0 of two's complement -|v| is (0 -% digit0) & DIGIT_MASK.
    if (a_tag == .bignum and b_tag == .fixnum) {
        const fixval = layouts.untagFixnum(b_cell);
        if (fixval >= 0) {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
            const low: Cell = if (bn.isZero()) 0 else if (bn.isNegative()) (0 -% bn.getDigit(0)) & bignum.DIGIT_MASK else bn.getDigit(0);
            ctx.replace(layouts.tagFixnum(@bitCast(low & @as(Cell, @bitCast(fixval)))));
            return;
        }
    } else if (a_tag == .fixnum and b_tag == .bignum) {
        const fixval = layouts.untagFixnum(a_cell);
        if (fixval >= 0) {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
            const low: Cell = if (bn.isZero()) 0 else if (bn.isNegative()) (0 -% bn.getDigit(0)) & bignum.DIGIT_MASK else bn.getDigit(0);
            ctx.replace(layouts.tagFixnum(@bitCast(low & @as(Cell, @bitCast(fixval)))));
            return;
        }
    } else if (a_tag == .bignum and b_tag == .bignum) {
        const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
        const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
        const mask_bn: ?*const bignum.Bignum = if (!b.isNegative() and b.length() <= 1) b else if (!a.isNegative() and a.length() <= 1) a else null;
        if (mask_bn) |m| {
            const other = if (m == b) a else b;
            if (m.isZero() or other.isZero()) {
                ctx.replace(layouts.tagFixnum(0));
                return;
            }
            const mask = m.getDigit(0);
            const low: Cell = if (other.isNegative()) (0 -% other.getDigit(0)) & bignum.DIGIT_MASK else other.getDigit(0);
            const res = low & mask;
            const max_fixnum: Cell = @intCast(fixnum.fixnum_max);
            if (res <= max_fixnum) {
                ctx.replace(layouts.tagFixnum(@intCast(res)));
                return;
            }
            const res_bn = bignum.fromUint64(vm, res) catch vm.memoryError();
            ctx.replace(layouts.tagBignum(res_bn));
            return;
        }
        const result = bignum.bitAnd(vm, a, b) catch vm.memoryError();
        ctx.replace(bignum.maybeToFixnum(result));
        return;
    }

    const result = binaryBignumSlow(vm, a_cell, b_cell, bignum.bitAnd);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_or(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    const result = if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum)
        bignum.bitOr(vm, @ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell))) catch vm.memoryError()
    else
        binaryBignumSlow(vm, a_cell, b_cell, bignum.bitOr);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_xor(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    const result = if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum)
        bignum.bitXor(vm, @ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell))) catch vm.memoryError()
    else
        binaryBignumSlow(vm, a_cell, b_cell, bignum.bitXor);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_not(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const a_cell = ctx.peek();
    const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(ensureBignumCell(vm, a_cell)));
    const result = bignum.bitNot(vm, a) catch vm.memoryError();
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_shift(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const shift_cell = ctx.pop();
    const bn_cell = ctx.peek();
    const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(ensureBignumCell(vm, bn_cell)));
    const shift_amt = layouts.untagFixnum(shift_cell);
    const result = bignum.shift(vm, bn, shift_amt) catch vm.memoryError();
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_eq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const result = bignum.equal(@ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell)));
        ctx.replace(vm.tagBoolean(result));
    } else {
        const cmp = binaryBignumCmpSlow(vm, a_cell, b_cell);
        ctx.replace(vm.tagBoolean(cmp == .equal));
    }
}

pub export fn primitive_bignum_less(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const cmp = bignum.compare(@ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell)));
        ctx.replace(vm.tagBoolean(cmp == .less));
    } else {
        const cmp = binaryBignumCmpSlow(vm, a_cell, b_cell);
        ctx.replace(vm.tagBoolean(cmp == .less));
    }
}

pub export fn primitive_bignum_lesseq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const cmp = bignum.compare(@ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell)));
        ctx.replace(vm.tagBoolean(cmp == .less or cmp == .equal));
    } else {
        const cmp = binaryBignumCmpSlow(vm, a_cell, b_cell);
        ctx.replace(vm.tagBoolean(cmp == .less or cmp == .equal));
    }
}

pub export fn primitive_bignum_greater(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const cmp = bignum.compare(@ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell)));
        ctx.replace(vm.tagBoolean(cmp == .greater));
    } else {
        const cmp = binaryBignumCmpSlow(vm, a_cell, b_cell);
        ctx.replace(vm.tagBoolean(cmp == .greater));
    }
}

pub export fn primitive_bignum_greatereq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const cmp = bignum.compare(@ptrFromInt(layouts.UNTAG(a_cell)), @ptrFromInt(layouts.UNTAG(b_cell)));
        ctx.replace(vm.tagBoolean(cmp == .greater or cmp == .equal));
    } else {
        const cmp = binaryBignumCmpSlow(vm, a_cell, b_cell);
        ctx.replace(vm.tagBoolean(cmp == .greater or cmp == .equal));
    }
}

pub export fn primitive_bignum_mod(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const a: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
        const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
        if (b.length() == 1) {
            const d = b.getDigit(0);
            if (d == 1 or a.isZero()) {
                ctx.replace(layouts.tagFixnum(0));
                return;
            }
            const rem = bignum.modDigit(a, d);
            if (rem == 0) {
                ctx.replace(layouts.tagFixnum(0));
                return;
            }
            const max_fixnum: Cell = @intCast(fixnum.fixnum_max);
            if (a.isNegative()) {
                if (rem <= max_fixnum + 1) {
                    ctx.replace(layouts.tagFixnum(@bitCast(0 -% rem)));
                    return;
                }
                const r_bn = bignum.fromInt64(vm, @bitCast(0 -% @as(u64, rem))) catch vm.memoryError();
                ctx.replace(layouts.tagBignum(r_bn));
                return;
            }
            if (rem <= max_fixnum) {
                ctx.replace(layouts.tagFixnum(@intCast(rem)));
                return;
            }
            const r_bn = bignum.fromUint64(vm, rem) catch vm.memoryError();
            ctx.replace(layouts.tagBignum(r_bn));
            return;
        }
        const result = bignum.remainder(vm, a, b) catch |e| bignumOpError(vm, e);
        ctx.replace(bignum.maybeToFixnum(result));
        return;
    }
    const result = binaryBignumSlow(vm, a_cell, b_cell, bignum.remainder);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_gcd(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b_cell = ctx.pop();
    const a_cell = ctx.peek();
    if (layouts.typeTag(a_cell) == .bignum and layouts.typeTag(b_cell) == .bignum) {
        const x: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
        const y: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
        const x_len = x.length();
        const y_len = y.length();
        if (x_len <= 1 or y_len <= 1) {
            if (x_len == 0) {
                if (y_len == 0) {
                    ctx.replace(layouts.tagFixnum(0));
                    return;
                }
                if (y_len == 1) {
                    ctx.replace(fixnum.fromUnsignedCell(vm, y.getDigit(0)));
                    return;
                }
            } else if (y_len == 0) {
                if (x_len == 1) {
                    ctx.replace(fixnum.fromUnsignedCell(vm, x.getDigit(0)));
                    return;
                }
            } else {
                var a: Cell = 0;
                var b: Cell = 0;
                if (x_len == 1 and y_len == 1) {
                    a = x.getDigit(0);
                    b = y.getDigit(0);
                } else if (y_len == 1) {
                    a = y.getDigit(0);
                    if (a != 0) b = bignum.modDigit(x, a);
                } else {
                    a = x.getDigit(0);
                    if (a != 0) b = bignum.modDigit(y, a);
                }
                if (a != 0 or b != 0 or (x_len == 1 and y_len == 1)) {
                    while (b != 0) {
                        const r = a % b;
                        a = b;
                        b = r;
                    }
                    ctx.replace(fixnum.fromUnsignedCell(vm, a));
                    return;
                }
            }
        }
        const result = bignum.gcd(vm, x, y) catch vm.memoryError();
        ctx.replace(bignum.maybeToFixnum(result));
        return;
    }
    const result = binaryBignumSlow(vm, a_cell, b_cell, bignum.gcd);
    ctx.replace(bignum.maybeToFixnum(result));
}

pub export fn primitive_bignum_bitp(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const bit_cell = ctx.peek();
    // Extract bit index first (never allocates) while both operands remain rooted on datastack.
    const bit_opt: ?usize = blk: {
        if (layouts.hasTag(bit_cell, .fixnum)) {
            const s = layouts.untagFixnum(bit_cell);
            if (s < 0) break :blk null;
            break :blk @intCast(s);
        }
        if (layouts.hasTag(bit_cell, .bignum)) {
            const b: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(bit_cell));
            if (b.isNegative()) break :blk null;
            if (b.length() == 0) break :blk 0;
            if (b.length() == 1) break :blk b.getDigit(0);
            if (@bitSizeOf(Cell) == 32 and b.length() == 2) {
                const hi = b.getDigit(1);
                if (hi <= 1) break :blk (hi << bignum.DIGIT_BITS) | b.getDigit(0);
            }
            break :blk std.math.maxInt(usize);
        }
        vm.typeError(.fixnum, bit_cell);
    };
    _ = ctx.pop();
    const bn_cell = ctx.peek();

    if (layouts.hasTag(bn_cell, .fixnum)) {
        const x = layouts.untagFixnum(bn_cell);
        const result = if (bit_opt) |bit| blk: {
            if (bit >= @bitSizeOf(Fixnum) - 1) break :blk x < 0;
            break :blk ((x >> @intCast(bit)) & 1) != 0;
        } else x < 0;
        ctx.replace(vm.tagBoolean(result));
        return;
    }

    const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(ensureBignumCell(vm, bn_cell)));
    const result = if (bit_opt) |bit| bignum.testBit(bn, bit) else bn.isNegative();
    ctx.replace(vm.tagBoolean(result));
}

pub export fn primitive_bignum_log2(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const a_cell = ctx.peek();
    if (layouts.hasTag(a_cell, .fixnum)) {
        const x = layouts.untagFixnum(a_cell);
        const result: Cell = if (x == 0) 0 else (@bitSizeOf(Cell) - 1) - @as(Cell, @clz(@as(Cell, @abs(x))));
        ctx.replace(layouts.tagFixnum(@intCast(result)));
        return;
    }
    const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(ensureBignumCell(vm, a_cell)));

    const result = bignum.log2(bn);
    ctx.replace(fixnum.fromUnsignedCell(vm, result));
}

// --- Float Arithmetic Primitives ---

pub export fn primitive_float_add(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b = float_mod.untagFloat(ctx.pop());
    const a = float_mod.untagFloat(ctx.peek());
    const boxed = float_mod.allocBoxedFloat(vm, a + b) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

pub export fn primitive_float_subtract(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b = float_mod.untagFloat(ctx.pop());
    const a = float_mod.untagFloat(ctx.peek());
    const boxed = float_mod.allocBoxedFloat(vm, a - b) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

pub export fn primitive_float_multiply(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b = float_mod.untagFloat(ctx.pop());
    const a = float_mod.untagFloat(ctx.peek());
    const boxed = float_mod.allocBoxedFloat(vm, a * b) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

pub export fn primitive_float_divfloat(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const b = float_mod.untagFloat(ctx.pop());
    const a = float_mod.untagFloat(ctx.peek());
    const boxed = float_mod.allocBoxedFloat(vm, a / b) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

// --- Float Bit Conversion Primitives ---

pub export fn primitive_float_bits(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const float_cell = ctx.peek();
    vm.checkTag(float_cell, .float);

    const boxed: *const layouts.BoxedFloat = @ptrFromInt(layouts.UNTAG(float_cell));
    const source_bits: *const u64 = @ptrCast(&boxed.n);
    const bits = float_mod.narrowFloatBits(source_bits.*);

    // Convert u32 to Factor integer (fixnum or bignum)
    const result = fixnum.fromUnsignedCell(vm, bits);
    ctx.replace(result);
}

pub export fn primitive_bits_float(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const int_cell = ctx.peek();
    const tag = layouts.typeTag(int_cell);

    var bits: u32 = 0;
    switch (tag) {
        .fixnum => {
            // Negative fixnums give valid bit patterns via truncation.
            const fixnum_val = layouts.untagFixnum(int_cell);
            const as_u64: u64 = @bitCast(@as(i64, fixnum_val));
            bits = @truncate(as_u64);
        },
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(int_cell));
            bits = @truncate(bignum.toUint64(bn));
        },
        else => vm.typeError(.fixnum, int_cell),
    }

    const boxed = float_mod.allocBoxedFloatBits(vm, float_mod.widenFloatBits(bits)) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

pub export fn primitive_double_bits(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const float_cell = ctx.peek();
    vm.checkTag(float_cell, .float);

    const boxed: *const layouts.BoxedFloat = @ptrFromInt(layouts.UNTAG(float_cell));
    const source_bits: *const u64 = @ptrCast(&boxed.n);
    const bits = source_bits.*;

    ctx.replace(@import("../fixnum.zig").fromUnsigned64(vm, bits));
}

pub export fn primitive_bits_double(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    const int_cell = ctx.peek();
    const tag = layouts.typeTag(int_cell);

    var bits: u64 = 0;
    switch (tag) {
        .fixnum => {
            // Cast signed fixnum to u64, preserving bit pattern for negative values.
            // e.g. -1 → 0xFFFFFFFFFFFFFFFF → NaN double
            const fixnum_val = layouts.untagFixnum(int_cell);
            bits = @bitCast(@as(i64, fixnum_val));
        },
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(int_cell));
            bits = bignum.toUint64(bn);
        },
        else => vm.typeError(.fixnum, int_cell),
    }

    const boxed = float_mod.allocBoxedFloatBits(vm, bits) catch vm.memoryError();
    ctx.replace(layouts.tagFloat(boxed));
}

// --- Float Comparison Primitives ---

const FloatComparison = enum { less, lesseq, greater, greatereq };

fn compareFloatBits(x_bits: u64, y_bits: u64, comptime op: FloatComparison, ordered: bool) bool {
    @setFloatMode(.strict);
    const x_nan = x_bits & 0x7fffffffffffffff > 0x7ff0000000000000;
    const y_nan = y_bits & 0x7fffffffffffffff > 0x7ff0000000000000;
    if (x_nan or y_nan) {
        if (ordered or (x_nan and x_bits & 0x0008000000000000 == 0) or
            (y_nan and y_bits & 0x0008000000000000 == 0))
        {
            // Use the platform's FP environment without depending on libc's
            // target-specific exception constants. Volatile loads prevent folding.
            var snan: f64 = @bitCast(@as(u64, 0x7ff0000000000001));
            const source: *volatile f64 = &snan;
            var result: f64 = undefined;
            const sink: *volatile f64 = &result;
            sink.* = source.* + source.*;
        }
        return false;
    }
    const x: f64 = @bitCast(x_bits);
    const y: f64 = @bitCast(y_bits);
    return switch (op) {
        .less => x < y,
        .lesseq => x <= y,
        .greater => x > y,
        .greatereq => x >= y,
    };
}

fn compareFloats(vm_asm: *VMAssemblyFields, comptime op: FloatComparison, ordered: bool) void {
    const ctx = vm_asm.ctx;
    const y: *const layouts.BoxedFloat = @ptrFromInt(layouts.UNTAG(ctx.pop()));
    const x: *const layouts.BoxedFloat = @ptrFromInt(layouts.UNTAG(ctx.peek()));
    const y_bits: *const u64 = @ptrCast(&y.n);
    const x_bits: *const u64 = @ptrCast(&x.n);
    const result = compareFloatBits(x_bits.*, y_bits.*, op, ordered);
    const true_obj = vm_asm.special_objects[@backingInt(objects.SpecialObject.canonical_true)];
    ctx.replace(if (result) true_obj else layouts.false_object);
}

pub export fn primitive_float_less(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .less, true);
}

pub export fn primitive_float_lesseq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .lesseq, true);
}

pub export fn primitive_float_greater(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .greater, true);
}

pub export fn primitive_float_greatereq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .greatereq, true);
}

pub export fn primitive_float_unordered_less(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .less, false);
}

pub export fn primitive_float_unordered_lesseq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .lesseq, false);
}

pub export fn primitive_float_unordered_greater(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .greater, false);
}

pub export fn primitive_float_unordered_greatereq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    compareFloats(vm_asm, .greatereq, false);
}

pub export fn primitive_float_eq(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    const b = float_mod.untagFloat(ctx.pop());
    const a = float_mod.untagFloat(ctx.peek());
    const true_obj = vm_asm.special_objects[@backingInt(objects.SpecialObject.canonical_true)];
    ctx.replace(if (a == b) true_obj else layouts.false_object);
}

// --- Float Formatting ---

// ( n fill width precision format locale -- byte-array )
// libc bindings used to reproduce the C++ VM's float formatting (vm/math.cpp
// uses std::ostringstream + std::locale, which ultimately route through the
// platform's printf-family conversion — round-half-to-even, "e+08"-style
// exponents). Going through libc directly guarantees byte-for-byte parity.
extern "c" fn snprintf(buf: [*c]u8, size: usize, fmt: [*c]const u8, ...) c_int;
extern "c" fn snprintf_l(buf: [*c]u8, size: usize, loc: ?*anyopaque, fmt: [*c]const u8, ...) c_int;
extern "c" fn newlocale(category_mask: c_int, locale: [*c]const u8, base: ?*anyopaque) ?*anyopaque;
extern "c" fn uselocale(loc: ?*anyopaque) ?*anyopaque;
extern "c" fn freelocale(loc: ?*anyopaque) c_int;

const locale_h = @import("locale_c");
const lc_all_mask: c_int = if (builtin.os.tag == .windows) locale_h.LC_ALL else locale_h.LC_ALL_MASK;
extern "c" fn _create_locale(c_int, [*c]const u8) ?*anyopaque;
extern "c" fn _free_locale(*anyopaque) void;
extern "c" fn factor_windows_format_float([*c]u8, usize, [*c]const u8, *anyopaque, c_int, f64) c_int;
extern "c" fn factor_windows_format_float_len([*c]const u8, *anyopaque, c_int, f64) c_int;
fn createLocale(name: [*c]const u8) ?*anyopaque {
    return if (builtin.os.tag == .windows) _create_locale(lc_all_mask, name) else newlocale(lc_all_mask, name, null);
}
fn freeLocale(loc: *anyopaque) void {
    if (builtin.os.tag == .windows) _free_locale(loc) else {
        _ = freelocale(loc);
    }
}

threadlocal var cached_c_locale: ?*anyopaque = null;
threadlocal var cached_locale_name: [64]u8 = undefined;
threadlocal var cached_locale_len: usize = 0;
threadlocal var cached_locale_handle: ?*anyopaque = null;

fn getCachedLocale(name_ptr: [*c]const u8) ?struct { handle: *anyopaque, owned: bool } {
    const name = std.mem.span(name_ptr);
    if (std.mem.eql(u8, name, "C") or std.mem.eql(u8, name, "POSIX")) {
        if (cached_c_locale) |h| return .{ .handle = h, .owned = false };
        const h = createLocale("C") orelse return null;
        cached_c_locale = h;
        return .{ .handle = h, .owned = false };
    }
    if (name.len <= cached_locale_name.len) {
        if (cached_locale_handle) |h| {
            if (name.len == cached_locale_len and std.mem.eql(u8, cached_locale_name[0..cached_locale_len], name)) {
                return .{ .handle = h, .owned = false };
            }
        }
        const h = createLocale(name_ptr) orelse return null;
        if (cached_locale_handle) |old| freeLocale(old);
        @memcpy(cached_locale_name[0..name.len], name);
        cached_locale_len = name.len;
        cached_locale_handle = h;
        return .{ .handle = h, .owned = false };
    }
    const h = createLocale(name_ptr) orelse return null;
    return .{ .handle = h, .owned = true };
}

fn firstAlienByte(vm: *FactorVM, cell: Cell) u8 {
    if (cell == layouts.false_object) return 0;
    if (layouts.hasTag(cell, .byte_array)) {
        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(cell));
        return if (layouts.untagFixnumUnsigned(ba.capacity) > 0) ba.data()[0] else 0;
    }
    if (layouts.hasTag(cell, .alien)) {
        const alien: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(cell));
        if (alien.address == 0) return 0;
        const p: [*]const u8 = @ptrFromInt(alien.address);
        return p[0];
    }
    vm.typeError(.alien, cell);
}

fn alienCString(vm: *FactorVM, cell: Cell) [*c]const u8 {
    if (cell == layouts.false_object) return "";
    if (layouts.hasTag(cell, .byte_array)) {
        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(cell));
        if (layouts.untagFixnumUnsigned(ba.capacity) == 0) return "";
        return @ptrCast(ba.data());
    }
    if (layouts.hasTag(cell, .alien)) {
        const alien: *const layouts.Alien = @ptrFromInt(layouts.UNTAG(cell));
        if (alien.address == 0) return "";
        return @ptrFromInt(alien.address);
    }
    vm.typeError(.alien, cell);
}

pub export fn primitive_format_float(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    // ( n fill width precision format locale -- byte-array )
    const locale_cell = ctx.pop();
    const format_cell = ctx.pop();
    const precision_cell = ctx.pop();
    const width_cell = ctx.pop();
    const fill_cell = ctx.pop();
    const float_cell = ctx.peek(); // result replaces the float in place
    vm.checkTag(float_cell, .float);

    // Extract all Factor inputs before calling getCachedLocale or any allocator,
    // because vm.typeError/memoryError/generalError unwind directly to Factor
    // without running Zig defers, and any allocation could move heap objects.
    const value = float_mod.untagFloat(float_cell);
    const format_char = firstAlienByte(vm, format_cell);
    const precision = layouts.untagFixnum(precision_cell);
    const width = layouts.untagFixnum(width_cell);
    const fill_raw = firstAlienByte(vm, fill_cell);
    const pad_char: u8 = if (fill_raw != 0) fill_raw else ' ';
    const locale_ptr = alienCString(vm, locale_cell);

    // Validate the locale exactly like std::locale(name): an unknown name makes
    // the C++ VM hand back an empty byte-array rather than formatting.
    const loc_entry = getCachedLocale(locale_ptr) orelse {
        ctx.replace(vm.allotByteArray(0));
        return;
    };
    const loc = loc_entry.handle;

    // Map the format char to a printf conversion, mirroring vm/math.cpp:
    //   'f' -> std::fixed       -> %f   (precision = digits after the point)
    //   'e' -> std::scientific  -> %e   (precision = digits after the point)
    //   else -> default float   -> %g   (precision = significant digits)
    // std::uppercase (any uppercase format char) selects the uppercase variant.
    var conv: u8 = switch (format_char) {
        'f' => 'f',
        'e' => 'e',
        else => 'g',
    };
    if (format_char >= 'A' and format_char <= 'Z') {
        conv = switch (conv) {
            'e' => 'E',
            'g' => 'G',
            else => conv,
        };
    }
    // C++ uses the stream's default precision (6) when no setprecision is done.
    const prec_arg: c_int = if (precision >= 0) @intCast(@min(precision, std.math.maxInt(c_int))) else 6;
    // On POSIX, the `'` flag inserts locale thousands grouping for f/g/G
    // (no-op in "C"/"POSIX"), matching C++ std::ostringstream + std::locale.
    // POSIX leaves `'` undefined for e/E, so omit it there.
    const fmt_buf: [6]u8 = if (builtin.os.tag != .windows and (conv == 'f' or conv == 'g' or conv == 'G'))
        .{ '%', '\'', '.', '*', conv, 0 }
    else
        .{ '%', '.', '*', conv, 0, 0 };

    var stack_buf: [512]u8 = undefined;
    const written = if (builtin.os.tag == .windows)
        factor_windows_format_float(&stack_buf, stack_buf.len, &fmt_buf, loc, prec_arg, value)
    else if (builtin.os.tag == .macos or builtin.os.tag == .freebsd)
        snprintf_l(&stack_buf, stack_buf.len, loc, &fmt_buf, prec_arg, value)
    else blk: {
        const old_loc = uselocale(loc);
        defer _ = uselocale(old_loc);
        break :blk snprintf(&stack_buf, stack_buf.len, &fmt_buf, prec_arg, value);
    };

    var dyn_buf: ?[]u8 = null;
    var format_failed = false;

    const formatted: []const u8 = blk: {
        if (written >= 0 and @as(usize, @intCast(written)) < stack_buf.len) {
            break :blk stack_buf[0..@intCast(written)];
        }
        const needed: usize = if (builtin.os.tag == .windows) win_len: {
            const len = factor_windows_format_float_len(&fmt_buf, loc, prec_arg, value);
            if (len < 0) {
                format_failed = true;
                break :blk &.{};
            }
            break :win_len @intCast(len);
        } else posix_len: {
            if (written < 0) {
                format_failed = true;
                break :blk &.{};
            }
            break :posix_len @intCast(written);
        };
        const alloc_len = std.math.add(usize, needed, 1) catch {
            if (loc_entry.owned) freeLocale(loc);
            vm.memoryError();
        };
        const b = vm.allocator.alloc(u8, alloc_len) catch {
            if (loc_entry.owned) freeLocale(loc);
            vm.memoryError();
        };
        dyn_buf = b;
        const n = if (builtin.os.tag == .windows)
            factor_windows_format_float(b.ptr, b.len, &fmt_buf, loc, prec_arg, value)
        else if (builtin.os.tag == .macos or builtin.os.tag == .freebsd)
            snprintf_l(b.ptr, b.len, loc, &fmt_buf, prec_arg, value)
        else inner: {
            const old_loc = uselocale(loc);
            defer _ = uselocale(old_loc);
            break :inner snprintf(b.ptr, b.len, &fmt_buf, prec_arg, value);
        };
        if (n < 0 or @as(usize, @intCast(n)) > needed) {
            format_failed = true;
            break :blk &.{};
        }
        break :blk b[0..@intCast(n)];
    };

    // Free any non-cached locale handle before Factor heap allocations (which
    // can unwind directly to Factor without running Zig defers).
    if (loc_entry.owned) freeLocale(loc);

    if (format_failed) {
        if (dyn_buf) |b| vm.allocator.free(b);
        ctx.replace(vm.allotByteArray(0));
        return;
    }

    const width_chars: usize = if (width > 0) @intCast(width) else 0;
    const final_len: usize = @max(formatted.len, width_chars);
    const array_size_max: Cell = @as(Cell, 1) << (@bitSizeOf(Cell) - layouts.tag_bits - 2);
    if (final_len >= array_size_max) {
        if (dyn_buf) |b| vm.allocator.free(b);
        vm.generalError(.array_size, fixnum.fromUnsignedCell(vm, final_len), layouts.tagFixnum(@intCast(array_size_max)));
    }
    const pad_len: usize = final_len - formatted.len;

    const total_size = layouts.alignCell(@sizeOf(layouts.ByteArray) + final_len, layouts.data_alignment);
    const tagged = vm.allotObject(.byte_array, total_size) orelse {
        if (dyn_buf) |b| vm.allocator.free(b);
        vm.memoryError();
    };
    const ba: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(tagged));
    ba.capacity = layouts.tagFixnum(@as(Fixnum, @intCast(final_len)));
    if (pad_len > 0) {
        @memset(ba.data()[0..pad_len], pad_char);
    }
    @memcpy(ba.data()[pad_len..final_len], formatted);
    if (dyn_buf) |b| vm.allocator.free(b);

    ctx.replace(tagged);
}

test "bignum arithmetic normalizes small results without changing explicit conversion" {
    const data_heap = @import("../data_heap.zig");
    const allocator = std.testing.allocator;
    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    const heap = try data_heap.DataHeap.init(allocator, 4096, 4096, 8192);
    vm.setDataHeap(heap);
    defer {
        vm.deinit();
        heap.deinit();
    }
    const ctx = vm.vm_asm.ctx;

    inline for (.{
        .{ primitive_bignum_add, @as(Fixnum, 15) },
        .{ primitive_bignum_subtract, @as(Fixnum, 3) },
        .{ primitive_bignum_multiply, @as(Fixnum, 54) },
        .{ primitive_bignum_divint, @as(Fixnum, 1) },
        .{ primitive_bignum_mod, @as(Fixnum, 3) },
        .{ primitive_bignum_gcd, @as(Fixnum, 3) },
        .{ primitive_bignum_and, @as(Fixnum, 0) },
        .{ primitive_bignum_or, @as(Fixnum, 15) },
        .{ primitive_bignum_xor, @as(Fixnum, 15) },
    }) |case| {
        ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 9)));
        ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 6)));
        case[0](&vm.vm_asm);
        try std.testing.expectEqual(layouts.tagFixnum(case[1]), ctx.pop());
    }

    ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 9)));
    ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 6)));
    primitive_bignum_divmod(&vm.vm_asm);
    try std.testing.expectEqual(layouts.tagFixnum(3), ctx.pop());
    try std.testing.expectEqual(layouts.tagFixnum(1), ctx.pop());

    ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 12)));
    ctx.push(layouts.tagFixnum(-1));
    primitive_bignum_shift(&vm.vm_asm);
    try std.testing.expectEqual(layouts.tagFixnum(6), ctx.pop());

    ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 9)));
    primitive_bignum_not(&vm.vm_asm);
    try std.testing.expectEqual(layouts.tagFixnum(-10), ctx.pop());

    ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, fixnum.fixnum_max)));
    ctx.push(layouts.tagBignum(try bignum.fromFixnum(vm, 1)));
    primitive_bignum_add(&vm.vm_asm);
    try std.testing.expect(layouts.hasTag(ctx.pop(), .bignum));

    ctx.push(layouts.tagFixnum(3));
    primitive_fixnum_to_bignum(&vm.vm_asm);
    try std.testing.expect(layouts.hasTag(ctx.pop(), .bignum));
}

test "format_float reproduces printf-style fixed/scientific/general formatting" {
    const data_heap_mod = @import("../data_heap.zig");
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

    const H = struct {
        // Byte array holding `s` plus a terminating NUL, as the Factor side
        // (formatting.factor's pad-null) hands to the primitive.
        fn cString(v: *FactorVM, s: []const u8) Cell {
            const tagged = v.allotByteArray(s.len + 1);
            const ba: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(tagged));
            @memcpy(ba.data()[0..s.len], s);
            return tagged;
        }
    };

    const Case = struct { n: f64, fill: []const u8, width: Fixnum, precision: Fixnum, format: []const u8, locale: []const u8, expected: []const u8 };
    const cases = [_]Case{
        // fixed / scientific / general, mirroring vm/math.cpp's std::fixed,
        // std::scientific and the stream default.
        .{ .n = 3.14159, .fill = "", .width = 0, .precision = 2, .format = "f", .locale = "C", .expected = "3.14" },
        .{ .n = 3.14159, .fill = "", .width = 0, .precision = 2, .format = "e", .locale = "C", .expected = "3.14e+00" },
        .{ .n = 3.14159, .fill = "", .width = 0, .precision = 3, .format = "g", .locale = "C", .expected = "3.14" },
        .{ .n = 123456789.0, .fill = "", .width = 0, .precision = 3, .format = "x", .locale = "C", .expected = "1.23e+08" },
        // An uppercase format char selects std::uppercase. Only lowercase 'f'
        // and 'e' pick fixed/scientific, so 'E' is uppercase general format.
        .{ .n = 123456789.0, .fill = "", .width = 0, .precision = 3, .format = "G", .locale = "C", .expected = "1.23E+08" },
        .{ .n = 123456789.0, .fill = "", .width = 0, .precision = 3, .format = "E", .locale = "C", .expected = "1.23E+08" },
        .{ .n = 3.14159, .fill = "", .width = 0, .precision = 2, .format = "E", .locale = "C", .expected = "3.1" },
        // A negative precision means the stream default of 6.
        .{ .n = 3.14159, .fill = "", .width = 0, .precision = -1, .format = "f", .locale = "C", .expected = "3.141590" },
        // Round half to even, like printf.
        .{ .n = 2.5, .fill = "", .width = 0, .precision = 0, .format = "f", .locale = "C", .expected = "2" },
        .{ .n = 3.5, .fill = "", .width = 0, .precision = 0, .format = "f", .locale = "C", .expected = "4" },
        .{ .n = -0.5, .fill = "", .width = 0, .precision = 1, .format = "f", .locale = "C", .expected = "-0.5" },
        // std::setw + std::setfill: right-justify, default fill is a space,
        // and a width narrower than the text is ignored.
        .{ .n = 3.14159, .fill = "*", .width = 8, .precision = 2, .format = "f", .locale = "C", .expected = "****3.14" },
        .{ .n = 3.14159, .fill = "", .width = 8, .precision = 2, .format = "f", .locale = "C", .expected = "    3.14" },
        .{ .n = 3.14159, .fill = "*", .width = 3, .precision = 2, .format = "f", .locale = "C", .expected = "3.14" },
        // An unknown locale yields an empty byte array, like std::locale throwing.
        .{ .n = 3.14159, .fill = "", .width = 0, .precision = 2, .format = "f", .locale = "no_such_locale.XYZ", .expected = "" },
    };

    const stack_base = vm.vm_asm.ctx.datastack;
    for (cases) |c| {
        const boxed = try float_mod.allocBoxedFloat(vm, c.n);
        vm.push(layouts.tagFloat(boxed));
        vm.push(H.cString(vm, c.fill));
        vm.push(layouts.tagFixnum(c.width));
        vm.push(layouts.tagFixnum(c.precision));
        vm.push(H.cString(vm, c.format));
        vm.push(H.cString(vm, c.locale));
        primitive_format_float(&vm.vm_asm);

        const result = vm.pop();
        try testing.expect(layouts.hasTag(result, .byte_array));
        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(result));
        const len: usize = @intCast(layouts.untagFixnum(ba.capacity));
        try testing.expectEqualStrings(c.expected, ba.data()[0..len]);
    }

    // Large output (> 512 bytes) and wide padding (> 512 bytes) must not truncate/drop.
    {
        const boxed = try float_mod.allocBoxedFloat(vm, 1e300);
        vm.push(layouts.tagFloat(boxed));
        vm.push(H.cString(vm, ""));
        vm.push(layouts.tagFixnum(0));
        vm.push(layouts.tagFixnum(300));
        vm.push(H.cString(vm, "f"));
        vm.push(H.cString(vm, "C"));
        primitive_format_float(&vm.vm_asm);
        const result = vm.pop();
        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(result));
        const len: usize = @intCast(layouts.untagFixnum(ba.capacity));
        // 301 integer digits + '.' + 300 fractional digits = 602 bytes
        try testing.expectEqual(@as(usize, 602), len);
        try testing.expectEqual(@as(u8, '.'), ba.data()[301]);
    }
    {
        const boxed = try float_mod.allocBoxedFloat(vm, 3.5);
        vm.push(layouts.tagFloat(boxed));
        vm.push(H.cString(vm, "0"));
        vm.push(layouts.tagFixnum(600));
        vm.push(layouts.tagFixnum(1));
        vm.push(H.cString(vm, "f"));
        vm.push(H.cString(vm, "C"));
        primitive_format_float(&vm.vm_asm);
        const result = vm.pop();
        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(result));
        const len: usize = @intCast(layouts.untagFixnum(ba.capacity));
        try testing.expectEqual(@as(usize, 600), len);
        try testing.expectEqualStrings("3.5", ba.data()[597..600]);
        try testing.expectEqual(@as(u8, '0'), ba.data()[0]);
    }
    try testing.expectEqual(stack_base, vm.vm_asm.ctx.datastack);
}

test "bignum bitp, log2, and, mod, and cmp fast paths" {
    const data_heap_mod = @import("../data_heap.zig");
    const gc_mod = @import("../gc.zig");
    const testing = std.testing;
    const allocator = testing.allocator;

    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();

    const heap = try data_heap_mod.DataHeap.init(allocator, 256 * 1024, 64 * 1024, 4 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);
    var gc_inst = gc_mod.GarbageCollector.init(allocator, vm, heap);
    vm.gc = &gc_inst;
    defer {
        vm.gc = null;
        gc_inst.deinit();
    }

    const ctx = vm.vm_asm.ctx;
    const one = try bignum.fromInt64(vm, 1);
    const bit64 = try bignum.shift(vm, one, 64);

    // bitp with fixnum value + huge bignum index (must not wrap 2^64 to 0 or UAF)
    ctx.push(layouts.tagFixnum(1));
    ctx.push(layouts.tagBignum(bit64));
    primitive_bignum_bitp(&vm.vm_asm);
    try testing.expectEqual(layouts.false_object, ctx.pop());

    ctx.push(layouts.tagFixnum(-1));
    ctx.push(layouts.tagBignum(bit64));
    primitive_bignum_bitp(&vm.vm_asm);
    try testing.expectEqual(vm.tagBoolean(true), ctx.pop());

    // bitp with bignum value + huge bignum index
    ctx.push(layouts.tagBignum(try bignum.fromInt64(vm, 1)));
    ctx.push(layouts.tagBignum(try bignum.shift(vm, try bignum.fromInt64(vm, 1), 64)));
    primitive_bignum_bitp(&vm.vm_asm);
    try testing.expectEqual(layouts.false_object, ctx.pop());

    // log2
    ctx.push(layouts.tagBignum(try bignum.shift(vm, try bignum.fromInt64(vm, 1), 100)));
    primitive_bignum_log2(&vm.vm_asm);
    try testing.expectEqual(layouts.tagFixnum(100), ctx.pop());

    // negative bignum & fixnum mask (-13 & 0xff == 243)
    ctx.push(layouts.tagBignum(try bignum.fromInt64(vm, -13)));
    ctx.push(layouts.tagFixnum(0xff));
    primitive_bignum_and(&vm.vm_asm);
    try testing.expectEqual(layouts.tagFixnum(243), ctx.pop());

    // single-limb mod fast path (positive and negative)
    ctx.push(layouts.tagBignum(try bignum.fromInt64(vm, -123456789)));
    ctx.push(layouts.tagBignum(try bignum.fromInt64(vm, 10)));
    primitive_bignum_mod(&vm.vm_asm);
    try testing.expectEqual(layouts.tagFixnum(-9), ctx.pop());

    // zero-alloc comparison between bignum and fixnum
    const big100 = try bignum.shift(vm, try bignum.fromInt64(vm, 1), 100);
    ctx.push(layouts.tagBignum(big100));
    ctx.push(layouts.tagFixnum(42));
    primitive_bignum_greater(&vm.vm_asm);
    try testing.expectEqual(vm.tagBoolean(true), ctx.pop());

    ctx.push(layouts.tagFixnum(42));
    ctx.push(layouts.tagBignum(try bignum.fromInt64(vm, 42)));
    primitive_bignum_eq(&vm.vm_asm);
    try testing.expectEqual(vm.tagBoolean(true), ctx.pop());

    // log2 fixnum zero-alloc fast path (0, +-1, +-8, fixnum_min, fixnum_max)
    for ([_]struct { in: Fixnum, want: Fixnum }{
        .{ .in = 0, .want = 0 },
        .{ .in = 1, .want = 0 },
        .{ .in = -1, .want = 0 },
        .{ .in = 8, .want = 3 },
        .{ .in = -8, .want = 3 },
        .{ .in = fixnum.fixnum_max, .want = @intCast(@bitSizeOf(Cell) - layouts.tag_bits - 2) },
        .{ .in = fixnum.fixnum_min, .want = @intCast(@bitSizeOf(Cell) - layouts.tag_bits - 1) },
    }) |tc| {
        ctx.push(layouts.tagFixnum(tc.in));
        primitive_bignum_log2(&vm.vm_asm);
        try testing.expectEqual(layouts.tagFixnum(tc.want), ctx.pop());
    }

    // primitive_bignum_gcd 1-limb fast paths (1x1, multi x 1, 1 x multi, > fixnum_max)
    {
        // multi-limb (3 * 2^100) gcd 1-limb (6) == 6
        const m1 = try bignum.shift(vm, try bignum.fromInt64(vm, -3), 100);
        const six = try bignum.fromInt64(vm, 6);
        ctx.push(layouts.tagBignum(m1));
        ctx.push(layouts.tagBignum(six));
        primitive_bignum_gcd(&vm.vm_asm);
        try testing.expectEqual(layouts.tagFixnum(6), ctx.pop());

        // reversed order: 1-limb x multi-limb
        ctx.push(layouts.tagBignum(try bignum.fromInt64(vm, -12)));
        ctx.push(layouts.tagBignum(try bignum.shift(vm, try bignum.fromInt64(vm, 3), 100)));
        primitive_bignum_gcd(&vm.vm_asm);
        try testing.expectEqual(layouts.tagFixnum(12), ctx.pop());

        // 1-limb result > fixnum_max stays a bignum (2^60 gcd 2^61 == 2^60 on 64-bit)
        if (@sizeOf(Cell) == 8) {
            const p60 = try bignum.fromUint64(vm, @as(u64, 1) << 60);
            const p61 = try bignum.fromUint64(vm, @as(u64, 1) << 61);
            ctx.push(layouts.tagBignum(p60));
            ctx.push(layouts.tagBignum(p61));
            primitive_bignum_gcd(&vm.vm_asm);
            const res = ctx.pop();
            try testing.expect(layouts.hasTag(res, .bignum));
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(res));
            try testing.expectEqual(@as(u64, 1) << 60, bignum.toUint64(bn));
        }
    }

    // Direct fixnumShiftOverflow construction matches bignum.shift across limb boundaries
    for ([_]struct { val: Fixnum, shift: Fixnum }{
        .{ .val = 1, .shift = 60 },
        .{ .val = 1, .shift = 62 },
        .{ .val = 1, .shift = 124 },
        .{ .val = -1, .shift = 60 },
        .{ .val = -1, .shift = 62 },
        .{ .val = fixnum.fixnum_min, .shift = 1 },
        .{ .val = fixnum.fixnum_max, .shift = 1 },
        .{ .val = fixnum.fixnum_min, .shift = 65 },
        .{ .val = fixnum.fixnum_max, .shift = 65 },
    }) |tc| {
        ctx.push(layouts.tagFixnum(tc.val));
        ctx.push(layouts.tagFixnum(tc.shift));
        primitive_fixnum_shift(&vm.vm_asm);
        const got_cell = ctx.pop();
        try testing.expect(layouts.hasTag(got_cell, .bignum));
        const got: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(got_cell));

        const expected_bn = try bignum.shift(vm, try bignum.fromFixnum(vm, tc.val), tc.shift);
        try testing.expect(bignum.equal(got, expected_bn));
    }
}

test "format_float handles empty byte arrays and POSIX locale grouping" {
    const data_heap_mod = @import("../data_heap.zig");
    const testing = std.testing;
    const allocator = testing.allocator;

    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();
    const heap = try data_heap_mod.DataHeap.init(allocator, 256 * 1024, 64 * 1024, 64 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);

    const cString = struct {
        fn make(v: *FactorVM, s: []const u8) Cell {
            const tagged = v.allotByteArray(s.len + 1);
            const ba: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(tagged));
            @memcpy(ba.data()[0..s.len], s);
            return tagged;
        }
    }.make;

    // Zero-capacity byte arrays for fill and format (regression: must not read
    // past the ByteArray header into the next heap object).
    {
        const empty_fill = vm.allotByteArray(0);
        // Immediately allocate a non-zero object right after empty_fill so an OOB
        // read at empty_fill.data()[0] would observe non-zero header bytes.
        _ = cString(vm, "XXXXXXXX");
        const boxed = try float_mod.allocBoxedFloat(vm, 3.5);
        vm.push(layouts.tagFloat(boxed));
        vm.push(empty_fill);
        vm.push(layouts.tagFixnum(6));
        vm.push(layouts.tagFixnum(2));
        vm.push(vm.allotByteArray(0));
        vm.push(cString(vm, "C"));
        primitive_format_float(&vm.vm_asm);
        const result = vm.pop();
        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(result));
        const len: usize = @intCast(layouts.untagFixnum(ba.capacity));
        try testing.expectEqualStrings("   3.5", ba.data()[0..len]);
    }

    // POSIX locale grouping matches C++ std::ostringstream for f/g/G and leaves e ungrouped.
    if (builtin.os.tag != .windows) {
        if (createLocale("en_US.UTF-8")) |probe| {
            freeLocale(probe);
            const cases = [_]struct { fmt: []const u8, prec: Fixnum, expected: []const u8 }{
                .{ .fmt = "f", .prec = 2, .expected = "1,234,567.50" },
                .{ .fmt = "e", .prec = 2, .expected = "1.23e+06" },
                .{ .fmt = "g", .prec = 10, .expected = "1,234,567.5" },
            };
            for (cases) |c| {
                const boxed = try float_mod.allocBoxedFloat(vm, 1234567.5);
                vm.push(layouts.tagFloat(boxed));
                vm.push(vm.allotByteArray(0));
                vm.push(layouts.tagFixnum(0));
                vm.push(layouts.tagFixnum(c.prec));
                vm.push(cString(vm, c.fmt));
                vm.push(cString(vm, "en_US.UTF-8"));
                primitive_format_float(&vm.vm_asm);
                const result = vm.pop();
                const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(result));
                const len: usize = @intCast(layouts.untagFixnum(ba.capacity));
                try testing.expectEqualStrings(c.expected, ba.data()[0..len]);
            }
        }
    }
}

test "c_api integer conversions, overflow_fixnum_multiply, and allotBignumFromSignedCell" {
    const data_heap_mod = @import("../data_heap.zig");
    const c_api = @import("../c_api.zig");
    const testing = std.testing;
    const allocator = testing.allocator;

    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();
    const heap = try data_heap_mod.DataHeap.init(allocator, 256 * 1024, 64 * 1024, 64 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);

    // Negative fixnum -> unsigned cell / u32 preserves two's complement bits
    const neg_one = layouts.tagFixnum(-1);
    try testing.expectEqual(@as(Cell, std.math.maxInt(Cell)), fixnum.toUnsignedCell(vm, neg_one));
    try testing.expectEqual(@as(Cell, std.math.maxInt(Cell)), c_api.to_cell(neg_one, &vm.vm_asm));
    try testing.expectEqual(@as(u32, 0xffffffff), c_api.to_unsigned_4(neg_one, &vm.vm_asm));
    try testing.expectEqual(@as(Fixnum, -1), c_api.to_fixnum(neg_one, &vm.vm_asm));
    try testing.expectEqual(@as(Fixnum, -1), c_api.to_fixnum_strict(neg_one, &vm.vm_asm));

    // allotBignumFromSignedCell preserves sign for 0, positive, and negative values
    for ([_]i64{ 0, 1, 42, -42, std.math.maxInt(i64), std.math.minInt(i64) }) |v| {
        const tagged = vm.allotBignumFromSignedCell(v);
        try testing.expect(layouts.hasTag(tagged, .bignum));
        const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(tagged));
        try testing.expectEqual(v < 0, bn.isNegative());
        try testing.expectEqual(v, bignum.toInt64(bn));
    }

    // overflow_fixnum_multiply direct construction matches bignum.multiply
    for ([_]struct { a: Fixnum, b: Fixnum }{
        .{ .a = fixnum.fixnum_max, .b = fixnum.fixnum_max },
        .{ .a = fixnum.fixnum_min, .b = fixnum.fixnum_min },
        .{ .a = fixnum.fixnum_min, .b = -1 },
        .{ .a = fixnum.fixnum_max, .b = -2 },
        .{ .a = fixnum.fixnum_min, .b = fixnum.fixnum_max },
    }) |tc| {
        const prev_top = vm.vm_asm.ctx.datastack;
        vm.vm_asm.ctx.push(layouts.tagFixnum(0)); // overflow_fixnum_multiply replaces TOS
        c_api.overflow_fixnum_multiply(tc.a, tc.b, &vm.vm_asm);
        const got_cell = vm.vm_asm.ctx.pop();
        try testing.expectEqual(prev_top, vm.vm_asm.ctx.datastack);
        try testing.expect(layouts.hasTag(got_cell, .bignum));
        const got: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(got_cell));
        const expected = try bignum.multiply(
            vm,
            try bignum.fromFixnum(vm, tc.a),
            try bignum.fromFixnum(vm, tc.b),
        );
        try testing.expect(bignum.equal(got, expected));
    }
}
