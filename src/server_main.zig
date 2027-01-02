//! Entrypoint for the server executable

const std = @import("std");
const net = std.Io.net;
const print = std.debug.print;

const ActionQueue = @import("action_queue.zig");
const ConnectionMap = @import("connection_map.zig");
const FlagBitset = @import("flag_bitset.zig");
const GAME_OPTIONS = @import("game_options.zig");
const GameBoard = @import("game_board.zig");
const GameIo = @import("game_io_interface.zig");
const PacketType = @import("packet_types.zig");
const StderrDebugGameIo = @import("terminal_game_io.zig");

pub fn main(init: std.process.Init) !void {
    comptime GAME_OPTIONS.validateGameOptions();

    const ioImpl = init.io;
    const rngImpl: std.Random.IoSource = .{ .io = ioImpl };

    const boardSize = comptime if (GAME_OPTIONS.BOARD_FILE) |fileData| getSize: {
        const metadata = GameBoard.formatMetadata(fileData);
        break :getSize GameBoard.getBytesNeeded(metadata.width, metadata.height);
    } else GameBoard.getBytesNeeded(GAME_OPTIONS.BOARD_OPTIONS.width.value, GAME_OPTIONS.BOARD_OPTIONS.height.value);

    // Heap allocate if size needed > page size, and always allocate to next multiple of 64 and aligned to cache line
    const heapAllocate: bool = boardSize > std.heap.page_size_max;
    const heapBuff: []u8 align(64) = try std.heap.page_allocator.alloc(u8, if (heapAllocate) boardSize + boardSize % 8 else 0);
    defer if (heapAllocate) std.heap.page_allocator.free(heapBuff);
    var stackBuff: [if (heapAllocate) 0 else boardSize + boardSize % 8]u8 align(64) = undefined;

    var alloc = std.heap.FixedBufferAllocator.init(if (heapAllocate) heapBuff else &stackBuff);
    defer alloc.reset();
    const allocInterface = alloc.allocator();

    // Create game board from either provided .board file or given options.
    var numMines = GAME_OPTIONS.BOARD_OPTIONS.numMines.value; // Number of mines may change if using .board file for initaliztion
    var gameBoard = if (GAME_OPTIONS.BOARD_FILE) |fileData| makeBoard: {
        // 'board_file' is an anonymous import referencing whatever board file was passed, see build.zig for why
        const res = try GameBoard.initFromFormat(allocInterface, fileData);
        numMines = res.numMines;
        break :makeBoard res.board;
    } else try GameBoard.init(allocInterface, GAME_OPTIONS.BOARD_OPTIONS.width.value, GAME_OPTIONS.BOARD_OPTIONS.height.value, GAME_OPTIONS.BOARD_OPTIONS.numMines.value, rngImpl.interface());

    // Create action queue with stack-allocated buffer
    var queueBuf: [GAME_OPTIONS.MAX_TEAMS]ActionQueue.Action = undefined;
    var actionQueue = ActionQueue{ .queue = &queueBuf };

    try serverLoop(&gameBoard, &actionQueue, numMines, ioImpl);
}

/// The main server loop, accepting clients and handling them
fn serverLoop(gameBoard: *GameBoard, actionQueue: *ActionQueue, numMines: u32, io: std.Io) !void {
    const addr = net.IpAddress.parseIp4("127.0.0.1", 8080) catch unreachable;
    var server = try addr.listen(io, .{ .reuse_address = true });
    var serverWriteBuf: [32]u8 = undefined;
    errdefer server.deinit(io);
    var connMap = ConnectionMap{};

    var started = std.atomic.Value(bool).init(false);
    const gameThread = try std.Thread.spawn(.{}, gameLoop, .{ gameBoard, actionQueue, &connMap, &started, io });
    gameThread.setName(io, "Game") catch {};
    gameThread.detach();

    while (true) {
        const AcceptError = std.Io.net.Server.AcceptError;
        const conn = server.accept(io) catch |err| switch (err) {
            AcceptError.Canceled, AcceptError.ConnectionAborted => continue, // Try again
            AcceptError.SocketNotListening, AcceptError.WouldBlock => unreachable, // Should be impossible
            else => return err, // Else some terrible network error we can't handle
        };
        var writer = conn.writer(io, &serverWriteBuf);

        const teamId = connMap.addConnection(conn, io) orelse {
            print("FULL\n", .{});
            writer.interface.writeByte(@backingInt(PacketType.Prefix.GameFull)) catch {};
            writer.interface.flush() catch {};
            conn.close(io);
            continue;
        };

        _ = writeSync: {
            print("WRITING SYNC\n", .{});

            writer.interface.writeByte(@backingInt(PacketType.Prefix.Sync)) catch |err| break :writeSync err;
            writer.interface.writeStruct(PacketType.Sync{
                .width = gameBoard.width,
                .height = gameBoard.height,
                .numMines = numMines,
                .teamId = teamId,
            }, .little) catch |err| break :writeSync err;

            if (started.load(.acquire)) {
                writer.interface.writeByte(@backingInt(PacketType.Prefix.GameStarted)) catch |err| break :writeSync err;
            }

            writer.interface.flush() catch |err| break :writeSync err;
        } catch {
            conn.close(io);
            continue;
        };

        if (!started.load(.acquire)) {
            // Okay to use only if action queue size = MAX_TEAMS
            print("JOINING\n: {}", .{teamId});
            actionQueue.forcePushNoSignal(io, .{ .flag = false, .idx = 0, .teamId = teamId, .actionType = .join });
        }

        const worker = try std.Thread.spawn(.{}, pushActionLoop, .{ io, conn, actionQueue, &connMap, teamId });
        worker.setName(io, "Worker") catch {};
        worker.detach();
    }
}

/// Loops waiting for enough players to join, then runs the game
fn gameLoop(gameBoard: *GameBoard, actionQueue: *ActionQueue, connMap: *ConnectionMap, started: *std.atomic.Value(bool), io: std.Io) !void {
    var flagArena = std.heap.ArenaAllocator.init(std.heap.page_allocator); // No deinit because no return
    errdefer flagArena.deinit();

    while (true) {
        connMap.waitUntilNumConnections(GAME_OPTIONS.MIN_TEAMS, io);
        print("ENOUGH PLAYERS JOINED, STARTING IN {}\n", .{GAME_OPTIONS.WAIT_AFTER_READY});
        std.Io.sleep(io, .fromSeconds(GAME_OPTIONS.WAIT_AFTER_READY), .awake) catch {};
        started.store(true, .release);
        defer started.store(false, .release);

        const numConnections = connMap.connectionCount(io);

        var flagBitset = FlagBitset.init(flagArena.allocator(), gameBoard.width * gameBoard.height, numConnections) catch |err| switch (err) {
            error.InvalidDimensions, error.InvalidTeamNumber => {
                print("FLAG BITSET INITALIZED WITH BAD DATA: {}\n", .{err});
                unreachable;
            },
            else => return err,
        };
        defer _ = flagArena.reset(.retain_capacity);

        actionQueue.open(io);
        connMap.broadcastByte(@backingInt(PacketType.Prefix.GameStart), io);

        runGame(gameBoard, &flagBitset, connMap.activeConnectionBitset(io), actionQueue, io);
    }
}

/// Runs the game once with the connections given by currentActiveTeamsBitset as the starting set of players
fn runGame(gameBoard: *GameBoard, flagBitset: *FlagBitset, currentActiveTeamsBitset: std.bit_set.Static(GAME_OPTIONS.MAX_TEAMS), actionQueue: *ActionQueue, io: std.Io) void {
    comptime GameIo.validateGameIo(StderrDebugGameIo); // TODO: Remove in prod

    var actionBuf: [256]ActionQueue.Action = undefined;
    var activeTeamsBitset = std.bit_set.Static(GAME_OPTIONS.MAX_TEAMS).empty;
    activeTeamsBitset = currentActiveTeamsBitset;

    gameLoop: while (true) {
        const numDrained = actionQueue.drainBlocking(io, &actionBuf) catch {
            print("QUEUE CLOSED\n", .{});
            io.sleep(.fromMilliseconds(250), .awake) catch {};
            continue;
        };
        for (actionBuf[0..numDrained]) |clientAction| {
            switch (clientAction.actionType) {
                .join => {
                    print("ADDING {} TEAM TO ACTIVE\n", .{clientAction.teamId});
                    activeTeamsBitset.set(clientAction.teamId - 1);
                    continue;
                },
                .leave => {
                    print("REMOVING {} TEAM FROM ACTIVE\n", .{clientAction.teamId});
                    activeTeamsBitset.unset(clientAction.teamId - 1);
                    if (activeTeamsBitset.count() == 0) {
                        print("ALL TEAMS DEAD! Game Over.\n", .{});
                        break :gameLoop;
                    }
                    continue;
                },
                .click => {
                    if (!activeTeamsBitset.isSet(clientAction.teamId - 1)) {
                        print("TEAM {} NOT ACTIVE\n", .{clientAction.teamId});
                        continue;
                    }
                    if (clientAction.flag) flagBitset.toggleFlag(clientAction.teamId, clientAction.idx) catch |err| switch (err) {
                        error.InvalidTeamNumber => {
                            print("Invalid team number\n", .{});
                        },
                        error.InvalidCell => {
                            print("Invalid cell, idk how you clicked that parser wrong probably\n", .{});
                        },
                    } else if (gameBoard.revealCellFromIndex(flagBitset, clientAction.teamId, clientAction.idx)) |result| {
                        switch (result) {
                            .Exploded => {
                                print("OH NO. CELL AT {}, {} WAS A MINE!\n", .{ clientAction.idx / gameBoard.width, clientAction.idx % gameBoard.width });
                                print("TEAM {} NOW OWNS THAT CELL\n", .{gameBoard.getCellFromIndex(clientAction.idx).?.team});
                                activeTeamsBitset.unset(clientAction.teamId - 1);
                            },
                            .Win => {
                                print("TEAM {} HIT THE LAST CELL, Game Over.\n", .{clientAction.teamId});
                                break :gameLoop;
                            },
                            .Safe => {
                                print("Okay...\n", .{});
                            },
                            .Nop, .Invalid => {},
                        }
                    } else |err| {
                        print("MEMORY RAN OUT WHILE REVEALING CELLS, LIKELY DURING FLOOD FILL. VALIDATE THAT UPFRONT ALLOCATION IS ENOUGH AND ALIGNED CORRECTLY{}", .{err});
                        unreachable;
                    }
                    print("COUNT: {}\n", .{activeTeamsBitset.count()});
                    if (activeTeamsBitset.count() == 0) {
                        print("ALL TEAMS DEAD! Game Over.\n", .{});
                        break :gameLoop;
                    }
                    print("CELLS REMAIN: {}\n", .{gameBoard.cellsLeft});
                    StderrDebugGameIo.renderBoard(gameBoard, flagBitset); // TODO: Remove in prod
                },
            }
        }
    }
}

/// The per-client loop, constanly pushing user actions to the provided actionQueue
pub fn pushActionLoop(io: std.Io, conn: std.Io.net.Stream, actionQueue: *ActionQueue, connMap: *ConnectionMap, teamId: GameBoard.TEAM_WIDTH) !void {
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
        while (true) { // Busy loop to push until queue not full, ONLY TO BE USED HERE
            actionQueue.push(io, .{
                .flag = false,
                .idx = 0,
                .teamId = teamId,
                .actionType = .leave,
            }) catch |err| if (err == error.QueueFull) continue;
            break;
        }
        return error.Disconnected;
    }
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
    var flagBitset = try FlagBitset.init(alloc, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION, GAME_OPTIONS.MAX_TEAMS);
    defer flagBitset.deinit();
    for (0..GameBoard.MAX_DIMENSION * 100) |_| {
        flagBitset.toggleFlag(rand.intRangeAtMost(usize, 0, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION), rand.intRangeAtMost(usize, 1, GAME_OPTIONS.MAX_TEAMS)) catch unreachable;
    }
}

/// Contrived headless performance test for flag bitset
fn perfTestFlagged(alloc: std.mem.Allocator, rand: std.Random) !void {
    var flagBitset = try FlagBitset.init(alloc, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION, GAME_OPTIONS.MAX_TEAMS);
    defer flagBitset.deinit();
    for (0..GameBoard.MAX_DIMENSION * 100) |_| {
        _ = flagBitset.flagged(rand.intRangeAtMost(usize, 0, GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION), rand.intRangeAtMost(usize, 1, GAME_OPTIONS.MAX_TEAMS)) catch unreachable;
    }
}
