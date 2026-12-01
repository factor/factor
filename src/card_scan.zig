// card_scan.zig - Card scanning for generational GC
// Scans dirty cards in tenured/aging space to find cross-generational
// references. Also handles code heap root scanning, large object scanning,
// and aging space maintenance.
//
// Extracted from gc.zig to reduce file size.

const std = @import("std");

const code_blocks = @import("code_blocks.zig");
const code_heap_mod = @import("code_heap.zig");
const data_heap_mod = @import("data_heap.zig");
const gc_mod = @import("gc.zig");
const jit_protect = @import("jit_protect.zig");
const layouts = @import("layouts.zig");
const object_start_map = @import("object_start_map.zig");
const slot_visitor = @import("slot_visitor.zig");
const vm_mod = @import("vm.zig");
const write_barrier = @import("write_barrier.zig");

const Cell = layouts.Cell;
const CodeHeap = code_heap_mod.CodeHeap;
const GC = gc_mod.GarbageCollector;

// Scan cards in a generation for cross-generational references.
// the cards/decks arrays directly. This avoids the bug where absolute
// indices with cards_offset could address memory before the cards array
// when the generation start isn't deck-aligned.
pub fn scanCards(
    comptime precise_aging: bool,
    gc: *GC,
    tenured: *data_heap_mod.TenuredSpace,
    mask: u8,
    unmask: u8,
    destination: anytype,
    aging_start: Cell,
    aging_end: Cell,
) void {
    tenured.ensureStartsValid();
    scanCardsGenerationBounded(precise_aging, gc, tenured.start, tenured.end, tenured.end, &tenured.object_start, mask, unmask, destination, aging_start, aging_end);
}

// Scan cards for a generation. Works with any generation (tenured or aging)
// that has an object_start map for finding objects at card boundaries.
pub fn scanCardsGeneration(
    comptime precise_aging: bool,
    gc: *GC,
    gen_start: Cell,
    gen_end: Cell,
    gen_object_start: *object_start_map.ObjectStartMap,
    mask: u8,
    unmask: u8,
    destination: anytype,
    aging_start: Cell,
    aging_end: Cell,
) void {
    scanCardsGenerationBounded(precise_aging, gc, gen_start, gen_end, gen_end, gen_object_start, mask, unmask, destination, aging_start, aging_end);
}

pub fn scanCardsGenerationBounded(
    comptime precise_aging: bool,
    gc: *GC,
    gen_start: Cell,
    gen_end: Cell,
    deck_clear_end: Cell,
    gen_object_start: *object_start_map.ObjectStartMap,
    mask: u8,
    unmask: u8,
    destination: anytype,
    aging_start: Cell,
    aging_end: Cell,
) void {
    if (gen_start >= gen_end) return;

    const heap_base = gc.heap.segment.start;
    const cards = gc.heap.cards.cards;
    const decks = gc.heap.decks.decks;

    const first_deck_addr = gen_start & ~@as(Cell, vm_mod.deck_size - 1);
    const heap_first_deck_idx = heap_base >> @intCast(vm_mod.deck_bits);
    const first_deck_idx = (first_deck_addr >> @intCast(vm_mod.deck_bits)) - heap_first_deck_idx;
    const last_deck_idx = @min((((gen_end - 1) >> @intCast(vm_mod.deck_bits)) + 1) - heap_first_deck_idx, decks.len);
    const aging_size: Cell = if (comptime precise_aging) aging_end - aging_start else 0;

    // Cached object bounds across consecutive dirty cards (fast path for large
    // spanning objects like arrays and tuples).
    var last_obj_start: Cell = 0;
    var last_obj_end: Cell = 0;
    var last_obj_slots_end: Cell = 0;
    const mask_word: u64 = @as(u64, mask) * 0x0101010101010101;
    const aging_mask_word: u64 = @as(u64, write_barrier.card_points_to_aging) * 0x0101010101010101;
    const cards_ptr = cards.ptr;
    const decks_ptr = decks.ptr;

    var di = first_deck_idx;
    while (di < last_deck_idx) {
        // Skip clean 16-deck and 8-deck chunks in the outer deck loop.
        while (di + 16 <= last_deck_idx) {
            const w0 = std.mem.readInt(u64, decks_ptr[di..][0..8], .little);
            const w1 = std.mem.readInt(u64, decks_ptr[di + 8 ..][0..8], .little);
            if (((w0 | w1) & mask_word) != 0) break;
            di += 16;
        }
        if (di >= last_deck_idx) break;
        if (di + 8 <= last_deck_idx) {
            const w = std.mem.readInt(u64, decks_ptr[di..][0..8], .little);
            if ((w & mask_word) == 0) {
                di += 8;
                continue;
            }
        }
        if ((decks_ptr[di] & mask) == 0) {
            di += 1;
            continue;
        }

        const deck_addr = (heap_first_deck_idx + di) << @intCast(vm_mod.deck_bits);
        const deck_byte_ptr: *u8 = &decks_ptr[di];

        if (gc.current_event) |event| event.decks_scanned += 1;

        const deck_fully_inside = (deck_addr >= gen_start and deck_addr + vm_mod.deck_size <= deck_clear_end);
        const saved_deck = deck_byte_ptr.*;
        if (deck_fully_inside) {
            deck_byte_ptr.* &= ~unmask;
        }

        const card_range_start = @max(deck_addr, gen_start);
        const card_range_end = @min(deck_addr + vm_mod.deck_size, gen_end);
        const first_card = (card_range_start - heap_base) / vm_mod.card_size;
        const last_card = @min((card_range_end - heap_base + vm_mod.card_size - 1) / vm_mod.card_size, cards.len);
        var deck_has_aging = false;

        var ci = first_card;
        while (ci < last_card) {
            if (ci + 8 <= last_card) {
                const word = std.mem.readInt(u64, cards_ptr[ci..][0..8], .little);
                if ((word & mask_word) == 0) {
                    if (comptime precise_aging) {
                        if ((word & aging_mask_word) != 0) deck_has_aging = true;
                    }
                    ci += 8;
                    continue;
                }
            }
            if ((cards_ptr[ci] & mask) == 0) {
                if (comptime precise_aging) {
                    if ((cards_ptr[ci] & write_barrier.card_points_to_aging) != 0) deck_has_aging = true;
                }
                ci += 1;
                continue;
            }
            if (gc.current_event) |event| event.cards_scanned += 1;
            const saved_card = cards_ptr[ci];

            if (comptime !precise_aging) {
                cards_ptr[ci] &= ~unmask;
            }

            const card_start = heap_base + ci * vm_mod.card_size;
            const card_end = card_start + vm_mod.card_size;

            // Spanning-object fast path: cached object covers the entire card.
            if (last_obj_start != 0 and last_obj_start < card_start and last_obj_end >= card_end) {
                var has_aging_ref = false;
                if (last_obj_slots_end > card_start) {
                    var ptr = card_start;
                    const end = @min(last_obj_slots_end, card_end);
                    while (ptr < end) : (ptr += @sizeOf(Cell)) {
                        const slot: *Cell = @ptrFromInt(ptr);
                        const value = slot.*;
                        if (!layouts.isImmediate(value)) {
                            const new_value = destination.copy(value);
                            if (new_value != value) slot.* = new_value;
                            if (comptime precise_aging) {
                                if (!has_aging_ref) {
                                    const untagged = layouts.UNTAG(new_value);
                                    if ((untagged -% aging_start) < aging_size) {
                                        has_aging_ref = true;
                                    }
                                }
                            }
                        }
                    }
                }
                if (destination.allocation_failed) {
                    cards_ptr[ci] = saved_card;
                    break;
                }
                if (comptime precise_aging) {
                    if (has_aging_ref) {
                        cards_ptr[ci] = write_barrier.card_points_to_aging;
                        deck_has_aging = true;
                    } else {
                        cards_ptr[ci] = 0;
                    }
                }
                ci += 1;
                continue;
            }

            const first_obj = if (last_obj_start != 0 and last_obj_start < card_start and last_obj_end > card_start)
                last_obj_start
            else blk: {
                const osm_card = if (card_start >= gen_start) (card_start - gen_start) / vm_mod.card_size else 0;
                break :blk gen_object_start.findObjectContainingCard(osm_card);
            };

            if (first_obj == null) {
                if (comptime precise_aging) cards_ptr[ci] = 0;
                ci += 1;
                continue;
            }

            const result = scanObjectsInCard(precise_aging, gc, first_obj.?, card_start, card_end, gen_end, destination, aging_start, aging_size);
            last_obj_start = result.last_obj;
            last_obj_end = result.last_obj_end;
            last_obj_slots_end = result.last_obj_slots_end;

            if (destination.allocation_failed) {
                cards_ptr[ci] = saved_card;
                break;
            }

            if (comptime precise_aging) {
                if (result.has_aging_ref) {
                    cards_ptr[ci] = write_barrier.card_points_to_aging;
                    deck_has_aging = true;
                } else {
                    cards_ptr[ci] = 0;
                }
            }
            ci += 1;
        }

        if (destination.allocation_failed) {
            deck_byte_ptr.* = saved_deck;
            break;
        }
        if (comptime precise_aging) {
            if (deck_fully_inside and !deck_has_aging) {
                deck_byte_ptr.* &= ~write_barrier.card_points_to_aging;
            }
        }
        di += 1;
    }
}

const ScanResult = struct {
    last_obj: Cell,
    last_obj_end: Cell,
    last_obj_slots_end: Cell,
    has_aging_ref: bool,
};

fn scanObjectsInCard(
    comptime precise_aging: bool,
    gc: *GC,
    first_obj: Cell,
    card_start: Cell,
    card_end: Cell,
    tenured_end: Cell,
    destination: anytype,
    aging_start: Cell,
    aging_size: Cell,
) ScanResult {
    var obj_addr = first_obj;
    var last_obj: Cell = first_obj;
    var last_obj_end: Cell = first_obj;
    var last_obj_slots_end: Cell = first_obj;
    var has_aging_ref = false;

    while (obj_addr < card_end and obj_addr < tenured_end) {
        const header: Cell = @as(*const Cell, @ptrFromInt(obj_addr)).*;

        if (header & 1 == 1) {
            const free_size = header & ~@as(Cell, 7);
            if (free_size == 0) break;
            last_obj = obj_addr;
            last_obj_slots_end = obj_addr;
            obj_addr += free_size;
            last_obj_end = obj_addr;
            continue;
        }
        if (header == 0) break;

        const info = layouts.objectVisitInfoFromAddress(obj_addr);
        if (info.size == 0) break;

        const slots_start = obj_addr + @sizeOf(Cell);
        const slots_end = slots_start + info.slot_count * @sizeOf(Cell);
        if (info.slot_count > 0) {
            var ptr = @max(slots_start, card_start);
            const end = @min(slots_end, card_end);
            while (ptr < end) : (ptr += @sizeOf(Cell)) {
                const slot: *Cell = @ptrFromInt(ptr);
                const value = slot.*;
                if (!layouts.isImmediate(value)) {
                    const new_value = destination.copy(value);
                    if (new_value != value) slot.* = new_value;
                    if (comptime precise_aging) {
                        if (!has_aging_ref) {
                            const untagged = layouts.UNTAG(new_value);
                            if ((untagged -% aging_start) < aging_size) {
                                has_aging_ref = true;
                            }
                        }
                    }
                }
            }
        }
        if (info.type == .alien) {
            const alien: *layouts.Alien = @ptrFromInt(obj_addr);
            alien.updateAddress();
        } else if (info.type == .callstack) {
            if (gc.vm.code) |code| {
                const CallstackCardFixup = struct {
                    dest: @TypeOf(destination),
                    has_aging: *bool,
                    aging_s: Cell,
                    aging_sz: Cell,
                    pub fn visitSlot(self: *@This(), slot: *Cell) void {
                        const value = slot.*;
                        if (!layouts.isImmediate(value)) {
                            const new_value = self.dest.copy(value);
                            if (new_value != value) slot.* = new_value;
                            if (comptime precise_aging) {
                                if (!self.has_aging.*) {
                                    const untagged = layouts.UNTAG(new_value);
                                    if ((untagged -% self.aging_s) < self.aging_sz) {
                                        self.has_aging.* = true;
                                    }
                                }
                            }
                        }
                    }
                };
                var cs_fixup = CallstackCardFixup{
                    .dest = destination,
                    .has_aging = &has_aging_ref,
                    .aging_s = aging_start,
                    .aging_sz = aging_size,
                };
                slot_visitor.visitCallstackObjectRoots(CallstackCardFixup, &cs_fixup, code, @ptrFromInt(obj_addr));
            }
        }

        last_obj = obj_addr;
        last_obj_slots_end = slots_end;
        obj_addr += info.size;
        last_obj_end = obj_addr;
    }
    return .{
        .last_obj = last_obj,
        .last_obj_end = last_obj_end,
        .last_obj_slots_end = last_obj_slots_end,
        .has_aging_ref = has_aging_ref,
    };
}

pub const CodeRootScanMode = enum { nursery, aging, both };

pub fn scanCodeHeapRoots(gc: *GC, destination: anytype, mode: CodeRootScanMode) void {
    const code = gc.vm.code orelse return;
    const has_work = switch (mode) {
        .nursery => code.remembered_sets.nursery_has_any,
        .aging => code.remembered_sets.aging_has_any,
        .both => code.remembered_sets.hasAny(),
    };
    if (!has_work) return;

    var jit_scope = jit_protect.Scope.init();
    defer jit_scope.deinit();

    const has_uninitialized = code.uninitialized_blocks.count() != 0;
    const nursery_set: ?*const std.DynamicBitSet = if (code.remembered_sets.points_to_nursery) |*set| set else null;
    const aging_set: ?*const std.DynamicBitSet = if (code.remembered_sets.points_to_aging) |*set| set else null;

    const DestType = @TypeOf(destination);
    const scanDirtyBlocks = struct {
        fn scan(
            gc2: *GC,
            code2: *CodeHeap,
            indices: []const usize,
            active_set: ?*const std.DynamicBitSet,
            dest: DestType,
            has_uninit: bool,
        ) void {
            for (indices) |index| {
                if (active_set) |set| {
                    if (!set.isSet(index)) continue;
                }
                const addr: Cell = code2.code_start + @as(Cell, @intCast(index)) * layouts.data_alignment;
                const block: *code_blocks.CodeBlock = @ptrFromInt(addr);
                if (!block.isFree()) {
                    scanCodeBlock(code2, has_uninit, gc2, block, dest);
                }
            }
        }
    }.scan;

    switch (mode) {
        .nursery => {
            if (code.remembered_sets.nursery_has_any) {
                scanDirtyBlocks(gc, code, code.remembered_sets.nurseryDirtyBlocks(), nursery_set, destination, has_uninitialized);
            }
        },
        .aging => {
            if (code.remembered_sets.aging_has_any) {
                scanDirtyBlocks(gc, code, code.remembered_sets.agingDirtyBlocks(), aging_set, destination, has_uninitialized);
            }
        },
        .both => {
            if (code.remembered_sets.nursery_has_any) {
                scanDirtyBlocks(gc, code, code.remembered_sets.nurseryDirtyBlocks(), nursery_set, destination, has_uninitialized);
            }

            if (code.remembered_sets.aging_has_any) {
                for (code.remembered_sets.agingDirtyBlocks()) |index| {
                    if (aging_set) |set| {
                        if (!set.isSet(index)) continue;
                    }
                    if (nursery_set) |set| {
                        if (set.isSet(index)) continue;
                    }
                    const addr: Cell = code.code_start + @as(Cell, @intCast(index)) * layouts.data_alignment;
                    const block: *code_blocks.CodeBlock = @ptrFromInt(addr);
                    if (!block.isFree()) {
                        scanCodeBlock(code, has_uninitialized, gc, block, destination);
                    }
                }
            }
        },
    }
}

// Single-pass code-heap scan for data-heap growth: copies header slots and
// embedded literals into the new tenured space AND updates cards_offset /
// decks_offset relocations in one walk, flushing icache at most once per block.
pub fn scanAllCodeBlocksForGrowth(gc: *GC, destination: anytype) void {
    const code = gc.vm.code orelse return;
    code.flushPending();
    const has_uninitialized = code.uninitialized_blocks.count() != 0;
    const cards_offset: layouts.Fixnum = @bitCast(gc.vm.vm_asm.cards_offset);
    const decks_offset: layouts.Fixnum = @bitCast(gc.vm.vm_asm.decks_offset);

    for (code.all_blocks_sorted.items) |block_addr| {
        const block: *code_blocks.CodeBlock = @ptrFromInt(block_addr);
        if (block.isFree()) continue;

        if (gc.current_event) |event| event.code_blocks_scanned += 1;
        visitSlot(@ptrCast(&block.owner), destination);
        visitSlot(@ptrCast(&block.parameters), destination);
        visitSlot(@ptrCast(&block.relocation), destination);

        if (has_uninitialized and code.isUninitializedAddress(block_addr)) continue;
        if (block.relocation == layouts.false_object) continue;
        if (!layouts.hasTag(block.relocation, .byte_array)) continue;

        const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
        const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
        if (reloc_cap == 0) continue;

        const reloc_data = reloc_ba.data();
        const reloc_count = reloc_cap / @sizeOf(code_blocks.RelocationEntry);
        var modified = false;

        for (0..reloc_count) |i| {
            const entry_ptr: *const code_blocks.RelocationEntry = @ptrCast(@alignCast(
                reloc_data + i * @sizeOf(code_blocks.RelocationEntry),
            ));
            const entry = entry_ptr.*;
            const rel_type = entry.getType();

            switch (rel_type) {
                .literal => {
                    var op = code_blocks.InstructionOperand.init(entry, block, 0);
                    const value = op.loadValue();
                    const value_unsigned: Cell = @bitCast(value);
                    if (!layouts.isImmediate(value_unsigned)) {
                        const new_value = destination.copy(value_unsigned);
                        if (new_value != value_unsigned) {
                            op.storeValue(@bitCast(new_value));
                            modified = true;
                        }
                    }
                },
                .cards_offset => {
                    var op = code_blocks.InstructionOperand.init(entry, block, 0);
                    if (op.loadValue() != cards_offset) {
                        op.storeValue(cards_offset);
                        modified = true;
                    }
                },
                .decks_offset => {
                    var op = code_blocks.InstructionOperand.init(entry, block, 0);
                    if (op.loadValue() != decks_offset) {
                        op.storeValue(decks_offset);
                        modified = true;
                    }
                },
                else => {},
            }
        }

        if (modified) {
            block.flushIcache();
        }
    }
}

fn scanCodeBlock(code: *CodeHeap, has_uninitialized: bool, gc: *GC, block: *code_blocks.CodeBlock, destination: anytype) void {
    if (gc.current_event) |event| event.code_blocks_scanned += 1;
    visitSlot(@ptrCast(&block.owner), destination);
    visitSlot(@ptrCast(&block.parameters), destination);
    visitSlot(@ptrCast(&block.relocation), destination);

    if (!code.blockHasLiterals(block)) return;
    const is_uninitialized = has_uninitialized and code.isBlockUninitialized(block);
    scanEmbeddedLiterals(block, destination, is_uninitialized);
}

inline fn visitSlot(slot: *Cell, destination: anytype) void {
    const value = slot.*;
    if (layouts.isImmediate(value)) return;
    const new_value = destination.copy(value);
    if (new_value != value) slot.* = new_value;
}

fn scanEmbeddedLiterals(
    block: *code_blocks.CodeBlock,
    destination: anytype,
    is_uninitialized: bool,
) void {
    if (is_uninitialized) return;

    if (block.relocation == layouts.false_object) return;
    if (!layouts.hasTag(block.relocation, .byte_array)) return;

    const reloc_ba: *const layouts.ByteArray = @ptrFromInt(layouts.UNTAG(block.relocation));
    const reloc_cap = layouts.untagFixnumUnsigned(reloc_ba.capacity);
    if (reloc_cap == 0) return;

    const reloc_data = reloc_ba.data();
    const reloc_count = reloc_cap / @sizeOf(code_blocks.RelocationEntry);

    var modified = false;

    for (0..reloc_count) |i| {
        const entry_ptr: *const code_blocks.RelocationEntry = @ptrCast(@alignCast(reloc_data + i * @sizeOf(code_blocks.RelocationEntry)));
        const entry = entry_ptr.*;
        const rel_type = entry.getType();

        if (rel_type == .literal) {
            var op = code_blocks.InstructionOperand.init(entry, block, 0);
            const value = op.loadValue();
            const value_unsigned: Cell = @bitCast(value);

            if (!layouts.isImmediate(value_unsigned)) {
                const new_value = destination.copy(value_unsigned);
                if (new_value != value_unsigned) {
                    op.storeValue(@bitCast(new_value));
                    modified = true;
                }
            }
        }
    }

    if (modified) {
        block.flushIcache();
    }
}
