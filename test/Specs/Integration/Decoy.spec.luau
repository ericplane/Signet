--!nonstrict
-- Decoys look like ordinary shared members. Only the server knows which ones
-- count as violations.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local DEFINE = "IntegrationDecoy"
local Bundle = Net.Define(DEFINE, {
	Ping = Net.ToServer(t.U8),
	GiveCash = Net.ToServer(t.U32),
	Grab = Net.ToServer(t.U8, { RateLimit = { PerSecond = 1, Burst = 1 } }),
	Shop = { Buy = Net.Call(t.U8, t.Bool) },
	Real = Net.Call(t.U8, t.Bool),
	Limited = Net.Call(t.U8, t.Bool, { RateLimit = { PerSecond = 10, Burst = 10 } }),
	Echo = Net.Duplex(t.U8),
	Score = Net.ToClient(t.U8),
	Lives = Net.Value(t.U8),
	Poll = Net.CallClient(t.U8, t.U8),
})

local Admin = Net.Define("IntegrationDecoyAdmin", {
	Steal = Net.ToServer(t.U8),
}, { Audience = "Granted" })

local Late = Net.Define("IntegrationDecoyLate", {
	Steal = Net.ToServer(t.U32),
	Typo = Net.ToServer(t.U8),
})
local lateRecord = Internal.BundleRecord(Late)

local Six = Net.Define("IntegrationDecoySix", {
	A = Net.ToServer(t.U8),
	B = Net.ToServer(t.U8),
	C = Net.ToServer(t.U8),
	D = Net.ToServer(t.U8),
	E = Net.ToServer(t.U8),
	F = Net.ToServer(t.U8),
})
local sixRecord = Internal.BundleRecord(Six)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

local function ofKind(list, kind)
	local out = {}
	for _, v in list do
		if v.Kind == kind then
			table.insert(out, v)
		end
	end
	return out
end

local function raised(fn): string
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

-- Every dispatched event and call passes through Net.Use, so the hook can
-- record their names.
local function spy(sim)
	local seen = {}
	sim.ServerNet.Use({
		Name = "DecoySpy",
		Inbound = function(context)
			table.insert(seen, context.Event)
			return true
		end,
	})
	return seen
end

local function definition(sim, path)
	return sim.Stats().Definitions[`{DEFINE}.{path}`]
end

describe("decoy members", function()
	it("an event decoy quarantines its first fire: Kind Decoy, the full name, nothing dispatched", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.GiveCash`)
		local seen = spy(sim)
		sim.Forge(alice, "GiveCash", 1000000)
		sim.Step()
		local reports = sim.Violations(alice)
		expect(kinds(reports)).toEqual({ "Decoy" })
		expect(reports[1].Severity).toBe("Critical")
		expect(reports[1].Event).toBe(`{DEFINE}.GiveCash`)
		expect(reports[1].Count).toBe(1)
		expect(reports[1].Quarantined).toBe(true)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
		expect(sim.ServerNet.Server.StatsFor(alice).Strikes.Decoy).toBe(1)
		expect(seen).toEqual({})
		local stats = sim.Stats()
		expect(stats.Security.Decoys).toBe(1)
		expect(stats.Security.Quarantines).toBe(1)
		expect(definition(sim, "GiveCash").Received).toBe(0)
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		sim.As(bob).Ping.Fire(1)
		sim.Step()
		expect(pings).toBe(1)
		expect(#sim.Violations(bob)).toBe(0)
	end)

	it("strikes an exploiter firing it through the required definitions module the same way", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		-- Only the client-to-server half of this Duplex member acts as a decoy.
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Echo`)
		sim.As(alice).Echo.Fire(7)
		sim.Step()
		expect(kinds(sim.Violations(alice))).toEqual({ "Decoy" })
		expect(sim.Violations(alice)[1].Event).toBe(`{DEFINE}.Echo`)
		-- The server can still send on a Duplex decoy.
		local got = {}
		local bob = sim.AddPlayer()
		sim.As(bob).Echo.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Echo.Fire(bob, 3)
		sim.Step()
		expect(got).toEqual({ 3 })
	end)

	it("a call decoy quarantines and is never answered: no handler, no reply", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Shop.Buy`)
		local seen = spy(sim)
		local forged = sim.Forge(alice, "Shop.Buy", 1)
		sim.Step()
		local reports = sim.Violations(alice)
		expect(kinds(reports)).toEqual({ "Decoy" })
		expect(reports[1].Event).toBe(`{DEFINE}.Shop.Buy`)
		expect(reports[1].Quarantined).toBe(true)
		-- An unmarked call without a Handle would get an answer after
		-- the five-second wait.
		sim.Run(6)
		expect(forged.Settled()).toBe(false)
		expect(seen).toEqual({})
		local rpc = definition(sim, "Shop.Buy").Rpc
		for field, n in rpc do
			expect(`{field}={n}`).toBe(`{field}=0`)
		end
		expect(sim.Stats().Security.Decoys).toBe(1)
	end)

	for _, case in { { "GiveCash", false }, { "Shop.Buy", true } } do
		local path, call = case[1], case[2]
		it(`quarantines under Policy "Report" too and kicks under "Kick" ({path})`, function()
			local report = track.Loopback(Bundle, { Config = { Server = { Policy = "Report" } } })
			local alice = report.Players[1]
			report.ServerNet.Server.MarkDecoy(`{DEFINE}.{path}`)
			report.Forge(alice, path, 1)
			report.Step()
			expect(kinds(report.Violations(alice))).toEqual({ "Decoy" })
			expect(report.ServerNet.Server.IsQuarantined(alice)).toBe(true)
			expect(report.Violations(alice)[1].Quarantined).toBe(true)

			local kick =
				track.Loopback(Bundle, { Players = 2, Config = { Server = { Policy = "Kick", KickMessage = "Bye" } } })
			local carol, dave = kick.Players[1], kick.Players[2]
			kick.ServerNet.Server.MarkDecoy(`{DEFINE}.{path}`)
			if call then
				kick.ForgeCall(carol, path, nil, 1)
			else
				kick.Forge(carol, path, 1)
			end
			kick.Step(3)
			expect(FakePlayer.KickMessage(carol)).toBe("Bye")
			expect(Harness.Server(kick).PlayerStates[carol]).toBeNil()
			expect(FakePlayer.KickMessage(dave)).toBeNil()
		end)
	end

	it("is struck before rate admission: a tiny RateLimit hides none of a burst of decoy fires", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Grab`)
		local frames = Harness.CaptureC2S(sim, alice, "R")
		for i = 1, 10 do
			-- With a burst of one and one token per second, ordinary admission would
			-- let only the first two through.
			sim.Forge(alice, "Grab", i)
		end
		sim.Step()
		-- All records share one frame, so quarantine on the first must
		-- leave the rest in place.
		expect(#frames).toBe(1)
		local security = sim.Stats().Security
		expect(security.Decoys).toBe(10)
		expect(Harness.PlayerState(sim, alice).Strikes.Decoy).toBe(10)
		expect(definition(sim, "Grab").Dropped.Rate).toBe(0)
		expect(ofKind(sim.Violations(alice), "EventRate")).toEqual({})
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
	end)

	it("a mark made before the define registers applies when it does", function()
		local sim = track.Loopback(Bundle, { Defines = {} })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		expect(server.DefinesByName.IntegrationDecoyLate).toBeNil()
		sim.ServerNet.Server.MarkDecoy("IntegrationDecoyLate.Steal")
		Runtime.Register(server, lateRecord)
		local client = Harness.Client(sim, alice)
		Runtime.Register(client, lateRecord)
		local face = Internal.Faces.Build(client, lateRecord, "Client")
		Harness.StepUntil(sim, function()
			return client.DefinesByName.IntegrationDecoyLate.Acked
		end, 120, "the late define is acked")
		local serverFace = Internal.Faces.Build(server, lateRecord, "Server")
		expect(raised(function()
			serverFace.Steal.On(function() end)
		end)).toContain("IntegrationDecoyLate.Steal is a decoy")
		face.Typo.Fire(1)
		sim.Step()
		expect(#sim.Violations(alice)).toBe(0)
		face.Steal.Fire(5)
		sim.Step()
		expect(kinds(sim.Violations(alice))).toEqual({ "Decoy" })
		expect(sim.Violations(alice)[1].Event).toBe("IntegrationDecoyLate.Steal")
	end)

	it("a stored mark the define cannot honour raises when the define registers", function()
		local sim = track.Loopback(Bundle, { Defines = {} })
		sim.ServerNet.Server.MarkDecoy("IntegrationDecoyLate.Stael")
		local server = Harness.Server(sim)
		local err = raised(function()
			Runtime.Register(server, lateRecord)
		end)
		expect(err).toContain("Decoy.spec")
		expect(err).toContain(
			[[Signet: Net.Server.MarkDecoy("IntegrationDecoyLate.Stael"): IntegrationDecoyLate has no member 'Stael' (did you mean 'Steal'?)]]
		)
	end)

	it("a bad stored mark never leaves the define's other decoys unarmed", function()
		local sim = track.Loopback(Bundle, { Defines = {} })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		-- Register walks pending marks in hash order. Include six valid paths and one
		-- typo before the define registers.
		for _, path in { "A", "B", "C", "D", "E", "F", "Nope" } do
			sim.ServerNet.Server.MarkDecoy(`IntegrationDecoySix.{path}`)
		end
		local err = raised(function()
			Runtime.Register(server, sixRecord)
		end)
		expect(err).toContain("Decoy.spec")
		expect(err).toContain("IntegrationDecoySix has no member 'Nope'")
		for _, ms in server.DefinesByName.IntegrationDecoySix.Members do
			expect(`{ms.FullName}={ms.Decoy}`).toBe(`{ms.FullName}=true`)
		end
		-- Each valid mark must count a strike when the client fires it.
		local client = Harness.Client(sim, alice)
		Runtime.Register(client, sixRecord)
		local face = Internal.Faces.Build(client, sixRecord, "Client")
		Harness.StepUntil(sim, function()
			return client.DefinesByName.IntegrationDecoySix.Acked
		end, 120, "the define is acked")
		face.F.Fire(1)
		sim.Step()
		expect(kinds(sim.Violations(alice))).toEqual({ "Decoy" })
		expect(sim.Violations(alice)[1].Event).toBe("IntegrationDecoySix.F")
	end)

	it("a mark whose define never registers is not armed and warns 10 s later, with a did-you-mean", function()
		local Log = require(ReplicatedStorage.Packages.Signet.Features.Log)
		Log.Reset() -- clear once-only logs from earlier simulations
		local logs = Harness.Logs()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		-- MarkDecoy cannot detect a typo in the define name at this point.
		sim.ServerNet.Server.MarkDecoy("IntegrationDecoi.GiveCash")
		sim.ServerNet.Server.MarkDecoy("IntegrationDecoyLate.Steal")
		sim.Run(5)
		Runtime.Register(Harness.Server(sim), lateRecord)
		expect(#logs.Find("DEFINE_NOT_REGISTERED")).toBe(0)
		sim.Run(6)
		local found = logs.Find("DEFINE_NOT_REGISTERED")
		logs.Stop()
		expect(#found).toBe(1)
		expect(found[1].Level).toBe("Warn")
		expect(found[1].Message).toBe(
			"Signet: Net.Server.MarkDecoy: no define named 'IntegrationDecoi' is registered on the server (did you mean "
				.. "'IntegrationDecoy'?), so its decoys are not armed. A decoy is armed once a server script requires "
				.. "its define module."
		)
		-- The warning matters because the intended decoy remains an ordinary member.
		sim.Forge(alice, "GiveCash", 5)
		sim.Step()
		expect(sim.Violations(alice)).toEqual({})
		expect(sim.Stats().Security.Decoys).toBe(0)
	end)

	it("looks exactly like an unmarked member from the client: same bytes, ids, manifest slot and faces", function()
		local function run(mark: boolean)
			local sim = track.Loopback(Bundle, { Manual = true, Seed = 11 })
			local alice = sim.Players[1]
			if mark then
				sim.ServerNet.Server.MarkDecoy(`{DEFINE}.GiveCash`)
				sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Shop.Buy`)
			end
			local captured = { H = Harness.CaptureS2C(sim, alice, "H"), R = Harness.CaptureS2C(sim, alice, "R") }
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "handshake")
			sim.Server.Score.Fire(alice, 3)
			sim.Step()
			local bytes = {}
			for lane, frames in captured do
				bytes[lane] = {}
				for _, frame in frames do
					table.insert(bytes[lane], buffer.tostring(frame))
				end
			end
			local client = Harness.Client(sim, alice)
			local ds = client.DefinesByName[DEFINE]
			local ids = {}
			for _, ms in ds.Members do
				ids[ms.FullName] = { ms.GlobalC2S or -1, ms.GlobalS2C or -1 }
			end
			local verbs = {}
			for verb in sim.As(alice).GiveCash do
				table.insert(verbs, verb)
			end
			for verb in sim.As(alice).Shop.Buy do
				table.insert(verbs, verb)
			end
			table.sort(verbs)
			return { Bytes = bytes, Ids = ids, Slot = ds.Slot, Verbs = verbs }
		end
		local marked, plain = run(true), run(false)
		expect(#marked.Bytes.H).toBeGreaterThan(0)
		expect(#marked.Bytes.R).toBeGreaterThan(0)
		expect(marked).toEqual(plain)
	end)

	it("never strikes honest clients that use the define's other members", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.GiveCash`)
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Shop.Buy`)
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Grab`)
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		sim.Server.Real.Handle(function(_, n)
			return n > 0
		end)
		local answers = 0
		for _ = 1, 120 do
			for _, player in sim.Players do
				sim.As(player).Ping.Fire(1)
				sim.Spawn(function()
					local result = sim.As(player).Real.Try(1)
					if result.Ok then
						answers += 1
					end
				end)
			end
			Harness.Frames(sim, 1)
		end
		sim.Step()
		expect(pings).toBe(240)
		expect(answers).toBeGreaterThan(0)
		for _, player in sim.Players do
			expect(sim.Violations(player)).toEqual({})
			expect(sim.ServerNet.Server.IsQuarantined(player)).toBe(false)
		end
		expect(sim.Stats().Security.Decoys).toBe(0)
	end)

	it("refuses members that cannot be decoys, on the caller's line", function()
		local sim = track.Loopback(Bundle, { Defines = { Admin } })
		local mark = sim.ServerNet.Server.MarkDecoy
		local function refuses(path, text)
			local err = raised(function()
				mark(path)
			end)
			expect(err).toContain("Decoy.spec")
			expect(err).toContain(text)
		end
		refuses(`{DEFINE}.Score`, "it is a ToClient, which a client cannot send, so it baits no one")
		refuses(`{DEFINE}.Lives`, "it is a Value, which a client cannot send")
		refuses(`{DEFINE}.Poll`, "it is a CallClient, which a client cannot send")
		refuses("IntegrationDecoyAdmin.Steal", 'IntegrationDecoyAdmin has Audience "Granted"')
		refuses(`{DEFINE}.GiveCahs`, `{DEFINE} has no member 'GiveCahs' (did you mean 'GiveCash'?)`)
		refuses(DEFINE, "path must be a member's full name")
		refuses(5, 'Net.Server.MarkDecoy expects a member\'s full name ("Admin.GiveCash"), got number 5')
		sim.Server.Ping.On(function() end)
		refuses(`{DEFINE}.Ping`, "it already has a listener, guard or handler")
		sim.Server.Real.Handle(function()
			return true
		end)
		refuses(`{DEFINE}.Real`, "it already has a listener, guard or handler")
		expect(raised(function()
			sim.ClientNet(sim.Players[1]).Server.MarkDecoy(`{DEFINE}.GiveCash`)
		end)).toContain("Signet: Net.Server.MarkDecoy is server-only; this code runs on the client.")
		-- Marking a valid path twice must have the same effect as marking it once.
		mark(`{DEFINE}.GiveCash`)
		mark(`{DEFINE}.GiveCash`)
	end)

	it("refuses every receive verb on a decoy's server face, on the caller's line", function()
		local sim = track.Loopback(Bundle)
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.GiveCash`)
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Shop.Buy`)
		local face = sim.Server
		local attempts = {
			On = function()
				face.GiveCash.On(function() end)
			end,
			Once = function()
				face.GiveCash.Once(function() end)
			end,
			Wait = function()
				face.GiveCash.Wait()
			end,
			Guard = function()
				face.GiveCash.Guard(function()
					return true
				end)
			end,
			Iter = function()
				Net.Iter(face.GiveCash)
			end,
		}
		for verb, attempt in attempts do
			local err = raised(attempt)
			expect(err).toContain("Decoy.spec")
			expect(err).toContain(`{DEFINE}.GiveCash.{verb}: {DEFINE}.GiveCash is a decoy (Net.Server.MarkDecoy)`)
		end
		local err = raised(function()
			face.Shop.Buy.Handle(function()
				return true
			end)
		end)
		expect(err).toContain("Decoy.spec")
		expect(err).toContain(`{DEFINE}.Shop.Buy.Handle: {DEFINE}.Shop.Buy is a decoy`)
		expect(raised(function()
			face.Shop.Buy.Guard(function()
				return true
			end)
		end)).toContain(`{DEFINE}.Shop.Buy.Guard: {DEFINE}.Shop.Buy is a decoy`)
	end)
end)

describe("call-rate strikes (RpcRate)", function()
	it("forged calls above 2x the declared rate for 5 s strike RpcRate (low), never quarantine", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Limited.Handle(function(_, n)
			return n > 0
		end)
		-- One call per frame gives 60 per second, six times the limit of 10. Every
		-- second exceeds the threshold of twice the limit.
		for frame = 1, 60 * 7 do
			sim.Forge(alice, "Limited", 1)
			Harness.Frames(sim, 1)
			if frame == 60 * 4 then
				-- The rate must stay above twice the limit for five seconds first.
				expect(ofKind(sim.Violations(alice), "RpcRate")).toEqual({})
			end
		end
		local strikes = ofKind(sim.Violations(alice), "RpcRate")
		expect(#strikes).toBeGreaterThan(0)
		expect(strikes[1].Severity).toBe("Low")
		expect(strikes[1].Quarantined).toBe(false)
		expect(Harness.PlayerState(sim, alice).Strikes.RpcRate).toBeGreaterThan(0)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
		expect(definition(sim, "Limited").Dropped.Rate).toBeGreaterThan(0)
	end)

	it("an honest client calling at its limit is refused locally and never struck", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Limited.Handle(function(_, n)
			return n > 0
		end)
		local ok, limited = 0, 0
		for _ = 1, 60 * 8 do
			for _ = 1, 3 do
				sim.Spawn(function()
					local result = sim.As(alice).Limited.Try(1)
					if result.Ok then
						ok += 1
					elseif result.Error == "RateLimited" then
						limited += 1
					end
				end)
			end
			Harness.Frames(sim, 1)
		end
		sim.Step()
		-- About 10 calls per second should get through.
		expect(ok).toBeGreaterThan(60)
		-- The client's mirror refuses the excess before sending.
		expect(limited).toBeGreaterThan(0)
		expect(sim.Violations(alice)).toEqual({})
		expect(definition(sim, "Limited").Dropped.Rate).toBe(0)
	end)
end)
