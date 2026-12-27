# Network Protocol
This document covers the network protocol for multi-minesweeper. All packets are encoded little endian, and fields are in the order they are listed in their respective tables.

## Server-Sent Packets
This covers packets that will be sent by the server to clients

The first byte sent down by the server will tell the client what kind of packet is coming next. There are 4 packet types:
|Packet Type|Byte Identifier|Purpose|
|---|---|---|
|[Sync](#Sync)|`0x70`|Inital syncronization between client and server upon connection|
|[Reveal](#Reveal)|`0x00`|Inform the client that a cell has been revealed|
|[Flag](#Flag)|`0x01`|Inform the client that a cell has been flagged|
|[Terminal](#Terminal)|`0x71`|Inform the client of game ending scenarios, either for this client or others|

### Sync
***
Upon a client first connecting the server, a Sync packet will be sent containing the width of the board, height of the board, number of mines on the board, and the team id assigned to that particular client. These should all be saved by the client to render the board and flag counter properly, as well as send correct packets back to the server using the assigned team id.
|Field|Type|Purpose|
|---|---|---|
|`width`|`u32`|The width of the board|
|`height`|`u32`|The height of the board|
|`num_mines`|`u32`|The number of mines on the board|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id assigned to the client receiving this packet|

Note: The packet is padded to the next multiple of 32, so the whole size of a Sync packet is 16 bytes.

### Reveal
***
Reveal packets are sent by the server to inform clients that a cell has been revealed by the team with the given team id.
|Field|Type|Purpose|
|---|---|---|
|`idx`|`u32`|The raw index into the board of the revealed cell (Computed using `idx = row * width + col`)|
|`num_adj`|`u4`|The number of adjacent mines to this newly revealed cell, i.e the number to be displayed in the cell|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team that revealed the cell|

Note: The packet is padded to the next multiple of 32, so the whole size of a Reveal packet is 8 bytes

### Flag
***
Flag packets are sent by the server to inform clients that a cell has been flagged by the team with the given team id.
|Field|Type|Purpose|
|---|---|---|
|`flag`|`u1/bool`|`true` if the flag is set, `false` if the flag is removed/unset|
|`idx`|`u31`|The raw index into the board of the revealed cell (Computed using `idx = row * width + col`)|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team that flagged/unflagged the cell|

Note: The packet is padded to the next multiple of 32, so the whole size of a Flag packet is 8 bytes

### Terminal
***
Terminal packets are sent by the server to inform clients of game ending scenarios, either for this client or for other clients
|Field|Type|Purpose|
|---|---|---|
|`terminal_type`|`u1/bool`|`true` indicates the game ended because all non-mine cells were revealed, and `false` indicates that the team with `team_id` hit a mine and is now out of the game|
|`idx`|`u31`|The index of the cell that caused the terminal event, which is a mine if `terminal_type == false` and the last unrevealed cell if `terminal_type == true`|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team that either ended the game or was eliminated due to hitting a mine|

Note: The packet is padded to the next multiple of 32, so the whole size of a Terminal packet is 8 bytes

## Client-Sent Packets
This covers the packets that can be sent by the client to interact with the game server
<!-- TODO: -->
