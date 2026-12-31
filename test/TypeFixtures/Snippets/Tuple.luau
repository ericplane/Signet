--!strict
-- Checks curried tuple signatures inside a define.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
-- The types of SignetGuards use this word themselves.
local role = t.Wrap(t.U8, function(_name: "guard"): number
	return 1
end, function(_id: number): "guard"
	return "guard"
end)
local defs = Net.Define("Tuple", {
	Role = Net.CallArgs(function(id: number) end)(role, t.U8),
	Move = Net.ToServerArgs(function(position: Vector3, speed: number, sprinting: boolean) end, { Delivery = "Latest" })(
		t.Vector3(), t.F32, t.Bool
	),
	Sell = Net.CallArgs(function(item: string, qty: number) end, { Timeout = 5 })(t.Bool, t.String(32), t.U8),
	Effect = Net.ToClientArgs(function(name: string, at: Vector3) end)(t.String(24), t.Vector3(t.F16)),
})
local root: BasePart = Instance.new("Part")
defs.Client.Move.Fire(root.Position, 16, true)
defs.Server.Move.On(function(player, position, speed, sprinting) print(player, position, speed, sprinting) end)
defs.Server.Move.Guard(function(player, position, speed, sprinting) return speed < 32 end)
defs.Server.Move.Guard(function(player, position, speed)
	if speed >= 32 then
		return false, "too fast"
	end
	return true
end)
local sold: boolean = defs.Client.Sell.Invoke("sword", 2)
defs.Server.Sell.Handle(function(player, item, qty)
	return item == "sword" and qty < 10
end)
defs.Server.Role.Handle(function(_player, _id): "guard"
	return "guard"
end)
local r = defs.Client.Sell.Try("sword", 1)
if r.Ok then
	local b: boolean = r.Value
	print(b)
end
defs.Server.Effect.FireAll("spark", root.Position)
defs.Server.Effect.Fire(somePlayer, "spark", root.Position)
defs.Client.Effect.On(function(name, at)
	local n: string, a: Vector3 = name, at
	print(n, a)
end)
return { defs, sold }
