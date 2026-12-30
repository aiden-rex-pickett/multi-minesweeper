//! This struct holds methods that connection handler threads will use to handle incoming user input over the network

const std = @import("std");

const ActionQueue = @import("action_queue.zig");
const PacketType = @import("packet_types.zig");
const TEAM_WIDTH = @import("game_board.zig").TEAM_WIDTH;
const ConnectionMap = @import("connection_map.zig");

pub fn pushActionLoop(io: std.Io, conn: std.Io.net.Stream, actionQueue: *ActionQueue, connMap: *ConnectionMap, teamId: TEAM_WIDTH) !void {
    var readBuf: [1024]u8 = undefined;
    var reader = conn.reader(io, &readBuf);

    const valid = connMap.checkValid(teamId, io); // TODO: Change? This should maybe be checked on other end of queue
    while (reader.interface.takeStruct(PacketType.Client, .little)) |action| {
        std.debug.print("ACTION: {any}\n", .{action});
        if (action.teamId != teamId or action.pad != 0 or !valid) continue;

        actionQueue.push(io, action) catch |err| switch (err) {
            error.QueueClosed => std.debug.print("CLOSED\n", .{}),
            error.QueueFull => std.debug.print("FULL\n", .{}),
            else => {},
        };
    } else |_| {
        connMap.removeConnection(teamId, io);
        return error.Disconnected;
    }
}
