--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local shop = require(ReplicatedStorage.Shared.Net.Shop).Client

-- Raising style: transport failures raise a CallFailure; domain errors are data.
local purchase = shop.Buy.Invoke({ item = 12, qty = 1 }, { Key = HttpService:GenerateGUID(false) })
if purchase.Ok then
	print("coins left", purchase.Value.coins)
else
	warn("shop said", purchase.Error)
end

-- Result-style calls return transport failures. Invalid requests still throw.
local reply = shop.Catalog.Try()
if not reply.Ok then
	warn("catalog unavailable:", reply.Error)
else
	ShopUI.Render(reply.Value)
end

shop.Confirm.Handle(function(question)
	return ConfirmDialog.Ask(question) -- may yield; bounded by the server's 15 s timeout
end)

do -- Reusing the key replays the stored reply without buying twice.
	local key = HttpService:GenerateGUID(false)
	local result = shop.Buy.Try({ item = 12, qty = 1 }, { Key = key, Timeout = 5 })
	if not result.Ok and (result.Error == "Timeout" or result.Error == "Busy") then
		result = shop.Buy.Try({ item = 12, qty = 1 }, { Key = key })
	end
end
