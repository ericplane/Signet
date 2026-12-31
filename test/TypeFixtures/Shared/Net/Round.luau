--!strict
-- ReplicatedStorage/Shared/Net/Round.luau (docs/guide/recipes/common-cases.md)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Round", {
	State = Net.Value({ phase = t.Enum("lobby", "vote", "play"), endsAt = t.F64 }), -- is
	Votes = Net.Value({ castle = t.U8, forest = t.U8 }), -- is
	Vote = Net.ToServer(t.Enum("castle", "forest")), -- happens
	Won = Net.ToClient(t.String(20)), -- happens
})
