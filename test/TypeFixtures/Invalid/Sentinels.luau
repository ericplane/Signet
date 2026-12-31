--!strict
-- Line-precise sentinels for the PascalCase surface. `-- ERR` lines must error; every other line must be clean.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
local Combat = require(ReplicatedStorage.Shared.Net.Combat)
local Shop = require(ReplicatedStorage.Shared.Net.Shop)
local part = Instance.new("Part")

-- The exported faces retain their payload types.
Combat.Client.Hit.Fire({ target = workspace, weapon = "sword", charge = 0.5, crit = false }) -- ERR not a BasePart
Combat.Client.Hit.Fire({ target = part, weapon = "axe", charge = 0.5, crit = false }) -- ERR not a weapon
Combat.Server.Hit.Fire(somePlayer, {}) -- ERR wrong realm
Combat.Client.Effect.On(function(name: number, at) end) -- ERR tuple param type
Combat.Server.Effect.FireAll(5, Vector3.zero) -- ERR tuple arg type
Combat.Server.Round.Set({ phase = "pause", endsAt = 0 }) -- ERR not a phase
Shop.Client.Buy.Invoke({ item = "x", qty = 1 }) -- ERR item is t.U16
local r = Shop.Client.Catalog.Try()
local v = r.Value -- ERR must narrow on Ok first

-- curried tuple constructors: codec/signature mismatches are eager and land on the line
local A = Net.ToServerArgs(function(position: Vector3, speed: number) end)(t.Vector3(), t.String(8)) -- ERR codec vs signature
local B = Net.ToServerArgs(function(position: Vector3) end)(t.Vector3(), t.F32) -- ERR extra codec
local C = Net.ToServerArgs(function(position: Vector3, speed: number) end)(t.Vector3()) -- ERR missing codec
local D = Net.ToServerArgs(function(position: Vector3) end, { Delivery = "Lastest" })(t.Vector3()) -- ERR bad option literal
local E = Net.CallArgs(function(item: string) end, { Timeout = "5" })(t.Bool, t.String(8)) -- ERR CallOptions are typed
local F = Net.CallArgs(function(item: string) end)(t.Bool, t.String(8))
local defs = Net.Define("TupleCalls", { F = F })
defs.Client.F.Invoke(5) -- ERR request arg type
defs.Server.F.Handle(function(player, item) return "yes" end) -- ERR response is t.Bool

-- handlers: no `return nil` needed for t.None / t.Optional responses; required responses still checked
local calls = Net.Define("Calls", {
	Save = Net.Call({ slot = t.U8 }, t.None),
	Maybe = Net.Call(t.None, t.Optional(t.U8)),
	Need = Net.Call(t.None, t.U8),
	Ask = Net.CallClient(t.String(8), t.None),
})
calls.Server.Save.Handle(function(player, request)
	print(player, request.slot)
end)
calls.Server.Maybe.Handle(function(player)
	if player.UserId > 0 then
		return 1
	end
end)
calls.Server.Need.Handle(function(player) return "x" end) -- ERR wrong response type
calls.Client.Ask.Handle(function(question) print(question) end)

-- A typo must leave the other members of the define typed.
local bad = Net.Define("Bad", {
	Typo = Net.ToSever({ damage = t.U16 }), -- ERR misspelled constructor
	Good = Net.ToServer({ damage = t.U16 }),
	Pos = Net.ToClient(t.Array(t.Struct({ id = t.U8, yaw = t.Angel }), 32)), -- ERR misspelled codec
})
bad.Client.Good.Fire({ damage = 1 })
bad.Client.Good.Fire({ damage = "x" }) -- ERR Good stays typed

-- objects use colon calls
local conn = Combat.Client.Damaged.On(function(hit) print(hit.amount) end)
conn:Disconnect()
conn.Disconnect() -- ERR dot call on a colon method
local g = Net.Group("G")
g:Add(somePlayer)
g.Add(somePlayer) -- ERR dot call on a colon method

-- values: Default is checked at Net.Define at runtime; the schema's zero value needs no default
local vals = Net.Define("Vals", {
	Lives = Net.Value(t.Int(0, 9), { Default = 3 }),
	Phase = Net.Value(t.Enum("lobby", "play")),
})
vals.Server.Phase.Set("play")
vals.Server.Phase.Set("pause") -- ERR not a phase

-- typos on the library surface
local _a = Net.ToSever -- ERR typo
local _b = Net.T.U61 -- ERR typo
local _c = Net.Itr -- ERR typo
local _d = Net.Server.OnViolaton -- ERR typo
local _e = Net.Server.Decoy -- ERR no Decoy: a decoy is a shared member marked with Net.Server.MarkDecoy(path)
Net.Server.MarkDecoy(Combat.Server.Hit) -- ERR MarkDecoy takes the member's full name ("Combat.Hit"), not its face
local _f = Net.DuplexArgs -- ERR not in v1
local _g = Net.With -- ERR replaced by options in the curried first call
local _h = Net.T.Inst -- ERR the any-instance codec is t.AnyInstance
Net.Configure({ Profile = { Mode = "Fast" } }) -- ERR not a mode
Net.Configure({ Profile = { Mode = "Full" } }) -- ERR not a Mode: "Integrity" | "Off"
Net.Configure({ Server = { GuardStrike = "High" } }) -- ERR "None" | "Low"

-- Only PascalCase names are public.
local _i = Net.toServer -- ERR old spelling
local _j = Net.t -- ERR old spelling (Net.T)
local _k = Net.T.u8 -- ERR old spelling (t.U8)
local _l = Net.T.Enum.Material -- ERR Roblox enums moved to t.EnumItem
Net.ToServer(t.U8, { Delivery = "latest" }) -- ERR enum values are PascalCase
local ok1 = r.ok -- ERR result fields are PascalCase
Net.Server.OnViolation(function(player, violation) print(violation.severity) end) -- ERR violation fields are PascalCase
Combat.Server.Hit.Guard(function(player, hit, ctx) return ctx.now > 0 end) -- ERR GuardContext fields are PascalCase
Combat.Server.Hit.Guard(function(player, hit, ctx) return ctx.Now > 0, "too early" end)
Combat.Server.Hit.Guard(function(player, hit, ctx) return false, 5 end) -- ERR a guard's reason is a string
Shop.Server.Buy.Guard(function(player, request) return false, 5 end) -- ERR a call guard's reason is a string
defs.Server.F.Guard(function(player, item) return #item > 0, "no item" end)
defs.Server.F.Guard(function(player, item) return false, 5 end) -- ERR a tuple guard's reason is a string
local _m: Net.Value<typeof(t.U8)> = 1 -- ERR the receiver type is Net.Infer<S>
local shapeDefs = Net.Define("Shapes", { S = Net.ToClient(t.Variant({ A = t.U8 })) })
shapeDefs.Client.S.On(function(s) print(s.type) end) -- ERR variant fields are Type / Value
local _q: Net.CallError = "timeout" -- ERR CallError values are PascalCase
Net.Use({ name = "x" }) -- ERR Middleware fields are PascalCase
local _n: Net.ViolationKind = "range" -- ERR ViolationKind values are PascalCase
local _o: Net.Severity = "high" -- ERR Severity values are PascalCase
Shop.Client.Buy.Try({ item = 1, qty = 1 }, { key = "k" }) -- ERR? InvokeOptions keys are PascalCase (extra keys pass width subtyping; runtime throws)

-- SignetTest takes its types from the Signet next to it
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local sim = SignetTest.Loopback(Combat, { Players = 1 })
local alice = sim.Players[1]
sim.As(alice).Hit.Fire({ target = part, weapon = "axe", charge = 0, crit = false }) -- ERR sim client faces are typed
sim.Server.Hit.Fire(alice, {}) -- ERR sim server faces are realm-projected
print(sim.Violations(alice)[1].kind) -- ERR Violation fields are PascalCase
sim.as(alice) -- ERR sim fields are PascalCase
SignetTest.Loopback(Combat, { players = 2, Seed = "7" }) -- ERR LoopbackOptions are typed
sim.AsOf(Shop, alice).Buy.Fire({ item = 1, qty = 1 }) -- ERR sim.AsOf faces are the bundle's typed client face
sim.ServerOf(Shop).Stock.On(function() end) -- ERR sim.ServerOf faces are realm-projected

-- FireAllEach accepts a list of payloads. Patch accepts a map of changed entries.
local state = Net.Define("State", {
	Unit = Net.ToClient({ id = t.U16, hp = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Bag = Net.Value(t.Map(t.U32, t.Struct({ count = t.U16 }), 64), { Delta = true }),
})
state.Server.Unit.FireAllEach({ { id = 1, hp = 2 } })
state.Server.Unit.FireAllEach({ { id = 1, hp = "x" } }) -- ERR hp is t.U8
state.Client.Unit.FireAllEach({}) -- ERR server only
state.Server.Bag.Patch({ [1] = { count = 2 } }, { 3 })
state.Server.Bag.Patch({ [1] = { count = "x" } }) -- ERR count is t.U16
state.Client.Bag.Patch({}) -- ERR server only
return { A, B, C, D, E, v, ok1 }
