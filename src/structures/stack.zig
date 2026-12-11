const std = @import("std");
const mem = std.mem;
const testing = std.testing;

/// `static`: fixed inline array, never allocates.
/// `dynamic`: heap buffer that grows and shrinks.
const Variant = enum { static, dynamic };

/// A LIFO stack of `T`. `N` is the capacity for `.static`, or the initial
/// capacity for `.dynamic` (`0` means `4`).
///
/// `deinit` frees only the Dynamic buffer; the caller owns the stack itself.
pub fn Stack(comptime T: type, comptime N: usize, comptime V: Variant) type {
    return struct {
        const Self = @This();

        cursor: ?usize,
        data: Data,

        const Data = union(Variant) {
            // Backing array of elements
            static: [N]T,
            // Backing slice of elements
            dynamic: []T,
        };

        const Errors = error{
            /// `add` on a full Static stack.
            Overflow,
            /// `pop` on an empty stack.
            Underflow,
            /// Dynamic needed to allocate but `allocator` was `null`.
            MissingAllocator,
        };

        /// Creates an empty stack. `default` fills the Static array and is
        /// ignored for Dynamic, which allocates on the first `add`.
        pub fn init(default: T) Self {
            return .{ .cursor = null, .data = switch (V) {
                .static => .{ .static = @splat(default) },
                .dynamic => .{ .dynamic = &.{} },
            } };
        }

        /// Frees the Dynamic buffer. No-op for Static or empty stacks.
        pub fn deinit(self: *Self, allocator: mem.Allocator) void {
            if (self.data == .dynamic) allocator.free(self.data.dynamic);
        }

        /// Pushes `value`. Static ignores `allocator` and returns `Overflow`
        /// when full. Dynamic doubles its capacity when full.
        pub fn add(self: *Self, allocator: ?mem.Allocator, value: T) !void {
            if (self.empty()) {
                return switch (self.data) {
                    .static => {
                        self.data.static[0] = value;
                        self.cursor = 0;
                    },
                    .dynamic => {
                        if (allocator == null) return Errors.MissingAllocator;
                        const data = try allocator.?.alloc(T, if (N == 0) 4 else N);
                        allocator.?.free(self.data.dynamic);

                        self.data.dynamic = data;
                        self.data.dynamic[0] = value;
                        self.cursor = 0;
                    },
                };
            }

            if (self.full()) {
                switch (self.data) {
                    .static => return Errors.Overflow,
                    .dynamic => {
                        if (allocator == null) return Errors.MissingAllocator;
                        const n = self.len();
                        const data = try allocator.?.alloc(T, n * 2);

                        @memmove(data[0..n], self.data.dynamic);
                        allocator.?.free(self.data.dynamic);
                        self.data.dynamic = data;
                    },
                }
            }

            const cursor = (self.cursor orelse unreachable) + 1;
            switch (self.data) {
                .static => self.data.static[cursor] = value,
                .dynamic => self.data.dynamic[cursor] = value,
            }

            self.cursor.? += 1;
        }

        /// Removes and returns the top item, or `Underflow` if empty.
        /// Dynamic halves its capacity when under 25% full, which needs
        /// a non-null `allocator`.
        pub fn pop(self: *Self, allocator: ?mem.Allocator) !T {
            if (self.empty()) return Errors.Underflow;
            var result: ?T = null;

            const cursor = self.cursor orelse unreachable;
            switch (self.data) {
                .static => result = self.data.static[cursor],
                .dynamic => result = self.data.dynamic[cursor],
            }

            if (cursor == 0) {
                if (self.data == .dynamic) {
                    if (allocator == null) return Errors.MissingAllocator;
                    allocator.?.free(self.data.dynamic);
                    self.data.dynamic = &.{};
                }

                self.cursor = null;
            } else {
                if (self.data == .dynamic) {
                    if (self.len() < @divTrunc(self.cap(), 4)) {
                        if (allocator == null) return Errors.MissingAllocator;
                        const n = @divTrunc(self.cap(), 2);
                        const data = try allocator.?.alloc(T, n);

                        const k = self.len();
                        @memmove(data[0..k], self.data.dynamic[0..k]);

                        allocator.?.free(self.data.dynamic);
                        self.data.dynamic = data;
                    }
                }

                self.cursor.? -= 1;
            }

            return result orelse unreachable;
        }

        /// Returns the top item without removing it, or `null` if empty.
        pub fn top(self: *Self) ?T {
            const cursor = self.cursor orelse return null;
            return switch (self.data) {
                .static => self.data.static[cursor],
                .dynamic => self.data.dynamic[cursor],
            };
        }

        /// Returns the length of the stack
        pub fn len(self: *Self) usize {
            const cursor = self.cursor orelse return 0;
            return cursor + 1;
        }

        /// Returns the capacity of the stack
        pub fn cap(self: *Self) usize {
            switch (self.data) {
                .static => return self.data.static.len,
                .dynamic => return self.data.dynamic.len,
            }
        }

        /// Checks if the stack is empty
        pub fn empty(self: *Self) bool {
            return self.len() == 0;
        }

        /// Checks if the stack is full
        pub fn full(self: *Self) bool {
            return self.len() == self.cap();
        }
    };
}

const Context = struct {
    const Self = @This();

    const N = 16;
    const T = u8;
    const S = Stack(T, N, .static);
    const D = Stack(T, N, .dynamic);
    const E = S.Errors;
};

fn testStaticStack(_: Context, smith: *testing.Smith) !void {
    var oracle: [Context.N]Context.T = mem.zeroes([Context.N]Context.T);
    var stack: Context.S = .init(0);
    var cursor: ?usize = null;

    const Operations = enum { add, pop, top };
    while (!smith.eos()) {
        const op = smith.value(Operations);
        const value = smith.value(Context.T);

        switch (op) {
            .add => {
                if (cursor) |c| {
                    if (c == Context.N - 1) {
                        const expected = Context.E.Overflow;
                        const actual = stack.add(null, value);
                        try testing.expectError(expected, actual);
                    } else {
                        cursor.? += 1;
                        oracle[c + 1] = value;
                        try stack.add(null, value);
                    }
                } else {
                    cursor = 0;
                    oracle[0] = value;
                    try stack.add(null, value);
                }
            },

            .pop => {
                if (cursor) |c| {
                    const expected = oracle[c];
                    const actual = stack.pop(null);
                    try testing.expectEqual(expected, actual);

                    switch (c) {
                        0 => cursor = null,
                        else => cursor.? -= 1,
                    }
                } else {
                    const expected = Context.E.Underflow;
                    const actual = stack.pop(null);
                    try testing.expectError(expected, actual);
                }
            },

            .top => {
                const expected = if (cursor) |c| oracle[c] else null;
                const actual = stack.top();
                try testing.expectEqual(expected, actual);
            },
        }

        const expected = oracle;
        const actual = stack.data.static;

        try testing.expectEqual(expected.len, actual.len);
        try testing.expectEqualSlices(Context.T, &expected, &actual);
    }
}

fn testDynamicStack(_: Context, smith: *testing.Smith) !void {
    const allocator = testing.allocator;

    var oracle: std.ArrayList(Context.T) = .empty;
    defer oracle.deinit(allocator);

    var stack: Context.D = .init(0);
    defer stack.deinit(allocator);

    const Operations = enum { add, pop, top };
    while (!smith.eos()) {
        const op = smith.value(Operations);
        const value = smith.value(Context.T);

        switch (op) {
            .add => {
                try oracle.append(allocator, value);
                try stack.add(allocator, value);
            },
            .pop => {
                if (oracle.items.len > 0) {
                    const expected = oracle.pop() orelse unreachable;
                    const actual = stack.pop(allocator);
                    try testing.expectEqual(expected, actual);
                } else {
                    const expected = Context.E.Underflow;
                    const actual = stack.pop(allocator);
                    try testing.expectError(expected, actual);
                }
            },
            .top => {
                const expected = oracle.last();
                const actual = stack.top();
                try testing.expectEqual(expected, actual);
            },
        }

        const expected = oracle.items;
        const actual = stack.data.dynamic;
        const n = if (stack.cursor) |c| c + 1 else 0;

        try testing.expectEqualSlices(Context.T, expected[0..n], actual[0..n]);
    }
}

test "Stack: Static Fuzz" {
    try testing.fuzz(Context{}, testStaticStack, .{});
}

test "Stack: Dynamic Fuzz" {
    try testing.fuzz(Context{}, testDynamicStack, .{});
}
