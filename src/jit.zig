const std = @import("std");
const builtin = @import("builtin");

const code_blocks = @import("code_blocks.zig");
const cpu = @import("cpu.zig");
const jit_protect = @import("jit_protect.zig");
const layouts = @import("layouts.zig");
const objects = @import("objects.zig");
const vm_mod = @import("vm.zig");

const Cell = layouts.Cell;
const Fixnum = layouts.Fixnum;
const FactorVM = vm_mod.FactorVM;

// JIT template indices (stored in special_objects)
pub const JitTemplate = enum(u32) {
    // Basic templates
    prolog = @backingInt(objects.SpecialObject.jit_prolog),
    primitive_word = @backingInt(objects.SpecialObject.jit_primitive_word),
    primitive = @backingInt(objects.SpecialObject.jit_primitive),
    word_jump = @backingInt(objects.SpecialObject.jit_word_jump),
    word_call = @backingInt(objects.SpecialObject.jit_word_call),
    if_word = @backingInt(objects.SpecialObject.jit_if_word),
    jit_if = @backingInt(objects.SpecialObject.jit_if),
    safepoint = @backingInt(objects.SpecialObject.jit_safepoint),
    epilog = @backingInt(objects.SpecialObject.jit_epilog),
    return_template = @backingInt(objects.SpecialObject.jit_return),
    push_literal = @backingInt(objects.SpecialObject.jit_push_literal),
    dip_word = @backingInt(objects.SpecialObject.jit_dip_word),
    dip = @backingInt(objects.SpecialObject.jit_dip),
    two_dip_word = @backingInt(objects.SpecialObject.jit_2dip_word),
    two_dip = @backingInt(objects.SpecialObject.jit_2dip),
    three_dip_word = @backingInt(objects.SpecialObject.jit_3dip_word),
    three_dip = @backingInt(objects.SpecialObject.jit_3dip),
    execute = @backingInt(objects.SpecialObject.jit_execute),
    declare_word = @backingInt(objects.SpecialObject.jit_declare_word),

    // PIC templates
    pic_load = @backingInt(objects.SpecialObject.pic_load),
    pic_tag = @backingInt(objects.SpecialObject.pic_tag),
    pic_tuple = @backingInt(objects.SpecialObject.pic_tuple),
    pic_check_tag = @backingInt(objects.SpecialObject.pic_check_tag),
    pic_check_tuple = @backingInt(objects.SpecialObject.pic_check_tuple),
    pic_hit = @backingInt(objects.SpecialObject.pic_hit),
    pic_miss_jump = @backingInt(objects.SpecialObject.pic_miss_jump),
    pic_miss_tail_jump = @backingInt(objects.SpecialObject.pic_miss_tail_jump),

    // Megamorphic templates
    mega_lookup = @backingInt(objects.SpecialObject.mega_lookup),
    mega_lookup_word = @backingInt(objects.SpecialObject.mega_lookup_word),
    mega_miss_word = @backingInt(objects.SpecialObject.mega_miss_word),
};

pub const JitBuffers = struct {
    code: std.ArrayList(u8) = .empty,
    relocation: std.ArrayList(u8) = .empty,
};

fn borrowBuffers(vm: *FactorVM, depth: usize) *JitBuffers {
    if (depth == vm.jit_buffers.items.len) {
        vm.jit_buffers.ensureUnusedCapacity(vm.allocator, 1) catch vm.memoryError();
        const buffers = vm.allocator.create(JitBuffers) catch vm.memoryError();
        buffers.* = .{};
        vm.jit_buffers.appendAssumeCapacity(buffers);
    }
    const buffers = vm.jit_buffers.items[depth];
    buffers.code.clearRetainingCapacity();
    buffers.relocation.clearRetainingCapacity();
    return buffers;
}

test "unwinding out of a nested JIT does not strand its buffers" {
    const data_heap = @import("data_heap.zig");
    var debug_allocator: std.heap.DebugAllocator(.{ .enable_memory_limit = true }) = .init;
    defer _ = debug_allocator.deinit();
    const allocator = debug_allocator.allocator();
    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    const heap = try data_heap.DataHeap.init(allocator, 4096, 4096, 4096);
    vm.setDataHeap(heap);
    defer {
        vm.deinit();
        heap.deinit();
    }

    var retained: usize = 0;
    for (0..4) |i| {
        var outer = Jit.init(vm, layouts.false_object);
        outer.registerRoot();
        try outer.code.appendNTimes(allocator, 1, 16);
        try outer.relocation.appendNTimes(allocator, 2, 16);
        var nested = Jit.init(vm, layouts.false_object);
        nested.registerRoot();
        try nested.code.appendNTimes(allocator, 0, 1 << 20);
        try nested.relocation.appendNTimes(allocator, 0, 4096);
        nested.deinit();
        vm.data_roots.clearRetainingCapacity();
        vm.current_jit_count = 0;
        if (i == 0) retained = debug_allocator.total_requested_bytes;
        try std.testing.expectEqual(retained, debug_allocator.total_requested_bytes);
    }
}

test "JIT initialization roots its owner before nursery collection" {
    const data_heap = @import("data_heap.zig");
    const gc = @import("gc.zig");
    const allocator = std.testing.allocator;
    const vm = try FactorVM.init(allocator);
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

    // The owner is the only live reference; leave too little nursery space
    // for the first literal array allocation so it must move during literal().
    const payload_size = heap.nursery.size - @sizeOf(layouts.ByteArray) - layouts.data_alignment;
    const old_owner = vm.allotByteArray(payload_size);
    layouts.untag(layouts.ByteArray, old_owner).data()[0] = 42;
    var compiler = Jit.init(vm, old_owner);
    compiler.registerRoot();
    defer compiler.deinit();
    try compiler.literal(layouts.tagFixnum(7));

    try std.testing.expectEqual(@as(Cell, 1), heap.nursery_collections);
    try std.testing.expect(compiler.owner != old_owner);
    const live_owner = layouts.UNTAG(compiler.owner);
    try std.testing.expect(live_owner >= heap.aging.start and live_owner < heap.aging.here);
    try std.testing.expectEqual(@as(u8, 42), layouts.untag(layouts.ByteArray, compiler.owner).data()[0]);
}

// Base JIT compiler
pub const Jit = struct {
    vm: *FactorVM,
    owner: Cell, // Tagged pointer to word or quotation
    code: *std.ArrayList(u8),
    relocation: *std.ArrayList(u8),
    parameters_elements: Cell,
    parameters_count: Cell,
    literals_elements: Cell,
    literals_count: Cell,

    const Self = @This();

    pub fn init(vm: *FactorVM, owner: Cell) Self {
        // Reserve final root slots upfront; no Factor-heap allocation occurs
        // here because parameters and literals are allocated lazily on first use.
        vm.data_roots.ensureUnusedCapacity(vm.allocator, 4) catch vm.memoryError();

        std.debug.assert(vm.current_jit_count >= 0);
        const buffers = borrowBuffers(vm, @intCast(vm.current_jit_count));
        vm.current_jit_count += 1;

        return Self{
            .vm = vm,
            .owner = owner,
            .code = &buffers.code,
            .relocation = &buffers.relocation,
            .parameters_elements = layouts.false_object,
            .parameters_count = 0,
            .literals_elements = layouts.false_object,
            .literals_count = 0,
        };
    }

    /// Register the owner as a GC root. MUST be called after init() when the
    /// struct is in its final location (not before return-by-value copy).
    pub fn registerRoot(self: *Self) void {
        self.vm.data_roots.appendAssumeCapacity(&self.owner);
        self.vm.data_roots.appendAssumeCapacity(&self.literals_elements);
        self.vm.data_roots.appendAssumeCapacity(&self.parameters_elements);
    }

    pub fn deinit(self: *Self) void {
        // Must pop in strict reverse push order to preserve root-stack LIFO.
        _ = self.vm.data_roots.pop();
        _ = self.vm.data_roots.pop();
        _ = self.vm.data_roots.pop();

        std.debug.assert(self.vm.current_jit_count >= 1);
        self.vm.current_jit_count -= 1;
    }

    // Get a template array from a cell value
    fn getArrayFromCell(template_cell: Cell) ?*const layouts.Array {
        if (template_cell == layouts.false_object) {
            return null;
        }
        std.debug.assert(layouts.hasTag(template_cell, .array));
        return @as(*const layouts.Array, @ptrFromInt(layouts.UNTAG(template_cell)));
    }

    // Emit a template by enum (append its relocation info and machine code)
    pub fn emit(self: *Self, template: JitTemplate) !void {
        var template_cell = self.vm.vm_asm.special_objects[@backingInt(template)];
        self.vm.data_roots.appendAssumeCapacity(&template_cell);
        defer _ = self.vm.data_roots.pop();

        if (getArrayFromCell(template_cell) == null) return;

        try self.emitTemplateCell(template_cell);
    }

    // Emit a raw template array (2-element: {reloc, code})
    pub fn emitRaw(self: *Self, template_cell: Cell) !void {
        try self.emitTemplateCell(template_cell);
    }

    // Emit a template cell (2-element array: { relocation-info, machine-code })
    fn emitTemplateCell(self: *Self, template_cell_: Cell) !void {
        var template_cell = template_cell_;
        self.vm.data_roots.appendAssumeCapacity(&template_cell);
        defer _ = self.vm.data_roots.pop();

        const tmpl = getArrayFromCell(template_cell) orelse return;
        if (layouts.untagFixnumUnsigned(tmpl.capacity) < 2) return;

        const data = tmpl.data();

        // Emit relocation info
        try self.emitRelocation(data[0]);

        // Re-derive template after relocation in case GC moved it
        const tmpl_after = getArrayFromCell(template_cell) orelse return;
        if (layouts.untagFixnumUnsigned(tmpl_after.capacity) < 2) return;
        const data_after = tmpl_after.data();
        const code_cell = data_after[1];

        // Emit machine code
        try self.emitCode(code_cell);
    }

    pub fn emitWithLiteral(self: *Self, template: JitTemplate, lit: Cell) !void {
        var lit_copy = lit;
        self.vm.data_roots.appendAssumeCapacity(&lit_copy);
        defer _ = self.vm.data_roots.pop();

        try self.literal(lit_copy);
        try self.emit(template);
    }

    // Push a literal onto the data stack (emits code to push at runtime)
    pub fn push(self: *Self, value: Cell) !void {
        try self.emitWithLiteral(.push_literal, value);
    }

    fn addToLazyArray(self: *Self, elements_ptr: *Cell, count_ptr: *Cell, value_in: Cell) !void {
        var val = value_in;
        self.vm.data_roots.appendAssumeCapacity(&val);
        defer _ = self.vm.data_roots.pop();

        if (elements_ptr.* == layouts.false_object) {
            elements_ptr.* = self.vm.allotArray(10, layouts.false_object) orelse return error.OutOfMemory;
        } else {
            const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(elements_ptr.*));
            const cap = layouts.untagFixnumUnsigned(arr.capacity);
            if (count_ptr.* == cap) {
                elements_ptr.* = self.vm.reallotArray(elements_ptr.*, cap * 2) orelse return error.OutOfMemory;
            }
        }
        const arr: *layouts.Array = @ptrFromInt(layouts.UNTAG(elements_ptr.*));
        const idx = count_ptr.*;
        arr.data()[idx] = val;
        if (!self.vm.vm_asm.nursery.contains(@ptrCast(arr))) {
            self.vm.writeBarrier(&arr.data()[idx]);
        }
        count_ptr.* = idx + 1;
    }

    fn appendToLazyArray(self: *Self, elements_ptr: *Cell, count_ptr: *Cell, arr_cell: Cell) !void {
        if (arr_cell == layouts.false_object) return;
        std.debug.assert(layouts.hasTag(arr_cell, .array));
        const src_pre: *const layouts.Array = @ptrFromInt(layouts.UNTAG(arr_cell));
        const src_cap = layouts.untagFixnumUnsigned(src_pre.capacity);
        if (src_cap == 0) return;

        var root = arr_cell;
        self.vm.data_roots.appendAssumeCapacity(&root);
        defer _ = self.vm.data_roots.pop();

        const needed = count_ptr.* + src_cap;
        if (elements_ptr.* == layouts.false_object) {
            elements_ptr.* = self.vm.allotArray(@max(@as(Cell, 10), needed), layouts.false_object) orelse return error.OutOfMemory;
        } else {
            const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(elements_ptr.*));
            const cap = layouts.untagFixnumUnsigned(arr.capacity);
            if (needed > cap) {
                elements_ptr.* = self.vm.reallotArray(elements_ptr.*, @max(cap * 2, needed)) orelse return error.OutOfMemory;
            }
        }
        const dest: *layouts.Array = @ptrFromInt(layouts.UNTAG(elements_ptr.*));
        const src: *const layouts.Array = @ptrFromInt(layouts.UNTAG(root));
        const base = count_ptr.*;
        @memcpy(dest.data()[base .. base + src_cap], src.data()[0..src_cap]);
        if (!self.vm.vm_asm.nursery.contains(@ptrCast(dest))) {
            self.vm.writeBarrierRange(@intFromPtr(&dest.data()[base]), src_cap * @sizeOf(Cell));
        }
        count_ptr.* = needed;
    }

    fn trimLazyArray(self: *Self, elements_ptr: *Cell, count: Cell) Cell {
        if (count == 0 or elements_ptr.* == layouts.false_object) return layouts.false_object;
        const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(elements_ptr.*));
        if (layouts.untagFixnumUnsigned(arr.capacity) != count) {
            elements_ptr.* = self.vm.reallotArray(elements_ptr.*, count) orelse @panic("OOM trimming JIT array");
        }
        return elements_ptr.*;
    }

    // Add a literal for relocation
    pub fn literal(self: *Self, value: Cell) !void {
        try self.addToLazyArray(&self.literals_elements, &self.literals_count, value);
    }

    // Add a parameter for relocation
    pub fn parameter(self: *Self, value: Cell) !void {
        try self.addToLazyArray(&self.parameters_elements, &self.parameters_count, value);
    }

    // Append values from a Factor array to parameters
    pub fn appendParameters(self: *Self, arr_cell: Cell) !void {
        try self.appendToLazyArray(&self.parameters_elements, &self.parameters_count, arr_cell);
    }

    // Append values from a Factor array to literals
    pub fn appendLiterals(self: *Self, arr_cell: Cell) !void {
        try self.appendToLazyArray(&self.literals_elements, &self.literals_count, arr_cell);
    }

    // Emit a subprimitive (word with subprimitive slot containing template)
    // The subprimitive slot contains a 5-element array:
    //   [0] = parameters array
    //   [1] = literals array
    //   [2] = main code template
    //   [3] = call continuation (for non-tail calls)
    //   [4] = tail continuation (for tail calls)
    // Returns true if this was a tail call (no further code needed)
    pub fn emitSubprimitive(self: *Self, word_cell: Cell, tail_call_p: bool, stack_frame_p: bool) !bool {
        var word_root = word_cell;
        self.vm.data_roots.appendAssumeCapacity(&word_root);
        defer _ = self.vm.data_roots.pop();

        std.debug.assert(layouts.hasTag(word_root, .word));
        const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(word_root));

        var subprim_root = word.subprimitive;
        self.vm.data_roots.appendAssumeCapacity(&subprim_root);
        defer _ = self.vm.data_roots.pop();

        if (subprim_root == layouts.false_object) return false;
        std.debug.assert(layouts.hasTag(subprim_root, .array));
        const code_template: *const layouts.Array = @ptrFromInt(layouts.UNTAG(subprim_root));
        const cap = layouts.untagFixnumUnsigned(code_template.capacity);

        if (cap < 3) {
            return false;
        }

        // Append parameters from template[0]
        {
            const tmpl: *const layouts.Array = @ptrFromInt(layouts.UNTAG(subprim_root));
            const data = tmpl.data();
            if (data[0] != layouts.false_object and
                layouts.hasTag(data[0], .array))
            {
                try self.appendParameters(data[0]);
            }
        }

        // Append literals from template[1]
        {
            const tmpl: *const layouts.Array = @ptrFromInt(layouts.UNTAG(subprim_root));
            const data = tmpl.data();
            if (data[1] != layouts.false_object and
                layouts.hasTag(data[1], .array))
            {
                try self.appendLiterals(data[1]);
            }
        }

        // Emit main code from template[2]
        {
            const tmpl: *const layouts.Array = @ptrFromInt(layouts.UNTAG(subprim_root));
            const data = tmpl.data();
            try self.emitRaw(data[2]);
        }

        // If template has 5 elements, emit continuation code
        if (cap == 5) {
            if (tail_call_p) {
                // Emit epilog before tail continuation if stack frame exists
                if (stack_frame_p) {
                    try self.emit(.epilog);
                }
                // Emit tail continuation from template[4]
                const tmpl: *const layouts.Array = @ptrFromInt(layouts.UNTAG(subprim_root));
                const data = tmpl.data();
                try self.emitRaw(data[4]);
                return true;
            } else {
                // Emit call continuation from template[3]
                const tmpl: *const layouts.Array = @ptrFromInt(layouts.UNTAG(subprim_root));
                const data = tmpl.data();
                try self.emitRaw(data[3]);
            }
        }
        return false;
    }

    // Emit relocation entries
    fn emitRelocation(self: *Self, reloc_cell: Cell) !void {
        // No GC root needed: appendSlice uses system allocator, not Factor heap
        if (reloc_cell == layouts.false_object) return;
        std.debug.assert(layouts.hasTag(reloc_cell, .byte_array));

        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(reloc_cell));
        const reloc_data = ba.data();
        const reloc_size = layouts.untagFixnumUnsigned(ba.capacity);

        // Each relocation entry is 4 bytes
        const entry_count = reloc_size / @sizeOf(code_blocks.RelocationEntry);
        const current_offset = self.code.items.len;

        // Adjust relocation offsets and append
        for (0..entry_count) |i| {
            const entry_bytes = reloc_data[i * 4 .. (i + 1) * 4];
            var entry: code_blocks.RelocationEntry = .{ .value = @bitCast(entry_bytes[0..4].*) };

            // Adjust offset to account for code already emitted
            const new_offset = current_offset + entry.getOffset();
            if (new_offset > code_blocks.code_length_max) continue;
            entry = code_blocks.RelocationEntry.init(
                entry.getType(),
                entry.getClass(),
                @intCast(new_offset),
            );

            const entry_u32: u32 = entry.value;
            try self.relocation.appendSlice(self.vm.allocator, std.mem.asBytes(&entry_u32));
        }
    }

    // Emit machine code
    fn emitCode(self: *Self, code_cell: Cell) !void {
        // No GC root needed: appendSlice uses system allocator, not Factor heap
        if (code_cell == layouts.false_object) return;
        std.debug.assert(layouts.hasTag(code_cell, .byte_array));

        const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(code_cell));
        const code_data = ba.data();
        const code_size = layouts.untagFixnumUnsigned(ba.capacity);

        try self.code.appendSlice(self.vm.allocator, code_data[0..code_size]);
    }

    // Compile to a code block.
    // frame_size: Stack frame size (must be multiple of 16).
    // relocate: If true, initialize relocations directly inside this Scope
    // without touching uninitialized_blocks or flipping W^X a second time.
    pub fn toCodeBlock(self: *Self, block_type: code_blocks.CodeBlockType, frame_size: Cell, relocate: bool) !?*code_blocks.CodeBlock {
        // Add GC info padding (dummy for non-optimizing compiler)
        const alignment = layouts.data_alignment;
        const padding = layouts.alignCell(self.code.items.len + 4, alignment) - self.code.items.len - 4;
        for (0..padding) |_| {
            try self.code.append(self.vm.allocator, 0);
        }
        // Append dummy GC info (4 bytes of zeros)
        try self.code.appendSlice(self.vm.allocator, &[_]u8{ 0, 0, 0, 0 });
        if (self.code.items.len > code_blocks.code_length_max) return error.CodeTooLarge;

        _ = self.trimLazyArray(&self.parameters_elements, self.parameters_count);
        _ = self.trimLazyArray(&self.literals_elements, self.literals_count);

        // Calculate total size needed
        const header_size = @sizeOf(code_blocks.CodeBlock);
        const code_size = self.code.items.len;
        const total_size = layouts.alignCell(header_size + code_size, alignment);

        var jit_scope = jit_protect.Scope.init();
        defer jit_scope.deinit();

        // Allocate the relocation byte array BEFORE the code block.
        var reloc_cell: Cell = layouts.false_object;
        if (self.relocation.items.len > 0) {
            reloc_cell = self.vm.allotUninitializedByteArray(self.relocation.items.len);
            if (reloc_cell == layouts.false_object) @panic("OOM allocating relocation byte array");
            const reloc_ba: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(reloc_cell));
            @memcpy(reloc_ba.data()[0..self.relocation.items.len], self.relocation.items);
        }
        self.vm.data_roots.appendAssumeCapacity(&reloc_cell);
        defer _ = self.vm.data_roots.pop();

        // Allocate from code heap, triggering compaction if full. No further
        // Factor-heap allocation happens after this point, so `block` stays put.
        const block = self.vm.allotCodeBlock(total_size);

        // Initialize the code block header.
        block.initialize(block_type, total_size, frame_size);

        // Re-derive every stored pointer after potential GC in allotCodeBlock.
        block.owner = self.owner;
        block.relocation = reloc_cell;
        block.parameters = if (self.parameters_count > 0) self.parameters_elements else layouts.false_object;
        const literals_cell = if (self.literals_count > 0) self.literals_elements else layouts.false_object;

        // Copy machine code
        const code_dest = block.codeStart();
        @memcpy(code_dest[0..code_size], self.code.items);

        if (relocate) {
            self.vm.initializeCodeBlock(@ptrCast(block), literals_cell);
        } else if (self.vm.code) |ch| {
            ch.putUninitializedBlock(self.vm.allocator, @intFromPtr(block), literals_cell) catch {
                self.vm.initializeCodeBlock(@ptrCast(block), literals_cell);
            };
        } else {
            self.vm.initializeCodeBlock(@ptrCast(block), literals_cell);
        }

        return block;
    }
};

// Stack frame size constants
// Must match cpu-{x86.64,arm.64}.hpp. arm64 frames differ from x86-64.
pub const JIT_FRAME_SIZE: Cell = if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) 16 else 32;
pub const SIGNAL_HANDLER_STACK_FRAME_SIZE: Cell = if (builtin.cpu.arch == .riscv32) 416 else if (builtin.cpu.arch == .riscv64) 544 else if (builtin.cpu.arch == .aarch64) 288 else 192;

// Quotation-specific JIT compiler
// This implements the non-optimizing compiler that compiles quotations by
// concatenating pre-assembled machine code chunks from subprimitive templates.
pub const QuotationJit = struct {
    jit: Jit,
    elements: Cell, // Tagged array
    compiling: bool,
    relocate: bool,

    const Self = @This();

    pub fn init(vm: *FactorVM, owner: Cell, compiling: bool, relocate: bool) Self {
        // NOTE: jit.registerRoot() is NOT called here because this struct
        // will be returned by value (copied). The caller MUST call registerRoot()
        // after this struct is in its final location.
        return Self{
            .jit = Jit.init(vm, owner),
            .elements = layouts.false_object,
            .compiling = compiling,
            .relocate = relocate,
        };
    }

    /// Register the owner as a GC root. MUST be called after init() when the
    /// struct is in its final location.
    pub fn registerRoot(self: *Self) void {
        // 4 roots: owner, literals_elements, parameters_elements, elements.
        // Capacity is reserved by Jit.init().
        self.jit.vm.data_roots.appendAssumeCapacity(&self.jit.owner);
        self.jit.vm.data_roots.appendAssumeCapacity(&self.jit.literals_elements);
        self.jit.vm.data_roots.appendAssumeCapacity(&self.jit.parameters_elements);
        self.jit.vm.data_roots.appendAssumeCapacity(&self.elements);
    }

    pub fn deinit(self: *Self) void {
        _ = self.jit.vm.data_roots.pop();
        self.jit.deinit();
    }

    // Initialize with quotation's array
    pub fn initQuotation(self: *Self, quot_cell: Cell) void {
        std.debug.assert(layouts.hasTag(quot_cell, .quotation));
        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
        self.elements = quot.array;
    }

    // Get element at index from quotation array
    fn nth(self: *const Self, index: Cell) Cell {
        std.debug.assert(self.elements != layouts.false_object);
        std.debug.assert(layouts.hasTag(self.elements, .array));
        const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(self.elements));
        std.debug.assert(index < layouts.untagFixnumUnsigned(arr.capacity));
        return arr.data()[index];
    }

    // Get array length
    fn length(self: *const Self) Cell {
        std.debug.assert(self.elements != layouts.false_object);
        std.debug.assert(layouts.hasTag(self.elements, .array));
        const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(self.elements));
        return layouts.untagFixnumUnsigned(arr.capacity);
    }

    // Check for fast-if pattern: [ true-quot ] [ false-quot ] if
    fn isFastIf(self: *const Self, i: Cell, len: Cell) bool {
        if (i + 3 != len) return false;
        if (!layouts.hasTag(self.nth(i + 1), .quotation)) return false;
        const if_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.jit_if_word)];
        return self.nth(i + 2) == if_word;
    }

    // Check for primitive call pattern: byte-array primitive
    fn isPrimitiveCall(self: *const Self, i: Cell, len: Cell) bool {
        const prim_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.jit_primitive_word)];
        return (i + 2) <= len and self.nth(i + 1) == prim_word;
    }

    // Check for dip pattern: [ quot ] dip
    fn isFastDip(self: *const Self, i: Cell, len: Cell) bool {
        const dip_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.jit_dip_word)];
        return (i + 2) <= len and self.nth(i + 1) == dip_word;
    }

    // Check for 2dip pattern: [ quot ] 2dip
    fn isFast2Dip(self: *const Self, i: Cell, len: Cell) bool {
        const dip2_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.jit_2dip_word)];
        return (i + 2) <= len and self.nth(i + 1) == dip2_word;
    }

    // Check for 3dip pattern: [ quot ] 3dip
    fn isFast3Dip(self: *const Self, i: Cell, len: Cell) bool {
        const dip3_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.jit_3dip_word)];
        return (i + 2) <= len and self.nth(i + 1) == dip3_word;
    }

    // Check for declare pattern: { decl } declare
    fn isDeclare(self: *const Self, i: Cell, len: Cell) bool {
        const declare_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.jit_declare_word)];
        return (i + 2) <= len and self.nth(i + 1) == declare_word;
    }

    // Check for mega lookup pattern: methods index cache mega-lookup
    fn isMegaLookup(self: *const Self, i: Cell, len: Cell) bool {
        if (i + 4 > len) return false;
        if (!layouts.hasTag(self.nth(i + 1), .fixnum)) return false;
        if (!layouts.hasTag(self.nth(i + 2), .array)) return false;
        const mega_word = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.mega_lookup_word)];
        return self.nth(i + 3) == mega_word;
    }

    // Check if word is a special subprimitive (signal handlers, unwinders)
    fn isSpecialSubprimitive(self: *const Self, obj: Cell) bool {
        const signal_handler = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.signal_handler_word)];
        const leaf_signal = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.leaf_signal_handler_word)];
        const unwind = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.unwind_native_frames_word)];
        const pic_miss_resume = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.pic_miss_resume_word)];
        return obj == signal_handler or obj == leaf_signal or obj == unwind or obj == pic_miss_resume;
    }

    // Check if quotation needs a stack frame
    // All quotations want a stack frame, except if they contain:
    //   1) calls to the special subprimitives
    //   2) mega cache lookups
    fn hasStackFrame(self: *const Self) bool {
        const len = self.length();
        for (0..len) |i| {
            const obj = self.nth(i);
            const tag = layouts.typeTag(obj);
            if (tag == .word and self.isSpecialSubprimitive(obj)) {
                return false;
            }
            if (tag == .array and self.isMegaLookup(i, len)) {
                return false;
            }
        }
        return true;
    }

    // Emit epilog if needed
    fn emitEpilog(self: *Self, needed: bool) !void {
        if (needed) {
            try self.jit.emit(.safepoint);
            try self.jit.emit(.epilog);
        }
    }

    // Emit a quotation reference (compile if needed)
    fn emitQuotation(self: *Self, quot_cell: Cell) !void {
        std.debug.assert(layouts.hasTag(quot_cell, .quotation));

        // Each recursion level (emitQuotation → jitCompileQuotation →
        // jitCompileQuotationWithOwner → registerRoot) pushes 8 data roots, plus
        // up to 6 more inside iterateQuotation / emitMegaCacheLookup / toCodeBlock.
        // Reserve 16 slots so appendAssumeCapacity calls never overflow.
        self.jit.vm.data_roots.ensureUnusedCapacity(self.jit.vm.allocator, 16) catch
            self.jit.vm.memoryError();

        // CRITICAL: Root the quotation before any operation that can trigger GC.
        // jitCompileQuotation (called below) can trigger nursery GC, moving
        // this quotation.  Without rooting, the stale quot_cell would be
        // embedded as a literal in the parent code block, causing crashes
        // when the compiled code later dereferences it.
        var rooted_quot = quot_cell;
        self.jit.vm.data_roots.appendAssumeCapacity(&rooted_quot);
        defer _ = self.jit.vm.data_roots.pop();

        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(rooted_quot));

        if (quot.array == layouts.false_object) {
            try self.jit.literal(rooted_quot);
            return;
        }

        const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(quot.array));

        if (layouts.untagFixnumUnsigned(arr.capacity) == 1) {
            const first = arr.data()[0];
            if (layouts.hasTag(first, .word)) {
                try self.jit.literal(first);
                return;
            }
        }

        if (self.compiling) {
            self.jit.vm.jitCompileQuotation(rooted_quot, self.relocate);
        }

        try self.jit.literal(rooted_quot);
    }

    // Main iteration over quotation elements
    pub fn iterateQuotation(self: *Self) !void {
        const stack_frame = self.hasStackFrame();

        // Emit prolog if needed
        if (stack_frame) {
            try self.jit.emit(.safepoint);
            try self.jit.emit(.prolog);
        }

        const len = self.length();
        var tail_call = false;

        var i: Cell = 0;
        while (i < len) : (i += 1) {
            const obj = self.nth(i);
            const tag = layouts.typeTag(obj);

            switch (tag) {
                .word => {
                    const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(obj));
                    // Check for subprimitive
                    if (word.subprimitive != layouts.false_object) {
                        tail_call = try self.jit.emitSubprimitive(obj, i == len - 1, stack_frame);
                    } else if (i == len - 1) {
                        // Tail position - emit jump
                        try self.emitEpilog(stack_frame);
                        tail_call = true;
                        try self.wordJump(obj);
                    } else {
                        // Non-tail position - emit call
                        try self.wordCall(obj);
                    }
                },
                .wrapper => {
                    // Push wrapped object
                    const wrapper: *const layouts.Wrapper = @ptrFromInt(layouts.UNTAG(obj));
                    try self.push(wrapper.object);
                },
                .byte_array => {
                    // Check for primitive call pattern
                    if (self.isPrimitiveCall(i, len)) {
                        var rooted_obj = obj;
                        self.jit.vm.data_roots.appendAssumeCapacity(&rooted_obj);
                        defer _ = self.jit.vm.data_roots.pop();
                        // 32-bit x86 jit-load-vm emits rel-vm relocation
                        // this with #ifdef FACTOR_X86 (32-bit only, NOT
                        // FACTOR_AMD64). On x86-64 and ARM64 the VM pointer
                        // lives in a register, so no extra parameter.
                        if (comptime cpu.Arch.current() == .x86) {
                            try self.jit.parameter(layouts.tagFixnum(0));
                        }
                        try self.jit.parameter(rooted_obj);
                        try self.jit.parameter(layouts.false_object);
                        try self.jit.emit(.primitive);
                        i += 1; // Skip the primitive word
                    } else {
                        try self.push(obj);
                    }
                },
                .quotation => {
                    // Check for fast-if pattern: [ true ] [ false ] if
                    if (self.isFastIf(i, len)) {
                        try self.emitEpilog(stack_frame);
                        tail_call = true;
                        try self.emitQuotation(self.nth(i));
                        try self.emitQuotation(self.nth(i + 1));
                        try self.jit.emit(.jit_if);
                        i += 2;
                    }
                    // Check for dip patterns
                    else if (self.isFastDip(i, len)) {
                        try self.emitQuotation(obj);
                        try self.jit.emit(.dip);
                        i += 1;
                    } else if (self.isFast2Dip(i, len)) {
                        try self.emitQuotation(obj);
                        try self.jit.emit(.two_dip);
                        i += 1;
                    } else if (self.isFast3Dip(i, len)) {
                        try self.emitQuotation(obj);
                        try self.jit.emit(.three_dip);
                        i += 1;
                    } else {
                        try self.push(obj);
                    }
                },
                .array => {
                    // Check for mega lookup pattern
                    if (self.isMegaLookup(i, len)) {
                        tail_call = true;
                        try self.emitMegaCacheLookup(
                            self.nth(i),
                            layouts.untagFixnum(self.nth(i + 1)),
                            self.nth(i + 2),
                        );
                        i += 3;
                    }
                    // Check for declare pattern (ignore declarations)
                    else if (self.isDeclare(i, len)) {
                        i += 1;
                    } else {
                        try self.push(obj);
                    }
                },
                else => {
                    try self.push(obj);
                },
            }
        }

        // Emit return if no tail call was made
        if (!tail_call) {
            try self.emitEpilog(stack_frame);
            try self.jit.emit(.return_template);
        }
    }

    // Push a literal onto the data stack
    fn push(self: *Self, value: Cell) !void {
        try self.jit.emitWithLiteral(.push_literal, value);
    }

    // Emit word call
    fn wordCall(self: *Self, word_cell: Cell) !void {
        try self.jit.emitWithLiteral(.word_call, word_cell);
    }

    // Emit word jump (tail call)
    fn wordJump(self: *Self, word_cell: Cell) !void {
        var rooted_word = word_cell;
        self.jit.vm.data_roots.appendAssumeCapacity(&rooted_word);
        defer _ = self.jit.vm.data_roots.pop();

        // On 32-bit platforms, emit an extra literal for xt_tail_pic_offset
        const is_64bit = @sizeOf(Cell) == 8;
        if (!is_64bit and builtin.cpu.arch != .riscv32) {
            const xt_tail_pic_offset: Fixnum = if (comptime cpu.Arch.current().isX86Family()) 5 else 4;
            try self.jit.literal(layouts.tagFixnum(xt_tail_pic_offset));
        }
        try self.jit.literal(rooted_word);
        try self.jit.emit(.word_jump);
    }

    // Emit mega cache lookup
    // data_root<array> for both methods and cache
    fn emitMegaCacheLookup(self: *Self, methods_in: Cell, index: Fixnum, cache_in: Cell) !void {
        const vm = self.jit.vm;

        // Root methods and cache to protect from GC during code emission.
        // emitWithLiteral, push, and wordCall can all trigger nursery GC.
        var methods = methods_in;
        var cache = cache_in;
        vm.data_roots.appendAssumeCapacity(&methods);
        defer _ = vm.data_roots.pop();
        vm.data_roots.appendAssumeCapacity(&cache);
        defer _ = vm.data_roots.pop();

        // Load object from datastack at offset
        const offset = layouts.tagFixnum(-index * @as(Fixnum, @sizeOf(Cell)));
        try self.jit.emitWithLiteral(.pic_load, offset);

        // Do cache lookup
        try self.jit.emitWithLiteral(.mega_lookup, cache);

        // Cache miss path
        try self.jit.emit(.prolog);
        try self.push(methods);
        try self.push(layouts.tagFixnum(index));
        try self.push(cache);
        const mega_miss = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.mega_miss_word)];
        try self.wordCall(mega_miss);
        try self.jit.emit(.epilog);
        try self.jit.emit(.execute);
    }

    // Get stack frame size for a word
    pub fn wordStackFrameSize(self: *const Self, obj: Cell) Cell {
        const signal_handler = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.signal_handler_word)];
        const leaf_signal = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.leaf_signal_handler_word)];
        const unwind = self.jit.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.unwind_native_frames_word)];
        if (obj == signal_handler or obj == leaf_signal or obj == unwind) {
            return SIGNAL_HANDLER_STACK_FRAME_SIZE;
        }
        return JIT_FRAME_SIZE;
    }

    // Compile to code block
    pub fn toCodeBlock(self: *Self, frame_size: Cell, relocate: bool) !?*code_blocks.CodeBlock {
        return try self.jit.toCodeBlock(.unoptimized, frame_size, relocate);
    }
};

// Check if quotation is compiled (not lazy)
pub fn isQuotationCompiled(vm: *FactorVM, quot: *const layouts.Quotation) bool {
    if (quot.entry_point == 0) return false;
    return quot.entry_point != vm.lazyJitCompileEntryPoint();
}

// Lazy JIT compilation - compile quotation on first use
pub fn lazyJitCompile(vm: *FactorVM, quot_cell: Cell) Cell {
    std.debug.assert(layouts.hasTag(quot_cell, .quotation));

    var rooted_quot = quot_cell;
    vm.data_roots.appendAssumeCapacity(&rooted_quot);
    defer _ = vm.data_roots.pop();

    var quot: *layouts.Quotation = @ptrFromInt(layouts.UNTAG(rooted_quot));

    if (isQuotationCompiled(vm, quot)) return rooted_quot;

    const compiled = vm.jitCompileQuotationWithOwner(rooted_quot, rooted_quot, true);

    // Re-derive quot from rooted_quot after compilation (GC may have moved it).
    quot = @ptrFromInt(layouts.UNTAG(rooted_quot));

    if (compiled) |cb| {
        quot.entry_point = cb.entryPoint();
    }

    return rooted_quot;
}

// Tests
test "jit byte buffer" {
    const allocator = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);

    try buf.appendSlice(allocator, &[_]u8{ 1, 2, 3 });
    try buf.append(allocator, 4);

    try std.testing.expectEqual(@as(usize, 4), buf.items.len);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 1, 2, 3, 4 }, buf.items);
}

test "jit cell buffer" {
    const allocator = std.testing.allocator;
    var buf: std.ArrayList(Cell) = .empty;
    defer buf.deinit(allocator);

    try buf.append(allocator, 100);
    try buf.append(allocator, 200);

    try std.testing.expectEqual(@as(usize, 2), buf.items.len);
    try std.testing.expectEqualSlices(Cell, &[_]Cell{ 100, 200 }, buf.items);
}
