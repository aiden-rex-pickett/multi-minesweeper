//! This struct represents a map of teamIds to connections, for the sake of tracking active connections relative to teamIds

const std = @import("std");
const Stream = std.Io.net.Stream;

const GameBoard = @import("game_board.zig");
const GAME_OPTIONS = @import("game_options.zig");
const TEAM_WIDTH = GameBoard.TEAM_WIDTH;

const Self = @This();

connectionMap: [GAME_OPTIONS.MAX_TEAMS]?Stream = @splat(null),
size: TEAM_WIDTH = 0,
mutex: std.Io.Mutex = .init,
above_min_teams: std.Io.Condition = .init,

/// Adds a connection to the map, returning null if there is no room and the teamId of the new connection if there is room
pub fn addConnection(self: *Self, conn: Stream, io: std.Io) ?TEAM_WIDTH {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    return for (0..self.connectionMap.len) |teamIdx| {
        if (self.connectionMap[teamIdx] == null) {
            self.connectionMap[teamIdx] = conn;
            self.size += 1;
            if (self.size >= GAME_OPTIONS.MIN_TEAMS) self.above_min_teams.signal(io);

            break @intCast(teamIdx + 1);
        }
    } else null;
}

/// Removes a connection from the map closing the socket, and does nothing if the mapping is not present
pub fn removeConnection(self: *Self, teamId: TEAM_WIDTH, io: std.Io) void {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    const teamIdx = teamId - 1;
    if (self.connectionMap[teamIdx] != null) {
        self.connectionMap[teamIdx].?.close(io);
        self.connectionMap[teamIdx] = null;
        self.size -= 1;
    }
}

/// Gets the number of connections in the map
pub fn connectionCount(self: *Self, io: std.Io) TEAM_WIDTH {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    return self.size;
}

/// Returns a bitset representing all the active connections
pub fn activeConnectionBitset(self: *Self, io: std.Io) std.bit_set.Static(self.connectionMap.len) {
    const snapshot = copy: {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);

        break :copy self.connectionMap;
    };

    var bitset = std.bit_set.Static(self.connectionMap.len).empty;

    var left = self.size;
    for (snapshot, 0..) |maybeConn, i| {
        if (maybeConn) |_| {
            bitset.set(i);
            left -= 1;
            if (left == 0) break;
        }
    }

    return bitset;
}

/// Blocks the calling thread until number of connections is >= the provided threshold
/// If the number of connections is already >= threshold, returns
pub fn waitUntilNumConnections(self: *Self, threshold: TEAM_WIDTH, io: std.Io) void {
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);

    while (self.size < threshold) {
        self.above_min_teams.waitUncancelable(io, &self.mutex);
    }
}

/// Broadcasts a single byte to all active connections serially
pub fn broadcastByte(self: *Self, data: u8, io: std.Io) void {
    var writeBuff: [1024]u8 = undefined;

    const snapshot = copy: {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);

        break :copy self.connectionMap;
    };

    var left = self.size;
    for (snapshot) |maybeConn| {
        const conn = maybeConn orelse continue;

        var writer = conn.writer(io, &writeBuff);
        _ = writeDiff: {
            writer.interface.writeByte(data) catch |err| break :writeDiff err;
            writer.interface.flush() catch |err| break :writeDiff err;
        } catch {
            conn.shutdown(io, .both) catch {};
            continue;
        };
        left -= 1;
        if (left == 0) break;
    }
}
