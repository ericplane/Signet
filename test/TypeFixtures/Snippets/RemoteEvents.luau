--!strict
-- docs/guide/migration/remote-events.md
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local function server()
	-- server
	local store = require(ReplicatedStorage.Shared.Net.Store).Server
	store.BuyItem.On(function(player, buy)
		-- buy.quantity is a whole number from 1 to 99: anything else never gets here
		if Store.TryPurchase(player, buy.item, buy.quantity) then
			store.CoinsChanged.Fire(player, Wallet.Get(player))
		end
	end)
end

local function client()
	-- client
	local store = require(ReplicatedStorage.Shared.Net.Store).Client
	store.BuyItem.Fire({ item = 12, quantity = 1 })
	store.CoinsChanged.On(function(coins)
		CoinsLabel.Text = tostring(coins)
	end)
end

return { server, client }
