const std = @import("std");
const layouts = @import("layouts.zig");
const vm = @import("vm.zig");
const bump_allocator = @import("bump_allocator.zig");
const free_list = @import("free_list.zig");
const mark_bits = @import("mark_bits.zig");
const object_start_map = @import("object_start_map.zig");
const segments = @import("segments.zig");
const Cell = layouts.Cell;

pub const Generation = enum(u2) {
    nursery = 0,
    aging = 1,
    tenured = 2,
};

pub const AgingSpace = struct {
    start: Cell,
    end: Cell,
    size: Cell,
    here: Cell,
    object_start: object_start_map.ObjectStartMap,

    const Self = @This();

    pub fn init(allocator: std.mem.Allocator, start: Cell, size: Cell) !Self {
        const aligned_start = layouts.alignCell(start, layouts.data_alignment);
        const effective_size = (start + size) - aligned_start;
        return Self{
            .start = aligned_start,
            .end = start + size,
            .size = size,
            .here = aligned_start,
            .object_start = try object_start_map.ObjectStartMap.init(allocator, aligned_start, effective_size),
        };
    }

    pub fn deinit(self: *Self) void {
        self.object_start.deinit();
    }

    pub fn reset(self: *Self) void {
        self.here = self.start;
        self.object_start.clear();
    }

    pub fn allocate(self: *Self, size: Cell) ?Cell {
        const aligned_here = layouts.alignCell(self.here, layouts.data_alignment);
        const aligned_size = layouts.alignCell(size, layouts.data_alignment);
        if (aligned_here > self.end or aligned_size > self.end - aligned_here) {
            return null;
        }
        self.here = aligned_here + aligned_size;
        std.debug.assert(aligned_here % layouts.data_alignment == 0);
        std.debug.assert(self.here <= self.end);
        self.object_start.recordObjectStart(aligned_here);
        return aligned_here;
    }

    pub fn usedBytes(self: *const Self) Cell {
        return self.here - self.start;
    }

    pub fn freeBytes(self: *const Self) Cell {
        return self.end - self.here;
    }

    pub fn contains(self: *const Self, addr: Cell) bool {
        return addr >= self.start and addr < self.end;
    }
};

pub const TenuredSpace = struct {
    start: Cell,
    end: Cell,
    marks: mark_bits.MarkBits,
    size: Cell,
    free_list: *free_list.FreeListAllocator,
    object_start: object_start_map.ObjectStartMap,
    starts_valid: bool,
    allocator: std.mem.Allocator,

    const Self = @This();

    pub fn init(allocator: std.mem.Allocator, start: Cell, size: Cell) !Self {
        return initWithOptions(allocator, start, size, false);
    }

    pub fn initWithOptions(allocator: std.mem.Allocator, start: Cell, size: Cell, lazy_starts: bool) !Self {
        const fl = try allocator.create(free_list.FreeListAllocator);
        errdefer allocator.destroy(fl);
        fl.* = free_list.FreeListAllocator.init(allocator, start, size);
        errdefer fl.deinit();
        var marks = try mark_bits.MarkBits.init(allocator, start, size);
        errdefer marks.deinit();
        return Self{
            .start = start,
            .end = start + size,
            .marks = marks,
            .size = size,
            .free_list = fl,
            .object_start = try object_start_map.ObjectStartMap.initWithClear(allocator, start, size, !lazy_starts),
            .starts_valid = !lazy_starts,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Self) void {
        self.free_list.deinit();
        self.allocator.destroy(self.free_list);
        self.marks.deinit();
        self.object_start.deinit();
    }

    pub fn ensureStartsValid(self: *Self) void {
        if (self.starts_valid) return;
        self.object_start.clear();
        var current = self.start;
        while (current < self.end) {
            const obj: *const layouts.Object = @ptrFromInt(current);
            if (obj.isFree()) {
                const free_size = obj.header & ~@as(Cell, 7);
                if (free_size == 0) break;
                current += free_size;
                continue;
            }
            self.object_start.recordObjectStart(current);
            const size = free_list.objectSizeFromHeader(current);
            if (size == 0) break;
            current += size;
        }
        self.starts_valid = true;
    }

    pub fn allocate(self: *Self, size: Cell) ?Cell {
        const addr = self.free_list.allocate(size);
        if (addr) |a| {
            if (self.starts_valid) {
                self.object_start.recordAllocation(a);
            }
        }
        return addr;
    }

    pub fn contains(self: *const Self, addr: Cell) bool {
        return addr >= self.start and addr < self.end;
    }

    pub fn usedBytes(self: *const Self) Cell {
        return self.free_list.allocatedBytes();
    }

    pub fn freeBytes(self: *const Self) Cell {
        return self.free_list.freeBytes();
    }

    pub fn isMarked(self: *const Self, addr: Cell) bool {
        return self.marks.isMarked(addr);
    }

    pub fn clearMarks(self: *Self) void {
        self.marks.clearMarks();
    }
};

pub const DataHeap = struct {
    segment: segments.Segment,

    nursery: bump_allocator.BumpAllocator,
    aging: AgingSpace,
    aging_semispace: AgingSpace,
    tenured: TenuredSpace,

    cards: object_start_map.CardTable,
    decks: object_start_map.DeckTable,

    young_size: Cell,
    aging_size: Cell,
    tenured_size: Cell,

    nursery_collections: Cell,
    aging_collections: Cell,
    full_collections: Cell,

    allocator: std.mem.Allocator,

    const Self = @This();

    pub const default_young_size: Cell = 4 * 1024 * 1024; // 4MB
    pub const default_aging_size: Cell = 16 * 1024 * 1024; // 16MB
    pub const default_tenured_size: Cell = 128 * 1024 * 1024; // 128MB

    pub fn init(
        allocator: std.mem.Allocator,
        young_size: Cell,
        aging_size: Cell,
        tenured_size: Cell,
    ) !*Self {
        return initWithOptions(allocator, young_size, aging_size, tenured_size, 0, false);
    }

    pub fn initWithOptions(
        allocator: std.mem.Allocator,
        young_size: Cell,
        aging_size: Cell,
        tenured_size: Cell,
        preferred_start: Cell,
        lazy_tenured_starts: bool,
    ) !*Self {
        const self = try allocator.create(Self);
        errdefer allocator.destroy(self);

        const heap_align = @as(Cell, vm.deck_size);
        const tenured_sz = (std.math.add(Cell, tenured_size, heap_align - 1) catch return error.OutOfMemory) & ~(heap_align - 1);
        const aging_sz = (std.math.add(Cell, aging_size, heap_align - 1) catch return error.OutOfMemory) & ~(heap_align - 1);
        const young_sz = (std.math.add(Cell, young_size, heap_align - 1) catch return error.OutOfMemory) & ~(heap_align - 1);

        const aging_total = std.math.mul(Cell, aging_sz, 2) catch return error.OutOfMemory;
        const t1 = std.math.add(Cell, young_sz, aging_total) catch return error.OutOfMemory;
        const t2 = std.math.add(Cell, t1, tenured_sz) catch return error.OutOfMemory;
        const total_size = std.math.add(Cell, t2, vm.deck_size) catch return error.OutOfMemory;

        // Allocate the segment (hinting preferred_start for zero-relocation startup)
        self.segment = try segments.Segment.initWithHint(total_size, false, preferred_start);
        errdefer self.segment.deinit();

        const aligned_heap_start = layouts.alignCell(self.segment.start, vm.deck_size);
        const aligned_offset = aligned_heap_start - self.segment.start;
        std.debug.assert(aligned_offset <= self.segment.size);
        self.segment.size -= aligned_offset;
        self.segment.start = aligned_heap_start;
        self.segment.end = aligned_heap_start + self.segment.size;

        const tenured_start = self.segment.start;
        const aging_start = tenured_start + tenured_sz;
        const aging_semi_start = aging_start + aging_sz;
        const nursery_start = aging_semi_start + aging_sz;

        self.tenured = try TenuredSpace.initWithOptions(allocator, tenured_start, tenured_sz, lazy_tenured_starts);
        errdefer self.tenured.deinit();

        self.aging = try AgingSpace.init(allocator, aging_start, aging_sz);
        errdefer self.aging.deinit();
        self.aging_semispace = try AgingSpace.init(allocator, aging_semi_start, aging_sz);
        errdefer self.aging_semispace.deinit();
        self.nursery = bump_allocator.BumpAllocator{
            .start = nursery_start,
            .here = nursery_start,
            .end = nursery_start + young_sz,
            .size = young_sz,
        };

        self.cards = try object_start_map.CardTable.init(allocator, self.segment.start, self.segment.size);
        errdefer self.cards.deinit();

        self.decks = try object_start_map.DeckTable.init(allocator, self.segment.start, self.segment.size);
        errdefer self.decks.deinit();

        self.young_size = young_sz;
        self.aging_size = aging_sz;
        self.tenured_size = tenured_sz;
        self.nursery_collections = 0;
        self.aging_collections = 0;
        self.full_collections = 0;
        self.allocator = allocator;

        return self;
    }

    pub fn deinit(self: *Self) void {
        self.tenured.deinit();
        self.aging.deinit();
        self.aging_semispace.deinit();
        self.cards.deinit();
        self.decks.deinit();
        self.segment.deinit();
        self.allocator.destroy(self);
    }

    pub fn allocateNursery(self: *Self, size: Cell) ?Cell {
        if (!self.nursery.canAllot(size)) return null;
        return self.nursery.allocate(size);
    }

    pub fn allocateAging(self: *Self, size: Cell) ?Cell {
        return self.aging.allocate(size);
    }

    pub fn allocateTenured(self: *Self, size: Cell) ?Cell {
        return self.tenured.allocate(size);
    }

    pub fn addressGeneration(self: *const Self, addr: Cell) ?Generation {
        if (addr >= self.nursery.start and addr < self.nursery.end) {
            return .nursery;
        }
        if (addr >= self.aging.start and addr < self.aging.end) {
            return .aging;
        }
        if (addr >= self.aging_semispace.start and addr < self.aging_semispace.end) {
            return .aging;
        }
        if (addr >= self.tenured.start and addr < self.tenured.end) {
            return .tenured;
        }
        return null;
    }

    pub fn inYoungGeneration(self: *const Self, addr: Cell) bool {
        if (self.addressGeneration(addr)) |gen| {
            return gen == .nursery or gen == .aging;
        }
        return false;
    }

    pub fn contains(self: *const Self, addr: Cell) bool {
        return addr >= self.segment.start and addr < self.segment.end;
    }

    pub fn resetNursery(self: *Self) void {
        self.nursery.reset();
    }

    pub fn swapAgingSpaces(self: *Self) void {
        const tmp = self.aging;
        self.aging = self.aging_semispace;
        self.aging_semispace = tmp;
        self.aging_semispace.reset(); // Also clears object_start map
    }

    pub fn totalUsedBytes(self: *const Self) Cell {
        return self.nursery.usedBytes() + self.aging.usedBytes() + self.tenured.usedBytes();
    }

    pub fn usedBytes(self: *const Self) Cell {
        return self.totalUsedBytes();
    }

    pub fn totalFreeBytes(self: *const Self) Cell {
        return self.nursery.freeBytes() + self.aging.freeBytes() + self.tenured.freeBytes();
    }

    pub fn totalBytes(self: *const Self) Cell {
        return self.segment.size;
    }

    pub fn writeBarrier(self: *Self, slot_addr: Cell) void {
        if (slot_addr < self.segment.start or slot_addr >= self.segment.end) {
            return;
        }
        self.cards.markCard(slot_addr);
        self.decks.markDeck(slot_addr);
    }

    pub fn clearCards(self: *Self, start: Cell, end: Cell) void {
        if (start >= self.segment.end or end <= self.segment.start) {
            return;
        }

        const clamped_start = @max(start, self.segment.start);
        const clamped_end = @min(end, self.segment.end);

        const start_card = (clamped_start - self.segment.start) / vm.card_size;
        const end_card = (clamped_end - self.segment.start + vm.card_size - 1) / vm.card_size;

        const card_count = self.cards.cardCount();
        const safe_end_card = @min(end_card, card_count);

        if (start_card < safe_end_card) {
            @memset(self.cards.cards[start_card..safe_end_card], 0);
        }
    }

    pub fn clearDecks(self: *Self, start: Cell, end: Cell) void {
        if (start >= self.segment.end or end <= self.segment.start) {
            return;
        }

        const clamped_start = @max(start, self.segment.start);
        const clamped_end = @min(end, self.segment.end);

        const start_deck = (clamped_start - self.segment.start) / vm.deck_size;
        const end_deck = (clamped_end - self.segment.start + vm.deck_size - 1) / vm.deck_size;

        const deck_count = self.decks.deckCount();
        const safe_end_deck = @min(end_deck, deck_count);

        if (start_deck < safe_end_deck) {
            @memset(self.decks.decks[start_deck..safe_end_deck], 0);
        }
    }

    // Calculate high water mark - the minimum free space needed in tenured
    // This is the size of nursery + aging, which is the maximum amount that
    // could be promoted to tenured in a single collection
    pub fn highWaterMark(self: *const Self) Cell {
        return self.young_size + self.aging_size;
    }

    pub fn isHighFragmentation(self: *const Self) bool {
        return !self.tenured.free_list.hasBlockGreaterThan(self.highWaterMark());
    }

    pub fn isLowMemory(self: *const Self) bool {
        return self.tenured.free_list.free_space <= self.highWaterMark() or
            self.tenured.free_list.free_space < self.tenured_size / 4;
    }

    pub fn resetAging(self: *Self) void {
        self.aging.reset();
        self.clearCards(self.aging.start, self.aging.end);
        self.clearDecks(self.aging.start, self.aging.end);
        if (self.aging_semispace.usedBytes() > 0) {
            self.aging_semispace.reset();
            self.clearCards(self.aging_semispace.start, self.aging_semispace.end);
            self.clearDecks(self.aging_semispace.start, self.aging_semispace.end);
        }
    }

    pub fn grow(self: *const Self, requested_bytes: Cell) !*Self {
        return self.growWithSizes(requested_bytes, self.young_size, self.aging_size);
    }

    pub fn growWithSizes(self: *const Self, requested_bytes: Cell, young_size: Cell, aging_size: Cell) !*Self {
        const min_live_cover = self.tenured_size + self.young_size + self.aging_size;
        const base = @max(2 * self.tenured_size, min_live_cover);
        const new_tenured_size = layouts.alignCell(base + requested_bytes + young_size + aging_size, layouts.data_alignment);

        return DataHeap.init(
            self.allocator,
            young_size,
            aging_size,
            new_tenured_size,
        );
    }
};

test "tenured space releases allocations when metadata allocation fails" {
    var memory: [4096]u8 align(layouts.data_alignment) = undefined;
    // Creating the free-list allocator (index 0) succeeds; fail each of the
    // following mark-bitmap and object-start-map allocations (indices 1..2) in turn.
    for (1..3) |fail_index| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fail_index });
        try std.testing.expectError(error.OutOfMemory, TenuredSpace.init(failing.allocator(), @intFromPtr(&memory), memory.len));
        try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
}

test "data_heap basic allocation" {
    const allocator = std.testing.allocator;

    const heap = try DataHeap.init(
        allocator,
        4096,
        4096,
        8192,
    );
    defer heap.deinit();

    const obj1 = heap.allocateNursery(64);
    try std.testing.expect(obj1 != null);
    try std.testing.expectEqual(Generation.nursery, heap.addressGeneration(obj1.?).?);

    const obj2 = heap.allocateAging(64);
    try std.testing.expect(obj2 != null);
    try std.testing.expectEqual(Generation.aging, heap.addressGeneration(obj2.?).?);

    const obj3 = heap.allocateTenured(64);
    try std.testing.expect(obj3 != null);
    try std.testing.expectEqual(Generation.tenured, heap.addressGeneration(obj3.?).?);
}

test "data_heap generations" {
    const allocator = std.testing.allocator;

    const heap = try DataHeap.init(allocator, 4096, 4096, 8192);
    defer heap.deinit();

    try std.testing.expect(heap.inYoungGeneration(heap.nursery.start));
    try std.testing.expect(heap.inYoungGeneration(heap.aging.start));
    try std.testing.expect(!heap.inYoungGeneration(heap.tenured.start));

    try std.testing.expect(heap.contains(heap.nursery.start));
    try std.testing.expect(heap.contains(heap.tenured.start));
    try std.testing.expect(!heap.contains(0));
}

test "data_heap swap_aging" {
    const allocator = std.testing.allocator;

    const heap = try DataHeap.init(allocator, 4096, 4096, 8192);
    defer heap.deinit();

    const original_aging_start = heap.aging.start;
    const original_semi_start = heap.aging_semispace.start;

    _ = heap.allocateAging(64);
    try std.testing.expect(heap.aging.usedBytes() > 0);

    heap.swapAgingSpaces();

    try std.testing.expectEqual(original_semi_start, heap.aging.start);
    try std.testing.expectEqual(original_aging_start, heap.aging_semispace.start);

    try std.testing.expectEqual(@as(Cell, 0), heap.aging_semispace.usedBytes());
}
