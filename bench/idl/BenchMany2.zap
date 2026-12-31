-- Zap 0.6.29 definition for the competitor benchmark, S11 Event051-Event100 (bench/README.md).
-- Regenerate: bench/tools/gen_idl.sh
-- The Up events' f32 is bounded to every finite f32 (Bench.zap explains); the Down events' stays bare.
--
-- S11 many event types: Event001..Event100, each (u16, f32) both ways. Zap events have one direction, so each
-- event is declared once per direction (EventNNNDown from the server, EventNNNUp from the client). The 100
-- events are two files of 50, this one and BenchMany1.zap, each with its own remote scope: all 200 in one
-- file generate a server module above the native code ceiling of one module, which then runs interpreted
-- (BenchWork.zap's header). Adapters/Zap.luau finds event N in file
-- ceil(N / 50).
opt server_output = "../generated/Zap/Many2/Server.luau"
opt client_output = "../generated/Zap/Many2/Client.luau"
opt types_output = "../generated/Zap/Many2/Types.luau"
opt remote_scope = "BENCH_ZAP_MANY2"
opt casing = "PascalCase"
opt yield_type = "yield"
opt write_checks = false

event Event051Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event051Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event052Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event052Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event053Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event053Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event054Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event054Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event055Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event055Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event056Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event056Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event057Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event057Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event058Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event058Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event059Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event059Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event060Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event060Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event061Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event061Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event062Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event062Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event063Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event063Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event064Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event064Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event065Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event065Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event066Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event066Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event067Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event067Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event068Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event068Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event069Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event069Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event070Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event070Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event071Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event071Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event072Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event072Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event073Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event073Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event074Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event074Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event075Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event075Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event076Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event076Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event077Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event077Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event078Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event078Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event079Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event079Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event080Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event080Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event081Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event081Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event082Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event082Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event083Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event083Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event084Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event084Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event085Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event085Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event086Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event086Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event087Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event087Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event088Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event088Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event089Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event089Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event090Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event090Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event091Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event091Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event092Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event092Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event093Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event093Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event094Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event094Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event095Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event095Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event096Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event096Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event097Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event097Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event098Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event098Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event099Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event099Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}

event Event100Down = {
    from: Server,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32),
}

event Event100Up = {
    from: Client,
    type: Reliable,
    call: SingleSync,
    data: (a: u16, b: f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)),
}
