//! This struct holds all the packed struct definitions for the multi minesweeper protocol.
//! See PROTOCOL.md in the root of the project for more in-depth documentation
const TEAM_WIDTH = @import("game_board.zig").TEAM_WIDTH;
const TEAM_WIDTH_PAD = @Int(.unsigned, (@bitSizeOf(u32) - @bitSizeOf(TEAM_WIDTH)));

// Prefixes indicating the type of packet sent by the server
pub const Prefix = enum(u8) {
    Sync = 0x80,
    GameStart = 0x82,
    GameStarted = 0x83,
    GameFull = 0x84,
    Reveal = 0x00,
    Flag = 0x01,
    Terminal = 0x81,
};

/// Upon a client first connecting the server, a Sync packet will be sent containing the width of the board,
/// height of the board, number of mines on the board, and the team id assigned to that particular client.
/// These should all be saved by the client to render the board and flag counter properly, as well as send
/// correct Client Packets back to the server using the assigned team id.
pub const Sync = packed struct(u128) {
    width: u32,
    height: u32,
    numMines: u32,
    teamId: TEAM_WIDTH,
    pad: TEAM_WIDTH_PAD = 0,
};

/// Reveal packets are sent by the server to inform clients that a cell has been revealed by the team with the given team id.
pub const Reveal = packed struct(u64) {
    idx: u32,
    numAdj: u4,
    teamId: TEAM_WIDTH,
    pad: TEAM_WIDTH_PAD = 0,
};

/// Flag packets are sent by the server to inform clients that a cell has been flagged by the team with the given team id.
pub const Flag = packed struct(u64) {
    flag: bool,
    idx: u31,
    teamId: TEAM_WIDTH,
    pad: TEAM_WIDTH_PAD = 0,
};

/// Terminal packets are sent by the server to inform clients of game ending scenarios, either for this client or for other clients
pub const Terminal = packed struct(u64) {
    type: bool,
    idx: u31,
    teamId: TEAM_WIDTH,
    pad: TEAM_WIDTH_PAD = 0,
};

/// Client packets are sent by the client to the server to inform the server of actions the client has taken on the board
pub const Client = packed struct(u64) {
    flag: bool,
    idx: u31,
    teamId: TEAM_WIDTH,
    pad: TEAM_WIDTH_PAD = 0,
};
