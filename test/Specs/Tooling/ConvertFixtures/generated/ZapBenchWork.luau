--!strict
-- Converted by `signet convert --from zap` from bench/idl/BenchWork.zap.
-- Review ZapBenchWork.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Item = {
	count = t.U16,
	equipped = t.Bool,
	id = t.U16,
	name = t.String(32),
	rarity = t.U8,
}
local TargetState = {
	hp = t.U8,
	pos = t.Vector3(),
	target = t.AnyInstance,
}

return Net.Define("ZapBenchWork", {
	Inventory = Net.ToClient({
		gold = t.U32,
		items = t.Array(Item, 4096),
		rev = t.U16,
	}),
	Upload = Net.ToServer({
		gold = t.U32,
		items = t.Array(Item, 419),
		rev = t.U16,
	}, { RateLimit = "Default" }),
	Targets = Net.ToClient(t.Array(TargetState, 32)),
	Hit = Net.ToServerArgs(function(target: Instance, pos: Vector3, normal: Vector3, weapon: number) end, { RateLimit = "Default" })(t.AnyInstance, t.Vector3(), t.Vector3(), t.U8),
})
