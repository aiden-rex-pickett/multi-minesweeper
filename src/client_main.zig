//! Entrypoint for the client executable

const std = @import("std");
const net = std.Io.net;

const PacketTypes = @import("packet_types.zig");

pub fn main(init: std.process.Init) !void {
    const ioImpl = init.io;

    const addr = try net.IpAddress.parseIp4("127.0.0.1", 8080);
    const conn = try addr.connect(ioImpl, .{ .mode = .stream });

    var writeBuf: [4096]u8 = undefined;

    var writer = conn.writer(ioImpl, &writeBuf);

    try writer.interface.writeStruct(PacketTypes.Client{ .flag = true, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.writeStruct(PacketTypes.Client{ .flag = false, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.writeStruct(PacketTypes.Client{ .flag = false, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.writeStruct(PacketTypes.Client{ .flag = false, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.writeStruct(PacketTypes.Client{ .flag = true, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.writeStruct(PacketTypes.Client{ .flag = false, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.writeStruct(PacketTypes.Client{ .flag = false, .idx = 0, .teamId = 1 }, .little);
    try writer.interface.flush();
    while (true) {}
}
