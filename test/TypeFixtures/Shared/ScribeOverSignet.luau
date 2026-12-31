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
