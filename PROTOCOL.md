# Network Protocol
This document covers the network protocol for multi-minesweeper. All packets are encoded little endian

### Server Protocol
This covers packets that will be sent by the server to clients

The first byte sent down by the server will tell the client what kind of packet is coming next. There are 4 packet types:
|Packet Type|Byte Identifier|Purpose|
|---|---|---|
|Sync|`0x70`|Inital syncronization between client and server upon connection|
|Terminal|`0x71`|Inform the client of game ending scenarios, either for this client or others|
|Reveal|`0x00`|Inform the client that a cell has been revealed|
|Flag|`0x01`|Inform the client that a cell has been flagged|

Upon a client first connecting the server, a `0x70` Sync packet will be sent containing the width of the board, height of the board, number of mines on the board, and the team id assigned to that particular client.
|Field|Type|Purpose|
|---|---|---|
|`width`|`u32`|The width of the board|
|`height`|`u32`|The height of the board|
|`num_mines`|`u32`|The number of mines on the board|
### Client Protocol
This covers the packets that can be sent by the client to interact with the game server
