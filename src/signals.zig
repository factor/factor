// signals.zig - Signal handling infrastructure for Factor VM
// Implements Unix signal handlers for SIGSEGV, SIGBUS, SIGFPE, SIGINT, etc.

const std = @import("std");
const builtin = @import("builtin");

const code_blocks = @import("code_blocks.zig");
const contexts = @import("contexts.zig");
const io = @import("io.zig");
const layouts = @import("layouts.zig");
const math_mod = @import("fixnum.zig");
const objects = @import("objects.zig");
const safepoints = @import("safepoints.zig");
const vm_mod = @import("vm.zig");
const linux_arm64_fpsimd = @import("linux_arm64_fpsimd.zig");

const Cell = layouts.Cell;

// Call C sigaction directly - avoids Zig std.posix enum type issues
fn sigactionInt(sig_num: anytype, act: ?*const std.posix.Sigaction, oact: ?*std.posix.Sigaction) void {
    const c_sig: c_int = switch (@typeInfo(@TypeOf(sig_num))) {
        .comptime_int, .int => @intCast(sig_num),
        .@"enum" => @intCast(@backingInt(sig_num)),
        else => @compileError("sigactionInt: unsupported signal type"),
    };
    const C = struct {
        extern "c" fn sigaction(c_int, ?*const std.posix.Sigaction, ?*std.posix.Sigaction) c_int;
    };
    _ = C.sigaction(c_sig, act, oact);
}

pub const VMError = enum(u32) {
    expired = 0,
    io = 1,
    unused = 2,
    type_error = 3,
    divide_by_zero = 4,
    signal = 5,
    array_size = 6,
    out_of_fixnum_range = 7,
    ffi = 8,
    undefined_symbol = 9,
    datastack_underflow = 10,
    datastack_overflow = 11,
    retainstack_underflow = 12,
    retainstack_overflow = 13,
    callstack_underflow = 14,
    callstack_overflow = 15,
    memory = 16,
    fp_trap = 17,
    interrupt = 18,
    callback_space_overflow = 19,
};

pub const KERNEL_ERROR = 0xfac7;

// FPU status bits
const FPU_STATUS_IE: u32 = 0x01; // Invalid operation
const FPU_STATUS_DE: u32 = 0x02; // Denormal
const FPU_STATUS_ZE: u32 = 0x04; // Divide by zero
const FPU_STATUS_OE: u32 = 0x08; // Overflow
const FPU_STATUS_UE: u32 = 0x10; // Underflow
const FPU_STATUS_PE: u32 = 0x20; // Precision

// Per-thread VM pointer (for signal handlers)
threadlocal var g_current_vm: ?*vm_mod.FactorVM = null;

// Thread->VM map for Mach exception handling (non-signal context)
var thread_vm_map: std.AutoHashMapUnmanaged(usize, *vm_mod.FactorVM) = .{};
const SpinMutex = @import("mutex.zig").SpinMutex;
var thread_vm_map_lock: SpinMutex = .{};
var thread_vm_map_allocator: ?std.mem.Allocator = null;

fn currentThreadKey() usize {
    if (builtin.os.tag == .windows) return @import("platform.zig").win.GetCurrentThreadId();
    return pthreadKey(std.c.pthread_self());
}

fn pthreadKey(pthread_id: std.c.pthread_t) usize {
    return switch (@typeInfo(std.c.pthread_t)) {
        .pointer => @intFromPtr(pthread_id),
        .int, .comptime_int => @intCast(pthread_id),
        else => @intFromPtr(@as(*const anyopaque, @ptrCast(pthread_id))),
    };
}

pub fn registerVmWithThread(vm: *vm_mod.FactorVM) void {
    g_current_vm = vm;

    const key = currentThreadKey();

    thread_vm_map_lock.lock();
    defer thread_vm_map_lock.unlock();

    const alloc = thread_vm_map_allocator orelse vm.allocator;
    if (thread_vm_map_allocator == null) {
        thread_vm_map_allocator = alloc;
    }

    thread_vm_map.put(alloc, key, vm) catch @panic("OOM");
}

pub fn unregisterVmFromThread() void {
    g_current_vm = null;
    const key = currentThreadKey();

    thread_vm_map_lock.lock();
    defer thread_vm_map_lock.unlock();

    _ = thread_vm_map.remove(key);
    if (thread_vm_map.count() == 0) {
        if (thread_vm_map_allocator) |allocator| thread_vm_map.deinit(allocator);
        thread_vm_map = .{};
        thread_vm_map_allocator = null;
    }
}

pub fn setCurrentVM(vm: *vm_mod.FactorVM) void {
    registerVmWithThread(vm);
}

pub fn getCurrentVM() ?*vm_mod.FactorVM {
    return g_current_vm;
}

test "unregister clears the current VM and releases the thread map" {
    const vm = try vm_mod.FactorVM.init(std.testing.allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    defer vm.deinit();

    registerVmWithThread(vm);
    try std.testing.expectEqual(vm, getCurrentVM().?);
    unregisterVmFromThread();
    try std.testing.expect(getCurrentVM() == null);
    try std.testing.expect(thread_vm_map.get(currentThreadKey()) == null);
    try std.testing.expect(thread_vm_map_allocator == null);
    // Teardown can also be reached without a successful registration.
    unregisterVmFromThread();
    registerVmWithThread(vm);
    unregisterVmFromThread();
}

pub fn getVmForThread(pthread_id: std.c.pthread_t) ?*vm_mod.FactorVM {
    const key = pthreadKey(pthread_id);
    thread_vm_map_lock.lock();
    defer thread_vm_map_lock.unlock();
    return thread_vm_map.get(key);
}

// Linux x86_64 ucontext_t structure (from kernel headers)
const Linux_x86_64_fpregset = extern struct {
    cwd: u16,
    swd: u16,
    ftw: u16,
    fop: u16,
    rip: u64,
    rdp: u64,
    mxcsr: u32,
    mxcr_mask: u32,
    st: [8][16]u8,
    xmm: [16][16]u8,
    reserved: [96]u8,
};

const Linux_x86_64_mcontext = extern struct {
    gregs: [23]i64,
    fpregs: ?*Linux_x86_64_fpregset,
    reserved: [8]u64,
};

const Linux_x86_64_ucontext = extern struct {
    uc_flags: c_ulong,
    uc_link: ?*Linux_x86_64_ucontext,
    uc_stack: std.posix.stack_t,
    uc_mcontext: Linux_x86_64_mcontext,
    uc_sigmask: std.c.sigset_t,
};

// Linux ARM64 ucontext_t structure
const Linux_aarch64_mcontext = extern struct {
    fault_address: u64,
    regs: [31]u64,
    sp: u64,
    pc: u64,
    pstate: u64,
    reserved: [4096]u8 align(16),
};

const Linux_aarch64_ucontext = extern struct {
    uc_flags: c_ulong,
    uc_link: ?*Linux_aarch64_ucontext,
    uc_stack: std.posix.stack_t,
    uc_sigmask: std.c.sigset_t,
    padding: [1024 / 8 - @sizeOf(std.c.sigset_t)]u8,
    uc_mcontext: Linux_aarch64_mcontext,
};

// glibc RV64 ucontext: the FP union reserves space for the Q extension.
const Linux_riscv_mcontext = extern struct {
    gregs: [32]Cell,
    fpregs: [528]u8 align(16),
};
const Linux_riscv_ucontext = extern struct {
    uc_flags: c_ulong,
    uc_link: ?*Linux_riscv_ucontext,
    uc_stack: std.posix.stack_t,
    uc_sigmask: std.c.sigset_t,
    padding: [128 - @sizeOf(std.c.sigset_t)]u8,
    uc_mcontext: Linux_riscv_mcontext,
};

// Platform-specific ucontext_t type alias
const Linux_ucontext_t = if (builtin.cpu.arch == .x86_64)
    Linux_x86_64_ucontext
else if (builtin.cpu.arch == .aarch64)
    Linux_aarch64_ucontext
else if (builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32)
    Linux_riscv_ucontext
else
    @compileError("Unsupported architecture for Linux signal handling");

// Architecture-specific context access
// These functions extract PC and SP from ucontext_t

// macOS ucontext_t structure (simplified)
// On macOS, uc_mcontext is a POINTER to mcontext, not inline
const MacOS_ucontext_t = extern struct {
    uc_onstack: c_int,
    uc_sigmask: u32,
    uc_stack: extern struct {
        ss_sp: ?*anyopaque,
        ss_size: usize,
        ss_flags: c_int,
    },
    uc_link: ?*anyopaque,
    uc_mcsize: usize,
    uc_mcontext: *anyopaque, // Pointer to mcontext!
};

// macOS x86_64 mcontext structure offsets
// __ss (thread state) starts at offset 0 in mcontext
// x86_thread_state64 layout:
//   __rax at offset 0
//   __rbx at offset 1
//   __rcx at offset 2
//   __rdx at offset 3
//   __rdi at offset 4
//   __rsi at offset 5
//   __rbp at offset 6
//   __rsp at offset 7
//   __r8-__r15 at offsets 8-15
//   __rip at offset 16
//   __rflags at offset 17
//   __cs, __fs, __gs at offsets 18-20

fn getProgramCounter(ucontext_ptr: *anyopaque) *Cell {
    if (builtin.os.tag == .macos) {
        if (builtin.cpu.arch == .x86_64) {
            // On macOS, need to dereference uc_mcontext pointer first
            // mcontext64 structure layout:
            //   __es (exception state): 16 bytes = 2 u64 slots
            //   __ss (thread state): starts at index 2
            //     __rax-__rsp at indices 0-7
            //     __r8-__r15 at indices 8-15
            //     __rip at index 16 within __ss
            // So __rip is at mcontext[2 + 16] = mcontext[18]
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mcontext: [*]u64 = @ptrCast(@alignCast(ucontext.uc_mcontext));
            return @ptrCast(&mcontext[18]); // __rip = 2 (skip __es) + 16
        } else if (builtin.cpu.arch == .aarch64) {
            // macOS _STRUCT_MCONTEXT64 (arm): __es (2 u64: __far,__esr/__exception),
            // then __ss { __x[29], __fp, __lr, __sp, __pc, ... }.
            //   __x[0]=mc[2] .. __x[28]=mc[30], __fp=mc[31], __lr=mc[32],
            //   __sp=mc[33], __pc=mc[34].
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mcontext: [*]u64 = @ptrCast(@alignCast(ucontext.uc_mcontext));
            return @ptrCast(&mcontext[34]); // __pc
        }
    } else if (builtin.os.tag == .linux) {
        if (builtin.cpu.arch == .x86_64) {
            const ucontext: *Linux_x86_64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return @ptrCast(&ucontext.uc_mcontext.gregs[16]); // REG_RIP
        } else if (builtin.cpu.arch == .aarch64) {
            const ucontext: *Linux_aarch64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return @ptrCast(&ucontext.uc_mcontext.pc);
        } else if (builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
            const ucontext: *Linux_riscv_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return @ptrCast(&ucontext.uc_mcontext.gregs[0]);
        }
    }
    @panic("Unsupported architecture for signal handling");
}

fn getStackPointer(ucontext_ptr: *anyopaque) *Cell {
    if (builtin.os.tag == .macos) {
        if (builtin.cpu.arch == .x86_64) {
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mcontext: [*]u64 = @ptrCast(@alignCast(ucontext.uc_mcontext));
            return @ptrCast(&mcontext[9]); // __rsp = 2 (skip __es) + 7
        } else if (builtin.cpu.arch == .aarch64) {
            // See getProgramCounter: __sp is mcontext[33] (after the 2-u64 __es
            // prefix and __x[29]/__fp/__lr).
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mcontext: [*]u64 = @ptrCast(@alignCast(ucontext.uc_mcontext));
            return @ptrCast(&mcontext[33]); // __sp
        }
    } else if (builtin.os.tag == .linux) {
        if (builtin.cpu.arch == .x86_64) {
            const ucontext: *Linux_x86_64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return @ptrCast(&ucontext.uc_mcontext.gregs[15]); // REG_RSP
        } else if (builtin.cpu.arch == .aarch64) {
            const ucontext: *Linux_aarch64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return @ptrCast(&ucontext.uc_mcontext.sp);
        } else if (builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
            const ucontext: *Linux_riscv_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return @ptrCast(&ucontext.uc_mcontext.gregs[2]);
        }
    }
    @panic("Unsupported architecture for signal handling");
}

const FP_TRAP_INVALID_OPERATION: u32 = 1 << 0;
const FP_TRAP_OVERFLOW: u32 = 1 << 1;
const FP_TRAP_UNDERFLOW: u32 = 1 << 2;
const FP_TRAP_ZERO_DIVIDE: u32 = 1 << 3;
const FP_TRAP_INEXACT: u32 = 1 << 4;

// Get FPU status from signal context
fn getFPUStatus(ucontext_ptr: *anyopaque) u32 {
    if (builtin.os.tag == .macos) {
        if (builtin.cpu.arch == .x86_64) {
            // macOS x86_64: access __fs (float state) from ucontext
            // mcontext layout: exception_state(16) + thread_state(168) + float_state
            // float_state: reserved(8) + fcw(2) + fsw(2) + ... + mxcsr(4) at offset 32
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mc: [*]const u8 = @ptrCast(ucontext.uc_mcontext);
            const fs_base = 16 + 168; // float state offset in mcontext
            const fsw = std.mem.readInt(u16, mc[fs_base + 10 ..][0..2], .little);
            const mxcsr = std.mem.readInt(u32, mc[fs_base + 32 ..][0..4], .little);
            return mxcsr | @as(u32, fsw);
        } else if (builtin.cpu.arch == .aarch64) {
            // macOS ARM64: NEON state starts after exception(16) + thread(272)
            // fpsr is at offset 512 within NEON state
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mc: [*]const u8 = @ptrCast(ucontext.uc_mcontext);
            return std.mem.readInt(u32, mc[800..][0..4], .little);
        }
    } else if (builtin.os.tag == .linux) {
        if (builtin.cpu.arch == .x86_64) {
            // Linux x86_64: fpregs->swd | fpregs->mxcsr
            const ucontext: *Linux_x86_64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            if (ucontext.uc_mcontext.fpregs) |fpregs| {
                return fpregs.swd | fpregs.mxcsr;
            }
        } else if (builtin.cpu.arch == .aarch64) {
            const ucontext: *Linux_aarch64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return linux_arm64_fpsimd.status(&ucontext.uc_mcontext.reserved);
        } else if (builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
            const ucontext: *Linux_riscv_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            return std.mem.readInt(u32, ucontext.uc_mcontext.fpregs[256..][0..4], .little);
        }
    }
    return 0;
}

// Clear FPU status bits
fn clearFPUStatus(ucontext_ptr: *anyopaque) void {
    if (builtin.os.tag == .macos) {
        if (builtin.cpu.arch == .x86_64) {
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mc: [*]u8 = @ptrCast(ucontext.uc_mcontext);
            const fs_base = 16 + 168;
            // Clear MXCSR exception bits (bits 0-5)
            var mxcsr = std.mem.readInt(u32, mc[fs_base + 32 ..][0..4], .little);
            mxcsr &= 0xffffffc0;
            std.mem.writeInt(u32, mc[fs_base + 32 ..][0..4], mxcsr, .little);
            // Clear x87 status word
            std.mem.writeInt(u16, mc[fs_base + 10 ..][0..2], 0, .little);
        } else if (builtin.cpu.arch == .aarch64) {
            const ucontext: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext_ptr));
            const mc: [*]u8 = @ptrCast(ucontext.uc_mcontext);
            const fpsr = std.mem.readInt(u32, mc[800..][0..4], .little);
            std.mem.writeInt(u32, mc[800..][0..4], fpsr & ~@as(u32, 0x9f), .little);
        }
    } else if (builtin.os.tag == .linux) {
        if (builtin.cpu.arch == .x86_64) {
            const ucontext: *Linux_x86_64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            if (ucontext.uc_mcontext.fpregs) |fpregs| {
                fpregs.swd = 0;
                fpregs.mxcsr &= 0xffffffc0;
            }
        } else if (builtin.cpu.arch == .aarch64) {
            const ucontext: *Linux_aarch64_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            linux_arm64_fpsimd.clearStatus(&ucontext.uc_mcontext.reserved);
        } else if (builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
            const ucontext: *Linux_riscv_ucontext = @ptrCast(@alignCast(ucontext_ptr));
            const fp = ucontext.uc_mcontext.fpregs[256..][0..4];
            std.mem.writeInt(u32, fp, std.mem.readInt(u32, fp, .little) & ~@as(u32, 0x1f), .little);
        }
    }
}

// Convert FPU status word to Factor format
pub fn processFPUStatus(status: u32) u32 {
    var r: u32 = 0;
    if (builtin.cpu.arch == .x86_64) {
        // x86 MXCSR/FSW: IE=0, ZE=2, OE=3, UE=4, PE=5
        if (status & 0x01 != 0) r |= FP_TRAP_INVALID_OPERATION;
        if (status & 0x04 != 0) r |= FP_TRAP_ZERO_DIVIDE;
        if (status & 0x08 != 0) r |= FP_TRAP_OVERFLOW;
        if (status & 0x10 != 0) r |= FP_TRAP_UNDERFLOW;
        if (status & 0x20 != 0) r |= FP_TRAP_INEXACT;
    } else if (builtin.cpu.arch == .aarch64) {
        // ARM64 FPSR: IOC=0, DZC=1, OFC=2, UFC=3, IXC=4
        if (status & 0x01 != 0) r |= FP_TRAP_INVALID_OPERATION;
        if (status & 0x02 != 0) r |= FP_TRAP_ZERO_DIVIDE;
        if (status & 0x04 != 0) r |= FP_TRAP_OVERFLOW;
        if (status & 0x08 != 0) r |= FP_TRAP_UNDERFLOW;
        if (status & 0x10 != 0) r |= FP_TRAP_INEXACT;
    } else if (builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
        if (status & 0x10 != 0) r |= FP_TRAP_INVALID_OPERATION;
        if (status & 0x08 != 0) r |= FP_TRAP_ZERO_DIVIDE;
        if (status & 0x04 != 0) r |= FP_TRAP_OVERFLOW;
        if (status & 0x02 != 0) r |= FP_TRAP_UNDERFLOW;
        if (status & 0x01 != 0) r |= FP_TRAP_INEXACT;
    } else {
        r = status & 0x1F;
    }
    return r;
}

// Platform-specific siginfo_t type - use std.posix.siginfo_t on all platforms
const SiginfoType = std.posix.siginfo_t;

// Memory signal handler (SIGSEGV, SIGBUS, SIGTRAP)
// This handles both safepoint checks and actual memory errors
fn memorySignalHandler(sig: std.posix.SIG, siginfo: *const SiginfoType, ucontext_ptr: ?*anyopaque) callconv(.c) void {
    const vm = g_current_vm orelse {
        fatalError("Foreign thread received signal", @backingInt(sig));
    };
    const ucontext = ucontext_ptr orelse abort();

    // Get fault address - structure varies by platform
    const fault_addr: Cell = if (builtin.os.tag == .linux)
        @intFromPtr(siginfo.fields.sigfault.addr)
    else
        // macOS uses .addr field directly
        @intFromPtr(siginfo.addr);

    const pc_ptr = getProgramCounter(ucontext);
    const fault_pc = pc_ptr.*;

    // Check for fatal conditions
    if (vm_mod.g_fatal_erroring_p) {
        fatalErrorInFatalError();
    }

    // Check for double fault - use the error count as an absolute limit
    const err_count = general_error_count.load(.monotonic);
    if (err_count > 5) {
        std.debug.print("FATAL: Too many errors ({}) - likely infinite loop.\n", .{err_count});
        std.debug.print("  fault_addr=0x{x} fault_pc=0x{x} faulting_p={}\n", .{ fault_addr, fault_pc, vm.vm_asm.faulting_p });
        std.c._exit(1);
    }

    // Check for double fault (traditional check)
    if (vm.vm_asm.faulting_p and !safepoints.isSafepoint(vm, fault_addr)) {
        fatalError("Double fault", fault_addr);
    }

    if (vm.fep_p) {
        fatalError("Memory protection fault during low-level debugger", fault_addr);
    }

    if (vm.current_gc_p.load(.monotonic)) {
        fatalError("Memory protection fault during gc", fault_addr);
    }

    // Store fault information for handler
    vm.signal_fault_addr = fault_addr;
    vm.signal_fault_pc = fault_pc;

    // Dispatch to signal handler
    const sp_ptr = getStackPointer(ucontext);
    dispatchSignal(vm, sp_ptr, pc_ptr, @intFromPtr(&memory_signal_handler_impl));
}

fn faultWithoutVm() void {
    const unmapped: *allowzero volatile u8 = @ptrFromInt(0);
    unmapped.* = 0;
}

test "memory fault on a foreign thread without a VM is a fatal error" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const pid = std.c.fork();
    try std.testing.expect(pid >= 0);
    if (pid == 0) {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = memorySignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = std.posix.SA.SIGINFO,
        };
        sigactionInt(std.c.SIG.SEGV, &act, null);
        sigactionInt(std.c.SIG.BUS, &act, null);
        const dev_null = std.c.open("/dev/null", .{ .ACCMODE = .WRONLY });
        _ = std.c.dup2(dev_null, std.posix.STDERR_FILENO);
        _ = std.c.alarm(10);
        const thread = std.Thread.spawn(.{}, faultWithoutVm, .{}) catch std.c._exit(2);
        thread.join();
        std.c._exit(0);
    }
    var status: c_int = 0;
    try std.testing.expectEqual(pid, std.c.waitpid(pid, &status, 0));
    const wait_status: u32 = @bitCast(status);
    try std.testing.expect(std.posix.W.IFEXITED(wait_status));
    try std.testing.expectEqual(@as(u8, 1), std.posix.W.EXITSTATUS(wait_status));
}

// Floating point exception handler (SIGFPE)
fn fpeSignalHandler(sig: std.posix.SIG, siginfo: *const SiginfoType, ucontext_ptr: ?*anyopaque) callconv(.c) void {
    const vm = g_current_vm orelse {
        fatalError("Foreign thread received signal", @backingInt(sig));
    };
    const ucontext = ucontext_ptr orelse abort();

    vm.signal_number = @backingInt(sig);
    vm.signal_fpu_status = processFPUStatus(getFPUStatus(ucontext));
    clearFPUStatus(ucontext);

    const sp_ptr = getStackPointer(ucontext);
    const pc_ptr = getProgramCounter(ucontext);

    dispatchSignal(vm, sp_ptr, pc_ptr, fpeHandlerAddress(siginfo.code));
}

fn fpeHandlerAddress(si_code: c_int) Cell {
    const darwin = builtin.os.tag == .macos or builtin.os.tag == .ios;
    const FPE_INTDIV: c_int = if (darwin) 7 else 1;
    const FPE_INTOVF: c_int = if (darwin) 8 else 2;
    return if (si_code == FPE_INTDIV or si_code == FPE_INTOVF)
        @intFromPtr(&synchronous_signal_handler_impl)
    else
        @intFromPtr(&fp_signal_handler_impl);
}

test "SIGFPE distinguishes native integer and floating point si_code values" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const integer_handler = @intFromPtr(&synchronous_signal_handler_impl);
    const fp_handler = @intFromPtr(&fp_signal_handler_impl);
    if (builtin.os.tag == .macos or builtin.os.tag == .ios) {
        // Darwin sys/signal.h: FLTDIV=1, FLTOVF=2, INTDIV=7, INTOVF=8.
        try std.testing.expectEqual(fp_handler, fpeHandlerAddress(1));
        try std.testing.expectEqual(fp_handler, fpeHandlerAddress(2));
        try std.testing.expectEqual(integer_handler, fpeHandlerAddress(7));
        try std.testing.expectEqual(integer_handler, fpeHandlerAddress(8));
    } else {
        // Linux: INTDIV=1, INTOVF=2, FLTDIV=3, FLTOVF=4.
        try std.testing.expectEqual(integer_handler, fpeHandlerAddress(1));
        try std.testing.expectEqual(integer_handler, fpeHandlerAddress(2));
        try std.testing.expectEqual(fp_handler, fpeHandlerAddress(3));
        try std.testing.expectEqual(fp_handler, fpeHandlerAddress(4));
    }
}

fn raiseFpeWithoutVm() void {
    _ = std.c.raise(.FPE);
}

test "SIGFPE on a foreign thread without a VM is a fatal error" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const pid = std.c.fork();
    try std.testing.expect(pid >= 0);
    if (pid == 0) {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = fpeSignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = std.posix.SA.SIGINFO,
        };
        sigactionInt(std.c.SIG.FPE, &act, null);
        const dev_null = std.c.open("/dev/null", .{ .ACCMODE = .WRONLY });
        _ = std.c.dup2(dev_null, std.posix.STDERR_FILENO);
        _ = std.c.alarm(10);
        const thread = std.Thread.spawn(.{}, raiseFpeWithoutVm, .{}) catch std.c._exit(2);
        thread.join();
        std.c._exit(0);
    }
    const status = try waitForChild(pid);
    try std.testing.expect(std.posix.W.IFEXITED(status));
    try std.testing.expectEqual(@as(u8, 1), std.posix.W.EXITSTATUS(status));
}

// Synchronous signal handler (SIGILL, etc.)
fn synchronousSignalHandler(sig: std.posix.SIG, _: *const SiginfoType, ucontext_ptr: ?*anyopaque) callconv(.c) void {
    if (vm_mod.g_fatal_erroring_p) fatalErrorInFatalError();

    const vm = g_current_vm orelse {
        fatalError("Foreign thread received signal", @backingInt(sig));
    };

    vm.signal_number = @backingInt(sig);

    const ucontext = ucontext_ptr orelse abort();
    const sp_ptr = getStackPointer(ucontext);
    const pc_ptr = getProgramCounter(ucontext);

    // On Apple Silicon, FP exceptions enabled via FPCR trap bits arrive as
    // SIGILL (EXC_BAD_INSTRUCTION at the mach layer), NOT SIGFPE. The ESR in
    // the exception state identifies them: EC bits [31:26] == 0x2c is
    // "trapped floating-point exception", and ESR bits [7,4:0]
    // (IDF,IXF,UFF,OFF,DZF,IOF) use the same layout as the FPSR cumulative
    // flags. Route these to the FP-trap handler so `with-fp-traps` raises
    // ERROR-FP-TRAP instead of a generic signal-4 error.
    if (builtin.cpu.arch == .aarch64 and builtin.os.tag == .macos) {
        const uc: *MacOS_ucontext_t = @ptrCast(@alignCast(ucontext));
        const mcontext: [*]u64 = @ptrCast(@alignCast(uc.uc_mcontext));
        const esr = mcontext[1]; // __es.__esr (mc[0]=__far, mc[1]=__esr|__exception)
        const ec = (esr >> 26) & 0x3f;
        if (@backingInt(sig) == @backingInt(std.c.SIG.ILL) and ec == 0x2c) {
            vm.signal_fpu_status = processFPUStatus(@truncate(esr & 0x9f));
            clearFPUStatus(ucontext);
            dispatchSignal(vm, sp_ptr, pc_ptr, @intFromPtr(&fp_signal_handler_impl));
            return;
        }
    }

    dispatchSignal(vm, sp_ptr, pc_ptr, @intFromPtr(&synchronous_signal_handler_impl));
}

test "macOS ARM64 SIGILL uses ESR rather than stale FPSR flags" {
    if (builtin.os.tag != .macos or builtin.cpu.arch != .aarch64) return error.SkipZigTest;
    const allocator = std.testing.allocator;
    const vm = try vm_mod.FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    defer vm.deinit();
    var code_heap: vm_mod.CodeHeap = .{
        .seg = null,
        .safepoint_page = 0,
        .allocator = allocator,
        .remembered_sets = @import("write_barrier.zig").CodeHeapRememberedSets.init(allocator),
    };
    defer code_heap.deinit();
    vm.code = &code_heap;
    registerVmWithThread(vm);
    defer unregisterVmFromThread();

    var mc: [816]u8 align(16) = @splat(0);
    var uc: MacOS_ucontext_t = undefined;
    uc.uc_mcontext = &mc;
    const cases = [_]struct { esr: u32, fp_status: ?u32 }{
        .{ .esr = 0x02000000, .fp_status = null }, // Undefined instruction.
        .{ .esr = 0xb2800002, .fp_status = FP_TRAP_ZERO_DIVIDE },
        .{ .esr = 0x2c << 26, .fp_status = 0 }, // A trap even without cause bits.
    };
    for (cases) |case| {
        std.mem.writeInt(u32, mc[8..][0..4], case.esr, .little);
        std.mem.writeInt(u32, mc[800..][0..4], 1, .little); // Old invalid-operation flag.
        vm.signal_fpu_status = 0;
        var siginfo: SiginfoType = undefined;
        synchronousSignalHandler(.ILL, &siginfo, &uc);
        const expected_handler = if (case.fp_status != null)
            @intFromPtr(&fp_signal_handler_impl)
        else
            @intFromPtr(&synchronous_signal_handler_impl);
        try std.testing.expectEqual(expected_handler, getProgramCounter(&uc).*);
        try std.testing.expectEqual(@as(c_int, @backingInt(std.posix.SIG.ILL)), vm.signal_number);
        if (case.fp_status) |status| {
            try std.testing.expectEqual(status, vm.signal_fpu_status);
            try std.testing.expectEqual(@as(u32, 0), getFPUStatus(&uc));
        } else {
            try std.testing.expectEqual(@as(u32, 1), getFPUStatus(&uc));
        }
    }
}

// FEP (Factor Error Protocol) signal handler for SIGINT (Ctrl-C)
// This enters the low-level debugger instead of just enqueuing the signal
fn fepSignalHandler(sig: std.posix.SIG, _: *const SiginfoType, _: ?*anyopaque) callconv(.c) void {
    if (vm_mod.g_fatal_erroring_p) return;

    // SIGINT is process-directed and may be delivered to a non-VM OS thread.
    const vm = g_current_vm orelse return;

    // Best-effort: signal handler context, mprotect failure is non-recoverable
    safepoints.enqueueFep(vm) catch return;

    // Also enqueue the signal to the signal pipe for async processing
    enqueueSignal(vm, @intCast(@backingInt(sig)));
}

// Helper function to enqueue a signal to the signal pipe
fn enqueueSignal(vm: *vm_mod.FactorVM, sig: i32) void {
    if (vm.signal_pipe_output != -1) {
        const signal_val: i32 = sig;
        _ = std.c.write(vm.signal_pipe_output, std.mem.asBytes(&signal_val).ptr, @sizeOf(i32));
    }
}

// Enqueue signal to Factor's signal pipe (for async signals like SIGTERM)
fn enqueueSignalHandler(sig: std.posix.SIG, _: *const SiginfoType, _: ?*anyopaque) callconv(.c) void {
    if (vm_mod.g_fatal_erroring_p) return;

    const vm = g_current_vm orelse return;
    enqueueSignal(vm, @intCast(@backingInt(sig)));
}

// Sampling profiler signal handler (SIGALRM)
fn sampleSignalHandler(sig: std.posix.SIG, siginfo: *const SiginfoType, ucontext_ptr: ?*anyopaque) callconv(.c) void {
    const vm = g_current_vm orelse {
        enqueueSignalHandler(sig, siginfo, ucontext_ptr);
        return;
    };

    if (safepoints.sampling_profiler_p.load(.monotonic)) {
        const ucontext = ucontext_ptr orelse {
            enqueueSignalHandler(sig, siginfo, ucontext_ptr);
            return;
        };
        const pc_ptr = getProgramCounter(ucontext);
        const pc = pc_ptr.*;

        // Best-effort: signal handler cannot propagate errors
        safepoints.enqueueSamples(vm, 1, pc, false) catch {};
    } else {
        enqueueSignalHandler(sig, siginfo, ucontext_ptr);
    }
}

// Ignore signal handler
fn ignoreSignalHandler(_: std.posix.SIG, _: *const SiginfoType, _: ?*anyopaque) callconv(.c) void {}

pub fn setMemoryProtectionError(vm: *vm_mod.FactorVM, fault_addr: Cell, fault_pc: Cell) void {
    if (vm_mod.g_fatal_erroring_p) {
        fatalErrorInFatalError();
    }
    if (vm.vm_asm.faulting_p and !safepoints.isSafepoint(vm, fault_addr)) {
        fatalError("Double fault", fault_addr);
    }
    if (vm.fep_p) {
        fatalError("Memory protection fault during low-level debugger", fault_addr);
    }
    if (vm.current_gc_p.load(.monotonic)) {
        fatalError("Memory protection fault during gc", fault_addr);
    }
    vm.signal_fault_addr = fault_addr;
    vm.signal_fault_pc = fault_pc;
}

// Dispatch signal to Factor code
pub fn dispatchSignal(vm: *vm_mod.FactorVM, sp: *Cell, pc: *Cell, handler: Cell) void {
    const ctx = vm.vm_asm.ctx;

    const code_heap = vm.code orelse {
        fatalError("Signal without code heap", 0);
    };

    if (code_heap.code_size != 0) {
        std.debug.assert(code_heap.code_size <= std.math.maxInt(Cell) - code_heap.code_start);
    }
    const code_heap_end = code_heap.code_start + code_heap.code_size;

    // Check if we're in Factor code and have a valid stack
    const in_code_seg = code_heap.code_start != 0 and code_heap.code_size != 0 and
        code_heap.code_start <= pc.* and
        pc.* < code_heap_end;

    std.debug.assert(ctx.callstack_seg.?.start <= std.math.maxInt(Cell) - contexts.stack_reserved);
    const cs_limit = ctx.callstack_seg.?.start + contexts.stack_reserved;

    vm.signal_resumable = in_code_seg and sp.* >= cs_limit;

    if (vm.signal_resumable) {
        dispatchResumableSignal(vm, sp, pc, handler);
    } else {
        dispatchNonResumableSignal(vm, sp, pc, handler, cs_limit);
    }
}

fn leafSignalHandlerAvailable(vm: *vm_mod.FactorVM) bool {
    const handler_word_cell = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.leaf_signal_handler_word)];
    if (!layouts.hasTag(handler_word_cell, .word)) return false;
    const handler_word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(handler_word_cell));
    return handler_word.subprimitive != layouts.false_object;
}

// Dispatch resumable signal (fault in Factor code with good stack)
fn dispatchResumableSignal(vm: *vm_mod.FactorVM, sp: *Cell, pc: *Cell, handler: Cell) void {
    vm.vm_asm.signal_handler_addr = handler;

    if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
        // Match C++ dispatch_resumable_signal (vm/cpu-arm.64.cpp).
        const code_heap = vm.code orelse fatalError("Signal without code heap", 0);
        const block = code_heap.codeBlockForAddress(pc.*) orelse
            fatalError("Signal outside a code block", pc.*);
        const frameless = (block.stackFrameSize() == 0 or pc.* == block.entryPoint()) and
            leafSignalHandlerAvailable(vm);
        const word_object: objects.SpecialObject = if (frameless) .leaf_signal_handler_word else .signal_handler_word;
        sp.* -= if (frameless) 16 + code_blocks.CodeBlock.LEAF_FRAME_SIZE else 16;
        @as(*Cell, @ptrFromInt(sp.* + @import("contexts.zig").FRAME_RETURN_ADDRESS)).* = pc.*;

        const handler_word_cell = vm.vm_asm.special_objects[@backingInt(word_object)];
        if (!layouts.hasTag(handler_word_cell, .word)) {
            fatalError("Signal handler word not initialized", handler_word_cell);
        }
        const handler_word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(handler_word_cell));
        pc.* = handler_word.entry_point;
        return;
    }

    // x86-64: true stack frames are 16-byte aligned; leaf procedures without a
    // frame are misaligned by sizeof(Cell) and need a fake frame.
    const offset = sp.* % 16;
    var delta: Cell = 0;
    var index: usize = 0;

    if (offset == 0) {
        delta = @sizeOf(Cell);
        index = @backingInt(objects.SpecialObject.signal_handler_word);
    } else if (offset == 16 - @sizeOf(Cell)) {
        delta = 16;
        index = @backingInt(objects.SpecialObject.leaf_signal_handler_word);
    } else {
        fatalError("Invalid stack alignment in signal", offset);
    }

    std.debug.assert(sp.* >= delta);

    const new_sp = sp.* - delta;
    sp.* = new_sp;

    // Store return address
    const return_addr: *Cell = @ptrFromInt(new_sp);
    return_addr.* = pc.*;

    // Jump to signal handler word
    const handler_word_cell = vm.vm_asm.special_objects[index];
    if (layouts.hasTag(handler_word_cell, .word)) {
        const handler_word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(handler_word_cell));
        pc.* = handler_word.entry_point;
    } else {
        fatalError("Signal handler word not initialized", handler_word_cell);
    }

    const ctx = vm.vm_asm.ctx;
    ctx.callstack_top = sp.*;
}

// Dispatch non-resumable signal (fault outside Factor code)
//
// This function modifies the ucontext's SP and PC, then RETURNS.
// When sigreturn restores the modified context, execution continues
// at the handler address on the main stack (not signal stack).
fn dispatchNonResumableSignal(vm: *vm_mod.FactorVM, sp: *Cell, pc: *Cell, handler: Cell, limit: Cell) void {
    const ctx = vm.vm_asm.ctx;

    const code_heap = vm.code orelse {
        fatalError("Signal without code heap", 0);
    };

    // Use the last saved callstack pointer instead of the current one
    var frame_top = ctx.callstack_top;
    const seg_start = ctx.callstack_seg.?.start;

    if (frame_top < seg_start) {
        // Callstack pointer is outside bounds, try to recover by stepping one frame
        const fault_pc = vm.signal_fault_pc;
        if (code_heap.codeBlockForAddress(fault_pc)) |block| {
            const frame_size = block.stackFrameSizeForAddress(fault_pc);
            std.debug.assert(frame_size <= std.math.maxInt(Cell) - frame_top);
            const frame_top_next = frame_top + frame_size;
            frame_top = frame_top_next;
        }
    }

    // Cut callstack down to shallowest frame that leaves room for handler
    if (frame_top >= seg_start) {
        var iteration: usize = 0;
        while (frame_top < ctx.callstack_bottom and frame_top < limit) {
            frame_top = code_heap.framePredecessor(frame_top);
            iteration += 1;
            if (iteration > 10000) break;
        }
    }

    ctx.callstack_top = frame_top;

    // CRITICAL: Modify the ucontext's SP and PC
    // When the signal handler returns, sigreturn will restore this modified context
    // and execution will continue at 'handler' with stack at 'frame_top'
    sp.* = frame_top;
    pc.* = handler;
}

fn initHandlerAddress() void {
    // No-op - address is passed through inline assembly input
}

const Arm64UnwindProbe = struct {
    fn entry() callconv(.naked) void {
        asm volatile (
            \\cmp x29, #0x123
            \\b.ne 1f
            \\cmp x30, #0x456
            \\b.ne 1f
            \\sub x0, sp, x1
            \\cmp x0, #16
            \\b.ne 1f
            \\mov x0, #0
            \\b 2f
            \\1: mov x0, #1
            \\2:
        );
        asm volatile (if (builtin.os.tag == .macos) "b __exit" else "b _exit");
    }
};

test "ARM64 error unwind restores the saved frame before entering Factor" {
    if (builtin.cpu.arch != .aarch64 or builtin.os.tag == .windows) return error.SkipZigTest;
    const pid = std.c.fork();
    try std.testing.expect(pid >= 0);
    if (pid == 0) {
        _ = std.c.alarm(10);
        const vm = vm_mod.FactorVM.init(std.heap.page_allocator) catch std.c._exit(2);
        vm.vm_asm.ctx = vm.newContext() catch std.c._exit(2);
        const to = vm.vm_asm.ctx.callstack_bottom - 16;
        @as(*Cell, @ptrFromInt(to)).* = 0x123;
        @as(*Cell, @ptrFromInt(to + 8)).* = 0x456;
        var word: layouts.Word align(layouts.data_alignment) = undefined;
        vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.unwind_native_frames_word)] = layouts.tag(layouts.Word, &word);
        var quot: layouts.Quotation align(layouts.data_alignment) = undefined;
        quot.entry_point = @intFromPtr(&Arm64UnwindProbe.entry);
        unwindNativeFrames(vm, layouts.tag(layouts.Quotation, &quot), to);
    }
    const status = try waitForChild(pid);
    try std.testing.expect(std.posix.W.IFEXITED(status));
    try std.testing.expectEqual(@as(u8, 0), std.posix.W.EXITSTATUS(status));
}

// This function raises a Factor-level error that Factor's error handling can catch,
// semantics to transfer control to Factor's error handler.
pub fn memory_signal_handler_impl() callconv(.c) void {
    const vm = g_current_vm orelse {
        fatalError("Memory signal handler without VM", 0);
    };

    if (safepoints.isSafepoint(vm, vm.signal_fault_addr)) {
        // Safepoint hit - handle profiler/FEP coordination. Only return when
        // dispatched via the resumable signal path; non-resumable safepoints
        // (e.g. near callstack limit) must raise callstack_overflow instead.
        handleSafepoint(vm, vm.signal_fault_pc);
        if (vm.signal_resumable) {
            return;
        }
        generalError(vm, .callstack_overflow, layouts.false_object, layouts.false_object);
    }

    // Determine error type while stack pointers still reflect the fault, then
    // repair stacks BEFORE allocating fault_addr_cell (fromUnsignedCell can
    // allocate a bignum and trigger GC).
    const error_type = addressToError(vm, vm.signal_fault_addr);
    vm.vm_asm.faulting_p = true;
    vm.vm_asm.ctx.fixStacks();
    vm.gc_off = false;
    const fault_addr_cell = math_mod.fromUnsignedCell(vm, vm.signal_fault_addr);
    generalError(vm, error_type, fault_addr_cell, layouts.false_object);
}

pub fn fp_signal_handler_impl() callconv(.c) void {
    const vm = g_current_vm orelse {
        fatalError("FP signal handler without VM", 0);
    };

    generalError(vm, .fp_trap, tagFixnum(vm.signal_fpu_status), layouts.false_object);
}

pub fn synchronous_signal_handler_impl() callconv(.c) void {
    const vm = g_current_vm orelse {
        fatalError("Sync signal handler without VM", 0);
    };

    // Windows exception codes (e.g. 0xC000001D) exceed 32-bit signed fixnums;
    // box via fromUnsignedCell (matching vm/errors.cpp).
    const sig_cell = math_mod.fromUnsignedCell(vm, vm.signal_number);
    generalError(vm, .signal, sig_cell, layouts.false_object);
}

// Handle safepoint (GC checkpoint)
fn handleSafepoint(vm: *vm_mod.FactorVM, pc: Cell) void {
    safepoints.handleSafepoint(vm, pc) catch |err| {
        fatalError("Failed to handle safepoint", @intFromError(err));
    };
}

// Convert memory address to error type
// This must check the guard pages, not just the usable segment!
fn addressToError(vm: *vm_mod.FactorVM, addr: Cell) VMError {
    if (addr == 0) return .memory;
    const ctx = vm.vm_asm.ctx;
    return ctx.addressToError(addr);
}

// Counter for generalError calls - used to detect infinite error loops.
// Atomic because generalError can be called from signal handlers.
var general_error_count: std.atomic.Value(u32) = std.atomic.Value(u32).init(0);

// Raise a general VM error
// This allocates memory and may trigger GC
pub fn generalError(vm: *vm_mod.FactorVM, error_type: VMError, arg1: Cell, arg2: Cell) noreturn {
    _ = general_error_count.fetchAdd(1, .monotonic);

    // Set faulting flag to prevent recursive faults
    vm.vm_asm.faulting_p = true;

    // If we had an underflow or overflow, stack pointers might be out of bounds
    // Fix them before allocating anything
    const ctx = vm.vm_asm.ctx;

    ctx.fixStacks();

    // If error was thrown during heap scan, re-enable GC
    vm.gc_off = false;

    // Check if error handler is set and we're not in GC
    const error_handler_quot = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.error_handler_quot)];

    if (!vm.current_gc_p.load(.monotonic) and error_handler_quot != layouts.false_object) {
        // Root arg1 and arg2 against GC - allotArray can trigger GC.
        // Ensure capacity because generalError can be called from deep JIT paths.
        var rooted_arg1 = arg1;
        var rooted_arg2 = arg2;
        vm.data_roots.ensureUnusedCapacity(vm.allocator, 2) catch {
            fatalError("Out of memory rooting error arguments", @backingInt(error_type));
        };
        vm.data_roots.appendAssumeCapacity(&rooted_arg1);
        vm.data_roots.appendAssumeCapacity(&rooted_arg2);

        // Allocate error object: 4-element array with [KERNEL_ERROR, error_type, arg1, arg2]
        const error_array = vm.allotArray(4, layouts.false_object) orelse {
            fatalError("Out of memory allocating error object", @backingInt(error_type));
        };

        // Fill in the error array elements (use rooted values in case GC moved them)
        const arr: *layouts.Array = @ptrFromInt(layouts.UNTAG(error_array));
        const arr_data = arr.data();
        arr_data[0] = tagFixnum(KERNEL_ERROR);
        arr_data[1] = tagFixnum(@backingInt(error_type));
        arr_data[2] = rooted_arg1;
        arr_data[3] = rooted_arg2;

        // Push error object to datastack
        ctx.push(error_array);

        // Clear data roots (we're about to unwind, so root references become invalid)
        vm.data_roots.clearRetainingCapacity();
        vm.code_roots.clearRetainingCapacity();
        vm.current_jit_count = 0;

        // Re-read error handler quotation from special_objects in case GC moved it
        // (allotUninitializedArray above can trigger GC which updates special_objects)
        const current_handler_quot = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.error_handler_quot)];

        // Unwind to Factor's error handler
        unwindNativeFrames(vm, current_handler_quot, ctx.callstack_top);
    } else {
        // Error during GC or before error handler is set - fatal error
        std.debug.print("You have triggered a bug in Factor. Please report.\n", .{});
        std.debug.print("error: {}\n", .{error_type});
        std.debug.print("arg 1: 0x{x}\n", .{arg1});
        std.debug.print("arg 2: 0x{x}\n", .{arg2});
        fatalError("Error before handler initialized or during GC", @backingInt(error_type));
    }
}

// Call the unwind-native-frames word to unwind C stack and jump to Factor error handler
fn unwindNativeFrames(vm: *vm_mod.FactorVM, quot: Cell, to: Cell) noreturn {
    // Get the unwind_native_frames_word from special objects
    const unwind_word_cell = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.unwind_native_frames_word)];

    if (!layouts.hasTag(unwind_word_cell, .word)) {
        fatalError("unwind_native_frames_word not initialized", unwind_word_cell);
    }

    // Get quotation entry point for the JMP
    const quot_ptr: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot));
    const quot_entry = quot_ptr.entry_point;

    std.debug.assert(quot_entry != 0);

    // Clear faulting_p BEFORE the jump
    vm.vm_asm.faulting_p = false;

    // Reset error counter since we successfully handled the error
    general_error_count.store(0, .monotonic);

    // We are about to jump into the Factor error handler (JIT code) on the
    // Factor callstack, abandoning every C frame between the fault and here.
    // Force the code heap executable AND reset the W^X writable-nesting depth
    // to 0: any jit_protect.Scope open at fault time (inlineCacheMiss /
    // lazyJitCompile / GC) lives in one of those abandoned frames, so its
    // `defer deinit()` will never run. Leaving the depth >0 would desync all
    // later Scope nesting and leave code pages writable, faulting the handler
    // (ERROR_MEMORY at a code address) into an error-recursion that ends in
    // `die`. No-op on non-W^X platforms (x86-64).
    @import("jit_protect.zig").resetForUnwind();

    // Do the unwind via inline asm
    const vm_asm_ptr = @intFromPtr(&vm.vm_asm);

    if (comptime builtin.cpu.arch == .x86_64) {
        // Explicit register constraints prevent LLVM from placing inputs
        // in r12-r15, which the asm overwrites before the jmp.
        // Use movq to specify 64-bit operand size explicitly.
        asm volatile (
            \\movq %%rsi, %%rsp
            \\movq %%rcx, %%r13
            \\movq (%%r13), %%r12
            \\movq 0x10(%%r12), %%r14
            \\movq 0x18(%%r12), %%r15
            \\jmp *%%rax
            :
            : [vm_asm] "{rcx}" (vm_asm_ptr),
              [entry] "{rax}" (quot_entry),
              [quot_in] "{rdi}" (quot),
              [to_in] "{rsi}" (to),
        );
    } else if (comptime builtin.cpu.arch == .aarch64) {
        // x86-64 has no dedicated trampoline/safepoint registers, so its unwind
        // only restores vm/ctx/ds/rs. arm64 keeps fixed VM addresses in dedicated
        // registers loaded once at Factor entry (cpu/arm/64 c-to-factor):
        //   X24=SAFEPOINT X25=TRAMPOLINE X26=TRAMPOLINE2 X27=CACHE-MISS X28=MEGA-HITS
        // The error handler uses them (e.g. `blr TRAMPOLINE`=x25 to call a
        // primitive). When we unwind into the handler from a fault that happened
        // in VM C code, these registers hold C-side garbage, so we MUST reload
        // them — otherwise the handler branches through a stale register into
        // non-code memory (observed: blr x25 -> __thread_vars, infinite fault).
        // Values match the RelocationContext used to relocate this code (vm.zig).
        const trampolines = @import("trampolines.zig");
        const c_api = @import("c_api.zig");
        const safepoint_val: Cell = if (vm.code) |c| c.safepoint_page else 0;
        const tramp_val: Cell = @intFromPtr(&trampolines.trampoline);
        const tramp2_val: Cell = @intFromPtr(&trampolines.trampoline2);
        const cachemiss_val: Cell = @intFromPtr(&c_api.inline_cache_miss);
        const megahits_val: Cell = @intFromPtr(&vm.dispatch_stats.megamorphic_cache_hits);
        // Match unwind-native-frames: restore FP/LR and pop the saved frame
        // before entering Factor, abandoning the native function's frame.
        // x16 (IP0 scratch) holds entry to avoid conflicts with x19-x22.
        asm volatile (
            \\mov sp, x1
            \\ldp x29, x30, [sp], #16
            \\mov x19, x2
            \\ldr x20, [x19]
            \\ldr x21, [x20, #0x10]
            \\ldr x22, [x20, #0x18]
            \\mov x24, x3
            \\mov x25, x4
            \\mov x26, x5
            \\mov x27, x6
            \\mov x28, x7
            \\br x16
            :
            : [vm_asm] "{x2}" (vm_asm_ptr),
              [entry] "{x16}" (quot_entry),
              [quot_in] "{x0}" (quot),
              [to_in] "{x1}" (to),
              [safepoint] "{x3}" (safepoint_val),
              [tramp] "{x4}" (tramp_val),
              [tramp2] "{x5}" (tramp2_val),
              [cachemiss] "{x6}" (cachemiss_val),
              [megahits] "{x7}" (megahits_val),
        );
    } else if (comptime builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
        // The unwind word restores the linked frame and every VM register.
        const unwind_word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(unwind_word_cell));
        asm volatile (
            \\mv s4, a2
            \\jr t0
            :
            : [vm_asm] "{a2}" (vm_asm_ptr),
              [entry] "{t0}" (unwind_word.entry_point),
              [quot_in] "{a0}" (quot),
              [to_in] "{a1}" (to),
        );
    } else @compileError("Unsupported architecture for unwindNativeFrames");

    // If we get here, something went wrong - the unwind word should never return
    abort();
}

// Helper functions - use layouts.tagFixnum for consistency
fn tagFixnum(n: anytype) Cell {
    return layouts.tagFixnum(@intCast(n));
}

fn restoreDefaultAbort() void {
    if (builtin.os.tag == .windows) return;
    const act = std.posix.Sigaction{
        .handler = .{ .handler = std.posix.SIG.DFL },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    sigactionInt(std.c.SIG.ABRT, &act, null);
}

pub fn abort() noreturn {
    restoreDefaultAbort();
    std.process.abort();
}

pub fn panic(msg: []const u8, first_trace_addr: ?usize) noreturn {
    restoreDefaultAbort();
    std.debug.defaultPanic(msg, first_trace_addr);
}

fn fatalError(msg: []const u8, value: Cell) noreturn {
    if (vm_mod.g_fatal_erroring_p) fatalErrorInFatalError();
    vm_mod.g_fatal_erroring_p = true;
    std.debug.print("fatal_error: {s}: 0x{x}\n", .{ msg, value });
    // Use _exit to avoid atexit handlers and re-triggering signal handlers
    std.c._exit(1);
}

fn fatalErrorInFatalError() noreturn {
    std.debug.print("fatal_error in fatal_error!\n", .{});
    std.c._exit(86);
}

fn exitOnAbort(_: std.posix.SIG) callconv(.c) void {
    std.c._exit(0);
}

fn waitForChild(pid: std.c.pid_t) !u32 {
    var status: c_int = 0;
    try std.testing.expectEqual(pid, std.c.waitpid(pid, &status, 0));
    return @bitCast(status);
}

test "the VM's abort is not caught by an installed SIGABRT handler" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const pid = std.c.fork();
    try std.testing.expect(pid >= 0);
    if (pid == 0) {
        const act = std.posix.Sigaction{
            .handler = .{ .handler = exitOnAbort },
            .mask = std.posix.sigemptyset(),
            .flags = 0,
        };
        sigactionInt(std.c.SIG.ABRT, &act, null);
        _ = std.c.alarm(10);
        abort();
    }
    const status = try waitForChild(pid);
    try std.testing.expect(std.posix.W.IFSIGNALED(status));
    try std.testing.expectEqual(@as(u32, @backingInt(std.posix.SIG.ABRT)), @as(u32, @backingInt(std.posix.W.TERMSIG(status))));
}

test "a fatal error raised while fatal erroring exits with status 86" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const pid = std.c.fork();
    try std.testing.expect(pid >= 0);
    if (pid == 0) {
        const dev_null = std.c.open("/dev/null", .{ .ACCMODE = .WRONLY });
        _ = std.c.dup2(dev_null, std.posix.STDERR_FILENO);
        _ = std.c.alarm(10);
        vm_mod.g_fatal_erroring_p = true;
        fatalError("fatal error while fatal erroring", 0);
    }
    const status = try waitForChild(pid);
    try std.testing.expect(std.posix.W.IFEXITED(status));
    try std.testing.expectEqual(@as(u8, 86), std.posix.W.EXITSTATUS(status));
}

const sigstksz: Cell = if (builtin.os.tag == .linux) std.os.linux.SIGSTKSZ else std.c.SIGSTKSZ;

fn signalStackSize(callstack_size: Cell) Cell {
    return @max(callstack_size, sigstksz);
}

test "signal stack is never smaller than SIGSTKSZ" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    try std.testing.expectEqual(sigstksz, signalStackSize(1024));
    try std.testing.expectEqual(@as(Cell, 1024 * 1024), signalStackSize(1024 * 1024));
    var seg = try @import("segments.zig").Segment.init(signalStackSize(16 * 1024), false);
    defer seg.deinit();
    var stack = std.posix.stack_t{
        .sp = @ptrFromInt(seg.start),
        .flags = 0,
        .size = @intCast(seg.size),
    };
    var old: std.posix.stack_t = undefined;
    try std.posix.sigaltstack(&stack, &old);
    try std.posix.sigaltstack(&old, null);
}

// Initialize signal handlers
pub fn initSignals(vm: *vm_mod.FactorVM) !void {
    setCurrentVM(vm);

    // Initialize handler addresses for naked wrappers
    initHandlerAddress();
    if (builtin.os.tag == .windows) return @import("windows_signals.zig").init(vm);

    // Create signal pipe for async signal delivery (uses io.zig helper)
    try io.initSignalPipe(vm);

    // NOTE: macOS hardware faults are handled entirely through the BSD signal
    // handlers below (SIGSEGV/SIGBUS/SIGILL/SIGFPE) running on the alternate
    // signal stack. There used to be a Mach exception path (mach_signal.zig),
    // but it never functioned on arm64 — its NEON thread-state struct was
    // mis-sized so thread_get_state always failed and every exception fell
    // through to BSD — so it was removed rather than kept as an illusory,
    // drift-prone second copy of the fault logic.

    // Allocate alternate signal stack
    vm.signal_callstack_seg = try @import("segments.zig").Segment.init(signalStackSize(vm.callstack_size), false);

    var signal_stack = std.posix.stack_t{
        .sp = @ptrFromInt(vm.signal_callstack_seg.?.start),
        .flags = 0,
        .size = @intCast(vm.signal_callstack_seg.?.size),
    };
    try std.posix.sigaltstack(&signal_stack, null);

    // Set up signal handlers using Zig std.posix API
    // On macOS, install both Unix signal handlers and Mach exceptions
    const use_unix_signals = true;
    if (use_unix_signals) {
        // Memory signals (SIGSEGV, SIGBUS, SIGTRAP)
        {
            const act = std.posix.Sigaction{
                .handler = .{ .sigaction = memorySignalHandler },
                .mask = std.posix.sigemptyset(),
                .flags = (std.posix.SA.SIGINFO | std.posix.SA.ONSTACK),
            };
            sigactionInt(std.c.SIG.SEGV, &act, null);
            sigactionInt(std.c.SIG.BUS, &act, null);
            sigactionInt(std.c.SIG.TRAP, &act, null);
        }

        // Floating point exception
        {
            const act = std.posix.Sigaction{
                .handler = .{ .sigaction = fpeSignalHandler },
                .mask = std.posix.sigemptyset(),
                .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
            };
            sigactionInt(std.c.SIG.FPE, &act, null);
        }

        // Synchronous signals (SIGILL, SIGABRT, SIGQUIT)
        {
            const act = std.posix.Sigaction{
                .handler = .{ .sigaction = synchronousSignalHandler },
                .mask = std.posix.sigemptyset(),
                .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
            };
            sigactionInt(std.c.SIG.ILL, &act, null);
            sigactionInt(std.c.SIG.ABRT, &act, null);
            sigactionInt(std.c.SIG.QUIT, &act, null);
        }
    }

    // FEP signal (SIGINT / Ctrl-C) - enters debugger
    {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = fepSignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
        };
        sigactionInt(std.c.SIG.INT, &act, null);
    }

    // Async signals (SIGTERM, SIGCHLD)
    {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = enqueueSignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
        };
        sigactionInt(std.c.SIG.TERM, &act, null);
        sigactionInt(std.c.SIG.CHLD, &act, null);
    }

    // Additional async signals (SIGWINCH, SIGUSR1, SIGCONT, SIGURG, SIGIO, SIGPROF, SIGVTALRM)
    {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = enqueueSignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
        };
        sigactionInt(std.c.SIG.WINCH, &act, null);
        sigactionInt(std.c.SIG.USR1, &act, null);
        sigactionInt(std.c.SIG.CONT, &act, null);
        sigactionInt(std.c.SIG.URG, &act, null);
        sigactionInt(std.c.SIG.IO, &act, null);
        sigactionInt(std.c.SIG.PROF, &act, null);
        sigactionInt(std.c.SIG.VTALRM, &act, null);
        // SIGINFO is macOS only
        if (builtin.os.tag == .macos) {
            sigactionInt(std.c.SIG.INFO, &act, null);
        }
    }

    // Sampling profiler (SIGALRM)
    {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = sampleSignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
        };
        sigactionInt(std.c.SIG.ALRM, &act, null);
    }

    // Ignore SIGPIPE and SIGUSR2
    // We don't use SA_IGN here because then the ignore action is inherited
    // by subprocesses, which we don't want. There is a unit test in
    // io.launcher.unix for this.
    // We send SIGUSR2 to the stdin_loop thread to interrupt it on FEP
    {
        const act = std.posix.Sigaction{
            .handler = .{ .sigaction = ignoreSignalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = std.c.SA.SIGINFO,
        };
        sigactionInt(std.c.SIG.PIPE, &act, null);
        sigactionInt(std.c.SIG.USR2, &act, null);
    }
}

// Set SIGINT to default handler (used while in factorbug debugger)
pub fn ignoreCtrlC() void {
    if (builtin.os.tag == .windows) return @import("windows_signals.zig").ignoreCtrlC();
    const act = std.posix.Sigaction{
        .handler = .{ .handler = std.c.SIG.DFL },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    sigactionInt(std.c.SIG.INT, &act, null);
}

// Re-register SIGINT handler for safepoint-based Ctrl-C (used when leaving factorbug)
pub fn handleCtrlC() void {
    if (builtin.os.tag == .windows) return @import("windows_signals.zig").handleCtrlC();
    const act = std.posix.Sigaction{
        .handler = .{ .sigaction = fepSignalHandler },
        .mask = std.posix.sigemptyset(),
        .flags = (std.c.SA.SIGINFO | std.c.SA.ONSTACK),
    };
    sigactionInt(std.c.SIG.INT, &act, null);
}

// Cleanup signal handlers
pub fn deinitSignals(vm: *vm_mod.FactorVM) void {
    if (builtin.os.tag == .windows) {
        @import("windows_signals.zig").deinit(vm);
        unregisterVmFromThread();
        return;
    }
    if (vm.signal_pipe_input != -1) {
        _ = std.c.close(vm.signal_pipe_input);
        vm.signal_pipe_input = -1;
    }
    if (vm.signal_pipe_output != -1) {
        _ = std.c.close(vm.signal_pipe_output);
        vm.signal_pipe_output = -1;
    }
    if (vm.signal_callstack_seg) |seg| {
        seg.deinit();
        vm.signal_callstack_seg = null;
    }

    unregisterVmFromThread();
}

test "Linux RISC-V signal context follows native glibc layout" {
    if (builtin.os.tag != .linux or (builtin.cpu.arch != .riscv32 and builtin.cpu.arch != .riscv64)) return error.SkipZigTest;
    const gregs_offset = @offsetOf(Linux_riscv_ucontext, "uc_mcontext");
    const fpregs_offset = gregs_offset + @offsetOf(Linux_riscv_mcontext, "fpregs");
    try std.testing.expectEqual(@as(usize, if (@sizeOf(Cell) == 4) 160 else 176), gregs_offset);
    try std.testing.expectEqual(@as(usize, if (@sizeOf(Cell) == 4) 288 else 432), fpregs_offset);
    try std.testing.expectEqual(@as(usize, if (@sizeOf(Cell) == 4) 816 else 960), @sizeOf(Linux_riscv_ucontext));
    var context = std.mem.zeroes(Linux_riscv_ucontext);
    context.uc_mcontext.gregs[0] = 0x12345678;
    context.uc_mcontext.gregs[2] = 0x87654320;
    std.mem.writeInt(u32, context.uc_mcontext.fpregs[256..][0..4], 0x9f, .little);
    try std.testing.expectEqual(@as(Cell, 0x12345678), getProgramCounter(&context).*);
    try std.testing.expectEqual(@as(Cell, 0x87654320), getStackPointer(&context).*);
    try std.testing.expectEqual(@as(u32, 0x9f), getFPUStatus(&context));
    clearFPUStatus(&context);
    try std.testing.expectEqual(@as(u32, 0x80), getFPUStatus(&context));
}
