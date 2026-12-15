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

// TODO: Add tests for this bad boy
// -------------------- TESTS -------------------- //

const gpa = std.heap.DebugAllocator(.{});
const testing = std.testing;

test "hey" {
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
