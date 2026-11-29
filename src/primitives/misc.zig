// primitives/misc.zig - Miscellaneous primitives
// exit, nano-count, sleep, size, ctrl-break

const std = @import("std");
const builtin = @import("builtin");

const layouts = @import("../layouts.zig");
const math = @import("../fixnum.zig");
const slot_visitor = @import("../slot_visitor.zig");
const vm_mod = @import("../vm.zig");

const Cell = layouts.Cell;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

// --- Exit ---

pub export fn primitive_exit(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( n -- )
    const top = vm.pop();
    if (!layouts.hasTag(top, .fixnum)) {
        std.c._exit(254);
    }
    const code = layouts.untagFixnum(top);
    // Use _exit instead of exit to avoid waiting for threads
    std.c._exit(@intCast(code));
}

// --- Nano Count ---

fn machTicksToNanos(ticks: u64, numer: u64, denom: u64) u64 {
    if (numer == denom) return ticks;
    // Apple Silicon uses numer=125, denom=3 (24 MHz). Multiply by the exact
    // reciprocal ceil(2^65 / 3) to avoid 64-bit hardware divisions on every tick.
    if (denom == 3 and ticks <= std.math.maxInt(u64) / numer) {
        const scaled = ticks * numer;
        return @intCast((@as(u128, scaled) * 0xaaaaaaaaaaaaaaab) >> 65);
    }
    return ticks / denom * numer + ticks % denom * numer / denom;
}

test "mach tick conversion keeps the fractional part of the timebase ratio" {
    try std.testing.expectEqual(@as(u64, 1_000_000_000), machTicksToNanos(24_000_000, 125, 3));
    try std.testing.expectEqual(@as(u64, 41), machTicksToNanos(1, 125, 3));
    try std.testing.expectEqual(@as(u64, 123_456_789), machTicksToNanos(123_456_789, 1, 1));
}

pub fn nanoCountMonotonic() u64 {
    if (builtin.os.tag == .windows) {
        const win = @import("../platform.zig").win;
        var frequency: win.LARGE_INTEGER = undefined;
        var ticks: win.LARGE_INTEGER = undefined;
        if (win.QueryPerformanceFrequency(&frequency) == 0 or win.QueryPerformanceCounter(&ticks) == 0) @panic("QueryPerformanceCounter failed");
        return @intCast(@as(u128, @intCast(ticks.QuadPart)) * 1_000_000_000 / @as(u64, @intCast(frequency.QuadPart)));
    }
    // macOS: mach_absolute_time() scaled to nanoseconds
    // Linux: clock_gettime(CLOCK_MONOTONIC)
    if (comptime builtin.os.tag == .macos) {
        const mach = struct {
            extern "c" fn mach_absolute_time() u64;
            extern "c" fn mach_timebase_info(info: *MachTimebaseInfo) c_int;
            const MachTimebaseInfo = extern struct {
                numer: u32,
                denom: u32,
            };
            var timebase: MachTimebaseInfo = .{ .numer = 0, .denom = 0 };
        };
        if (mach.timebase.denom == 0) {
            if (mach.mach_timebase_info(&mach.timebase) != 0) @panic("mach_timebase_info failed");
        }
        return machTicksToNanos(mach.mach_absolute_time(), mach.timebase.numer, mach.timebase.denom);
    } else {
        // Linux/generic: use CLOCK_MONOTONIC via C library
        var ts: std.c.timespec = undefined;
        if (std.c.clock_gettime(.MONOTONIC, &ts) != 0) return 0;
        return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
    }
}

pub export fn primitive_nano_count(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( -- n )
    var now_u = nanoCountMonotonic();
    // Track monotonicity
    if (now_u < vm.last_nano_count) {
        now_u = vm.last_nano_count;
    } else {
        vm.last_nano_count = now_u;
    }
    const max_fixnum: u64 = @intCast(std.math.maxInt(layouts.Fixnum) >> @intCast(layouts.tag_bits));
    if (now_u <= max_fixnum) {
        vm.push(layouts.tagFixnum(@intCast(now_u)));
    } else {
        vm.push(math.fromUnsigned64(vm, now_u));
    }
}

// --- Sleep ---

pub export fn primitive_sleep(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( nanos -- )
    const nanos_cell = vm.pop();
    const nanos_signed: i64 = @import("../fixnum.zig").toSignedCell(vm, nanos_cell);
    if (nanos_signed <= 0) return;
    const nanos: u64 = @intCast(nanos_signed);
    if (builtin.os.tag == .windows) {
        var millis: u64 = nanos / 1_000_000;
        while (millis >= 0xffffffff) {
            @import("../platform.zig").win.Sleep(0xfffffffe);
            millis -= 0xfffffffe;
        }
        @import("../platform.zig").win.Sleep(@intCast(millis));
        return;
    }
    const secs_u64 = nanos / 1_000_000_000;
    const nsecs_u64 = nanos % 1_000_000_000;
    const max_sec: u64 = @intCast(std.math.maxInt(@FieldType(std.c.timespec, "sec")));
    var req = std.c.timespec{
        .sec = @intCast(@min(secs_u64, max_sec)),
        .nsec = @intCast(nsecs_u64),
    };
    var rem: std.c.timespec = undefined;
    while (std.c.nanosleep(&req, &rem) < 0) {
        if (std.c._errno().* == @backingInt(std.posix.E.INTR)) {
            req = rem;
            continue;
        }
        break;
    }
}

// --- Size ---

pub export fn primitive_size(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( obj -- n )
    const obj = vm.pop();
    if (layouts.isImmediate(obj)) {
        vm.push(layouts.tagFixnum(0));
    } else {
        const size = slot_visitor.objectSize(layouts.UNTAG(obj));
        vm.push(@import("../fixnum.zig").fromUnsignedCell(vm, size));
    }
}

// --- Stub / Ctrl-Break ---

pub export fn primitive_stub(_: *VMAssemblyFields) callconv(.c) void {
    std.process.exit(1);
}

pub export fn primitive_enable_ctrl_break(vm_asm: *VMAssemblyFields) callconv(.c) void {
    // Matches C++ os-unix.cpp: a Ctrl-Break/SIGINT then raises a catchable
    // interrupt error (see safepoints.handleSafepoint) instead of entering FEP.
    vm_asm.getVM().stop_on_ctrl_break = true;
}

pub export fn primitive_disable_ctrl_break(vm_asm: *VMAssemblyFields) callconv(.c) void {
    vm_asm.getVM().stop_on_ctrl_break = false;
}
