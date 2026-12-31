--!strict
-- In edit mode, mocks answer calls on inert faces.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local shop = SignetTest.Mock(require(ReplicatedStorage.Shared.Net.Shop).Client, {
	Buy = function(request)
		return { Ok = true, Value = { coins = 50, item = { id = request.item, name = "Sword", rarity = "rare" } } }
	end,
})
SignetTest.Emit(shop.Stock, { [12] = 3 })
return nil
