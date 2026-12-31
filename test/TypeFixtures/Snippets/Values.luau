--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
local lobby = Net.Group("Lobby")
local player = somePlayer
local defs = Net.Define("Values", {
	Round = Net.Value({ phase = t.Enum("lobby", "play", "end"), endsAt = t.F64 }), -- zero value: { phase = "lobby", endsAt = 0 }
	Lives = Net.Value(t.Int(0, 9), { Default = 3 }), -- explicit default, validated at Net.Define
	Bag = Net.Value(t.Map(t.U32, t.Struct({ kind = t.U16, count = t.U16 }), 4096), { Delta = true }),
})
local net = defs.Server
net.Round.Set({ phase = "play", endsAt = 180 }) -- everyone; the last Set in a frame wins
net.Round.SetFor(player, { phase = "end", endsAt = 0 })
net.Round.SetForGroup(lobby, { phase = "lobby", endsAt = 0 }) -- group override (members added later receive it too)
net.Round.ClearFor(player); net.Round.ClearForGroup(lobby)
net.Bag.Patch({ [7] = { kind = 1, count = 2 } }, { 9 }) -- a Delta map: only the entries named are read and sent
local v = net.Round.Get(); local mine = net.Round.GetFor(player)
do
	local client = defs.Client
	local current = client.Round.Get() -- the zero value (or default) until the first value arrives
	local c = client.Round.Observe(function(round) print(round.phase) end) -- Observe runs immediately and again on each change.
	c:Disconnect()
	print(current, c.Connected)
end
return { v, mine }
