const std = @import("std");
const Step = std.Build.Step;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const server_module = b.createModule(.{
        .root_source_file = b.path("src/server_main.zig"),
        .target = target,
        .optimize = optimize,
    });
    server_module.addOptions("config", comptimeBoardOptions(b, server_module));

    const client_module = b.createModule(.{
        .root_source_file = b.path("src/client_main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const server_exe = b.addExecutable(.{
        .name = "multi-minesweeper-server",
        .root_module = server_module,
    });
    server_exe.use_llvm = true; // TODO: Revert for release, only using for raddbg support

    const client_exe = b.addExecutable(.{
        .name = "multi-minesweeper-client",
        .root_module = client_module,
    });
    client_exe.use_llvm = true; // TODO: Revert for release, only using for raddbg support

    const serverArtifact = b.addInstallArtifact(server_exe, .{});
    const serverBuildArg = b.step("server", "build the server executable");
    serverBuildArg.dependOn(&serverArtifact.step);

    const clientArtifact = b.addInstallArtifact(client_exe, .{});
    const clientBuildArg = b.step("client", "build the client executable");
    clientBuildArg.dependOn(&clientArtifact.step);

    b.getInstallStep().dependOn(&serverArtifact.step);
    b.getInstallStep().dependOn(&clientArtifact.step);

    const serverRunArtifact = b.addRunArtifact(server_exe);
    const serverRunStep = b.step("run:server", "build and run the server executable");
    serverRunStep.dependOn(&serverRunArtifact.step);

    const clientRunArtifact = b.addRunArtifact(client_exe);
    const clientRunStep = b.step("run:client", "build and run the client executable");
    clientRunStep.dependOn(&clientRunArtifact.step);
}

fn comptimeBoardOptions(b: *std.Build, source_module: *std.Build.Module) *Step.Options {
    const width = b.option(u32, "width", "Board width, for comptime argument boards");
    const height = b.option(u32, "height", "Board heigh, for comptime argument boardst");
    const numMines = b.option(u32, "numMines", "Number of mines, for comptime argument boardss");
    const boardFile = b.option([]const u8, "boardFile", "File to build the minesweeper board from");

    const options = b.addOptions();

    options.addOption(?u32, "width", width);
    options.addOption(?u32, "height", height);
    options.addOption(?u32, "numMines", numMines);
    options.addOption(?[]const u8, "boardFile", boardFile);

    // Anonymous import for board file so that passed file can live anywhere on the system
    if (boardFile) |path| {
        const fileLazyPath: std.Build.LazyPath = .{ .cwd_relative = path };
        source_module.addAnonymousImport("board_file", .{ .root_source_file = fileLazyPath });
    }

    return options;
}
