// bignum.zig - Arbitrary precision integers integrated with the Factor VM.
// Contains shared representation/helpers and VM-facing arithmetic/allocation.

const std = @import("std");
const layouts = @import("layouts.zig");
const objects = @import("objects.zig");
const Cell = layouts.Cell;
const Fixnum = layouts.Fixnum;

// Möller–Granlund 2-by-1 reciprocal division (Algorithms 2 & 4, IEEE TC 2011).
// Precompute once per divisor d_norm (with bit 63 set) with zero divisions,
// then each 128÷64 step executes in ~2 multiplies instead of __udivti3 / divq.
const invert_limb_table: [256]u16 = blk: {
    @setEvalBranchQuota(2000);
    var t: [256]u16 = undefined;
    for (0..256) |i| {
        t[i] = @intCast(((1 << 19) - 3 * (1 << 8)) / (256 + i));
    }
    break :blk t;
};

pub inline fn invertLimb64(d_norm: u64) u64 {
    std.debug.assert((d_norm >> 63) == 1);
    const d0: u64 = d_norm & 1;
    const d9: usize = @intCast(d_norm >> 55);
    const d40: u64 = (d_norm >> 24) + 1;
    const d63: u64 = (d_norm >> 1) + d0;
    const v0: u64 = invert_limb_table[d9 - 256];
    const v1: u64 = (v0 << 11) - ((v0 * v0 * d40) >> 40) - 1;
    const v2: u64 = (v1 << 13) + ((v1 * ((@as(u64, 1) << 60) - v1 * d40)) >> 47);
    const e: u64 = (0 -% (v2 *% d63)) +% ((v2 >> 1) * d0);
    var v3: u64 = (v2 << 31) +% @as(u64, @truncate((@as(u128, v2) * e) >> 65));
    const prod: u128 = @as(u128, v3) * d_norm;
    const hi: u64 = @truncate(prod >> 64);
    const lo: u64 = @truncate(prod);
    if (hi < ~d_norm or ~lo >= d_norm) {
        v3 +%= 1;
    }
    return v3;
}

pub inline fn divmodPreinv64(hi: u64, lo: u64, d_norm: u64, inv: u64) struct { q: u64, r: u64 } {
    std.debug.assert((d_norm >> 63) == 1 and hi < d_norm);
    const prod: u128 = @as(u128, inv) * hi + ((@as(u128, hi) << 64) | lo);
    var q1: u64 = @truncate(prod >> 64);
    const q0: u64 = @truncate(prod);
    q1 +%= 1;
    var r: u64 = lo -% (q1 *% d_norm);
    if (r > q0) {
        q1 -%= 1;
        r +%= d_norm;
    }
    if (r >= d_norm) {
        q1 +%= 1;
        r -%= d_norm;
    }
    return .{ .q = q1, .r = r };
}

// Digit type definitions.
pub const Digit = Cell;
pub const SignedDigit = Fixnum;
pub const TwoDigit = i128;

// Bit width constants.
pub const DIGIT_BITS: layouts.CellShift = @bitSizeOf(Cell) - 2;

// Radix and masks.
pub const RADIX: Cell = @as(Cell, 1) << DIGIT_BITS;
pub const DIGIT_MASK: Cell = RADIX - 1;

// Half-digit constants for single-digit division specializations.
pub const HALF_DIGIT_BITS: layouts.CellShift = DIGIT_BITS / 2;
pub const HALF_DIGIT_MASK: Cell = (@as(Cell, 1) << HALF_DIGIT_BITS) - 1;
pub const RADIX_ROOT: Cell = @as(Cell, 1) << HALF_DIGIT_BITS;

pub fn countDigitsUnsigned(value: anytype) Cell {
    if (value == 0) return 0;
    const T = @TypeOf(value);
    const bitlen: Cell = @intCast(@bitSizeOf(T) - @clz(value));
    return (bitlen + DIGIT_BITS - 1) / DIGIT_BITS;
}

pub const Comparison = enum {
    less,
    equal,
    greater,
};

// Bignum structure: header + tagged capacity + sign slot + digits.
pub const Bignum = extern struct {
    const Self = @This();

    header: Cell,
    capacity: Cell, // tagged fixnum = digit_count + 1

    pub const type_number = layouts.TypeTag.bignum;
    pub const element_size = @sizeOf(Cell);

    pub fn rawData(self: *const Self) [*]Cell {
        const base: [*]u8 = @ptrCast(@constCast(self));
        return @ptrCast(@alignCast(base + @sizeOf(Bignum)));
    }

    pub fn length(self: *const Bignum) Cell {
        return layouts.untagFixnumFast(self.capacity) -| 1;
    }

    pub fn rawCapacity(self: *const Bignum) Cell {
        return layouts.untagFixnumFast(self.capacity);
    }

    pub fn isNegative(self: *const Bignum) bool {
        std.debug.assert(self.rawCapacity() > 0);
        return self.rawData()[0] != 0;
    }

    pub fn setNegative(self: *Bignum, negative: bool) void {
        self.rawData()[0] = if (negative) 1 else 0;
    }

    pub fn isZero(self: *const Bignum) bool {
        return self.length() == 0;
    }

    pub fn digits(self: *const Bignum) [*]Cell {
        return self.rawData() + 1;
    }

    pub fn getDigit(self: *const Bignum, index: Cell) Cell {
        std.debug.assert(index < self.length());
        return self.digits()[index];
    }

    pub fn setDigit(self: *Bignum, index: Cell, value: Cell) void {
        std.debug.assert(index < self.length());
        self.digits()[index] = value;
    }

    pub fn initialize(self: *Bignum, len: Cell, negative: bool) void {
        const obj: *layouts.Object = @ptrCast(self);
        obj.initialize(.bignum);
        self.capacity = layouts.tagFixnum(@intCast(len + 1));
        self.setNegative(negative);
    }
};

pub const DivisionResult = struct {
    quotient: *Bignum,
    remainder: *Bignum,
};

pub fn compareUnsigned(x: *const Bignum, y: *const Bignum) Comparison {
    const x_len = x.length();
    const y_len = y.length();

    if (x_len < y_len) return .less;
    if (x_len > y_len) return .greater;

    const xd = x.digits();
    const yd = y.digits();
    var i: Cell = x_len;
    while (i > 0) {
        i -= 1;
        if (xd[i] < yd[i]) return .less;
        if (xd[i] > yd[i]) return .greater;
    }

    return .equal;
}

pub fn equal(x: *const Bignum, y: *const Bignum) bool {
    if (x == y) return true;
    const x_len = x.length();
    const y_len = y.length();
    if (x_len != y_len) return false;
    if (x_len == 0) return true;
    if (x.isNegative() != y.isNegative()) return false;
    return std.mem.eql(Cell, x.digits()[0..x_len], y.digits()[0..y_len]);
}

pub fn compare(x: *const Bignum, y: *const Bignum) Comparison {
    if (x == y) return .equal;
    if (x.isZero()) {
        if (y.isZero()) return .equal;
        return if (y.isNegative()) .greater else .less;
    }
    if (y.isZero()) {
        return if (x.isNegative()) .less else .greater;
    }

    if (x.isNegative() and !y.isNegative()) return .less;
    if (!x.isNegative() and y.isNegative()) return .greater;

    const mag_cmp = compareUnsigned(x, y);
    if (x.isNegative()) {
        return switch (mag_cmp) {
            .less => .greater,
            .equal => .equal,
            .greater => .less,
        };
    }
    return mag_cmp;
}

// Floor of log2(|x|), returning 0 for 0 (matches C++ primitive_bignum_log2).
pub fn log2(x: *const Bignum) Cell {
    if (x.isZero()) return 0;

    const len = x.length();
    const top_digit = x.getDigit(len - 1);
    if (top_digit == 0) return (len - 1) * DIGIT_BITS;

    return (len - 1) * DIGIT_BITS + @as(Cell, (@bitSizeOf(Cell) - 1) - @clz(top_digit));
}

// VM integration helpers
const vm_mod = @import("vm.zig");
const FactorVM = vm_mod.FactorVM;

fn cachedBignum(vm: *FactorVM, which: objects.SpecialObject) ?*Bignum {
    const tagged = vm.vm_asm.special_objects[@backingInt(which)];
    if (tagged == layouts.false_object) return null;
    return @ptrFromInt(layouts.UNTAG(tagged));
}

fn zeroBignum(vm: *FactorVM) !*Bignum {
    if (cachedBignum(vm, .bignum_zero)) |z| return z;
    return allocBignumZeroed(vm, 0, false);
}

fn oneBignum(vm: *FactorVM, negative: bool) !*Bignum {
    const which: objects.SpecialObject = if (negative) .bignum_neg_one else .bignum_pos_one;
    if (cachedBignum(vm, which)) |o| return o;
    return allocBignumWithDigit(vm, 1, negative, 1);
}

fn digitToBignum(vm: *FactorVM, digit: Cell, negative: bool) !*Bignum {
    if (digit == 0) return zeroBignum(vm);
    if (digit == 1) return oneBignum(vm, negative);
    return allocBignumWithDigit(vm, 1, negative, digit);
}

// Convert bignum to fixnum (truncates mod 2^W in O(1))
pub fn toFixnum(bn: *const Bignum) Fixnum {
    const len = bn.length();
    if (len == 0) return 0;

    const result: Cell = if (len == 1)
        bn.getDigit(0)
    else
        (bn.getDigit(1) << DIGIT_BITS) | bn.getDigit(0);

    return if (bn.isNegative()) @bitCast(0 -% result) else @bitCast(result);
}

// Check if bignum fits in a fixnum
pub fn fitsFixnum(bn: *const Bignum) bool {
    const len = bn.length();
    if (len == 0) return true;
    if (len > 1) return false;

    const digit = bn.getDigit(0);
    const max_fixnum: Cell = @bitCast(@as(Fixnum, std.math.maxInt(Fixnum) >> @intCast(layouts.tag_bits)));

    if (bn.isNegative()) {
        // Min fixnum is -(max_fixnum + 1)
        return digit <= max_fixnum + 1;
    }
    return digit <= max_fixnum;
}

// Returns a tagged value - either a fixnum if it fits, or the bignum pointer tagged
pub fn maybeToFixnum(bn: *const Bignum) Cell {
    if (fitsFixnum(bn)) {
        return layouts.tagFixnum(toFixnum(bn));
    }
    return layouts.tagBignum(@constCast(bn));
}

const max_bignum_len: Cell = (@as(Cell, 1) << (@bitSizeOf(Cell) - layouts.tag_bits - 2)) - 1;

// Allocate bignum in VM nursery
pub fn allocBignum(vm: *FactorVM, len: Cell, negative: bool) !*Bignum {
    if (len >= max_bignum_len) return error.OutOfMemory;
    const words = len + 1;
    const payload_bytes = words * @sizeOf(Cell);
    const total_size = @sizeOf(Bignum) + payload_bytes;
    const tagged = vm.allotObject(.bignum, total_size) orelse return error.OutOfMemory;
    const bn: *Bignum = @ptrFromInt(layouts.UNTAG(tagged));
    bn.initialize(len, negative);
    return bn;
}

// Allocate zeroed bignum in VM nursery
pub fn allocBignumZeroed(vm: *FactorVM, len: Cell, negative: bool) !*Bignum {
    const bn = try allocBignum(vm, len, negative);
    @memset(bn.digits()[0..len], 0);
    return bn;
}

fn fromUnsignedMagnitude(vm: *FactorVM, comptime T: type, abs_n: T, negative: bool) !*Bignum {
    if (abs_n == 0) {
        return zeroBignum(vm);
    }
    if (abs_n == 1) {
        return oneBignum(vm, negative);
    }

    if (abs_n < RADIX) {
        const bn = try allocBignum(vm, 1, negative);
        bn.setDigit(0, @intCast(abs_n & DIGIT_MASK));
        return bn;
    }

    const count: Cell = countDigitsUnsigned(abs_n);
    const bn = try allocBignum(vm, count, negative);
    var val = abs_n;
    var i: Cell = 0;
    while (val != 0) : (i += 1) {
        bn.setDigit(i, @intCast(val & DIGIT_MASK));
        val >>= DIGIT_BITS;
    }
    return bn;
}

// Create bignum from signed 64-bit integer (VM version)
pub fn fromInt64(vm: *FactorVM, n: i64) !*Bignum {
    const negative = n < 0;
    const abs_n: u64 = if (negative) @bitCast(-%n) else @bitCast(n);
    return fromUnsignedMagnitude(vm, u64, abs_n, negative);
}

// Create bignum from unsigned 64-bit integer (VM version)
pub fn fromUint64(vm: *FactorVM, n: u64) !*Bignum {
    return fromUnsignedMagnitude(vm, u64, n, false);
}

// Create bignum from signed 128-bit integer (used by overflow_fixnum_multiply)
pub fn fromInt128(vm: *FactorVM, n: i128) !*Bignum {
    const negative = n < 0;
    const abs_n: u128 = if (negative) @bitCast(-%n) else @bitCast(n);
    return fromUnsignedMagnitude(vm, u128, abs_n, negative);
}

// Convert bignum to signed 64-bit integer (may overflow)
pub fn toInt64(bn: *const Bignum) i64 {
    return @bitCast(toUint64(bn));
}

// Convert bignum to unsigned 64-bit integer (truncates mod 2^64 in O(1))
pub fn toUint64(bn: *const Bignum) u64 {
    const len = bn.length();
    if (len == 0) return 0;

    const max_digits: Cell = (64 + @as(Cell, DIGIT_BITS) - 1) / DIGIT_BITS;
    var i: Cell = @min(len, max_digits);
    var result: u64 = 0;
    while (i > 0) {
        i -= 1;
        result = (result << DIGIT_BITS) | @as(u64, bn.getDigit(i));
    }

    return if (bn.isNegative()) 0 -% result else result;
}

// Create bignum from fixnum using VM nursery
pub fn fromFixnum(vm: *FactorVM, n: Fixnum) !*Bignum {
    const negative = n < 0;
    const abs_n: Cell = if (negative) @bitCast(-%n) else @bitCast(n);
    return fromUnsignedMagnitude(vm, Cell, abs_n, negative);
}

// Convert bignum to cell (two's complement, matching toUint64)
pub fn toCell(bn: *const Bignum) Cell {
    return @truncate(toUint64(bn));
}

// Bignum arithmetic using VM nursery allocation
pub fn add(vm: *FactorVM, x: *const Bignum, y: *const Bignum) !*Bignum {
    if (x.isZero()) return @constCast(y);
    if (y.isZero()) return @constCast(x);

    // Same sign: add magnitudes
    if (x.isNegative() == y.isNegative()) {
        return addUnsigned(vm, x, y, x.isNegative());
    }

    // Different signs: subtract magnitudes
    const cmp = compareUnsigned(x, y);
    return switch (cmp) {
        .equal => zeroBignum(vm),
        .less => subtractUnsigned(vm, y, x, y.isNegative()),
        .greater => subtractUnsigned(vm, x, y, x.isNegative()),
    };
}

pub fn subtract(vm: *FactorVM, x: *const Bignum, y: *const Bignum) !*Bignum {
    if (y.isZero()) return @constCast(x);
    if (x.isZero()) return negateBignum(vm, y);

    // Different signs: add magnitudes
    if (x.isNegative() != y.isNegative()) {
        return addUnsigned(vm, x, y, x.isNegative());
    }

    // Same sign: subtract magnitudes
    const cmp = compareUnsigned(x, y);
    return switch (cmp) {
        .equal => zeroBignum(vm),
        .less => subtractUnsigned(vm, y, x, !x.isNegative()),
        .greater => subtractUnsigned(vm, x, y, x.isNegative()),
    };
}

pub fn multiply(vm: *FactorVM, x: *const Bignum, y: *const Bignum) !*Bignum {
    if (x == y) {
        return square(vm, x);
    }
    if (x.isZero() or y.isZero()) {
        return zeroBignum(vm);
    }

    const x_len = x.length();
    const y_len = y.length();

    // Check for multiplication by 1 or -1
    if (x_len == 1 and x.getDigit(0) == 1) {
        if (x.isNegative()) {
            return negateBignum(vm, y);
        }
        return @constCast(y);
    }
    if (y_len == 1 and y.getDigit(0) == 1) {
        if (y.isNegative()) {
            return negateBignum(vm, x);
        }
        return @constCast(x);
    }

    const result_negative = x.isNegative() != y.isNegative();

    // Fast path: single-digit multiplier (O(n) instead of O(n²))
    if (y_len == 1) {
        return multiplyBySingleDigitVM(vm, x, y.getDigit(0), result_negative);
    }
    if (x_len == 1) {
        return multiplyBySingleDigitVM(vm, y, x.getDigit(0), result_negative);
    }

    return try multiplyUnsigned(vm, x, y, result_negative);
}

// Square - optimized multiplication by self (VM version)
pub fn square(vm: *FactorVM, x_in: *const Bignum) !*Bignum {
    const length = x_in.length();
    if (length == 0) {
        return zeroBignum(vm);
    }
    if (length == 1) {
        const d: Cell = x_in.getDigit(0);
        if (d == 1) return oneBignum(vm, false);
        const prod: u128 = @as(u128, d) * d;
        const hi: Cell = @intCast(prod >> DIGIT_BITS);
        const z = try allocBignum(vm, if (hi != 0) 2 else 1, false);
        z.setDigit(0, @truncate(prod & DIGIT_MASK));
        if (hi != 0) z.setDigit(1, hi);
        return z;
    }

    // Root x to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const z = try allocBignumZeroed(vm, length + length, false);

    // Re-derive x after potential GC
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const x_digits = x.digits()[0..length];
    const z_digits = z.digits()[0 .. length + length];

    const scratch_size = karatsubaScratchSize(length);
    var stack_scratch: [1536]Cell = undefined;
    var heap_scratch: ?[]Cell = null;
    defer if (heap_scratch) |s| vm.allocator.free(s);
    const scratch: []Cell = if (scratch_size == 0)
        stack_scratch[0..0]
    else if (scratch_size <= stack_scratch.len)
        stack_scratch[0..scratch_size]
    else blk: {
        const s = vm.allocator.alloc(Cell, scratch_size) catch return error.OutOfMemory;
        heap_scratch = s;
        break :blk s;
    };
    squareDigits(x_digits, z_digits, scratch);

    return trim(vm, z);
}

pub fn quotient(vm: *FactorVM, numerator: *const Bignum, denominator: *const Bignum) !*Bignum {
    if (denominator.isZero()) {
        return error.DivisionByZero;
    }
    if (numerator.isZero()) {
        return zeroBignum(vm);
    }

    const q_negative = numerator.isNegative() != denominator.isNegative();
    const cmp = compareUnsigned(numerator, denominator);
    return switch (cmp) {
        .equal => oneBignum(vm, q_negative),
        .less => zeroBignum(vm),
        .greater => blk: {
            if (denominator.length() == 1) {
                const d = denominator.getDigit(0);
                if (d == 1) {
                    break :blk if (numerator.isNegative() == q_negative)
                        @constCast(numerator)
                    else
                        copyBignumWithSign(vm, numerator, q_negative);
                }
                break :blk divideBySingleDigitQuotientOnly(vm, numerator, d, q_negative);
            }
            break :blk divideKnuthQuotientOnly(vm, numerator, denominator, q_negative);
        },
    };
}

pub fn divmod(vm: *FactorVM, numerator: *const Bignum, denominator: *const Bignum) !DivisionResult {
    if (denominator.isZero()) {
        return error.DivisionByZero;
    }

    if (numerator.isZero()) {
        const q = try zeroBignum(vm);
        return .{ .quotient = q, .remainder = q };
    }

    // Root inputs for the .less and .greater cases
    var num_cell: Cell = layouts.tagBignum(@constCast(numerator));
    var den_cell: Cell = layouts.tagBignum(@constCast(denominator));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&num_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&den_cell);
    defer _ = vm.data_roots.pop();

    const q_negative = numerator.isNegative() != denominator.isNegative();
    const r_negative = numerator.isNegative();

    const cmp = compareUnsigned(numerator, denominator);
    return switch (cmp) {
        .equal => blk: {
            const q = try oneBignum(vm, q_negative);
            var q_cell: Cell = layouts.tagBignum(q);
            std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
            vm.data_roots.appendAssumeCapacity(&q_cell);
            defer _ = vm.data_roots.pop();
            const r = try zeroBignum(vm);
            break :blk .{
                .quotient = @ptrFromInt(layouts.UNTAG(q_cell)),
                .remainder = r,
            };
        },
        .less => blk: {
            const q = try zeroBignum(vm);
            const num: *Bignum = @ptrFromInt(layouts.UNTAG(num_cell));
            break :blk .{ .quotient = q, .remainder = num };
        },
        .greater => blk: {
            const num: *const Bignum = @ptrFromInt(layouts.UNTAG(num_cell));
            const den: *const Bignum = @ptrFromInt(layouts.UNTAG(den_cell));
            if (den.length() == 1 and den.getDigit(0) == 1) {
                const q = if (num.isNegative() == q_negative)
                    @constCast(num)
                else
                    try copyBignumWithSign(vm, num, q_negative);
                var q_cell: Cell = layouts.tagBignum(q);
                std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
                vm.data_roots.appendAssumeCapacity(&q_cell);
                defer _ = vm.data_roots.pop();
                const r = try zeroBignum(vm);
                break :blk .{
                    .quotient = @ptrFromInt(layouts.UNTAG(q_cell)),
                    .remainder = r,
                };
            }
            break :blk try divideUnsigned(vm, num, den, q_negative, r_negative);
        },
    };
}

pub fn shift(vm: *FactorVM, x: *const Bignum, shift_amt: Fixnum) !*Bignum {
    if (x.isZero() or shift_amt == 0) {
        return @constCast(x);
    }

    if (shift_amt > 0) {
        return shiftLeft(vm, x, @intCast(shift_amt));
    } else {
        // Single-pass arithmetic right shift for negative numbers:
        // (-M) >> s = -((M >> s) + (any shifted-out bit != 0))
        const rshift: Cell = @abs(shift_amt);
        if (x.isNegative()) {
            return shiftRightNegative(vm, x, rshift);
        }
        return shiftRight(vm, x, rshift);
    }
}

fn shiftRightNegative(vm: *FactorVM, x_in: *const Bignum, shift_amt: Cell) !*Bignum {
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const len = x_in.length();
    const digit_shift = shift_amt / DIGIT_BITS;
    const bit_shift: layouts.CellShift = @intCast(shift_amt % DIGIT_BITS);

    if (digit_shift >= len) {
        // M > 0 and all bits are shifted out => -1
        return oneBignum(vm, true);
    }

    const res_len = len - digit_shift;
    // When bit_shift > 0, top shifted limb < RADIX/2 so + carry <= RADIX/2 < RADIX
    // and can never carry into res_len.
    const alloc_len = if (bit_shift == 0) res_len + 1 else res_len;
    const result = try allocBignum(vm, alloc_len, true);
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const src = x.digits();
    const dst = result.digits();

    var carry: Cell = 0;
    for (0..digit_shift) |i| {
        if (src[i] != 0) {
            carry = 1;
            break;
        }
    }
    if (carry == 0 and bit_shift > 0) {
        const low_mask: Cell = (@as(Cell, 1) << bit_shift) - 1;
        if ((src[digit_shift] & low_mask) != 0) {
            carry = 1;
        }
    }

    if (bit_shift == 0) {
        var i: usize = 0;
        if (carry != 0) {
            while (i < res_len) : (i += 1) {
                const sum = src[digit_shift + i] + 1;
                if (sum < RADIX) {
                    dst[i] = sum;
                    carry = 0;
                    i += 1;
                    break;
                }
                dst[i] = 0;
            }
        }
        if (i < res_len) {
            @memcpy(dst[i..res_len], src[digit_shift + i .. digit_shift + res_len]);
        }
        dst[res_len] = carry;
        return if (carry != 0) result else trim(vm, result);
    }

    const inv_shift: layouts.CellShift = @intCast(DIGIT_BITS - @as(usize, bit_shift));
    for (0..res_len - 1) |i| {
        const low = src[digit_shift + i] >> bit_shift;
        const high = (src[digit_shift + i + 1] << inv_shift) & DIGIT_MASK;
        const sum = (low | high) + carry;
        dst[i] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
    }
    const last = (src[len - 1] >> bit_shift) + carry;
    dst[res_len - 1] = last;
    return if (last != 0) result else trim(vm, result);
}

// Bignum bitwise operations. Sign-case routing is identical for all three
// ops, so we unify into a single comptime-parameterized entry point.
fn bitwiseOp(vm: *FactorVM, x: *const Bignum, y: *const Bignum, comptime op: BitwiseOp) !*Bignum {
    if (!x.isNegative() and !y.isNegative()) {
        return bignumPosPosOp(vm, x, y, op);
    }
    if (x.isNegative() and y.isNegative()) {
        return bignumNegNegOp(vm, x, y, op);
    }
    // One positive, one negative — positive arg must be first
    if (x.isNegative()) {
        return bignumPosNegOp(vm, y, x, op);
    }
    return bignumPosNegOp(vm, x, y, op);
}

pub fn bitAnd(vm: *FactorVM, x: *const Bignum, y: *const Bignum) !*Bignum {
    return bitwiseOp(vm, x, y, .and_op);
}

pub fn bitOr(vm: *FactorVM, x: *const Bignum, y: *const Bignum) !*Bignum {
    return bitwiseOp(vm, x, y, .or_op);
}

pub fn bitXor(vm: *FactorVM, x: *const Bignum, y: *const Bignum) !*Bignum {
    return bitwiseOp(vm, x, y, .xor_op);
}

const BitwiseOp = enum { and_op, or_op, xor_op };

// Positive-positive bitwise op with direct nursery allocation.
// does digit-wise operation in place. No malloc/free intermediate.
fn bignumPosPosOp(vm: *FactorVM, x_in: *const Bignum, y_in: *const Bignum, comptime op: BitwiseOp) !*Bignum {
    if (x_in.isZero()) {
        return switch (op) {
            .and_op => zeroBignum(vm),
            .or_op, .xor_op => @constCast(y_in),
        };
    }
    if (y_in.isZero()) {
        return switch (op) {
            .and_op => zeroBignum(vm),
            .or_op, .xor_op => @constCast(x_in),
        };
    }

    // Root both inputs — allocBignum can trigger GC
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    var y_cell: Cell = layouts.tagBignum(@constCast(y_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&y_cell);
    defer _ = vm.data_roots.pop();

    const x_len = x_in.length();
    const y_len = y_in.length();
    // AND result can't exceed the shorter operand; OR/XOR need the longer
    const alloc_len = switch (op) {
        .and_op => @min(x_len, y_len),
        .or_op, .xor_op => @max(x_len, y_len),
    };

    // Allocate result directly in nursery (may trigger GC)
    const bn = try allocBignum(vm, alloc_len, false);

    // Re-derive pointers after potential GC, pre-compute digit slices
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const y: *const Bignum = @ptrFromInt(layouts.UNTAG(y_cell));
    const xl = x.length();
    const yl = y.length();
    const x_digits = x.digits();
    const y_digits = y.digits();
    const r_digits = bn.digits();
    const min_len = @min(xl, yl);

    // Phase 1: both operands have digits
    for (0..min_len) |i| {
        r_digits[i] = switch (op) {
            .and_op => x_digits[i] & y_digits[i],
            .or_op => x_digits[i] | y_digits[i],
            .xor_op => x_digits[i] ^ y_digits[i],
        };
    }

    // Phase 2: only the longer operand has digits (AND doesn't need this)
    if (op != .and_op) {
        const max_len = @max(xl, yl);
        if (xl > yl) {
            @memcpy(r_digits[min_len..max_len], x_digits[min_len..max_len]);
        } else if (yl > xl) {
            @memcpy(r_digits[min_len..max_len], y_digits[min_len..max_len]);
        }
    }

    // OR with trimmed inputs: top digit is at least the longer operand's
    // top digit (non-zero), so no leading zeros possible.
    if (op == .or_op) return bn;

    // AND and XOR can produce leading zeros — trim needed
    return trim(vm, bn);
}

// Positive-negative bitwise op with direct nursery allocation.
// Converts arg2 to two's complement on the fly, no intermediate malloc.
fn bignumPosNegOp(vm: *FactorVM, arg1_in: *const Bignum, arg2_in: *const Bignum, comptime op: BitwiseOp) !*Bignum {
    std.debug.assert(!arg1_in.isNegative() and arg2_in.isNegative());

    // Root both inputs
    var arg1_cell: Cell = layouts.tagBignum(@constCast(arg1_in));
    var arg2_cell: Cell = layouts.tagBignum(@constCast(arg2_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&arg1_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&arg2_cell);
    defer _ = vm.data_roots.pop();

    const arg1_len = arg1_in.length();
    const arg2_len = arg2_in.length();
    const neg_p = (op == .or_op or op == .xor_op);
    const max_len = switch (op) {
        .and_op => arg1_len,
        .or_op => arg2_len,
        .xor_op => @max(arg1_len, arg2_len) + 1,
    };

    const bn = try allocBignum(vm, max_len, neg_p);

    // Re-derive after potential GC, pre-compute digit slices
    const arg1: *const Bignum = @ptrFromInt(layouts.UNTAG(arg1_cell));
    const arg2: *const Bignum = @ptrFromInt(layouts.UNTAG(arg2_cell));
    const a1_len = arg1.length();
    const a2_len = arg2.length();
    const a1_digits = arg1.digits();
    const a2_digits = arg2.digits();
    const r_digits = bn.digits();

    // Convert arg2 from sign-magnitude to two's complement on the fly.
    // Two's complement: ~digit & MASK + carry. Once carry drops to 0
    // (typically after 1-2 digits), the conversion simplifies to just
    // ~digit & MASK with no carry branch, so we split into two loops.
    var i: usize = 0;
    var carry2: Cell = 1;

    // Phase 1: carry is live (typically 1-2 iterations)
    while (i < max_len and carry2 != 0) : (i += 1) {
        const digit1: Cell = if (i < a1_len) a1_digits[i] else 0;
        const raw_digit2: Cell = if (i < a2_len) a2_digits[i] else 0;
        var digit2: Cell = ((~raw_digit2) & DIGIT_MASK) +% 1;
        if (digit2 < RADIX) {
            carry2 = 0;
        } else {
            digit2 = digit2 -% RADIX;
        }
        r_digits[i] = switch (op) {
            .and_op => digit1 & digit2,
            .or_op => digit1 | digit2,
            .xor_op => digit1 ^ digit2,
        };
    }

    // Phase 2: carry is dead — branch-free inversion
    while (i < max_len) : (i += 1) {
        const digit1: Cell = if (i < a1_len) a1_digits[i] else 0;
        const raw_digit2: Cell = if (i < a2_len) a2_digits[i] else 0;
        const digit2: Cell = (~raw_digit2) & DIGIT_MASK;
        r_digits[i] = switch (op) {
            .and_op => digit1 & digit2,
            .or_op => digit1 | digit2,
            .xor_op => digit1 ^ digit2,
        };
    }

    // If result is negative, convert back from two's complement to sign-magnitude
    if (neg_p) {
        negateMagnitude(bn);
    }

    return trim(vm, bn);
}

// Negative-negative bitwise op with direct nursery allocation.
fn bignumNegNegOp(vm: *FactorVM, arg1_in: *const Bignum, arg2_in: *const Bignum, comptime op: BitwiseOp) !*Bignum {
    std.debug.assert(arg1_in.isNegative() and arg2_in.isNegative());

    // Root both inputs
    var arg1_cell: Cell = layouts.tagBignum(@constCast(arg1_in));
    var arg2_cell: Cell = layouts.tagBignum(@constCast(arg2_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&arg1_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&arg2_cell);
    defer _ = vm.data_roots.pop();

    const arg1_len = arg1_in.length();
    const arg2_len = arg2_in.length();
    const neg_p = (op == .and_op or op == .or_op);
    const max_len = switch (op) {
        .or_op => @min(arg1_len, arg2_len),
        .xor_op => @max(arg1_len, arg2_len),
        .and_op => @max(arg1_len, arg2_len) + 1,
    };

    const bn = try allocBignum(vm, max_len, neg_p);

    // Re-derive after potential GC, pre-compute digit slices
    const arg1: *const Bignum = @ptrFromInt(layouts.UNTAG(arg1_cell));
    const arg2: *const Bignum = @ptrFromInt(layouts.UNTAG(arg2_cell));
    const a1_len = arg1.length();
    const a2_len = arg2.length();
    const a1_digits = arg1.digits();
    const a2_digits = arg2.digits();
    const r_digits = bn.digits();

    var i: usize = 0;
    var carry1: Cell = 1;
    var carry2: Cell = 1;

    // Phase 1: both carries live
    while (i < max_len and (carry1 | carry2) != 0) : (i += 1) {
        const raw_digit1: Cell = if (i < a1_len) a1_digits[i] else 0;
        var digit1: Cell = ((~raw_digit1) & DIGIT_MASK) +% carry1;
        if (digit1 < RADIX) {
            carry1 = 0;
        } else {
            digit1 = digit1 -% RADIX;
        }
        const raw_digit2: Cell = if (i < a2_len) a2_digits[i] else 0;
        var digit2: Cell = ((~raw_digit2) & DIGIT_MASK) +% carry2;
        if (digit2 < RADIX) {
            carry2 = 0;
        } else {
            digit2 = digit2 -% RADIX;
        }
        r_digits[i] = switch (op) {
            .and_op => digit1 & digit2,
            .or_op => digit1 | digit2,
            .xor_op => digit1 ^ digit2,
        };
    }

    // Phase 2: both carries dead — branch-free inversion
    while (i < max_len) : (i += 1) {
        const raw_digit1: Cell = if (i < a1_len) a1_digits[i] else 0;
        const digit1: Cell = (~raw_digit1) & DIGIT_MASK;
        const raw_digit2: Cell = if (i < a2_len) a2_digits[i] else 0;
        const digit2: Cell = (~raw_digit2) & DIGIT_MASK;
        r_digits[i] = switch (op) {
            .and_op => digit1 & digit2,
            .or_op => digit1 | digit2,
            .xor_op => digit1 ^ digit2,
        };
    }

    // If result is negative, convert back from two's complement to sign-magnitude
    if (neg_p) {
        negateMagnitude(bn);
    }

    return trim(vm, bn);
}

// Negate magnitude in place (two's complement conversion).
fn negateMagnitude(arg: *Bignum) void {
    const len = arg.length();
    const d = arg.digits();
    var carry: Cell = 1;
    for (0..len) |i| {
        var digit: Cell = ((~d[i]) & DIGIT_MASK) +% carry;
        if (digit < RADIX) {
            carry = 0;
        } else {
            digit = digit -% RADIX;
            carry = 1;
        }
        d[i] = digit;
    }
}

// Bignum bitwise NOT: ~x = -(x+1)
// Direct nursery allocation, no BignumOps intermediate.
pub fn bitNot(vm: *FactorVM, x: *const Bignum) !*Bignum {
    if (x.isZero()) {
        // ~0 = -1
        return oneBignum(vm, true);
    }
    if (x.isNegative()) {
        // ~(-n) = n - 1: subtract 1 from magnitude, result positive
        return subtractOneMagnitude(vm, x, false);
    } else {
        // ~n = -(n + 1): add 1 to magnitude, result negative
        return addOneMagnitude(vm, x, true);
    }
}

// Add 1 to magnitude of x, set sign. Result allocated in nursery.
fn addOneMagnitude(vm: *FactorVM, x_in: *const Bignum, negative: bool) !*Bignum {
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const x_len = x_in.length();
    const r = try allocBignum(vm, x_len, negative);
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const xd = x.digits();
    const rd = r.digits();

    var i: usize = 0;
    var carry: Cell = 1;
    while (i < x_len) : (i += 1) {
        if (xd[i] == DIGIT_MASK) {
            rd[i] = 0;
        } else {
            rd[i] = xd[i] + 1;
            carry = 0;
            i += 1;
            break;
        }
    }
    if (i < x_len) {
        @memcpy(rd[i..x_len], xd[i..x_len]);
    }

    if (carry != 0) {
        var r_cell: Cell = layouts.tagBignum(r);
        std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
        vm.data_roots.appendAssumeCapacity(&r_cell);
        defer _ = vm.data_roots.pop();
        const r2 = try allocBignum(vm, x_len + 1, negative);
        const rr: *const Bignum = @ptrFromInt(layouts.UNTAG(r_cell));
        @memcpy(r2.digits()[0..x_len], rr.digits()[0..x_len]);
        r2.setDigit(x_len, 1);
        return r2;
    }
    return r;
}

// Subtract 1 from magnitude of x, set sign. Result allocated in nursery.
// Precondition: x is not zero (caller must check).
fn subtractOneMagnitude(vm: *FactorVM, x_in: *const Bignum, negative: bool) !*Bignum {
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const x_len = x_in.length();
    const r = try allocBignum(vm, x_len, negative);
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const xd = x.digits();
    const rd = r.digits();

    var i: usize = 0;
    var borrow: Cell = 1;
    while (i < x_len) : (i += 1) {
        if (xd[i] == 0) {
            rd[i] = DIGIT_MASK;
        } else {
            rd[i] = xd[i] - 1;
            borrow = 0;
            i += 1;
            break;
        }
    }
    std.debug.assert(borrow == 0);
    if (i < x_len) {
        @memcpy(rd[i..x_len], xd[i..x_len]);
    }
    return trim(vm, r);
}

// Bignum remainder (modulo)
// Uses divmod (nursery allocation) directly, no BignumOps intermediate.
pub fn remainder(vm: *FactorVM, numerator: *const Bignum, denominator: *const Bignum) !*Bignum {
    if (denominator.isZero()) {
        return error.DivisionByZero;
    }
    if (numerator.isZero()) {
        return @constCast(numerator);
    }

    const r_negative = numerator.isNegative();
    const cmp = compareUnsigned(numerator, denominator);
    return switch (cmp) {
        .equal => zeroBignum(vm),
        .less => @constCast(numerator),
        .greater => blk: {
            if (denominator.length() == 1) {
                const d = denominator.getDigit(0);
                if (d == 1) break :blk zeroBignum(vm);
                break :blk divideBySingleDigitRemainderOnly(vm, numerator, d, r_negative);
            }
            break :blk divideKnuthRemainderOnly(vm, numerator, denominator, r_negative);
        },
    };
}

// Allocate a fresh, trimmed bignum holding the low `len` digits of `src`.
// Never mutates `src` (in particular never shrinks its capacity), so it is safe
// to call on a working buffer that a GC may have promoted out of the nursery.
fn trimmedCopy(vm: *FactorVM, src: *const Bignum, len: Cell) !*Bignum {
    std.debug.assert(len <= src.length());
    var actual = len;
    while (actual > 0 and src.getDigit(actual - 1) == 0) actual -= 1;
    const negative = actual != 0 and src.isNegative();

    var src_cell: Cell = layouts.tagBignum(@constCast(src));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&src_cell);
    defer _ = vm.data_roots.pop();

    const out = try allocBignum(vm, actual, negative);
    const s: *const Bignum = @ptrFromInt(layouts.UNTAG(src_cell));
    @memcpy(out.digits()[0..actual], s.digits()[0..actual]);
    return out;
}

fn gcdCell(xx_in: Cell, yy_in: Cell) Cell {
    var xx = xx_in;
    var yy = yy_in;
    while (yy != 0) {
        const tt = yy;
        yy = xx % yy;
        xx = tt;
    }
    return xx;
}

// Bignum GCD (greatest common divisor)
pub fn gcd(vm: *FactorVM, a: *const Bignum, b: *const Bignum) !*Bignum {
    const a_len = a.length();
    const b_len = b.length();
    if (a_len == 0) return abs(vm, b);
    if (b_len == 0) return abs(vm, a);

    // Zero-clone fast paths for 1-limb inputs.
    if (a_len == 1 and b_len == 1) {
        return digitToBignum(vm, gcdCell(a.getDigit(0), b.getDigit(0)), false);
    }
    if (a_len == 1 or b_len == 1) {
        const big = if (a_len == 1) b else a;
        const small = if (a_len == 1) a.getDigit(0) else b.getDigit(0);
        if (small == 1) return oneBignum(vm, false);
        const rem = modDigit(big, small);
        return digitToBignum(vm, gcdCell(small, rem), false);
    }

    // Lehmer's GCD. We keep two full-capacity working copies and mutate their
    // digits in place, tracking the logical lengths only in size_a/size_b. We
    // never shrink the objects' capacity: doing so on a buffer that the
    // remainder step has promoted out of the nursery would leave stale trailing
    // digits that a later heap walk (card scan / sweep) misparses as an object
    // header. This mirrors the C++ bignum_gcd, which likewise tracks sizes in
    // locals and trims only freshly-allocated copies. Every digit read below is
    // bounded by size_a/size_b, so stale high digits are never observed.
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 5);
    var b_root: Cell = layouts.tagBignum(@constCast(b));
    vm.data_roots.appendAssumeCapacity(&b_root);
    defer _ = vm.data_roots.pop();
    var a_cell: Cell = layouts.tagBignum(try copyBignumWithSign(vm, a, false));
    vm.data_roots.appendAssumeCapacity(&a_cell);
    defer _ = vm.data_roots.pop();
    var b_cell: Cell = layouts.tagBignum(try copyBignumWithSign(vm, @ptrFromInt(layouts.UNTAG(b_root)), false));
    vm.data_roots.appendAssumeCapacity(&b_cell);
    defer _ = vm.data_roots.pop();

    // Scratch roots reused each iteration for the Euclidean remainder step; GC
    // keeps whatever they currently hold updated in place.
    var tmp1_cell: Cell = 0;
    vm.data_roots.appendAssumeCapacity(&tmp1_cell);
    defer _ = vm.data_roots.pop();
    var tmp2_cell: Cell = 0;
    vm.data_roots.appendAssumeCapacity(&tmp2_cell);
    defer _ = vm.data_roots.pop();

    var a_bn: *Bignum = @ptrFromInt(layouts.UNTAG(a_cell));
    var b_bn: *Bignum = @ptrFromInt(layouts.UNTAG(b_cell));
    var size_a: Cell = a_bn.length();
    var size_b: Cell = b_bn.length();

    if (compareUnsigned(a_bn, b_bn) == .less) {
        const tmp = a_cell;
        a_cell = b_cell;
        b_cell = tmp;
        const tmp_size = size_a;
        size_a = size_b;
        size_b = tmp_size;
    }

    while (size_a > 1) {
        a_bn = @ptrFromInt(layouts.UNTAG(a_cell));
        b_bn = @ptrFromInt(layouts.UNTAG(b_cell));
        const a_digits = a_bn.digits();
        const b_digits = b_bn.digits();

        const top_a = a_digits[size_a - 1];
        const nbits: layouts.CellShift = @intCast((@bitSizeOf(Cell) - 1) - @clz(top_a));
        const shift_left: layouts.CellShift = @intCast(DIGIT_BITS - nbits);

        // Keep Lehmer inner-loop values in Cell (u64 on 64-bit, u32 on 32-bit):
        // 2^(W-2) <= x < 2^(W-1), 0 <= y <= x, and A, B, C, D <= x_0 < 2^(W-1),
        // so x + (A - 1) < 2^W and hardware udiv replaces i128 __divti3.
        var x: Cell = (a_digits[size_a - 1] << shift_left) | (a_digits[size_a - 2] >> nbits);
        var y: Cell = 0;
        if (size_b >= size_a - 1) {
            y |= b_digits[size_a - 2] >> nbits;
        }
        if (size_b >= size_a) {
            y |= b_digits[size_a - 1] << shift_left;
        }

        var A_c: Cell = 1;
        var B_c: Cell = 0;
        var C_c: Cell = 0;
        var D_c: Cell = 1;
        var k: usize = 0;
        while (true) : (k += 1) {
            const yc = y - C_c;
            if (yc == 0) break;

            const q: Cell = (x + (A_c - 1)) / yc;
            const qy: u128 = @as(u128, q) * @as(u128, y);
            if (qy > x) break;
            const t: Cell = x - @as(Cell, @intCast(qy));
            const s_wide: u128 = @as(u128, B_c) + @as(u128, q) * @as(u128, D_c);
            if (s_wide > t) break;
            const s_c: Cell = @intCast(s_wide);

            x = y;
            y = t;

            const t2: Cell = @intCast(@as(u128, A_c) + @as(u128, q) * @as(u128, C_c));
            A_c = D_c;
            B_c = C_c;
            C_c = s_c;
            D_c = t2;
        }
        const A: TwoDigit = @intCast(A_c);
        const B: TwoDigit = @intCast(B_c);
        const C: TwoDigit = @intCast(C_c);
        const D: TwoDigit = @intCast(D_c);

        if (k == 0) {
            // No Lehmer progress: take one full Euclidean step, a,b = b, a mod b.
            if (size_b == 0) {
                return trimmedCopy(vm, a_bn, size_a);
            }

            // remainder needs canonically-trimmed operands, so divide fresh
            // copies rather than the (never-resized) working buffers.
            tmp1_cell = layouts.tagBignum(try trimmedCopy(vm, @ptrFromInt(layouts.UNTAG(a_cell)), size_a));
            tmp2_cell = layouts.tagBignum(try trimmedCopy(vm, @ptrFromInt(layouts.UNTAG(b_cell)), size_b));
            const e: *const Bignum = @ptrFromInt(layouts.UNTAG(tmp1_cell));
            const f: *const Bignum = @ptrFromInt(layouts.UNTAG(tmp2_cell));
            const rem = try remainder(vm, e, f);
            tmp1_cell = layouts.tagBignum(rem); // keep rem rooted; e no longer needed

            // remainder may have GC'd: re-derive the working buffers.
            a_bn = @ptrFromInt(layouts.UNTAG(a_cell));
            b_bn = @ptrFromInt(layouts.UNTAG(b_cell));
            const rem_bn: *const Bignum = @ptrFromInt(layouts.UNTAG(tmp1_cell));
            const rem_len = rem_bn.length();
            const a_mut = a_bn.digits();
            const b_mut = b_bn.digits();

            // a = b (both bounded by size_b <= size_a <= capacity_a)
            @memcpy(a_mut[0..size_b], b_mut[0..size_b]);
            size_a = size_b;
            // b = rem (rem_len <= size_b <= capacity_b)
            @memcpy(b_mut[0..rem_len], rem_bn.digits()[0..rem_len]);
            size_b = rem_len;
            continue;
        }

        a_bn = @ptrFromInt(layouts.UNTAG(a_cell));
        b_bn = @ptrFromInt(layouts.UNTAG(b_cell));
        const a_mut = a_bn.digits();
        const b_mut = b_bn.digits();

        var s: TwoDigit = 0;
        var t: TwoDigit = 0;
        var i: Cell = 0;

        if ((k & 1) == 1) {
            while (i < size_b) : (i += 1) {
                const ai = @as(TwoDigit, @intCast(a_mut[i]));
                const bi = @as(TwoDigit, @intCast(b_mut[i]));
                s += (A * bi) - (B * ai);
                t += (D * ai) - (C * bi);
                a_mut[i] = @intCast(@as(u128, @bitCast(s)) & DIGIT_MASK);
                b_mut[i] = @intCast(@as(u128, @bitCast(t)) & DIGIT_MASK);
                s >>= DIGIT_BITS;
                t >>= DIGIT_BITS;
            }
            while (i < size_a) : (i += 1) {
                const ai = @as(TwoDigit, @intCast(a_mut[i]));
                s -= B * ai;
                t += D * ai;
                a_mut[i] = @intCast(@as(u128, @bitCast(s)) & DIGIT_MASK);
                s >>= DIGIT_BITS;
                t >>= DIGIT_BITS;
            }
        } else {
            while (i < size_b) : (i += 1) {
                const ai = @as(TwoDigit, @intCast(a_mut[i]));
                const bi = @as(TwoDigit, @intCast(b_mut[i]));
                s += (A * ai) - (B * bi);
                t += (D * bi) - (C * ai);
                a_mut[i] = @intCast(@as(u128, @bitCast(s)) & DIGIT_MASK);
                b_mut[i] = @intCast(@as(u128, @bitCast(t)) & DIGIT_MASK);
                s >>= DIGIT_BITS;
                t >>= DIGIT_BITS;
            }
            while (i < size_a) : (i += 1) {
                const ai = @as(TwoDigit, @intCast(a_mut[i]));
                s += A * ai;
                t -= C * ai;
                a_mut[i] = @intCast(@as(u128, @bitCast(s)) & DIGIT_MASK);
                s >>= DIGIT_BITS;
                t >>= DIGIT_BITS;
            }
        }

        std.debug.assert(s == 0);
        std.debug.assert(t == 0);

        while (size_a > 0 and a_mut[size_a - 1] == 0) size_a -= 1;
        while (size_b > 0 and b_mut[size_b - 1] == 0) size_b -= 1;
        std.debug.assert(size_a >= size_b);
    }

    a_bn = @ptrFromInt(layouts.UNTAG(a_cell));
    b_bn = @ptrFromInt(layouts.UNTAG(b_cell));

    // size_a <= 1 and size_a >= size_b, so both fit in a single digit.
    var xx: i64 = if (size_a == 0) 0 else @intCast(a_bn.digits()[0]);
    var yy: i64 = if (size_b == 0) 0 else @intCast(b_bn.digits()[0]);
    while (yy != 0) {
        const tt = yy;
        yy = @mod(xx, yy);
        xx = tt;
    }

    return fromInt64(vm, xx);
}

// Bignum test bit — no allocation needed.
// For positive: direct digit lookup.
// For negative: compute two's complement digit on the fly.
pub fn testBit(x: *const Bignum, bit: Cell) bool {
    if (x.isZero()) return false;

    const digit_index = bit / DIGIT_BITS;
    const bit_index: layouts.CellShift = @intCast(bit % DIGIT_BITS);

    if (!x.isNegative()) {
        // Positive: simple bit test
        if (digit_index >= x.length()) return false;
        return ((x.getDigit(digit_index) >> bit_index) & 1) != 0;
    }

    // Negative: test bit in two's complement representation.
    // Two's complement of -n is ~(n-1). We compute the digit at
    // digit_index by running a borrow chain from digit 0 up to
    // digit_index (subtract 1), then inverting.
    const len = x.length();

    // Above the magnitude, a negative value is sign-extended with all-ones
    // digits, so every such bit is set. Short-circuit here: this both matches
    // the two's-complement semantics and bounds the borrow loop below by `len`
    // rather than by the caller-supplied (arbitrarily large) bit index.
    if (digit_index >= len) return true;

    // Borrow from subtracting 1 reaches digit_index iff all lower digits are 0.
    // Breaking on the first non-zero lower digit makes this O(1) in the common case.
    const digits = x.digits();
    var borrow = true;
    for (0..digit_index) |i| {
        if (digits[i] != 0) {
            borrow = false;
            break;
        }
    }
    const d = digits[digit_index];
    const tc_digit: Cell = if (borrow)
        (if (d == 0) 0 else (~(d - 1)) & DIGIT_MASK)
    else
        (~d) & DIGIT_MASK;
    return ((tc_digit >> bit_index) & 1) != 0;
}

// Helper functions for VM-based allocation
fn copyBignum(vm: *FactorVM, x: *const Bignum) !*Bignum {
    // Root x to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const len = x.length();
    const is_neg = x.isNegative();
    const bn = try allocBignum(vm, len, is_neg);

    // Re-derive x after potential GC
    const rx: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    @memcpy(bn.digits()[0..len], rx.digits()[0..len]);
    return bn;
}

fn copyBignumWithSign(vm: *FactorVM, x: *const Bignum, negative: bool) !*Bignum {
    if (x.isZero()) return zeroBignum(vm);
    const bn = try copyBignum(vm, x);
    bn.setNegative(negative);
    return bn;
}

fn negateBignum(vm: *FactorVM, x: *const Bignum) !*Bignum {
    if (x.isZero()) return copyBignum(vm, x);
    return copyBignumWithSign(vm, x, !x.isNegative());
}

fn allocBignumWithDigit(vm: *FactorVM, len: Cell, negative: bool, digit_val: Cell) !*Bignum {
    const bn = try allocBignum(vm, len, negative);
    if (len > 0) {
        bn.setDigit(0, digit_val);
    }
    return bn;
}

// Create bignum from double via IEEE-754 integer bit extraction (zero FP loops).
pub fn fromDouble(vm: *FactorVM, x: f64) !*Bignum {
    const bits: u64 = @bitCast(x);
    const negative = (bits >> 63) != 0;
    const biased_exp: u11 = @truncate(bits >> 52);
    if (biased_exp == 0x7FF) return zeroBignum(vm); // NaN or Inf
    const exp: i32 = @as(i32, biased_exp) - 1023;
    if (exp < 0) return zeroBignum(vm); // |x| < 1.0 (includes +-0.0 and subnormals)
    if (exp == 0) return oneBignum(vm, negative); // 1.0 <= |x| < 2.0

    const mant: u64 = (@as(u64, 1) << 52) | (bits & ((@as(u64, 1) << 52) - 1));
    if (exp <= 52) {
        const val: u64 = mant >> @intCast(52 - exp);
        return fromUnsignedMagnitude(vm, u64, val, negative);
    }

    const shift_bits: usize = @intCast(exp - 52);
    const length: Cell = @intCast(@as(usize, @intCast(exp)) / DIGIT_BITS + 1);
    const result = try allocBignumZeroed(vm, length, negative);
    const digits_ptr = result.digits();
    var digit_idx: usize = shift_bits / DIGIT_BITS;
    const bit_off: u6 = @intCast(shift_bits % DIGIT_BITS);
    digits_ptr[digit_idx] = @intCast((mant << bit_off) & DIGIT_MASK);
    var rest: u64 = mant >> @intCast(@as(u7, DIGIT_BITS) - bit_off);
    while (rest != 0) {
        digit_idx += 1;
        digits_ptr[digit_idx] = @intCast(rest & DIGIT_MASK);
        rest >>= DIGIT_BITS;
    }
    return result;
}

// Return absolute value of bignum
pub fn abs(vm: *FactorVM, x: *const Bignum) !*Bignum {
    if (!x.isNegative()) return @constCast(x);
    return copyBignumWithSign(vm, x, false);
}

// Return negated bignum
pub fn negate(vm: *FactorVM, x: *const Bignum) !*Bignum {
    if (x.isZero()) return @constCast(x);
    return copyBignumWithSign(vm, x, !x.isNegative());
}

// VM-based arithmetic helpers (allocate in nursery)
fn addUnsigned(vm: *FactorVM, x_in: *const Bignum, y_in: *const Bignum, negative: bool) !*Bignum {
    // Root both operands to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    var y_cell: Cell = layouts.tagBignum(@constCast(y_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&y_cell);
    defer _ = vm.data_roots.pop();

    // Ensure x is the longer one
    var x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    var y: *const Bignum = @ptrFromInt(layouts.UNTAG(y_cell));
    if (y.length() > x.length()) {
        const tmp = x_cell;
        x_cell = y_cell;
        y_cell = tmp;
        x = @ptrFromInt(layouts.UNTAG(x_cell));
        y = @ptrFromInt(layouts.UNTAG(y_cell));
    }

    const x_len = x.length();
    const y_len = y.length();
    const r = try allocBignum(vm, x_len, negative);

    // Re-derive pointers after potential GC
    x = @ptrFromInt(layouts.UNTAG(x_cell));
    y = @ptrFromInt(layouts.UNTAG(y_cell));
    const x_digits = x.digits()[0..x_len];
    const y_digits = y.digits()[0..y_len];
    const r_digits = r.digits()[0..x_len];

    var carry: Cell = 0;
    var i: Cell = 0;

    while (i < y_len) : (i += 1) {
        const sum = x_digits[i] + y_digits[i] + carry;
        r_digits[i] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
    }

    while (i < x_len) : (i += 1) {
        const sum = x_digits[i] + carry;
        r_digits[i] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
        if (carry == 0) {
            i += 1;
            break;
        }
    }

    @memcpy(r_digits[i..x_len], x_digits[i..x_len]);

    if (carry != 0) {
        // Root r before second allocation
        var r_cell: Cell = layouts.tagBignum(r);
        std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
        vm.data_roots.appendAssumeCapacity(&r_cell);
        defer _ = vm.data_roots.pop();

        const r2 = try allocBignum(vm, x_len + 1, negative);
        // Re-derive r after potential GC
        const rooted_r: *const Bignum = @ptrFromInt(layouts.UNTAG(r_cell));
        @memcpy(r2.digits()[0..x_len], rooted_r.digits()[0..x_len]);
        r2.setDigit(x_len, carry);
        return r2;
    }

    return r;
}

fn subtractUnsigned(vm: *FactorVM, x_in: *const Bignum, y_in: *const Bignum, negative: bool) !*Bignum {
    // Root both operands to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    var y_cell: Cell = layouts.tagBignum(@constCast(y_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&y_cell);
    defer _ = vm.data_roots.pop();

    const x_len = x_in.length();
    const y_len = y_in.length();
    const r = try allocBignum(vm, x_len, negative);

    // Re-derive pointers after potential GC
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const y: *const Bignum = @ptrFromInt(layouts.UNTAG(y_cell));
    const x_digits = x.digits()[0..x_len];
    const y_digits = y.digits()[0..y_len];
    const r_digits = r.digits()[0..x_len];

    var borrow: Cell = 0;
    var i: Cell = 0;

    while (i < y_len) : (i += 1) {
        const x_digit = x_digits[i];
        const y_digit = y_digits[i] +% borrow;

        if (x_digit >= y_digit) {
            r_digits[i] = x_digit - y_digit;
            borrow = 0;
        } else {
            r_digits[i] = x_digit +% RADIX -% y_digit;
            borrow = 1;
        }
    }

    while (i < x_len) : (i += 1) {
        const x_digit = x_digits[i];
        if (x_digit >= borrow) {
            r_digits[i] = x_digit - borrow;
            borrow = 0;
            i += 1;
            break;
        } else {
            r_digits[i] = x_digit +% RADIX -% borrow;
        }
    }

    @memcpy(r_digits[i..x_len], x_digits[i..x_len]);

    return trim(vm, r);
}

// Fast path: multiply bignum by a single digit (O(n) instead of O(n²))
fn multiplyBySingleDigitVM(vm: *FactorVM, x_in: *const Bignum, digit: Cell, negative: bool) !*Bignum {
    std.debug.assert(digit != 0);

    // Root operand to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const x_len = x_in.length();
    const r = try allocBignum(vm, x_len + 1, negative);

    // Re-derive pointer after potential GC
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const x_digits = x.digits()[0..x_len];
    const r_digits = r.digits()[0 .. x_len + 1];

    const multiplier: u128 = digit;
    var carry: u128 = 0;

    for (0..x_len) |i| {
        const product = @as(u128, x_digits[i]) * multiplier + carry;
        r_digits[i] = @truncate(product & DIGIT_MASK);
        carry = product >> DIGIT_BITS;
    }

    r_digits[x_len] = @truncate(carry);
    return trim(vm, r);
}

// Karatsuba threshold: below this digit count, use schoolbook O(n²).
// Typical optimal range is 32-96 depending on platform overhead.
const KARATSUBA_THRESHOLD: usize = 32;

// Schoolbook multiplication on raw digit arrays. Result must be zeroed, len = x_len + y_len.
fn schoolbookMulDigits(x: []const Cell, y: []const Cell, r: []Cell) void {
    std.debug.assert(r.len >= x.len + y.len);
    for (0..x.len) |i| {
        const xd: u128 = x[i];
        if (xd == 0) continue;
        var carry: u128 = 0;
        for (0..y.len) |j| {
            const product = xd * @as(u128, y[j]) + @as(u128, r[i + j]) + carry;
            r[i + j] = @truncate(product & DIGIT_MASK);
            carry = product >> DIGIT_BITS;
        }
        r[i + y.len] = @truncate(carry);
    }
}

// Schoolbook squaring on raw digit arrays. Result must be zeroed, len = 2 * x_len.
fn schoolbookSquareDigits(x: []const Cell, r: []Cell) void {
    std.debug.assert(r.len >= 2 * x.len);
    for (0..x.len) |i| {
        const f_base: u128 = x[i];
        if (f_base == 0) continue;

        // Square the current digit
        var carry: u128 = @as(u128, r[i * 2]) + f_base * f_base;
        r[i * 2] = @truncate(carry & DIGIT_MASK);
        carry >>= DIGIT_BITS;

        // Double f for cross-products
        const f = f_base << 1;
        for (i + 1..x.len) |j| {
            carry += @as(u128, r[i + j]) + @as(u128, x[j]) * f;
            r[i + j] = @truncate(carry & DIGIT_MASK);
            carry >>= DIGIT_BITS;
        }

        // Propagate carry
        var k: usize = i + x.len;
        while (carry != 0 and k < r.len) : (k += 1) {
            carry += @as(u128, r[k]);
            r[k] = @truncate(carry & DIGIT_MASK);
            carry >>= DIGIT_BITS;
        }
    }
}

// Add digit arrays: r = a + b, return carry (0 or 1).
// a.len >= b.len. r.len >= a.len.
fn addDigits(a: []const Cell, b: []const Cell, r: []Cell) Cell {
    std.debug.assert(a.len >= b.len);
    std.debug.assert(r.len >= a.len);
    var carry: Cell = 0;
    for (0..b.len) |i| {
        const sum = a[i] + b[i] + carry;
        r[i] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
    }
    for (b.len..a.len) |i| {
        const sum = a[i] + carry;
        r[i] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
    }
    return carry;
}

// Add into: r += a, shifted by offset digits. r.len must be large enough.
fn addInto(r: []Cell, a: []const Cell, offset: usize) void {
    var carry: Cell = 0;
    for (0..a.len) |i| {
        const sum = r[offset + i] + a[i] + carry;
        r[offset + i] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
    }
    var k: usize = offset + a.len;
    while (carry != 0 and k < r.len) : (k += 1) {
        const sum = r[k] + carry;
        r[k] = sum & DIGIT_MASK;
        carry = sum >> DIGIT_BITS;
    }
}

// Subtract from: r -= a, shifted by offset digits.
fn subtractFrom(r: []Cell, a: []const Cell, offset: usize) void {
    var borrow: SignedDigit = 0;
    for (0..a.len) |i| {
        const diff: SignedDigit = @as(SignedDigit, @intCast(r[offset + i])) - @as(SignedDigit, @intCast(a[i])) - borrow;
        if (diff < 0) {
            r[offset + i] = @intCast(diff + @as(SignedDigit, @intCast(RADIX)));
            borrow = 1;
        } else {
            r[offset + i] = @intCast(diff);
            borrow = 0;
        }
    }
    var k: usize = offset + a.len;
    while (borrow != 0 and k < r.len) : (k += 1) {
        const diff: SignedDigit = @as(SignedDigit, @intCast(r[k])) - borrow;
        if (diff < 0) {
            r[k] = @intCast(diff + @as(SignedDigit, @intCast(RADIX)));
            borrow = 1;
        } else {
            r[k] = @intCast(diff);
            borrow = 0;
        }
    }
}

fn cmpDigits(a_in: []const Cell, b_in: []const Cell) std.math.Order {
    const a = a_in[0..effectiveLen(a_in)];
    const b = b_in[0..effectiveLen(b_in)];
    if (a.len != b.len) return std.math.order(a.len, b.len);
    var i = a.len;
    while (i > 0) {
        i -= 1;
        if (a[i] != b[i]) return std.math.order(a[i], b[i]);
    }
    return .eq;
}

fn absDiffDigits(a_in: []const Cell, b_in: []const Cell, out: []Cell) usize {
    var a = a_in;
    var b = b_in;
    if (cmpDigits(a, b) == .lt) {
        const tmp = a;
        a = b;
        b = tmp;
    }
    var borrow: SignedDigit = 0;
    for (0..b.len) |i| {
        const diff: SignedDigit = @as(SignedDigit, @intCast(a[i])) - @as(SignedDigit, @intCast(b[i])) - borrow;
        if (diff < 0) {
            out[i] = @intCast(diff + @as(SignedDigit, @intCast(RADIX)));
            borrow = 1;
        } else {
            out[i] = @intCast(diff);
            borrow = 0;
        }
    }
    for (b.len..a.len) |i| {
        const diff: SignedDigit = @as(SignedDigit, @intCast(a[i])) - borrow;
        if (diff < 0) {
            out[i] = @intCast(diff + @as(SignedDigit, @intCast(RADIX)));
            borrow = 1;
        } else {
            out[i] = @intCast(diff);
            borrow = 0;
        }
    }
    return effectiveLen(out[0..a.len]);
}

// Effective length of a digit slice (strip trailing zeros).
fn effectiveLen(digits: []const Cell) usize {
    var n = digits.len;
    while (n > 0 and digits[n - 1] == 0) n -= 1;
    return n;
}

// r must be zeroed, r.len >= x.len + y.len.
fn mulDigits(x_in: []const Cell, y_in: []const Cell, r: []Cell, scratch: []Cell) void {
    const x = x_in[0..effectiveLen(x_in)];
    const y = y_in[0..effectiveLen(y_in)];
    if (x.len == 0 or y.len == 0) return;
    if (@min(x.len, y.len) < KARATSUBA_THRESHOLD) {
        schoolbookMulDigits(x, y, r);
    } else if (x.len >= 2 * y.len) {
        const chunk_buf = scratch[0 .. 2 * y.len];
        const deeper = scratch[2 * y.len ..];
        var offset: usize = 0;
        while (offset < x.len) {
            const chunk = @min(y.len, x.len - offset);
            @memset(chunk_buf[0 .. chunk + y.len], 0);
            mulDigits(x[offset .. offset + chunk], y, chunk_buf[0 .. chunk + y.len], deeper);
            addInto(r, chunk_buf[0..effectiveLen(chunk_buf[0 .. chunk + y.len])], offset);
            offset += chunk;
        }
    } else if (y.len >= 2 * x.len) {
        mulDigits(y, x, r, scratch);
    } else {
        karatsubaMulDigits(x, y, r, scratch);
    }
}

// r must be zeroed, r.len >= 2 * x.len.
fn squareDigits(x_in: []const Cell, r: []Cell, scratch: []Cell) void {
    const x = x_in[0..effectiveLen(x_in)];
    if (x.len == 0) return;
    if (x.len < KARATSUBA_THRESHOLD) {
        schoolbookSquareDigits(x, r);
    } else {
        karatsubaSquareDigits(x, r, scratch);
    }
}

// Karatsuba multiplication on raw digit arrays.
// r must be zeroed, r.len >= x.len + y.len.
fn karatsubaMulDigits(x: []const Cell, y: []const Cell, r: []Cell, scratch: []Cell) void {
    std.debug.assert(x.len >= KARATSUBA_THRESHOLD and y.len >= KARATSUBA_THRESHOLD);

    // Split at half the larger operand (operands are balanced: max < 2 * min)
    const k = @max(x.len, y.len) / 2;

    // x = x1*B^k + x0, y = y1*B^k + y0
    const x0 = x[0..@min(k, x.len)];
    const x1 = if (k < x.len) x[k..] else x[0..0];
    const y0 = y[0..@min(k, y.len)];
    const y1 = if (k < y.len) y[k..] else y[0..0];

    // Scratch layout: [x0+x1 | y0+y1 | z1_product | deeper recursion...]
    const sum_x_len = @max(x0.len, x1.len) + 1; // +1 for carry
    const sum_y_len = @max(y0.len, y1.len) + 1;
    const z1_len = sum_x_len + sum_y_len;

    const sum_x = scratch[0..sum_x_len];
    const sum_y = scratch[sum_x_len .. sum_x_len + sum_y_len];
    const z1_buf = scratch[sum_x_len + sum_y_len .. sum_x_len + sum_y_len + z1_len];
    const deeper = scratch[sum_x_len + sum_y_len + z1_len ..];

    // z0 = x0 * y0 (stored directly in r[0..2k])
    const z0_len = x0.len + y0.len;
    mulDigits(x0, y0, r[0..z0_len], deeper);

    // z2 = x1 * y1 (stored directly in r[2k..])
    if (x1.len > 0 and y1.len > 0) {
        const z2_start = 2 * k;
        const z2_len = x1.len + y1.len;
        mulDigits(x1, y1, r[z2_start .. z2_start + z2_len], deeper);
    }

    // Compute x0+x1 and y0+y1
    if (x0.len >= x1.len) {
        sum_x[x0.len] = addDigits(x0, x1, sum_x[0..x0.len]);
    } else {
        sum_x[x1.len] = addDigits(x1, x0, sum_x[0..x1.len]);
    }
    if (y0.len >= y1.len) {
        sum_y[y0.len] = addDigits(y0, y1, sum_y[0..y0.len]);
    } else {
        sum_y[y1.len] = addDigits(y1, y0, sum_y[0..y1.len]);
    }

    // z1_buf = (x0+x1) * (y0+y1)
    const sx = sum_x[0..effectiveLen(sum_x)];
    const sy = sum_y[0..effectiveLen(sum_y)];
    @memset(z1_buf, 0);
    mulDigits(sx, sy, z1_buf, deeper);

    // z1 = z1_buf - z0 - z2, then add z1 << k into result
    subtractFrom(z1_buf, r[0..z0_len], 0);
    if (x1.len > 0 and y1.len > 0) {
        const z2_start = 2 * k;
        const z2_len = x1.len + y1.len;
        subtractFrom(z1_buf, r[z2_start .. z2_start + z2_len], 0);
    }

    // r += z1 << k
    addInto(r, z1_buf[0..effectiveLen(z1_buf)], k);
}

// 3-square Karatsuba squaring: x^2 = z2*B^(2k) + (z0 + z2 - |x1-x0|^2)*B^k + z0.
// Uses 3 recursive squares (~1.5x leaf cost) instead of 2 squares + 1 multiply (~2.0x).
fn karatsubaSquareDigits(x: []const Cell, r: []Cell, scratch: []Cell) void {
    std.debug.assert(x.len >= KARATSUBA_THRESHOLD);

    const k = x.len / 2;
    const x0 = x[0..k];
    const x1 = x[k..];
    const n1 = x1.len;

    // Scratch layout: [diff (n1) | zd (2*n1) | mid (2*n1 + 1) | deeper...]
    const diff = scratch[0..n1];
    const zd = scratch[n1 .. 3 * n1];
    const mid_len = 2 * n1 + 1;
    const mid = scratch[3 * n1 .. 3 * n1 + mid_len];
    const deeper = scratch[3 * n1 + mid_len ..];

    // z0 = x0^2 (in r[0..2k]), z2 = x1^2 (in r[2k..2*x.len])
    squareDigits(x0, r[0 .. 2 * k], deeper);
    squareDigits(x1, r[2 * k .. 2 * k + 2 * n1], deeper);

    // zd = |x1 - x0|^2
    const dlen = absDiffDigits(x1, x0, diff);
    @memset(zd[0 .. 2 * dlen], 0);
    squareDigits(diff[0..dlen], zd[0 .. 2 * dlen], deeper);

    // mid = z0 + z2 - zd = 2 * x0 * x1
    mid[2 * n1] = addDigits(r[2 * k .. 2 * k + 2 * n1], r[0 .. 2 * k], mid[0 .. 2 * n1]);
    subtractFrom(mid, zd[0 .. 2 * dlen], 0);

    addInto(r, mid[0..effectiveLen(mid)], k);
}

// Compute scratch space needed for Karatsuba. O(n) total across recursion.
fn karatsubaScratchSize(n: usize) usize {
    if (n < KARATSUBA_THRESHOLD) return 0;
    // Per level: sum_x(k/2+2) + sum_y(k/2+2) + z1(2*(k/2+2)) = ~4*(k/2+2)
    // Geometric series sums to ~8n. Use 10n for safety margin.
    return 10 * n;
}

fn multiplyUnsigned(vm: *FactorVM, x_in: *const Bignum, y_in: *const Bignum, negative: bool) !*Bignum {
    // Root both operands to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    var y_cell: Cell = layouts.tagBignum(@constCast(y_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&y_cell);
    defer _ = vm.data_roots.pop();

    const x_len = x_in.length();
    const y_len = y_in.length();
    const r_len = x_len + y_len;
    const r = try allocBignumZeroed(vm, r_len, negative);

    // Re-derive pointers after potential GC
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const y: *const Bignum = @ptrFromInt(layouts.UNTAG(y_cell));
    const x_digits = x.digits()[0..x_len];
    const y_digits = y.digits()[0..y_len];
    const r_digits = r.digits()[0..r_len];

    const scratch_size = if (@min(x_len, y_len) >= KARATSUBA_THRESHOLD)
        karatsubaScratchSize(@min(x_len, y_len)) * 2
    else
        0;
    var stack_scratch: [1536]Cell = undefined;
    var heap_scratch: ?[]Cell = null;
    defer if (heap_scratch) |s| vm.allocator.free(s);
    const scratch: []Cell = if (scratch_size == 0)
        stack_scratch[0..0]
    else if (scratch_size <= stack_scratch.len)
        stack_scratch[0..scratch_size]
    else blk: {
        const s = vm.allocator.alloc(Cell, scratch_size) catch return error.OutOfMemory;
        heap_scratch = s;
        break :blk s;
    };
    mulDigits(x_digits, y_digits, r_digits, scratch);

    return trim(vm, r);
}

// Zero-alloc |numerator| mod divisor for single-limb divisors (1 <= divisor < RADIX).
pub fn modDigit(numerator: *const Bignum, divisor: Cell) Cell {
    const n_len = numerator.length();
    if (n_len == 0 or divisor == 1) return 0;
    const n_digits = numerator.digits();
    if (n_len == 1) return n_digits[0] % divisor;
    if ((divisor & (divisor - 1)) == 0) return n_digits[0] & (divisor - 1);
    return scaleDownFull(false, numerator, undefined, n_len, divisor);
}

fn divideUnsigned(vm: *FactorVM, numerator: *const Bignum, denominator: *const Bignum, q_negative: bool, r_negative: bool) !DivisionResult {
    if (denominator.length() == 1) {
        return divideBySingleDigit(vm, numerator, denominator.getDigit(0), q_negative, r_negative);
    }
    // Multi-digit division using Knuth's Algorithm D
    return divideKnuth(vm, numerator, denominator, q_negative, r_negative);
}

fn divideBySingleDigit(vm: *FactorVM, numerator_in: *const Bignum, divisor: Cell, q_negative: bool, r_negative: bool) !DivisionResult {
    // Root numerator to protect from GC during allocation
    var num_cell: Cell = layouts.tagBignum(@constCast(numerator_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&num_cell);
    defer _ = vm.data_roots.pop();

    const n_len = numerator_in.length();
    if (n_len == 1) {
        const n0 = numerator_in.getDigit(0);
        const q = try digitToBignum(vm, n0 / divisor, q_negative);
        var q_cell: Cell = layouts.tagBignum(q);
        std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
        vm.data_roots.appendAssumeCapacity(&q_cell);
        defer _ = vm.data_roots.pop();
        const r = try digitToBignum(vm, n0 % divisor, r_negative);
        return .{ .quotient = @ptrFromInt(layouts.UNTAG(q_cell)), .remainder = r };
    }

    // Power-of-two divisor fast path: right shift + bitmask, zero divisions.
    if ((divisor & (divisor - 1)) == 0) {
        const k: layouts.CellShift = @intCast(@ctz(divisor));
        const rem_val = numerator_in.getDigit(0) & (divisor - 1);
        const top = numerator_in.getDigit(n_len - 1) >> k;
        const q_len = if (top != 0) n_len else n_len - 1;
        const q = try allocBignum(vm, q_len, q_negative);
        const numerator: *const Bignum = @ptrFromInt(layouts.UNTAG(num_cell));
        const src = numerator.digits();
        const dst = q.digits();
        const lshift: layouts.CellShift = @intCast(@as(usize, DIGIT_BITS) - k);
        for (0..n_len - 1) |i| {
            dst[i] = ((src[i] >> k) | (src[i + 1] << lshift)) & DIGIT_MASK;
        }
        if (top != 0) dst[n_len - 1] = top;

        var q_cell: Cell = layouts.tagBignum(q);
        std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
        vm.data_roots.appendAssumeCapacity(&q_cell);
        defer _ = vm.data_roots.pop();
        const r = try digitToBignum(vm, rem_val, r_negative);
        return .{ .quotient = @ptrFromInt(layouts.UNTAG(q_cell)), .remainder = r };
    }

    const q = try allocBignum(vm, n_len, q_negative);
    const numerator: *const Bignum = @ptrFromInt(layouts.UNTAG(num_cell));

    const rem = scaleDownFull(true, numerator, q, n_len, divisor);

    var q_cell: Cell = layouts.tagBignum(q);
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&q_cell);
    defer _ = vm.data_roots.pop();

    const trimmed_q = try trim(vm, q);
    q_cell = layouts.tagBignum(trimmed_q);

    const r = try digitToBignum(vm, rem, r_negative);
    const final_q: *Bignum = @ptrFromInt(layouts.UNTAG(q_cell));
    return .{ .quotient = final_q, .remainder = r };
}

// Quotient-only single-digit division. Skips remainder allocation.
fn divideBySingleDigitQuotientOnly(vm: *FactorVM, numerator_in: *const Bignum, divisor: Cell, q_negative: bool) !*Bignum {
    var num_cell: Cell = layouts.tagBignum(@constCast(numerator_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&num_cell);
    defer _ = vm.data_roots.pop();

    const n_len = numerator_in.length();
    if (n_len == 1) {
        return digitToBignum(vm, numerator_in.getDigit(0) / divisor, q_negative);
    }

    if ((divisor & (divisor - 1)) == 0) {
        const k: layouts.CellShift = @intCast(@ctz(divisor));
        const top = numerator_in.getDigit(n_len - 1) >> k;
        const q_len = if (top != 0) n_len else n_len - 1;
        const q = try allocBignum(vm, q_len, q_negative);
        const numerator: *const Bignum = @ptrFromInt(layouts.UNTAG(num_cell));
        const src = numerator.digits();
        const dst = q.digits();
        const lshift: layouts.CellShift = @intCast(@as(usize, DIGIT_BITS) - k);
        for (0..n_len - 1) |i| {
            dst[i] = ((src[i] >> k) | (src[i + 1] << lshift)) & DIGIT_MASK;
        }
        if (top != 0) dst[n_len - 1] = top;
        return q;
    }

    const q = try allocBignum(vm, n_len, q_negative);
    const numerator: *const Bignum = @ptrFromInt(layouts.UNTAG(num_cell));
    _ = scaleDownFull(true, numerator, q, n_len, divisor);
    return trim(vm, q);
}

// Remainder-only single-digit division. Skips quotient allocation.
fn divideBySingleDigitRemainderOnly(vm: *FactorVM, numerator: *const Bignum, divisor: Cell, r_negative: bool) !*Bignum {
    return digitToBignum(vm, modDigit(numerator, divisor), r_negative);
}

// Single-pass Möller–Granlund precomputed reciprocal division on 64-bit
// (works for every 2 <= divisor < RADIX with zero hardware divs in the loop).
fn scaleDownFull(comptime write_q: bool, numerator: *const Bignum, q: *Bignum, n_len: Cell, divisor: Cell) Cell {
    if (comptime @sizeOf(Cell) == 8) {
        const sh: u6 = @intCast(@clz(divisor));
        const d_norm: u64 = divisor << sh;
        const d_inv: u64 = invertLimb64(d_norm);
        const rshift_digit: u6 = @intCast(@as(u7, 64) - sh);
        const lshift_rem: u6 = @intCast(sh - 2);
        const n_digits = numerator.digits();
        const q_digits = if (write_q) q.digits() else undefined;
        var rem: u64 = 0;
        var i: Cell = n_len;
        while (i > 0) {
            i -= 1;
            const digit: u64 = n_digits[i];
            const hi: u64 = (rem << lshift_rem) | (digit >> rshift_digit);
            const lo: u64 = digit << sh;
            const res = divmodPreinv64(hi, lo, d_norm, d_inv);
            if (write_q) q_digits[i] = res.q;
            rem = res.r >> sh;
        }
        return rem;
    }
    var rem: Cell = 0;
    var i: Cell = n_len;
    while (i > 0) {
        i -= 1;
        const digit = numerator.getDigit(i);
        const combined: u64 = (@as(u64, rem) << DIGIT_BITS) | digit;
        if (write_q) q.setDigit(i, @intCast(combined / divisor));
        rem = @intCast(combined % divisor);
    }
    return rem;
}

// Knuth's Algorithm D for multi-digit division
// Reference: The Art of Computer Programming, Vol. 2, Section 4.3.1
fn divideKnuth(vm: *FactorVM, numerator_in: *const Bignum, denominator_in: *const Bignum, q_negative: bool, r_negative: bool) !DivisionResult {
    const result = try divideKnuthCore(vm, numerator_in, denominator_in, q_negative, r_negative, true, true);
    return .{ .quotient = result.quotient.?, .remainder = result.remainder.? };
}

fn divideKnuthQuotientOnly(vm: *FactorVM, numerator_in: *const Bignum, denominator_in: *const Bignum, q_negative: bool) !*Bignum {
    const result = try divideKnuthCore(vm, numerator_in, denominator_in, q_negative, false, true, false);
    return result.quotient.?;
}

fn divideKnuthRemainderOnly(vm: *FactorVM, numerator_in: *const Bignum, denominator_in: *const Bignum, r_negative: bool) !*Bignum {
    const result = try divideKnuthCore(vm, numerator_in, denominator_in, false, r_negative, false, true);
    return result.remainder.?;
}

const KnuthCoreResult = struct {
    quotient: ?*Bignum = null,
    remainder: ?*Bignum = null,
};

fn divideKnuthCore(
    vm: *FactorVM,
    numerator_in: *const Bignum,
    denominator_in: *const Bignum,
    q_negative: bool,
    r_negative: bool,
    comptime want_q: bool,
    comptime want_r: bool,
) !KnuthCoreResult {
    // Root both inputs to protect from GC during output allocation.
    var num_cell: Cell = layouts.tagBignum(@constCast(numerator_in));
    var den_cell: Cell = layouts.tagBignum(@constCast(denominator_in));
    std.debug.assert(vm.data_roots.capacity - vm.data_roots.items.len >= 2);
    vm.data_roots.appendAssumeCapacity(&num_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&den_cell);
    defer _ = vm.data_roots.pop();

    const n_len = numerator_in.length();
    const d_len = denominator_in.length();
    const q_len = n_len - d_len + 1;

    // Step D1: Normalize — find shift to make top digit of denominator >= RADIX/2.
    const top_d = denominator_in.getDigit(d_len - 1);
    const bitlen: layouts.CellShift = @intCast(@bitSizeOf(Cell) - @clz(top_d));
    const norm_shift: layouts.CellShift = @intCast(DIGIT_BITS - bitlen);

    // Allocate output quotient up front (before deriving raw digit pointers).
    var q_cell: Cell = 0;
    if (comptime want_q) {
        const q = try allocBignum(vm, q_len, q_negative);
        q_cell = layouts.tagBignum(q);
    }
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&q_cell);
    defer _ = vm.data_roots.pop();

    // Stack/scratch working buffers for normalized dividend (n_len + 1) and
    // divisor (d_len): avoids allocating temporary Factor-heap bignums!
    const STACK_CAP = 128;
    var u_stack: [STACK_CAP]Cell = undefined;
    var v_stack: [STACK_CAP]Cell = undefined;
    const u_needed = n_len + 1;
    const u_heap = if (u_needed > STACK_CAP)
        vm.allocator.alloc(Cell, u_needed) catch return error.OutOfMemory
    else
        null;
    defer if (u_heap) |buf| vm.allocator.free(buf);
    const v_heap = if (norm_shift > 0 and d_len > STACK_CAP)
        vm.allocator.alloc(Cell, d_len) catch return error.OutOfMemory
    else
        null;
    defer if (v_heap) |buf| vm.allocator.free(buf);

    const work: []Cell = if (u_heap) |buf| buf else u_stack[0..u_needed];

    // Re-derive inputs after potential GC in allocBignum(q).
    const num_live: *const Bignum = @ptrFromInt(layouts.UNTAG(num_cell));
    const den_live: *const Bignum = @ptrFromInt(layouts.UNTAG(den_cell));
    const num_digits = num_live.digits();
    const den_digits = den_live.digits();

    var v_digits: [*]const Cell = undefined;
    if (norm_shift == 0) {
        @memcpy(work[0..n_len], num_digits[0..n_len]);
        work[n_len] = 0;
        v_digits = den_digits;
    } else {
        const rshift: layouts.CellShift = @intCast(DIGIT_BITS - norm_shift);
        var carry: Cell = 0;
        for (0..n_len) |i| {
            const d = num_digits[i];
            work[i] = ((d << norm_shift) | carry) & DIGIT_MASK;
            carry = d >> rshift;
        }
        work[n_len] = carry;

        const v_buf: []Cell = if (v_heap) |buf| buf else v_stack[0..d_len];
        carry = 0;
        for (0..d_len) |i| {
            const d = den_digits[i];
            v_buf[i] = ((d << norm_shift) | carry) & DIGIT_MASK;
            carry = d >> rshift;
        }
        v_digits = v_buf.ptr;
    }

    const v1 = v_digits[d_len - 1];
    const v2 = if (d_len > 1) v_digits[d_len - 2] else 0;

    // Precompute Möller–Granlund reciprocal of v1 << 2 once for all q_len steps.
    const v1_norm: u64 = if (comptime @sizeOf(Cell) == 8) @as(u64, v1) << 2 else 0;
    const v1_inv: u64 = if (comptime @sizeOf(Cell) == 8) invertLimb64(v1_norm) else 0;

    var q_digits: [*]Cell = undefined;
    if (comptime want_q) {
        const q_ptr: *Bignum = @ptrFromInt(layouts.UNTAG(q_cell));
        q_digits = q_ptr.digits();
    }

    // Step D2-D7: Main division loop (zero heap allocations, raw pointer access).
    var j: Cell = q_len;
    while (j > 0) {
        j -= 1;

        const uj = work[j + d_len];
        const uj1 = work[j + d_len - 1];
        const uj2 = if (j + d_len >= 2) work[j + d_len - 2] else 0;

        var qhat: Cell = undefined;
        var rhat: u128 = undefined;

        if (uj >= v1) {
            qhat = RADIX - 1;
            rhat = @as(u128, uj1) + @as(u128, v1);
        } else if (comptime @sizeOf(Cell) == 8) {
            const res = divmodPreinv64(uj, uj1 << 2, v1_norm, v1_inv);
            qhat = res.q;
            rhat = res.r >> 2;
        } else {
            const two_digits: u128 = (@as(u128, uj) << DIGIT_BITS) | uj1;
            qhat = @intCast(two_digits / v1);
            rhat = two_digits % v1;
        }

        // Step D3 (continued): Refine estimate
        while (rhat < (@as(u128, 1) << DIGIT_BITS)) {
            const prod: u128 = @as(u128, qhat) * v2;
            const comparand: u128 = (rhat << DIGIT_BITS) | uj2;
            if (prod <= comparand) break;
            qhat -= 1;
            rhat += v1;
        }

        if (qhat == 0) {
            if (comptime want_q) q_digits[j] = 0;
            continue;
        }

        // Step D4: Multiply and subtract
        var borrow: SignedDigit = 0;
        const w_slice = work[j..];
        for (0..d_len) |k| {
            const prod: u128 = @as(u128, qhat) * v_digits[k];
            const prod_low: SignedDigit = @bitCast(@as(Cell, @truncate(prod)) & DIGIT_MASK);
            const prod_high: SignedDigit = @bitCast(@as(Cell, @truncate(prod >> DIGIT_BITS)));
            const work_digit: SignedDigit = @bitCast(w_slice[k]);
            const sub: SignedDigit = work_digit -% prod_low -% borrow;
            w_slice[k] = @bitCast(sub & @as(SignedDigit, @bitCast(DIGIT_MASK)));
            borrow = prod_high -% (sub >> DIGIT_BITS);
        }

        const final_work: SignedDigit = @bitCast(w_slice[d_len]);
        const final_sub: SignedDigit = final_work -% borrow;
        w_slice[d_len] = @bitCast(final_sub);

        if (comptime want_q) {
            q_digits[j] = qhat;
        }

        // Step D6: Add back if qhat was 1 too large (rare, ~2/RADIX probability)
        if (final_sub < 0) {
            if (comptime want_q) {
                q_digits[j] = qhat - 1;
            }
            var carry: Cell = 0;
            for (0..d_len) |k| {
                const sum = w_slice[k] +% v_digits[k] +% carry;
                w_slice[k] = sum & DIGIT_MASK;
                carry = sum >> DIGIT_BITS;
            }
            w_slice[d_len] = w_slice[d_len] +% carry;
        }
    }

    var out = KnuthCoreResult{};

    if (comptime want_q) {
        const q_ptr: *Bignum = @ptrFromInt(layouts.UNTAG(q_cell));
        const trimmed_q = try trim(vm, q_ptr);
        q_cell = layouts.tagBignum(trimmed_q);
    }

    if (comptime want_r) {
        // Unnormalize remainder in scratch buffer before allocating final bignum,
        // trimming leading zeros so allocBignum allocates the exact size.
        if (norm_shift > 0) {
            const lshift: layouts.CellShift = @intCast(DIGIT_BITS - norm_shift);
            var carry: Cell = 0;
            var i: Cell = d_len;
            while (i > 0) {
                i -= 1;
                const d = work[i];
                work[i] = (d >> norm_shift) | carry;
                carry = (d << lshift) & DIGIT_MASK;
            }
        }
        var rem_len: Cell = d_len;
        while (rem_len > 0 and work[rem_len - 1] == 0) {
            rem_len -= 1;
        }
        if (rem_len == 0) {
            out.remainder = try zeroBignum(vm);
        } else {
            const rem = try allocBignum(vm, rem_len, r_negative);
            @memcpy(rem.digits()[0..rem_len], work[0..rem_len]);
            out.remainder = rem;
        }
    }

    if (comptime want_q) {
        out.quotient = @ptrFromInt(layouts.UNTAG(q_cell));
    }

    return out;
}

fn shiftLeft(vm: *FactorVM, x_in: *const Bignum, shift_bits: Cell) !*Bignum {
    // Root x to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const digit_shift = shift_bits / DIGIT_BITS;
    const bit_shift: layouts.CellShift = @intCast(shift_bits % DIGIT_BITS);

    const x_len = x_in.length();
    const is_neg = x_in.isNegative();
    const top_carry: Cell = if (bit_shift == 0)
        0
    else
        x_in.getDigit(x_len - 1) >> (@as(layouts.CellShift, DIGIT_BITS) - bit_shift);
    const out_len_base = std.math.add(Cell, x_len, digit_shift) catch return error.OutOfMemory;
    const out_len = std.math.add(Cell, out_len_base, @intFromBool(top_carry != 0)) catch return error.OutOfMemory;
    const r = try allocBignum(vm, out_len, is_neg);

    // Re-derive x after potential GC, pre-compute digit slices
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const x_digits = x.digits()[0..x_len];
    const r_digits = r.digits();

    if (digit_shift > 0) {
        @memset(r_digits[0..digit_shift], 0);
    }

    if (bit_shift == 0) {
        @memcpy(r_digits[digit_shift..][0..x_len], x_digits);
        return r;
    }

    const rshift: layouts.CellShift = @as(layouts.CellShift, DIGIT_BITS) - bit_shift;
    var carry: Cell = 0;
    for (0..x_len) |i| {
        const digit = x_digits[i];
        r_digits[i + digit_shift] = ((digit << bit_shift) | carry) & DIGIT_MASK;
        carry = digit >> rshift;
    }
    if (top_carry != 0) {
        r_digits[x_len + digit_shift] = carry;
    }
    return r;
}

fn shiftRight(vm: *FactorVM, x_in: *const Bignum, shift_bits: Cell) !*Bignum {
    const digit_shift = shift_bits / DIGIT_BITS;
    const bit_shift: layouts.CellShift = @intCast(shift_bits % DIGIT_BITS);

    const x_len = x_in.length();
    if (digit_shift >= x_len) {
        return zeroBignum(vm);
    }

    const r_len = x_len - digit_shift;
    const top = if (bit_shift == 0) x_in.getDigit(x_len - 1) else x_in.getDigit(x_len - 1) >> bit_shift;
    const out_len = if (top != 0) r_len else r_len - 1;
    if (out_len == 0) {
        return zeroBignum(vm);
    }

    // Root x to protect from GC during allocation
    var x_cell: Cell = layouts.tagBignum(@constCast(x_in));
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&x_cell);
    defer _ = vm.data_roots.pop();

    const is_neg = x_in.isNegative();
    const r = try allocBignum(vm, out_len, is_neg);

    // Re-derive x after potential GC, pre-compute digit slices
    const x: *const Bignum = @ptrFromInt(layouts.UNTAG(x_cell));
    const x_digits = x.digits();
    const r_digits = r.digits();

    if (bit_shift == 0) {
        @memcpy(r_digits[0..out_len], x_digits[digit_shift..][0..out_len]);
        return r;
    }

    const complement_shift: layouts.CellShift = @as(layouts.CellShift, DIGIT_BITS) - bit_shift;
    for (0..r_len - 1) |i| {
        r_digits[i] = (x_digits[i + digit_shift] >> bit_shift) |
            ((x_digits[i + digit_shift + 1] << complement_shift) & DIGIT_MASK);
    }
    if (top != 0) {
        r_digits[r_len - 1] = top;
    }
    return r;
}

fn trim(vm: *FactorVM, bn: *Bignum) !*Bignum {
    const orig_len = bn.length();
    const d = bn.digits();
    var new_len = orig_len;
    while (new_len > 0 and d[new_len - 1] == 0) {
        new_len -= 1;
    }

    if (new_len == 0) return zeroBignum(vm);
    if (new_len == orig_len) return bn;

    const negative = bn.isNegative();

    // In-place trim when bignum is in the nursery.
    // so shrinking just wastes trailing bytes (reclaimed on next GC flush).
    const bn_addr = @intFromPtr(bn);
    const nursery = &vm.vm_asm.nursery;
    if (bn_addr >= nursery.start and bn_addr < nursery.here) {
        bn.capacity = layouts.tagFixnum(@as(Fixnum, @intCast(new_len + 1)));
        bn.setNegative(negative);
        return bn;
    }

    // Fall back to allocate + copy for non-nursery bignums (aging/tenured)
    var bn_cell: Cell = layouts.tagBignum(bn);
    std.debug.assert(vm.data_roots.items.len < vm.data_roots.capacity);
    vm.data_roots.appendAssumeCapacity(&bn_cell);
    defer _ = vm.data_roots.pop();

    const new_bn = try allocBignum(vm, new_len, negative);
    const rooted_bn: *const Bignum = @ptrFromInt(layouts.UNTAG(bn_cell));
    @memcpy(new_bn.digits()[0..new_len], rooted_bn.digits()[0..new_len]);
    return new_bn;
}

test "bitwise ops between a positive and a negative bignum keep the top digit" {
    const data_heap_mod = @import("data_heap.zig");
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
        // 2^(DIGIT_BITS * len) - 1: `len` digits of all ones.
        fn allOnes(v: *FactorVM, len: Cell, negative: bool) !*Bignum {
            const bn = try allocBignum(v, len, negative);
            @memset(bn.digits()[0..len], DIGIT_MASK);
            return bn;
        }
        // ±2^(DIGIT_BITS * len): a single one digit above `len` zero digits.
        fn powerOfDigit(v: *FactorVM, len: Cell, negative: bool) !*Bignum {
            const bn = try allocBignumZeroed(v, len + 1, negative);
            bn.setDigit(len, 1);
            return bn;
        }
    };

    // (2^(62n) - 1) xor -1 = -2^(62n) needs n + 1 digits, one more than
    // either operand. Before the fix the result was sized to n digits and
    // came out as zero.
    for ([_]Cell{ 1, 2, 3 }) |n| {
        const ones = try H.allOnes(vm, n, false);
        const minus_one = try fromInt64(vm, -1);
        const expected = try H.powerOfDigit(vm, n, true);

        try testing.expect(equal(expected, try bitXor(vm, ones, minus_one)));
        try testing.expect(equal(expected, try bitXor(vm, minus_one, ones)));

        // The same operands through the other ops, whose results fit.
        try testing.expect(equal(ones, try bitAnd(vm, ones, minus_one)));
        try testing.expect(equal(minus_one, try bitOr(vm, ones, minus_one)));
    }

    // (2^124 - 1) xor -2 = -(2^124 - 1)
    {
        const ones = try H.allOnes(vm, 2, false);
        const minus_two = try fromInt64(vm, -2);
        const expected = try H.allOnes(vm, 2, true);
        try testing.expect(equal(expected, try bitXor(vm, ones, minus_two)));
    }

    // A case that already fit: (2^124 - 2^62) xor -2^62 = -2^124.
    {
        const x = try allocBignumZeroed(vm, 2, false);
        x.setDigit(1, DIGIT_MASK);
        const y = try H.powerOfDigit(vm, 1, true);
        const expected = try H.powerOfDigit(vm, 2, true);
        try testing.expect(equal(expected, try bitXor(vm, x, y)));
    }
}

comptime {
    std.debug.assert(@sizeOf(Bignum) == 2 * @sizeOf(Cell));
    std.debug.assert(@offsetOf(Bignum, "capacity") == @sizeOf(Cell));
}

test "Karatsuba unbalanced multiply, 3-square Karatsuba, negative testBit and negative shift" {
    const testing = std.testing;
    const data_heap_mod = @import("data_heap.zig");

    const allocator = testing.allocator;
    const vm = try FactorVM.init(allocator);
    defer vm.deinit();

    const heap = try data_heap_mod.DataHeap.init(allocator, 1024 * 1024, 256 * 1024, 256 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);

    // 1. Verify (a + b)^2 == a^2 + 2*a*b + b^2 for lengths > KARATSUBA_THRESHOLD
    const a = try allocBignum(vm, 80, false);
    const b = try allocBignum(vm, 75, false);
    for (0..80) |i| a.setDigit(i, (@as(Cell, i) *% 2654435761 +% 1234567) & DIGIT_MASK);
    for (0..75) |i| b.setDigit(i, (@as(Cell, i) *% 11400714819323198485 +% 7) & DIGIT_MASK);

    const sum = try add(vm, a, b);
    const lhs = try square(vm, sum);
    const a2 = try square(vm, a);
    const b2 = try square(vm, b);
    const ab = try multiply(vm, a, b);
    const two_ab = try shift(vm, ab, 1);
    const rhs = try add(vm, try add(vm, a2, b2), two_ab);
    try testing.expect(equal(lhs, rhs));

    // 2. Verify unbalanced multiply (160 digits * 40 digits and 160 digits * 2 digits)
    const big = try allocBignum(vm, 160, false);
    const med = try allocBignum(vm, 40, false);
    const small = try allocBignum(vm, 2, false);
    for (0..160) |i| big.setDigit(i, (@as(Cell, i) *% 6364136223846793005 +% 1) & DIGIT_MASK);
    for (0..40) |i| med.setDigit(i, (@as(Cell, i) *% 1442695040888963407 +% 3) & DIGIT_MASK);
    small.setDigit(0, 123456789);
    small.setDigit(1, 987654321);
    try testing.expect(equal(try multiply(vm, big, med), try multiply(vm, med, big)));
    try testing.expect(equal(try multiply(vm, big, small), try multiply(vm, small, big)));

    // 3. Verify negative testBit and 1-pass negative right-shift match ~((~x) >> s)
    const one = try fromInt64(vm, 1);
    for ([_]Fixnum{ 0, 1, 61, 62, 63, 124 }) |sh| {
        const p2 = try shift(vm, one, sh);
        for ([_]i64{ -1, 0, 1, 3 }) |delta| {
            const d = try fromInt64(vm, delta);
            const mag = try add(vm, p2, d);
            if (mag.isZero() or mag.isNegative()) continue;
            const neg_val = try negate(vm, mag);
            const inv = try bitNot(vm, neg_val);
            for (0..135) |bit| {
                const got = testBit(neg_val, bit);
                const expected = !testBit(inv, bit);
                try testing.expectEqual(expected, got);
            }
            for ([_]Fixnum{ 1, 2, 17, 61, 62, 63, 124, 200 }) |s| {
                const got_sh = try shift(vm, neg_val, -s);
                const ref_sh = try bitNot(vm, try shiftRight(vm, inv, @intCast(s)));
                try testing.expect(equal(got_sh, ref_sh));
            }
        }
    }

    // 4. Verify u64 Lehmer GCD against a known multiple
    const g_base = try allocBignum(vm, 10, false);
    for (0..10) |i| g_base.setDigit(i, (@as(Cell, i) *% 98765 +% 11) & DIGIT_MASK);
    const m1 = try multiply(vm, g_base, try fromInt64(vm, 1000000007));
    const m2 = try multiply(vm, g_base, try fromInt64(vm, 1000000009));
    try testing.expect(equal(g_base, try gcd(vm, m1, m2)));

    // 5. Verify Möller–Granlund divmodPreinv64 across boundary cases
    if (comptime @sizeOf(Cell) == 8) {
        const divisors = [_]u64{
            @as(u64, 1) << 63,
            (@as(u64, 1) << 63) + 1,
            (@as(u64, 1) << 63) + 0x123456789abcdef,
            std.math.maxInt(u64) - 1,
            std.math.maxInt(u64),
            0xaaaaaaaaaaaaaaaa,
            0xc000000000000000,
        };
        for (divisors) |d| {
            const inv = invertLimb64(d);
            const his = [_]u64{ 0, 1, d / 2, d - 2, d - 1 };
            const los = [_]u64{ 0, 1, 2, 0x7fffffffffffffff, std.math.maxInt(u64) - 1, std.math.maxInt(u64) };
            for (his) |hi| {
                for (los) |lo| {
                    const res = divmodPreinv64(hi, lo, d, inv);
                    const full: u128 = (@as(u128, hi) << 64) | lo;
                    try testing.expect(res.r < d);
                    try testing.expectEqual(full, @as(u128, res.q) * d + res.r);
                }
            }
        }
    }

    // 6. Verify single-digit and multi-digit division identities: q * d + r == n, 0 <= r < d
    const div_n = try allocBignum(vm, 60, false);
    for (0..60) |i| div_n.setDigit(i, (@as(Cell, i) *% 2654435761 +% 17) & DIGIT_MASK);
    const single_d = try allocBignumWithDigit(vm, 1, false, (@as(Cell, 1) << 55) + 1234567);
    const qr1 = try divideUnsigned(vm, div_n, single_d, false, false);
    try testing.expectEqual(Comparison.less, compareUnsigned(qr1.remainder, single_d));
    try testing.expect(equal(div_n, try add(vm, try multiply(vm, qr1.quotient, single_d), qr1.remainder)));

    const multi_d = try allocBignum(vm, 23, false);
    for (0..23) |i| multi_d.setDigit(i, (@as(Cell, i) *% 11400714819323198485 +% 9) & DIGIT_MASK);
    const qr2 = try divideUnsigned(vm, div_n, multi_d, false, false);
    try testing.expectEqual(Comparison.less, compareUnsigned(qr2.remainder, multi_d));
    try testing.expect(equal(div_n, try add(vm, try multiply(vm, qr2.quotient, multi_d), qr2.remainder)));

    // 7. Verify small (< 2^31), power-of-2, and divisor == 1 single-limb division/mod/gcd
    for ([_]Cell{ 1, 2, 3, 10, 1024, 1_000_000_000, (@as(Cell, 1) << 31) - 1, @as(Cell, 1) << 31 }) |d_val| {
        const d_bn = try fromUint64(vm, d_val);
        const qr = try divmod(vm, div_n, d_bn);
        const q_only = try quotient(vm, div_n, d_bn);
        const r_only = try remainder(vm, div_n, d_bn);
        try testing.expect(equal(qr.quotient, q_only));
        try testing.expect(equal(qr.remainder, r_only));
        try testing.expectEqual(modDigit(div_n, d_val), if (r_only.isZero()) 0 else r_only.getDigit(0));
        try testing.expect(equal(div_n, try add(vm, try multiply(vm, qr.quotient, d_bn), qr.remainder)));

        // Verify 1-limb GCD fast path matches Euclidean property
        const g = try gcd(vm, div_n, d_bn);
        try testing.expectEqual(@as(Cell, 0), modDigit(div_n, g.getDigit(0)));
        try testing.expectEqual(@as(Cell, 0), d_val % g.getDigit(0));
    }

    // 8. Verify bit-level fromDouble across edge cases
    try testing.expect((try fromDouble(vm, std.math.nan(f64))).isZero());
    try testing.expect((try fromDouble(vm, std.math.inf(f64))).isZero());
    try testing.expect((try fromDouble(vm, -std.math.inf(f64))).isZero());
    try testing.expect((try fromDouble(vm, 0.0)).isZero());
    try testing.expect((try fromDouble(vm, -0.0)).isZero());
    try testing.expect((try fromDouble(vm, 5e-324)).isZero());
    try testing.expect((try fromDouble(vm, -0.999)).isZero());
    try testing.expectEqual(@as(i64, 1), toInt64(try fromDouble(vm, 1.9)));
    try testing.expectEqual(@as(i64, -1), toInt64(try fromDouble(vm, -1.9)));
    try testing.expectEqual(@as(i64, (1 << 53) - 1), toInt64(try fromDouble(vm, @floatFromInt(@as(u64, (1 << 53) - 1)))));
    try testing.expect(equal(try shift(vm, one, 62), try fromDouble(vm, std.math.ldexp(@as(f64, 1.0), 62))));
    try testing.expect(equal(try negate(vm, try shift(vm, one, 1023)), try fromDouble(vm, -std.math.ldexp(@as(f64, 1.0), 1023))));

    // 9. Verify O(1) toFixnum / toUint64 on multi-limb bignums and minInt(Fixnum) right shift
    const multi5 = try allocBignum(vm, 5, false);
    multi5.setDigit(0, 0x123456789abcdef & DIGIT_MASK);
    multi5.setDigit(1, 3);
    multi5.setDigit(2, 0xdeadbeef);
    multi5.setDigit(3, 0xcafebabe);
    multi5.setDigit(4, 7);
    const expected_u64: u64 = (@as(u64, 3) << DIGIT_BITS) | (0x123456789abcdef & DIGIT_MASK);
    try testing.expectEqual(expected_u64, toUint64(multi5));
    try testing.expectEqual(@as(Fixnum, @bitCast(expected_u64)), toFixnum(multi5));
    try testing.expectEqual(0 -% expected_u64, toUint64(try negate(vm, multi5)));
    try testing.expect((try shift(vm, multi5, std.math.minInt(Fixnum))).isZero());
    try testing.expectEqual(@as(i64, -1), toInt64(try shift(vm, try negate(vm, multi5), std.math.minInt(Fixnum))));

    // 10. Verify tighter De Morgan bounds for OR with negative operands
    const huge_pos = try shift(vm, one, 1000);
    const neg_one = try fromInt64(vm, -1);
    try testing.expectEqual(@as(i64, -1), toInt64(try bitOr(vm, huge_pos, neg_one)));
    try testing.expectEqual(@as(i64, -1), toInt64(try bitOr(vm, try negate(vm, huge_pos), neg_one)));

    // 11. Verify invertLimb64 exactness across all 256 table buckets
    if (comptime @sizeOf(Cell) == 8) {
        for (0..256) |bucket| {
            const base: u64 = (@as(u64, 256 + bucket) << 55);
            for ([_]u64{ base, base + 1, base + ((@as(u64, 1) << 55) - 1) }) |d| {
                const ref: u64 = @intCast(((@as(u128, ~d) << 64) | std.math.maxInt(u64)) / d);
                try testing.expectEqual(ref, invertLimb64(d));
            }
        }
    }
}

test "bignum operations remain GC-safe across nursery collections" {
    const data_heap_mod = @import("data_heap.zig");
    const gc_mod = @import("gc.zig");
    const testing = std.testing;
    const allocator = testing.allocator;

    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();

    // Small nursery (4 KiB) with active GC forces frequent moving collections.
    const heap = try data_heap_mod.DataHeap.init(allocator, 512 * 1024, 64 * 1024, 4 * 1024);
    defer heap.deinit();
    vm.setDataHeap(heap);

    var gc_inst = gc_mod.GarbageCollector.init(allocator, vm, heap);
    vm.gc = &gc_inst;
    defer {
        vm.gc = null;
        gc_inst.deinit();
    }

    var acc_cell: Cell = layouts.tagBignum(try fromInt64(vm, 1));
    vm.data_roots.appendAssumeCapacity(&acc_cell);
    defer _ = vm.data_roots.pop();

    var step_cell: Cell = layouts.tagBignum(try fromInt64(vm, 1_000_000_007));
    vm.data_roots.appendAssumeCapacity(&step_cell);
    defer _ = vm.data_roots.pop();

    // Repeatedly multiply, add, shift, bitwise-op, and divide while forcing nursery GCs.
    for (0..40) |_| {
        const a: *const Bignum = @ptrFromInt(layouts.UNTAG(acc_cell));
        const s: *const Bignum = @ptrFromInt(layouts.UNTAG(step_cell));
        const prod = try multiply(vm, a, s);
        acc_cell = layouts.tagBignum(prod);
        const a2: *const Bignum = @ptrFromInt(layouts.UNTAG(acc_cell));
        const s2: *const Bignum = @ptrFromInt(layouts.UNTAG(step_cell));
        const qr = try divmod(vm, a2, s2);
        try testing.expect(qr.remainder.isZero());
        const a3: *const Bignum = @ptrFromInt(layouts.UNTAG(acc_cell));
        const shifted = try shift(vm, try shift(vm, a3, 63), -63);
        try testing.expect(equal(shifted, @ptrFromInt(layouts.UNTAG(acc_cell))));
    }
}
