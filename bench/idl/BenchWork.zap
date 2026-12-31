-- Zap 0.6.29 definition for the competitor benchmark, S9-S10 (bench/README.md).
-- Regenerate: bench/tools/gen_idl.sh
--
-- A second Zap file (own remote scope, generated into generated/Zap/Work), so that
-- S9-S11 leave the decode of S1-S8 alone. Zap numbers events in hash order and decodes
-- with one if/elseif chain per file: in a single file, S11's 200 events move Entities,
-- Bools and Echo from the first 4 branches to about the 105th, which changes S1-S8's
-- client decode CPU. Splitting events over several files is a normal Zap layout
-- (remote_scope keeps the remotes apart).
--
-- S11 is two more files, BenchMany1.zap and BenchMany2.zap (generated/Zap/Many1 and
-- Many2): with it, this file's generated server is over the native code ceiling of one
-- module and runs interpreted. Roblox compiles a --!native module's whole native code
-- into one block of its code allocator, so a module over that block never compiles
-- natively, whatever else is loaded. Every generated module stays at or under 85 % of
-- it (bench/tests/test_native_size.luau).
opt server_output = "../generated/Zap/Work/Server.luau"
opt client_output = "../generated/Zap/Work/Client.luau"
opt types_output = "../generated/Zap/Work/Types.luau"
opt remote_scope = "BENCH_ZAP_WORK"
opt casing = "PascalCase"
opt yield_type = "yield"
opt write_checks = false

-- S9 large payloads (Config.InventoryItems / UploadItems; the lists are capped at 4096 down and 1024 up)
type Item = struct {
    id: u16,
    count: u16,
    name: string.utf8(..16),
    rarity: u8,
    equipped: boolean,
}

event Inventory = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: struct {
        rev: u16,
        gold: u32,
        items: Item[..4096],
    },
}

event Upload = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: struct {
        rev: u16,
        gold: u32,
        items: Item[..1024],
    },
}

-- S10 Instance references (any Instance class: the targets are parts and players)
type TargetState = struct {
    target: Instance,
    hp: u8,
    pos: vector,
}

event Targets = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: TargetState[..32],
}

event Hit = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (target: Instance, pos: vector, normal: vector, weapon: u8),
}
