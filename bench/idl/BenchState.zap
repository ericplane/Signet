-- Zap 0.6.29 definition for the competitor benchmark, S12 state sync (bench/README.md, Shared/StateSync).
-- Regenerate: bench/tools/gen_idl.sh
--
-- A third Zap file (own remote scope, generated into generated/Zap/State), for the reason BenchWork.zap gives: Zap
-- numbers events in hash order and decodes with one if/elseif chain per file, so these events in Bench.zap or
-- BenchWork.zap would move the S1-S11 events' branches and change their decode CPU. Crowd: entities' newest states,
-- Unreliable (Zap's lane for state that a newer value replaces; yaw f32: Zap 0.6 has no f16). Zap sends every
-- unreliable fire as its own engine call, so the adapter packs up to 40 states per fire (1 + 40 x 20 = 801 B, under
-- the engine's 1,000 B unreliable limit) instead of one call per entity. Records / Snapshot: the keyed records' change
-- list and the whole table for a (re)joining player, Reliable (keyed state must arrive, in order). Changes are capped
-- at 256 records, a snapshot at 4,096.
opt server_output = "../generated/Zap/State/Server.luau"
opt client_output = "../generated/Zap/State/Client.luau"
opt types_output = "../generated/Zap/State/Types.luau"
opt remote_scope = "BENCH_ZAP_STATE"
opt casing = "PascalCase"
opt yield_type = "yield"
opt write_checks = false

type KeyedRecord = struct {
    id: u16,
    count: u16,
    level: u8,
    equipped: boolean,
}

type CrowdState = struct {
    id: u16,
    seq: u16,
    pos: vector,
    yaw: f32,
}

event Crowd = {
    from: Server,
    type: Unreliable,
    call: SingleSync,
    data: CrowdState[..40],
}

event Records = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: KeyedRecord[..256],
}

event Snapshot = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: KeyedRecord[..4096],
}
