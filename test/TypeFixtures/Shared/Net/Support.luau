--!strict
-- ReplicatedStorage/Shared/Net/Support.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Support", {
	Why = Net.CallClient(t.String(64), t.String(4000)),
})
