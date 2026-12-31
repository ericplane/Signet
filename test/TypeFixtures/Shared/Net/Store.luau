--!strict
-- ReplicatedStorage/Shared/Net/Store.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Store", {
	BuyItem = Net.ToServer({ item = t.U16, quantity = t.Int(1, 99) }, { RateLimit = "Action" }),
	CoinsChanged = Net.ToClient(t.U32),
})
