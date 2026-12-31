-- Zap 0.6.29 definition for the competitor benchmark, S11 Event001-Event050 (bench/README.md).
-- Regenerate: bench/tools/gen_idl.sh
-- The Up events' f32 is bounded to every finite f32 (Bench.zap explains); the Down events' stays bare.
--
-- S11 many event types: Event001..Event100, each (u16, f32) both ways. Zap events have one direction, so each
-- event is declared once per direction (EventNNNDown from the server, EventNNNUp from the client). The 100
-- events are two files of 50, this one and BenchMany2.zap, each with its own remote scope: all 200 in one
-- file generate a server module above the native code ceiling of one module, which then runs interpreted
-- (BenchWork.zap's header). Adapters/Zap.luau finds event N in file
-- ceil(N / 50).
opt server_output = "../generated/Zap/Many1/Server.luau"
opt client_output = "../generated/Zap/Many1/Client.luau"
opt types_output = "../generated/Zap/Many1/Types.luau"
opt remote_scope = "BENCH_ZAP_MANY1"
opt casing = "PascalCase"
opt yield_type = "yield"
opt write_checks = false

event Event001Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event001Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event002Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event002Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event003Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event003Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event004Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event004Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event005Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event005Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event006Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event006Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event007Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event007Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event008Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event008Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event009Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event009Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event010Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event010Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event011Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event011Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event012Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event012Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event013Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event013Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event014Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event014Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event015Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event015Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event016Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event016Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event017Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event017Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event018Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event018Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event019Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event019Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event020Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event020Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event021Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event021Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event022Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event022Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event023Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event023Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event024Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event024Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event025Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event025Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event026Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event026Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event027Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event027Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event028Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event028Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event029Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event029Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event030Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event030Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event031Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event031Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event032Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event032Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event033Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event033Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event034Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event034Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event035Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event035Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event036Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event036Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event037Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event037Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event038Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event038Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event039Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event039Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event040Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event040Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event041Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event041Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event042Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event042Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event043Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event043Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event044Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event044Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event045Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event045Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event046Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event046Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event047Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event047Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event048Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event048Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event049Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event049Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event050Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event050Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}
