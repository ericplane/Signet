--!nonstrict
-- The purchase of "Idempotency keys (purchases)" (docs/guide/calls.md), with a game of the spec's own.
return function(ReplicatedStorage, require, Net, Catalog, PlayerData, Store)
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
end
