--!strict
-- Receiver shapes produced by the library: t.Variant { Type, Value }, t.Result { Ok, Value | Error }, handles,
-- Net.Infer / Net.Input aliases
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local worked = require(ReplicatedStorage.Shared.Net.Worked)
worked.Client.Shape.On(function(shape)
	if shape.Type == "Circle" then
		print(shape.Value.radius)
	else
		print(shape.Value.side)
	end
end)
worked.Server.Shape.FireAll({ Type = "Square", Value = { side = 2 } })
worked.Client.Shape.Fire({ Type = "Circle", Value = { radius = 1 } })
worked.Client.Model.On(function(handle)
	local model = handle:Get()
	local later = handle:Wait(2)
	print(model, later)
end)
worked.Server.Model.FireAll(Instance.new("Model"))
worked.Client.Mixed.On(function(value) print(value) end)
worked.Server.Mixed.FireAll("text")
worked.Server.Mixed.FireAll(5)
worked.Client.Material.Fire(Enum.Material.Plastic)
worked.Client.Grid.Fire(Vector2int16.new(1, 2))
worked.Server.Grid.On(function(player, grid)
	local g: Vector2int16 = grid
	print(player, g)
end)
worked.Client.Tags.Fire({ red = true })
local r = worked.Client.Buy.Try({ item = "sword", qty = 1 })
if r.Ok then
	if r.Value.Ok then
		print(r.Value.Value.coins)
	else
		local e: "not-enough-coins" | "sold-out" = r.Value.Error
		print(e)
	end
else
	local e: Net.CallError = r.Error
	print(e)
end
worked.Server.Save.Handle(function(player, request, call)
	print(request.slot, call.Deadline)
end)
local lives: number = worked.Client.Lives.Get()
type Shape = Net.Infer<typeof(Net.T.Variant({ A = Net.T.U8 }))>
local s: Shape = { Type = "A", Value = 1 }
type Sent = Net.Input<typeof(Net.T.Struct({ part = Net.T.Instance.BasePart }))>
local sent: Sent = { part = Instance.new("Part") }
return { lives, s, sent }
