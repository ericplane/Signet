--!nonstrict
-- Defines the messages the probe sends through Signet over Roblox remotes.
local Net = require(game:GetService("ReplicatedStorage").Signet)
local t = Net.T
local LOOSE = { PerSecond = 300, Burst = 500 }

return Net.Define("SignetCheck", {
	Down = Net.ToClient(t.U16),
	Up = Net.ToServer(t.U16, { RateLimit = LOOSE }),
	Newest = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Lossy = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	UpLossy = Net.ToServer(t.U16, { Delivery = "Unreliable", RateLimit = LOOSE }),
	Big = Net.ToClient(t.Buffer(200000)),
	UpBig = Net.ToServer(t.Buffer(12000)),
	Thing = Net.ToClient({ N = t.U8, What = t.AnyInstance }),
	Double = Net.Call(t.U16, t.U16),
	AskClient = Net.CallClient(t.U16, t.U16),
	FromActor = Net.ToClient(t.U16),
})
