-- Zap 0.6.29 definition for the competitor benchmark (bench/README.md).
-- Regenerate: bench/tools/gen_idl.sh
-- Every f32 the server reads from clients (Small, Mixed's sensitivity, S11's Up events) is bounded to every finite f32,
-- as bench/README.md asks ("Fairness rules"): Zap's range checks refuse NaN (`assert(x >= min)`), and the bytes sent
-- are the same. A ranged vector component compiles to a check of the whole vector, so Hit's vectors stay bare.
-- write_checks is off, as Zap's options page says for production; the server's readers still check what clients
-- send (the bounds above and the UTF-8 strings).
opt server_output = "../generated/Zap/Server.luau"
opt client_output = "../generated/Zap/Client.luau"
opt types_output = "../generated/Zap/Types.luau"
opt remote_scope = "BENCH_ZAP"
opt casing = "PascalCase"
opt yield_type = "yield"
opt write_checks = false

type Entity = struct {
    id: u16,
    pos: vector,
    rot: vector,
    hp: u8,
    alive: boolean,
    crouching: boolean,
    sprinting: boolean,
    grounded: boolean,
}

type Mixed = struct {
    name: string.utf8(..32),
    title: string.utf8(..32)?,
    level: u16,
    guild: struct {
        name: string.utf8(..32),
        rank: u8,
        motto: string.utf8(..64)?,
    }?,
    settings: struct {
        volume: u8,
        sensitivity: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440),
        language: string.utf8(..16)?,
    },
    lastMessage: string.utf8(..128)?,
}

event Entities = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: Entity[..128],
}

-- S4: a boolean[..n] is a byte each and the eight of a boolean[8] share one, so the adapter sends the list in eights
-- (as Packet's)
type Bools8 = boolean[8]

event Bools = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: Bools8[..128],
}

event MixedDown = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: Mixed,
}

event MixedUp = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: Mixed,
}

event Small = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (code: u8, value: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

funct Echo = {
    call: Sync,
    args: u32,
    rets: u32,
}
