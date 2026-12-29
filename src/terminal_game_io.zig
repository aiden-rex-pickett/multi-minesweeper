/// Terminal rendering and input interface
const std = @import("std");
const print = std.debug.print;

const Action = @import("packet_types.zig").Client;
const FlagBitset = @import("flag_bitset.zig");
const GameBoard = @import("game_board.zig");
const GameIo = @import("game_io_interface.zig");

/// TODO: Instead of using std.debug.print move to holding a file descriptor and printing/reading from
/// that instead, should make it easier to adapt to a networked version send to the network
const Self = @This();

pub fn renderBoard(board: *const GameBoard, flagBitset: *const FlagBitset) anyerror!void {
    printBoard(board, flagBitset, comptime printCell);
}

pub fn renderBoardDebug(board: *const GameBoard, flagBitset: *const FlagBitset) anyerror!void {
    printBoard(board, flagBitset, comptime printCellDebug);
}

/// Loops until user provides valid input to terminal
pub fn getUserInput(io: std.Io, width: u32) anyerror!Action {
    var inputBuffer: [1024]u8 = undefined;
    var stdin_read_wrap = std.Io.File.stdin().readerStreaming(io, &inputBuffer);
    const reader = &stdin_read_wrap.interface;

    const format = "(Format: <row>,<col><f|\"\">)\n";
    print("Enter action {s}", .{format});
    while (try reader.takeDelimiter('\n')) |line| {
        if (parseAction(line, width)) |action| return action else |_| {
            print("Invalid format. {s}", .{format});
        }
    } else {
        print("EOF reached, ending", .{});
        return error.noActionInput;
    }
}

/// Prints out board using whatever cell print function is given
fn printBoard(board: *const GameBoard, flagBitset: *const FlagBitset, cellPrint: fn (cell: GameBoard.Cell, flagged: bool) void) void {
    print("   ", .{});
    for (0..board.width) |i| {
        print(" {d:^3}", .{i});
    }
    print("\n", .{});
    print("   ", .{});
    for (0..board.width) |_| {
        print("----", .{});
    }
    print("-\n", .{});
    for (0..board.height) |row| {
        print("{d:^3}", .{row});
        for (0..board.width) |col| {
            const cell = board.getCell(@intCast(row), @intCast(col)).?;
            cellPrint(cell.*, flagBitset.flaggedUnchecked(1, GameBoard.getCellIndex(@intCast(row), @intCast(col), board.width)));
        }
        print("|\n   ", .{});
        for (0..board.width) |_| {
            print("----", .{});
        }
        print("-\n", .{});
    }
}

fn teamColorMap(teamId: u32) []const u8 {
    const team_colors = [_][]const u8{
        "", // 0: None
        "\x1b[31m", // 1: Red
        "\x1b[32m", // 2: Green
        "\x1b[33m", // 3: Yellow
        "\x1b[34m", // 4: Blue
        "\x1b[35m", // 5: Magenta
        "\x1b[36m", // 6: Cyan
        "\x1b[30m", // 7: Black
    };

    if (teamId < team_colors.len) {
        return team_colors[teamId];
    }
    return "";
}

/// Prints a single cell
fn printCell(cell: GameBoard.Cell, flagged: bool) void {
    if (!cell.revealed) {
        if (flagged) print("| ⚑ ", .{}) else print("| █ ", .{});
    } else if (cell.mine) {
        print("| 💥 ", .{});
    } else {
        print("| ", .{});
        print("{s}", .{teamColorMap(cell.team)});
        print("{} ", .{cell.neighbors});
        print("\x1b[0m", .{});
    }
}

/// Prints a single cell for debug purposes
fn printCellDebug(cell: GameBoard.Cell, flagged: bool) void {
    print("|", .{});
    print("{s}", .{teamColorMap(cell.team)});
    if (flagged) print("f", .{}) else print(" ", .{});
    if (cell.mine) print("●", .{}) else print("{}", .{cell.neighbors});
    if (cell.revealed) print("r", .{}) else print(" ", .{});
    print("\x1b[0m", .{});
}

/// Parses an action input string, returning badFormat error if not parsable
fn parseAction(line: []const u8, width: u32) !Action {
    const rowStart: usize = first: for (0..line.len) |i| {
        const char = line[i];
        if (char == ' ') continue;
        if (!std.ascii.isDigit(char)) return error.badFormat;
        break :first i;
    } else return error.badFormat;

    if (!std.ascii.isDigit(line[rowStart])) return error.badFormat;

    const rowEnd = second: for (rowStart + 1..line.len) |i| {
        if (line[i] == ',') {
            break :second i - 1;
        }
    } else {
        return error.badFormat;
    };

    const colStart = rowEnd + 2;
    if (colStart >= line.len or !std.ascii.isDigit(line[colStart])) return error.badFormat;

    var colEnd = colStart;
    var flag = false;
    for (colStart + 1..line.len) |i| {
        if (line[i] == 'f') {
            colEnd = i - 1;
            flag = true;
            break;
        }
        if (!std.ascii.isDigit(line[i])) return error.badFormat;
    } else {
        colEnd = line.len - 1;
    }

    return Action{
        .idx = try std.fmt.parseInt(u31, line[rowStart .. rowEnd + 1], 10) * @as(u31, @intCast(width)) + try std.fmt.parseInt(u31, line[colStart .. colEnd + 1], 10),
        .flag = flag,
        .teamId = undefined,
    };
}
