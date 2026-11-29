// Fallback interpreter for startup quotations that have no compiled entry
// point (boot image before JIT, tests). Production path is vm.cToFactor.
// Intentionally limited: do not grow this into a second execution engine.
const std = @import("std");

const contexts = @import("contexts.zig");
const layouts = @import("layouts.zig");
const objects = @import("objects.zig");
const primitives = @import("primitives.zig");
const vm_mod = @import("vm.zig");

const Cell = layouts.Cell;
const Fixnum = layouts.Fixnum;
const FactorVM = vm_mod.FactorVM;

pub const ExecutionError = error{
    StackUnderflow,
    StackOverflow,
    InvalidQuotation,
    InvalidWord,
    UndefinedWord,
    TypeError,
    NotImplemented,
};

pub const Interpreter = struct {
    vm: *FactorVM,
    recursion_depth: u32,

    const max_recursion_depth: u32 = 100000;
    const Self = @This();

    pub fn init(vm: *FactorVM) Self {
        return Self{ .vm = vm, .recursion_depth = 0 };
    }

    pub fn executeQuotation(self: *Self, quot_cell: Cell) ExecutionError!void {
        self.recursion_depth += 1;
        defer self.recursion_depth -= 1;

        if (self.recursion_depth > max_recursion_depth) {
            return ExecutionError.StackOverflow;
        }

        if (!layouts.hasTag(quot_cell, .quotation)) {
            return ExecutionError.InvalidQuotation;
        }

        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
        var arr_cell = quot.array;

        if (!layouts.hasTag(arr_cell, .array)) {
            return ExecutionError.InvalidQuotation;
        }

        // A primitive executed below can move the quotation's array and its
        // elements. Keep the array alive and reload its data after each call.
        self.vm.data_roots.ensureUnusedCapacity(self.vm.allocator, 1) catch self.vm.memoryError();
        self.vm.data_roots.appendAssumeCapacity(&arr_cell);
        defer _ = self.vm.data_roots.pop();

        const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(arr_cell));
        const len = layouts.untagFixnumUnsigned(arr.capacity);

        if (len > 1000) {
            return ExecutionError.InvalidQuotation;
        }

        const data = arr.data();

        if (len == 4 and self.isMegaCacheLookupPattern(data[0..4], len)) {
            try self.executeMegaCacheLookup(data[0..4]);
            return;
        }

        for (0..len) |i| {
            const current_array: *const layouts.Array = @ptrFromInt(layouts.UNTAG(arr_cell));
            const elem = current_array.data()[i];
            try self.executeElement(elem);
        }
    }

    fn isMegaCacheLookupPattern(self: *Self, data: []const Cell, len: Cell) bool {
        if (len != 4) return false;

        if (!layouts.hasTag(data[0], .array)) return false;
        if (!layouts.hasTag(data[1], .fixnum)) return false;
        if (!layouts.hasTag(data[2], .array)) return false;
        if (!layouts.hasTag(data[3], .word)) return false;

        const mega_lookup_word = self.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.mega_lookup_word)];
        return data[3] == mega_lookup_word;
    }

    fn executeMegaCacheLookup(self: *Self, data: []const Cell) ExecutionError!void {
        const ctx = self.vm.vm_asm.ctx;

        const methods_cell = data[0];
        const index_fixnum = data[1];
        const index = layouts.untagFixnum(index_fixnum);

        const index_usize: usize = @intCast(index);
        const obj_addr = ctx.datastack - (index_usize * @sizeOf(Cell));
        const obj = @as(*const Cell, @ptrFromInt(obj_addr)).*;

        const method = primitives.lookupMethod(obj, methods_cell);

        const method_tag = layouts.typeTag(method);
        switch (method_tag) {
            .quotation => try self.executeQuotation(method),
            .word => try self.executeWord(method),
            else => return ExecutionError.TypeError,
        }
    }

    fn executeElement(self: *Self, elem: Cell) ExecutionError!void {
        const tag = layouts.typeTag(elem);

        switch (tag) {
            .word => try self.executeWord(elem),
            .quotation => {
                self.vm.push(elem);
            },
            .wrapper => {
                const wrapper: *const layouts.Wrapper = @ptrFromInt(layouts.UNTAG(elem));
                self.vm.push(wrapper.object);
            },
            else => {
                self.vm.push(elem);
            },
        }
    }

    fn executeWord(self: *Self, word_cell: Cell) ExecutionError!void {
        const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));

        if (try self.tryExecuteBuiltin(word)) return;

        const def = word.def;
        if (def == layouts.false_object) {
            return ExecutionError.UndefinedWord;
        }

        if (layouts.hasTag(def, .quotation)) {
            const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(def));
            if (quot.array != layouts.false_object and layouts.hasTag(quot.array, .array)) {
                const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(quot.array));
                const arr_len = layouts.untagFixnumUnsigned(arr.capacity);
                if (arr_len > 0 and arr.data()[0] == word_cell) {
                    @panic("Sub-primitive word not implemented - would cause infinite recursion");
                }
            }
        }

        try self.executeQuotation(def);
    }

    fn wordNameEquals(word: *const layouts.Word, target: []const u8) bool {
        if (word.name == layouts.false_object) return false;
        if (!layouts.hasTag(word.name, .string)) return false;
        const str: *const layouts.String = @ptrFromInt(layouts.UNTAG(word.name));
        const len = layouts.untagFixnumUnsigned(str.length);
        if (len != target.len) return false;
        const data = str.data();
        for (0..len) |i| {
            const ch: u8 = @truncate(data[i]);
            if (ch != target[i]) return false;
        }
        return true;
    }

    fn trueObject(self: *Self) Cell {
        return self.vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.canonical_true)];
    }

    fn boolObject(self: *Self, cond: bool) Cell {
        return if (cond) self.trueObject() else layouts.false_object;
    }

    fn tryExecuteBuiltin(self: *Self, word: *const layouts.Word) ExecutionError!bool {
        const ctx = self.vm.vm_asm.ctx;

        if (wordNameEquals(word, "swap")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(y);
            ctx.push(x);
        } else if (wordNameEquals(word, "dup")) {
            ctx.push(ctx.peek());
        } else if (wordNameEquals(word, "drop")) {
            _ = ctx.pop();
        } else if (wordNameEquals(word, "over")) {
            const y = ctx.pop();
            const x = ctx.peek();
            ctx.push(y);
            ctx.push(x);
        } else if (wordNameEquals(word, "rot")) {
            const z = ctx.pop();
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(y);
            ctx.push(z);
            ctx.push(x);
        } else if (wordNameEquals(word, "-rot")) {
            const z = ctx.pop();
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(z);
            ctx.push(x);
            ctx.push(y);
        } else if (wordNameEquals(word, "2dup")) {
            const y = ctx.pop();
            const x = ctx.peek();
            ctx.push(y);
            ctx.push(x);
            ctx.push(y);
        } else if (wordNameEquals(word, "2drop")) {
            _ = ctx.pop();
            _ = ctx.pop();
        } else if (wordNameEquals(word, "3dup")) {
            const z = ctx.pop();
            const y = ctx.pop();
            const x = ctx.peek();
            ctx.push(y);
            ctx.push(z);
            ctx.push(x);
            ctx.push(y);
            ctx.push(z);
        } else if (wordNameEquals(word, "pick")) {
            const z = ctx.pop();
            const y = ctx.pop();
            const x = ctx.peek();
            ctx.push(y);
            ctx.push(z);
            ctx.push(x);
        } else if (wordNameEquals(word, "nip")) {
            const y = ctx.pop();
            _ = ctx.pop();
            ctx.push(y);
        } else if (wordNameEquals(word, "dupd")) {
            const y = ctx.pop();
            const x = ctx.peek();
            ctx.push(x);
            ctx.push(y);
        } else if (wordNameEquals(word, "swapd")) {
            const z = ctx.pop();
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(y);
            ctx.push(x);
            ctx.push(z);
        } else if (wordNameEquals(word, "die")) {
            primitives.diag.primitive_die(&self.vm.vm_asm);
        } else if (wordNameEquals(word, "call")) {
            try self.executeQuotation(ctx.pop());
        } else if (wordNameEquals(word, "dip")) {
            try self.dip();
        } else if (wordNameEquals(word, "keep")) {
            try self.keep();
        } else if (wordNameEquals(word, "if")) {
            const false_quot = ctx.pop();
            const true_quot = ctx.pop();
            const cond = ctx.pop();
            try self.executeQuotation(if (cond == layouts.false_object) false_quot else true_quot);
        } else if (wordNameEquals(word, "?")) {
            const false_val = ctx.pop();
            const true_val = ctx.pop();
            const cond = ctx.pop();
            ctx.push(if (cond == layouts.false_object) false_val else true_val);
        } else if (wordNameEquals(word, "do-primitive")) {
            const name_cell = ctx.pop();
            if (layouts.hasTag(name_cell, .byte_array)) {
                const ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(name_cell));
                const cap = layouts.untagFixnumUnsigned(ba.capacity);
                const name = std.mem.sliceTo(ba.data()[0..cap], 0);
                if (primitives.lookupPrimitive(name)) |prim_fn| {
                    prim_fn(&self.vm.vm_asm);
                }
            }
        } else if (wordNameEquals(word, "all-instances")) {
            primitives.diag.primitive_all_instances(&self.vm.vm_asm);
        } else if (wordNameEquals(word, "special-object")) {
            primitives.ctx.primitive_special_object(&self.vm.vm_asm);
        } else if (wordNameEquals(word, "fwrite")) {
            primitives.io_prims.primitive_fwrite(&self.vm.vm_asm);
        } else if (wordNameEquals(word, "fflush")) {
            primitives.io_prims.primitive_fflush(&self.vm.vm_asm);
        } else if (wordNameEquals(word, "tag")) {
            ctx.push(layouts.tagFixnum(@intCast(layouts.TAG(ctx.pop()))));
        } else if (wordNameEquals(word, "length")) {
            const seq = ctx.pop();
            const tag = layouts.typeTag(seq);
            const addr = layouts.UNTAG(seq);
            const len: u64 = switch (tag) {
                .array => layouts.untagFixnumUnsigned(@as(*const layouts.Array, @ptrFromInt(addr)).capacity),
                .string => layouts.untagFixnumUnsigned(@as(*const layouts.String, @ptrFromInt(addr)).length),
                .byte_array => layouts.untagFixnumUnsigned(@as(*const layouts.ByteArray, @ptrFromInt(addr)).capacity),
                .quotation => blk: {
                    const quot: *const layouts.Quotation = @ptrFromInt(addr);
                    const arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(quot.array));
                    break :blk layouts.untagFixnumUnsigned(arr.capacity);
                },
                else => 0,
            };
            ctx.push(layouts.tagFixnum(@intCast(len)));
        } else if (wordNameEquals(word, "fixnum+") or wordNameEquals(word, "fixnum+fast")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(layouts.tagFixnum(layouts.untagFixnum(x) +% layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum-") or wordNameEquals(word, "fixnum-fast")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(layouts.tagFixnum(layouts.untagFixnum(x) -% layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum*") or wordNameEquals(word, "fixnum*fast")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(layouts.tagFixnum(layouts.untagFixnum(x) *% layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum-bitand")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(layouts.tagFixnum(layouts.untagFixnum(x) & layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum-bitor")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(layouts.tagFixnum(layouts.untagFixnum(x) | layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum-bitxor")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(layouts.tagFixnum(layouts.untagFixnum(x) ^ layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum-bitnot")) {
            ctx.push(layouts.tagFixnum(~layouts.untagFixnum(ctx.pop())));
        } else if (wordNameEquals(word, "fixnum-shift")) {
            const n_val = layouts.untagFixnum(ctx.pop());
            const x_val = layouts.untagFixnum(ctx.pop());
            const result = if (n_val >= 0)
                if (n_val < @bitSizeOf(Fixnum)) x_val << @intCast(n_val) else @as(Fixnum, 0)
            else
                x_val >> @as(layouts.CellShift, @intCast(@min(@bitSizeOf(Fixnum) - 1, -n_val)));
            ctx.push(layouts.tagFixnum(result));
        } else if (wordNameEquals(word, "fixnum<")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(self.boolObject(layouts.untagFixnum(x) < layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum<=")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(self.boolObject(layouts.untagFixnum(x) <= layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum>")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(self.boolObject(layouts.untagFixnum(x) > layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "fixnum>=")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(self.boolObject(layouts.untagFixnum(x) >= layouts.untagFixnum(y)));
        } else if (wordNameEquals(word, "both-fixnums?")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(self.boolObject(layouts.hasTag(x, .fixnum) and layouts.hasTag(y, .fixnum)));
        } else if (wordNameEquals(word, "eq?")) {
            const y = ctx.pop();
            const x = ctx.pop();
            ctx.push(self.boolObject(x == y));
        } else {
            return false;
        }
        return true;
    }

    pub fn call(self: *Self) ExecutionError!void {
        const quot = self.vm.pop();
        try self.executeQuotation(quot);
    }

    pub fn execute(self: *Self) ExecutionError!void {
        const word = self.vm.pop();
        try self.executeWord(word);
    }

    pub fn ifCombinator(self: *Self) ExecutionError!void {
        const false_quot = self.vm.pop();
        const true_quot = self.vm.pop();
        const cond = self.vm.pop();

        if (cond != layouts.false_object) {
            try self.executeQuotation(true_quot);
        } else {
            try self.executeQuotation(false_quot);
        }
    }

    pub fn dip(self: *Self) ExecutionError!void {
        const ctx = self.vm.vm_asm.ctx;
        const quot = ctx.pop();
        const x = ctx.pop();
        ctx.pushRetain(x);
        try self.executeQuotation(quot);
        const x_restored = ctx.popRetain();
        ctx.push(x_restored);
    }

    pub fn keep(self: *Self) ExecutionError!void {
        const ctx = self.vm.vm_asm.ctx;
        const quot = ctx.pop();
        const x = ctx.peek();
        ctx.pushRetain(x);
        try self.executeQuotation(quot);
        const x_restored = ctx.popRetain();
        ctx.push(x_restored);
    }
};

pub fn runFactor(vm: *FactorVM) !void {
    const startup_quot = vm.specialObject(objects.SpecialObject.startup_quot);

    if (startup_quot == layouts.false_object) {
        return;
    }

    if (layouts.hasTag(startup_quot, .quotation)) {
        const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(startup_quot));

        if (quot.entry_point != 0) {
            vm.cToFactor(startup_quot);
            return;
        }
    }

    var interp = Interpreter.init(vm);
    try interp.executeQuotation(startup_quot);
}

test "interpreter basic literals" {
    const allocator = std.testing.allocator;
    var vm = try FactorVM.init(allocator);
    defer vm.deinit();

    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();

    var interp = Interpreter.init(vm);

    try interp.executeElement(layouts.tagFixnum(42));

    const result = vm.pop();
    try std.testing.expectEqual(layouts.tagFixnum(42), result);
}

fn testWord(vm: *FactorVM, name: []const u8) Cell {
    const name_cell = vm.allotObject(.string, @sizeOf(layouts.String) + name.len).?;
    const str: *layouts.String = @ptrFromInt(layouts.UNTAG(name_cell));
    str.length = layouts.tagFixnum(@intCast(name.len));
    str.aux = layouts.false_object;
    str.hashcode_field = layouts.false_object;
    @memcpy(str.data()[0..name.len], name);
    const cell = vm.allotObject(.word, @sizeOf(layouts.Word)).?;
    const word: *layouts.Word = @ptrFromInt(layouts.UNTAG(cell));
    word.* = .{
        .header = word.header,
        .hashcode_field = layouts.false_object,
        .name = name_cell,
        .vocabulary = layouts.false_object,
        .def = layouts.false_object,
        .props = layouts.false_object,
        .pic_def = layouts.false_object,
        .pic_tail_def = layouts.false_object,
        .subprimitive = layouts.false_object,
        .entry_point = 0,
    };
    return cell;
}

fn testQuotation(vm: *FactorVM, elements: []const Cell) Cell {
    const array = vm.allotArray(elements.len, layouts.false_object).?;
    const arr: *layouts.Array = @ptrFromInt(layouts.UNTAG(array));
    @memcpy(arr.data()[0..elements.len], elements);
    const cell = vm.allotObject(.quotation, @sizeOf(layouts.Quotation)).?;
    const quot: *layouts.Quotation = @ptrFromInt(layouts.UNTAG(cell));
    quot.* = .{
        .header = quot.header,
        .array = array,
        .cached_effect = layouts.false_object,
        .cache_counter = layouts.false_object,
        .entry_point = 0,
    };
    return cell;
}

test "interpreter roots remaining literals and dip values across moving GC" {
    const allocator = std.testing.allocator;
    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    const heap = try @import("data_heap.zig").DataHeap.init(allocator, 4096, 4096, 8192);
    vm.setDataHeap(heap);
    var collector = @import("gc.zig").GarbageCollector.init(allocator, vm, heap);
    vm.gc = &collector;
    defer {
        vm.gc = null;
        collector.deinit();
        vm.cards_array = null;
        vm.decks_array = null;
        vm.deinit();
        heap.deinit();
    }

    // Construction fits entirely in the nursery. Both byte arrays become
    // reachable only through interpreter state when do-primitive collects.
    const do_primitive = testWord(vm, "do-primitive");
    const dip_word = testWord(vm, "dip");
    const saved = vm.allotByteArray(8);
    const literal = vm.allotByteArray(8);
    const prim_name_bytes = "primitive_minor_gc\x00";
    const prim_name = vm.allotByteArray(prim_name_bytes.len);
    const prim_name_ba: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(prim_name));
    @memcpy(prim_name_ba.data()[0..prim_name_bytes.len], prim_name_bytes);
    const inner = testQuotation(vm, &.{ prim_name, do_primitive, literal });
    const outer = testQuotation(vm, &.{ saved, inner, dip_word });
    var interp = Interpreter.init(vm);
    try interp.executeQuotation(outer);

    const restored = vm.pop();
    const pushed = vm.pop();
    try std.testing.expect(restored != saved);
    try std.testing.expect(pushed != literal);
    for ([_]Cell{ restored, pushed }) |cell| {
        try std.testing.expect(layouts.hasTag(cell, .byte_array));
        try std.testing.expect(layouts.UNTAG(cell) >= heap.aging.start);
        try std.testing.expect(layouts.UNTAG(cell) < heap.aging.here);
    }
    try std.testing.expectEqual(@as(usize, 0), vm.data_roots.items.len);
}
