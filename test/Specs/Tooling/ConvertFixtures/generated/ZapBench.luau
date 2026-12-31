--!strict
-- Converted by `signet convert --from zap` from bench/idl/Bench.zap.
-- Review ZapBench.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Entity = {
	alive = t.Bool,
	crouching = t.Bool,
	grounded = t.Bool,
	hp = t.U8,
	id = t.U16,
	pos = t.Vector3(),
	rot = t.Vector3(),
	sprinting = t.Bool,
}
local Mixed = {
	guild = t.Optional({
		motto = t.Optional(t.String(256)),
		name = t.String(128),
		rank = t.U8,
	}),
	lastMessage = t.Optional(t.String(512)),
	level = t.U16,
	name = t.String(128),
	settings = {
		language = t.Optional(t.String(64)),
		sensitivity = t.F32,
		volume = t.U8,
	},
	title = t.Optional(t.String(128)),
}

return Net.Define("ZapBench", {
	Entities = Net.ToClient(t.Array(Entity, 128)),
	Bools = Net.ToClient(t.Array(t.Bool, 1024)),
	MixedDown = Net.ToClient(Mixed),
	MixedUp = Net.ToServer(Mixed, { RateLimit = "Default" }),
	Small = Net.ToServerArgs(function(code: number, value: number) end, { RateLimit = "Default" })(t.U8, t.F32),
	Echo = Net.Call(t.U32, t.U32, { RateLimit = "Rpc" }),
})
