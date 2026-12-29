//! This struct holds methods that connection handler threads will use to handle incoming user input over the network

const std = @import("std");

const ActionQueue = @import("action_queue.zig");
const PacketType = @import("packet_types.zig");
const TEAM_WIDTH = @import("game_board.zig").TEAM_WIDTH;
const ServerContext = @import("server_main.zig").ServerContext;

pub fn pushActionLoop(io: std.Io, actionQueue: *ActionQueue, serverCtx: *ServerContext, teamId: TEAM_WIDTH) !void {
    const conn = getConn: {
        serverCtx.mutex.lockUncancelable(io);
        defer serverCtx.mutex.unlock(io);

        break :getConn serverCtx.connectionMap[teamId] orelse return disconnect(serverCtx, teamId, io);
    };

    var readBuf: [1028]u8 = undefined;
    var reader = conn.reader(io, &readBuf);

    while (reader.interface.takeStruct(PacketType.Client, .little)) |action| {
        if (action.teamId != teamId or action.pad != 0) continue; // TODO: Kick after a certain number of bad packets?

        actionQueue.push(io, action) catch |err| switch (err) {
            error.QueueClosed => std.debug.print("CLOSED\n", .{}),
            error.QueueFull => std.debug.print("FULL\n", .{}),
            else => {},
        };
    } else |err| switch (err) {
        error.EndOfStream => return disconnect(serverCtx, teamId, io),
        else => return err,
    }
}

/// Disconnect the player from the server, and update the server context accordingly
fn disconnect(serverCtx: *ServerContext, teamId: TEAM_WIDTH, io: std.Io) error{Disconnected} {
    serverCtx.mutex.lockUncancelable(io);
    defer serverCtx.mutex.unlock(io);

    serverCtx.connectionMap[teamId] = null;
    serverCtx.size -= 1;

    return error.Disconnected;
}
