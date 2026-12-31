--!strict
-- ReplicatedStorage/Shared/Net/Market.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Market", {
	Sell = Net.CallArgs(function(item: string, qty: number) end, { Timeout = 5 })(t.Bool, t.String(32), t.U8),
})
