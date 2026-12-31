# Scribe over Signet

[Scribe](https://scribe.ericplane.dev/) replicates persistent player data; Signet carries events and calls. By
default each runs its own channel. This recipe puts Scribe's traffic on a Signet define instead.

Scribe 2.x accepts a **custom transport**: an adapter that moves opaque buffers. Carry Scribe's frames over an
ordinary Signet define and you get one sealed, rate-limited, batched channel for everything and one place for
traffic stats. Scribe's replication also inherits Signet's signing and replay protection.

You need a game that already uses Scribe 2.x and Signet. The recipe adds two shared modules and changes one line
of your Scribe setup.

## 1. Declare the channel

Create a define with one event in each direction. Paste this into a ModuleScript at
**ReplicatedStorage.Shared.Net.ScribeTransport**:

```lua
--!strict
-- ReplicatedStorage/Shared/Net/ScribeTransport.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("ScribeTransport", {
	-- server -> client: Scribe's init snapshots and diffs. Bulk priority keeps a large init snapshot from
	-- delaying gameplay events. Scribe splits anything above 16,382 B itself (MaxFrameBytes below).
	Down = Net.ToClient(t.Buffer(16382), { Priority = "Bulk" }),
	-- client -> server: Scribe's hello, requests and acknowledgements (small). t.Buffer(16382) encodes to at
	-- most 16,384 B (2 B of length prefix): the largest client -> server event that needs no Upload RateLimit.
	Up = Net.ToServer(t.Buffer(16382), { RateLimit = { PerSecond = 30, Burst = 60 } }),
})
```

Both directions are **Reliable** (the default). Scribe sends diffs that build on each other, so its channel must be
reliable and ordered. `Bulk` records are ordered among themselves, which is all Scribe needs.

## 2. Write the adapter

The adapter is a table matching `Scribe.ScribeTransport`. Each of its functions fires or listens on the define
above. Paste this into a ModuleScript at **ReplicatedStorage.Shared.ScribeOverSignet**:

```lua
--!strict
-- ReplicatedStorage/Shared/ScribeOverSignet.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Scribe = require(ReplicatedStorage.Packages.Scribe)
local Channel = require(ReplicatedStorage.Shared.Net.ScribeTransport)

local connections: { { Disconnect: (self: any) -> () } } = {}

local transport: Scribe.ScribeTransport = {
	Name = "Signet",
	-- Scribe splits frames larger than this itself; it matches both schemas' t.Buffer(16382) bound.
	MaxFrameBytes = 16382,
	SendToClient = function(_, player: Player, bytes: buffer)
		Channel.Server.Down.Fire(player, bytes)
	end,
	SendToAllClients = function(_, bytes: buffer)
		Channel.Server.Down.FireAll(bytes)
	end,
	ListenServer = function(_, callback: (player: Player, bytes: buffer) -> ())
		-- Signet already guarantees `bytes` is a buffer of at most 16,382 B from this exact player.
		table.insert(connections, Channel.Server.Up.On(callback))
	end,
	SendToServer = function(_, bytes: buffer)
		Channel.Client.Up.Fire(bytes)
	end,
	ListenClient = function(_, callback: (bytes: buffer) -> ())
		table.insert(connections, Channel.Client.Down.On(callback))
	end,
	Release = function(_)
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
	end,
}

return transport
```

## 3. Hand it to Scribe

In the shared module that creates your Scribe data, pass the adapter as `Transport`:

```lua
return Scribe({
	Template = template,
	Transport = require(ReplicatedStorage.Shared.ScribeOverSignet),
	ProfileStoreIndex = "PlayerData",
	ProfileKeyPrefix = "PLAYER_",
})
```

That is the whole change. Scribe's traffic now travels inside Signet's batches.

## Why this satisfies Scribe's transport rules

Scribe asks five things of a transport. Signet meets each one without extra code:

| Scribe's rule | How Signet meets it |
|---|---|
| Deliver `buffer` payloads only | `t.Buffer` is validated before the listener runs; anything else is dropped as a violation |
| Reliable and ordered | Reliable delivery: exactly once, in fire order (Bulk records among themselves) |
| Sends must not yield | `Fire` never yields; Signet's own thread sends the records a moment later |
| Sender identity from the engine | the `player` argument comes from the sealed session, never from the bytes |
| No call larger than `MaxOutboundBytes` | `MaxFrameBytes = 16382` makes Scribe split its frames to fit both schemas; Signet fragments its own frames as well |

## Good to know

- Scribe keeps its own handshake and schema hash on top (its Hello is just another buffer). Signet's handshake
  completes first; Scribe's Hello waits in Signet's startup queue if it is sent earlier.
- The `RateLimit` above suits Scribe's 20-per-second command bucket with room for acknowledgements. Raise it if
  your game issues many Scribe requests per second.
- `Net.Stats().Definitions["ScribeTransport.Down"]` now shows Scribe's replication bandwidth per frame.
