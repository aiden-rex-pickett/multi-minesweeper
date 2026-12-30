//! This struct holds methods that connection handler threads will use to handle incoming user input over the network

const std = @import("std");

const ActionQueue = @import("action_queue.zig");
const PacketType = @import("packet_types.zig");
const TEAM_WIDTH = @import("game_board.zig").TEAM_WIDTH;
const ConnectionMap = @import("connection_map.zig");

pub fn pushActionLoop(io: std.Io, conn: std.Io.net.Stream, actionQueue: *ActionQueue, connMap: *ConnectionMap, teamId: TEAM_WIDTH) !void {
    var readBuf: [1024]u8 = undefined;
    var reader = conn.reader(io, &readBuf);

    while (reader.interface.takeStruct(PacketType.Client, .little)) |action| {
        std.debug.print("ACTION: {any}\n", .{action});
        if (action.teamId != teamId or action.pad != 0) continue;

        // Pad set to 0 -> .click actionType as Action
        actionQueue.push(io, @as(ActionQueue.Action, @bitCast(action))) catch |err| switch (err) {
            error.QueueClosed => std.debug.print("CLOSED\n", .{}),
            error.QueueFull => std.debug.print("FULL\n", .{}),
            else => {},
        };
    } else |_| {
        connMap.removeConnection(teamId, io);
        pushUntilSucceed(io, .{ .flag = false, .idx = 0, .teamId = teamId, .actionType = .leave }, actionQueue);
        return error.Disconnected;
    }
}

/// Busy loop that keeps pushing until success, ONLY USE ON DISCONNECT
fn pushUntilSucceed(io: std.Io, action: ActionQueue.Action, actionQueue: *ActionQueue) void {
    while (true) {
        actionQueue.push(io, action) catch continue;
        break;
    }
}
