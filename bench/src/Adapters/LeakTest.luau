--!nonstrict
-- Retains a buffer keyed by each player for the lifetime of the server. The leak check
-- compares it with plain RemoteEvent to verify it detects departed players.

local Players = game:GetService("Players")

local RemoteEvent = require(script.Parent.RemoteEvent)

-- The server keeps this many KB per player for its lifetime.
local HOLD_KB = 64

return {
	Name = "LeakTest",
	Version = `RemoteEvent + {HOLD_KB} KB kept per player`,
	Kind = "LeakTest",
	-- The bench excludes the leak check from All and from the rankings.
	LeakTest = true,
	Source = "bench/src/Adapters/LeakTest.luau (the bench's own)",
	Remotes = "ReplicatedStorage.Bench.Remotes_LeakTest (created by the adapter, as RemoteEvent's)",
	Notes = `Not a library: the departed-player leak check's known answer. RemoteEvent plus {HOLD_KB} KB kept on the `
		.. "server per player, in a table keyed by the Player that is never cleaned up. Never in All, never ranked.",

	Server = function(ctx)
		local api = RemoteEvent.Server(ctx)
		local held: { [Player]: buffer } = {}
		local function hold(player: Player)
			if held[player] == nil then
				held[player] = buffer.create(HOLD_KB * 1024)
			end
		end
		Players.PlayerAdded:Connect(hold)
		for _, player in Players:GetPlayers() do
			hold(player)
		end
		return api
	end,

	Client = function(ctx)
		return RemoteEvent.Client(ctx)
	end,
}
