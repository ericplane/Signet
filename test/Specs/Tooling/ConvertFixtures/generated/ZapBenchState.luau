--!strict
-- Converted by `signet convert --from zap` from bench/idl/BenchState.zap.
-- Review ZapBenchState.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local KeyedRecord = {
	count = t.U16,
	equipped = t.Bool,
	id = t.U16,
	level = t.U8,
}
local CrowdState = {
	id = t.U16,
	pos = t.Vector3(),
	seq = t.U16,
	yaw = t.F32,
}

return Net.Define("ZapBenchState", {
	Crowd = Net.ToClient(t.Array(CrowdState, 40), { Delivery = "Unreliable" }),
	Records = Net.ToClient(t.Array(KeyedRecord, 256)),
	Snapshot = Net.ToClient(t.Array(KeyedRecord, 4096)),
})
