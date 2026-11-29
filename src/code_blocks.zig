const std = @import("std");
const platform = @import("platform.zig");
const builtin = @import("builtin");

const alien = @import("primitives/alien.zig");
const icache = @import("icache.zig");
const layouts = @import("layouts.zig");
const riscv = @import("riscv.zig");
const trampolines = @import("trampolines.zig");

const Cell = layouts.Cell;

pub const GcInfo = extern struct {
    gc_root_count: u32,
    derived_root_count: u32,
    return_address_count: u32,

    const Self = @This();

    pub fn callsiteBitmapSize(self: *const Self) u32 {
        return self.gc_root_count;
    }

    pub fn totalBitmapSize(self: *const Self) u32 {
        return self.return_address_count * self.callsiteBitmapSize();
    }

    pub fn totalBitmapBytes(self: *const Self) u32 {
        return (self.totalBitmapSize() + 7) / 8;
    }

    pub fn returnAddresses(self: *const Self) [*]const u32 {
        const ptr: [*]const u32 = @ptrCast(self);
        return ptr - self.return_address_count;
    }

    pub fn basePointerMap(self: *const Self) [*]const u32 {
        const ret_addrs = self.returnAddresses();
        return ret_addrs - (self.return_address_count * self.derived_root_count);
    }

    pub fn gcInfoBitmap(self: *const Self) [*]const u8 {
        const base_ptr_map = self.basePointerMap();
        const bytes: [*]const u8 = @ptrCast(base_ptr_map);
        return bytes - self.totalBitmapBytes();
    }

    pub fn callsiteGcRoots(self: *const Self, index: u32) u32 {
        return index * self.gc_root_count;
    }

    pub fn lookupBasePointer(self: *const Self, index: u32, derived_root: u32) u32 {
        const map = self.basePointerMap();
        return map[index * self.derived_root_count + derived_root];
    }

    pub fn returnAddressIndex(self: *const Self, return_address: u32) ?u32 {
        const ret_addrs = self.returnAddresses();
        for (0..self.return_address_count) |i| {
            if (return_address == ret_addrs[i]) {
                return @intCast(i);
            }
        }
        return null;
    }
};

pub fn isBitmapSet(bitmap: [*]const u8, index: u32) bool {
    const byte_index = index / 8;
    const bit_index: u3 = @intCast(index % 8);
    return (bitmap[byte_index] & (@as(u8, 1) << bit_index)) != 0;
}

pub const CodeBlockType = enum(u2) {
    unoptimized = 0, // Non-optimized (quick compile)
    optimized = 1, // Optimized by Factor compiler
    pic = 2, // Polymorphic inline cache
};

pub const code_block_size_max: Cell = 0xFFFFF0;
pub const stack_frame_size_max: Cell = (~@as(Cell, 0) >> 24) << 4;
pub const code_length_max: Cell = code_block_size_max - @sizeOf(CodeBlock);

pub const CodeBlock = extern struct {
    header: Cell,
    owner: Cell, // Tagged pointer: word, quotation, or f
    parameters: Cell, // Tagged array of call parameters
    relocation: Cell, // Tagged byte-array of relocation entries

    const Self = @This();

    pub fn isFree(self: *const Self) bool {
        return (self.header & 1) == 1;
    }

    pub fn blockType(self: *const Self) CodeBlockType {
        return @fromBackingInt(@intCast(@as(u2, @truncate((self.header >> 1) & 3))));
    }

    pub fn size(self: *const Self) Cell {
        if (self.isFree()) {
            return self.header & ~@as(Cell, 7);
        }
        return (self.header & 0xFFFFF8);
    }

    pub fn stackFrameSize(self: *const Self) Cell {
        if (self.isFree()) {
            return 0;
        }
        return (self.header >> 20) & ~@as(Cell, 0xF);
    }

    pub fn stackFrameSizeForAddress(self: *const Self, addr: Cell) Cell {
        const natural_frame_size = self.stackFrameSize();

        if (natural_frame_size == 0 or addr == self.entryPoint()) {
            return Self.LEAF_FRAME_SIZE;
        }
        return natural_frame_size;
    }

    pub fn entryPoint(self: *const Self) Cell {
        std.debug.assert(!self.isFree());
        return @intFromPtr(self) + @sizeOf(Self);
    }

    pub fn codeStart(self: *const Self) [*]u8 {
        const base: [*]u8 = @ptrCast(@constCast(self));
        return base + @sizeOf(Self);
    }

    pub fn codeSize(self: *const Self) Cell {
        return self.size() - @sizeOf(Self);
    }

    pub fn initialize(self: *Self, block_type: CodeBlockType, total_size: Cell, frame_size: Cell) void {
        std.debug.assert(total_size >= @sizeOf(Self));
        std.debug.assert(total_size % 8 == 0);
        std.debug.assert(frame_size % 16 == 0);
        std.debug.assert(frame_size <= stack_frame_size_max);
        const type_bits = @as(Cell, @backingInt(block_type)) << 1;
        const size_bits = total_size & 0xFFFFF8;
        const frame_bits = frame_size << 20;
        self.header = type_bits | size_bits | frame_bits;
        self.owner = layouts.false_object;
        self.parameters = layouts.false_object;
        self.relocation = layouts.false_object;
    }

    pub fn setStackFrameSize(self: *Self, frame_size: Cell) void {
        std.debug.assert(self.size() < 0xFFFFFF);
        std.debug.assert(!self.isFree());
        std.debug.assert(frame_size % 16 == 0);
        std.debug.assert(frame_size <= stack_frame_size_max);
        self.header = (self.header & 0xFFFFFF) | (frame_size << 20);
    }

    pub fn setType(self: *Self, block_type: CodeBlockType) void {
        self.header = (self.header & ~@as(Cell, 0x7)) | (@as(Cell, @backingInt(block_type)) << 1);
    }

    pub fn markFree(self: *Self, total_size: Cell) void {
        self.header = (total_size & ~@as(Cell, 7)) | 1;
    }

    pub fn flushIcache(self: *const Self) void {
        icache.flushICache(self.entryPoint(), self.codeSize());
    }

    pub fn isPic(self: *const Self) bool {
        return self.blockType() == .pic;
    }

    pub fn blockGcInfo(self: *const Self) ?*const GcInfo {
        if (self.isFree()) return null;
        const block_size = self.size();
        if (block_size < @sizeOf(GcInfo)) return null;

        const block_addr: [*]const u8 = @ptrCast(self);
        const gc_info_addr = block_addr + block_size - @sizeOf(GcInfo);
        return @ptrCast(@alignCast(gc_info_addr));
    }

    pub fn offset(self: *const Self, addr: Cell) Cell {
        return addr - self.entryPoint();
    }

    pub const LEAF_FRAME_SIZE: Cell = 16;

    pub fn ownerQuot(self: *const Self) Cell {
        if (self.blockType() != .optimized and layouts.hasTag(self.owner, .word)) {
            const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(self.owner));
            return word.def;
        }
        return self.owner;
    }

    pub fn scan(self: *const Self, vm: *@import("vm.zig").FactorVM, addr: Cell) Cell {
        if (self.blockType() != .unoptimized) {
            return layouts.tagFixnum(-1);
        }

        var ptr = self.owner;
        if (layouts.hasTag(ptr, .word)) {
            const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(ptr));
            ptr = word.def;
        }

        if (!layouts.hasTag(ptr, .quotation)) {
            return layouts.tagFixnum(-1);
        }

        const ofs = self.offset(addr);
        return layouts.tagFixnum(quotCodeOffsetToScan(vm, ptr, ofs));
    }

    // Map a code offset to a quotation array index without heap allocations,
    // stopping as soon as the target offset is reached.
    fn quotCodeOffsetToScan(vm: *@import("vm.zig").FactorVM, quot_cell: Cell, offset_val: Cell) layouts.Fixnum {
        const objects_mod = @import("objects.zig");
        if (!layouts.hasTag(quot_cell, .quotation)) return -1;
        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
        if (quot.array == layouts.false_object or !layouts.hasTag(quot.array, .array)) return -1;
        const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(quot.array));
        const len = layouts.untagFixnumUnsigned(arr.capacity);
        const elems = arr.data();
        const special = &vm.vm_asm.special_objects;

        const jit_if_word = special[@backingInt(objects_mod.SpecialObject.jit_if_word)];
        const jit_primitive_word = special[@backingInt(objects_mod.SpecialObject.jit_primitive_word)];
        const jit_dip_word = special[@backingInt(objects_mod.SpecialObject.jit_dip_word)];
        const jit_2dip_word = special[@backingInt(objects_mod.SpecialObject.jit_2dip_word)];
        const jit_3dip_word = special[@backingInt(objects_mod.SpecialObject.jit_3dip_word)];
        const jit_declare_word = special[@backingInt(objects_mod.SpecialObject.jit_declare_word)];
        const mega_lookup_word = special[@backingInt(objects_mod.SpecialObject.mega_lookup_word)];
        const sig_word = special[@backingInt(objects_mod.SpecialObject.signal_handler_word)];
        const leaf_sig_word = special[@backingInt(objects_mod.SpecialObject.leaf_signal_handler_word)];
        const unwind_word = special[@backingInt(objects_mod.SpecialObject.unwind_native_frames_word)];
        const pic_miss_word = special[@backingInt(objects_mod.SpecialObject.pic_miss_resume_word)];

        var stack_frame = true;
        for (0..len) |k| {
            const obj = elems[k];
            const tag = layouts.typeTag(obj);
            if (tag == .word and (obj == sig_word or obj == leaf_sig_word or obj == unwind_word or obj == pic_miss_word)) {
                stack_frame = false;
                break;
            }
            if (tag == .array and (k + 4) <= len and
                layouts.hasTag(elems[k + 1], .fixnum) and
                layouts.hasTag(elems[k + 2], .array) and
                elems[k + 3] == mega_lookup_word)
            {
                stack_frame = false;
                break;
            }
        }

        const Stepper = struct {
            offset: u64,
            position: i64 = 0,

            inline fn advanceTemplate(self: *@This(), tmpl_cell: Cell) bool {
                if (tmpl_cell == layouts.false_object) return false;
                const tmpl: *const layouts.Array = @ptrFromInt(layouts.UNTAG(tmpl_cell));
                if (layouts.untagFixnumUnsigned(tmpl.capacity) < 2) return false;
                const code_cell = tmpl.data()[1];
                if (code_cell == layouts.false_object or !layouts.hasTag(code_cell, .byte_array)) return false;
                const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(code_cell));
                const tmpl_size = layouts.untagFixnumUnsigned(ba.capacity);
                if (self.offset == 0) {
                    self.position -= 1;
                    return true;
                }
                if (self.offset < tmpl_size) {
                    self.position += 1;
                    return true;
                }
                self.offset -= tmpl_size;
                return false;
            }
        };

        var st = Stepper{ .offset = offset_val };
        const tmpl_safepoint = special[@backingInt(objects_mod.SpecialObject.jit_safepoint)];
        const tmpl_prolog = special[@backingInt(objects_mod.SpecialObject.jit_prolog)];
        const tmpl_epilog = special[@backingInt(objects_mod.SpecialObject.jit_epilog)];
        const tmpl_push = special[@backingInt(objects_mod.SpecialObject.jit_push_literal)];

        if (stack_frame) {
            if (st.advanceTemplate(tmpl_safepoint) or st.advanceTemplate(tmpl_prolog))
                return @intCast(st.position);
        }

        var tail_call = false;
        var i: Cell = 0;
        while (i < len) : (i += 1) {
            st.position = @intCast(i);
            const obj = elems[i];
            switch (layouts.typeTag(obj)) {
                .word => {
                    const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(obj));
                    if (word.subprimitive != layouts.false_object) {
                        const ct: *const layouts.Array = @ptrFromInt(layouts.UNTAG(word.subprimitive));
                        const cap = layouts.untagFixnumUnsigned(ct.capacity);
                        if (cap >= 3) {
                            const ct_data = ct.data();
                            if (st.advanceTemplate(ct_data[2])) return @intCast(st.position);
                            if (cap == 5) {
                                if (i == len - 1) {
                                    if (stack_frame and st.advanceTemplate(tmpl_epilog)) return @intCast(st.position);
                                    if (st.advanceTemplate(ct_data[4])) return @intCast(st.position);
                                    tail_call = true;
                                } else {
                                    if (st.advanceTemplate(ct_data[3])) return @intCast(st.position);
                                }
                            }
                        }
                    } else if (i == len - 1) {
                        if (stack_frame and (st.advanceTemplate(tmpl_safepoint) or st.advanceTemplate(tmpl_epilog)))
                            return @intCast(st.position);
                        tail_call = true;
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_word_jump)]))
                            return @intCast(st.position);
                    } else {
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_word_call)]))
                            return @intCast(st.position);
                    }
                },
                .wrapper => {
                    if (st.advanceTemplate(tmpl_push)) return @intCast(st.position);
                },
                .byte_array => {
                    if ((i + 2) <= len and elems[i + 1] == jit_primitive_word) {
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_primitive)]))
                            return @intCast(st.position);
                        i += 1;
                    } else {
                        if (st.advanceTemplate(tmpl_push)) return @intCast(st.position);
                    }
                },
                .quotation => {
                    if ((i + 3) == len and layouts.hasTag(elems[i + 1], .quotation) and elems[i + 2] == jit_if_word) {
                        if (stack_frame and (st.advanceTemplate(tmpl_safepoint) or st.advanceTemplate(tmpl_epilog)))
                            return @intCast(st.position);
                        tail_call = true;
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_if)]))
                            return @intCast(st.position);
                        i += 2;
                    } else if ((i + 2) <= len and elems[i + 1] == jit_dip_word) {
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_dip)]))
                            return @intCast(st.position);
                        i += 1;
                    } else if ((i + 2) <= len and elems[i + 1] == jit_2dip_word) {
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_2dip)]))
                            return @intCast(st.position);
                        i += 1;
                    } else if ((i + 2) <= len and elems[i + 1] == jit_3dip_word) {
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_3dip)]))
                            return @intCast(st.position);
                        i += 1;
                    } else {
                        if (st.advanceTemplate(tmpl_push)) return @intCast(st.position);
                    }
                },
                .array => {
                    if ((i + 4) <= len and
                        layouts.hasTag(elems[i + 1], .fixnum) and
                        layouts.hasTag(elems[i + 2], .array) and
                        elems[i + 3] == mega_lookup_word)
                    {
                        tail_call = true;
                        if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.pic_load)]) or
                            st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.mega_lookup)]) or
                            st.advanceTemplate(tmpl_prolog) or
                            st.advanceTemplate(tmpl_push) or
                            st.advanceTemplate(tmpl_push) or
                            st.advanceTemplate(tmpl_push) or
                            st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_word_call)]) or
                            st.advanceTemplate(tmpl_epilog) or
                            st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_execute)]))
                            return @intCast(st.position);
                        i += 3;
                    } else if ((i + 2) <= len and elems[i + 1] == jit_declare_word) {
                        i += 1;
                    } else {
                        if (st.advanceTemplate(tmpl_push)) return @intCast(st.position);
                    }
                },
                else => {
                    if (st.advanceTemplate(tmpl_push)) return @intCast(st.position);
                },
            }
        }

        if (!tail_call) {
            st.position = @intCast(len);
            if (stack_frame and (st.advanceTemplate(tmpl_safepoint) or st.advanceTemplate(tmpl_epilog)))
                return @intCast(st.position);
            if (st.advanceTemplate(special[@backingInt(objects_mod.SpecialObject.jit_return)]))
                return @intCast(st.position);
        }

        return @intCast(st.position);
    }

    pub fn fromAddress(addr: Cell) *Self {
        return @ptrFromInt(addr);
    }
};

pub const RelocationType = enum(u4) {
    dlsym = 0, // External C symbol
    entry_point = 1, // Word/quotation entry point
    entry_point_pic = 2, // Word PIC entry point
    entry_point_pic_tail = 3, // Word tail-call PIC entry
    here = 4, // Current offset in code
    this = 5, // Current code block
    literal = 6, // Data heap literal
    untagged = 7, // Untagged fixnum literal
    megamorphic_cache_hits = 8, // Dispatch stats address
    vm = 9, // VM object pointer
    cards_offset = 10, // GC write barrier offset
    decks_offset = 11, // GC write barrier offset
    trampoline = 12, // Trampoline (ARM64 only)
    trampoline2 = 13, // Trampoline2 (ARM64 only)
    inline_cache_miss = 14, // Inline cache miss function
    safepoint = 15, // Safepoint page address
};

pub const RelocationClass = enum(u4) {
    absolute_cell = 0, // Full pointer
    absolute = 1, // 4-byte absolute
    relative = 2, // 4-byte relative (for CALL/JMP)
    relative_arm_b = 3, // ARM branch
    relative_arm_b_cond_ldr = 4, // ARM B.cond or LDR (literal)
    absolute_arm_ldur = 5, // ARM LDUR
    absolute_arm_cmp = 6, // ARM CMP
    relative_riscv = 7,
    relative_riscv_jal = 8,
    relative_riscv_branch = 9,
    absolute_2 = 10, // 2-byte absolute
    absolute_1 = 11, // 1-byte absolute
    absolute_riscv_i = 12,
    absolute_riscv_li = 13,
    _reserved14 = 14,
    _reserved15 = 15,
};

pub const rel_arm_b_mask: u32 = 0x03ffffff;
pub const rel_arm_b_cond_ldr_mask: u32 = 0x00ffffe0;
pub const rel_arm_ldur_mask: u32 = 0x001ff000;
pub const rel_arm_cmp_mask: u32 = 0x003ffc00;

pub const RelocationEntry = extern struct {
    value: u32,

    pub fn getType(self: RelocationEntry) RelocationType {
        return @fromBackingInt(@intCast(@as(u4, @truncate((self.value & 0xF0000000) >> 28))));
    }

    pub fn getClass(self: RelocationEntry) RelocationClass {
        return @fromBackingInt(@intCast(@as(u4, @truncate((self.value & 0x0F000000) >> 24))));
    }

    pub fn getOffset(self: RelocationEntry) u24 {
        return @truncate(self.value & 0x00FFFFFF);
    }

    pub fn init(rel_type: RelocationType, rel_class: RelocationClass, offset: u24) RelocationEntry {
        return RelocationEntry{
            .value = (@as(u32, @backingInt(rel_type)) << 28) |
                (@as(u32, @backingInt(rel_class)) << 24) |
                @as(u32, offset),
        };
    }

    pub fn numberOfParameters(self: RelocationEntry) u32 {
        return switch (self.getType()) {
            .vm => 1,
            .dlsym => 2,
            .entry_point, .entry_point_pic, .entry_point_pic_tail, .literal, .here, .untagged, .this, .megamorphic_cache_hits, .cards_offset, .decks_offset, .inline_cache_miss, .safepoint, .trampoline, .trampoline2 => 0,
        };
    }
};

pub const CodeBlockScanFlags = struct {
    has_literals: bool = false,
    has_code_ptrs: bool = false,
};

pub const LiteralRelocationSite = struct {
    rel: RelocationEntry,
    param_index: u32,
};

pub fn scanRelocationFlags(block: *const CodeBlock) CodeBlockScanFlags {
    var flags = CodeBlockScanFlags{};

    if (block.relocation == layouts.false_object) return flags;
    if (!layouts.hasTag(block.relocation, .byte_array)) return flags;

    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
    const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
    if (reloc_cap == 0) return flags;

    const reloc_data = reloc_ba.data();
    const reloc_count = reloc_cap / @sizeOf(RelocationEntry);

    for (0..reloc_count) |i| {
        const entry_ptr: *const RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(RelocationEntry)));
        switch (entry_ptr.getType()) {
            .literal => flags.has_literals = true,
            .entry_point, .entry_point_pic, .entry_point_pic_tail => flags.has_code_ptrs = true,
            else => {},
        }
        if (flags.has_literals and flags.has_code_ptrs) break;
    }

    return flags;
}

pub fn collectLiteralRelocationSites(
    block: *const CodeBlock,
    out: *std.ArrayListUnmanaged(LiteralRelocationSite),
    allocator: std.mem.Allocator,
) !void {
    out.clearRetainingCapacity();

    if (block.relocation == layouts.false_object) return;
    if (!layouts.hasTag(block.relocation, .byte_array)) return;

    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
    const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
    if (reloc_cap == 0) return;

    const reloc_data = reloc_ba.data();
    const reloc_count = reloc_cap / @sizeOf(RelocationEntry);

    var literal_count: usize = 0;
    for (0..reloc_count) |i| {
        const entry_ptr: *const RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(RelocationEntry)));
        if (entry_ptr.getType() == .literal) literal_count += 1;
    }
    if (literal_count == 0) return;

    try out.ensureTotalCapacity(allocator, literal_count);

    var param_index: u32 = 0;
    for (0..reloc_count) |i| {
        const entry_ptr: *const RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(RelocationEntry)));
        const entry = entry_ptr.*;
        const rel_type = entry.getType();

        if (rel_type == .literal) {
            out.appendAssumeCapacity(.{
                .rel = entry,
                .param_index = param_index,
            });
        }

        switch (rel_type) {
            .vm => param_index += 1,
            .dlsym => param_index += 2,
            else => {},
        }
    }
}

pub const InstructionOperand = struct {
    rel: RelocationEntry,
    compiled: *CodeBlock,
    index: Cell, // Index into parameters array (for external relocations)
    pointer: Cell, // Pointer to instruction location

    const Self = @This();

    pub fn init(rel: RelocationEntry, compiled: *CodeBlock, index: Cell) Self {
        return Self{
            .rel = rel,
            .compiled = compiled,
            .index = index,
            .pointer = compiled.entryPoint() + rel.getOffset(),
        };
    }

    // Image relocation has an instruction address before its code block moves.
    pub fn atPointer(pointer: Cell, rel_class: RelocationClass) Self {
        return .{
            .rel = RelocationEntry.init(.here, rel_class, 0),
            .compiled = undefined,
            .index = 0,
            .pointer = pointer,
        };
    }

    fn loadValueMasked(self: *const Self, msb: u5, lsb: u5, scaling: u5) layouts.Fixnum {
        const ptr: *align(1) const i32 = @ptrFromInt(self.pointer - @sizeOf(u32));
        const value = ptr.*;

        const shifted = value << (31 - msb);
        const extracted: i32 = shifted >> (31 - msb + lsb);

        return @as(layouts.Fixnum, extracted) << scaling;
    }

    pub fn loadValue(self: *const Self) layouts.Fixnum {
        return switch (self.rel.getClass()) {
            .absolute_cell => @bitCast(@as(*align(1) const Cell, @ptrFromInt(self.pointer - @sizeOf(Cell))).*),
            .absolute => @bitCast(@as(Cell, @as(*align(1) const u32, @ptrFromInt(self.pointer - @sizeOf(u32))).*)),
            .absolute_2 => @as(*align(1) const u16, @ptrFromInt(self.pointer - @sizeOf(u16))).*,
            .absolute_1 => @as(*const u8, @ptrFromInt(self.pointer - @sizeOf(u8))).*, // u8 always aligned
            .relative => blk: {
                const offset: i32 = @as(*align(1) const i32, @ptrFromInt(self.pointer - @sizeOf(i32))).*;
                break :blk @as(layouts.Fixnum, offset) +% @as(layouts.Fixnum, @bitCast(self.pointer));
            },
            .relative_arm_b => blk: {
                const masked = self.loadValueMasked(25, 0, 2);
                break :blk masked +% @as(layouts.Fixnum, @bitCast(self.pointer)) -% 4;
            },
            .relative_arm_b_cond_ldr => blk: {
                const masked = self.loadValueMasked(23, 5, 2);
                break :blk masked +% @as(layouts.Fixnum, @bitCast(self.pointer)) -% 4;
            },
            .absolute_arm_ldur => self.loadValueMasked(20, 12, 0),
            .absolute_arm_cmp => self.loadValueMasked(21, 10, 0) & 0xfff,
            .relative_riscv => @as(layouts.Fixnum, @truncate(riscv.pairDisplacement(@ptrFromInt(self.pointer - 8)))) +% @as(layouts.Fixnum, @bitCast(self.pointer)) -% 8,
            .relative_riscv_jal => @as(layouts.Fixnum, @truncate(riscv.jalDisplacement(@as(*align(1) const u32, @ptrFromInt(self.pointer - 4)).*))) +% @as(layouts.Fixnum, @bitCast(self.pointer)) -% 4,
            .relative_riscv_branch => @as(layouts.Fixnum, @truncate(riscv.branchDisplacement(@as(*align(1) const u32, @ptrFromInt(self.pointer - 4)).*))) +% @as(layouts.Fixnum, @bitCast(self.pointer)) -% 4,
            .absolute_riscv_i => @intCast(riscv.signedField(@as(*align(1) const u32, @ptrFromInt(self.pointer - 4)).* >> 20, 12)),
            .absolute_riscv_li => if (builtin.cpu.arch == .riscv32) @bitCast(riscv.loadLiteral32(@ptrFromInt(self.pointer - 8))) else @bitCast(riscv.loadLiteral(@ptrFromInt(self.pointer - 32))),
            ._reserved14, ._reserved15 => {
                std.debug.print("[RELOC] FATAL: invalid relocation class {} in entry raw=0x{x} pointer=0x{x}\n", .{
                    @backingInt(self.rel.getClass()), self.rel.value, self.pointer,
                });
                unreachable;
            },
        };
    }

    pub fn loadValueRelative(self: *const Self, relative_to: Cell) layouts.Fixnum {
        return switch (self.rel.getClass()) {
            .absolute_cell => @bitCast(@as(*align(1) const Cell, @ptrFromInt(self.pointer - @sizeOf(Cell))).*),
            .absolute => @bitCast(@as(Cell, @as(*align(1) const u32, @ptrFromInt(self.pointer - @sizeOf(u32))).*)),
            .absolute_2 => @as(*align(1) const u16, @ptrFromInt(self.pointer - @sizeOf(u16))).*,
            .absolute_1 => @as(*const u8, @ptrFromInt(self.pointer - @sizeOf(u8))).*, // u8 always aligned
            .relative => blk: {
                const offset: i32 = @as(*align(1) const i32, @ptrFromInt(self.pointer - @sizeOf(i32))).*;
                break :blk @as(layouts.Fixnum, offset) +% @as(layouts.Fixnum, @bitCast(relative_to));
            },
            .relative_arm_b => blk: {
                const masked = self.loadValueMasked(25, 0, 2);
                break :blk masked +% @as(layouts.Fixnum, @bitCast(relative_to)) -% 4;
            },
            .relative_arm_b_cond_ldr => blk: {
                const masked = self.loadValueMasked(23, 5, 2);
                break :blk masked +% @as(layouts.Fixnum, @bitCast(relative_to)) -% 4;
            },
            .absolute_arm_ldur => self.loadValueMasked(20, 12, 0),
            .absolute_arm_cmp => self.loadValueMasked(21, 10, 0) & 0xfff,
            .relative_riscv => @as(layouts.Fixnum, @truncate(riscv.pairDisplacement(@ptrFromInt(self.pointer - 8)))) +% @as(layouts.Fixnum, @bitCast(relative_to)) -% 8,
            .relative_riscv_jal => @as(layouts.Fixnum, @truncate(riscv.jalDisplacement(@as(*align(1) const u32, @ptrFromInt(self.pointer - 4)).*))) +% @as(layouts.Fixnum, @bitCast(relative_to)) -% 4,
            .relative_riscv_branch => @as(layouts.Fixnum, @truncate(riscv.branchDisplacement(@as(*align(1) const u32, @ptrFromInt(self.pointer - 4)).*))) +% @as(layouts.Fixnum, @bitCast(relative_to)) -% 4,
            .absolute_riscv_i => @intCast(riscv.signedField(@as(*align(1) const u32, @ptrFromInt(self.pointer - 4)).* >> 20, 12)),
            .absolute_riscv_li => if (builtin.cpu.arch == .riscv32) @bitCast(riscv.loadLiteral32(@ptrFromInt(self.pointer - 8))) else @bitCast(riscv.loadLiteral(@ptrFromInt(self.pointer - 32))),
            ._reserved14, ._reserved15 => {
                std.debug.print("[RELOC] FATAL: invalid relocation class {} in entry raw=0x{x} relative_to=0x{x}\n", .{
                    @backingInt(self.rel.getClass()), self.rel.value, relative_to,
                });
                unreachable;
            },
        };
    }

    fn storeValueMasked(self: *Self, value: layouts.Fixnum, mask: u32, lsb: u5, scaling: u5) void {
        const ptr: *align(1) u32 = @ptrFromInt(self.pointer - @sizeOf(u32));
        const old = ptr.*;

        const shifted_value: u32 = @truncate(@as(u64, @bitCast(@as(i64, value >> scaling))));
        const positioned = (shifted_value << lsb) & mask;

        ptr.* = (old & ~mask) | positioned;
    }

    pub fn storeValue(self: *Self, absolute_value: layouts.Fixnum) void {
        const relative_value = absolute_value -% @as(layouts.Fixnum, @bitCast(self.pointer));

        switch (self.rel.getClass()) {
            .absolute_cell => {
                const ptr: *align(1) Cell = @ptrFromInt(self.pointer - @sizeOf(Cell));
                ptr.* = @bitCast(absolute_value);
            },
            .absolute => {
                const ptr: *align(1) u32 = @ptrFromInt(self.pointer - @sizeOf(u32));
                ptr.* = @truncate(@as(u64, @bitCast(@as(i64, absolute_value))));
            },
            .absolute_2 => {
                const ptr: *align(1) u16 = @ptrFromInt(self.pointer - @sizeOf(u16));
                ptr.* = @truncate(@as(u64, @bitCast(@as(i64, absolute_value))));
            },
            .absolute_1 => {
                const ptr: *u8 = @ptrFromInt(self.pointer - @sizeOf(u8)); // u8 always aligned
                ptr.* = @truncate(@as(u64, @bitCast(@as(i64, absolute_value))));
            },
            .relative => {
                const ptr: *align(1) i32 = @ptrFromInt(self.pointer - @sizeOf(i32));
                ptr.* = @truncate(relative_value);
            },
            .relative_arm_b => {
                const adjusted = relative_value + 4;
                std.debug.assert(adjusted < 0x8000000);
                std.debug.assert(adjusted >= -0x8000000);
                std.debug.assert((adjusted & 3) == 0);

                self.storeValueMasked(adjusted, rel_arm_b_mask, 0, 2);
            },
            .relative_arm_b_cond_ldr => {
                const adjusted = relative_value + 4;
                std.debug.assert(adjusted < 0x100000);
                std.debug.assert(adjusted >= -0x100000);
                std.debug.assert((adjusted & 3) == 0);

                self.storeValueMasked(adjusted, rel_arm_b_cond_ldr_mask, 5, 2);
            },
            .absolute_arm_ldur => {
                std.debug.assert(absolute_value >= -256);
                std.debug.assert(absolute_value <= 255);

                self.storeValueMasked(absolute_value, rel_arm_ldur_mask, 12, 0);
            },
            .absolute_arm_cmp => {
                std.debug.assert(absolute_value >= 0);
                std.debug.assert(absolute_value <= 4095);

                self.storeValueMasked(absolute_value, rel_arm_cmp_mask, 10, 0);
            },
            .relative_riscv => if (builtin.cpu.arch == .riscv32) riscv.storePair32(@ptrFromInt(self.pointer - 8), @bitCast(relative_value +% 8)) else riscv.storePair(@ptrFromInt(self.pointer - 8), relative_value + 8),
            .relative_riscv_jal => {
                const p: *align(1) u32 = @ptrFromInt(self.pointer - 4);
                p.* = (p.* & 0xfff) | riscv.jalBits(relative_value + 4);
            },
            .relative_riscv_branch => {
                const p: *align(1) u32 = @ptrFromInt(self.pointer - 4);
                p.* = (p.* & 0x1fff07f) | riscv.branchBits(relative_value + 4);
            },
            .absolute_riscv_i => {
                std.debug.assert(absolute_value >= -2048 and absolute_value < 2048);
                self.storeValueMasked(absolute_value, 0xfff00000, 20, 0);
            },
            .absolute_riscv_li => if (builtin.cpu.arch == .riscv32) riscv.storeLiteral32(@ptrFromInt(self.pointer - 8), @bitCast(absolute_value)) else riscv.storeLiteral(@ptrFromInt(self.pointer - 32), @bitCast(absolute_value)),
            ._reserved14, ._reserved15 => {
                std.debug.print("[RELOC] FATAL: invalid relocation class {} in storeValue, entry raw=0x{x} pointer=0x{x}\n", .{
                    @backingInt(self.rel.getClass()), self.rel.value, self.pointer,
                });
                unreachable;
            },
        }
    }

    pub fn loadCodeBlock(self: *const Self) ?*CodeBlock {
        const value = self.loadValue();
        if (value == 0) return null;
        const unsigned_value: Cell = @bitCast(value);
        return @ptrFromInt(unsigned_value - @sizeOf(CodeBlock));
    }
};

pub const RelocationContext = struct {
    vm_ptr: Cell,
    cards_offset: Cell,
    decks_offset: Cell,
    megamorphic_cache_hits_ptr: Cell,
    inline_cache_miss_ptr: Cell,
    safepoint_page: Cell,

    max_pic_size: Cell,
    lazy_jit_compile_ep: Cell,

    literals: ?*const layouts.Array,
    parameters: ?*const layouts.Array,
};

fn requireLiterals(ctx: *const RelocationContext, literal_index: *Cell) Cell {
    const lits = ctx.literals.?;
    std.debug.assert(literal_index.* < layouts.untagFixnumUnsigned(lits.capacity));
    const lit = lits.data()[literal_index.*];
    literal_index.* += 1;
    return lit;
}

fn requireParameters(ctx: *const RelocationContext, param_index: Cell, needed: Cell) *const layouts.Array {
    const params = ctx.parameters.?;
    std.debug.assert(param_index + (needed - 1) < layouts.untagFixnumUnsigned(params.capacity));
    return params;
}

pub const ApplyRelocFlags = struct {
    has_literals: bool = false,
    has_code_ptrs: bool = false,
};

pub fn applyRelocations(block: *CodeBlock, ctx: *const RelocationContext) ApplyRelocFlags {
    var flags = ApplyRelocFlags{};
    if (block.relocation == layouts.false_object) return flags;
    if (!layouts.hasTag(block.relocation, .byte_array)) return flags;

    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
    const reloc_data = reloc_ba.data();
    const reloc_count = layouts.untagFixnumUnsigned(reloc_ba.capacity) / @sizeOf(RelocationEntry);

    var literal_index: Cell = 0;
    var param_index: Cell = 0;

    for (0..reloc_count) |i| {
        const entry_ptr: *const RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(RelocationEntry)));
        var op = InstructionOperand.init(entry_ptr.*, block, param_index);
        const rel_type = entry_ptr.getType();

        const value: layouts.Fixnum = switch (rel_type) {
            .literal => blk: {
                flags.has_literals = true;
                break :blk @bitCast(requireLiterals(ctx, &literal_index));
            },
            .entry_point => blk: {
                flags.has_code_ptrs = true;
                const lit = requireLiterals(ctx, &literal_index);
                const tag = layouts.typeTag(lit);
                std.debug.assert(tag == .word or tag == .quotation);
                const ep = computeEntryPoint(lit);
                if (comptime builtin.mode == .debug) {
                    if (tag == .quotation and (ep == ctx.lazy_jit_compile_ep or ep == 0)) {
                        std.debug.print("[STALE RELOC] block=0x{x} owner=0x{x} quot=0x{x} ep=0x{x} lazy_ep=0x{x}\n", .{
                            @intFromPtr(block), block.owner, lit, ep, ctx.lazy_jit_compile_ep,
                        });
                    }
                }
                break :blk @bitCast(ep);
            },
            .entry_point_pic => blk: {
                flags.has_code_ptrs = true;
                const lit = requireLiterals(ctx, &literal_index);
                std.debug.assert(layouts.hasTag(lit, .word));
                break :blk @bitCast(computeEntryPointPicAddress(lit, ctx.max_pic_size, ctx.lazy_jit_compile_ep));
            },
            .entry_point_pic_tail => blk: {
                flags.has_code_ptrs = true;
                const lit = requireLiterals(ctx, &literal_index);
                std.debug.assert(layouts.hasTag(lit, .word));
                break :blk @bitCast(computeEntryPointPicTailAddress(lit, ctx.max_pic_size, ctx.lazy_jit_compile_ep));
            },
            .here => blk: {
                const lit = requireLiterals(ctx, &literal_index);
                std.debug.assert(layouts.hasTag(lit, .fixnum));
                const offset = layouts.untagFixnum(lit);
                if (offset >= 0) {
                    break :blk @as(layouts.Fixnum, @bitCast(block.entryPoint() + entry_ptr.getOffset())) + offset;
                }
                break :blk @as(layouts.Fixnum, @bitCast(block.entryPoint())) - offset;
            },
            .this => @bitCast(block.entryPoint()),
            .untagged => blk: {
                const lit = requireLiterals(ctx, &literal_index);
                std.debug.assert(layouts.hasTag(lit, .fixnum));
                break :blk layouts.untagFixnum(lit);
            },
            .dlsym => @bitCast(computeDlsymAddress(requireParameters(ctx, param_index, 2), param_index)),
            .vm => blk: {
                const offset_cell = requireParameters(ctx, param_index, 1).data()[param_index];
                std.debug.assert(layouts.hasTag(offset_cell, .fixnum));
                break :blk @as(layouts.Fixnum, @bitCast(ctx.vm_ptr)) + layouts.untagFixnum(offset_cell);
            },
            .cards_offset => @bitCast(ctx.cards_offset),
            .decks_offset => @bitCast(ctx.decks_offset),
            .megamorphic_cache_hits => @bitCast(ctx.megamorphic_cache_hits_ptr),
            .inline_cache_miss => @bitCast(ctx.inline_cache_miss_ptr),
            .safepoint => @bitCast(ctx.safepoint_page),
            .trampoline => if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32)
                @as(layouts.Fixnum, @bitCast(@intFromPtr(&trampolines.trampoline)))
            else
                unreachable,
            .trampoline2 => if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32)
                @as(layouts.Fixnum, @bitCast(@intFromPtr(&trampolines.trampoline2)))
            else
                unreachable,
        };

        op.storeValue(value);
        param_index += entry_ptr.numberOfParameters();
    }
    return flags;
}

fn codeBlockOwner(block: *const CodeBlock) Cell {
    const owner = block.owner;

    if (!layouts.hasTag(owner, .quotation)) {
        return owner;
    }

    const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(owner));
    if (quot.array == layouts.false_object) {
        return owner;
    }

    const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(quot.array));
    const capacity = layouts.untagFixnumUnsigned(arr.capacity);

    if (capacity != 5) {
        return owner;
    }

    const elem0 = arr.data()[0];
    if (layouts.hasTag(elem0, .wrapper)) {
        const wrapper: *const layouts.Wrapper = @ptrFromInt(layouts.UNTAG(elem0));
        return wrapper.object;
    }

    return owner;
}

fn computeEntryPoint(obj: Cell) Cell {
    const tag = layouts.typeTag(obj);
    switch (tag) {
        .word => {
            const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(obj));
            return word.entry_point;
        },
        .quotation => {
            const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(obj));
            return quot.entry_point;
        },
        else => unreachable,
    }
}

fn isQuotationCompiled(quot: *const layouts.Quotation, lazy_jit_ep: Cell) bool {
    return quot.entry_point != 0 and quot.entry_point != lazy_jit_ep;
}

fn computeEntryPointPicAddress(word_cell: Cell, max_pic_size: Cell, lazy_jit_ep: Cell) Cell {
    std.debug.assert(layouts.hasTag(word_cell, .word));

    const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    const pic_def = word.pic_def;

    if (pic_def == layouts.false_object or max_pic_size == 0) {
        return word.entry_point;
    }

    if (layouts.hasTag(pic_def, .quotation)) {
        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(pic_def));
        if (isQuotationCompiled(quot, lazy_jit_ep)) {
            return quot.entry_point;
        }
    }

    return word.entry_point;
}

fn computeEntryPointPicTailAddress(word_cell: Cell, max_pic_size: Cell, lazy_jit_ep: Cell) Cell {
    std.debug.assert(layouts.hasTag(word_cell, .word));

    const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    const pic_tail_def = word.pic_tail_def;

    if (pic_tail_def == layouts.false_object or max_pic_size == 0) {
        return word.entry_point;
    }

    if (layouts.hasTag(pic_tail_def, .quotation)) {
        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(pic_tail_def));
        if (isQuotationCompiled(quot, lazy_jit_ep)) {
            return quot.entry_point;
        }
    }

    return word.entry_point;
}

fn lookupInternalSymbol(name: [*:0]const u8) ?usize {
    const c = @import("c_api.zig");
    const eql = struct {
        fn f(a: [*:0]const u8, b: [*:0]const u8) bool {
            return std.mem.orderZ(u8, a, b) == .eq;
        }
    }.f;
    if (eql(name, "begin_callback")) return @intFromPtr(&c.begin_callback);
    if (eql(name, "end_callback")) return @intFromPtr(&c.end_callback);
    if (eql(name, "new_context")) return @intFromPtr(&c.new_context);
    if (eql(name, "delete_context")) return @intFromPtr(&c.delete_context);
    if (eql(name, "reset_context")) return @intFromPtr(&c.reset_context);
    if (eql(name, "lazy_jit_compile")) return @intFromPtr(&c.lazy_jit_compile);
    if (eql(name, "inline_cache_miss")) return @intFromPtr(&c.inline_cache_miss);
    if (eql(name, "overflow_fixnum_add")) return @intFromPtr(&c.overflow_fixnum_add);
    if (eql(name, "overflow_fixnum_subtract")) return @intFromPtr(&c.overflow_fixnum_subtract);
    if (eql(name, "overflow_fixnum_multiply")) return @intFromPtr(&c.overflow_fixnum_multiply);
    if (eql(name, "divide_by_zero")) return @intFromPtr(&c.divide_by_zero);
    if (eql(name, "from_signed_cell")) return @intFromPtr(&c.from_signed_cell);
    if (eql(name, "from_unsigned_cell")) return @intFromPtr(&c.from_unsigned_cell);
    if (eql(name, "from_signed_8")) return @intFromPtr(&c.from_signed_8);
    if (eql(name, "from_unsigned_8")) return @intFromPtr(&c.from_unsigned_8);
    if (eql(name, "from_signed_4")) return @intFromPtr(&c.from_signed_4);
    if (eql(name, "from_unsigned_4")) return @intFromPtr(&c.from_unsigned_4);
    if (eql(name, "err_no")) return @intFromPtr(&c.err_no);
    if (eql(name, "set_err_no")) return @intFromPtr(&c.set_err_no);
    if (eql(name, "factor_memcpy")) return @intFromPtr(&c.factor_memcpy);
    if (eql(name, "minor_gc")) return @intFromPtr(&c.minor_gc);
    if (eql(name, "full_gc")) return @intFromPtr(&c.full_gc);
    if (eql(name, "undefined_symbol")) return @intFromPtr(&c.undefined_symbol);
    return null;
}

// Runtime dlsym cache. dlsym walks the dyld export trie on every call, and
// the same handful of symbols are re-resolved for every code block that
// references them. Keyed by symbol name bytes + library handle; only
// successful lookups are cached so a later dlopen can resolve a previously
// missing symbol. Cleared on dlopen/dlclose: a newly opened RTLD_GLOBAL
// library can change what a symbol resolves to, and a closed one leaves
// dangling addresses. (The image loader keeps its own per-load cache in
// image.zig; this one covers code blocks compiled at runtime.)
const dlsym_cache_name_max = 256;
const dlsym_cache_entries_max = 4096;
const dlsym_cache_key_max = dlsym_cache_name_max + @sizeOf(usize);

var dlsym_cache: std.StringHashMapUnmanaged(Cell) = .empty;

pub fn clearDlsymCache() void {
    var it = dlsym_cache.keyIterator();
    while (it.next()) |key| {
        std.heap.c_allocator.free(key.*);
    }
    dlsym_cache.deinit(std.heap.c_allocator);
    dlsym_cache = .empty;
}

pub fn computeDlsymAddress(parameters: *const layouts.Array, index: Cell) Cell {
    const symbol = parameters.data()[index];
    const library = parameters.data()[index + 1];

    const c_api = @import("c_api.zig");
    const undef_addr = @intFromPtr(&c_api.undefined_symbol);

    std.debug.assert(layouts.hasTag(symbol, .byte_array));

    const symbol_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(symbol));
    const name_ptr: [*:0]const u8 = @ptrCast(symbol_ba.data());

    var handle: ?*anyopaque = null;
    if (library != layouts.false_object) {
        std.debug.assert(layouts.hasTag(library, .dll));
        const dll: *layouts.Dll = @ptrFromInt(layouts.UNTAG(library));
        alien.ensureDllOpen(dll);
        if (dll.handle == null) return undef_addr;
        handle = dll.handle;
    } else {
        if (lookupInternalSymbol(name_ptr)) |addr| return addr;

        handle = alien.null_dll;
    }

    const name = std.mem.span(name_ptr);
    const cacheable = name.len <= dlsym_cache_name_max;
    var key_buf: [dlsym_cache_key_max]u8 = undefined;
    var key: []const u8 = &.{};
    if (cacheable) {
        @memcpy(key_buf[0..name.len], name);
        std.mem.writeInt(usize, key_buf[name.len..][0..@sizeOf(usize)], @intFromPtr(handle), .little);
        key = key_buf[0 .. name.len + @sizeOf(usize)];
        if (dlsym_cache.get(key)) |cached| return cached;
    }

    const sym_addr = platform.dlsym(handle, name_ptr);
    if (sym_addr) |addr| {
        const value: Cell = @intFromPtr(addr);
        if (cacheable and dlsym_cache.count() < dlsym_cache_entries_max) {
            const owned_key: ?[]u8 = std.heap.c_allocator.dupe(u8, key) catch null;
            if (owned_key) |k| {
                dlsym_cache.put(std.heap.c_allocator, k, value) catch std.heap.c_allocator.free(k);
            }
        }
        return value;
    }

    return undef_addr;
}

// Returns true if the PIC references any word in the set, either as a
// literal (the generic word pushed for the miss handler) or as the owner of
// a called code block (a cached method). Such a PIC may dispatch stale
// methods after the redefinition, so it must be thrown away.
pub fn picReferencesWords(block: *CodeBlock, words: *const std.AutoHashMapUnmanaged(Cell, void)) bool {
    if (block.relocation == layouts.false_object) return false;
    if (!layouts.hasTag(block.relocation, .byte_array)) return false;

    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
    const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
    if (reloc_cap == 0) return false;

    const reloc_data = reloc_ba.data();
    const reloc_count = reloc_cap / @sizeOf(RelocationEntry);

    var literal_index: Cell = 0;
    for (0..reloc_count) |i| {
        const entry_ptr: *const RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(RelocationEntry)));
        const rel_type = entry_ptr.getType();
        switch (rel_type) {
            .literal => {
                var op = InstructionOperand.init(entry_ptr.*, block, literal_index);
                const value: Cell = @bitCast(op.loadValue());
                if (layouts.hasTag(value, .word) and words.contains(value)) return true;
                literal_index += 1;
            },
            .entry_point, .entry_point_pic, .entry_point_pic_tail => {
                var op = InstructionOperand.init(entry_ptr.*, block, literal_index);
                if (op.loadCodeBlock()) |dest| {
                    const owner = dest.owner;
                    if (layouts.hasTag(owner, .word) and words.contains(owner)) return true;
                }
                literal_index += 1;
            },
            .here, .untagged => literal_index += 1,
            else => {},
        }
    }
    return false;
}

// When stale_pics is non-null (selective invalidation), a call site is reset
// when its target PIC is in stale_pics (or is not a PIC). Invalidated PICs
// are freed only after this pass completes so dest.owner is always read live.
pub fn updateWordReferences(
    block: *CodeBlock,
    reset_inline_caches: bool,
    stale_pics: ?*const std.AutoHashMapUnmanaged(*const CodeBlock, void),
    max_pic_size: Cell,
    lazy_jit_ep: Cell,
) void {
    if (block.relocation == layouts.false_object) return;
    if (!layouts.hasTag(block.relocation, .byte_array)) return;

    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
    const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
    if (reloc_cap == 0) return;

    const reloc_data = reloc_ba.data();
    const reloc_count = reloc_cap / @sizeOf(RelocationEntry);

    var literal_index: Cell = 0;
    var modified = false;

    for (0..reloc_count) |i| {
        const entry_ptr: *const RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(RelocationEntry)));
        const rel_type = entry_ptr.getType();

        switch (rel_type) {
            .entry_point => {
                var op = InstructionOperand.init(entry_ptr.*, block, literal_index);
                const old_val = op.loadValue();
                const old_ep: Cell = @bitCast(old_val);
                if (old_ep > @sizeOf(CodeBlock)) {
                    const dest: *CodeBlock = @ptrFromInt(old_ep - @sizeOf(CodeBlock));
                    const owner = dest.owner;
                    if (owner != layouts.false_object) {
                        const new_ep = computeEntryPoint(owner);
                        const new_ep_value: layouts.Fixnum = @bitCast(new_ep);
                        if (old_val != new_ep_value) {
                            op.storeValue(new_ep_value);
                            modified = true;
                        }
                    }
                }
                literal_index += 1;
            },
            .entry_point_pic => {
                var op = InstructionOperand.init(entry_ptr.*, block, literal_index);
                const old_val = op.loadValue();
                const old_ep: Cell = @bitCast(old_val);
                if (old_ep > @sizeOf(CodeBlock)) {
                    const dest: *CodeBlock = @ptrFromInt(old_ep - @sizeOf(CodeBlock));
                    const reset_site = if (stale_pics) |sp|
                        sp.contains(dest) or !dest.isPic()
                    else
                        reset_inline_caches or !dest.isPic();
                    if (reset_site) {
                        const owner = codeBlockOwner(dest);
                        if (owner != layouts.false_object) {
                            const new_ep_value: layouts.Fixnum = @bitCast(computeEntryPointPicAddress(owner, max_pic_size, lazy_jit_ep));
                            if (old_val != new_ep_value) {
                                op.storeValue(new_ep_value);
                                modified = true;
                            }
                        }
                    }
                }
                literal_index += 1;
            },
            .entry_point_pic_tail => {
                var op = InstructionOperand.init(entry_ptr.*, block, literal_index);
                const old_val = op.loadValue();
                const old_ep: Cell = @bitCast(old_val);
                if (old_ep > @sizeOf(CodeBlock)) {
                    const dest: *CodeBlock = @ptrFromInt(old_ep - @sizeOf(CodeBlock));
                    const reset_site = if (stale_pics) |sp|
                        sp.contains(dest) or !dest.isPic()
                    else
                        reset_inline_caches or !dest.isPic();
                    if (reset_site) {
                        const owner = codeBlockOwner(dest);
                        if (owner != layouts.false_object) {
                            const new_ep_value: layouts.Fixnum = @bitCast(computeEntryPointPicTailAddress(owner, max_pic_size, lazy_jit_ep));
                            if (old_val != new_ep_value) {
                                op.storeValue(new_ep_value);
                                modified = true;
                            }
                        }
                    }
                }
                literal_index += 1;
            },
            .literal, .here, .untagged => literal_index += 1,
            else => {},
        }
    }

    if (modified) {
        block.flushIcache();
    }
}

// Compile-time verification
comptime {
    // Verify CodeBlock, GcInfo, and RelocationEntry ABI layouts
    std.debug.assert(@sizeOf(CodeBlock) == 4 * @sizeOf(Cell));
    std.debug.assert(@sizeOf(CodeBlock) % layouts.data_alignment == 0);
    std.debug.assert(@offsetOf(CodeBlock, "header") == 0);
    std.debug.assert(@offsetOf(CodeBlock, "owner") == @sizeOf(Cell));
    std.debug.assert(@offsetOf(CodeBlock, "parameters") == 2 * @sizeOf(Cell));
    std.debug.assert(@offsetOf(CodeBlock, "relocation") == 3 * @sizeOf(Cell));
    std.debug.assert(@sizeOf(GcInfo) == 12);
    std.debug.assert(@offsetOf(GcInfo, "return_address_count") == 8);
    std.debug.assert(@sizeOf(RelocationEntry) == @sizeOf(u32));
}

// Tests
test "quotation source mapping survives collection during JIT initialization" {
    const vm_mod = @import("vm.zig");
    const data_heap = @import("data_heap.zig");
    const gc = @import("gc.zig");
    const allocator = std.testing.allocator;
    const vm = try vm_mod.FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    const heap = try data_heap.DataHeap.init(allocator, 4096, 4096, 8192);
    vm.setDataHeap(heap);
    var collector = gc.GarbageCollector.init(allocator, vm, heap);
    vm.gc = &collector;
    defer {
        vm.gc = null;
        collector.deinit();
        vm.deinit();
        heap.deinit();
    }

    const elements = vm.allotArray(1, layouts.tagFixnum(42)) orelse return error.OutOfMemory;
    const quot_cell = vm.allotObject(.quotation, @sizeOf(layouts.Quotation)) orelse return error.OutOfMemory;
    const quot = layouts.untag(layouts.Quotation, quot_cell);
    quot.array = elements;
    quot.cached_effect = layouts.false_object;
    quot.cache_counter = layouts.false_object;
    quot.entry_point = 0;
    const remaining = vm.vm_asm.nursery.end - vm.vm_asm.nursery.here;
    _ = vm.allotByteArray(remaining - @sizeOf(layouts.ByteArray) - layouts.data_alignment);

    // No templates are installed, so replay reaches the quotation's end with zero heap allocations.
    try std.testing.expectEqual(@as(layouts.Fixnum, 1), CodeBlock.quotCodeOffsetToScan(vm, quot_cell, 0));
    try std.testing.expectEqual(@as(Cell, 0), heap.nursery_collections);
}

test "code block header encoding" {
    var block: CodeBlock = undefined;
    block.initialize(.unoptimized, 64, 32);

    try std.testing.expect(!block.isFree());
    try std.testing.expectEqual(CodeBlockType.unoptimized, block.blockType());
    try std.testing.expectEqual(@as(Cell, 64), block.size());
    try std.testing.expectEqual(@as(Cell, 32), block.stackFrameSize());
}

test "code block header keeps stack frames of 4096 bytes and larger" {
    var block: CodeBlock = undefined;
    for ([_]Cell{ 0xFF0, 0x1000, 0x1010, stack_frame_size_max }) |frame_size| {
        if (frame_size > stack_frame_size_max) continue;
        block.initialize(.optimized, code_block_size_max, frame_size);
        try std.testing.expectEqual(frame_size, block.stackFrameSize());
        try std.testing.expectEqual(code_block_size_max, block.size());
        block.setStackFrameSize(frame_size);
        try std.testing.expectEqual(frame_size, block.stackFrameSize());
        try std.testing.expectEqual(code_block_size_max, block.size());
    }
}

test "code block free marking" {
    var block: CodeBlock = undefined;
    block.initialize(.optimized, 128, 16);

    try std.testing.expect(!block.isFree());

    block.markFree(128);
    try std.testing.expect(block.isFree());
    try std.testing.expectEqual(@as(Cell, 128), block.size());
}

test "relocation entry" {
    const entry = RelocationEntry.init(.entry_point, .relative, 0x1234);

    try std.testing.expectEqual(RelocationType.entry_point, entry.getType());
    try std.testing.expectEqual(RelocationClass.relative, entry.getClass());
    try std.testing.expectEqual(@as(u24, 0x1234), entry.getOffset());
}

test "ARM64 CMP relocation is unsigned and LDUR is signed" {
    var instruction: u32 = 0xf100001f; // CMP X0, #0
    var operand = InstructionOperand{
        .rel = RelocationEntry.init(.untagged, .absolute_arm_cmp, 4),
        .compiled = undefined,
        .index = 0,
        .pointer = @intFromPtr(&instruction) + 4,
    };
    for ([_]i64{ 0, 2047, 2048, 4095 }) |value| {
        operand.storeValue(@intCast(value));
        try std.testing.expectEqual(value, operand.loadValue());
        try std.testing.expectEqual(value, operand.loadValueRelative(0));
    }
    instruction = 0xf8400000; // LDUR X0, [X0]
    operand.rel = RelocationEntry.init(.untagged, .absolute_arm_ldur, 4);
    for ([_]i64{ -256, -1, 0, 255 }) |value| {
        operand.storeValue(@intCast(value));
        try std.testing.expectEqual(value, operand.loadValue());
    }
}

test "RV64 instruction operands relocate code and full-width literals" {
    if (@sizeOf(Cell) != 8) return error.SkipZigTest;
    var code = [_]u32{ 0x297, 0x280e7 };
    const end = @intFromPtr(&code) + @sizeOf(@TypeOf(code));
    var operand = InstructionOperand.atPointer(end, .relative_riscv);
    const target: i64 = @intCast(end + 0x1020);
    operand.storeValue(target);
    try std.testing.expectEqual(target, operand.loadValue());
    // Decode at the old address when fixing a moved code heap.
    try std.testing.expectEqual(target - 0x1000, operand.loadValueRelative(end - 0x1000));
    try std.testing.expectEqual(@as(u32, 0x297), code[0] & 0xfff);
    try std.testing.expectEqual(@as(u32, 0x280e7), code[1] & 0xfffff);

    var instruction: u32 = 0xb5063;
    operand = InstructionOperand.atPointer(@intFromPtr(&instruction) + 4, .relative_riscv_branch);
    for ([_]i64{ -4096, -2, 0, 2, 4094 }) |delta| {
        const address = @as(i64, @intCast(operand.pointer)) - 4 + delta;
        operand.storeValue(address);
        try std.testing.expectEqual(address, operand.loadValue());
        try std.testing.expectEqual(address + 32, operand.loadValueRelative(operand.pointer + 32));
    }
    instruction = 0xef;
    operand.rel = RelocationEntry.init(.here, .relative_riscv_jal, 0);
    for ([_]i64{ -1048576, -2, 0, 2, 1048574 }) |delta| {
        const address = @as(i64, @intCast(operand.pointer)) - 4 + delta;
        operand.storeValue(address);
        try std.testing.expectEqual(address, operand.loadValue());
    }

    var literal = [_]u32{ 0x537, 0x50513, 0xc51513, 0x50513, 0xc51513, 0x50513, 0xc51513, 0x50513 };
    operand = InstructionOperand.atPointer(@intFromPtr(&literal) + @sizeOf(@TypeOf(literal)), .absolute_riscv_li);
    for ([_]i64{ 0, -1, std.math.minInt(i64), std.math.maxInt(i64), 0x123456789abcdef0 }) |value| {
        operand.storeValue(@intCast(value));
        try std.testing.expectEqual(value, operand.loadValue());
        try std.testing.expectEqual(value, operand.loadValueRelative(0));
    }
}

test "RV32 instruction operands relocate wrapped code addresses and cell literals" {
    if (builtin.cpu.arch != .riscv32) return error.SkipZigTest;
    var code = [_]u32{ 0x537, 0x50513, 0xdeadbeef, 0x01234567 };
    const end = @intFromPtr(&code) + 8;
    var operand = InstructionOperand.atPointer(end, .absolute_riscv_li);
    for ([_]u32{ 0, 2048, 0x7ffff800, 0x80000000, 0xffffffff }) |value| {
        operand.storeValue(@bitCast(value));
        try std.testing.expectEqual(value, @as(Cell, @bitCast(operand.loadValue())));
        try std.testing.expectEqual(@as(u32, 0xdeadbeef), code[2]);
        try std.testing.expectEqual(@as(u32, 0x01234567), code[3]);
    }
    code[0] = 0x297;
    code[1] = 0x280e7;
    operand = InstructionOperand.atPointer(end, .relative_riscv);
    for ([_]u32{ 0, 2048, 0x7ffff800, 0x80000000, 0xffffffff }) |offset| {
        const target = end - 8 +% offset;
        operand.storeValue(@bitCast(target));
        try std.testing.expectEqual(target, @as(Cell, @bitCast(operand.loadValue())));
    }
}
