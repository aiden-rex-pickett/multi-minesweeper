//! This file holds options for the server. This is the main place where configuration should happen

const std = @import("std");

const config = @import("config");

const GameBoard = @import("game_board.zig");

const BoardOptions = struct { width: BoardValue, height: BoardValue, numMines: BoardValue };
const BoardValue = struct { value: u32, source: []const u8 };

/// Default board options. Can make custom ones with buildBoardOptions function,
/// or use predifined ones for standard beginner, intermediate, or expert games
const DEFAULT_BOARD_OPTS = BEGINNER_BOARD_OPTS;
/// Maximum number of connections
pub const MAX_TEAMS: GameBoard.TEAM_WIDTH = ~@as(GameBoard.TEAM_WIDTH, 0);
/// Minimum number of teams to start the game
pub const MIN_TEAMS = 2;
/// Time in seconds to wait after MIN_TEAMS amount of players have connected to start the game
pub const WAIT_AFTER_READY = 3;

const BEGINNER_BOARD_OPTS = buildBoardOptions("Beginner Defaults", 9, 9, 10);
const INTERMEDIATE_BOARD_OPTS = buildBoardOptions("Intermediate Defaults", 16, 16, 40);
const EXPERT_BOARD_OPTS = buildBoardOptions("Intermediate Defaults", 30, 16, 99);

/// The board file if one provided during compilation. If so, BOARD_OPTIONS is invalid and board should be determined from the file
pub const BOARD_FILE: ?[]const u8 = if (config.boardFile != null) @embedFile("board_file") else null;

/// The options for the board, figured out at compile time.
/// If -Dboard is provided, it represents the metadata provided by the .board file.
/// If not, it is whatever DEFAULT_BOARD_OPTS is, with compile arguments -Dwidth, -Dheight, and -DnumMines overriding fields as provided
///
/// Only valid if BOARD_FILE == false, if a board file is provided the real size should be determined by the file
pub const BOARD_OPTIONS =
    checkBoardOptions(BoardOptions{
        .width = if (config.width) |width|
            .{ .value = width, .source = "Provided Compile Argument" }
        else
            DEFAULT_BOARD_OPTS.width,

        .height = if (config.height) |height|
            .{ .value = height, .source = "Provided Compile Argument" }
        else
            DEFAULT_BOARD_OPTS.height,

        .numMines = if (config.numMines) |numMines|
            .{ .value = numMines, .source = "Provided Compile Argument" }
        else
            DEFAULT_BOARD_OPTS.numMines,
    });

/// This function builds a set of board options, with a source field in each for error tracability
fn buildBoardOptions(comptime optionName: []const u8, comptime width: comptime_int, comptime height: comptime_int, comptime numMines: comptime_int) BoardOptions {
    const boardOptions = BoardOptions{
        .width = .{ .value = width, .source = optionName },
        .height = .{ .value = height, .source = optionName },
        .numMines = .{ .value = numMines, .source = optionName },
    };
    return checkBoardOptions(boardOptions);
}

/// This function validates the provided board options, and throws a compiler error if they are invalid
fn checkBoardOptions(comptime boardOptions: BoardOptions) BoardOptions {
    const totalCells, const overflow = @mulWithOverflow(boardOptions.width.value, boardOptions.height.value);
    if (overflow == 1 or totalCells > GameBoard.MAX_DIMENSION * GameBoard.MAX_DIMENSION or totalCells == 0)
        @compileError(std.fmt.comptimePrint(
            \\Provided board configuration leads to invalid number of total cells: 
            \\Width: {} ({s})
            \\Height: {} ({s})
            \\Total Cells: {} (Invalid)
            \\Mine Count: {} ({s})
        , .{
            boardOptions.width.value,                                     boardOptions.width.source,
            boardOptions.height.value,                                    boardOptions.height.source,
            if (overflow == 1) "MULTIPLICATION OVERFLOW" else totalCells, boardOptions.numMines.value,
            boardOptions.numMines.source,
        }));

    if (boardOptions.numMines.value > totalCells) @compileError(std.fmt.comptimePrint(
        \\Provided board configuration leads to more mines than cells:
        \\Width: {} ({s})
        \\Height: {} ({s})
        \\Total Cells: {} (Invalid)
        \\Mine Count: {} ({s})
    , .{
        boardOptions.width.value,                                     boardOptions.width.source,
        boardOptions.height.value,                                    boardOptions.height.source,
        if (overflow == 1) "MULTIPLICATION OVERFLOW" else totalCells, boardOptions.numMines.value,
        boardOptions.numMines.source,
    }));

    return boardOptions;
}

/// Function to run all the checks that prevent compilation with invalid game options
pub fn validateGameOptions() void {
    if (!@inComptime()) @compileError("checkGameOptions can only be called at comptime");
    if (MIN_TEAMS > MAX_TEAMS)
        @compileError(std.fmt.comptimePrint(
            \\Provided game options have minimum number of teams greater than the maximum number of teams
            \\Minimum Number of teams: {}
            \\Maximum Number of teams: {}
        , .{ MIN_TEAMS, MAX_TEAMS }));
}
