--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local Net = require(ReplicatedStorage.Packages.Signet)

local shop = require(ReplicatedStorage.Shared.Net.Shop).Server
shop.Buy.Handle(function(player, request)
	local item = Catalog[request.item]
	if not item then
		return { Ok = false, Error = "unknown-item" }
	end
	-- Charge and grant in ONE atomic step. Never compensate on call.Cancelled: see below.
	if not Store.TryPurchase(player, item.id, request.qty) then
		return { Ok = false, Error = "not-enough-coins" }
	end
	return Net.Ok({ coins = Wallet.Get(player), item = Store.Describe(item.id) })
end)

local shop = require(ReplicatedStorage.Shared.Net.Shop).Server
shop.Buy.Handle(function(player, request, call)
	local item = Catalog[request.item]
	if not item then
		return { Ok = false, Error = "unknown-item" }
	end
	local data = PlayerData.Get(player) -- the table your data module saves
	local key = call.Key :: string
	if not table.find(data.Bought, key) then -- else a retry: it was charged and granted before
		local price = item.price * request.qty
		if data.Coins < price then
			return { Ok = false, Error = "not-enough-coins" }
		end
		data.Coins -= price
		local id = tostring(item.id) -- as text: a DataStore does not keep number keys
		data.Items[id] = (data.Items[id] or 0) + request.qty
		table.insert(data.Bought, key)
		if #data.Bought > 50 then
			table.remove(data.Bought, 1) -- the oldest: only the last 50 purchases are recognised
		end
	end
	return Net.Ok({ coins = data.Coins, item = Store.Describe(item.id) })
end)

local shop = require(ReplicatedStorage.Shared.Net.Shop).Client

-- Raising style: transport failures raise a CallFailure; domain errors are data.
local purchase = shop.Buy.Invoke({ item = 12, qty = 1 }, { Key = HttpService:GenerateGUID(false) })
if purchase.Ok then
	print("coins left", purchase.Value.coins)
else
	warn("shop said", purchase.Error) -- "not-enough-coins" | "sold-out" | "unknown-item"
end

-- Result style: transport failures are returned, never raised.
local reply = shop.Catalog.Try()
if not reply.Ok then
	warn("catalog unavailable:", reply.Error) -- "Timeout" | "Busy" | "RateLimited" | ...
else
	ShopUI.Render(reply.Value)
end

local market = require(ReplicatedStorage.Shared.Net.Market).Client
local sold = market.Sell.Invoke("sword", 2) -- boolean, typed from the t.Bool response codec

local market = require(ReplicatedStorage.Shared.Net.Market).Server
market.Sell.Handle(function(player, item, qty)
	return Inventory.Sell(player, item, qty)
end)

return { sold }
