--!strict
-- Runnable define from the security guide's decoy example.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Admin", {
	Report = Net.ToServer({ userId = t.UserId, reason = t.String(200) }),
	GiveCash = Net.ToServer({ amount = t.U32 }),
	SetRank = Net.Call({ userId = t.UserId, rank = t.U8 }, t.Bool),
})
