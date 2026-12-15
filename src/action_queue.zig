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
notEmpty: std.Io.Condition = .{},

// Queue and metadata for ring buffer
queue: []Action,
head: u32 = 0,
tail: u32 = 0,
count: u32 = 0,

/// Pushes a single action to the queue, signaling notEmpty condition
pub fn push(self: *Self, io: Io, action: Action) error{QueueFull}!void {
    _ = self;
    _ = io;
    _ = action;
}

/// Pops a single action from the queue, blocking until this is possible
pub fn popBlocking(self: *Self, io: Io) Action {
    _ = self;
    _ = io;
}

// TODO: Add tests for this bad boy
