const std = @import("std");
const layouts = @import("layouts.zig");
const Cell = layouts.Cell;
const Allocator = std.mem.Allocator;

// Free list allocator constants
pub const free_list_count: usize = 32;
pub const block_granularity: Cell = layouts.data_alignment; // 16 bytes
pub const allocation_page_size: Cell = 1024;
pub const small_block_max_size: Cell = free_list_count * block_granularity; // 512 bytes
pub const min_block_size: Cell = block_granularity; // 16 bytes

// TLSF constants for large blocks (> 512 bytes, so floor(log2(size)) >= 9)
const tlsf_fl_min: usize = 9;
const tlsf_sl_bits: usize = 5;
const tlsf_sl_count: usize = 1 << tlsf_sl_bits; // 32 linear subdivisions per power of 2
const tlsf_fl_count: usize = if (@sizeOf(Cell) == 8) 40 else 23;

// Free block header - stored in-place in free memory.
// Intrusive links are stored directly in the free payload after `header`:
//   Small free blocks (>= 16B): `next` at offset @sizeOf(Cell).
//   Large free blocks (>= 528B): `prev` at @sizeOf(Cell), `next` at 2*@sizeOf(Cell).
pub const FreeBlock = struct {
    const Self = @This();

    header: Cell, // = size | 1 (free bit)

    pub fn init(self: *FreeBlock, block_size: Cell) void {
        std.debug.assert(block_size >= min_block_size);
        self.header = (block_size & ~@as(Cell, 7)) | 1;
    }

    pub fn isFree(self: *const FreeBlock) bool {
        return (self.header & 1) == 1;
    }

    pub fn size(self: *const FreeBlock) Cell {
        const s = self.header & ~@as(Cell, 7);
        std.debug.assert(s > 0);
        return s;
    }

    inline fn smallNextPtr(addr: Cell) *Cell {
        return @ptrFromInt(addr + @sizeOf(Cell));
    }

    inline fn largePrevPtr(addr: Cell) *Cell {
        return @ptrFromInt(addr + @sizeOf(Cell));
    }

    inline fn largeNextPtr(addr: Cell) *Cell {
        return @ptrFromInt(addr + 2 * @sizeOf(Cell));
    }
};

// O(1) segregated intrusive free-list allocator:
// - Exact-size intrusive singly-linked lists for 16B..512B small blocks.
// - Two-Level Segregated Fit (TLSF) intrusive doubly-linked lists for > 512B large blocks.
// Zero external heap allocations during sweep, free, or allocation.
pub const FreeListAllocator = struct {
    start: Cell,
    end: Cell,
    size: Cell,

    // Small blocks: bucket i holds free blocks of exact size (i+1) * block_granularity.
    // Value is head block address, or 0 if empty.
    small_blocks: [free_list_count]Cell,
    non_empty_mask: u32,

    // TLSF large blocks (> 512B): 2-level bitmap + doubly-linked intrusive lists.
    fl_bitmap: u64,
    sl_bitmap: [tlsf_fl_count]u32,
    large_blocks: [tlsf_fl_count][tlsf_sl_count]Cell,

    free_block_count: Cell,
    free_space: Cell,

    allocator: Allocator,

    const Self = @This();

    pub fn initEmpty(allocator: Allocator, start: Cell, region_size: Cell) Self {
        return Self{
            .start = start,
            .end = start + region_size,
            .size = region_size,
            .small_blocks = @splat(0),
            .non_empty_mask = 0,
            .fl_bitmap = 0,
            .sl_bitmap = @splat(0),
            .large_blocks = @splat(@splat(0)),
            .free_block_count = 0,
            .free_space = 0,
            .allocator = allocator,
        };
    }

    pub fn init(allocator: Allocator, start: Cell, region_size: Cell) Self {
        var self = initEmpty(allocator, start, region_size);
        if (region_size >= min_block_size) {
            self.addFreeBlock(start, region_size);
        }
        return self;
    }

    /// Initialize allocator for image loading - creates a free block AFTER the occupied bytes
    pub fn initForImageLoad(allocator: Allocator, start: Cell, total_size: Cell, occupied: Cell) Self {
        var self = initEmpty(allocator, start, total_size);
        const free_start = start + occupied;
        const free_size = total_size - occupied;
        if (free_size >= min_block_size) {
            self.addFreeBlock(free_start, free_size);
        }
        return self;
    }

    pub fn deinit(self: *Self) void {
        _ = self;
    }

    inline fn sizeToIndex(size: Cell) ?usize {
        if (size < min_block_size or size > small_block_max_size) return null;
        return @intCast((size / block_granularity) - 1);
    }

    const TlsfPos = struct {
        fl: usize,
        sl: usize,
    };

    inline fn tlsfMapping(block_size: Cell) TlsfPos {
        std.debug.assert(block_size > small_block_max_size);
        const fl_raw: usize = (@bitSizeOf(Cell) - 1) - @clz(block_size);
        const fl = fl_raw - tlsf_fl_min;
        std.debug.assert(fl < tlsf_fl_count);
        const shift: layouts.CellShift = @intCast(fl_raw - tlsf_sl_bits);
        const sl: usize = @intCast((block_size >> shift) & (tlsf_sl_count - 1));
        return .{ .fl = fl, .sl = sl };
    }

    inline fn unlinkLargeBlock(self: *Self, addr: Cell, fl: usize, sl: usize) void {
        const prev = FreeBlock.largePrevPtr(addr).*;
        const next = FreeBlock.largeNextPtr(addr).*;
        if (prev != 0) {
            FreeBlock.largeNextPtr(prev).* = next;
        } else {
            self.large_blocks[fl][sl] = next;
            if (next == 0) {
                self.sl_bitmap[fl] &= ~(@as(u32, 1) << @intCast(sl));
                if (self.sl_bitmap[fl] == 0) {
                    self.fl_bitmap &= ~(@as(u64, 1) << @intCast(fl));
                }
            }
        }
        if (next != 0) {
            FreeBlock.largePrevPtr(next).* = prev;
        }
    }

    pub fn addFreeBlock(self: *Self, address: Cell, block_size: Cell) void {
        if (block_size < min_block_size) return;
        std.debug.assert(address >= self.start and address + block_size <= self.end);

        const block: *FreeBlock = @ptrFromInt(address);
        block.init(block_size);

        self.free_block_count += 1;
        self.free_space += block_size;

        if (sizeToIndex(block_size)) |index| {
            FreeBlock.smallNextPtr(address).* = self.small_blocks[index];
            self.small_blocks[index] = address;
            self.non_empty_mask |= @as(u32, 1) << @intCast(index);
        } else {
            const pos = tlsfMapping(block_size);
            const head = self.large_blocks[pos.fl][pos.sl];
            FreeBlock.largePrevPtr(address).* = 0;
            FreeBlock.largeNextPtr(address).* = head;
            if (head != 0) {
                FreeBlock.largePrevPtr(head).* = address;
            }
            self.large_blocks[pos.fl][pos.sl] = address;
            self.sl_bitmap[pos.fl] |= @as(u32, 1) << @intCast(pos.sl);
            self.fl_bitmap |= @as(u64, 1) << @intCast(pos.fl);
        }
    }

    // Allocate a block of at least 'requested_size' bytes.
    pub fn allocate(self: *Self, requested_size: Cell) ?Cell {
        const size = @max(layouts.alignCell(requested_size, block_granularity), min_block_size);
        if (size > self.free_space) return null;

        if (sizeToIndex(size)) |index| {
            const head = self.small_blocks[index];
            if (head != 0) {
                const next = FreeBlock.smallNextPtr(head).*;
                self.small_blocks[index] = next;
                if (next == 0) {
                    self.non_empty_mask &= ~(@as(u32, 1) << @intCast(index));
                }
                self.free_block_count -= 1;
                self.free_space -= size;
                const block: *FreeBlock = @ptrFromInt(head);
                block.header = 0;
                return head;
            }

            // Page promotion: grab a large block, slice into exact small blocks,
            // return the first directly and chain the rest into small_blocks[index].
            const page_size = ((allocation_page_size + size - 1) / size) * size;
            if (self.allocateLargeBlock(page_size)) |page_addr| {
                const num_blocks = page_size / size;
                if (num_blocks > 1) {
                    const first_rest = page_addr + size;
                    var cur = first_rest;
                    var i: Cell = 1;
                    while (i + 1 < num_blocks) : (i += 1) {
                        const next_addr = cur + size;
                        const sb: *FreeBlock = @ptrFromInt(cur);
                        sb.init(size);
                        FreeBlock.smallNextPtr(cur).* = next_addr;
                        cur = next_addr;
                    }
                    const last_sb: *FreeBlock = @ptrFromInt(cur);
                    last_sb.init(size);
                    FreeBlock.smallNextPtr(cur).* = 0;

                    self.small_blocks[index] = first_rest;
                    self.non_empty_mask |= @as(u32, 1) << @intCast(index);
                    self.free_block_count += num_blocks - 1;
                    self.free_space += (num_blocks - 1) * size;
                }
                return page_addr;
            }

            // Fallback: try any large block >= size (handles 528..1008B large blocks).
            return self.allocateLargeBlock(size);
        }

        return self.allocateLargeBlock(size);
    }

    // O(1) TLSF large-block search, unlink, and split.
    fn allocateLargeBlock(self: *Self, size: Cell) ?Cell {
        if (self.fl_bitmap == 0) return null;

        const search_size = @max(size, small_block_max_size + block_granularity);
        const pos = tlsfMapping(search_size);

        var chosen_addr: Cell = 0;
        var chosen_size: Cell = 0;
        var chosen_fl: usize = pos.fl;
        var chosen_sl: usize = pos.sl;

        // 1. Probe exact (fl, sl) bucket (bounded to 8 entries for O(1) tight fit).
        const exact_head = self.large_blocks[pos.fl][pos.sl];
        if (exact_head != 0) {
            var best_addr: Cell = 0;
            var best_size: Cell = std.math.maxInt(Cell);
            var cur = exact_head;
            var probes: usize = 0;
            while (cur != 0 and probes < 8) : (probes += 1) {
                const b: *const FreeBlock = @ptrFromInt(cur);
                const s = b.size();
                if (s >= size and s < best_size) {
                    best_addr = cur;
                    best_size = s;
                    if (s == size) break;
                }
                cur = FreeBlock.largeNextPtr(cur).*;
            }
            if (best_addr != 0) {
                chosen_addr = best_addr;
                chosen_size = best_size;
            }
        }

        // 2. Otherwise pop head of the next strictly larger non-empty (fl, sl) bucket.
        if (chosen_addr == 0) {
            const sl_mask: u32 = if (pos.sl + 1 < tlsf_sl_count)
                self.sl_bitmap[pos.fl] & (~@as(u32, 0) << @intCast(pos.sl + 1))
            else
                0;

            if (sl_mask != 0) {
                chosen_fl = pos.fl;
                chosen_sl = @ctz(sl_mask);
                chosen_addr = self.large_blocks[chosen_fl][chosen_sl];
                chosen_size = @as(*const FreeBlock, @ptrFromInt(chosen_addr)).size();
            } else {
                const fl_mask: u64 = if (pos.fl + 1 < tlsf_fl_count)
                    self.fl_bitmap & (~@as(u64, 0) << @intCast(pos.fl + 1))
                else
                    0;

                if (fl_mask == 0) {
                    // No larger bucket exists: finish scanning the exact bucket if > 8 entries.
                    if (exact_head != 0) {
                        var cur = exact_head;
                        var skip: usize = 0;
                        while (cur != 0 and skip < 8) : (skip += 1) {
                            cur = FreeBlock.largeNextPtr(cur).*;
                        }
                        while (cur != 0) {
                            const s = @as(*const FreeBlock, @ptrFromInt(cur)).size();
                            if (s >= size) {
                                chosen_addr = cur;
                                chosen_size = s;
                                chosen_fl = pos.fl;
                                chosen_sl = pos.sl;
                                break;
                            }
                            cur = FreeBlock.largeNextPtr(cur).*;
                        }
                    }
                    if (chosen_addr == 0) return null;
                } else {
                    chosen_fl = @ctz(fl_mask);
                    chosen_sl = @ctz(self.sl_bitmap[chosen_fl]);
                    chosen_addr = self.large_blocks[chosen_fl][chosen_sl];
                    chosen_size = @as(*const FreeBlock, @ptrFromInt(chosen_addr)).size();
                }
            }
        }

        std.debug.assert(chosen_addr != 0 and chosen_size >= size);
        self.unlinkLargeBlock(chosen_addr, chosen_fl, chosen_sl);
        self.free_block_count -= 1;
        self.free_space -= chosen_size;

        const remaining = chosen_size - size;
        if (remaining >= min_block_size) {
            self.addFreeBlock(chosen_addr + size, remaining);
        }

        const block: *FreeBlock = @ptrFromInt(chosen_addr);
        block.header = 0;
        return chosen_addr;
    }

    pub fn free(self: *Self, address: Cell, block_size: Cell) void {
        self.addFreeBlock(address, block_size);
    }

    pub fn freeBlockCount(self: *const Self) Cell {
        return self.free_block_count;
    }

    pub fn freeBytes(self: *const Self) Cell {
        return self.free_space;
    }

    pub fn allocatedBytes(self: *const Self) Cell {
        return self.size - self.free_space;
    }

    pub fn largestFreeBlock(self: *const Self) Cell {
        if (self.fl_bitmap != 0) {
            const top_fl: usize = 63 - @clz(self.fl_bitmap);
            const top_sl: usize = 31 - @clz(self.sl_bitmap[top_fl]);
            var max_size: Cell = 0;
            var cur = self.large_blocks[top_fl][top_sl];
            while (cur != 0) {
                const s = @as(*const FreeBlock, @ptrFromInt(cur)).size();
                if (s > max_size) max_size = s;
                if (top_fl == 0) break; // fl == 0 buckets have exact 16-byte width
                cur = FreeBlock.largeNextPtr(cur).*;
            }
            return max_size;
        }

        if (self.non_empty_mask != 0) {
            const highest_bit: usize = 31 - @clz(self.non_empty_mask);
            return (@as(Cell, highest_bit) + 1) * block_granularity;
        }

        return 0;
    }

    pub fn hasBlockGreaterThan(self: *const Self, min_size: Cell) bool {
        if (self.fl_bitmap != 0) {
            const top_fl: usize = 63 - @clz(self.fl_bitmap);
            const top_sl: usize = 31 - @clz(self.sl_bitmap[top_fl]);
            const fl_raw: layouts.CellShift = @intCast(top_fl + tlsf_fl_min);
            const sl_shift: layouts.CellShift = @intCast(top_fl + tlsf_fl_min - tlsf_sl_bits);
            const lower_bound: Cell = (@as(Cell, 1) << fl_raw) + (@as(Cell, top_sl) << sl_shift);
            if (lower_bound > min_size) return true;
            const upper_bound: Cell = lower_bound + ((@as(Cell, 1) << sl_shift) - 1);
            if (upper_bound <= min_size) return false;
            var cur = self.large_blocks[top_fl][top_sl];
            while (cur != 0) {
                const s = @as(*const FreeBlock, @ptrFromInt(cur)).size();
                if (s > min_size) return true;
                cur = FreeBlock.largeNextPtr(cur).*;
            }
            return false;
        }

        if (self.non_empty_mask != 0) {
            const highest_bit: usize = 31 - @clz(self.non_empty_mask);
            return (@as(Cell, highest_bit) + 1) * block_granularity > min_size;
        }

        return false;
    }

    pub fn canAllot(self: *const Self, size: Cell) bool {
        const min_size = @max(size, allocation_page_size);
        return self.largestFreeBlock() >= min_size;
    }

    pub fn reset(self: *Self) void {
        @memset(&self.small_blocks, 0);
        self.non_empty_mask = 0;
        if (self.fl_bitmap != 0) {
            var fm = self.fl_bitmap;
            while (fm != 0) {
                const fl: usize = @ctz(fm);
                fm &= fm - 1;
                var sm = self.sl_bitmap[fl];
                while (sm != 0) {
                    const sl: usize = @ctz(sm);
                    sm &= sm - 1;
                    self.large_blocks[fl][sl] = 0;
                }
                self.sl_bitmap[fl] = 0;
            }
            self.fl_bitmap = 0;
        }
        self.free_block_count = 0;
        self.free_space = 0;
    }

    pub fn initialFreeList(self: *Self, occupied: Cell) void {
        self.reset();

        if (occupied < self.size) {
            const free_start = self.start + occupied;
            const free_size = self.size - occupied;
            if (free_size >= min_block_size) {
                self.addFreeBlock(free_start, free_size);
            }
        }
    }

    // Validate free list (debug-only, O(n) over all free blocks)
    pub fn validateFreeList(self: *const Self) void {
        if (comptime @import("builtin").mode != .debug) return;
        var total_free: Cell = 0;
        var block_count: Cell = 0;

        for (self.small_blocks, 0..) |head, bucket_idx| {
            const bit_set = (self.non_empty_mask & (@as(u32, 1) << @intCast(bucket_idx))) != 0;
            std.debug.assert(bit_set == (head != 0));
            const expected_size = (@as(Cell, bucket_idx) + 1) * block_granularity;
            var cur = head;
            while (cur != 0) {
                const block: *const FreeBlock = @ptrFromInt(cur);
                std.debug.assert(block.isFree());
                std.debug.assert(block.size() == expected_size);
                total_free += expected_size;
                block_count += 1;
                cur = FreeBlock.smallNextPtr(cur).*;
            }
        }

        for (0..tlsf_fl_count) |fl| {
            const fl_set = (self.fl_bitmap & (@as(u64, 1) << @intCast(fl))) != 0;
            std.debug.assert(fl_set == (self.sl_bitmap[fl] != 0));
            for (0..tlsf_sl_count) |sl| {
                const sl_set = (self.sl_bitmap[fl] & (@as(u32, 1) << @intCast(sl))) != 0;
                const head = self.large_blocks[fl][sl];
                std.debug.assert(sl_set == (head != 0));
                var prev: Cell = 0;
                var cur = head;
                while (cur != 0) {
                    const block: *const FreeBlock = @ptrFromInt(cur);
                    std.debug.assert(block.isFree());
                    const s = block.size();
                    const mapped = tlsfMapping(s);
                    std.debug.assert(mapped.fl == fl and mapped.sl == sl);
                    std.debug.assert(FreeBlock.largePrevPtr(cur).* == prev);
                    total_free += s;
                    block_count += 1;
                    prev = cur;
                    cur = FreeBlock.largeNextPtr(cur).*;
                }
            }
        }

        std.debug.assert(total_free == self.free_space);
        std.debug.assert(block_count == self.free_block_count);
    }
};

// Calculate object size from its header
pub fn objectSizeFromHeader(address: Cell) Cell {
    return layouts.objectVisitInfoFromAddress(address).size;
}

// Tests
test "free_list basic allocation" {
    const size: Cell = 0x10000;
    const mem = std.testing.allocator.alloc(u8, size) catch return;
    defer std.testing.allocator.free(mem);

    const start: Cell = @intFromPtr(mem.ptr);
    var allocator = FreeListAllocator.init(std.testing.allocator, start, size);
    defer allocator.deinit();

    try std.testing.expectEqual(size, allocator.freeBytes());
    try std.testing.expectEqual(@as(Cell, 1), allocator.freeBlockCount());

    const block1 = allocator.allocate(64);
    try std.testing.expect(block1 != null);

    const block2 = allocator.allocate(128);
    try std.testing.expect(block2 != null);
    try std.testing.expect(block2.? != block1.?);

    try std.testing.expect(allocator.freeBytes() < size);
    allocator.validateFreeList();
}

test "free_list 16-byte allocation" {
    const size: Cell = 0x10000;
    const mem = std.testing.allocator.alloc(u8, size) catch return;
    defer std.testing.allocator.free(mem);

    const start: Cell = @intFromPtr(mem.ptr);
    var allocator = FreeListAllocator.init(std.testing.allocator, start, size);
    defer allocator.deinit();

    const block = allocator.allocate(16);
    try std.testing.expect(block != null);

    const block2 = allocator.allocate(16);
    try std.testing.expect(block2 != null);
    try std.testing.expect(block2.? != block.?);
    allocator.validateFreeList();
}

test "free_list TLSF fragmented large and small blocks" {
    const size: Cell = 0x100000;
    const mem = try std.testing.allocator.alignedAlloc(u8, .@"16", size);
    defer std.testing.allocator.free(mem);

    const start: Cell = @intFromPtr(mem.ptr);
    var fl = FreeListAllocator.init(std.testing.allocator, start, size);
    defer fl.deinit();

    fl.reset();
    // Populate fragmented blocks of sizes spanning small (16..512) and large (528..4096)
    var offset: Cell = 0;
    var step: Cell = 16;
    while (offset + step <= size) {
        fl.addFreeBlock(start + offset, step);
        offset += step;
        step += 16;
        if (step > 4096) step = 528;
    }
    fl.validateFreeList();
    try std.testing.expectEqual(@as(Cell, 4096), fl.largestFreeBlock());

    // Allocate across exact, non-exact, and page-promoted sizes
    const requests = [_]Cell{ 16, 48, 512, 528, 704, 1024, 1504, 2048, 3008, 4096 };
    for (requests) |req| {
        const ptr = fl.allocate(req);
        try std.testing.expect(ptr != null);
        fl.validateFreeList();
    }
}
