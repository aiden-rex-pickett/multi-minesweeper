//! This struct holds methods that connection handler threads will use to handle incoming user input over the network

const std = @import("std");

const ActionQueue = @import("action_queue.zig");
const PacketType = @import("packet_types.zig");
const teamWidth = @import("game_board.zig").TEAM_WIDTH;

pub fn pushActionLoop(io: std.Io, conn: std.Io.net.Stream, actionQueue: *ActionQueue, teamId: teamWidth, connId: u64) !void {
    _ = teamId; // autofix
    _ = connId; // autofix
    var readBuf: [1028]u8 = undefined;
    var reader = conn.reader(io, &readBuf);

    while (reader.interface.takeStruct(PacketType.Client, .little)) |action| {
        // if (action.teamId != teamId or action.pad != 0) return error.BadClientPacket;

        const a = action.teamId;
        _ = a;

        actionQueue.push(io, action) catch |err| switch (err) {
            error.QueueClosed => return,
            else => {},
        };
    } else |err| switch (err) {
        error.EndOfStream => return err,
        error.ReadFailed => return err,
    }
}
