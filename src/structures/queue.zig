const std = @import("std");
const mem = std.mem;
const testing = std.testing;

/// `static`: fixed inline array, never allocates.
/// `dynamic`: heap buffer that grows and shrinks.
const Variant = enum { static, dynamic };

/// A FIFO queue of `T`. `N` is the capacity for `.static`, or the initial
/// capacity for `.dynamic` (`0` means `4`).
///
/// `deinit` frees only the Dynamic buffer; the caller owns the queue itself.
pub fn Queue(comptime T: type, comptime N: usize, comptime V: Variant) type {
    return struct {
        const Self = @This();

        head: ?usize,
        tail: ?usize,
        data: Data,

        const Data = union(Variant) {
            // Backing array of elements
            static: [N]T,
            // Backing slice of elements
            dynamic: []T,
        };

        const Errors = error{
            /// `add` on a full static queue.
            Overflow,
            /// `pop` on an empty queue.
            Underflow,
            /// Dynamic needed to allocate but `allocator` was `null`.
            MissingAllocator,
        };

        /// Creates an empty queue. `default` fills the Static array and is
        /// ignored for Dynamic, which allocates on the first `add`.
        pub fn init(default: T) Self {
            return .{ .head = null, .tail = null, .data = switch (V) {
                .static => .{ .static = @splat(default) },
                .dynamic => .{ .dynamic = &.{} },
            } };
        }

        /// Frees the Dynamic buffer. No-op for Static or empty queues.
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
                        self.head = 0;
                        self.tail = 0;
                    },
                    .dynamic => {
                        if (allocator == null) return Errors.MissingAllocator;
                        const data = try allocator.?.alloc(T, if (N == 0) 4 else N);
                        allocator.?.free(self.data.dynamic);

                        self.data.dynamic = data;
                        self.data.dynamic[0] = value;
                        self.head = 0;
                        self.tail = 0;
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

                        for (0..n) |i| {
                            const cursor = (self.head orelse unreachable) + i;
                            data[i] = self.data.dynamic[cursor % self.cap()];
                        }

                        allocator.?.free(self.data.dynamic);
                        self.data.dynamic = data;
                        self.head = 0;
                        self.tail = n - 1;
                    },
                }
            }

            const tail = self.tail orelse unreachable;
            const cursor = (tail + 1) % self.cap();

            switch (self.data) {
                .static => self.data.static[cursor] = value,
                .dynamic => self.data.dynamic[cursor] = value,
            }

            self.tail.? += 1;
        }

        /// Removes and returns the first item, or `Underflow` if empty.
        /// Dynamic halves its capacity when under 25% full, which needs
        /// a non-null `allocator`.
        pub fn pop(self: *Self, allocator: ?mem.Allocator) !T {
            if (self.empty()) return Errors.Underflow;
            var result: ?T = null;

            const head = self.head orelse unreachable;
            const tail = self.tail orelse unreachable;

            const cursor = head % self.cap();
            switch (self.data) {
                .static => result = self.data.static[cursor],
                .dynamic => result = self.data.dynamic[cursor],
            }

            if (head == tail) {
                if (self.data == .dynamic) {
                    if (allocator == null) return Errors.MissingAllocator;
                    allocator.?.free(self.data.dynamic);
                    self.data.dynamic = &.{};
                }

                self.head = null;
                self.tail = null;
            } else {
                if (self.data == .dynamic) {
                    if (self.len() < @divTrunc(self.cap(), 4)) {
                        if (allocator == null) return Errors.MissingAllocator;
                        const n = @divTrunc(self.cap(), 2);
                        const data = try allocator.?.alloc(T, n);
                        const count = self.len();

                        for (0..count) |i| {
                            const c = (self.head orelse unreachable) + i;
                            data[i] = self.data.dynamic[c % self.cap()];
                        }

                        allocator.?.free(self.data.dynamic);
                        self.data.dynamic = data;
                        self.head = 0;
                        self.tail = count - 1;
                    }
                }

                self.head.? += 1;
            }

            return result orelse unreachable;
        }

        /// Returns the first item without removing it, or `null` if empty.
        pub fn front(self: Self) ?T {
            const head = self.head orelse return null;
            return switch (self.data) {
                .static => self.data.static[head % self.cap()],
                .dynamic => self.data.dynamic[head % self.cap()],
            };
        }

        /// Returns the last item without removing it, or `null` if empty.
        pub fn back(self: Self) ?T {
            const tail = self.tail orelse return null;
            return switch (self.data) {
                .static => self.data.static[tail % self.cap()],
                .dynamic => self.data.dynamic[tail % self.cap()],
            };
        }

        /// Returns the height of the queue
        pub fn len(self: Self) usize {
            const head = self.head orelse return 0;
            const tail = self.tail orelse return 0;
            return (tail - head) + 1;
        }

        /// Returns the capacity of the queue
        pub fn cap(self: Self) usize {
            switch (self.data) {
                .static => return self.data.static.len,
                .dynamic => return self.data.dynamic.len,
            }
        }

        /// Checks if the queue is empty
        pub fn empty(self: Self) bool {
            return self.len() == 0;
        }

        /// Checks if the queue is full
        pub fn full(self: Self) bool {
            return self.len() == self.cap();
        }
    };
}

const Context = struct {
    const Self = @This();

    const N = 16;
    const T = u8;
    const S = Queue(T, N, .static);
    const D = Queue(T, N, .dynamic);
    const E = S.Errors;
};

fn testStaticQueue(_: Context, smith: *testing.Smith) !void {
    const allocator = testing.allocator;

    var oracle: std.Deque(Context.T) = try .initCapacity(allocator, Context.N);
    defer oracle.deinit(allocator);

    var queue: Context.S = .init(0);

    const Operations = enum { add, pop, front, back };
    while (!smith.eos()) {
        const op = smith.value(Operations);
        const value = smith.value(Context.T);

        switch (op) {
            .add => {
                if (oracle.len == Context.N) {
                    const expected = Context.E.Overflow;
                    const actual = queue.add(null, value);
                    try testing.expectError(expected, actual);
                } else {
                    oracle.pushBackAssumeCapacity(value);
                    try queue.add(null, value);
                }
            },

            .pop => {
                if (oracle.len == 0) {
                    const expected = Context.E.Underflow;
                    const actual = queue.pop(null);
                    try testing.expectError(expected, actual);
                } else {
                    const expected = oracle.popFront() orelse unreachable;
                    const actual = try queue.pop(null);
                    try testing.expectEqual(expected, actual);
                }
            },

            .front => {
                const expected = oracle.front();
                const actual = queue.front();
                try testing.expectEqual(expected, actual);
            },

            .back => {
                const expected = oracle.back();
                const actual = queue.back();
                try testing.expectEqual(expected, actual);
            },
        }

        var expected: [Context.N]Context.T = mem.zeroes([Context.N]Context.T);
        var actual: [Context.N]Context.T = mem.zeroes([Context.N]Context.T);

        var iter = oracle.iterator();
        const n = queue.len();

        var i: usize = 0;
        while (iter.next()) |v| {
            expected[i] = v;
            i += 1;
        }

        var j: usize = 0;
        for (0..n) |k| {
            const head = queue.head orelse 0;
            actual[j] = queue.data.static[(head + k) % queue.cap()];
            j += 1;
        }

        try testing.expectEqualSlices(Context.T, &expected, &actual);
    }
}

fn testDynamicQueue(_: Context, smith: *testing.Smith) !void {
    const allocator = testing.allocator;

    var oracle: std.Deque(Context.T) = .empty;
    defer oracle.deinit(allocator);

    var queue: Context.D = .init(0);
    defer queue.deinit(allocator);

    const Operations = enum { add, pop, front, back };

    while (!smith.eos()) {
        const op = smith.value(Operations);
        const value = smith.value(Context.T);

        switch (op) {
            .add => {
                try oracle.pushBack(allocator, value);
                try queue.add(allocator, value);
            },

            .pop => {
                if (oracle.len == 0) {
                    const expected = Context.E.Underflow;
                    const actual = queue.pop(allocator);
                    try testing.expectError(expected, actual);
                } else {
                    const expected = oracle.popFront() orelse unreachable;
                    const actual = try queue.pop(allocator);
                    try testing.expectEqual(expected, actual);
                }
            },

            .front => {
                const expected = oracle.front();
                const actual = queue.front();
                try testing.expectEqual(expected, actual);
            },

            .back => {
                const expected = oracle.back();
                const actual = queue.back();
                try testing.expectEqual(expected, actual);
            },
        }
    }

    const n = oracle.len;
    var iter = oracle.iterator();

    var expected = try allocator.alloc(Context.T, n);
    defer allocator.free(expected);

    var actual = try allocator.alloc(Context.T, n);
    defer allocator.free(actual);

    var i: usize = 0;
    while (iter.next()) |v| {
        expected[i] = v;
        i += 1;
    }

    var j: usize = 0;
    for (0..n) |k| {
        const head = queue.head orelse 0;
        actual[j] = queue.data.dynamic[(head + k) % queue.cap()];
        j += 1;
    }

    try testing.expectEqualSlices(Context.T, expected, actual);
}

test "Queue: Static Fuzz" {
    try testing.fuzz(Context{}, testStaticQueue, .{});
}

test "Queue: Dynamic Fuzz" {
    try testing.fuzz(Context{}, testDynamicQueue, .{});
}
