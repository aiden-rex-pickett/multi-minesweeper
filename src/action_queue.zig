//! This struct represents a thread-safe queue for actions on the game board
const std = @import("std");
const Io = std.Io;
const testing = std.testing;

const GameBoard = @import("game_board.zig");
const Action = @import("packet_types.zig").Client;

const Self = @This();

// Mutex and condition to lock the queue and wake up the caller of popBlocking
// when the queue becomes nonempty
mutex: std.Io.Mutex = .init,
notEmpty: std.Io.Condition = .init,
closed: bool = false,

// Queue and metadata for ring buffer
queue: []Action,
head: u32 = 0,
tail: u32 = 0,
count: u32 = 0,

/// Pushes a single action to the queue, signaling notEmpty condition
pub fn push(self: *Self, io: Io, action: Action) error{ Canceled, QueueFull, QueueClosed }!void {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    if (self.closed) return error.QueueClosed;

    if (self.count == self.queue.len) return error.QueueFull;
    self.queue[self.tail] = action;
    self.tail = if (self.tail < self.queue.len - 1) self.tail + 1 else 0;
    self.count += 1;

    self.notEmpty.signal(io);
}

/// Pops a single action from the queue, blocking until this is possible
pub fn popBlocking(self: *Self, io: Io) error{ Canceled, QueueClosed }!Action {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    while (self.count == 0 and !self.closed) {
        try self.notEmpty.wait(io, &self.mutex);
    }

    if (self.count == 0 and self.closed) return error.QueueClosed; // close offically once we drain the queue

    const action = self.queue[self.head];
    self.head = if (self.head < self.queue.len - 1) self.head + 1 else 0;
    self.count -= 1;
    return action;
}

/// Drains as many items as can fit in the provided out buffer from the queue, returing how many were drained
pub fn drainBlocking(self: *Self, io: Io, out: []Action) error{ Canceled, QueueClosed }!usize {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    while (self.count == 0 and !self.closed) {
        try self.notEmpty.wait(io, &self.mutex);
    }

    if (self.count == 0 and self.closed) return error.QueueClosed; // close offically once we drain the queue

    const n = @min(self.count, out.len);
    const firstChunk = @min(n, self.queue.len - self.head);
    @memcpy(out[0..firstChunk], self.queue[self.head .. self.head + firstChunk]);

    if (n > firstChunk) {
        const secondChunk = n - firstChunk;
        @memcpy(out[firstChunk..n], self.queue[0..secondChunk]);
    }

    self.head = (self.head + n) % @as(u32, @intCast(self.queue.len));
    self.count -= n;
    return n;
}

/// Close the queue, informing waiters on popBlocking that nothing more will be coming through
pub fn close(self: *Self, io: Io) error{Canceled}!void {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    self.closed = true;
    self.notEmpty.broadcast(io);
}

// -------------------- TESTS -------------------- //

const gpa = std.heap.DebugAllocator(.{});
test "action_queue basic queue behavior" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 256) };
    defer interface.free(q.queue);
    try q.push(testing.io, .{ .idx = 0 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 1 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 2 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 3 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 4 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 5 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 6 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 7 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 8 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 9 + 0, .flag = true, .teamId = 0 });

    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 0);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 1);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 2);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 3);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 4);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 5);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 6);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 7);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 8);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 9);
}

test "action_queue full queue" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 2) };
    defer interface.free(q.queue);

    try q.push(testing.io, .{ .idx = 0 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 1 + 0, .flag = true, .teamId = 0 });
    try testing.expectError(error.QueueFull, q.push(testing.io, .{ .idx = 2 + 0, .flag = true, .teamId = 0 }));
}

fn sleepAndAdd(q: *Self, io: Io, action: Action, secs: i64) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    q.push(io, action) catch return;
}

test "action_queue wait on empty queue works" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 2) };
    defer interface.free(q.queue);

    const t = try std.Thread.spawn(.{}, sleepAndAdd, .{ &q, testing.io, Action{ .idx = 0 + 0, .flag = true, .teamId = 1000 }, 1 });
    const result = try q.popBlocking(testing.io);
    try testing.expectEqual(result.teamId, 1000);
    t.join();
}

test "action_queue multiple pop calls on full then empty works" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 5) };
    defer interface.free(q.queue);

    try q.push(testing.io, .{ .idx = 0 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 0 + 0, .flag = true, .teamId = 1 });
    try q.push(testing.io, .{ .idx = 0 + 0, .flag = true, .teamId = 2 });
    const t = try std.Thread.spawn(.{}, sleepAndAdd, .{ &q, testing.io, Action{ .idx = 0 + 0, .flag = true, .teamId = 3 }, 1 });
    const result = try q.popBlocking(testing.io);
    try testing.expectEqual(result.teamId, 0);
    try testing.expectEqual(q.count, 2);
    t.join();
    try testing.expectEqual(q.count, 3);
}

fn addActionEveryNMs(q: *Self, io: Io, miliSecs: i64) void {
    for (0..10) |i| {
        std.Io.sleep(io, .fromMilliseconds(miliSecs), .awake) catch return;
        q.push(io, .{ .idx = 0, .flag = false, .teamId = @as(u10, @intCast(i)) }) catch return;
    }
}

test "action_queue slow production consumption in right order" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 5) };
    defer interface.free(q.queue);

    (try std.Thread.spawn(.{}, addActionEveryNMs, .{ &q, testing.io, 50 })).detach();

    for (0..10) |i| {
        try std.Io.sleep(testing.io, .fromMilliseconds(60), .awake);
        try testing.expectEqual((try q.popBlocking(testing.io)).teamId, @as(u10, @intCast(i)));
    }
}

test "action_queue ring buffer wraps head and tail cleanly" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 3) };
    defer interface.free(q.queue);

    var next_teamId: u10 = 0;
    for (0..10) |_| {
        for (0..2) |_| {
            try q.push(testing.io, .{ .idx = 0 + 0, .flag = false, .teamId = next_teamId });
            next_teamId += 1;
        }
        const a = try q.popBlocking(testing.io);
        const b = try q.popBlocking(testing.io);
        try testing.expectEqual(a.teamId, next_teamId - 2);
        try testing.expectEqual(b.teamId, next_teamId - 1);
    }
    try testing.expectEqual(q.count, 0);
}

fn sleepThenAdd25(q: *Self, io: Io, secs: i64) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    for (0..25) |i| {
        q.push(io, .{ .idx = 0, .flag = true, .teamId = @as(u10, @intCast(i)) }) catch return;
    }
}

test "action_queue many threads adding amount stays correct" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 100) };
    defer interface.free(q.queue);

    for (0..4) |_| {
        (try std.Thread.spawn(.{}, sleepThenAdd25, .{ &q, testing.io, 1 })).detach();
    }

    var seen: [25]u16 = @splat(0);
    for (0..100) |_| {
        const action = try q.popBlocking(testing.io);
        seen[action.teamId] += 1;
    }

    for (seen) |val| {
        try testing.expectEqual(val, 4);
    }
}

fn sleepThenCloseQueue(q: *Self, io: Io, secs: i64) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    q.close(io) catch return;
}

test "action_queue close queue waiters exit" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 100) };
    defer interface.free(q.queue);

    (try std.Thread.spawn(.{}, sleepThenCloseQueue, .{ &q, testing.io, 1 })).detach();

    try testing.expectError(error.QueueClosed, q.popBlocking(testing.io));
}

fn sleepThenExpectQueueClosedError(q: *Self, io: Io, secs: i64, result: *bool) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    result.* = q.push(io, .{ .idx = 0, .flag = false, .teamId = 0 }) == error.QueueClosed;
}

test "action_queue multiple push after close get queue closed error" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 100) };
    defer interface.free(q.queue);

    var results: [10]bool = @splat(false);
    var threads: [10]std.Thread = undefined;

    for (0..10) |i| {
        threads[i] = try std.Thread.spawn(.{}, sleepThenExpectQueueClosedError, .{ &q, testing.io, 1, &results[i] });
    }
    try q.close(testing.io);

    for (threads) |thread| {
        thread.join();
    }

    for (results) |result| {
        try testing.expect(result);
    }
}

test "action_queue pop blocking first drains on closed queue then closes" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 100) };
    defer interface.free(q.queue);

    try q.push(testing.io, .{ .idx = 0 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 1 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 2 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 3 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 4 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 5 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 6 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 7 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 8 + 0, .flag = true, .teamId = 0 });
    try q.push(testing.io, .{ .idx = 9 + 0, .flag = true, .teamId = 0 });

    try q.close(testing.io);

    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 0);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 1);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 2);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 3);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 4);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 5);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 6);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 7);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 8);
    try testing.expectEqual((try q.popBlocking(testing.io)).idx, 9);

    try testing.expectError(error.QueueClosed, q.popBlocking(testing.io));
}

fn sleepThenExpectQueueClosedErrorPopBlocking(q: *Self, io: Io, secs: i64, result: *bool) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    result.* = q.popBlocking(io) == error.QueueClosed;
}

test "action_queue multiple pop blocking all get queue closed on closing" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 100) };
    defer interface.free(q.queue);

    var results: [10]bool = @splat(false);
    var threads: [10]std.Thread = undefined;
    for (0..10) |i| {
        threads[i] = try std.Thread.spawn(.{}, sleepThenExpectQueueClosedErrorPopBlocking, .{ &q, testing.io, 1, &results[i] });
    }

    try q.close(testing.io);

    for (threads) |thread| {
        thread.join();
    }

    for (results) |result| {
        try testing.expect(result);
    }
}
