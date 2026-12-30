//! Entrypoint for the server executable

const std = @import("std");
const net = std.Io.net;
const print = std.debug.print;

const config = @import("config");

const ActionQueue = @import("action_queue.zig");
const ConnWorker = @import("conn_worker.zig");
const FlagBitset = @import("flag_bitset.zig");
const GameBoard = @import("game_board.zig");
const GameIo = @import("game_io_interface.zig");
const PacketType = @import("packet_types.zig");
const StderrDebugGameIo = @import("terminal_game_io.zig");

const BEGINNER_OPTS = .{ .width = 9, .height = 9, .numMines = 10 };
const INTERMEDIATE_OPTS = .{ .width = 16, .height = 16, .numMines = 40 };
const EXPERT_OPTS = .{ .width = 30, .height = 16, .numMines = 99 };
const CUSTOM_OPTS = .{ .width = 100, .height = 100, .numMines = 0 };

const BOARD_FILE_DATA = @embedFile("board_file");
const BOARD_FILE_METADATA = GameBoard.boardMetadataFromFormat(BOARD_FILE_DATA);
const comptimeInit = config.width != null and config.height != null and config.numMines != null;

const OPTIONS = if (config.boardFile) |_|
    .{ .width = BOARD_FILE_METADATA.width, .height = BOARD_FILE_METADATA.height, .numMines = undefined } // numMines determined by comptime format parser
else if (comptimeInit)
    .{ .width = config.width.?, .height = config.height.?, .numMines = config.numMines.? }
else
    INTERMEDIATE_OPTS; // Default Fallback

const MIN_TEAMS = 2;
const WAIT_AFTER_READY = 3;

// TODO:
//
// Implement the networking stuff next. The general architecture is as follows:
//   - main thread holds GameBoard, FlagBitset, ActionQueue, and whatever ServerContext is needed (tracking active connections for example)
//   - main spwans a game thread with access to the GameBoard, FlagBitset, and ActionQueue to do all the serial game loop stuff (wait on pop from ActionQueue, apply to board, broadcast)
//   - main listens for TCP connections and spawns per-client (at least right now) threads with pointers to ServerContext and ActionQueue, to push actions to the queue
//
// This means we need a thread-safe ActionQueue. This can be implemented with a Mutex and a Condition, which is a neat zig thing that allows a thread to sleep until a condition is true?
// I am not entirely sure how it works but that seems to be the way to go so I dont wait on the queue in a busy loop.
//
// We also a need a client method that is simliar, polls the network for packets, parses them, pushes them onto the shared ActionQueue
//
// GameBoard and FlagBitset should be good for now, and updating them in the future shouldn't be that bad.

pub fn main(init: std.process.Init) !void {
    comptime checkComptimeArgs();

    const ioImpl = init.io;
    const rngImpl: std.Random.IoSource = .{ .io = ioImpl };

    const boardSize = GameBoard.getBytesNeeded(OPTIONS.width, OPTIONS.height);

    // Heap allocate if size needed > page size
    const heapAllocate: bool = boardSize > std.heap.page_size_max;
    const heapBuff: []u8 align(64) = try std.heap.page_allocator.alloc(u8, if (heapAllocate) boardSize else 0);
    defer if (heapAllocate) std.heap.page_allocator.free(heapBuff);
    var stackBuff: [if (heapAllocate) 0 else boardSize]u8 align(64) = undefined;

    var alloc = std.heap.FixedBufferAllocator.init(if (heapAllocate) heapBuff else &stackBuff);
    const allocInterface = alloc.allocator();

    // Create game board from either provided .board file or given options
    var gameBoard = if (config.boardFile) |_|
        try GameBoard.comptimeFormatInit(allocInterface, BOARD_FILE_DATA)
    else
        try GameBoard.init(allocInterface, OPTIONS.width, OPTIONS.height, OPTIONS.numMines, rngImpl.interface());
    defer gameBoard.deinit();

    // Create action queue with stack-allocated buffer
    var queueBuf: [1024]PacketType.Client = undefined;
    var actionQueue = ActionQueue{ .queue = &queueBuf };

    const addr = try net.IpAddress.parseIp4("127.0.0.1", 8080);

    var server = try addr.listen(ioImpl, .{ .reuse_address = true });
    var serverWriteBuf: [32]u8 = undefined;
    defer server.deinit(ioImpl);

    var connectionMap: [GameBoard.MAX_TEAMS]?std.Io.net.Stream = @splat(null);

    var serverCtx = ServerContext{
        .connectionMap = &connectionMap,
        .size = @as(GameBoard.TEAM_WIDTH, 0),
        .mutex = std.Io.Mutex.init,
    };

    print("WAITING FOR AT LEAST {} PLAYERS\n", .{MIN_TEAMS});

    var started = std.atomic.Value(bool).init(false);
    while (true) {
        const conn = try server.accept(ioImpl);

        const connectionResult: struct { numConnections: u32, result: union(enum) {
            Good: GameBoard.TEAM_WIDTH,
            Started: GameBoard.TEAM_WIDTH,
            Full,
        } } = tryConnect: {
            serverCtx.mutex.lockUncancelable(ioImpl);
            defer serverCtx.mutex.unlock(ioImpl);

            const nextTeamId: GameBoard.TEAM_WIDTH = @intCast(for (1..GameBoard.MAX_TEAMS) |teamId| {
                if (serverCtx.connectionMap[teamId] == null) break teamId;
            } else {
                break :tryConnect .{ .numConnections = serverCtx.size, .result = .{ .Full = {} } };
            });

            serverCtx.connectionMap[nextTeamId] = conn;
            serverCtx.size += 1;

            if (started.load(.acquire)) {
                break :tryConnect .{ .numConnections = serverCtx.size, .result = .{ .Started = nextTeamId } };
            } else {
                break :tryConnect .{ .numConnections = serverCtx.size, .result = .{ .Good = nextTeamId } };
            }
        };

        print("RESULT: {any}\n", .{connectionResult});
        var writer = conn.writer(ioImpl, &serverWriteBuf);
        const nextTeamId = writeSync: {
            switch (connectionResult.result) {
                .Started, .Good => |nextTeamId| {
                    print("SENDING SYNC\n", .{});
                    writer.interface.writeByte(@backingInt(PacketType.Prefix.Sync)) catch |err| break :writeSync err;
                    writer.interface.writeStruct(PacketType.Sync{ .width = OPTIONS.width, .height = OPTIONS.height, .numMines = OPTIONS.numMines, .teamId = nextTeamId }, .little) catch |err| break :writeSync err;
                    if (connectionResult.result == .Started) {
                        writer.interface.writeByte(@backingInt(PacketType.Prefix.GameStarted)) catch |err| break :writeSync err;
                    }
                    writer.interface.flush() catch |err| break :writeSync err;
                    break :writeSync nextTeamId;
                },
                .Full => {
                    print("FULL\n", .{});
                    writer.interface.writeByte(@backingInt(PacketType.Prefix.GameFull)) catch |err| break :writeSync err;
                    writer.interface.flush() catch |err| break :writeSync err;
                    continue;
                },
            }
        } catch {
            conn.close(ioImpl);
            continue;
        };

        print("CONNECTED PLAYERS: {}\n", .{connectionResult.numConnections});
        if (connectionResult.numConnections >= MIN_TEAMS and !started.load(.acquire)) {
            print("ENOUGH PLAYERS JOINED, STARTING IN {}\n", .{WAIT_AFTER_READY});
            // TODO: Possibly double spawing? Investigate with debugger
            const gameThread = try std.Thread.spawn(.{}, startGame, .{ &gameBoard, &actionQueue, &serverCtx, &started, ioImpl });
            gameThread.setName(ioImpl, "Game") catch {};
            gameThread.detach();
        }

        const worker = try std.Thread.spawn(.{}, ConnWorker.pushActionLoop, .{ ioImpl, conn, &actionQueue, &serverCtx, nextTeamId });
        worker.setName(ioImpl, "Worker") catch {};
        worker.detach();
    }
}

/// Server context struct to hold thread-safe info about active connections
pub const ServerContext = struct {
    connectionMap: *[GameBoard.MAX_TEAMS]?std.Io.net.Stream,
    size: GameBoard.TEAM_WIDTH,
    mutex: std.Io.Mutex = .init,
};

/// Starts the game, waiting for WAIT_AFTER_READY seconds then sending start packets to all active connections, then runs game
fn startGame(gameBoard: *GameBoard, actionQueue: *ActionQueue, serverCtx: *ServerContext, started: *std.atomic.Value(bool), io: std.Io) anyerror!void {
    std.Io.sleep(io, .fromSeconds(WAIT_AFTER_READY), .awake) catch {};
    started.store(true, .release);
    const numConnections = blk: {
        serverCtx.mutex.lockUncancelable(io);
        defer serverCtx.mutex.unlock(io);

        break :blk serverCtx.size;
    };

    var flagArena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    var flagBitset = try FlagBitset.init(flagArena.allocator(), gameBoard.width * gameBoard.height, numConnections);
    defer flagBitset.deinit();

    try actionQueue.open(io);

    sendStart: {
        serverCtx.mutex.lockUncancelable(io);
        defer serverCtx.mutex.unlock(io);

        var writeBuf: [32]u8 = undefined;

        var connectionsLeft = numConnections;
        for (serverCtx.connectionMap) |connOptional| {
            const conn = connOptional orelse continue;

            var writer = conn.writer(io, &writeBuf);
            try writer.interface.writeByte(@backingInt(PacketType.Prefix.GameStart));
            try writer.interface.flush();

            connectionsLeft -= 1;
            if (connectionsLeft == 0) break :sendStart;
        }
    }

    print("STARTING GAME\n", .{});
    try runGame(.{ .board = gameBoard, .flags = &flagBitset }, actionQueue, io);
}

/// Game context struct to wrap canonical game board operations
const GameContext = struct {
    const Self = @This();

    board: *GameBoard,
    flags: *FlagBitset,

    pub inline fn revealCell(self: Self, team: GameBoard.TEAM_WIDTH, idx: u32) error{OutOfMemory}!GameBoard.RevealResult {
        return self.board.revealCellFromIndex(self.flags, team, idx);
    }

    pub inline fn toggleFlag(self: Self, team: GameBoard.TEAM_WIDTH, idx: u32) error{ InvalidTeamNumber, InvalidCell }!void {
        return self.flags.toggleFlag(team, idx);
    }
};

fn runGame(gameContext: GameContext, actionQueue: *ActionQueue, io: std.Io) anyerror!void {
    comptime GameIo.validateGameIo(StderrDebugGameIo); // DEBUG

    try actionQueue.open(io);
    var actionBuf: [256]PacketType.Client = undefined;

    gameLoop: while (true) {
        const numDrained = actionQueue.drainBlocking(io, &actionBuf) catch {
            print("QUEUE CLOSED\n", .{});
            io.sleep(.fromMilliseconds(250), .awake) catch {};
            continue;
        };
        for (actionBuf[0..numDrained]) |clientAction| {
            print("{any}\n", .{clientAction});
            if (clientAction.flag) {
                gameContext.toggleFlag(clientAction.teamId, clientAction.idx) catch |err| switch (err) {
                    error.InvalidTeamNumber => {
                        print("Invalid team number\n", .{});
                    },
                    error.InvalidCell => {
                        print("Invalid cell, idk how you clicked that parser wrong probably\n", .{});
                    },
                };
            } else if (gameContext.revealCell(clientAction.teamId, clientAction.idx)) |result| {
                switch (result) {
                    .Exploded => {
                        print("OH NO. CELL AT {}, {} WAS A MINE!\n", .{ clientAction.idx / gameContext.board.width, clientAction.idx % gameContext.board.width });
                        break :gameLoop;
                    },
                    .Win => {
                        print("YOU WIN!!!\n", .{});
                        break :gameLoop;
                    },
                    .Safe => {
                        print("Okay...\n", .{});
                    },
                    .Nop => {
                        print("That did nothing...\n", .{});
                    },
                    .Invalid => {
                        print("Click a valid cell please\n", .{});
                    },
                }
            } else |err| {
                print("MEMORY RAN OUT WHILE REVEALING CELLS, LIKELY DURING FLOOD FILL!!! {}", .{err});
                unreachable;
            }
            print("CELLS REMAIN: {}\n", .{gameContext.board.cellsLeft});
            try StderrDebugGameIo.renderBoard(gameContext.board, gameContext.flags); // DEBUG
        }
    }
}

/// This function validates at compile time that the provided compile time arguments are valid
inline fn checkComptimeArgs() void {
    if (!@inComptime()) @compileError("The checkComptimeArgs function can only be called in comptime");

    var check: comptime_int = 0;
    if (config.width != null) check += 1;
    if (config.height != null) check += 1;
    if (config.numMines != null) check += 1;

    if (check == 0) return;

    if (check > 0 and config.boardFile != null)
        @compileError("Comptime board initalization flags present while attempting to generate a board from a board file. -Dwidth, -Dheight, and -DnumMines are mutually exclusive with -DboardFile");

    if (check != 3)
        @compileError("Comptime board initalization attempted without providing all of the following arguments: -Dwidth, -Dheight, and -DnumMines arguments");

    if (config.width.? <= 0)
        @compileError("Comptime board initalization attempted with 0 width board, make sure -Dwidth is greater than 0");

    if (config.width.? > GameBoard.MAX_DIMENSION)
        @compileError("Comptime board initalization attempted with width larger than max dimension");

    if (config.height.? <= 0)
        @compileError("Comptime board initalization attempted with 0 height board, make sure -Dheight is greater than 0");

    if (config.height.? > GameBoard.MAX_DIMENSION)
        @compileError("Comptime board initalization attempted with height larger than max dimension");

    if (config.numMines.? > config.width.? * config.height.?)
        @compileError("Comptime board initalization arguments invalid, more mines than there are cells. Make sure -DnumMines <= -Dwidth * -Dheight");
}

/// Contrived headless performance for flood fill
fn perfTestFloodFill(alloc: std.mem.Allocator, rand: std.Random) !void {
    var gameBoard = try GameBoard.init(alloc, GameBoard.MAX_DIMENSION, GameBoard.MAX_DIMENSION, 0, rand);
    defer gameBoard.deinit();

    var flagBitset = try FlagBitset.init(alloc, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION, 1);
    defer flagBitset.deinit();

    if (try gameBoard.revealCell(&flagBitset, 1, 10, 0) == .Win) return else unreachable;
}

/// Contrived headless performance test for flag bitset
fn perfTestFlagging(alloc: std.mem.Allocator, rand: std.Random) !void {
    var flagBitset = try FlagBitset.init(alloc, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION, GameBoard.MAX_TEAMS);
    defer flagBitset.deinit();
    for (0..GameBoard.MAX_DIMENSION * 100) |_| {
        flagBitset.toggleFlag(rand.intRangeAtMost(usize, 0, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION), rand.intRangeAtMost(usize, 1, GameBoard.MAX_TEAMS)) catch unreachable;
    }
}

/// Contrived headless performance test for flag bitset
fn perfTestFlagged(alloc: std.mem.Allocator, rand: std.Random) !void {
    var flagBitset = try FlagBitset.init(alloc, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION, GameBoard.MAX_TEAMS);
    defer flagBitset.deinit();
    for (0..GameBoard.MAX_DIMENSION * 100) |_| {
        _ = flagBitset.flagged(rand.intRangeAtMost(usize, 0, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION), rand.intRangeAtMost(usize, 1, GameBoard.MAX_TEAMS)) catch unreachable;
    }
}

// TODO: Remove eventually
pub fn oldMain(init: std.process.Init) !void {
    comptime checkComptimeArgs();

    const ioImpl = init.io;
    const rngImpl: std.Random.IoSource = .{ .io = ioImpl };
    const numTeams = 4;

    // --- FIGURE OUT MEMORY NEEDED --- //
    const totalSize =
        FlagBitset.getBytesNeeded(OPTIONS.width * OPTIONS.height, numTeams) +
        GameBoard.getBytesNeeded(OPTIONS.width, OPTIONS.height);
    const bufferSize = totalSize + (totalSize % 8); // Rounded up to next 64-bit alignment

    print("BOARD: {}, FLAGS: {}, TOTAL: {}\n", .{ GameBoard.getBytesNeeded(OPTIONS.width, OPTIONS.height), FlagBitset.getBytesNeeded(OPTIONS.width * OPTIONS.height, numTeams), bufferSize });

    const heapAllocate: bool = bufferSize > std.heap.page_size_max; // Heap allocate if size needed > page size
    var stackBuff: [if (heapAllocate) 0 else bufferSize]u8 align(64) = undefined;
    const heapBuff: []u8 align(64) = try std.heap.page_allocator.alloc(u8, if (heapAllocate) bufferSize else 0);
    defer if (heapAllocate) std.heap.page_allocator.free(heapBuff);

    var allocImpl = std.heap.FixedBufferAllocator.init(if (heapAllocate) heapBuff else &stackBuff);
    const allocInterface = allocImpl.allocator();

    // --- CREATE GAME BOARD, FLAG BITSET MODEL, AND ACTION QUEUE --- //
    // Use debug alloc for comptime board parsing
    var debugAlloc = std.heap.DebugAllocator(.{}){};
    defer _ = debugAlloc.deinit();

    var gameBoard = if (config.boardFile) |_|
        // "board_file" is name of an anonymous import not a real file.
        // This allows files from anywhere on the system to be used see build.zig for why.
        try GameBoard.comptimeFormatInit(debugAlloc.allocator(), @embedFile("board_file"))
    else
        try GameBoard.init(allocInterface, OPTIONS.width, OPTIONS.height, OPTIONS.numMines, rngImpl.interface());
    defer gameBoard.deinit();

    var flagBitset = try FlagBitset.init(allocInterface, gameBoard.width * gameBoard.height, numTeams);
    defer flagBitset.deinit();

    var queueBuf: [1024]PacketType.Client = undefined;
    var actionQueue = ActionQueue{ .queue = &queueBuf };

    // --- RUN THE GAME --- //
    const addr = try net.IpAddress.parseIp4("127.0.0.1", 8080);

    var server = try addr.listen(ioImpl, .{ .reuse_address = true });
    var serverWriteBuf: [32]u8 = undefined;
    defer server.deinit(ioImpl);

    const gameThread = try std.Thread.spawn(.{}, runGame, .{ GameContext{ .board = &gameBoard, .flags = &flagBitset }, &actionQueue, ioImpl });
    try gameThread.setName(ioImpl, "Game Thread");
    gameThread.detach();

    var nextTeamId: GameBoard.TEAM_WIDTH = 1;
    while (true) : (nextTeamId += 1) {
        const conn = try server.accept(ioImpl);

        var writer = conn.writer(ioImpl, &serverWriteBuf);
        try writer.interface.writeStruct(PacketType.Sync{ .width = OPTIONS.width, .height = OPTIONS.height, .numMines = OPTIONS.numMines, .teamId = nextTeamId }, .little);
        try writer.interface.flush();

        const worker = try std.Thread.spawn(.{}, ConnWorker.pushActionLoop, .{ ioImpl, conn, &actionQueue, nextTeamId });
        try worker.setName(ioImpl, "Worker");
        worker.detach();
    }
}
