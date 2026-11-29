const std = @import("std");
const layouts = @import("layouts.zig");
const vm_mod = @import("vm.zig");
const Cell = layouts.Cell;

/// Growable array for building arrays incrementally
pub const GrowableArray = struct {
    const Self = @This();

    // Current number of elements
    count: Cell,
    // Tagged pointer to backing array
    elements: Cell,
    // Parent VM for allocations
    vm: *vm_mod.FactorVM,

    /// Initialize a new growable array with given capacity
    /// Allocates memory via VM nursery
    pub fn init(parent_vm: *vm_mod.FactorVM, initial_capacity: Cell) ?GrowableArray {
        const arr = parent_vm.allotArray(initial_capacity, layouts.false_object) orelse return null;

        return GrowableArray{
            .count = 0,
            .elements = arr,
            .vm = parent_vm,
        };
    }

    /// Get the current capacity of the backing array
    pub fn capacity(self: *const GrowableArray) Cell {
        const array: *layouts.Array = @ptrFromInt(layouts.UNTAG(self.elements));
        return array.getCapacity();
    }

    /// Grow the backing array to accommodate at least count elements
    /// Allocates memory
    pub fn reallotArray(self: *GrowableArray, new_count: Cell) bool {
        const new_elements = self.vm.reallotArray(self.elements, new_count) orelse return false;
        self.elements = new_elements;
        return true;
    }

    /// Add a single element to the array
    /// Grows the array if necessary (doubles capacity)
    /// Allocates memory
    pub fn add(self: *GrowableArray, elt: Cell) bool {
        // Root elt to protect from GC during reallocation.
        var elt_root = elt;
        self.vm.data_roots.appendAssumeCapacity(&elt_root);
        defer _ = self.vm.data_roots.pop();
        std.debug.assert(self.count <= self.capacity());

        if (self.count == self.capacity()) {
            if (!self.reallotArray(@max(1, 2 * self.count))) {
                return false;
            }
        }

        const array: *layouts.Array = @ptrFromInt(layouts.UNTAG(self.elements));
        const data = array.data();
        data[self.count] = elt_root;

        // Write barrier: only needed for pointer stores.
        self.vm.writeBarrierKnownHeapWithValue(&data[self.count], elt_root);

        self.count += 1;
        return true;
    }

    /// Trim the backing array to exact size (count elements)
    /// Allocates memory
    pub fn trim(self: *GrowableArray) bool {
        return self.reallotArray(self.count);
    }

    /// Get the tagged backing array
    pub fn toArray(self: *const GrowableArray) Cell {
        return self.elements;
    }
};
