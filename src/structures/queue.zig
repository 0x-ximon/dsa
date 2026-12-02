const std = @import("std");
const mem = std.mem;
const testing = std.testing;

/// `sized`: fixed inline array, never allocates.
/// `dynamic`: heap buffer that grows and shrinks.
const Variant = enum { sized, dynamic };

/// A FIFO queue of `T`. `N` is the capacity for `.sized`, or the initial
/// capacity for `.dynamic` (`0` means `4`).
///
/// `deinit` frees only the Dynamic buffer; the caller owns the queue itself.
pub fn Queue(comptime T: type, comptime N: usize, comptime V: Variant) type {
    return union(Variant) {
        const Self = @This();

        sized: Sized,
        dynamic: Dynamic,

        const Sized = struct { head: ?usize, tail: ?usize, data: [N]T };
        const Dynamic = struct { head: ?usize, tail: ?usize, data: []T };

        const Errors = error{
            /// `add` on a full Sized queue.
            Overflow,
            /// `pop` on an empty queue.
            Underflow,
            /// Dynamic needed to allocate but `allocator` was `null`.
            MissingAllocator,
        };

        /// Creates an empty queue. `default` fills the Sized array and is
        /// ignored for Dynamic, which allocates on the first `add`.
        pub fn init(default: T) Self {
            return switch (V) {
                .sized => .{ .sized = .{ .head = null, .tail = null, .data = @splat(default) } },
                .dynamic => .{ .dynamic = .{ .head = null, .tail = null, .data = &.{} } },
            };
        }

        /// Frees the Dynamic buffer. No-op for Sized or empty queues.
        pub fn deinit(self: *Self, allocator: mem.Allocator) void {
            if (self.* == .dynamic and (self.dynamic.head != null and self.dynamic.tail != null))
                allocator.free(self.dynamic.data);
        }

        /// Pushes `value`. Sized ignores `allocator` and returns `Overflow`
        /// when full. Dynamic doubles its capacity when full.
        pub fn add(self: *Self, allocator: ?mem.Allocator, value: T) !void {
            switch (self.*) {
                .sized => |*queue| {
                    if (self.full()) return Errors.Overflow;
                    if (self.empty()) {
                        queue.data[0] = value;
                        queue.head = 0;
                        queue.tail = 0;
                        return;
                    }

                    const tail = queue.tail orelse unreachable;
                    const cursor = (tail + 1) % queue.data.len;
                    queue.data[cursor] = value;
                    queue.tail.? += 1;
                },

                .dynamic => |*queue| {
                    if (self.empty()) {
                        if (allocator == null) return Errors.MissingAllocator;
                        const data = try allocator.?.alloc(T, if (N == 0) 4 else N);
                        allocator.?.free(queue.data);

                        data[0] = value;
                        queue.head = 0;
                        queue.tail = 0;
                        queue.data = data;
                        return;
                    }

                    if (self.full()) {
                        if (allocator == null) return Errors.MissingAllocator;
                        const n = self.len();
                        const data = try allocator.?.alloc(T, n * 2);

                        for (0..n) |i| {
                            const cursor = (queue.head orelse unreachable) + i;
                            data[i] = queue.data[cursor % queue.data.len];
                        }

                        allocator.?.free(queue.data);
                        queue.data = data;
                        queue.head = 0;
                        queue.tail = n - 1;
                    }

                    const tail = queue.tail orelse unreachable;
                    const cursor = (tail + 1) % queue.data.len;
                    queue.data[cursor] = value;
                    queue.tail.? += 1;
                },
            }
        }

        /// Removes and returns the first item, or `Underflow` if empty.
        /// Dynamic halves its capacity when under 25% full, which needs
        /// a non-null `allocator`.
        pub fn pop(self: *Self, allocator: ?mem.Allocator) !T {
            var result: ?T = null;

            switch (self.*) {
                .sized => |*queue| {
                    if (self.empty()) return Errors.Underflow;
                    const head = queue.head orelse unreachable;
                    const tail = queue.tail orelse unreachable;
                    const cursor = head % queue.data.len;

                    result = queue.data[cursor];
                    switch (head == tail) {
                        true => {
                            queue.head = null;
                            queue.tail = null;
                        },
                        false => {
                            queue.head.? += 1;
                        },
                    }
                },

                .dynamic => |*queue| {
                    if (self.empty()) return Errors.Underflow;
                    const head = queue.head orelse unreachable;
                    const tail = queue.tail orelse unreachable;
                    const cursor = head % queue.data.len;

                    result = queue.data[cursor];
                    switch (head == tail) {
                        true => {
                            if (allocator == null) return Errors.MissingAllocator;
                            allocator.?.free(queue.data);
                            queue.head = null;
                            queue.tail = null;
                            queue.data = &.{};
                        },
                        false => {
                            if (self.len() < @divTrunc(queue.data.len, 4)) {
                                if (allocator == null) return Errors.MissingAllocator;
                                const n = @divTrunc(queue.data.len, 2);
                                const data = try allocator.?.alloc(T, n);
                                const count = self.len();

                                for (0..count) |i| {
                                    const c = (queue.head orelse unreachable) + i;
                                    data[i] = queue.data[c % queue.data.len];
                                }

                                allocator.?.free(queue.data);
                                queue.data = data;
                                queue.head = 0;
                                queue.tail = count - 1;
                            }

                            queue.head.? += 1;
                        },
                    }
                },
            }

            return result orelse unreachable;
        }

        /// Returns the first item without removing it, or `null` if empty.
        pub fn front(self: *Self) ?T {
            switch (self.*) {
                .sized => {
                    const head = self.sized.head orelse return null;
                    return self.sized.data[head % self.sized.data.len];
                },
                .dynamic => {
                    const head = self.dynamic.head orelse return null;
                    return self.dynamic.data[head % self.dynamic.data.len];
                },
            }
        }

        /// Returns the first item without removing it, or `null` if empty.
        pub fn back(self: *Self) ?T {
            switch (self.*) {
                .sized => {
                    const tail = self.sized.tail orelse return null;
                    return self.sized.data[tail % self.sized.data.len];
                },
                .dynamic => {
                    const tail = self.dynamic.tail orelse return null;
                    return self.dynamic.data[tail % self.dynamic.data.len];
                },
            }
        }

        /// Returns the height of the queue
        pub fn len(self: *Self) usize {
            switch (self.*) {
                .sized => {
                    const head = self.sized.head orelse return 0;
                    const tail = self.sized.tail orelse return 0;
                    return (tail - head) + 1;
                },
                .dynamic => {
                    const head = self.dynamic.head orelse return 0;
                    const tail = self.dynamic.tail orelse return 0;
                    return (tail - head) + 1;
                },
            }
        }

        /// Returns the capacity of the queue
        pub fn cap(self: *Self) usize {
            switch (self.*) {
                .sized => return self.sized.data.len,
                .dynamic => return self.dynamic.data.len,
            }
        }

        /// Checks if the queue is empty
        pub fn empty(self: *Self) bool {
            return self.len() == 0;
        }

        /// Checks if the queue is full
        pub fn full(self: *Self) bool {
            switch (self.*) {
                .sized => return self.len() == self.sized.data.len,
                .dynamic => return self.len() == self.dynamic.data.len,
            }
        }
    };
}

const Context = struct {
    const Self = @This();

    const N = 16;
    const T = u8;
    const S = Queue(T, N, .sized);
    const D = Queue(T, N, .dynamic);
    const E = S.Errors;
};

fn testSizedQueue(_: Context, smith: *testing.Smith) !void {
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
            const head = queue.sized.head orelse 0;
            actual[j] = queue.sized.data[(head + k) % queue.sized.data.len];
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
        const head = queue.dynamic.head orelse 0;
        actual[j] = queue.dynamic.data[(head + k) % queue.dynamic.data.len];
        j += 1;
    }

    try testing.expectEqualSlices(Context.T, expected, actual);
}

test "Queue: Sized Fuzz" {
    try testing.fuzz(Context{}, testSizedQueue, .{});
}

test "Queue: Dynamic Fuzz" {
    try testing.fuzz(Context{}, testDynamicQueue, .{});
}
