# Network Protocol
This document covers the network protocol for multi-minesweeper. All packets are encoded little endian, and fields are in the order they are listed in their respective tables. See [`packet_types.zig`](src/packet_types.zig) for code definitions of all packet types.

## Protocol Flow
The basic flow of the protocol is as follows:
1. The user connects to the server
2. The server sends a [Sync](#Sync) packet
2. The server sends a [Start](#Sync) packet
4. Upon receiving the [Start](#Start) packet, the client can now send any amount of valid [Start](#Client-Sent-Packet) packets, and the server may send back any amount of [Reveal](#Reveal), [Flag](#Flag), or [Terminal](#Terminal) packets of `type = false` to inform the client about updates to the board caused by any client
5. Upon the server sending a [Terminal](#Terminal) packet with `type = true`, the game is considered over and all further packets sent by any client will be ignored. The server will not send any more update packets for this game.

## Server-Sent Packets
The first byte sent down by the server will tell the client what kind of packet is coming next. There are 4 packet types:
|Packet Type|Byte Identifier|Purpose|Size|
|---|---|---|---|
|[Sync](#Sync)|`0x80`|Inital syncronization between client and server upon connection|16 bytes|
|Game Start|`0x82`|Indicates to the client that the game has started|0 bytes (Packet is this prefix alone)|
|Game Started|`0x83`|Indicates to the client that the game has already started. Any actions sent by the client are not valid|0 bytes (Packet is this prefix alone)|
|Game Full|`0x84`|Indicates to the client that the game is full. Any actions sent by the client are not valid|0 bytes (Packet is this prefix alone)|
|[Reveal](#Reveal)|`0x00`|Inform the client that a cell has been revealed|8 bytes|
|[Flag](#Flag)|`0x01`|Inform the client that a cell has been flagged|8 bytes|
|[Terminal](#Terminal)|`0x81`|Inform the client of game ending scenarios, either for this client or others|8 bytes|

Note: [`TEAM_WIDTH`](src/game_board.zig) is the width of the integer used to encode the team id, which is defined at the top of the [`game_board.zig`](src/game_board.zig) file.
***
### Sync
Upon a client first connecting the server, a Sync packet will be sent containing the width of the board, height of the board, number of mines on the board, and the team id assigned to that particular client. These should all be saved by the client to render the board and flag counter properly, as well as send correct [Client Packets](#client-sent-packet) back to the server using the assigned team id.
|Field|Type|Purpose|
|---|---|---|
|`width`|`u32`|The width of the board|
|`height`|`u32`|The height of the board|
|`numMines`|`u32`|The number of mines on the board|
|`teamId`|[`TEAM_WIDTH`](src/game_board.zig)|The team id assigned to the client receiving this packet|

Note: The Reveal packet is padded out to 16 bytes

***
### Reveal
Reveal packets are sent by the server to inform clients that a cell has been revealed by the team with the given team id.
|Field|Type|Purpose|
|---|---|---|
|`idx`|`u32`|The raw index into the board of the revealed cell (Computed using `idx = row * width + col`)|
|`numAdj`|`u4`|The number of adjacent mines to this newly revealed cell, i.e the number to be displayed in the cell|
|`teamId`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team that revealed the cell|

Note: The Reveal packet is padded out to 8 bytes

***
### Flag
Flag packets are sent by the server to inform clients that a cell has been flagged by the team with the given team id.
|Field|Type|Purpose|
|---|---|---|
|`flag`|`u1/bool`|`true` if the flag is set, `false` if the flag is removed/unset|
|`idx`|`u31`|The raw index into the board of the flagged/unflagged cell (Computed using `idx = row * width + col`)|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team that flagged/unflagged the cell|

Note: The Flag packet is padded out to 8 bytes

***
### Terminal
Terminal packets are sent by the server to inform clients of game ending scenarios, either for this client or for other clients
|Field|Type|Purpose|
|---|---|---|
|`type`|`u1/bool`|`true` indicates the game ended because all non-mine cells were revealed, and `false` indicates that the team with `team_id` hit a mine and is now out of the game|
|`idx`|`u31`|The index of the cell that caused the terminal event, which is a mine if `terminal_type == false` and the last unrevealed cell if `terminal_type == true`|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team that either ended the game or was eliminated due to hitting a mine|

Note: The Terminal packet is padded out to 8 bytes

## Client-Sent Packet
There is a single packet type that the client can send to the server, that handles both revealing cells and flagging cells. It is 8 bytes, and has the following layout:
|Field|Type|Purpose|
|---|---|---|
|`flag`|`u1/bool`|If `true` this indicates to the server that the action is a flag (right click) on the cell given by `idx`, and if `false` this indicates to the server that the action is a reveal (left click) on the cell given by `idx`|
|`idx`|`u31`|The raw index into the board of the acted upon cell (Computed using `idx = row * width + col`)|
|`team_id`|[`TEAM_WIDTH`](src/game_board.zig)|The team id of the team performing the action|

Note: The packet is padded to the next multiple of 32, so the whole size of all client packets is 8 bytes.
