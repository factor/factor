const builtin = @import("builtin");

pub const Arch = enum {
    x86,
    x86_64,
    aarch64,
    riscv64,
    riscv32,
    unsupported,

    pub fn current() Arch {
        return switch (builtin.cpu.arch) {
            .x86 => .x86,
            .x86_64 => .x86_64,
            .aarch64 => .aarch64,
            .riscv64 => .riscv64,
            .riscv32 => .riscv32,
            else => .unsupported,
        };
    }

    /// True for any x86 family (32-bit or 64-bit).
    pub fn isX86Family(arch: Arch) bool {
        return arch == .x86 or arch == .x86_64;
    }
};
