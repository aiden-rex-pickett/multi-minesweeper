# Network Protocol
This document covers the network protocol for multi-minesweeper. All packets are encoded little endian, and fields are in the order they are listed in their respective tables. See [`packet_types.zig`](src/packet_types.zig) for code definitions of all packet types.

## Protocol Flow
The basic flow of the protocol is as follows:
1. The user connects to the server
2. The server sends a [Sync](#Sync) packet
3. The server sends either a Game Started, Game Full, or Game Start Packet
    1. If the client received the Game Full Packet, the connection is closed as there is no more room for either spectating or playing
    2. If the client received the Game Started Packet, all sent [Client](#Client) packets are invalid until the next [Sync](#Sync) packet followed by a Game Start packet (Invalid until the next game starts, so the client is effectively spectating)
    3. If the client received the Game Start Packet, the client can now send any number of valid [Client](#Client) packets to play the game
4. The server will then send any number of [Reveal](#Reveal), [Flag](#Flag), and `type = false` [Terminal](#Terminal) packets back to the client, indicating updates to the state of the board.
5. If at any point during this phase a client receives a [Terminal](#Terminal) packet of `type = false` and `teamId = clientTeamId`, the client has lost and is now in the same state as 3.2. If the client receives a [Terminal](#Terminal) packet of `type = true`, then the game has ended as all non-mine cells have been revealed, and the protocol starts again from 2.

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
