//! Entrypoint for the client executable

const std = @import("std");
const net = std.Io.net;

const PacketTypes = @import("packet_types.zig");
const StderrDebugGameIo = @import("terminal_game_io.zig");
const GameIo = @import("game_io_interface.zig");

pub fn main(init: std.process.Init) !void {
    comptime GameIo.validateGameIo(StderrDebugGameIo);

    const ioImpl = init.io;

    const addr = try net.IpAddress.parseIp4("127.0.0.1", 8080);
    const conn = try addr.connect(ioImpl, .{ .mode = .stream });

    var readBuf: [4096]u8 = undefined;
    var writeBuf: [4096]u8 = undefined;

    var reader = conn.reader(ioImpl, &readBuf);
    var writer = conn.writer(ioImpl, &writeBuf);

    const syncPrefix: u8 = try reader.interface.takeByte();
    if (syncPrefix != PacketTypes.SyncPrefix) return error.BadProtocol;
    const sync: PacketTypes.Sync = try reader.interface.takeStruct(PacketTypes.Sync, .little);

    const start: u8 = try reader.interface.takeByte();
    _ = start;

    while (true) {
        var action = try StderrDebugGameIo.getUserInput(ioImpl, sync.width);
        action.teamId = sync.teamId;
        writer.interface.writeStruct(action, .little) catch {
            std.debug.print("DISCONNECTED\n", .{});
            return;
        };
        writer.interface.flush() catch {
            std.debug.print("DISCONNECTED: {}\n", .{writer.err.?});
            return;
        };
    }
}
