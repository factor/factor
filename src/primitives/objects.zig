// primitives/objects.zig - Object creation, slot access, arrays, strings, words

const std = @import("std");
const bignum = @import("../bignum.zig");
const code_blocks = @import("../code_blocks.zig");
const layouts = @import("../layouts.zig");
const math = @import("../fixnum.zig");
const objects = @import("../objects.zig");
const slot_visitor = @import("../slot_visitor.zig");
const jit_protect = @import("../jit_protect.zig");
const vm_mod = @import("../vm.zig");
const diagnostics = @import("diagnostics.zig");

const Cell = layouts.Cell;
const CodeBlock = code_blocks.CodeBlock;
const Fixnum = layouts.Fixnum;
const FactorVM = vm_mod.FactorVM;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

const array_size_max: Cell = @as(Cell, 1) << (@bitSizeOf(Cell) - layouts.tag_bits - 2);

// Validate and unbox an array size from a cell value.
// For bignums that don't fit in fixnum, throws out_of_fixnum_range.
// For values out of array size range, throws array_size.
inline fn unboxArraySize(vm: *FactorVM, obj: Cell) Cell {
    if ((obj & layouts.tag_mask) == 0) {
        const u = obj >> @intCast(layouts.tag_bits);
        if (u < array_size_max) return u;
    }
    return unboxArraySizeSlow(vm, obj);
}

noinline fn unboxArraySizeSlow(vm: *FactorVM, obj: Cell) Cell {
    var n: Fixnum = undefined;

    const tag = layouts.typeTag(obj);
    switch (tag) {
        .fixnum => {
            n = layouts.untagFixnum(obj);
        },
        .bignum => {
            // Try to convert bignum to fixnum
            const bn: *const bignum.Bignum = @ptrFromInt(layouts.UNTAG(obj));
            if (!bignum.fitsFixnum(bn)) {
                // Bignum too large for fixnum - throw out_of_fixnum_range
                vm.fixnumRangeError(obj);
            }
            n = bignum.toFixnum(bn);
        },
        else => vm.fixnumRangeError(obj),
    }

    // Check array size bounds
    if (n >= 0 and @as(Cell, @intCast(n)) < array_size_max) {
        return @intCast(n);
    }
    vm.generalError(.array_size, obj, layouts.tagFixnum(@intCast(array_size_max)));
}

// --- Object Primitives ---

pub export fn primitive_clone(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    var obj = vm.peek();
    const tag = layouts.typeTag(obj);

    if (tag == .fixnum or obj == layouts.false_object) {
        return;
    }

    if (tag == .tuple) {
        const tuple: *const layouts.Tuple = @ptrFromInt(layouts.UNTAG(obj));
        std.debug.assert(tuple.header != tuple.layout);
        std.debug.assert(layouts.hasTag(tuple.layout, .array));
    }

    // Root the object - allocation can trigger GC which may move it
    vm.data_roots.appendAssumeCapacity(&obj);
    defer _ = vm.data_roots.pop();

    // Compute object size
    const size = slot_visitor.objectSize(layouts.UNTAG(obj));
    if (size == 0) return;

    // Allocate via the general path so objects larger than the nursery are
    // placed directly in tenured space (allotObject -> allotLargeObject).
    // The previous nursery-only path raised a spurious "memory error" whenever
    // the clone exceeded the nursery (e.g. large hash-sets in benchmark.hash-sets).
    const tagged_dst = vm.allotObject(tag, size) orelse vm.memoryError();
    const dst_addr = layouts.UNTAG(tagged_dst);

    // After potential GC, re-derive source pointer from rooted obj
    const src_ptr: [*]const u8 = @ptrFromInt(layouts.UNTAG(obj));
    const dst_ptr: [*]u8 = @ptrFromInt(dst_addr);

    // Copy entire object (overwrites the freshly-set header with the source's)
    @memcpy(dst_ptr[0..size], src_ptr[0..size]);

    // Reset hashcode (bits 6+ of header), keeping free/forwarding/tag bits
    const dst_obj: *layouts.Object = @ptrFromInt(dst_addr);
    dst_obj.header = dst_obj.header & 0x3F;

    vm.replace(tagged_dst);
}

pub export fn primitive_wrapper(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( obj -- wrapper )
    const tagged = vm.allotObject(.wrapper, @sizeOf(layouts.Wrapper)) orelse vm.memoryError();

    // Peek AFTER allotObject (which may trigger GC and move stack values)
    const obj = vm.peek();

    const wrapper: *layouts.Wrapper = @ptrFromInt(layouts.UNTAG(tagged));
    wrapper.object = obj;
    vm.replace(tagged);
}

// --- Slot Access ---

pub export fn primitive_slot(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    // ( obj n -- value )
    const n = layouts.untagFixnum(ctx.pop());
    const obj = ctx.pop();
    const obj_ptr: *const layouts.Object = @ptrFromInt(layouts.UNTAG(obj));
    const slots = obj_ptr.slots();
    const value = slots[@intCast(n)];

    ctx.push(value);
}

pub export fn primitive_set_slot(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    // ( value obj n -- )
    const n = layouts.untagFixnum(ctx.pop());
    const obj = ctx.pop();
    const value = ctx.pop();
    const obj_ptr: *layouts.Object = @ptrFromInt(layouts.UNTAG(obj));
    const slots = obj_ptr.slots();
    const slot_ptr = &slots[@intCast(n)];
    slot_ptr.* = value;
    vm.writeBarrierKnownHeapWithValue(slot_ptr, value);
}

// --- Tuple Allocation ---

pub export fn primitive_tuple(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( layout -- tuple )
    // Use peek/replace pattern for GC safety - layout stays on stack during potential GC
    var layout_cell = vm.peek();

    // NOTE: tuple_layout objects have tag ARRAY (2), not TUPLE (7)!
    // This is because in Factor, tuple_layout extends array.
    vm.checkTag(layout_cell, .array);

    var layout: *const layouts.TupleLayout = @ptrFromInt(layouts.UNTAG(layout_cell));
    const num_slots = layouts.untagFixnumUnsigned(layout.size);
    const tuple_size = @sizeOf(layouts.Tuple) + num_slots * @sizeOf(Cell);

    // Allocate tuple (may trigger GC)
    const tagged = vm.allotObject(.tuple, tuple_size) orelse vm.memoryError();

    // Re-read layout from stack in case GC moved it
    layout_cell = vm.peek();
    layout = @ptrFromInt(layouts.UNTAG(layout_cell));

    const tuple: *layouts.Tuple = @ptrFromInt(layouts.UNTAG(tagged));
    tuple.layout = layout_cell;

    // Fill slots with f (false_object)
    @memset(tuple.data()[0..num_slots], layouts.false_object);

    std.debug.assert(tuple.header == (@as(Cell, @backingInt(layouts.TypeTag.tuple)) << 2));
    std.debug.assert(tuple.layout == layout_cell);

    vm.replace(tagged);
}

pub export fn primitive_tuple_boa(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    // ( slot-values... layout -- tuple )
    // Create a new tuple filling slots from the stack (BOA = By Order of Arguments)
    // Pop the layout and root it locally so we can bulk-copy the remaining
    // stack cells.
    var layout_cell = ctx.pop();

    // NOTE: tuple_layout objects have tag ARRAY (2), not TUPLE (7)!
    vm.checkTag(layout_cell, .array);

    vm.data_roots.appendAssumeCapacity(&layout_cell);
    defer _ = vm.data_roots.pop();

    const layout: *const layouts.TupleLayout = @ptrFromInt(layouts.UNTAG(layout_cell));
    const num_slots = layouts.untagFixnumUnsigned(layout.size);
    const tuple_size = @sizeOf(layouts.Tuple) + num_slots * @sizeOf(Cell);
    const slot_size = num_slots * @sizeOf(Cell);

    // Allocate tuple (may trigger GC which may move stack values)
    const tagged = vm.allotObject(.tuple, tuple_size) orelse {
        ctx.datastack -= slot_size;
        vm.memoryError();
    };

    const tuple: *layouts.Tuple = @ptrFromInt(layouts.UNTAG(tagged));
    tuple.layout = layout_cell;

    if (slot_size > 0) {
        const src_base = ctx.datastack - slot_size + @sizeOf(Cell);
        const src_data: [*]const Cell = @ptrFromInt(src_base);
        @memcpy(tuple.data()[0..num_slots], src_data[0..num_slots]);
    }

    // Pop slot values from stack. The layout was already popped above.
    ctx.datastack -= slot_size;

    std.debug.assert(tuple.header == (@as(Cell, @backingInt(layouts.TypeTag.tuple)) << 2));
    std.debug.assert(layouts.hasTag(tuple.layout, .array));

    vm.push(tagged);
}

// --- Identity/Hash ---

pub export fn primitive_identity_hashcode(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    // ( obj -- hashcode )
    const obj = ctx.peek();
    if (layouts.isImmediate(obj)) {
        // Immediates - leave unchanged (value is its own hashcode)
        // But fixnums need to stay as-is
        return;
    }
    const obj_ptr: *const layouts.Object = @ptrFromInt(layouts.UNTAG(obj));
    const hc = obj_ptr.hashcode();
    ctx.replace(layouts.tagFixnum(@intCast(hc)));
}

pub export fn primitive_compute_identity_hashcode(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    // ( obj -- )
    // Compute and set identity hashcode (pops the object!)
    const obj = ctx.pop();
    if (!layouts.isImmediate(obj)) {
        const obj_addr = layouts.UNTAG(obj);
        const obj_ptr: *layouts.Object = @ptrFromInt(obj_addr);

        vm.object_counter += 1;
        if (vm.object_counter == 0) vm.object_counter += 1; // Avoid 0
        // Keep only the bits the header can hold; 0 means "not computed yet".
        const hashcode = (obj_addr ^ vm.object_counter) & (~@as(Cell, 0) >> 6);
        obj_ptr.setHashcode(if (hashcode == 0) 1 else hashcode);
    }
}

pub export fn primitive_become(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( old-array new-array -- )
    // This is used by tools.deploy.shaker and tuple reshaping

    // Trigger minor GC first to ensure consistency
    diagnostics.primitive_minor_gc(vm_asm);

    // Pop arrays from stack
    const new_array = vm.pop();
    const old_array = vm.pop();

    // Type check: both must be arrays
    if (!layouts.hasTag(old_array, .array) or
        !layouts.hasTag(new_array, .array))
    {
        vm.criticalError("become: arguments must be arrays", 0);
        return;
    }

    const old_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(old_array));
    const new_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(new_array));

    const capacity = old_arr.getCapacity();

    // Arrays must have same capacity
    if (capacity != new_arr.getCapacity()) {
        vm.criticalError("become: arrays must have same capacity", 0);
        return;
    }

    const BecomeMap = std.AutoHashMap(Cell, Cell);
    var become_map = BecomeMap.init(vm.allocator);
    defer become_map.deinit();
    become_map.ensureTotalCapacity(@intCast(capacity)) catch {
        vm.criticalError("become: failed to pre-size forwarding map", 0);
        return;
    };

    const old_data = old_arr.data();
    const new_data = new_arr.data();
    var min_old: Cell = std.math.maxInt(Cell);
    var max_old: Cell = 0;

    for (0..capacity) |i| {
        const old_ptr = old_data[i];
        const new_ptr = new_data[i];
        if (!layouts.isImmediate(old_ptr) and old_ptr != new_ptr) {
            // Map the untagged addresses
            const old_untagged = layouts.UNTAG(old_ptr);
            if (old_untagged < min_old) min_old = old_untagged;
            if (old_untagged > max_old) max_old = old_untagged;
            become_map.putAssumeCapacity(old_untagged, new_ptr);
        }
    }

    if (become_map.count() == 0) return;

    // Fixup for become: substitutes old references with new ones via [min, max] filter + map.
    const BecomeFixup = struct {
        map: *BecomeMap,
        min_old: Cell,
        max_old: Cell,
        code_heap: ?*@import("../code_heap.zig").CodeHeap,
        modified: bool = false,

        pub fn visitSlot(self: *@This(), slot: *Cell) void {
            const value = slot.*;
            if (!layouts.isImmediate(value)) {
                const untagged = layouts.UNTAG(value);
                if (untagged < self.min_old or untagged > self.max_old) return;
                if (self.map.get(untagged)) |new_value| {
                    slot.* = new_value;
                    self.modified = true;
                }
            }
        }

        pub fn visitCallstackObject(self: *@This(), stack: *layouts.Callstack) void {
            if (self.code_heap) |code| {
                slot_visitor.visitCallstackObjectRoots(@This(), self, code, stack);
            }
        }
    };

    var become_fixup = BecomeFixup{
        .map = &become_map,
        .min_old = min_old,
        .max_old = max_old,
        .code_heap = vm.code,
    };

    // Visit all roots
    // 1. Special objects
    for (&vm.vm_asm.special_objects) |*slot| {
        become_fixup.visitSlot(slot);
    }

    // 2. Data stack
    {
        const ctx = vm.vm_asm.ctx;
        if (ctx.datastack_seg) |seg| {
            var ptr = seg.start;
            while (ptr <= ctx.datastack) {
                const slot: *Cell = @ptrFromInt(ptr);
                become_fixup.visitSlot(slot);
                ptr += @sizeOf(Cell);
            }
        }

        // 3. Retain stack
        if (ctx.retainstack_seg) |seg| {
            var ptr = seg.start;
            while (ptr <= ctx.retainstack) {
                const slot: *Cell = @ptrFromInt(ptr);
                become_fixup.visitSlot(slot);
                ptr += @sizeOf(Cell);
            }
        }

        // 4. Context objects
        for (&ctx.context_objects) |*slot| {
            become_fixup.visitSlot(slot);
        }

        // 4b. Native callstack spill slots. C++ become reaches these via
        // visit_all_roots(); without them an object live only in a spilled
        // register (not on the data/retain stacks) would not be remapped.
        // The callstack pointers were saved by the minor GC at the top of
        // become, so ctx.callstack_top/bottom are valid here.
        if (vm.code) |code| {
            slot_visitor.visitLiveCallstackRoots(BecomeFixup, &become_fixup, code, ctx.callstack_top, ctx.callstack_bottom);
        }
    }

    // 5. Data roots
    for (vm.data_roots.items) |root| {
        become_fixup.visitSlot(root);
    }
    for (vm.data_root_slices.items) |slice| {
        for (slice) |*slot| {
            become_fixup.visitSlot(slot);
        }
    }

    // 6. Callback stubs (owners live in MAP_JIT memory and are GC roots)
    if (vm.callbacks) |callback_heap| {
        var cb_jit_scope = jit_protect.Scope.init();
        defer cb_jit_scope.deinit();

        const prev_modified = become_fixup.modified;
        become_fixup.modified = false;
        const Ctx = struct {
            fixup: *BecomeFixup,
            fn visit(slot: *Cell, c: @This()) void {
                c.fixup.visitSlot(slot);
            }
        };
        const ctx = Ctx{ .fixup = &become_fixup };
        callback_heap.iterateOwnersWithCtx(Ctx, Ctx.visit, ctx);
        if (become_fixup.modified) {
            callback_heap.updateAll(vm);
        }
        become_fixup.modified = prev_modified or become_fixup.modified;
    }

    // 7. Uninitialized code blocks (literal arrays are roots)
    if (vm.code) |code| {
        var iter = code.uninitialized_blocks.iterator();
        while (iter.next()) |entry| {
            become_fixup.visitSlot(entry.value_ptr);
        }
    }

    // 8. Active contexts
    for (vm.active_contexts.items) |ctx| {
        // The current context was visited above. Applying the map twice would
        // turn simultaneous A -> B, B -> C substitution into A -> C here.
        if (ctx == vm.vm_asm.ctx) continue;

        // Visit context stacks
        if (ctx.datastack_seg) |seg| {
            var ptr = seg.start;
            while (ptr <= ctx.datastack) {
                const slot: *Cell = @ptrFromInt(ptr);
                become_fixup.visitSlot(slot);
                ptr += @sizeOf(Cell);
            }
        }

        if (ctx.retainstack_seg) |seg| {
            var ptr = seg.start;
            while (ptr <= ctx.retainstack) {
                const slot: *Cell = @ptrFromInt(ptr);
                become_fixup.visitSlot(slot);
                ptr += @sizeOf(Cell);
            }
        }

        // Visit context objects
        for (&ctx.context_objects) |*slot| {
            become_fixup.visitSlot(slot);
        }

        // Native callstack spill slots for this context (see 4b above).
        if (vm.code) |code| {
            slot_visitor.visitLiveCallstackRoots(BecomeFixup, &become_fixup, code, ctx.callstack_top, ctx.callstack_bottom);
        }
    }

    // Recorded samples are malloc-side GC roots, just as in normal collection.
    for (vm.profiling_samples.items) |*sample| {
        become_fixup.visitSlot(&sample.thread);
    }

    // Visit all objects in the heap (tenured + aging). Nursery should be empty
    // after the minor GC above.
    if (vm.gc) |gc| {
        const data_heap = gc.heap;
        const was_gc_off = vm.gc_off;
        vm.gc_off = true;
        defer vm.gc_off = was_gc_off;

        // Aging space
        var aging_iter = slot_visitor.ObjectIterator.init(data_heap.aging.start, data_heap.aging.here);
        while (aging_iter.next()) |addr| {
            become_fixup.modified = false;
            const size = slot_visitor.visitDataObjectSlots(BecomeFixup, &become_fixup, addr);
            if (become_fixup.modified) {
                vm.writeBarrierRange(addr, size);
            }
        }

        // Tenured space
        var tenured_iter = slot_visitor.ObjectIterator.init(data_heap.tenured.start, data_heap.tenured.end);
        while (tenured_iter.next()) |addr| {
            become_fixup.modified = false;
            const size = slot_visitor.visitDataObjectSlots(BecomeFixup, &become_fixup, addr);
            if (become_fixup.modified) {
                vm.writeBarrierRange(addr, size);
            }
        }
    }

    // Visit all code blocks and update embedded literals
    if (vm.code) |code| {
        var jit_scope = jit_protect.Scope.init();
        defer jit_scope.deinit();

        code.flushPending();
        const has_uninitialized = code.uninitialized_blocks.count() != 0;
        for (code.all_blocks_sorted.items) |addr| {
            const block: *CodeBlock = @ptrFromInt(addr);
            if (block.isFree()) continue;

            // Update header pointers
            become_fixup.modified = false;
            become_fixup.visitSlot(@ptrCast(&block.owner));
            become_fixup.visitSlot(@ptrCast(&block.parameters));
            become_fixup.visitSlot(@ptrCast(&block.relocation));
            var block_modified = become_fixup.modified;

            // Update embedded literals (skip blocks without literals or uninitialized blocks)
            if (code.blockHasLiterals(block) and (!has_uninitialized or !code.isUninitializedAddress(addr))) {
                if (block.relocation != layouts.false_object and
                    layouts.hasTag(block.relocation, .byte_array))
                {
                    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
                    const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
                    if (reloc_cap > 0) {
                        const reloc_data = reloc_ba.data();
                        const reloc_count = reloc_cap / @sizeOf(code_blocks.RelocationEntry);
                        var modified = false;
                        for (0..reloc_count) |i| {
                            const entry_ptr: *const code_blocks.RelocationEntry =
                                @ptrCast(@alignCast(reloc_data + i * @sizeOf(code_blocks.RelocationEntry)));
                            if (entry_ptr.getType() == .literal) {
                                var op = code_blocks.InstructionOperand.init(entry_ptr.*, block, 0);
                                const value = op.loadValue();
                                const value_unsigned: Cell = @bitCast(value);
                                if (!layouts.isImmediate(value_unsigned)) {
                                    const untagged = layouts.UNTAG(value_unsigned);
                                    if (untagged >= min_old and untagged <= max_old) {
                                        if (become_map.get(untagged)) |new_value| {
                                            op.storeValue(@bitCast(new_value));
                                            modified = true;
                                        }
                                    }
                                }
                            }
                        }
                        if (modified) {
                            block.flushIcache();
                            block_modified = true;
                        }
                    }
                }
            }

            if (block_modified) {
                code.writeBarrier(block) catch @panic("OOM");
            }
        }
    }
}

// --- Array Primitives ---

pub export fn primitive_array(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( capacity fill -- array )
    const fill = vm.pop();
    const capacity_cell = vm.pop();

    const capacity = unboxArraySize(vm, capacity_cell);

    // allotArray handles rooting fill when !isImmediate(fill).
    vm.push(vm.allotArray(capacity, fill) orelse vm.memoryError());
}

pub export fn primitive_resize_array(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( capacity array -- new-array )
    const arr = vm.pop();
    const capacity_cell = vm.pop();

    const new_capacity = unboxArraySize(vm, capacity_cell);

    if (!layouts.hasTag(arr, .array)) {
        vm.push(layouts.false_object);
        return;
    }

    // reallotArray handles GC rooting internally
    if (vm.reallotArray(arr, new_capacity)) |new_arr| {
        vm.push(new_arr);
    } else {
        vm.push(layouts.false_object);
    }
}

// --- Byte Array Primitives ---

pub export fn primitive_byte_array(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( size -- byte-array )
    const ctx = vm_asm.ctx;
    const size = unboxArraySize(vm, ctx.peek());

    ctx.replace(vm.allotByteArray(size));
}

pub export fn primitive_uninitialized_byte_array(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( size -- byte-array )
    const ctx = vm_asm.ctx;
    const size = unboxArraySize(vm, ctx.peek());

    ctx.replace(vm.allotUninitializedByteArray(size));
}

pub export fn primitive_resize_byte_array(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( n byte-array -- new-byte-array )
    var ba_cell = vm.pop();
    const size_cell = vm.pop();

    if (!layouts.hasTag(ba_cell, .byte_array)) {
        vm.push(layouts.false_object);
        return;
    }
    const new_size = unboxArraySize(vm, size_cell);

    const old_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(ba_cell));
    const old_size = layouts.untagFixnumUnsigned(old_ba.capacity);

    if (new_size == old_size) {
        vm.push(ba_cell);
        return;
    }

    if (new_size <= old_size and vm.vm_asm.nursery.contains(@ptrFromInt(layouts.UNTAG(ba_cell)))) {
        const ba_mut: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(ba_cell));
        ba_mut.capacity = layouts.tagFixnum(@as(Fixnum, @intCast(new_size)));
        vm.push(ba_cell);
        return;
    }

    // Root old byte array - allocation can trigger GC
    vm.data_roots.appendAssumeCapacity(&ba_cell);
    defer _ = vm.data_roots.pop();

    // Use allotObject which routes large objects to tenured space
    const tagged = vm.allotUninitializedByteArray(new_size);
    const addr = layouts.UNTAG(tagged);

    const new_ba: *layouts.ByteArray = @ptrFromInt(addr);
    new_ba.capacity = layouts.tagFixnum(@intCast(new_size));

    // Re-derive old pointer from rooted cell (allotObject may trigger GC)
    const old_ba_after_gc: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(ba_cell));
    const copy_size = @min(old_size, new_size);
    @memcpy(new_ba.data()[0..copy_size], old_ba_after_gc.data()[0..copy_size]);

    if (new_size > old_size) {
        @memset(new_ba.data()[old_size..new_size], 0);
    }

    vm.push(tagged);
}

// --- String Primitives ---

pub export fn primitive_string(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( length fill -- string )
    const fill_cell = vm.pop();
    const length_cell = vm.pop();

    const length = unboxArraySize(vm, length_cell);
    const fill = layouts.untagFixnumUnsigned(fill_cell);

    // Use allotObject which routes large objects to tenured space
    const string_size = layouts.alignCell(@sizeOf(layouts.String) + length, layouts.data_alignment);

    var tagged = vm.allotObject(.string, string_size) orelse vm.memoryError();

    const str: *layouts.String = @ptrFromInt(layouts.UNTAG(tagged));
    str.length = layouts.tagFixnum(@intCast(length));
    str.hashcode_field = layouts.false_object;
    str.aux = layouts.false_object;

    if (fill <= 0x7f) {
        @memset(str.data()[0..length], @truncate(fill));
    } else {
        // Non-ASCII - allocate aux array. Root the string first since
        // the aux allocation can trigger GC which may move the string.
        vm.data_roots.appendAssumeCapacity(&tagged);
        defer _ = vm.data_roots.pop();

        const aux_capacity = length * 2;
        const aux_size = layouts.alignCell(@sizeOf(layouts.ByteArray) + aux_capacity, layouts.data_alignment);
        if (vm.allotObject(.byte_array, aux_size)) |aux_tagged| {
            // Re-derive str pointer - GC may have moved the string
            const str2: *layouts.String = @ptrFromInt(layouts.UNTAG(tagged));
            const aux: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(aux_tagged));
            aux.capacity = layouts.tagFixnum(@intCast(aux_capacity));
            str2.aux = aux_tagged;
            // The aux allocation above may have promoted the string to aging/
            // tenured; record the old->young pointer so the next minor GC keeps
            // (and updates) aux (matches C++ write_barrier(&str->aux)).
            vm.writeBarrierKnownHeapWithValue(&str2.aux, aux_tagged);

            const lo_fill: u8 = @truncate((fill & 0x7f) | 0x80);
            @memset(str2.data()[0..length], lo_fill);

            const hi_fill: u16 = @truncate((fill >> 7) ^ 0x1);
            const aux_data: [*]u16 = @ptrCast(@alignCast(aux.data()));
            @memset(aux_data[0..length], hi_fill);
        } else {
            const str2: *layouts.String = @ptrFromInt(layouts.UNTAG(tagged));
            @memset(str2.data()[0..length], @truncate(fill & 0x7f));
        }
    }

    vm.push(tagged);
}

pub export fn primitive_resize_string(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( n string -- newstring )
    var str_cell = vm.pop();
    const length_cell = vm.pop();

    if (!layouts.hasTag(str_cell, .string)) {
        vm.typeError(.string, str_cell);
    }

    const new_length = unboxArraySize(vm, length_cell);

    var old_str: *const layouts.String = @ptrFromInt(layouts.UNTAG(str_cell));
    const old_length = layouts.untagFixnumUnsigned(old_str.length);

    if (new_length == old_length) {
        vm.push(str_cell);
        return;
    }

    const in_nursery = vm.vm_asm.nursery.contains(@ptrFromInt(layouts.UNTAG(str_cell)));
    const has_aux = old_str.aux != layouts.false_object and layouts.hasTag(old_str.aux, .byte_array);
    const aux_in_nursery = !has_aux or vm.vm_asm.nursery.contains(@ptrFromInt(layouts.UNTAG(old_str.aux)));
    if (in_nursery and aux_in_nursery and new_length <= old_length) {
        const str_mut: *layouts.String = @ptrFromInt(layouts.UNTAG(str_cell));
        str_mut.length = layouts.tagFixnum(@intCast(new_length));
        str_mut.hashcode_field = layouts.false_object;

        if (has_aux) {
            const aux: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(str_mut.aux));
            aux.capacity = layouts.tagFixnum(@intCast(new_length * 2));
        }

        vm.push(str_cell);
        return;
    }

    // Root old string - allocation can trigger GC
    vm.data_roots.appendAssumeCapacity(&str_cell);
    defer _ = vm.data_roots.pop();

    // Use allotObject which routes large objects to tenured space
    const string_size = layouts.alignCell(@sizeOf(layouts.String) + new_length, layouts.data_alignment);

    var tagged = vm.allotObject(.string, string_size) orelse vm.memoryError();

    // Re-derive old_str from rooted str_cell (allotObject may trigger GC)
    old_str = @ptrFromInt(layouts.UNTAG(str_cell));

    var new_str: *layouts.String = @ptrFromInt(layouts.UNTAG(tagged));
    new_str.length = layouts.tagFixnum(@intCast(new_length));
    new_str.hashcode_field = layouts.false_object;
    // Initialize aux BEFORE the aux byte-array allocation below: that
    // allocation can trigger a GC which visits this string's slots, and an
    // uninitialized aux slot full of nursery garbage gets dereferenced as a
    // pointer (matches C++ allot_string_internal, which sets aux up front).
    new_str.aux = layouts.false_object;

    const copy_length = @min(old_length, new_length);
    @memcpy(new_str.data()[0..copy_length], old_str.data()[0..copy_length]);

    if (new_length > old_length) {
        @memset(new_str.data()[old_length..new_length], 0);
    }

    // Handle auxiliary byte_array for Unicode strings
    if (has_aux) {
        // Root the new string before second allocation
        vm.data_roots.appendAssumeCapacity(&tagged);
        defer _ = vm.data_roots.pop();

        const aux_capacity = new_length * 2;
        const aux_size = layouts.alignCell(@sizeOf(layouts.ByteArray) + aux_capacity, layouts.data_alignment);
        if (vm.allotObject(.byte_array, aux_size)) |aux_tagged| {
            const aux_addr = layouts.UNTAG(aux_tagged);
            const new_aux: *layouts.ByteArray = @ptrFromInt(aux_addr);
            new_aux.capacity = layouts.tagFixnum(@intCast(aux_capacity));

            // Re-derive pointers after GC (allotObject may trigger GC)
            const old_str2: *const layouts.String = @ptrFromInt(layouts.UNTAG(str_cell));
            const old_aux: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(old_str2.aux));
            const aux_copy_length = @min(copy_length * 2, aux_capacity);
            @memcpy(new_aux.data()[0..aux_copy_length], old_aux.data()[0..aux_copy_length]);

            if (aux_capacity > copy_length * 2) {
                @memset(new_aux.data()[copy_length * 2 .. aux_capacity], 0);
            }

            // Re-derive new_str from rooted tagged (GC may have moved it)
            new_str = @ptrFromInt(layouts.UNTAG(tagged));
            new_str.aux = aux_tagged;
            // Barrier the old->young store (new_str may be aging/tenured after
            // the aux allocation; aux is a fresh nursery object).
            vm.writeBarrierKnownHeapWithValue(&new_str.aux, aux_tagged);
        } else {
            new_str = @ptrFromInt(layouts.UNTAG(tagged));
            new_str.aux = layouts.false_object;
        }
    } else {
        new_str.aux = layouts.false_object;
    }

    vm.push(tagged);
}

pub export fn primitive_set_string_nth_fast(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( ch n string -- )
    const str_cell = vm.pop();
    const n = layouts.untagFixnum(vm.pop());
    const value = layouts.untagFixnum(vm.pop());

    if (!layouts.hasTag(str_cell, .string)) {
        return;
    }

    const str: *layouts.String = @ptrFromInt(layouts.UNTAG(str_cell));
    const data = str.data();
    const index: usize = @intCast(n);

    // Set the byte directly - Factor code handles Unicode encoding
    // For ASCII: value is the character directly
    // For non-ASCII: value is (char & 0x7f) | 0x80 (set by Factor's set-string-nth-slow)
    const unsigned_value: Cell = @bitCast(value);
    data[index] = @truncate(unsigned_value);
}

// --- Word Primitives ---

pub export fn primitive_word(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( name vocabulary hashcode -- word )
    var hashcode = vm.pop();
    var vocab = vm.pop();
    var name = vm.pop();

    // Root all three - name and vocab are heap strings, allocation can trigger GC
    vm.data_roots.appendAssumeCapacity(&name);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&vocab);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&hashcode);
    defer _ = vm.data_roots.pop();

    var word_cell = vm.allotObject(.word, @sizeOf(layouts.Word)) orelse vm.memoryError();
    const word: *layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    word.hashcode_field = hashcode;
    word.name = name;
    word.vocabulary = vocab;
    word.def = vm.vm_asm.special_objects[@backingInt(objects.SpecialObject.undefined)];
    word.props = layouts.false_object;
    word.pic_def = layouts.false_object;
    word.pic_tail_def = layouts.false_object;
    word.subprimitive = layouts.false_object;
    word.entry_point = 0;

    // JIT compile the word's def quotation.
    vm.data_roots.appendAssumeCapacity(&word_cell);
    defer _ = vm.data_roots.pop();

    const def = word.def;
    const compiled = vm.jitCompileQuotationWithOwner(word_cell, def, true);
    const w: *layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    if (compiled) |cb| {
        w.entry_point = cb.entryPoint();
    }

    vm.push(word_cell);
}

pub export fn primitive_word_code(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( word -- start end )
    var word_cell = vm.peek();

    if (!layouts.hasTag(word_cell, .word)) {
        vm.typeError(.word, word_cell);
    }
    vm.data_roots.appendAssumeCapacity(&word_cell);
    defer _ = vm.data_roots.pop();

    var word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    var entry = word.entry_point;
    vm.replace(math.fromUnsignedCell(vm, entry));

    // fromUnsignedCell can allocate a bignum. Re-read the entry point through
    // the registered word in case a full collection compacted the code heap.
    word = @ptrFromInt(layouts.UNTAG(word_cell));
    entry = word.entry_point;

    // Compute end address: code_block_addr + code_block.size()
    if (entry >= @sizeOf(CodeBlock)) {
        const block: *const CodeBlock = @ptrFromInt(entry - @sizeOf(CodeBlock));
        if (!block.isFree()) {
            vm.push(math.fromUnsignedCell(vm, @intFromPtr(block) + block.size()));
            return;
        }
    }
    vm.push(math.fromUnsignedCell(vm, entry));
}

pub export fn primitive_quotation_code(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( quotation -- start end )
    var quot_cell = vm.peek();

    if (!layouts.hasTag(quot_cell, .quotation)) {
        vm.typeError(.quotation, quot_cell);
    }
    vm.data_roots.appendAssumeCapacity(&quot_cell);
    defer _ = vm.data_roots.pop();

    var quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
    var entry = quot.entry_point;
    vm.replace(math.fromUnsignedCell(vm, entry));

    quot = @ptrFromInt(layouts.UNTAG(quot_cell));
    entry = quot.entry_point;

    // Compute end address: code_block_addr + code_block.size()
    if (entry >= @sizeOf(CodeBlock)) {
        const block: *const CodeBlock = @ptrFromInt(entry - @sizeOf(CodeBlock));
        if (!block.isFree()) {
            vm.push(math.fromUnsignedCell(vm, @intFromPtr(block) + block.size()));
            return;
        }
    }
    vm.push(math.fromUnsignedCell(vm, entry));
}

fn testBecomeRoots(profiler_root: bool) !void {
    const data_heap = @import("../data_heap.zig");
    const gc = @import("../gc.zig");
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
        vm.cards_array = null;
        vm.decks_array = null;
        vm.deinit();
        heap.deinit();
    }

    // These small allocations fit in the fresh nursery; become itself collects.
    const a = vm.allotByteArray(1);
    const b = vm.allotByteArray(1);
    const c = vm.allotByteArray(1);
    for ([_]Cell{ a, b, c }, 1..) |value, marker| {
        const bytes: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(value));
        bytes.data()[0] = @intCast(marker);
    }
    vm.push(a);
    try vm.profiling_samples.append(allocator, .{
        .thread = a,
        .callstack_begin = 0,
        .callstack_end = 0,
        .sample_count = 1,
        .gc_sample_count = 0,
        .jit_sample_count = 0,
        .foreign_sample_count = 0,
        .foreign_thread_sample_count = 0,
    });

    const old_values = vm.allotArray(2, a) orelse return error.OutOfMemory;
    const old_array: *layouts.Array = @ptrFromInt(layouts.UNTAG(old_values));
    old_array.data()[1] = b;
    vm.push(old_values);
    const new_values = vm.allotArray(2, b) orelse return error.OutOfMemory;
    const new_array: *layouts.Array = @ptrFromInt(layouts.UNTAG(new_values));
    new_array.data()[1] = c;
    vm.push(new_values);

    // Simultaneous substitution A -> B, B -> C must map every A root to B.
    primitive_become(&vm.vm_asm);
    const result = if (profiler_root) vm.profiling_samples.items[0].thread else vm.peek();
    const bytes: *layouts.ByteArray = @ptrFromInt(layouts.UNTAG(result));
    try std.testing.expectEqual(@as(u8, 2), bytes.data()[0]);
}

test "become visits the current context exactly once" {
    try testBecomeRoots(false);
}

test "become substitutes recorded profiler roots" {
    try testBecomeRoots(true);
}

fn testComputedHashcode(counter_offset: Cell) !Cell {
    const allocator = std.testing.allocator;
    const vm = try FactorVM.init(allocator);
    defer vm.deinit();
    vm.vm_asm.ctx = try vm.newContext();

    // A header-only object at a data-aligned address stands in for a heap object.
    var storage: [4]Cell align(layouts.data_alignment) = .{ 0, 0, 0, 0 };
    const obj: *layouts.Object = @ptrCast(&storage);
    obj.initialize(.byte_array);
    const obj_addr = @intFromPtr(obj);
    const tagged = obj_addr | @backingInt(layouts.TypeTag.byte_array);

    // compute-identity-hashcode increments the counter before XORing it in.
    vm.object_counter = (obj_addr ^ counter_offset) -% 1;
    vm.push(tagged);
    primitive_compute_identity_hashcode(&vm.vm_asm);
    try std.testing.expectEqual(layouts.TypeTag.byte_array, obj.getType());

    vm.push(tagged);
    primitive_identity_hashcode(&vm.vm_asm);
    return layouts.untagFixnumUnsigned(vm.pop());
}

test "computed identity hashcode is never zero" {
    // addr ^ counter == 0: identity-hashcode treats 0 as "not computed yet".
    try std.testing.expect(try testComputedHashcode(0) != 0);
}

test "computed identity hashcode is never truncated to zero" {
    // Only bits shifted out of the header survive; on 32-bit this is reachable
    // because the header keeps just 26 hashcode bits.
    const lost_bit = @as(Cell, 1) << (@bitSizeOf(Cell) - 6);
    try std.testing.expect(try testComputedHashcode(lost_bit) != 0);
}
