//! This struct represents a thread-safe queue for actions on the game board
const std = @import("std");
const Io = std.Io;

const GameBoard = @import("game_board.zig");

const Self = @This();

/// info struct about a player action taken
pub const Action = struct {
    row: i32,
    col: i32,
    team: GameBoard.TEAM_WIDTH,
    flag: bool,
};

// Mutex and condition to lock the queue and wake up the caller of popBlocking
// when the queue becomes nonempty
mutex: std.Io.Mutex = .init,
notEmpty: std.Io.Condition = .init,

// Queue and metadata for ring buffer
queue: []Action,
head: u32 = 0,
tail: u32 = 0,
count: u32 = 0,

/// Pushes a single action to the queue, signaling notEmpty condition
pub fn push(self: *Self, io: Io, action: Action) error{ Canceled, QueueFull }!void {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    if (self.count == self.queue.len) return error.QueueFull;
    self.queue[self.tail] = action;
    self.tail = if (self.tail < self.queue.len - 1) self.tail + 1 else 0;
    self.count += 1;

    self.notEmpty.signal(io);
}

/// Pops a single action from the queue, blocking until this is possible
pub fn popBlocking(self: *Self, io: Io) error{Canceled}!Action {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    while (self.count == 0) {
        try self.notEmpty.wait(io, &self.mutex);
    }

    const action: Action = self.queue[self.head];
    self.head = if (self.head < self.queue.len - 1) self.head + 1 else 0;
    self.count -= 1;
    return action;
}

// -------------------- TESTS -------------------- //

const gpa = std.heap.DebugAllocator(.{});
const testing = std.testing;

test "basic queue behavior" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 256) };
    defer interface.free(q.queue);
    try q.push(testing.io, .{ .row = 0, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 1, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 2, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 3, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 4, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 5, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 6, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 7, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 8, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 9, .col = 0, .flag = true, .team = 0 });

    try testing.expectEqual((try q.popBlocking(testing.io)).row, 0);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 1);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 2);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 3);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 4);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 5);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 6);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 7);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 8);
    try testing.expectEqual((try q.popBlocking(testing.io)).row, 9);
}

test "full queue" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 2) };
    defer interface.free(q.queue);

    try q.push(testing.io, .{ .row = 0, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 1, .col = 0, .flag = true, .team = 0 });
    try testing.expectError(error.QueueFull, q.push(testing.io, .{ .row = 2, .col = 0, .flag = true, .team = 0 }));
}

fn sleepAndAdd(q: *Self, io: Io, action: Action, secs: i64) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    q.push(io, action) catch return;
}

test "wait on empty queue works" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 2) };
    defer interface.free(q.queue);

    const t = try std.Thread.spawn(.{}, sleepAndAdd, .{ &q, testing.io, Action{ .row = 0, .col = 0, .flag = true, .team = 1000 }, 1 });
    const result = try q.popBlocking(testing.io);
    try testing.expectEqual(result.team, 1000);
    t.join();
}

test "multiple pop calls on full then empty works" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 5) };
    defer interface.free(q.queue);

    try q.push(testing.io, .{ .row = 0, .col = 0, .flag = true, .team = 0 });
    try q.push(testing.io, .{ .row = 0, .col = 0, .flag = true, .team = 1 });
    try q.push(testing.io, .{ .row = 0, .col = 0, .flag = true, .team = 2 });
    const t = try std.Thread.spawn(.{}, sleepAndAdd, .{ &q, testing.io, Action{ .row = 0, .col = 0, .flag = true, .team = 3 }, 1 });
    const result = try q.popBlocking(testing.io);
    try testing.expectEqual(result.team, 0);
    try testing.expectEqual(q.count, 2);
    t.join();
    try testing.expectEqual(q.count, 3);
}

test "slow production consumption in right order" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 5) };
    defer interface.free(q.queue);

    for (0..10) |i| {
        (try std.Thread.spawn(.{}, sleepAndAdd, .{ &q, testing.io, Action{ .row = 0, .col = 0, .flag = true, .team = @as(u10, @intCast(i)) }, 1 })).detach();
    }

    for (0..10) |i| {
        try testing.expectEqual((try q.popBlocking(testing.io)).team, @as(u10, @intCast(i)));
    }
}

test "ring buffer wraps head and tail cleanly" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 3) };
    defer interface.free(q.queue);

    var next_team: u10 = 0;
    for (0..10) |_| {
        for (0..2) |_| {
            try q.push(testing.io, .{ .row = 0, .col = 0, .flag = false, .team = next_team });
            next_team += 1;
        }
        const a = try q.popBlocking(testing.io);
        const b = try q.popBlocking(testing.io);
        try testing.expectEqual(a.team, next_team - 2);
        try testing.expectEqual(b.team, next_team - 1);
    }
    try testing.expectEqual(q.count, 0);
}

fn sleepThenAdd25(q: *Self, io: Io, secs: i64) void {
    std.Io.sleep(io, .fromSeconds(secs), .awake) catch return;
    for (0..25) |i| {
        q.push(io, .{ .col = 0, .row = 0, .flag = true, .team = @as(u10, @intCast(i)) }) catch return;
    }
}

test "many threads adding amount stays correct" {
    var alloc = gpa{};
    defer _ = alloc.deinit();
    const interface = alloc.allocator();

    var q = Self{ .queue = try interface.alloc(Action, 100) };
    defer interface.free(q.queue);

    for (0..4) |_| {
        (try std.Thread.spawn(.{}, sleepThenAdd25, .{ &q, testing.io, 3 })).detach();
    }

    for (0..100) |_| {
        const action = try q.popBlocking(testing.io);
        try testing.expect(action.team >= 0 and action.team <= 24);
    }
}
