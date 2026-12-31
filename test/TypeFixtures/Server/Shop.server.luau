--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local shop = require(ReplicatedStorage.Shared.Net.Shop).Server
shop.Buy.Handle(function(player, request)
	local item = Catalog[request.item]
	if not item then
		return { Ok = false, Error = "unknown-item" }
	end
	-- Charge and grant atomically before a cancellation can interrupt the purchase.
	if not Store.TryPurchase(player, item.id, request.qty) then
		return { Ok = false, Error = "not-enough-coins" }
	end
	return Net.Ok({ coins = Wallet.Get(player), item = Store.Describe(item.id) })
end)

shop.Catalog.Handle(function(player, request, call)
	if call.Cancelled or os.clock() > call.Deadline then
		return {}
	end
	return {}
end)

task.spawn(function() -- server -> client call: always time-limited
	local answer = shop.Confirm.Try(somePlayer, "Reset your house?")
	if answer.Ok and answer.Value then
		resetHouse(somePlayer)
	end
end)
