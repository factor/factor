// primitives/code.zig - Code heap, quotation compilation, and method dispatch

const std = @import("std");
const builtin = @import("builtin");
const code_blocks = @import("../code_blocks.zig");
const contexts = @import("../contexts.zig");
const jit_protect = @import("../jit_protect.zig");
const jit_mod = @import("../jit.zig");
const layouts = @import("../layouts.zig");
const vm_mod = @import("../vm.zig");

const Cell = layouts.Cell;
const CodeBlock = code_blocks.CodeBlock;
const Fixnum = layouts.Fixnum;
const FactorVM = vm_mod.FactorVM;
const VMAssemblyFields = vm_mod.VMAssemblyFields;

// --- Code Heap Primitives ---

pub export fn primitive_modify_code_heap(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    var jit_scope = jit_protect.Scope.init();
    defer jit_scope.deinit();

    const reset_inline_caches = vm.pop();
    const update_existing_words = vm.pop();
    var rooted_alist = vm.pop();
    vm.data_roots.appendAssumeCapacity(&rooted_alist);
    defer _ = vm.data_roots.pop();

    if (!layouts.hasTag(rooted_alist, .array)) {
        vm.criticalError("modify_code_heap: expected alist array", rooted_alist);
        return;
    }

    const count = blk: {
        const alist: *const layouts.Array = @ptrFromInt(layouts.UNTAG(rooted_alist));
        break :blk layouts.untagFixnumUnsigned(alist.capacity);
    };

    if (count == 0) return;

    for (0..count) |i| {
        const alist: *const layouts.Array = @ptrFromInt(layouts.UNTAG(rooted_alist));
        const pair_cell = alist.data()[i];
        if (!layouts.hasTag(pair_cell, .array)) {
            vm.criticalError("modify_code_heap: expected pair array", pair_cell);
            return;
        }
        const pair: *const layouts.Array = @ptrFromInt(layouts.UNTAG(pair_cell));
        if (layouts.untagFixnumUnsigned(pair.capacity) < 2) {
            vm.criticalError("modify_code_heap: pair must have word and payload", pair_cell);
            return;
        }
        const word = pair.data()[0];
        if (!layouts.hasTag(word, .word)) {
            vm.criticalError("modify_code_heap: expected word", word);
            return;
        }
        const definition = pair.data()[1];
        switch (layouts.typeTag(definition)) {
            .quotation => {},
            .array => {
                const compiled: *const layouts.Array = @ptrFromInt(layouts.UNTAG(definition));
                if (layouts.untagFixnumUnsigned(compiled.capacity) < 6) {
                    vm.criticalError("modify_code_heap: optimized code payload too small", definition);
                    return;
                }
                const code_bytes = compiled.data()[4];
                if (!layouts.hasTag(code_bytes, .byte_array)) {
                    vm.criticalError("modify_code_heap: expected code bytes byte-array", code_bytes);
                    return;
                }
                const bytes: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(code_bytes));
                vm.checkCodeLength(layouts.untagFixnumUnsigned(bytes.capacity));

                const frame_size_cell = compiled.data()[5];
                if (!layouts.hasTag(frame_size_cell, .fixnum)) {
                    vm.criticalError("modify_code_heap: expected fixnum frame size", frame_size_cell);
                    return;
                }
                const frame_size_signed = layouts.untagFixnum(frame_size_cell);
                if (frame_size_signed < 0 or
                    (@as(Cell, @intCast(frame_size_signed)) & (layouts.data_alignment - 1)) != 0 or
                    @as(Cell, @intCast(frame_size_signed)) > code_blocks.stack_frame_size_max)
                {
                    vm.generalError(.out_of_fixnum_range, frame_size_cell, layouts.tagFixnum(@intCast(code_blocks.stack_frame_size_max + 1)));
                    return;
                }
            },
            else => vm.typeError(.quotation, definition),
        }
    }

    // Process each (word, code) pair
    for (0..count) |i| {
        // CRITICAL: Re-derive alist from rooted_alist each iteration because
        // jitCompileQuotationWithOwner (called in previous iterations) can trigger GC
        const alist_fresh: *const layouts.Array = @ptrFromInt(layouts.UNTAG(rooted_alist));
        var rooted_pair = alist_fresh.data()[i];
        vm.data_roots.appendAssumeCapacity(&rooted_pair);
        defer _ = vm.data_roots.pop();

        if (!layouts.hasTag(rooted_pair, .array)) {
            vm.criticalError("modify_code_heap: expected pair array", rooted_pair);
            return;
        }

        const pair: *const layouts.Array = @ptrFromInt(layouts.UNTAG(rooted_pair));
        if (layouts.untagFixnumUnsigned(pair.capacity) < 2) {
            vm.criticalError("modify_code_heap: pair must have word and payload", rooted_pair);
            return;
        }

        var rooted_word = pair.data()[0];
        var rooted_code = pair.data()[1];
        vm.data_roots.appendAssumeCapacity(&rooted_word);
        defer _ = vm.data_roots.pop();
        vm.data_roots.appendAssumeCapacity(&rooted_code);
        defer _ = vm.data_roots.pop();

        if (!layouts.hasTag(rooted_word, .word)) {
            vm.criticalError("modify_code_heap: expected word", rooted_word);
            return;
        }

        const code_tag = layouts.typeTag(rooted_code);

        switch (code_tag) {
            .quotation => {
                // because quotation-compiled? depends on the identity of its code block.
                // Without this, recompiling lazy-jit-compile changes the sentinel
                // entry_point, causing all quotations with the OLD sentinel to appear
                // "compiled" (old_ep != new_ep), which creates infinite loops.
                const word_pre: *const layouts.Word = @ptrFromInt(layouts.UNTAG(rooted_word));
                if (word_pre.entry_point != 0 and
                    rooted_word == vm.specialObject(.lazy_jit_compile_word))
                {
                    continue;
                }

                // Compile the definition with the word as owner.
                // Code blocks are added to uninitialized_blocks and initialized later by
                // updateCodeHeapWords, after ALL word entry_points have been set.
                // This ensures cross-references between words resolve correctly.
                const compiled = vm.jitCompileQuotationWithOwner(rooted_word, rooted_code, false);
                const word_after: *layouts.Word = @ptrFromInt(layouts.UNTAG(rooted_word));
                if (compiled) |cb| {
                    word_after.entry_point = cb.entryPoint();
                } else {
                    word_after.entry_point = vm.lazyJitCompileEntryPoint();
                }

                // Compile pic_def and pic_tail_def if present.
                if (word_after.pic_def != layouts.false_object) {
                    vm.jitCompileQuotation(word_after.pic_def, false);
                }
                // The pic_def compilation above can move the word. Re-derive
                // it from the registered word cell before reading pic_tail_def.
                const word_after_pic: *const layouts.Word = @ptrFromInt(layouts.UNTAG(rooted_word));
                if (word_after_pic.pic_tail_def != layouts.false_object) {
                    vm.jitCompileQuotation(word_after_pic.pic_tail_def, false);
                }
            },
            .array => {
                // Array case: raw compiled code (optimized compilation)
                // Array contains: [parameters, literals, relocation, labels, code, frame_size]
                //
                // Phase 1 (here): Allocate code block, copy machine code, apply labels, set entry_point
                // Phase 2 (in updateCodeHeapWords): Apply relocations after ALL entry_points are set
                // This is critical because code blocks may reference each other.
                const code_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(rooted_code));
                const arr_cap = layouts.untagFixnumUnsigned(code_arr.capacity);

                if (arr_cap < 6) {
                    vm.criticalError("modify_code_heap: optimized code payload too small", rooted_code);
                    return;
                }

                const arr_data = code_arr.data();
                var parameters_cell = arr_data[0];
                var literals_cell = arr_data[1];
                var relocation_cell = arr_data[2];
                var labels_cell = arr_data[3];
                var code_bytes_cell = arr_data[4];
                const frame_size = layouts.untagFixnumUnsigned(arr_data[5]);

                vm.data_roots.appendAssumeCapacity(&parameters_cell);
                defer _ = vm.data_roots.pop();
                vm.data_roots.appendAssumeCapacity(&literals_cell);
                defer _ = vm.data_roots.pop();
                vm.data_roots.appendAssumeCapacity(&relocation_cell);
                defer _ = vm.data_roots.pop();
                vm.data_roots.appendAssumeCapacity(&labels_cell);
                defer _ = vm.data_roots.pop();
                vm.data_roots.appendAssumeCapacity(&code_bytes_cell);
                defer _ = vm.data_roots.pop();

                if (!layouts.hasTag(code_bytes_cell, .byte_array)) {
                    vm.criticalError("modify_code_heap: expected code bytes byte-array", code_bytes_cell);
                    return;
                }

                const code_bytes_pre: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(code_bytes_cell));
                const code_len = layouts.untagFixnumUnsigned(code_bytes_pre.capacity);
                vm.checkCodeLength(code_len);

                // Allocate code block (triggers compaction if code heap is full)
                const header_size = @sizeOf(code_blocks.CodeBlock);
                const total_size = layouts.alignCell(header_size + code_len, layouts.data_alignment);

                const block = vm.allotCodeBlock(total_size);

                // Initialize the code block header (optimized type)
                block.initialize(.optimized, total_size, frame_size);
                block.owner = rooted_word;

                // Set relocation
                if (layouts.hasTag(relocation_cell, .byte_array)) {
                    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(relocation_cell));
                    if (layouts.untagFixnumUnsigned(reloc_ba.capacity) > 0) {
                        block.relocation = relocation_cell;
                    } else {
                        block.relocation = layouts.false_object;
                    }
                } else {
                    block.relocation = layouts.false_object;
                }

                // Set parameters
                if (layouts.hasTag(parameters_cell, .array)) {
                    const params_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(parameters_cell));
                    if (layouts.untagFixnumUnsigned(params_arr.capacity) > 0) {
                        block.parameters = parameters_cell;
                    } else {
                        block.parameters = layouts.false_object;
                    }
                } else {
                    block.parameters = layouts.false_object;
                }

                // Copy machine code (re-derive pointer after potential GC)
                const code_bytes: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(code_bytes_cell));
                const code_dest = block.codeStart();
                @memcpy(code_dest[0..code_len], code_bytes.data()[0..code_len]);

                // Apply labels fixups if present (these are block-internal, safe to do now)
                if (labels_cell != layouts.false_object and layouts.hasTag(labels_cell, .array)) {
                    const labels_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(labels_cell));
                    const labels_data = labels_arr.data();
                    const labels_cap = layouts.untagFixnumUnsigned(labels_arr.capacity);

                    var j: usize = 0;
                    while (j + 2 < labels_cap) : (j += 3) {
                        const rel_class_cell = labels_data[j];
                        const offset_cell = labels_data[j + 1];
                        const target_cell = labels_data[j + 2];

                        const rel_class: code_blocks.RelocationClass = @fromBackingInt(@intCast(@as(u4, @truncate(layouts.untagFixnumUnsigned(rel_class_cell)))));
                        const offset: u24 = @truncate(layouts.untagFixnumUnsigned(offset_cell));
                        const target = layouts.untagFixnumUnsigned(target_cell);

                        const entry = code_blocks.RelocationEntry.init(.here, rel_class, offset);
                        var op = code_blocks.InstructionOperand.init(entry, block, 0);
                        const abs_value = target + block.entryPoint();
                        op.storeValue(@bitCast(abs_value));
                    }
                }

                // CRITICAL: Add write barrier so GC will scan this code block's
                // relocation/parameters/owner fields during nursery collection.
                // Without this, if a subsequent iteration triggers GC (e.g., via
                // jitCompileQuotationWithOwner), the nursery byte arrays referenced
                // by relocation/parameters could be moved without updating these fields.
                // The GC's scanCodeBlock already handles uninitialized blocks correctly
                // (skips embedded literals, only visits header fields).
                // write_barrier already called by allotCodeBlock

                // DO NOT apply relocations here! Defer to updateCodeHeapWords.
                // Store the literals cell in uninitialized_blocks so updateCodeHeapWords
                // can initialize this block later, after all word entry_points are set.
                const code_heap = vm.code orelse {
                    vm.criticalError("modify_code_heap: code heap not initialized", rooted_code);
                    return;
                };
                code_heap.putUninitializedBlock(vm.allocator, @intFromPtr(block), literals_cell) catch {
                    // Fall back to immediate initialization if tracking fails
                    vm.initializeCodeBlock(block, literals_cell);
                };

                // Set word entry point NOW (phase 1) so other blocks can reference it
                const word_after: *layouts.Word = @ptrFromInt(layouts.UNTAG(rooted_word));
                word_after.entry_point = block.entryPoint();
            },
            else => vm.typeError(.quotation, rooted_code),
        }
    }

    // If update_existing_words is true, we need to update all code blocks
    // to point to the new entry points. This is critical for existing call
    // sites to use the newly compiled code.
    if (update_existing_words != layouts.false_object) {
        updateCodeHeapWords(vm, reset_inline_caches != layouts.false_object, &rooted_alist);
    }
    if (update_existing_words == layouts.false_object) {
        vm.initializeUninitializedBlocks();
    }
}

const MalformedEntry = enum { pair, short_pair, word, short_payload, code_bytes };

var modified_word: Cell = layouts.false_object;

extern "c" fn atexit(function: *const fn () callconv(.c) void) c_int;

fn exitWithModifiedWordStatus() callconv(.c) void {
    const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(modified_word));
    std.c._exit(if (word.entry_point == 0) 0 else 3);
}

fn testArray(vm: *FactorVM, cells: []const Cell) !Cell {
    const array_cell = vm.allotUninitializedArray(cells.len) orelse return error.OutOfMemory;
    const array: *layouts.Array = @ptrFromInt(layouts.UNTAG(array_cell));
    @memcpy(array.data()[0..cells.len], cells);
    return array_cell;
}

fn modifyCodeHeapWithMalformedEntry(malformed: MalformedEntry) !void {
    const data_heap = @import("../data_heap.zig");
    const free_list = @import("../free_list.zig");
    const segments = @import("../segments.zig");
    const write_barrier = @import("../write_barrier.zig");
    const allocator = std.testing.allocator;
    const f = layouts.false_object;
    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    vm.fep_disabled = true;
    vm.setDataHeap(try data_heap.DataHeap.init(allocator, 4096, 4096, 4096));
    var segment = try segments.Segment.init(segments.page_size, false);
    var code_allocator = free_list.FreeListAllocator.init(allocator, segment.start, segment.size);
    var code_heap = vm_mod.CodeHeap{
        .seg = &segment,
        .safepoint_page = 0,
        .code_start = segment.start,
        .code_size = segment.size,
        .allocator = allocator,
        .free_list = &code_allocator,
        .remembered_sets = write_barrier.CodeHeapRememberedSets.init(allocator),
    };
    vm.code = &code_heap;
    try code_heap.ensureMarks(allocator);

    const word_cell = vm.allotObject(.word, @sizeOf(layouts.Word)) orelse return error.OutOfMemory;
    const word: *layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    word.* = .{
        .header = @as(Cell, @backingInt(layouts.TypeTag.word)) << 2,
        .hashcode_field = layouts.tagFixnum(0),
        .name = f,
        .vocabulary = f,
        .def = f,
        .props = f,
        .pic_def = f,
        .pic_tail_def = f,
        .subprimitive = f,
        .entry_point = 0,
    };
    const code_bytes = vm.allotByteArray(16);
    const compiled = try testArray(vm, &.{ f, f, f, f, code_bytes, layouts.tagFixnum(0) });
    const malformed_pair = switch (malformed) {
        .pair => f,
        .short_pair => try testArray(vm, &.{word_cell}),
        .word => try testArray(vm, &.{ f, compiled }),
        .short_payload => try testArray(vm, &.{ word_cell, try testArray(vm, &.{ f, f, f, f, code_bytes }) }),
        .code_bytes => try testArray(vm, &.{ word_cell, try testArray(vm, &.{ f, f, f, f, f, layouts.tagFixnum(0) }) }),
    };
    vm.push(try testArray(vm, &.{ try testArray(vm, &.{ word_cell, compiled }), malformed_pair }));
    vm.push(f);
    vm.push(f);

    modified_word = word_cell;
    _ = atexit(exitWithModifiedWordStatus);
    primitive_modify_code_heap(&vm.vm_asm);
}

test "modify_code_heap rejects a malformed entry before changing any word" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    for (std.enums.values(MalformedEntry)) |malformed| {
        const pid = std.c.fork();
        try std.testing.expect(pid >= 0);
        if (pid == 0) {
            const dev_null = std.c.open("/dev/null", .{ .ACCMODE = .WRONLY });
            _ = std.c.dup2(dev_null, std.posix.STDERR_FILENO);
            _ = std.c.alarm(10);
            modifyCodeHeapWithMalformedEntry(malformed) catch std.c._exit(2);
            std.c._exit(4);
        }
        var status: c_int = 0;
        try std.testing.expectEqual(pid, std.c.waitpid(pid, &status, 0));
        const wait_status: u32 = @bitCast(status);
        try std.testing.expect(std.posix.W.IFEXITED(wait_status));
        try std.testing.expectEqual(@as(u8, 0), std.posix.W.EXITSTATUS(wait_status));
    }
}

// Update all code blocks to point to current word entry points.
// redefined_alist, when given, points at a GC-rooted cell holding the
// compilation unit's alist; only PICs referencing one of its words are
// invalidated instead of every PIC in the code heap.
pub fn updateCodeHeapWords(vm: *FactorVM, reset_inline_caches: bool, redefined_alist: ?*const Cell) void {
    var jit_scope = jit_protect.Scope.init();
    defer jit_scope.deinit();

    const code_heap = vm.code orelse return;

    // Pre-compilation pass: ensure all quotation literals in uninitialized
    // blocks have valid entry_points. Without this, applyRelocations sets
    // RT_ENTRY_POINT to lazy_jit_compile_ep, and updateWordReferences can
    // never fix it (loadCodeBlock follows the target to the lazy_jit_compile
    // code block, whose owner resolves back to lazy_jit_compile_ep).
    preCompileQuotationLiterals(vm);

    // Initialize all uninitialized blocks upfront by iterating the small map
    // directly, instead of checking every block against the map in the main loop.
    {
        var iter = code_heap.uninitialized_blocks.iterator();
        while (iter.next()) |entry| {
            const block: *CodeBlock = @ptrFromInt(entry.key_ptr.*);
            vm.initializeCodeBlock(block, entry.value_ptr.*);
        }
        code_heap.clearUninitializedBlocks();
    }

    code_heap.flushPending();
    const blocks = code_heap.all_blocks_sorted.items;
    if (blocks.len == 0) return;

    const max_pic_size = vm.max_pic_size;
    const lazy_jit_ep = vm.lazyJitCompileEntryPoint();

    // Selective PIC invalidation: only PICs referencing a word redefined in
    // this compilation unit can hold stale dispatch decisions, so free just
    // those instead of every PIC. The set is built here, after the compile
    // passes above, because compiling can GC and move the word objects;
    // redefined_alist points at a GC-rooted cell so it is read fresh.
    var redefined_words: std.AutoHashMapUnmanaged(Cell, void) = .empty;
    defer redefined_words.deinit(vm.allocator);
    var selective = false;
    if (reset_inline_caches) {
        if (redefined_alist) |alist_ptr| {
            const alist: *const layouts.Array = @ptrFromInt(layouts.UNTAG(alist_ptr.*));
            const count = layouts.untagFixnumUnsigned(alist.capacity);
            selective = true;
            for (0..count) |i| {
                const pair: *const layouts.Array = @ptrFromInt(layouts.UNTAG(alist.data()[i]));
                redefined_words.put(vm.allocator, pair.data()[0], {}) catch {
                    // Fall back to blanket invalidation if the set can't grow.
                    selective = false;
                    break;
                };
            }
        }
    }

    var stale_pics: std.AutoHashMapUnmanaged(*const CodeBlock, void) = .empty;
    defer stale_pics.deinit(vm.allocator);
    var blanket_pics: std.ArrayListUnmanaged(*CodeBlock) = .empty;
    defer blanket_pics.deinit(vm.allocator);

    // Collect stale PICs before patching, but defer freeing until after the
    // patch pass so codeBlockOwner() never reads from freed memory (and
    // intrusive free-list links can safely reuse offset 8).
    if (reset_inline_caches and selective) {
        for (blocks) |block_addr| {
            const block: *CodeBlock = @ptrFromInt(block_addr);
            if (block.isFree()) continue;
            if (block.blockType() == .pic and
                code_blocks.picReferencesWords(block, &redefined_words))
            {
                stale_pics.put(vm.allocator, block, {}) catch {
                    selective = false;
                    stale_pics.clearRetainingCapacity();
                    break;
                };
            }
        }
    }

    const stale_ptr: ?*const std.AutoHashMapUnmanaged(*const CodeBlock, void) =
        if (reset_inline_caches and selective) &stale_pics else null;

    // Patch pass: update word references; in blanket mode, record PIC blocks
    // to free after patching completes.
    for (blocks) |block_addr| {
        const block: *CodeBlock = @ptrFromInt(block_addr);
        if (block.isFree()) continue;

        if (reset_inline_caches and !selective and block.blockType() == .pic) {
            blanket_pics.append(vm.allocator, block) catch @panic("OOM");
            continue;
        }

        if (!code_heap.blockHasCodePointers(block)) continue;

        code_blocks.updateWordReferences(block, reset_inline_caches, stale_ptr, max_pic_size, lazy_jit_ep);
    }

    // Free invalidated PICs now that all call sites have been patched.
    var has_pics = false;
    if (stale_ptr != null) {
        var it = stale_pics.keyIterator();
        while (it.next()) |pic_ptr| {
            code_heap.freeBlockOnly(@constCast(pic_ptr.*));
            has_pics = true;
        }
    } else if (blanket_pics.items.len > 0) {
        for (blanket_pics.items) |pic| {
            code_heap.freeBlockOnly(pic);
        }
        has_pics = true;
    }

    // Compact all_blocks_sorted to remove freed PIC entries
    if (has_pics) {
        var write: usize = 0;
        for (code_heap.all_blocks_sorted.items) |addr| {
            const b: *const CodeBlock = @ptrFromInt(addr);
            if (!b.isFree()) {
                code_heap.all_blocks_sorted.items[write] = addr;
                write += 1;
            }
        }
        code_heap.all_blocks_sorted.items.len = write;
        code_heap.invalidateCallsiteCache();
    }

    // Keep live C-to-Factor callback stubs pointing at redefined words' new entry points.
    if (vm.callbacks) |cb| {
        cb.updateAll(vm);
    }
}

// Pre-compile quotation literals in uninitialized code blocks.
// Only scans literals referenced by entry-point relocation slots, instead of
// walking every literal cell in every block.
fn preCompileQuotationLiterals(vm: *FactorVM) void {
    const code_heap = vm.code orelse return;
    if (code_heap.uninitialized_blocks.count() == 0) return;

    const lazy_ep = vm.lazyJitCompileEntryPoint();

    // Collect uncompiled quotation literals first (can't compile while iterating
    // uninitialized_blocks because compilation may trigger GC/compaction).
    var to_compile: std.ArrayListUnmanaged(Cell) = .empty;
    defer to_compile.deinit(vm.allocator);

    var iter = code_heap.uninitialized_blocks.iterator();
    while (iter.next()) |entry| {
        const block_addr = entry.key_ptr.*;
        const literals_cell = entry.value_ptr.*;
        if (literals_cell == layouts.false_object) continue;
        if (!layouts.hasTag(literals_cell, .array)) continue;

        const block: *const CodeBlock = @ptrFromInt(block_addr);
        if (block.relocation == layouts.false_object) continue;
        if (!layouts.hasTag(block.relocation, .byte_array)) continue;

        const lit_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(literals_cell));
        const lit_data = lit_arr.data();
        const lit_cap = layouts.untagFixnumUnsigned(lit_arr.capacity);

        const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
        const reloc_data = reloc_ba.data();
        const reloc_count = layouts.untagFixnumUnsigned(reloc_ba.capacity) / @sizeOf(code_blocks.RelocationEntry);

        var literal_index: usize = 0;
        for (0..reloc_count) |i| {
            const entry_ptr: *const code_blocks.RelocationEntry =
                @ptrCast(@alignCast(reloc_data + i * @sizeOf(code_blocks.RelocationEntry)));
            const rel_type = entry_ptr.getType();

            switch (rel_type) {
                .entry_point => {
                    if (literal_index >= lit_cap) break;
                    const lit = lit_data[literal_index];
                    literal_index += 1;

                    if (!layouts.hasTag(lit, .quotation)) continue;
                    const q: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(lit));
                    if (q.entry_point == 0 or q.entry_point == lazy_ep) {
                        to_compile.append(vm.allocator, lit) catch continue;
                    }
                },
                .entry_point_pic, .entry_point_pic_tail, .literal, .here, .untagged => {
                    literal_index += 1;
                },
                else => {},
            }
        }
    }

    if (to_compile.items.len > 0) {
        // Root all quotation cells to protect from GC during compilation.
        vm.data_roots.ensureUnusedCapacity(vm.allocator, to_compile.items.len + 32) catch @panic("OOM");
        for (to_compile.items) |*cell_ptr| {
            vm.data_roots.appendAssumeCapacity(cell_ptr);
        }
        defer {
            // Pop all roots we added
            var k: usize = 0;
            while (k < to_compile.items.len) : (k += 1) {
                _ = vm.data_roots.pop();
            }
        }

        for (to_compile.items) |quot_cell| {
            // Re-check entry_point and lazy_ep on each iteration (compilation
            // can trigger code-heap compaction and move lazy_jit_compile).
            if (layouts.hasTag(quot_cell, .quotation)) {
                const q: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
                const cur_lazy_ep = vm.lazyJitCompileEntryPoint();
                if (q.entry_point == 0 or q.entry_point == cur_lazy_ep) {
                    vm.jitCompileQuotation(quot_cell, true);
                }
            }
        }
    }
}

pub export fn primitive_code_blocks(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( -- array )
    // Returns an array describing all code blocks in the code heap. Each code
    // block contributes 6 elements:
    //   owner, parameters, relocation, type (fixnum), size (fixnum), entry_point
    //
    // Count without allocating, then allocate the result before capturing any
    // fields. That allocation may collect and compact the code heap; the second
    // pass therefore reads current data/code pointers and performs no Factor
    // allocation while it walks the heap.
    _ = vm.code orelse {
        vm.push(layouts.false_object);
        return;
    };
    _ = vm.code.?.free_list orelse {
        vm.push(layouts.false_object);
        return;
    };

    // If the result allocation also reclaims dead code, retry with the new
    // count. Once the counts agree, every captured address came from the live
    // post-allocation heap and the array's physical size remains exact.
    while (true) {
        const alloc = vm.code.?.free_list.?;
        var count: Cell = 0;
        var scan = alloc.start;
        while (scan < alloc.end) {
            const block: *const CodeBlock = @ptrFromInt(scan);
            const block_size = block.size();
            if (block_size == 0) break;
            if (!block.isFree()) count += 1;
            scan += block_size;
        }

        // A retry abandons this array in tenured space. Remembered-card
        // scans still visit its slots even when it is no longer a root.
        const array_cell = vm.allotArray(count * 6, layouts.false_object) orelse vm.memoryError();
        const arr: *layouts.Array = @ptrFromInt(layouts.UNTAG(array_cell));
        const data = arr.data();

        // Reacquire the allocator after the result allocation in case it
        // compacted the code heap, then fill without further allocation.
        const current_alloc = vm.code.?.free_list.?;
        var element_count: Cell = 0;
        var count_changed = false;
        scan = current_alloc.start;
        while (scan < current_alloc.end) {
            const block: *const CodeBlock = @ptrFromInt(scan);
            const block_size = block.size();
            if (block_size == 0) break;
            if (!block.isFree()) {
                if (element_count + 6 > count * 6) {
                    count_changed = true;
                    break;
                }
                data[element_count] = block.owner;
                data[element_count + 1] = block.parameters;
                data[element_count + 2] = block.relocation;
                data[element_count + 3] = layouts.tagFixnum(@intCast(@backingInt(block.blockType())));
                data[element_count + 4] = layouts.tagFixnum(@intCast(block_size));
                // Entry points are data_alignment-aligned, so library code can
                // treat this cell as a fixnum and shift it back to an address.
                data[element_count + 5] = block.entryPoint();
                element_count += 6;
            }
            scan += block_size;
        }

        if (!count_changed and element_count == count * 6) {
            vm.push(array_cell);
            return;
        }
    }
}

pub export fn primitive_strip_stack_traces(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const code_heap = vm.code orelse return;

    var jit_scope = jit_protect.Scope.init();
    defer jit_scope.deinit();

    code_heap.flushPending();
    for (code_heap.all_blocks_sorted.items) |block_addr| {
        const block: *CodeBlock = @ptrFromInt(block_addr);
        if (!block.isFree()) {
            block.owner = layouts.false_object;
        }
    }
}

// --- Single-stepper Primitives ---

pub export fn primitive_innermost_stack_frame_executing(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( callstack -- quotation )
    // Returns the quotation being executed in the innermost stack frame
    const cs_cell = vm.peek();

    vm.checkTag(cs_cell, .callstack);

    const callstack: *const layouts.Callstack = @ptrFromInt(layouts.UNTAG(cs_cell));
    if (layouts.untagFixnum(callstack.length) <= 0) {
        vm.generalError(.callstack_underflow, cs_cell, layouts.false_object);
        return;
    }
    const code = vm.code orelse @panic("no code heap");

    // Get the top frame
    const frame = callstack.top();
    const addr_ptr: *const Cell = @ptrFromInt(frame + contexts.FRAME_RETURN_ADDRESS);
    const addr = addr_ptr.*;

    // Find the code block for this address
    const block = code.codeBlockForAddress(addr) orelse {
        vm.replace(layouts.false_object);
        return;
    };

    // Replace with the owner quotation
    vm.replace(block.ownerQuot());
}

pub export fn primitive_innermost_stack_frame_scan(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( callstack -- n )
    // Returns the scan offset for single-stepping in the innermost frame
    const cs_cell = vm.peek();

    vm.checkTag(cs_cell, .callstack);

    const callstack: *const layouts.Callstack = @ptrFromInt(layouts.UNTAG(cs_cell));
    if (layouts.untagFixnum(callstack.length) <= 0) {
        vm.generalError(.callstack_underflow, cs_cell, layouts.false_object);
        return;
    }
    const code = vm.code orelse @panic("no code heap");

    // Get the top frame
    const frame = callstack.top();
    const addr_ptr: *const Cell = @ptrFromInt(frame + contexts.FRAME_RETURN_ADDRESS);
    const addr = addr_ptr.*;

    // Find the code block for this address
    const block = code.codeBlockForAddress(addr) orelse {
        vm.replace(layouts.false_object);
        return;
    };

    // Replace with the scan value
    vm.replace(block.scan(vm, addr));
}

pub export fn primitive_set_innermost_stack_frame_quotation(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( quot callstack -- )
    // Patches the innermost frame to execute a different quotation
    // Used by the single-stepper to modify execution flow
    var cs_cell = vm.pop();
    var quot_cell = vm.pop();

    vm.checkTag(cs_cell, .callstack);
    vm.checkTag(quot_cell, .quotation);

    const initial_callstack: *const layouts.Callstack = @ptrFromInt(layouts.UNTAG(cs_cell));
    if (layouts.untagFixnum(initial_callstack.length) <= 0) {
        vm.generalError(.callstack_underflow, cs_cell, layouts.false_object);
        return;
    }

    // Compile the new quotation before patching the frame PC into it (matches
    // C++ jit_compile_quotation); otherwise entry_point is the lazy-jit stub
    // and entry_point+offset is a garbage PC. Root both cells across the GC.
    vm.data_roots.appendAssumeCapacity(&cs_cell);
    defer _ = vm.data_roots.pop();
    vm.data_roots.appendAssumeCapacity(&quot_cell);
    defer _ = vm.data_roots.pop();
    vm.jitCompileQuotation(quot_cell, true);

    const callstack: *const layouts.Callstack = @ptrFromInt(layouts.UNTAG(cs_cell));
    const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
    const code = vm.code orelse return;

    // Get the innermost frame
    const inner = callstack.top() + contexts.FRAME_RETURN_ADDRESS;
    const addr_ptr: *Cell = @ptrFromInt(inner);
    const addr = addr_ptr.*;

    // Find the code block for the current address
    const block = code.codeBlockForAddress(addr) orelse return;

    // Calculate the offset within the current code block
    const offset_val = block.offset(addr);
    const quot_block = code.codeBlockForAddress(quot.entry_point) orelse return;
    if (offset_val >= quot_block.size()) {
        vm.criticalError("set_innermost_stack_frame_quotation: offset out of range", offset_val);
        return;
    }

    // Patch the return address to point to the new quotation at the same offset
    addr_ptr.* = quot.entry_point + offset_val;
}

// --- Quotation Primitives ---

pub export fn primitive_quotation_compiled_p(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( quot -- ? )
    const quot_cell = vm.pop();
    if (!layouts.hasTag(quot_cell, .quotation)) {
        vm.push(layouts.false_object);
        return;
    }
    const quot: *const layouts.Quotation = @ptrFromInt(layouts.UNTAG(quot_cell));
    // Quotation is compiled if entry_point is non-zero and not lazy_jit_compile stub
    const compiled = jit_mod.isQuotationCompiled(vm, quot);
    vm.push(vm.tagBoolean(compiled));
}

pub export fn primitive_jit_compile(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( quot -- )
    const quot_cell = vm.pop();
    vm.checkTag(quot_cell, .quotation);
    vm.jitCompileQuotation(quot_cell, true);
}

pub export fn primitive_array_to_quotation(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( array -- quotation )
    // quotation* quot = allot<quotation>(sizeof(quotation));
    // quot->array = ctx->peek();
    // quot->cached_effect = false_object;
    // quot->cache_counter = false_object;
    // quot->entry_point = lazy_jit_compile_entry_point();
    // ctx->replace(tag<quotation>(quot));

    const tagged = vm.allotObject(.quotation, @sizeOf(layouts.Quotation)) orelse {
        vm.memoryError();
        return;
    };

    // Peek AFTER allotObject - arr may have been moved by GC
    const arr = vm.peek();

    const quot: *layouts.Quotation = @ptrFromInt(layouts.UNTAG(tagged));
    quot.array = arr;
    quot.cached_effect = layouts.false_object;
    quot.cache_counter = layouts.false_object;
    quot.entry_point = vm.lazyJitCompileEntryPoint();
    vm.replace(tagged);
}

// --- Word Primitives ---

pub export fn primitive_word_optimized_p(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( word -- ? )
    const word_cell = vm.peek();
    vm.checkTag(word_cell, .word);
    const word: *const layouts.Word = @ptrFromInt(layouts.UNTAG(word_cell));
    if (word.entry_point < @sizeOf(code_blocks.CodeBlock)) {
        vm.replace(layouts.false_object);
        return;
    }
    const block: *const code_blocks.CodeBlock = @ptrFromInt(word.entry_point - @sizeOf(code_blocks.CodeBlock));
    vm.replace(vm.tagBoolean(block.blockType() == .optimized));
}

// --- Dispatch Primitives ---

pub export fn primitive_lookup_method(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const ctx = vm_asm.ctx;
    // ( object methods -- method )
    // Separate 64-bit loads avoid ARM64 ldp store-forwarding stalls against
    // the JIT's separate 64-bit datastack pushes.
    const ds_addr = ctx.datastack;
    const vds: [*]volatile Cell = @ptrFromInt(ds_addr - @sizeOf(Cell));
    const obj = vds[0];
    const methods = vds[1];
    const method = lookupMethod(obj, methods);
    const new_ds = ds_addr - @sizeOf(Cell);
    ctx.datastack = new_ds;
    @as(*Cell, @ptrFromInt(new_ds)).* = method;
}

// For tuples, returns the layout; for other types, returns the tagged fixnum of the tag.
// No forwarding pointer following needed outside of GC since all references are
// updated after collection completes.
pub fn objectClass(object: Cell) Cell {
    const tag = layouts.typeTag(object);
    if (tag == .tuple) {
        const tuple: *const layouts.Tuple = @ptrFromInt(layouts.UNTAG(object));
        return tuple.layout;
    }
    return layouts.tagFixnum(@as(Fixnum, @intCast(@backingInt(tag))));
}

fn methodCacheHashcode(klass: Cell, cache_arr: *const layouts.Array) Cell {
    const capacity = layouts.untagFixnumFast(cache_arr.capacity);
    // capacity >> 1 gives number of pairs, - 1 for mask
    const mask = (capacity >> 1) - 1;
    // Shift klass right by tag bits, mask, then shift left for pair indexing
    return ((klass >> layouts.tag_bits) & mask) << 1;
}

fn updateMethodCache(vm: *FactorVM, cache: Cell, klass: Cell, method: Cell) void {
    const cache_arr: *layouts.Array = @ptrFromInt(layouts.UNTAG(cache));
    const hashcode = methodCacheHashcode(klass, cache_arr);
    const data = cache_arr.data();

    // method_cache_hashcode() always returns an even index, so this pair
    // occupies a single card/deck-aligned 2-cell slot. Separate 64-bit stores
    // avoid ARM64 stp store-forwarding stalls against the JIT's separate
    // 64-bit ldr probes on the megamorphic cache.
    const slot0 = &data[hashcode];
    const vslot: [*]volatile Cell = @ptrCast(slot0);
    vslot[0] = klass;
    vslot[1] = method;

    const slot1 = &data[hashcode + 1];
    std.debug.assert((@intFromPtr(slot0) >> vm_mod.card_bits) == (@intFromPtr(slot1) >> vm_mod.card_bits));
    vm.writeBarrierKnownHeap(slot0);
}

pub export fn primitive_mega_cache_miss(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    const ctx = vm_asm.ctx;
    // ( methods index cache -- method )
    vm.dispatch_stats.megamorphic_cache_misses += 1;

    // Separate 64-bit loads avoid ARM64 ldp store-forwarding stalls against
    // the JIT's separate 64-bit datastack pushes.
    const ds_addr = ctx.datastack;
    const vds: [*]volatile Cell = @ptrFromInt(ds_addr - 2 * @sizeOf(Cell));
    const cache = vds[2];
    const index_cell = vds[1];
    const methods = vds[0];

    const index = layouts.untagFixnum(index_cell);

    const stack_addr = (ds_addr - 3 * @sizeOf(Cell)) -% (@as(Cell, @intCast(index)) * @sizeOf(Cell));
    const object = @as(*const Cell, @ptrFromInt(stack_addr)).*;

    const lookup = lookupMethodAndClass(object, methods);

    updateMethodCache(vm, cache, lookup.klass, lookup.method);

    const new_ds = ds_addr - 2 * @sizeOf(Cell);
    ctx.datastack = new_ds;
    @as(*Cell, @ptrFromInt(new_ds)).* = lookup.method;
}

inline fn searchLookupAlist(table: Cell, klass: Cell) Cell {
    const elements: *const layouts.Array = @ptrFromInt(layouts.UNTAG(table));
    const cap: Cell = layouts.untagFixnumUnsigned(elements.capacity);
    const data = elements.data();

    if (cap == 0) return layouts.false_object;

    var index: usize = cap - 2;
    while (true) {
        if (data[index] == klass) return data[index + 1];
        if (index == 0) break;
        index -= 2;
    }
    return layouts.false_object;
}

fn searchLookupHash(table: Cell, klass: Cell, hashcode: Cell) Cell {
    const buckets: *const layouts.Array = @ptrFromInt(layouts.UNTAG(table));

    std.debug.assert(layouts.hasTag(buckets.capacity, .fixnum));

    const cap: Cell = @intCast(layouts.untagFixnum(buckets.capacity));
    const bucket_idx = hashcode & (cap - 1);
    const bucket = buckets.data()[bucket_idx];

    if (layouts.hasTag(bucket, .array)) {
        return searchLookupAlist(bucket, klass);
    }
    return bucket;
}

fn lookupTupleMethod(layout: *const layouts.TupleLayout, methods: Cell) Cell {
    const echelons: *const layouts.Array = @ptrFromInt(layouts.UNTAG(methods));

    std.debug.assert(layouts.hasTag(echelons.capacity, .fixnum));
    std.debug.assert(layouts.hasTag(layout.echelon, .fixnum));

    const echelons_cap = layouts.untagFixnum(echelons.capacity);
    const echelons_data = echelons.data();
    const layout_data = layout.data();

    var echelon: isize = @min(layouts.untagFixnum(layout.echelon), echelons_cap - 1);

    while (echelon >= 0) {
        const echelon_idx: usize = @intCast(echelon);
        const echelon_methods = echelons_data[echelon_idx];

        if (layouts.hasTag(echelon_methods, .word)) {
            return echelon_methods;
        } else if (echelon_methods != layouts.false_object) {
            const tuple_data_idx = echelon_idx * 2;
            const klass = layout_data[tuple_data_idx];
            const hashcode_raw = layout_data[tuple_data_idx + 1];

            std.debug.assert(layouts.hasTag(hashcode_raw, .fixnum));

            const hashcode: Cell = @bitCast(layouts.untagFixnum(hashcode_raw));
            const result = searchLookupHash(echelon_methods, klass, hashcode);
            if (result != layouts.false_object) {
                return result;
            }
        }

        echelon -= 1;
    }

    // This path should never be reached with valid data.
    if (comptime std.debug.runtime_safety) unreachable;
    return layouts.false_object;
}

pub const MethodLookup = struct {
    method: Cell,
    klass: Cell,
};

pub inline fn lookupMethod(object: Cell, methods: Cell) Cell {
    return lookupMethodAndClass(object, methods).method;
}

pub fn lookupMethodAndClass(object: Cell, methods: Cell) MethodLookup {
    const methods_arr: *const layouts.Array = @ptrFromInt(layouts.UNTAG(methods));
    const tag: Cell = layouts.TAG(object);

    std.debug.assert(tag < layouts.untagFixnumFast(methods_arr.capacity));

    const method = methods_arr.data()[tag];

    if (!layouts.hasTag(object, .tuple)) {
        return .{
            .method = method,
            .klass = layouts.tagFixnum(@as(Fixnum, @intCast(tag))),
        };
    }

    const tuple: *const layouts.Tuple = @ptrFromInt(layouts.UNTAG(object));
    const layout: *const layouts.TupleLayout = @ptrFromInt(layouts.UNTAG(tuple.layout));

    const resolved_method = if (layouts.hasTag(method, .array))
        lookupTupleMethod(layout, method)
    else
        method;

    return .{
        .method = resolved_method,
        .klass = tuple.layout,
    };
}

// --- Callstack Primitives ---

// Used by callstack_for to skip the primitive's own frame and its caller
fn secondFromTopStackFrame(vm: *FactorVM, ctx: *const contexts.Context) Cell {
    var frame_top = ctx.callstack_top;
    const bottom = ctx.callstack_bottom;

    // Skip 2 frames using frame_predecessor
    const code = vm.code orelse {
        // No code heap - fall back to returning original top
        return frame_top;
    };

    for (0..2) |_| {
        const pred = code.framePredecessor(frame_top);

        if (pred >= bottom) {
            // Reached bottom of callstack
            return frame_top;
        }
        frame_top = pred;
    }

    return frame_top;
}

pub export fn primitive_callstack_for(vm_asm: *VMAssemblyFields) callconv(.c) void {
    const vm = vm_asm.getVM();
    // ( context -- callstack )
    const ctx_cell = vm.peek();

    const other_ctx = vm.getContextFromAlien(ctx_cell) orelse {
        vm.typeError(.alien, ctx_cell);
    };

    const ctx = other_ctx;

    // This skips 2 frames from the top because the 'callstack' primitive frame
    // and its caller frame should not be included - otherwise set-callstack
    // would loop forever.
    const top = secondFromTopStackFrame(vm, ctx);
    const bottom = ctx.callstack_bottom;

    // already skipped the primitive frame and its caller, so bottom - top gives
    // the correct callstack size to capture.
    const size: Cell = if (bottom > top) bottom - top else 0;

    // Allocate callstack object, triggering GC if needed
    const callstack_size = @sizeOf(layouts.Callstack) + size;
    const tagged = vm.allotObject(.callstack, callstack_size) orelse {
        vm.memoryError();
        return;
    };
    const callstack: *layouts.Callstack = @ptrFromInt(layouts.UNTAG(tagged));
    callstack.length = layouts.tagFixnum(@intCast(size));

    if (size > 0) {
        const src: [*]const u8 = @ptrFromInt(top);
        const dest: [*]u8 = @ptrFromInt(callstack.top());
        @memcpy(dest[0..size], src[0..size]);

        // On arm64, convert absolute saved frame pointers to relative offsets so
        // the callstack object can move through memory; set-callstack converts
        // them back (FP = top + delta). Mirrors C++ capture_callstack
        // (vm/callstack.cpp) and the FACTOR_ARM64 block there. Without this the
        // restore loop follows garbage frame pointers and overruns the stack.
        if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .riscv64 or builtin.cpu.arch == .riscv32) {
            var scan_top = top;
            var scan_dst = callstack.top();
            while (scan_top < bottom) {
                const saved_fp = @as(*const Cell, @ptrFromInt(scan_top)).*;
                if (saved_fp <= scan_top) break;
                const dst_ptr: *Cell = @ptrFromInt(scan_dst);
                dst_ptr.* = saved_fp - scan_top;
                scan_top = saved_fp;
                scan_dst += dst_ptr.*;
            }
        }
    }

    vm.replace(tagged);
}

test "code_blocks initializes discarded snapshots before retrying" {
    const data_heap = @import("../data_heap.zig");
    const free_list = @import("../free_list.zig");
    const gc = @import("../gc.zig");
    const segments = @import("../segments.zig");
    const write_barrier = @import("../write_barrier.zig");
    const allocator = std.testing.allocator;
    const vm = try FactorVM.init(allocator);
    vm.vm_asm.ctx = try vm.newContext();
    vm.vm_asm.spare_ctx = try vm.newContext();
    const heap = try data_heap.DataHeap.init(allocator, 4096, 4096, 1024 * 1024);
    vm.setDataHeap(heap);
    var collector = gc.GarbageCollector.init(allocator, vm, heap);
    vm.gc = &collector;
    defer {
        vm.gc = null;
        collector.deinit();
        vm.deinit();
        heap.deinit();
    }

    const block_count = heap.nursery.size / (6 * @sizeOf(Cell)) + 2;
    const code_size = layouts.alignCell(block_count * 48, segments.page_size);
    var segment = try segments.Segment.init(code_size, false);
    defer segment.deinit();
    var code_allocator = free_list.FreeListAllocator.init(allocator, segment.start, code_size);
    defer code_allocator.deinit();
    var code_heap = vm_mod.CodeHeap{
        .seg = &segment,
        .safepoint_page = 0,
        .code_start = segment.start,
        .code_size = code_size,
        .allocator = allocator,
        .free_list = &code_allocator,
        .remembered_sets = write_barrier.CodeHeapRememberedSets.init(allocator),
    };
    defer code_heap.deinit();
    vm.code = &code_heap;
    defer vm.code = null;
    try code_heap.ensureMarks(allocator);
    for (0..block_count) |_| {
        const block = code_heap.allocate(48) orelse return error.OutOfMemory;
        block.initialize(.unoptimized, 48, 0);
        @memset(block.codeStart()[0..block.codeSize()], 0);
    }
    try code_heap.initializeAllBlocksSet();

    // Force the oversized result allocation to collect all the dead code.
    // Poison the reclaimed data memory so an uninitialized snapshot cannot
    // accidentally pass because fresh mappings happened to contain zeros.
    const garbage_size = heap.tenured.size - 3 * vm_mod.deck_size;
    const garbage_addr = heap.allocateTenured(garbage_size) orelse return error.OutOfMemory;
    const garbage: *layouts.ByteArray = @ptrFromInt(garbage_addr);
    garbage.header = @as(Cell, @backingInt(layouts.TypeTag.byte_array)) << 2;
    garbage.capacity = layouts.tagFixnum(@intCast(garbage_size - @sizeOf(layouts.ByteArray)));
    @memset(garbage.data()[0 .. garbage_size - @sizeOf(layouts.ByteArray)], 0x79);

    primitive_code_blocks(&vm.vm_asm);
    const result: *const layouts.Array = @ptrFromInt(layouts.UNTAG(vm.pop()));
    try std.testing.expectEqual(@as(Cell, 0), result.getCapacity());
    const discarded: *const layouts.Array = @ptrFromInt(heap.tenured.start);
    try std.testing.expectEqual(@as(Cell, @backingInt(layouts.TypeTag.array)) << 2, discarded.header);
    try std.testing.expectEqual(block_count * 6, discarded.getCapacity());
    for (discarded.data()[0..discarded.getCapacity()]) |value| {
        try std.testing.expectEqual(layouts.false_object, value);
    }
    try collector.gc(.collect_aging);
}
