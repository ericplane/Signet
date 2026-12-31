--!nonstrict
-- A client can pack consecutive records of one member. These checks cover what Fire
-- writes at each arity and when the direct writer must disarm.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local Lifecycle = require(Signet.Session.Lifecycle)
local ServerSession = require(Signet.Session.Server)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Tab = require(Signet.Sched.Tab)
local Slot = Tab.Slots
local t = Net.T
-- Only the checks on packed state require a build that supports packed runs.
local PACKS = Stream.Materialize ~= nil
local ArmedModule = Signet.Sched:FindFirstChild("Armed")

local track = Harness.Tracker()
afterEach(track.Cleanup)

local raised = { PerSecond = 65535, Burst = 65535 }
local RELAX = {
	Server = {
		Limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
		},
	},
}

local Bundle = Net.Define("IntegrationPackedFast", {
	Small = Net.ToServerArgs(function(_code: number, _val: number) end, { Hot = true, RateLimit = raised })(
		t.U8,
		t.F32
	),
	Other = Net.ToServerArgs(function(_code: number, _val: number) end, { Hot = true, RateLimit = raised })(
		t.U8,
		t.F32
	),
	Ping0 = Net.ToServer(t.None, { RateLimit = raised }),
	OneU16 = Net.ToServer(t.U16, { RateLimit = raised }),
	Tri = Net.ToServerArgs(function(_a: number, _b: number, _c: number) end, { RateLimit = raised })(
		t.U8,
		t.U16,
		t.F32
	),
	Quad = Net.ToServerArgs(function(_a: number, _b: number, _c: number, _d: number) end, { RateLimit = raised })(
		t.U8,
		t.U8,
		t.U16,
		t.F32
	),
	Flat2 = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 }), { RateLimit = raised }),
	FlatFlags = Net.ToServer(
		t.Struct({ pos = t.Vector3(), hp = t.U8, alive = t.Bool, sprinting = t.Bool }),
		{ RateLimit = raised }
	),
	Unrel = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 }), { Delivery = "Unreliable", RateLimit = raised }),
	Quiet = Net.ToServerArgs(function(_a: number, _b: number) end, { OnInvalid = "Drop", RateLimit = raised })(
		t.U8,
		t.F32
	),
})

-- The client waits on this call while its keys change. Its caller then fires an event.
local Series = Net.Define("IntegrationPackedSeries", {
	Ask = Net.Call(t.U8, t.U8, { RateLimit = raised }),
	Small = Net.ToServerArgs(function(_code: number, _val: number) end, { RateLimit = raised })(t.U8, t.F32),
	-- The first send that passes the initial checks creates the client's rate limit
	-- mirror.
	Limited = Net.ToServer(t.U8, { RateLimit = { PerSecond = 10, Burst = 10 } }),
})

local wideDefs = {}
for i = 1, 132 do
	wideDefs[string.format("W%03d", i)] = Net.ToServerArgs(function(_a: number, _b: number) end, {
		RateLimit = raised,
	})(t.U8, t.F32)
end
local Wide = Net.Define("IntegrationPackedWide", wideDefs)

-- Count the records held as bodies in the stream or in Sched/Tab.
local function packed(client): number
	local T, rel = client.Tab, client.Client.Rel
	if T[Slot.OWNER] then
		return (T[Slot.AT] - Tab.HEAD) / T[Slot.BODY]
	end
	return if rel._PackMs ~= nil then rel.Count else 0
end

describe("packed client runs and direct Fire", function()
	it("delivers exact counts and order across 1, 2, 4, 5, 20, 255, 256, 257 and 2-byte ids", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX, Defines = { Wide } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local CW = sim.AsOf(Wide, alice)
		local gotSmall, gotWide = {}, {}
		sim.Server.Small.On(function(_, a, b)
			table.insert(gotSmall, a)
			table.insert(gotSmall, b)
		end)
		sim.ServerOf(Wide).W132.On(function(_, a, b)
			table.insert(gotWide, a)
			table.insert(gotWide, b)
		end)
		for _, n in { 1, 2, 4, 5, 20, 255, 256, 257 } do
			table.clear(gotSmall)
			for i = 1, n do
				C.Small.Fire(i % 256, i * 0.25)
			end
			if n >= 2 and PACKS then
				expect(packed(client)).toBe(n)
			end
			sim.Step(6)
			expect(#gotSmall).toBe(n * 2)
			expect(gotSmall[1]).toBe(1)
			expect(gotSmall[n * 2 - 1]).toBe(n % 256)
			expect(gotSmall[n * 2]).toBe(n * 0.25)
		end
		-- W132 needs a two-byte wire ID.
		for _, n in { 1, 2, 3, 20, 256 } do
			table.clear(gotWide)
			for i = 1, n do
				CW.W132.Fire(i % 256, i * 0.5)
			end
			if PACKS and n >= 2 then
				expect(packed(client)).toBe(n)
			end
			sim.Step(6)
			expect(#gotWide).toBe(n * 2)
			expect(gotWide[n * 2]).toBe(n * 0.5)
		end
		expect(sim.Violations(alice)).toEqual({})
	end)

	it(
		"a packed frame is as long as the general drain's, a RUN 1 B shorter: 1 to 6 records, 1- and 2-byte ids",
		function()
			-- An outbound hook forces every send through the general path so we can
			-- compare R frame lengths with and without packing.
			local function lengths(hook: boolean): { number }
				local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX, Defines = { Wide } })
				local alice = sim.Players[1]
				local C, CW = sim.As(alice), sim.AsOf(Wide, alice)
				C.Small.Fire(0, 0)
				CW.W132.Fire(0, 0)
				sim.Step(2)
				local conn = if hook
					then sim.ClientNet(alice).Use({
						Name = "Pass",
						Outbound = function()
							return true
						end,
					})
					else nil
				local out = {}
				local transport = sim._ClientRuntime(alice).Transport
				local fire = transport.FireServer
				transport.FireServer = function(lane, frame, ...)
					if lane == "R" then
						table.insert(out, buffer.len(frame))
					end
					return fire(lane, frame, ...)
				end
				for k = 1, 6 do
					for i = 1, k do
						C.Small.Fire(i, 0.5)
					end
					sim.Step(1)
					for i = 1, k do
						CW.W132.Fire(i, 0.5)
					end
					sim.Step(1)
				end
				transport.FireServer = fire
				if conn ~= nil then
					conn:Disconnect()
				end
				return out
			end
			local folded = lengths(false)
			expect(#folded).toBe(12)
			local general = lengths(true)
			for k = 1, 6 do
				for idLen = 1, 2 do
					-- A RUN omits the count byte. The general drain folds records
					-- later, once a BATCH saves space despite its 3 bytes and ID.
					local i = 2 * k + idLen - 2
					general[i] -= if k * idLen > 2 + idLen then 1 else 0
				end
			end
			expect(folded).toEqual(general)
		end
	)

	it("handles partial drain followed by same-member and different-member appends", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local got = {}
		sim.Server.Small.On(function(_, a, b)
			table.insert(got, `S:{a}:{b}`)
		end)
		sim.Server.Other.On(function(_, a, b)
			table.insert(got, `O:{a}:{b}`)
		end)
		-- Arm both members before queuing the run.
		C.Small.Fire(0, 0)
		C.Other.Fire(0, 0)
		sim.Step(2)
		table.clear(got)
		-- Limit the mirror to one frame so 256 of the 300 records drain and 44 stay
		-- packed.
		for i = 1, 300 do
			C.Small.Fire(i % 256, i)
		end
		local rel = client.Client.Rel
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		if PACKS then
			expect(rel.Count).toBe(300)
		end
		local rFrames = client.Client.Mirror.RFrames
		local savedRate, savedCap = rFrames.Rate, rFrames.Cap
		rFrames.Rate, rFrames.Cap, rFrames.Tokens = 0, 1, 1
		require(Signet.Sched.Flush).Heartbeat(client, 1 / 30)
		rFrames.Rate, rFrames.Cap, rFrames.Tokens = savedRate, savedCap, savedCap
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		if PACKS then
			expect(rel.Count).toBe(44)
		end
		-- Append 5 more Small records to the partial run. The first of 2 Other records
		-- forces the stream to materialise it.
		for i = 301, 305 do
			C.Small.Fire(i % 256, i)
		end
		if PACKS then
			expect(rel.Count).toBe(49)
		end
		C.Other.Fire(9, 9.5)
		C.Other.Fire(10, 10.5)
		expect(rel._PackMs).toBeNil()
		sim.Step(6)
		expect(#got).toBe(307)
		expect(got[305]).toBe("S:49:305")
		expect(got[306]).toBe("O:9:9.5")
		expect(got[307]).toBe("O:10:10.5")
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("preserves packed runs on Shrink, purges on OnRevoke, and delivers them before a new handshake", function()
		local Granted = Net.Define("IntegrationPackedGranted", {
			Ping = Net.ToServerArgs(function(_a: number, _b: number) end, { RateLimit = raised })(t.U8, t.F32),
		}, { Audience = "Granted" })
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX, Defines = { Granted } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		sim.ServerNet.Server.Grant(alice, "IntegrationPackedGranted")
		sim.Step(4)
		local C = sim.As(alice)
		local CG = sim.AsOf(Granted, alice)
		local gotSmall, gotGranted = 0, 0
		sim.Server.Small.On(function()
			gotSmall += 1
		end)
		sim.ServerOf(Granted).Ping.On(function()
			gotGranted += 1
		end)
		C.Small.Fire(1, 1)
		CG.Ping.Fire(1, 1)
		sim.Step(2)
		gotSmall, gotGranted = 0, 0
		-- Shrinking the stream must preserve every queued event.
		for i = 1, 10 do
			C.Small.Fire(i, i)
		end
		local rel = client.Client.Rel
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		Stream.Shrink(rel, client.Clock.Now() + 60)
		expect(rel._PackMs).toBeNil()
		sim.Step(2)
		expect(gotSmall).toBe(10)
		-- Revoking the grant must prevent at least some of the 8 queued events from
		-- arriving.
		for i = 1, 8 do
			CG.Ping.Fire(i, i)
		end
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		sim.ServerNet.Server.Revoke(alice, "IntegrationPackedGranted")
		sim.Step(4)
		expect(gotGranted).toBeLessThan(8)
		-- Ask for a new handshake with six records packed. They leave under the old keys, so
		-- all of them arrive, and events under the new keys follow.
		local session = Harness.Session(sim, alice)
		local generation = session.Generation
		gotSmall = 0
		for i = 1, 6 do
			C.Small.Fire(i, i)
		end
		if PACKS then
			expect(rel._PackMs).never.toBeNil()
		end
		ServerSession.Rehello(Harness.Server(sim), session, 2)
		Harness.StepUntil(sim, function()
			return session.Generation ~= generation and session.State == "Est"
		end, 60, "the new handshake")
		expect(gotSmall).toBe(6)
		C.Small.Fire(7, 7)
		sim.Step(6)
		expect(gotSmall).toBe(7)
		expect(sim.Violations(alice)).toEqual({})
	end)

	it(
		"direct writers cover 0-arg, 1-arg, 3-arg, 4-arg, flat structs, unreliable, Debug.Tap, and invalid values",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local C = sim.As(alice)
			local counts = { p0 = 0, u16 = 0, tri = 0, quad = 0, flat2 = 0, flags = 0, unrel = 0, quiet = 0 }
			sim.Server.Ping0.On(function()
				counts.p0 += 1
			end)
			sim.Server.OneU16.On(function(_, v)
				if v == 40000 then
					counts.u16 += 1
				end
			end)
			sim.Server.Tri.On(function(_, a, b, c)
				if a == 7 and b == 900 and c == 1.5 then
					counts.tri += 1
				end
			end)
			sim.Server.Quad.On(function(_, a, b, c, d)
				if a == 1 and b == 2 and c == 300 and d == -2.5 then
					counts.quad += 1
				end
			end)
			sim.Server.Flat2.On(function(_, v)
				if v.a == 1234 and v.b == 0.5 then
					counts.flat2 += 1
				end
			end)
			sim.Server.FlatFlags.On(function(_, v)
				if v.hp == 75 and v.alive and not v.sprinting then
					counts.flags += 1
				end
			end)
			sim.Server.Unrel.On(function(_, v)
				if v.a == 42 and v.b == 2.25 then
					counts.unrel += 1
				end
			end)
			sim.Server.Quiet.On(function()
				counts.quiet += 1
			end)
			for _ = 1, 4 do
				C.Ping0.Fire()
				C.OneU16.Fire(40000)
				C.Tri.Fire(7, 900, 1.5)
				C.Quad.Fire(1, 2, 300, -2.5)
				C.Flat2.Fire({ a = 1234, b = 0.5 })
				C.FlatFlags.Fire({ pos = Vector3.new(1, 2, 3), hp = 75, alive = true, sprinting = false })
				C.Unrel.Fire({ a = 42, b = 2.25 })
			end
			-- The second valid send turns a single record into a run. Invalid sends
			-- during that change or later in the run must leave the queued events
			-- intact.
			local badTbl = setmetatable({}, {
				__idiv = function()
					return 1
				end,
			})
			C.Quiet.Fire(1, 1.0)
			C.Quiet.Fire(1, 0 / 0) -- NaN on the second send
			C.Quiet.Fire(2, 2.0) -- starts the run
			C.Quiet.Fire(300, 3.0) -- out of range
			C.Quiet.Fire(3, math.huge) -- positive infinity
			-- The table's metamethod must neither escape validation nor corrupt the
			-- run.
			C.Quiet.Fire(badTbl :: any, 4.0)
			C.Quiet.Fire(4, 4.0)
			-- An armed writer must still notice a newly installed Debug.Tap.
			local tapped = 0
			client.Debug.Tap = function()
				tapped += 1
			end
			C.Small.Fire(1, 1.0)
			C.Small.Fire(2, 2.0)
			client.Debug.Tap = nil
			expect(tapped).toBe(2)
			sim.Step(4)
			expect(counts).toEqual({ p0 = 4, u16 = 4, tri = 4, quad = 4, flat2 = 4, flags = 4, unrel = 4, quiet = 3 })
			expect(sim.Violations(alice)).toEqual({})
		end
	)
end)

describe("what disarms the direct send", function()
	it("RetainedFace: hot reload inside arming converter rejects subsequent calls on retained old face", function()
		local reloaded = false
		local clientRt: any = nil
		local ReloadV1 = Net.Define("IntegrationGateReload", {
			Old = Net.ToServer(t.Wrap(t.U8, function(v: number): number
				if not reloaded then
					reloaded = true
					local ReloadV2 = Net.Define("IntegrationGateReload", {
						Renamed = Net.ToServer(t.U16),
					})
					Runtime.Register(clientRt, Internal.BundleRecord(ReloadV2))
				end
				return v
			end, function(v: number): number
				return v
			end)),
		})
		local sim = track.Loopback(ReloadV1, { Mode = "Integrity" })
		local alice = sim.Players[1]
		clientRt = Harness.Client(sim, alice)
		local got = {}
		sim.Server.Old.On(function(_, v)
			table.insert(got, v)
		end)
		local oldFace = sim.As(alice).Old
		oldFace.Fire(17)
		expect(function()
			oldFace.Fire(23)
		end).toThrow("IntegrationGateReload.Old.Fire: IntegrationGateReload was reloaded without it")
		sim.Step(3)
		-- The old schema takes its pending records with it.
		expect({ got, #sim.Violations(alice) }).toEqual({ {}, 0 })
	end)

	it(
		"RetainedFace, direct: a face kept across a hot reload is refused, though its member had a direct writer",
		function()
			local ReloadV1 = Net.Define("IntegrationGateReloadDirect", {
				Old = Net.ToServer(t.U8),
			})
			local sim = track.Loopback(ReloadV1, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local clientRt = Harness.Client(sim, alice)
			local got = {}
			sim.Server.Old.On(function(_, v)
				table.insert(got, v)
			end)
			local oldFace = sim.As(alice).Old
			oldFace.Fire(17)
			oldFace.Fire(18)
			local ReloadV2 = Net.Define("IntegrationGateReloadDirect", {
				Renamed = Net.ToServer(t.U16),
			})
			Runtime.Register(clientRt, Internal.BundleRecord(ReloadV2))
			expect(function()
				oldFace.Fire(23)
			end).toThrow("was reloaded without it")
			sim.Step(3)
			expect({ got, #sim.Violations(alice) }).toEqual({ {}, 0 })
		end
	)

	it("HookChurn: transient outbound hook added and removed between calls keeps closure armed", function()
		local addVeto = false
		local clientNet: any = nil
		local vetoHits = 0
		local HookBundle = Net.Define("IntegrationGateHookChurn", {
			Msg = Net.ToServer(t.Wrap(t.U8, function(v: number): number
				if addVeto then
					addVeto = false
					clientNet.Use({
						Name = "LateVeto",
						Outbound = function()
							vetoHits += 1
							return false
						end,
					})
				end
				return v
			end, function(v: number): number
				return v
			end)),
		})
		local sim = track.Loopback(HookBundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		clientNet = sim.ClientNet(alice)
		clientNet.Use({
			Name = "InboundOnly",
			Inbound = function()
				return true
			end,
		})
		local got = {}
		sim.Server.Msg.On(function(_, v)
			table.insert(got, v)
		end)
		local C = sim.As(alice)
		C.Msg.Fire(1) -- arms the writer
		local conn = clientNet.Use({
			Name = "Transient",
			Outbound = function()
				return true
			end,
		})
		-- No Fire runs while the hook is connected.
		conn:Disconnect()
		addVeto = true
		-- The writer must stay armed so both 1 and 2 arrive with zero vetoes.
		C.Msg.Fire(2)
		sim.Step(3)
		expect(vetoHits).toBe(0)
		expect(got).toEqual({ 1, 2 })
	end)

	it("OwnerRecovery: failed owner declines without disarming and recovers after Lifecycle.Stop rollback", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local got = {}
		sim.Server.Small.On(function(_, a)
			table.insert(got, a)
		end)
		C.Small.Fire(1, 1.0)
		local ms = Runtime.Member(client, Internal.BundleRecord(Bundle).ByPath.Small)
		local armed = ms.Fast
		expect(armed).never.toBeNil()
		-- Reproduce the owner failure recorded by Lifecycle.
		client.Lifecycle.Owner = "Failed"
		(client :: any)._OwnerFailed = true
		if ArmedModule then
			require(ArmedModule).Open(client)
		end
		expect(function()
			C.Small.Fire(2, 2.0)
		end).toThrow("SECOND_COPY")
		expect(ms.Fast).toBe(armed) -- refusal leaves the writer armed
		-- Rolling back the failure must restore the gate.
		Lifecycle.Stop(client, true)
		if ArmedModule then
			expect((client :: any)._FastGate).toBe((client :: any)._FastEpoch)
		end
		expect(ms.Fast).toBe(armed)
		sim.Step(2)
		expect(got).toEqual({ 1 })
	end)

	it("RekeySeam: re-entrant Fire during newKeySeries clock read cannot re-arm old route", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		C.Small.Fire(1, 1.0)
		sim.Step(2)
		local fired = false
		local origNow = client.Clock.Now
		local rehelloSent = false
		client.Clock.Now = function()
			local tNow = origNow()
			if rehelloSent and not fired and client.Client.IdsC2S ~= nil then
				fired = true
				pcall(C.Small.Fire, 2, 2.0)
			end
			return tNow
		end
		rehelloSent = true
		ServerSession.Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		Harness.StepUntil(sim, function()
			return client.Client.IdsC2S == nil
		end, 60, "rehello seam")
		client.Clock.Now = origNow
		local relBefore = client.Client.Rel.Count
		local startupBefore = client.Client.Startup.Count
		C.Small.Fire(3, 3.0)
		expect(client.Client.Rel.Count).toBe(relBefore)
		expect(client.Client.Startup.Count).toBe(startupBefore + 1)
	end)
end)

describe("the gate's writers, driven by the library", function()
	it(
		"a second copy found while the client waits for its realm: once Lifecycle fails the owner, Fire throws",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = RELAX })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local C = sim.As(alice)
			local got = {}
			sim.Server.Small.On(function(_, a)
				table.insert(got, a)
			end)
			-- Lifecycle.Start leaves the default runtime waiting when it finds another
			-- copy's fresh stamp.
			local st, cpu = client.Lifecycle, client.Clock.Cpu
			st.Token, st.Owner, st.WaitSince = "mine", "Waiting", client.Clock.Now()
			client.Host.OwnerStamp("Client", `other|{cpu()}`)
			Lifecycle.RefreshOwner(client, client.Clock.Now())
			C.Small.Fire(1, 1.5)
			C.Small.Fire(2, 2.5)
			sim.Step(2)
			expect(got).toEqual({ 1, 2 })
			C.Small.Fire(3, 3.5)
			Harness.StepUntil(sim, function()
				client.Host.OwnerStamp("Client", `other|{cpu()}`)
				return st.Owner == "Failed"
			end, 900, "the owner fails")
			for i = 4, 5 do
				expect(function()
					C.Small.Fire(i, i + 0.5)
				end).toThrow("SECOND_COPY")
			end
			sim.Step(3)
			expect(got).toEqual({ 1, 2, 3 })
		end
	)

	for _, mode in { "Integrity", "Off" } do
		it(
			`a caller the rekey settles fires before the new series' Hello: the event leaves under the new keys ({mode})`,
			function()
				local sim = track.Loopback(Series, { Mode = mode, Config = RELAX })
				local alice = sim.Players[1]
				local C = sim.As(alice)
				local got = {}
				sim.Server.Small.On(function(_, a)
					table.insert(got, a)
				end)
				sim.Server.Ask.Handle(function(_, v)
					return v
				end)
				C.Small.Fire(1, 1.5)
				C.Small.Fire(2, 2.5)
				sim.Step(2)
				local box = {}
				sim.Spawn(function()
					box.Result = C.Ask.Try(7)
					C.Small.Fire(3, 3.5)
					C.Small.Fire(4, 4.5)
				end)
				expect(box.Result).toBeNil()
				local generation = Harness.Session(sim, alice).Generation
				ServerSession.Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
				Harness.StepUntil(sim, function()
					return Harness.Session(sim, alice).Generation > generation and #got == 4
				end, 300, "the events fired from the settled call")
				expect(box.Result.Ok).toBe(false)
				expect(got).toEqual({ 1, 2, 3, 4 })
				expect(sim.Violations(alice)).toEqual({})
			end
		)
	end

	-- An Actor or resimulation can prevent the first Fire from creating the rate limit
	-- mirror. The writer must wait for the next accepted send to create it before
	-- arming.
	for _, refusal in { "Actor", "Resimulation" } do
		local run = if refusal == "Actor" and not TestHost.IsLune then it.skip else it
		run(`the first Fire refused ({refusal}): the sends after it keep the RateLimit`, function()
			local sim = Harness.Resimulating(track.Loopback, Series, { Mode = "Integrity", Config = RELAX })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local C = sim.As(alice)
			local got = 0
			sim.Server.Limited.On(function()
				got += 1
			end)
			local ok
			if refusal == "Actor" then
				local Env = Internal.Env
				TestHost.Raw.SetActor(true)
				Env.Override(nil)
				ok = pcall(C.Limited.Fire, 1)
				TestHost.Raw.SetActor(false)
				Env.Override(nil)
			else
				local host = client.Host
				local resim = host.IsResimulating
				host.IsResimulating = function()
					return true
				end
				ok = pcall(C.Limited.Fire, 1)
				host.IsResimulating = resim
				expect(ok).toBe(true) -- silent drop
			end
			expect(got).toBe(0)
			for i = 1, 30 do
				C.Limited.Fire(i)
			end
			local ms = Runtime.Member(client, Internal.BundleRecord(Series).ByPath.Limited)
			expect(ms.Stats.Sent).toBe(10)
			sim.Step(3)
			expect(got).toBe(10)
			expect(sim.Violations(alice)).toEqual({})
		end)
	end

	it(
		"a runtime stopped from inside a Fire's own encode: the Fires after it throw, as before any was armed",
		function()
			local stopping = false
			local clientRt: any = nil
			local Stopper = Net.Define("IntegrationGateStopInEncode", {
				Msg = Net.ToServer(t.Wrap(t.U8, function(v: number): number
					if stopping then
						stopping = false
						Runtime.Stop(clientRt)
					end
					return v
				end, function(v: number): number
					return v
				end)),
			})
			local sim = track.Loopback(Stopper, { Mode = "Integrity" })
			local alice = sim.Players[1]
			clientRt = Harness.Client(sim, alice)
			local face = sim.As(alice).Msg
			-- The first Fire takes the general path and can arm the writer only after
			-- the send.
			stopping = true
			face.Fire(1)
			for i = 2, 3 do
				expect(function()
					face.Fire(i)
				end).toThrow("stopped runtime")
			end
			local ms = Runtime.Member(clientRt, Internal.BundleRecord(Stopper).ByPath.Msg)
			expect(ms.Stats.Sent).toBe(1)
		end
	)
end)
