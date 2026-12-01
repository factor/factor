// c_api.zig - C API functions exported for Factor compiled code
// These functions are called by Factor code via dlsym relocations
//
// Factor's compiled code expects these functions to be available at runtime.
// They're called via dlsym lookups from the code heap.

const std = @import("std");

const bignum = @import("bignum.zig");
const code_blocks = @import("code_blocks.zig");
const builtin = @import("builtin");
const contexts = @import("contexts.zig");
const image = @import("image.zig");
const inline_cache = @import("inline_cache.zig");
const layouts = @import("layouts.zig");
const fixnum = @import("fixnum.zig");
const vm_mod = @import("vm.zig");

const Cell = layouts.Cell;
const Context = contexts.Context;
const FactorVM = vm_mod.FactorVM;
const Fixnum = layouts.Fixnum;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

const PTHREAD_CANCEL_ASYNCHRONOUS: c_int = if (builtin.os.tag == .macos or builtin.os.tag == .ios or builtin.os.tag == .freebsd) 0 else 1;

extern "c" fn pthread_setcanceltype(ty: c_int, old_ty: ?*c_int) c_int;
const pthread_mutex_lock = if (builtin.os.tag != .windows) std.c.pthread_mutex_lock else undefined;
const pthread_mutex_unlock = if (builtin.os.tag != .windows) std.c.pthread_mutex_unlock else undefined;

// Global VM pointer for C callbacks
var global_vm: ?*FactorVM = null;

// Global Io interface for file operations (set once in main)
pub var global_io: std.Io = undefined;
pub var global_io_initialized: bool = false;

// ============================================================================
// Stdin Handling (Unix)
// ============================================================================

/// Pipe for stdin data: stdin_thread reads from fd 0, writes to stdin_write; Factor reads from stdin_read
pub export var stdin_read: c_int = -1;
var stdin_write: c_int = -1;

/// Pipe for control: Factor writes 'X' to control_write to request a read; stdin_thread reads from control_read
var control_read: c_int = -1;
pub export var control_write: c_int = -1;

/// Pipe for size: stdin_thread writes byte count to size_write after reading; Factor reads from size_read
pub export var size_read: c_int = -1;
var size_write: c_int = -1;

/// Whether the stdin thread has been initialized
var stdin_thread_initialized_p: bool = false;

// Stdin thread handle
var stdin_thread: ?std.Thread = null;

// Native pthread handle for sending signals
var stdin_pthread: std.c.pthread_t = undefined;

var stdin_mutex: if (builtin.os.tag != .windows) std.c.pthread_mutex_t else u8 =
    if (builtin.os.tag != .windows) std.c.PTHREAD_MUTEX_INITIALIZER else 0;

fn writeAllEintr(fd: c_int, data: []const u8) bool {
    var written: usize = 0;
    while (written < data.len) {
        const res = std.c.write(fd, data[written..].ptr, data.len - written);
        if (res < 0) {
            if (std.c._errno().* == @backingInt(std.posix.E.INTR)) continue;
            return false;
        }
        if (res == 0) return false;
        written += @intCast(res);
    }
    return true;
}

// Flag to signal stdin thread to stop
var stdin_loop_running: std.atomic.Value(bool) = std.atomic.Value(bool).init(true);

// The stdin loop function that runs in a background thread.
fn stdinLoop() void {
    // Set up signal mask: block all signals except SIGUSR2, SIGTTIN, SIGTERM, SIGQUIT
    var mask: std.c.sigset_t = undefined;
    _ = std.c.sigfillset(&mask);
    _ = std.c.sigdelset(&mask, .USR2);
    _ = std.c.sigdelset(&mask, .TTIN);
    _ = std.c.sigdelset(&mask, .TERM);
    _ = std.c.sigdelset(&mask, .QUIT);
    var old_mask = std.posix.sigemptyset();
    _ = std.c.pthread_sigmask(std.c.SIG.SETMASK, &mask, &old_mask);

    // Enable async cancellation so pthread_cancel can interrupt blocking reads
    _ = std.c.pthread_setcancelstate(.ENABLE, null);
    _ = pthread_setcanceltype(PTHREAD_CANCEL_ASYNCHRONOUS, null);

    var buf: [4096]u8 = undefined;

    while (stdin_loop_running.load(.acquire)) {
        // Wait for control signal ('X') from Factor
        var control_buf: [1]u8 = undefined;
        const ctrl_result = std.c.read(@intCast(control_read), &control_buf, control_buf.len);
        if (ctrl_result < 0) {
            if (std.c._errno().* == @backingInt(std.posix.E.INTR)) continue;
            break;
        }
        const ctrl_bytes: usize = @intCast(ctrl_result);

        if (ctrl_bytes == 0) break;
        if (control_buf[0] != 'X') break;

        // Read from actual stdin (fd 0)
        while (stdin_loop_running.load(.acquire)) {
            _ = pthread_mutex_lock(&stdin_mutex);
            _ = pthread_mutex_unlock(&stdin_mutex);

            const read_result = std.c.read(0, &buf, buf.len);
            if (read_result < 0) {
                if (std.c._errno().* == @backingInt(std.posix.E.INTR)) continue;
                stdin_loop_running.store(false, .release);
                break;
            }
            const bytes_read: usize = @intCast(read_result);

            // Write the byte count to size_write (as a native integer)
            var size_val: isize = @intCast(bytes_read);
            if (!writeAllEintr(size_write, std.mem.asBytes(&size_val))) {
                stdin_loop_running.store(false, .release);
                break;
            }

            // Write the data to stdin_write
            if (bytes_read > 0) {
                if (!writeAllEintr(stdin_write, buf[0..bytes_read])) {
                    stdin_loop_running.store(false, .release);
                    break;
                }
            }

            break; // Go back to waiting for next control signal
        }
    }
}

fn safePipe() ?[2]c_int {
    var filedes: [2]c_int = undefined;

    if (std.c.pipe(&filedes) < 0) {
        return null;
    }

    const F_SETFD: c_int = 2;
    const FD_CLOEXEC: c_int = 1;

    if (std.c.fcntl(filedes[0], F_SETFD, FD_CLOEXEC) < 0) {
        _ = std.c.close(filedes[0]);
        _ = std.c.close(filedes[1]);
        return null;
    }

    if (std.c.fcntl(filedes[1], F_SETFD, FD_CLOEXEC) < 0) {
        _ = std.c.close(filedes[0]);
        _ = std.c.close(filedes[1]);
        return null;
    }

    return filedes;
}

/// Initialize stdin handling pipes
pub fn open_console() void {
    if (builtin.os.tag == .windows) return @import("windows_signals.zig").handleCtrlC();
    if (stdin_thread_initialized_p) return;

    const control_pipe = safePipe() orelse return;
    const size_pipe = safePipe() orelse {
        _ = std.c.close(control_pipe[0]);
        _ = std.c.close(control_pipe[1]);
        return;
    };
    const stdin_pipe = safePipe() orelse {
        _ = std.c.close(control_pipe[0]);
        _ = std.c.close(control_pipe[1]);
        _ = std.c.close(size_pipe[0]);
        _ = std.c.close(size_pipe[1]);
        return;
    };

    control_read = control_pipe[0];
    control_write = control_pipe[1];
    size_read = size_pipe[0];
    size_write = size_pipe[1];
    stdin_read = stdin_pipe[0];
    stdin_write = stdin_pipe[1];

    // Start the stdin thread
    stdin_loop_running.store(true, .release);
    const thread = std.Thread.spawn(.{}, stdinLoop, .{}) catch {
        _ = std.c.close(control_pipe[0]);
        _ = std.c.close(control_pipe[1]);
        _ = std.c.close(size_pipe[0]);
        _ = std.c.close(size_pipe[1]);
        _ = std.c.close(stdin_pipe[0]);
        _ = std.c.close(stdin_pipe[1]);
        control_read = -1;
        control_write = -1;
        size_read = -1;
        size_write = -1;
        stdin_read = -1;
        stdin_write = -1;
        return;
    };
    stdin_thread = thread;
    stdin_pthread = thread.getHandle();

    stdin_thread_initialized_p = true;
}

/// Close stdin handling pipes and stop the thread
pub fn close_console() void {
    if (builtin.os.tag == .windows) return;
    if (!stdin_thread_initialized_p) return;

    // Signal thread to stop
    stdin_loop_running.store(false, .release);

    // Close control_write to unblock the thread's read on control_read
    if (control_write >= 0) {
        _ = std.c.close(control_write);
        control_write = -1;
    }

    // Cancel the thread and wait for it to exit BEFORE closing the pipe fds
    // it reads/writes, avoiding double-close races and fd leaks.
    if (stdin_thread != null) {
        _ = std.c.pthread_cancel(stdin_pthread);
        _ = std.c.pthread_join(stdin_pthread, null);
        stdin_thread = null;
    }

    // Close all remaining pipe ends
    if (stdin_read >= 0) _ = std.c.close(stdin_read);
    if (stdin_write >= 0) _ = std.c.close(stdin_write);
    if (control_read >= 0) _ = std.c.close(control_read);
    if (size_read >= 0) _ = std.c.close(size_read);
    if (size_write >= 0) _ = std.c.close(size_write);

    stdin_read = -1;
    stdin_write = -1;
    control_read = -1;
    size_read = -1;
    size_write = -1;
    stdin_thread_initialized_p = false;
}

/// Lock the console - used by FEP (debugger) to interrupt stdin reads
pub fn lock_console() void {
    if (builtin.os.tag == .windows) return;
    if (!stdin_thread_initialized_p) return;
    _ = pthread_mutex_lock(&stdin_mutex);
    _ = std.c.pthread_kill(stdin_pthread, .USR2);
}

/// Unlock the console - allows stdin reads to resume
pub fn unlock_console() void {
    if (builtin.os.tag == .windows) return;
    if (!stdin_thread_initialized_p) return;
    _ = pthread_mutex_unlock(&stdin_mutex);
}

pub fn setGlobalVM(vm: *FactorVM) void {
    global_vm = vm;
}

// ============================================================================
// Context Management
// ============================================================================

noinline fn appendCallbackIdSlow(parent: *FactorVM, id: i32) void {
    parent.callback_ids.append(parent.allocator, id) catch @panic("OOM");
}

/// Called when entering Factor from C (callback entry point)
pub export fn begin_callback(vm_asm: *VMAssemblyFields, quot: Cell) callconv(.c) Cell {
    const parent = vm_asm.getVM();
    const ctx = parent.vm_asm.ctx;

    // ctx was just promoted from spare_ctx, which newContext() already reset.
    // Only callstack_top was touched by the trampoline frame entering
    // begin_callback; reset it before initContext() can trigger GC.
    if (ctx.datastack_seg) |seg| {
        std.debug.assert(ctx.datastack == seg.start - @sizeOf(Cell));
    }
    if (ctx.retainstack_seg) |seg| {
        std.debug.assert(ctx.retainstack == seg.start - @sizeOf(Cell));
    }
    ctx.callstack_top = ctx.callstack_bottom;

    parent.vm_asm.spare_ctx = parent.newContext() catch @panic("OOM");

    const id: i32 = @intCast(parent.callback_id);
    parent.callback_id += 1;
    if (parent.callback_ids.items.len < parent.callback_ids.capacity) {
        parent.callback_ids.appendAssumeCapacity(id);
    } else {
        appendCallbackIdSlow(parent, id);
    }
    parent.vm_asm.special_objects[@backingInt(@import("objects.zig").SpecialObject.current_callback)] = layouts.tagFixnum(id);

    // alien-callback passes 0 for quot; only c_to_factor passes a heap
    // quotation that needs GC rooting across initContext().
    if (layouts.isImmediate(quot)) {
        parent.initContext(ctx);
        return quot;
    }

    var rooted_quot = quot;
    parent.data_roots.appendAssumeCapacity(&rooted_quot);
    defer _ = parent.data_roots.pop();
    parent.initContext(ctx);
    return rooted_quot;
}

fn isReusableVector(obj: Cell, expected_len: usize, expected_elem0: Cell, check_elem0: bool) bool {
    if (!layouts.hasTag(obj, .tuple)) return false;
    const t: *const layouts.Tuple = @ptrFromInt(layouts.UNTAG(obj));
    const layout: *const layouts.TupleLayout = @ptrFromInt(layouts.UNTAG(t.layout));
    if (layout.size != layouts.tagFixnum(2)) return false;
    const slots = t.data();
    if (slots[1] != layouts.tagFixnum(@intCast(expected_len))) return false;
    if (!layouts.hasTag(slots[0], .array)) return false;
    const arr: *layouts.Array = @ptrFromInt(layouts.UNTAG(slots[0]));
    const cap = layouts.untagFixnumUnsigned(arr.capacity);
    if (cap < expected_len or cap > 4) return false;
    const data = arr.data();
    if (check_elem0 and data[0] != expected_elem0) return false;
    for (expected_len..cap) |i| {
        data[i] = layouts.false_object;
    }
    return true;
}

/// Called when returning from Factor to C (callback exit)
pub export fn end_callback(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const parent = vm_asm.getVM();
    const obj_mod = @import("objects.zig");

    // Pop callback id and update cached current_callback special object
    if (parent.callback_ids.items.len > 0) {
        _ = parent.callback_ids.pop();
    }
    const cb_slot = @backingInt(obj_mod.SpecialObject.current_callback);
    parent.vm_asm.special_objects[cb_slot] = if (parent.callback_ids.items.len > 0)
        layouts.tagFixnum(parent.callback_ids.items[parent.callback_ids.items.len - 1])
    else
        layouts.false_object;

    // Preserve clean { global } namestack and { } catchstack across pooled
    // callback context reuse so subsequent callbacks avoid allocating them.
    const ctx = parent.vm_asm.ctx;
    const global_obj = parent.vm_asm.special_objects[@backingInt(obj_mod.SpecialObject.global)];
    if (!isReusableVector(ctx.context_objects[Context.obj_namestack], 1, global_obj, true)) {
        ctx.context_objects[Context.obj_namestack] = layouts.false_object;
    }
    if (!isReusableVector(ctx.context_objects[Context.obj_catchstack], 0, layouts.false_object, false)) {
        ctx.context_objects[Context.obj_catchstack] = layouts.false_object;
    }
    ctx.context_objects[Context.obj_in_callback_p] = layouts.false_object;

    parent.poolContext();
}

/// Create a new context
pub export fn new_context(vm_asm: *VMAssemblyFields) callconv(.c) ?*Context {
    const parent = vm_asm.getVM();
    const ctx = parent.newContext() catch return null;
    parent.initContext(ctx);
    return ctx;
}

/// Delete the current context
pub export fn delete_context(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const parent = vm_asm.getVM();
    parent.deleteContext();
}

/// Reset the current context
pub export fn reset_context(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const parent = vm_asm.getVM();
    const ctx = parent.vm_asm.ctx;
    var arg1 = ctx.pop();
    var arg2 = ctx.pop();
    parent.data_roots.appendAssumeCapacity(&arg1);
    defer _ = parent.data_roots.pop();
    parent.data_roots.appendAssumeCapacity(&arg2);
    defer _ = parent.data_roots.pop();

    ctx.context_objects[Context.obj_namestack] = layouts.false_object;
    ctx.context_objects[Context.obj_catchstack] = layouts.false_object;
    ctx.reset();
    parent.initContext(ctx);
    ctx.push(arg2);
    ctx.push(arg1);
}

// ============================================================================
// JIT and Compilation
// ============================================================================

/// Lazy JIT compile a quotation
pub export fn lazy_jit_compile(quot: Cell, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    const parent = vm_asm.getVM();
    const jit_mod = @import("jit.zig");
    return jit_mod.lazyJitCompile(parent, quot);
}

// ============================================================================
// Inline Cache
// ============================================================================

/// Handle inline cache miss
pub export fn inline_cache_miss(return_address: Cell, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    const parent = vm_asm.getVM();
    return inline_cache.inlineCacheMiss(parent, return_address);
}

// ============================================================================
// Math Operations (overflow handling)
// ============================================================================

/// Raise the integer division error from an ARM64 subprimitive.
pub export fn divide_by_zero(vm_asm: *VMAssemblyFields) callconv(.c) void {
    vm_asm.getVM().divideByZeroError();
}

/// Handle fixnum addition overflow - promote to bignum.
pub export fn overflow_fixnum_add(x: Fixnum, y: Fixnum, vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ux = x >> @intCast(layouts.tag_bits);
    const uy = y >> @intCast(layouts.tag_bits);
    const sum = ux + uy;
    const bn = fixnum.toBignum(vm, sum) catch vm.memoryError();
    vm.replace(layouts.tagBignum(bn));
}

/// Handle fixnum subtraction overflow - promote to bignum.
pub export fn overflow_fixnum_subtract(x: Fixnum, y: Fixnum, vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ux = x >> @intCast(layouts.tag_bits);
    const uy = y >> @intCast(layouts.tag_bits);
    const diff = ux - uy;
    const bn = fixnum.toBignum(vm, diff) catch vm.memoryError();
    vm.replace(layouts.tagBignum(bn));
}

/// Handle fixnum multiplication overflow - promote to bignum.
pub export fn overflow_fixnum_multiply(x: Fixnum, y: Fixnum, vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const product: i128 = @as(i128, x) * @as(i128, y);
    if (product == 0) {
        vm.replace(layouts.tagFixnum(0));
        return;
    }
    const negative = product < 0;
    const mag: u128 = @abs(product);
    const low: Cell = @truncate(mag & bignum.DIGIT_MASK);
    const high: Cell = @intCast(mag >> bignum.DIGIT_BITS);
    const result = bignum.allocBignum(vm, if (high != 0) 2 else 1, negative) catch vm.memoryError();
    result.setDigit(0, low);
    if (high != 0) result.setDigit(1, high);
    vm.replace(layouts.tagBignum(result));
}

// ============================================================================
// Integer Conversion
// ============================================================================

/// Convert signed cell to Factor integer
pub export fn from_signed_cell(integer: Fixnum, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    return fixnum.fromSignedCell(vm_asm.getVM(), integer);
}

/// Convert unsigned cell to Factor integer
pub export fn from_unsigned_cell(integer: Cell, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    return fixnum.fromUnsignedCell(vm_asm.getVM(), integer);
}

/// Convert signed 64-bit to Factor integer
pub export fn from_signed_8(n: i64, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    return fixnum.fromSignedCell(vm_asm.getVM(), n);
}

/// Convert unsigned 64-bit to Factor integer
pub export fn from_unsigned_8(n: u64, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    return fixnum.fromUnsigned64(vm_asm.getVM(), n);
}

/// Convert signed 32-bit to Factor integer
pub export fn from_signed_4(n: i32, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    if (comptime @sizeOf(Cell) == 8) return layouts.tagFixnum(n);
    return fixnum.fromSignedCell(vm_asm.getVM(), n);
}

/// Convert unsigned 32-bit to Factor integer
pub export fn from_unsigned_4(n: u32, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    if (comptime @sizeOf(Cell) == 8) return layouts.tagFixnum(n);
    return fixnum.fromUnsignedCell(vm_asm.getVM(), n);
}

/// Convert Factor integer to signed Fixnum (truncating)
pub export fn to_fixnum(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) Fixnum {
    switch (layouts.typeTag(n)) {
        .fixnum => return layouts.untagFixnum(n),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return bignum.toFixnum(bn);
        },
        else => vm_asm.getVM().typeError(.fixnum, n),
    }
}

/// Convert Factor integer to signed Fixnum (strict range check)
pub export fn to_fixnum_strict(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) Fixnum {
    switch (layouts.typeTag(n)) {
        .fixnum => return layouts.untagFixnum(n),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            if (!bignum.fitsFixnum(bn)) {
                vm_asm.getVM().fixnumRangeError(n);
            }
            return bignum.toFixnum(bn);
        },
        else => vm_asm.getVM().typeError(.fixnum, n),
    }
}

/// Convert Factor integer to unsigned Cell (two's complement)
pub export fn to_cell(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) Cell {
    return fixnum.toUnsignedCell(vm_asm.getVM(), n);
}

/// Convert Factor integer to unsigned 64-bit
pub export fn to_unsigned_8(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) u64 {
    switch (layouts.typeTag(n)) {
        .fixnum => return @bitCast(@as(i64, layouts.untagFixnum(n))),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return bignum.toUint64(bn);
        },
        else => vm_asm.getVM().typeError(.fixnum, n),
    }
}

/// Convert Factor integer to signed 64-bit
pub export fn to_signed_8(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) i64 {
    switch (layouts.typeTag(n)) {
        .fixnum => return layouts.untagFixnum(n),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return bignum.toInt64(bn);
        },
        else => vm_asm.getVM().typeError(.fixnum, n),
    }
}

/// Convert Factor integer to unsigned 32-bit
pub export fn to_unsigned_4(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) u32 {
    switch (layouts.typeTag(n)) {
        .fixnum => return @truncate(@as(Cell, @bitCast(layouts.untagFixnum(n)))),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return @truncate(bignum.toUint64(bn));
        },
        else => vm_asm.getVM().typeError(.fixnum, n),
    }
}

/// Convert Factor integer to signed 32-bit
pub export fn to_signed_4(n: Cell, vm_asm: *VMAssemblyFields) callconv(.c) i32 {
    switch (layouts.typeTag(n)) {
        .fixnum => return @truncate(layouts.untagFixnum(n)),
        .bignum => {
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(n));
            return @truncate(bignum.toInt64(bn));
        },
        else => vm_asm.getVM().typeError(.fixnum, n),
    }
}

// ============================================================================
// Utility Functions
// ============================================================================

// Use std.c._errno() which is already platform-independent
/// Get errno
pub export fn err_no() callconv(.c) c_int {
    return std.c._errno().*;
}

/// Set errno
pub export fn set_err_no(err: c_int) callconv(.c) void {
    std.c._errno().* = err;
}

/// memcpy wrapper - used by set-callstack inline code
pub export fn factor_memcpy(dst: ?*anyopaque, src: ?*const anyopaque, len: usize) callconv(.c) ?*anyopaque {
    const d_ptr = dst orelse return dst;
    const s_ptr = src orelse return dst;
    const d: [*]u8 = @ptrCast(d_ptr);
    const s: [*]const u8 = @ptrCast(s_ptr);
    @memcpy(d[0..len], s[0..len]);
    return d_ptr;
}

// ============================================================================
// Undefined Symbol Handler
// ============================================================================

/// Called when Factor code tries to call an FFI function that wasn't found.
/// Uses the return address to find which symbol was being called by looking
/// up the code block and scanning its relocation table for RT_DLSYM entries.
pub export fn undefined_symbol() callconv(.c) void {
    const vm = global_vm orelse {
        std.debug.print("\nFATAL: undefined_symbol called with no global VM\n", .{});
        @import("signals.zig").abort();
    };

    const ctx = vm.vm_asm.ctx;

    const frame = ctx.callstack_top;
    // Return address is at frame + FRAME_RETURN_ADDRESS (8 on arm64 where [frame]
    // is the saved FP chain, 0 on x86). Reading *(frame) gave the FP chain on arm64.
    const return_address: Cell = @as(*const Cell, @ptrFromInt(frame + contexts.FRAME_RETURN_ADDRESS)).*;

    // Find the code block and relocation entry
    var symbol: Cell = layouts.false_object;
    var library: Cell = layouts.false_object;

    if (vm.code) |code| {
        if (code.codeBlockForAddress(return_address)) |block| {
            const dlsym_result = findDlsymRelocation(block, return_address);
            symbol = dlsym_result.symbol;
            library = dlsym_result.library;
        }
    }

    if (symbol == layouts.false_object) {
        std.debug.print("\nFATAL: Cannot find RT_DLSYM at return address 0x{x}\n", .{return_address});
        vm.factorbug();
        @import("signals.zig").abort();
    }

    // Raise a Factor-level error that can be caught
    vm.generalError(.undefined_symbol, symbol, library);
}

// Result of finding RT_DLSYM relocation
const DlsymResult = struct {
    symbol: Cell,
    library: Cell,
};

// Find the RT_DLSYM relocation at or near the given return address
fn findDlsymRelocation(block: *code_blocks.CodeBlock, return_address: Cell) DlsymResult {
    var result = DlsymResult{
        .symbol = layouts.false_object,
        .library = layouts.false_object,
    };

    const reloc_cell = block.relocation;
    if (reloc_cell == 0 or reloc_cell == layouts.false_object) return result;
    if (!layouts.hasTag(reloc_cell, .byte_array)) return result;

    const reloc_array: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(reloc_cell));
    const capacity = layouts.untagFixnumUnsigned(reloc_array.capacity);
    const entry_count = capacity / @sizeOf(code_blocks.RelocationEntry);

    // Get parameters array
    const params_cell = block.parameters;
    if (params_cell == 0 or params_cell == layouts.false_object) return result;
    if (!layouts.hasTag(params_cell, .array)) return result;
    const params: *layouts.Array = @ptrFromInt(layouts.UNTAG(params_cell));
    const params_capacity = layouts.untagFixnumUnsigned(params.capacity);

    const entry_point = block.entryPoint();
    const entries: [*]const code_blocks.RelocationEntry = @ptrCast(@alignCast(reloc_array.data()));

    // Scan relocations for the RT_DLSYM entry of THIS call site. On ARM64 the
    // call sequence is `LDR IP0, [PC, #imm19]; BLR TRAMPOLINE`, so decoding the
    // LDR at return_address - 8 gives the exact literal pool slot for both
    // inline and end-of-block pools.
    var exact_arm64_pointer: Cell = 0;
    if (builtin.cpu.arch == .aarch64 and return_address >= entry_point + 8) {
        const ldr_insn = @as(*const u32, @ptrFromInt(return_address - 8)).*;
        if ((ldr_insn & 0xff00001f) == 0x58000010) {
            const raw_imm: i32 = @intCast((ldr_insn >> 5) & 0x7ffff);
            const signed_imm: i64 = if ((raw_imm & 0x40000) != 0) @as(i64, raw_imm) - 0x80000 else @as(i64, raw_imm);
            const ldr_pc: i64 = @intCast(return_address - 8);
            exact_arm64_pointer = @intCast(ldr_pc + signed_imm * 4 + 8);
        }
    }

    var best_offset: Cell = 0;
    var best_dist: Cell = std.math.maxInt(Cell);
    var best_param_index: Cell = 0;
    var found = false;

    var param_index: Cell = 0;
    for (0..entry_count) |i| {
        const entry = entries[i];
        const rel_type = entry.getType();
        const offset = entry.getOffset();
        const param_count = entry.numberOfParameters();

        if (rel_type == .dlsym) {
            const pointer = entry_point + offset;
            if (builtin.cpu.arch == .aarch64) {
                if (exact_arm64_pointer != 0) {
                    if (pointer == exact_arm64_pointer) {
                        best_param_index = param_index;
                        found = true;
                        break;
                    }
                } else {
                    const dist = if (pointer >= return_address) pointer - return_address else return_address - pointer;
                    if (dist < best_dist) {
                        best_dist = dist;
                        best_param_index = param_index;
                        found = true;
                    }
                }
            } else {
                if (pointer <= return_address and (!found or offset >= best_offset)) {
                    best_offset = offset;
                    best_param_index = param_index;
                    found = true;
                }
            }
        }

        param_index += param_count;
    }

    if (!found) return result;

    // Parameters for RT_DLSYM are at [param_index] = symbol, [param_index+1] = library
    if (best_param_index + 1 >= params_capacity) return result;

    const params_data = params.data();
    result.symbol = params_data[best_param_index];
    result.library = params_data[best_param_index + 1];

    return result;
}

// Tests
