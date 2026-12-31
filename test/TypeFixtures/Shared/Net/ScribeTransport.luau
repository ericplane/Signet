--!strict
-- ReplicatedStorage/Shared/Net/ScribeTransport.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("ScribeTransport", {
	-- Bulk priority keeps Scribe's init snapshots from delaying gameplay events.
	Down = Net.ToClient(t.Buffer(16382), { Priority = "Bulk" }),
	-- The two-byte length prefix brings the largest request to the 16 KB upload limit.
	Up = Net.ToServer(t.Buffer(16382), { RateLimit = { PerSecond = 30, Burst = 60 } }),
})
