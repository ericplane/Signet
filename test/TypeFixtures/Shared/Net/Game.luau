--!strict
-- ReplicatedStorage/Shared/Net/Game.luau (the quick start: lune/check-snippets)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Game", {
	Emote = Net.ToServer(t.Enum("wave", "dance")), -- event: a client sends it
	Emoted = Net.ToClient({ player = t.Player, emote = t.Enum("wave", "dance") }), -- event: the server sends it
	Coins = Net.Value(t.U32, { Default = 100 }), -- value: the server sets it, clients see it
	Buy = Net.Call(t.Enum("sword", "bow"), t.Bool), -- call: a client asks, the server answers
})
