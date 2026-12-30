//! This struct represents a map of teamIds to connections, for the sake of tracking active connections relative to teamIds

const std = @import("std");
const Stream = std.Io.net.Stream;

const GameBoard = @import("game_board.zig");
const TEAM_WIDTH = GameBoard.TEAM_WIDTH;
const MAX_TEAMS = GameBoard.MAX_TEAMS;

const Self = @This();

connectionMap: [GameBoard.MAX_TEAMS]?Stream = @splat(null),
size: TEAM_WIDTH = 0,
mutex: std.Io.Mutex = .init,

/// Adds a connection to the map, overwriting the existing one if there
pub fn addConnection(self: *Self, teamId: TEAM_WIDTH, conn: Stream, io: std.Io) void {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    self.connectionMap[teamId] = conn;
    self.size += 1;
}

/// Removes a connection from the map, and does nothing if the mapping is not present
pub fn removeConnection(self: *Self, teamId: TEAM_WIDTH, io: std.Io) !void {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    if (self.connectionMap[teamId] != null) {
        self.connectionMap[teamId] = null;
        self.size -= 1;
    }
}

/// Checks if a provided teamId is valid
pub fn checkValid(self: *Self, teamId: TEAM_WIDTH, io: std.Io) bool {
    try self.mutex.lock(io);
    defer self.mutex.unlock(io);

    return self.connectionMap[teamId] != null;
}

/// Gets the next open team id in the connection map, returning null if none exists (Maximum number of connections)
pub fn getNextTeamId(self: *Self, io: std.Io) TEAM_WIDTH {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    return for (1..GameBoard.MAX_TEAMS) |teamId| {
        if (self.connectionMap[teamId] == null) break teamId;
    } else {
        null;
    };
}

/// Gets the number of connections in the map
pub fn getConnectionCount(self: *Self, io: std.Io) TEAM_WIDTH {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    return self.size;
}
