--!nonstrict
-- When only one member sends for two flushes, its tab lets it write directly to the
-- reliable buffer and defer the charge. Run the same random sends on a client without
-- tabs whose flush thread handles every Heartbeat. Compare frames, timing and balances.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Net = require(ReplicatedStorage.Packages.Signet)
local Signet = ReplicatedStorage.Packages.Signet
local Bucket = require(Signet.Gate.Bucket)
local Flush = require(Signet.Sched.Flush)
local Phase = require(Signet.Sched.Phase)
local Stream = require(Signet.Sched.Stream)
local Tab = require(Signet.Sched.Tab)
local Wake = require(Signet.Sched.Wake)
local Hook = require(Signet.Debug.Hook)
local Lifecycle = require(Signet.Session.Lifecycle)
local SessionClient = require(Signet.Session.Client)

local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T
local Slot = Harness.Slot
local Caps = Net._Internal.Defaults.Caps

local RAISED = { RateLimit = { PerSecond = 3000, Burst = 4000 } }
local function pair(_a: number, _b: number) end
local function same(v)
	return v
end
local Bundle = Net.Define("ClientTab", {
	Small = Net.ToServerArgs(pair, { Hot = true, RateLimit = RAISED.RateLimit })(t.U8, t.F32),
	Pair = Net.ToServer(t.Struct({ a = t.U16, b = t.F32 }), RAISED),
	Vec = Net.ToServer(t.Struct({ x = t.F32, y = t.F32, z = t.F32 }), RAISED),
	Tick = Net.ToServer(t.U8, { RateLimit = { PerSecond = 40, Burst = 6 } }),
	Costly = Net.ToServer(t.U16, { Cost = 3, RateLimit = RAISED.RateLimit }),
	Spot = Net.ToServer(t.Struct({ p = t.Vector3() }), RAISED), -- counts against the heap budget
	Yields = Net.ToServer(t.Wrap(t.U8, function(v)
		if v == 1 then
			coroutine.yield()
		end
		return v
	end, same)),
	Text = Net.ToServer(t.String(64), RAISED),
	Big = Net.ToServer(t.String(9300), RAISED),
	Cursor = Net.ToServer(
		t.Struct({ x = t.U16, y = t.F32 }),
		{ Delivery = "Unreliable", RateLimit = RAISED.RateLimit }
	),
	Look = Net.ToServer(t.U16, { Delivery = "Latest", RateLimit = RAISED.RateLimit }),
	Ask = Net.Call(t.U16, t.U16, RAISED),
	Down = Net.ToClient(t.U8),
}, { Audience = "Everyone" })

local function random(seed: number)
	local x = seed
	return function(n: number): number
		x = (x * 48271) % 2147483647
		return x % n
	end
end

-- Each Heartbeat runs the early callback before Signet's handler and the late callback
-- afterwards.
local function newSim(mode: string, fps: number, limits: any?)
	local sim = SignetTest.Loopback(Bundle, {
		Players = 1,
		Seed = 5,
		Mode = mode,
		Config = { Server = { Limits = limits or { EventsPerSecond = 3000, EventsBurst = 4000 } } },
	})
	local player = sim.Players[1]
	Harness.ClientFps(sim, player, fps)
	sim._MockNet.SubFrame = true
	local rt = sim._ClientRuntime(player)
	local s = { Sim = sim, C = sim.As(player), Rt = rt, Player = player, Log = {}, Sent = {}, Early = nil, Late = nil }
	for _, name in { "Small", "Pair", "Vec", "Tick", "Costly", "Spot", "Text", "Big", "Cursor", "Look" } do
		sim.Server[name].On(function(_, a, b)
			if type(a) == "table" then
				a, b = a.a or a.x or a.p.X, a.b or a.y
			end
			table.insert(s.Log, `{name} {if name == "Big" then #a else a} {b}`)
		end)
	end
	sim.Server.Ask.Handle(function(_, v)
		if s.Hold then
			coroutine.yield()
		end
		table.insert(s.Log, `Ask {v}`)
		return v
	end)
	Flush.Stop(rt)
	rt.Scheduler.OnHeartbeat(function(dt)
		if s.Early then
			s.Early(dt)
		end
	end)
	Flush.Start(rt)
	rt.Scheduler.OnHeartbeat(function()
		if s.Late then
			s.Late()
		end
	end)
	s.Joined = Harness.Join(sim, player)
	for _, lane in { "R", "U" } do
		local fire = rt.Transport.FireServer
		rt.Transport.FireServer = function(l, frame, ...)
			if l == lane then
				table.insert(s.Sent, `{l} at {rt.Frame}: {buffer.tostring(frame)}`)
			end
			return fire(l, frame, ...)
		end
	end
	return s
end

-- Only the last value in each list is valid for Small.
local ODD_U8 = { 1.5, -1, 256, 0 / 0, math.huge, "x", {}, 255 }
local ODD_F32 = { 3.5e38, 0 / 0, math.huge, -math.huge, "x", {}, -3.4e38 }
local function odd(s, i: number, j: number): boolean
	local ok, err = pcall(s.C.Small.Fire, ODD_U8[i], ODD_F32[j])
	table.insert(s.Log, `odd {i} {j}: {if ok then "sent" else string.match(tostring(err), "Signet:.*")}`)
	return ok
end

-- Pick a pattern for several Heartbeats and run one action per Heartbeat.
local KINDS = { "idle", "sparse", "steady", "steady", "gaps", "gaps", "dense" }
table.move({ "burst", "mixed", "flush", "switch", "odd", "calls" }, 1, 6, #KINDS + 1, KINDS)
local function script_(s, seed: number, main: string?)
	local rnd, C = random(seed), s.C
	local small = main or "Small" -- member whose steady sends open the tab
	local beat, kind, left, every, per, second = 0, "steady", 80, 1, 2, "Vec"
	local tokens = {}
	local function ask(v: number)
		local token = Net.CancelToken()
		s.Rt.Scheduler.Spawn(function()
			local reply = C.Ask.Try(v, { Timeout = 2, Cancel = token })
			table.insert(s.Log, `Asked {v}: {reply.Ok} at {s.Rt.Frame}`)
		end)
		table.insert(tokens, token)
	end
	local function send(name: string, k: number)
		if name == "Small" then
			C.Small.Fire(k % 256, (k % 97) / 8)
		elseif name == "Vec" then
			C.Vec.Fire({ x = k, y = -k / 4, z = 0.5 })
		elseif name == "Pair" then
			C.Pair.Fire({ a = k % 65536, b = k / 2 })
		elseif name == "Costly" then
			C.Costly.Fire(k % 65536)
		elseif name == "Spot" then
			C.Spot.Fire({ p = Vector3.new(k, k / 2, -k) })
		else
			C.Tick.Fire(k % 256)
		end
	end
	return function()
		beat += 1
		for i = #tokens, 1, -1 do
			if rnd(3) == 0 then
				tokens[i]:Cancel()
				table.remove(tokens, i)
			end
		end
		left -= 1
		if left <= 0 then
			kind, left = KINDS[1 + rnd(#KINDS)], 10 + rnd(120)
			every, per = 1 + rnd(9), 1 + rnd(9)
			second = ({ "Vec", "Pair", "Tick", "Small", "Costly" })[1 + rnd(5)]
			if kind == "burst" then
				left, per = 1 + rnd(4), 200 + rnd(700)
			end
		end
		if kind == "sparse" and beat % every == 0 then
			send(small, beat)
		elseif kind == "steady" and beat % (1 + every // 4) == 0 then
			for j = 1, per do
				send(if every == 9 then second else small, beat + j)
			end
		elseif kind == "gaps" and beat % (12 + 2 * every) < 14 then
			-- Steady sends trigger phase flushes. Pauses let timer credit build up.
			for j = 1, per do
				send(small, beat + j)
			end
		elseif kind == "dense" then
			for j = 1, 4 * per do
				send(small, beat * j)
			end
		elseif kind == "burst" then
			for j = 1, per do
				send(if per % 2 == 0 then small else second, j)
			end
		elseif kind == "mixed" then
			local n = rnd(12)
			if n < 4 then
				send(small, beat)
			elseif n == 4 then
				C.Text.Fire(string.rep("ab", rnd(30)))
			elseif n == 5 then
				C.Cursor.Fire({ x = beat % 65536, y = 1.5 })
			elseif n == 6 then
				C.Look.Fire(beat % 65536)
			elseif n == 7 then
				ask(beat % 65536)
			elseif n == 8 and rnd(6) == 0 then
				C.Big.Fire(string.rep("x", 200 + rnd(9000)))
			elseif n == 9 then
				send(second, beat)
			elseif n == 10 then
				send("Tick", beat)
				send("Tick", beat + 1)
			end
		elseif kind == "flush" then
			for j = 1, per do
				send(small, beat + j)
			end
			if beat % (3 * every) == 0 then
				Flush.Now(s.Rt)
				send(small, beat)
			end
		elseif kind == "switch" then
			for j = 1, per do
				send(if (beat // 7 + j) % 3 == 0 then second else small, beat + j)
			end
		elseif kind == "calls" and beat % (3 + every) == 0 then
			-- Send the call alone, often cancelling it before it leaves.
			ask(beat)
		elseif kind == "odd" then
			for j = 1, per do
				if rnd(4) == 0 then
					odd(s, 1 + rnd(#ODD_U8), 1 + rnd(#ODD_F32))
				else
					send(small, beat + j)
				end
			end
		end
		if rnd(30) == 0 then
			-- Other readers must close the tab before inspecting its balances.
			Tab.Close(s.Rt)
		end
		if beat % 97 == 0 then
			s.Sim.Server.Down.Fire(s.Player, beat % 256)
		end
	end
end

-- Settle any open tab before comparing bucket balances.
local function buckets(s)
	local rt, out = s.Rt, {}
	local T, mirror = rt.Tab, rt.Client.Mirror
	local ms = T[Slot.OWNER]
	if ms then
		T = table.clone(T)
		Tab.Settle(T, rt.FrameNow)
	end
	local function add(name, bucket, held, tokens, last)
		if bucket ~= nil then
			out[name] = string.format(
				"%.6f at %.6f",
				if held then T[tokens] else bucket.Tokens,
				if held then T[last] else bucket.Last
			)
		end
	end
	for _, member in rt.Members do
		add(member.Record.Path, member.RateBucket, member == ms, Slot.TOKENS, Slot.TAKEN)
	end
	add("Events", mirror.Events, ms ~= false, Slot.EVENTS, Slot.EVTAKEN)
	add("Bytes", mirror.RBytes, ms ~= false, Slot.BYTES, Slot.BYTESAT)
	add("Frames", mirror.RFrames, ms ~= false, Slot.FRAMESLEFT, Slot.FRAMESAT)
	add("Heap", mirror.Heap, false)
	return out
end

local function twins(mode: string, fps: number, limits: any?)
	return Harness.Twins(function()
		return newSim(mode, fps, limits)
	end)
end

-- Compare frames, balances and send state after each of n steps. Uneven client frames
-- can last up to three times as long. Count the steps with an open tab.
local function lockstep(tab, plain, n: number, uneven: any?): number
	local opened = 0
	local fps = tab.Sim._MockNet.Conns[tab.Player].Fps
	for k = 1, n do
		if uneven ~= nil then
			local now = if k % 60 < 30 then fps else fps / 1.06
			now = if uneven(12) == 0 then now / (1 + uneven(200) / 100) else now
			for _, s in { tab, plain } do
				s.Sim._MockNet.Conns[s.Player].Fps = now
			end
		end
		MockNet.Step(tab.Sim._MockNet)
		MockNet.Step(plain.Sim._MockNet)
		opened += if tab.Rt.Tab[Slot.OWNER] then 1 else 0
		local i = #tab.Sent
		if i ~= #plain.Sent or tab.Sent[i] ~= plain.Sent[i] then
			expect({ Step = k, Sent = tab.Sent[i], Of = i }).toEqual({
				Step = k,
				Sent = plain.Sent[#plain.Sent],
				Of = #plain.Sent,
			})
		end
		expect({ Step = k, State = Harness.SendState(tab.Rt) }).toEqual({
			Step = k,
			State = Harness.SendState(plain.Rt),
		})
		expect({ Step = k, Buckets = buckets(tab) }).toEqual({ Step = k, Buckets = buckets(plain) })
	end
	return opened
end

local function agree(tab, plain)
	expect(tab.Sent).toEqual(plain.Sent)
	expect(tab.Log).toEqual(plain.Log)
	expect(Harness.SendState(tab.Rt, true)).toEqual(Harness.SendState(plain.Rt, true))
	expect(Harness.Balances(tab.Rt)).toEqual(Harness.Balances(plain.Rt))
	for _, s in { tab, plain } do
		expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		s.Sim.Destroy()
	end
end

describe("A client's tab, against one without", function()
	-- Limit the client to frames of about 60 bodies, a mirror that runs out of frames
	-- or a small byte allowance.
	local FEW_FRAMES = { EventsPerSecond = 3000, EventsBurst = 4000, MaxRelFrame = 320, RelFpsBurst = 5 }
	local FEW_BYTES = { EventsPerSecond = 3000, EventsBurst = 300, RelBps = 5000, RelBpsBurst = 2500 }
	local charge = Net._Internal.BundleRecord(Bundle).ByPath.Spot.Payload.C2S.HeapCharge
	local LITTLE_HEAP =
		{ EventsPerSecond = 3000, EventsBurst = 4000, HeapPerSecond = 2000 * charge + 1, HeapBurst = 60 * charge + 5 }
	for _, case in
		{
			{ Mode = "Integrity", Fps = 143.9 },
			{ Mode = "Off", Fps = 233.7 },
			{ Mode = "Integrity", Fps = 61.3 },
			{ Mode = "Off", Fps = 97.1, Uneven = true },
			{ Mode = "Integrity", Fps = 233.7, Uneven = true },
			-- At this rate more frames can pass between flushes than the tab can track.
			{ Mode = "Off", Fps = 997.3 },
			{ Mode = "Integrity", Fps = 143.9, Limits = FEW_FRAMES, Named = "few frames" },
			{ Mode = "Integrity", Fps = 143.9, Named = "a costly member", Main = "Costly" },
			{ Mode = "Off", Fps = 233.7, Limits = FEW_BYTES, Named = "few bytes" },
			{ Mode = "Off", Fps = 143.9, Limits = LITTLE_HEAP, Named = "little heap", Main = "Spot" },
		}
	do
		local mode, fps = case.Mode, case.Fps
		local with = `{if case.Named then `, {case.Named}` else ""}{if case.Uneven then ", uneven frames" else ""}`
		it(`sends the same frames on the same Heartbeats, {mode}, {fps} FPS{with}`, function()
			local opened = 0
			for _, seed in { 11, 12, 13 } do
				local tab, plain = twins(mode, fps, case.Limits)
				Harness.PlainClient(plain.Rt)
				tab.Early, plain.Early = script_(tab, seed, case.Main), script_(plain, seed, case.Main)
				opened += lockstep(tab, plain, 420, if case.Uneven then random(seed + 90) else nil)
				tab.Early, plain.Early = nil, nil
				lockstep(tab, plain, 60)
				expect(plain.Rt.Tab[Slot.OWNER]).toBe(false)
				agree(tab, plain)
			end
			expect(opened).toBeGreaterThan(200)
		end)
	end

	it("fills a frame as the ordinary path does, to the last record and byte", function()
		for _, limits in { FEW_FRAMES, FEW_BYTES } do
			local tab, plain = twins("Integrity", 143.9, limits)
			Harness.PlainClient(plain.Rt)
			for _, s in { tab, plain } do
				local beat, n = 0, 44
				s.Early = function()
					beat += 1
					if beat % 12 == 0 then
						-- A 320-byte frame holds 52 to 62 bodies, so vary the count
						-- across both limits.
						n = if n < 66 then n + 1 else 44
						for j = 1, n do
							s.C.Small.Fire(j, j / 8)
						end
					else
						s.C.Small.Fire(1, beat)
					end
				end
			end
			expect(lockstep(tab, plain, 300) > 40).toBe(true)
			tab.Early, plain.Early = nil, nil
			lockstep(tab, plain, 60)
			agree(tab, plain)
		end
	end)

	it("asks the byte mirror for the id of every record of a run, as the ordinary path does", function()
		local tab, plain = twins("Integrity", 143.9, FEW_BYTES)
		Harness.PlainClient(plain.Rt)
		local owned = 0
		for _, s in { tab, plain } do
			local beat, left = 0, 0
			s.Early = function()
				beat += 1
				if beat > 60 and beat % 6 == 0 then
					-- Vary the allowance across both costs for 20 bodies. A BATCH takes
					-- 109 bytes and separate records take 125.
					left = (left + 1) % 60
					local T, bytes, at = s.Rt.Tab, s.Rt.Client.Mirror.RBytes, s.Rt.FrameNow
					bytes.Tokens, bytes.Last = 80 + left, at
					T[Slot.BYTES], T[Slot.BYTESAT] = 80 + left, at
					owned += if T[Slot.OWNER] then 1 else 0
				end
				for j = 1, if beat % 6 == 0 then 20 elseif beat <= 60 then 1 else 0 do
					s.C.Small.Fire(j, j / 8)
				end
			end
		end
		lockstep(tab, plain, 720)
		expect(owned > 40).toBe(true)
		tab.Early, plain.Early = nil, nil
		lockstep(tab, plain, 60)
		agree(tab, plain)
	end)

	it(
		"books the heap mirror's refill as the ordinary path does: not for a run none of which it can pay for",
		function()
			local tab, plain = twins("Off", 143.9, LITTLE_HEAP)
			Harness.PlainClient(plain.Rt)
			local owned = 0
			for _, s in { tab, plain } do
				local beat = 0
				s.Early = function()
					beat += 1
					local phase, heap = beat % 40, s.Rt.Client.Mirror.Heap
					if phase == 0 then
						-- Vary the initial credit from none to enough for all three
						-- records. The bucket earns about one record every 30 ms.
						heap.Tokens, heap.Last, heap.Rate = (beat // 40 % 14) / 4 * charge, s.Rt.FrameNow, 33 * charge
						owned += if s.Rt.Tab[Slot.OWNER] then 1 else 0
					elseif phase == 24 then
						heap.Tokens = heap.Cap
					end
					for j = 1, if phase == 0 then 3 elseif phase >= 24 then 1 else 0 do
						s.C.Spot.Fire({ p = Vector3.new(beat, j, 0) })
					end
				end
			end
			lockstep(tab, plain, 15 * 40)
			expect(owned).toBeGreaterThan(10)
			tab.Early, plain.Early = nil, nil
			lockstep(tab, plain, 60)
			agree(tab, plain)
		end
	)

	it("a refused send of a listener after the handler leaves nothing behind, also when it wakes the flush", function()
		for _, seed in { 31, 32 } do
			local tab, plain = twins("Integrity", 143.9)
			Harness.PlainClient(plain.Rt)
			tab.Early, plain.Early = script_(tab, seed), script_(plain, seed)
			local woke = 0
			for _, s in { tab, plain } do
				local rnd, T = random(seed), s.Rt.Tab
				s.Late = function()
					if rnd(3) == 0 then
						local asleep = T[Slot.EARLY] > 0
						local sent = pcall(s.C.Small.Fire, 300, 1)
						expect(sent).toBe(false)
						woke += if asleep and T[Slot.EARLY] == 0 then 1 else 0
					end
				end
			end
			lockstep(tab, plain, 420)
			expect(woke > 20).toBe(true)
			for _, s in { tab, plain } do
				s.Early, s.Late = nil, nil
			end
			lockstep(tab, plain, 60)
			agree(tab, plain)
		end
	end)

	it("loses and doubles nothing of what listeners after the handler send", function()
		for _, seed in { 21, 22 } do
			local tab, plain = twins("Integrity", 143.9)
			Harness.PlainClient(plain.Rt)
			for _, s in { tab, plain } do
				s.Early = script_(s, seed)
				local rnd, k = random(seed * 7), 0
				s.Late = function()
					k += 1
					if rnd(3) == 0 then
						s.C.Small.Fire(k % 256, -1)
					end
				end
			end
			for _ = 1, 420 do
				MockNet.Step(tab.Sim._MockNet)
				MockNet.Step(plain.Sim._MockNet)
			end
			for _, s in { tab, plain } do
				s.Early, s.Late = nil, nil
				for _ = 1, 60 do
					MockNet.Step(s.Sim._MockNet)
				end
				expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
			end
			local function reliable(log)
				local out = {}
				for _, line in log do
					local kind = string.match(line, "^%a+")
					if not table.find({ "Cursor", "Look", "Asked", "Ask", "odd" }, kind) then
						table.insert(out, line)
					end
				end
				return out
			end
			expect(#tab.Log > 1000).toBe(true)
			expect(reliable(tab.Log)).toEqual(reliable(plain.Log))
			local a, b = Harness.Balances(tab.Rt), Harness.Balances(plain.Rt)
			for _, name in { "Small", "Pair", "Vec", "Tick", "Text", "Big" } do
				expect(a[`{name} sent`] or a[`ClientTab.{name} sent`]).toBe(
					b[`{name} sent`] or b[`ClientTab.{name} sent`]
				)
			end
			tab.Sim.Destroy()
			plain.Sim.Destroy()
		end
	end)
end)

describe("A client's tab", function()
	-- Send Small events at the requested rate per Heartbeat until the tab opens.
	local function open(mode: string, fps: number, per: number?)
		local s = newSim(mode, fps)
		s.Early = function()
			for j = 1, per or 2 do
				s.C.Small.Fire(j, 0.5)
			end
		end
		Harness.StepUntil(s.Sim, function()
			return s.Rt.Tab[Slot.OWNER] ~= false
		end, 400, "an open tab")
		return s
	end

	for _, mode in Harness.Modes do
		it(`takes one Net.Flush() for one flush, also when the send after it reopens the tab ({mode})`, function()
			local s = open(mode, 233.7)
			local rt = s.Rt
			local most = 0
			s.Early = function()
				-- Keep sending after the tab closes mid-burst so it opens again.
				for j = 1, 300 do
					s.C.Small.Fire(j % 256, 0.5)
				end
				if most == 0 then
					Flush.Now(rt)
					s.C.Small.Fire(1, 1)
				end
				most += 1
			end
			Harness.Frames(s.Sim, 2)
			s.Early = function()
				s.C.Small.Fire(2, 2)
			end
			Harness.StepUntil(s.Sim, function()
				return not rt.Client.WantFlush
			end, 4, "the flush Net.Flush() asked for")
			s.Early = nil
			Harness.Frames(s.Sim, 60)
			expect(rt.Client.WantFlush).toBe(false)
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)

		for _, asked in { false, true } do
			local whose = if asked then "that a send asked for" else "of that Heartbeat"
			it(`takes a datagram of a listener after the handler into the flush {whose} ({mode})`, function()
				local s = open(mode, 61.3)
				local rt, T = s.Rt, s.Rt.Tab
				if not asked then
					-- Leave every send for the Heartbeat's flush.
					T[Slot.GATHER] = math.huge
					Harness.Late(rt)
				end
				local flushed, sent = 0, #s.Sent
				s.Late = function()
					if flushed == 0 and (if asked then T[Slot.LASTASK] < 0 else T[Slot.TURN] > 0) then
						flushed, sent = rt.Frame, #s.Sent
						s.C.Cursor.Fire({ x = 7, y = 1 })
					end
				end
				Harness.StepUntil(s.Sim, function()
					return flushed > 0
				end, 60, "a flush left to the thread")
				local lanes = {}
				for i = sent + 1, #s.Sent do
					local lane, frame = string.match(s.Sent[i], "^(%a) at (%d+)")
					if tonumber(frame) == flushed then
						table.insert(lanes, lane)
					end
				end
				expect(lanes).toEqual({ "R", "U" })
				s.Early, s.Late = nil, nil
				Harness.Frames(s.Sim, 30)
				expect(s.Log[#s.Log] ~= nil and table.find(s.Log, "Cursor 7 1") ~= nil).toBe(true)
				expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
			end)
		end

		it(`loses and miscounts nothing of what a transport does from inside FireServer ({mode})`, function()
			local s = open(mode, 61.3, 1)
			local rt, T = s.Rt, s.Rt.Tab
			local api = s.Sim.ClientNet(s.Player)
			local acts = {
				function()
					s.C.Small.Fire(101, 1)
					s.C.Small.Fire(102, 1)
				end,
				function()
					s.C.Text.Fire("inside")
				end,
				api.Stats,
			}
			for i, logged in { { "Small 101 1", "Small 102 1" }, { "Text inside nil" }, {} } do
				for _, tabbed in { true, false } do
					s.Early = function()
						s.C.Small.Fire(1, 0.5)
					end
					Harness.StepUntil(s.Sim, function()
						return T[Slot.OWNER] ~= false
					end, 60, "an open tab")
					s.Early = nil
					Harness.Frames(s.Sim, 40)
					local fire, inside = rt.Transport.FireServer, true
					rt.Transport.FireServer = function(lane, ...)
						if inside then
							inside = false
							acts[i]()
						end
						return fire(lane, ...)
					end
					if not tabbed then
						-- Closing the tab makes the flush visit every queue.
						Tab.Close(rt)
					end
					expect(T[Slot.OWNER] ~= false).toBe(tabbed)
					local mirror = rt.Client.Mirror
					local had, sent, seen = api.Stats().Lanes.R.FramesOut, #s.Sent, #s.Log
					-- Stats closes the tab, so reopen it for this case.
					if tabbed then
						Tab.Open(rt, rt.Members[Net._Internal.BundleRecord(Bundle).ByPath.Small])
						expect(T[Slot.OWNER] ~= false).toBe(true)
					end
					local left, bytes
					s.Late = function()
						rt.Scheduler.Defer(function()
							left = left or Tab.FramesLeft(T, mirror.RFrames, rt.FrameNow)
							bytes = bytes
								or if T[Slot.OWNER] then T[Slot.BYTES] else Bucket.Available(mirror.RBytes, rt.FrameNow)
						end)
					end
					s.Early = function()
						s.Early = nil
						s.C.Small.Fire(100, 1)
					end
					Harness.StepUntil(s.Sim, function()
						return not inside
					end, 3, "a flush")
					-- A flush that visits every queue can also send the records queued
					-- during the flush.
					local flushed = if tabbed or i == 3 then 1 else 2
					expect(left).toBe(mirror.RFrames.Cap - flushed)
					expect(bytes).toBe(mirror.RBytes.Cap - flushed * Caps.MinFrameCharge)
					s.Late = nil
					Harness.Frames(s.Sim, 40)
					rt.Transport.FireServer = fire
					expect(table.move(s.Log, seen + 1, #s.Log, 1, {})).toEqual({ "Small 100 1", table.unpack(logged) })
					expect(api.Stats().Lanes.R.FramesOut - had).toBe(#s.Sent - sent)
				end
			end
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)

		it(`keeps nothing alive once it is shut ({mode})`, function()
			local s = open(mode, 143.9)
			local T, held = s.Rt.Tab, { "BUF", "REL", "TX", "DIRECT" }
			for _, name in held do
				expect(T[Slot[name]]).toBeTruthy()
			end
			Tab.Close(s.Rt)
			for _, name in held do
				expect(T[Slot[name]]).toBe(false)
			end
		end)

		it(`keeps the watchdog's count: a flush that stopped is noticed within its turn ({mode})`, function()
			local s = open(mode, 233.7)
			local rt, T = s.Rt, s.Rt.Tab
			local turns, owned = 0, 0
			local watchdog = Lifecycle.Watchdog
			Lifecycle.Watchdog = function(...)
				turns += 1
				return watchdog(...)
			end
			s.Early = function()
				s.Early = nil
				-- Two flushes of the tab can take only what the frame limits allow.
				for j = 1, 1000 do
					s.C.Small.Fire(j % 256, 0.5)
					owned += if T[Slot.OWNER] then 1 else 0
				end
			end
			Harness.Frames(s.Sim, 1)
			Lifecycle.Watchdog = watchdog
			expect(turns).toBe(1000 // Caps.WatchdogEveryFires)
			-- Each watchdog check or full buffer closes the tab for two sends.
			expect(owned > 980).toBe(true)
			s.Early = nil
			Harness.Frames(s.Sim, 60)
			s.Early = function()
				s.C.Small.Fire(1, 0.5)
			end
			Harness.StepUntil(s.Sim, function()
				return T[Slot.OWNER] ~= false
			end, 60, "the tab again")
			s.Early = nil
			-- Use a dead flush thread so nothing can resume it.
			rt.Sched.Thread = coroutine.create(function() end)
			coroutine.resume(rt.Sched.Thread)
			local thread, fires = rt.Sched.Thread, 0
			repeat
				s.C.Small.Fire(1, 1)
				fires += 1
			until rt.Sched.Thread ~= thread or fires > 2 * Caps.WatchdogEveryFires
			expect(fires <= Caps.WatchdogEveryFires + 1).toBe(true)
			Harness.Frames(s.Sim, 30)
			expect(T[Slot.AT]).toBe(Tab.HEAD)
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)

		it(`has its bodies dropped and counted by a new key, and sends under it from the start ({mode})`, function()
			local s = open(mode, 233.7)
			local rt = s.Rt
			local ms = rt.Tab[Slot.OWNER]
			s.Early = nil
			Harness.Frames(s.Sim, 30)
			Harness.StepUntil(s.Sim, function()
				s.C.Small.Fire(1, 0.5)
				return rt.Tab[Slot.OWNER] == ms and rt.Tab[Slot.AT] > Tab.HEAD
			end, 60, "a tab with a body")
			expect(ms.Stats._ByReason).toEqual({})
			local waiting = (rt.Tab[Slot.AT] - Tab.HEAD) / rt.Tab[Slot.BODY]
			SessionClient.OnRehello(rt, Harness.Const.Rehello.InboundOverflow)
			expect(rt.Tab[Slot.OWNER]).toBe(false)
			expect(rt.Client.Rel.Count).toBe(0)
			expect(ms.Stats._ByReason).toEqual({ Rehandshake = waiting })
			table.clear(s.Log)
			Harness.StepUntil(s.Sim, function()
				return Harness.Ready(s.Sim, s.Player)
			end, 600, "the new key")
			for k = 1, 60 do
				s.C.Small.Fire(k, 0.25)
				Harness.Frames(s.Sim, 1)
			end
			Harness.Frames(s.Sim, 30)
			local want = {}
			for k = 1, 60 do
				want[k] = `Small {k} 0.25`
			end
			expect(s.Log).toEqual(want)
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)

		it(`stays shut under a trace, which sees every send ({mode})`, function()
			local s = open(mode, 143.9)
			local rt, seen, sent, shut = s.Rt, 0, 0, true
			local stop = Hook.Subscribe(rt, function(dir, _, ms)
				seen += if ms.FullName == "ClientTab.Small" and dir == "Out" then 1 else 0
			end)
			expect(rt.Tab[Slot.OWNER]).toBe(false)
			s.Early = function()
				shut = shut and rt.Tab[Slot.OWNER] == false
				-- Pack three records together as the tab's owner does.
				for _ = 1, 3 do
					sent += 1
					s.C.Small.Fire(sent % 256, 0.5)
				end
			end
			Harness.Frames(s.Sim, 60)
			expect(sent > 100).toBe(true)
			expect(seen).toBe(sent)
			expect(shut and rt.Tab[Slot.OWNER] == false).toBe(true)
			stop()
			Harness.StepUntil(s.Sim, function()
				return rt.Tab[Slot.OWNER] ~= false
			end, 30, "a tab after the trace")
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)

		it(`gives a listener's cancelled call to the flush of that Heartbeat ({mode})`, function()
			local s = open(mode, 61.3)
			local rt, T, token = s.Rt, s.Rt.Tab, Net.CancelToken()
			s.Hold = true
			rt.Scheduler.Spawn(function()
				s.C.Ask.Try(1, { Timeout = 5, Cancel = token })
			end)
			Harness.StepUntil(s.Sim, function()
				return T[Slot.OWNER] ~= false
			end, 60, "a tab while the call waits")
			local cancelled, left = 0, nil
			s.Late = function()
				if T[Slot.TURN] > 0 and T[Slot.OWNER] and cancelled == 0 then
					cancelled = rt.Frame
					token:Cancel()
				end
			end
			s.Early = function()
				if cancelled > 0 and left == nil then
					left = rt.Client.Ctrl.Count - rt.Client.Ctrl.Head + 1
				end
				s.C.Small.Fire(3, 0.5)
			end
			Harness.StepUntil(s.Sim, function()
				return left ~= nil
			end, 60, "a cancelled call")
			expect(left).toBe(0)
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end)
	end

	it("wakes the flush for the first send after an idle Heartbeat, while it gathers within half a frame", function()
		local s = open("Integrity", 143.9)
		local rt, T, C = s.Rt, s.Rt.Tab, s.C
		s.Early = nil
		for _, case in
			{
				{ "Small", 0.4, 1, "gathers" },
				{ "Small", 0.6, 0, "gathers" },
				{ "Small", 0.6, 1, "rests" },
				{ "Pair", 0.4, 1, "gathers" },
				{ "Pair", 0.6, 0, "gathers" },
				{ "Pair", 0.6, 1, "rests" },
				{ "Text", 0.4, 1, "gathers" },
				{ "Text", 0.9, 1, "rests" },
			}
		do
			local gathers = case[4] == "gathers"
			T[Slot.GATHER], T[Slot.DENS] = if gathers then math.huge else 0, 0
			T[Slot.NOTEEND] = 0
			Harness.StepUntil(s.Sim, function()
				Tab.CatchUp(rt)
				local early = T[Slot.EARLY]
				return early > rt.Clock.Now() and (early < math.huge) == gathers and Tab.Banked(T) > 2 * T[Slot.TIMER]
			end, 60, "an idle Heartbeat")
			local now, defer, woken = rt.Clock.Now, rt.Scheduler.Defer, 0
			rt.Clock.Now = function()
				return rt.FrameNow + case[2] / 143.9
			end
			rt.Scheduler.Defer = function(thread, value)
				woken += if thread == rt.Sched.Thread and value == Wake.RISE then 1 else 0
				return defer(thread, value)
			end
			-- Only the first send should request a wake.
			for _ = 1, 2 do
				if case[1] == "Small" then
					C.Small.Fire(1, 2)
				elseif case[1] == "Pair" then
					C.Pair.Fire({ a = 1, b = 2 })
				else
					C.Text.Fire("ab")
				end
			end
			rt.Clock.Now, rt.Scheduler.Defer = now, defer
			expect({ case[1], case[2], woken, case[4] }).toEqual(case)
			Harness.Frames(s.Sim, 3)
		end
		Harness.Frames(s.Sim, 30)
		expect(#s.Log > 10).toBe(true)
		expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
	end)

	it("leaves a send whose wake-up is refused to the next Heartbeat", function()
		local s = open("Integrity", 143.9)
		local rt, T = s.Rt, s.Rt.Tab
		s.Early = nil
		-- Try the member that owns the tab and one that does not.
		for _, name in { "Small", "Text" } do
			Harness.StepUntil(s.Sim, function()
				return T[Slot.EARLY] > rt.Clock.Now() and T[Slot.AT] == Tab.HEAD
			end, 60, "an idle Heartbeat")
			local defer, asked = rt.Scheduler.Defer, 0
			rt.Scheduler.Defer = function(thread, ...)
				if thread == rt.Sched.Thread then
					asked += 1
					error("refused", 0)
				end
				return defer(thread, ...)
			end
			if name == "Small" then
				s.C.Small.Fire(7, 7)
			else
				s.C.Text.Fire("late")
			end
			rt.Scheduler.Defer = defer
			expect(asked).toBe(1)
			Harness.Frames(s.Sim, 10)
			expect(s.Log[#s.Log]).toBe(if name == "Small" then "Small 7 7" else "Text late nil")
		end
		expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
	end)

	it("counts a Heartbeat as idle when its only send is refused", function()
		local s = open("Integrity", 143.9)
		local rt, T = s.Rt, s.Rt.Tab
		Harness.StepUntil(s.Sim, function()
			return T[Slot.DT]
		end, 240, "the first PHASE")
		s.Early = nil
		for _ = 1, 3 do
			Harness.StepUntil(s.Sim, function()
				return T[Slot.COUNTED] == Slot.COUNTS and Tab.Banked(T) > 2 * T[Slot.TIMER]
			end, 240, "an idle Heartbeat")
			Tab.CatchUp(rt)
			-- Include the current Heartbeat. The next one adds it to the count.
			local before, frame = T[Slot.COUNTS] + 1, rt.Frame
			local defer, woken = rt.Scheduler.Defer, 0
			rt.Scheduler.Defer = function(thread, ...)
				woken += if thread == rt.Sched.Thread then 1 else 0
				return defer(thread, ...)
			end
			expect((pcall(s.C.Small.Fire, 1.5, 1))).toBe(false)
			rt.Scheduler.Defer = defer
			expect(woken).toBe(1)
			Harness.Frames(s.Sim, 1)
			Tab.CatchUp(rt)
			expect(T[Slot.COUNTED]).toBe(Slot.COUNTS)
			expect(T[Slot.COUNTS] + 1 - before).toBe(rt.Frame - frame)
		end
	end)

	it("settles a send whose converter waits at the next Heartbeat, also of a client at rest", function()
		local s = open("Integrity", 143.9)
		local rt, T = s.Rt, s.Rt.Tab
		s.Early = nil
		-- Run once before the fast path is ready and once after.
		for _ = 1, 2 do
			Harness.StepUntil(s.Sim, function()
				return T[Slot.EARLY] > 0 and rt.Frame + 8 < T[Slot.CALMFRAME]
			end, 60, "an idle Heartbeat")
			rt.Scheduler.Spawn(function()
				s.C.Yields.Fire(1)
			end)
			expect(Stream.Encoding()).toBe(1)
			-- Both sides share Stream here, so a server frame could settle the send
			-- before the client does.
			MockNet.Stall(s.Sim._MockNet, 2)
			Harness.Frames(s.Sim, 1)
			expect(Stream.Encoding()).toBe(0)
			Harness.Frames(s.Sim, 2)
			s.C.Small.Fire(9, 9)
			Harness.Frames(s.Sim, 10)
			expect(s.Log[#s.Log]).toBe("Small 9 9")
			for k = 2, 4 do
				s.C.Yields.Fire(k)
				Harness.Frames(s.Sim, 10)
			end
			expect((rt.Members :: any)[Net._Internal.BundleRecord(Bundle).ByPath.Yields].Fast ~= nil).toBe(true)
		end
	end)

	it("measures its frames in the handler as Phase.Frame does", function()
		for _, fps in { 61.3, 90.7, 143.9, 367.7 } do
			local s = open("Integrity", fps)
			local T, rnd = s.Rt.Tab, random(fps * 10 // 1)
			Harness.StepUntil(s.Sim, function()
				return T[Slot.DT]
			end, 240, "the first PHASE")
			-- A send at rest leaves DTQ unchanged.
			T[Slot.GATHER] = math.huge
			Harness.Late(s.Rt)
			local model, idle = table.clone(T), false
			s.Early = function(dt)
				local q = model[Slot.DTQ]
				Phase.Frame(model, dt)
				if idle then
					-- DTQ advances on Heartbeats with work to do.
					model[Slot.DTQ] = q
				else
					s.C.Small.Fire(1, 1)
				end
			end
			for k = 1, 400 do
				idle = k > 300 and T[Slot.AT] == Tab.HEAD and not T[Slot.SOME]
				-- Vary frame lengths and include occasional hitches.
				local slower = if rnd(40) == 0 then 6 elseif k % 200 > 120 then 1 + rnd(100) / 60 else 1
				s.Sim._MockNet.Conns[s.Player].Fps = fps / slower
				MockNet.Step(s.Sim._MockNet)
				Tab.CatchUp(s.Rt)
				for _, name in { "DT", "DTMAX", "DTQ", "SLOWED" } do
					expect({ k, name, T[Slot[name]] }).toEqual({ k, name, model[Slot[name]] })
				end
			end
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end
	end)

	it("lets records wait without Phase.Due only while the averaged frame ends before something is due", function()
		local s = open("Integrity", 143.9)
		local rt, T, due = s.Rt, s.Rt.Tab, Phase.Due
		for _, case in { { 0.0075, 1 }, { 0.0082, 0 } } do
			Harness.StepUntil(s.Sim, function()
				return T[Slot.DT] and T[Slot.OWNER] and T[Slot.AIM] ~= 0 and rt.Frame + 8 < T[Slot.CALMFRAME]
			end, 240, "a tab of a client with a PHASE")
			local asked, seen, early = 0, nil, s.Early
			Phase.Due = function(...)
				asked += 1
				return due(...)
			end
			s.Early = function(dt)
				early(dt)
				if seen == nil then
					-- The average reaches about 7.9 ms after this frame. The recent
					-- maximum has decayed below that.
					asked, T[Slot.DT], T[Slot.DTMAX], T[Slot.DTQ] = 0, 0.008, 0.007, 0.0076
					T[Slot.QUIET] = rt.ServerTimeNow + dt + case[1]
				end
			end
			s.Late = function()
				seen = seen or asked
			end
			Harness.Frames(s.Sim, 1)
			Phase.Due, s.Early, s.Late = due, early, nil
			expect({ case[1], seen }).toEqual(case)
			Harness.Frames(s.Sim, 60)
		end
		expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
	end)

	it("a flush aimed at the server's receive step notes the engine's own server time", function()
		local s = open("Integrity", 143.9)
		local rt, T = s.Rt, s.Rt.Tab
		Harness.Frames(s.Sim, 120)
		local real, shift, left = rt.Clock.ServerTime, 0, {}
		rt.Clock.ServerTime = function()
			return real() + shift
		end
		local fire = rt.Transport.FireServer
		rt.Transport.FireServer = function(...)
			table.insert(left, rt.Clock.ServerTime() - (rt.Clock.Now() - rt.FrameNow))
			return fire(...)
		end
		for _, by in { 0, 0.003, -0.002, 0.0001 } do
			shift = by
			table.clear(left)
			Harness.StepUntil(s.Sim, function()
				return #left > 2 and T[Slot.TARGET][T[Slot.SEQ] % 256 + 1] ~= 0
			end, 30, "aimed flushes")
			expect(T[Slot.SENTAT][T[Slot.SEQ] % 256 + 1]).toBeCloseTo(left[#left], 9)
		end
	end)

	it("counts a later listener's records once, also on the Heartbeats of a flush", function()
		-- At 2.17 client Heartbeats per server frame, skipping the Heartbeats that
		-- flush would make steady traffic look sparse.
		local s = newSim("Integrity", 130)
		local T = s.Rt.Tab
		s.Late = function()
			s.C.Small.Fire(1, 0.5)
		end
		Harness.Frames(s.Sim, 240)
		expect(T[Slot.OWNER] ~= false).toBe(true)
		local least, most = math.huge, 0
		for _ = 1, 60 do
			Harness.Frames(s.Sim, 1)
			least, most = math.min(least, T[Slot.DENS]), math.max(most, T[Slot.DENS])
		end
		expect(least > 2).toBe(true)
		expect(most < 2.4).toBe(true)
	end)

	it("pays at a flush without a Heartbeat's handler what was sent since the last Heartbeat, at its time", function()
		local s = open("Integrity", 143.9)
		local rt, T = s.Rt, s.Rt.Tab
		s.Early = nil
		s.C.Small.Fire(1, 1)
		local at, dt = rt.FrameNow, 1 / 143.9
		local now = rt.Clock.Now
		rt.Clock.Now = function()
			return at + dt
		end
		Flush.Heartbeat(rt, dt)
		rt.Clock.Now = now
		expect(rt.FrameNow).toBe(at + dt)
		expect(T[Slot.AT] == T[Slot.SEEN]).toBe(true)
		local account = table.clone(T)
		Tab.Settle(account, rt.FrameNow)
		expect(account[Slot.TAKEN]).toBe(at)
	end)

	it("tells SignetTest that a record waits, in the tab or beside it", function()
		local s = newSim("Integrity", 143.9)
		for _ = 1, 3 do
			s.C.Small.Fire(1, 1)
			Harness.Frames(s.Sim, 5)
		end
		for _, per in { 1, 2, 40 } do
			s.Early = if per == 1
				then nil
				else function()
					s.C.Small.Fire(per, 1)
				end
			Harness.Frames(s.Sim, per)
			s.Early = nil
			Harness.Frames(s.Sim, 10)
			expect(Flush.Pending(s.Rt)).toBe(false)
			s.C.Small.Fire(1, 1)
			expect(Flush.Pending(s.Rt)).toBe(true)
			Harness.Frames(s.Sim, 10)
		end
		-- Neither member can keep a tab when the two take turns.
		for k = 1, 4 do
			s.C.Pair.Fire({ a = k, b = 1 })
			Harness.Frames(s.Sim, 10)
			expect(Flush.Pending(s.Rt)).toBe(false)
			s.C.Small.Fire(1, 1)
			expect(s.Rt.Tab[Slot.OWNER]).toBe(false)
			expect(Flush.Pending(s.Rt)).toBe(true)
			Harness.Frames(s.Sim, 10)
		end
	end)

	it("has SignetTest's Step wait for a Latest value whose flush the timer holds back", function()
		local s = newSim("Integrity", 60, { EventsPerSecond = 3000, EventsBurst = 4000, FlushHz = 15 })
		for k = 1, 6 do
			s.C.Look.Fire(k)
			if k < 6 then
				Harness.Frames(s.Sim, 1)
			end
		end
		s.Sim.Step()
		expect(s.Log[#s.Log]).toBe("Look 6 nil")
	end)

	it("leaves SignetTest nothing to wait for once a run the heap budget held back has gone", function()
		local charge = Net._Internal.BundleRecord(Bundle).ByPath.Spot.Payload.C2S.HeapCharge
		for _, mode in Harness.Modes do
			local limits = { EventsPerSecond = 3000, EventsBurst = 4000 }
			limits.HeapPerSecond, limits.HeapBurst = 2 * charge, math.ceil(4.25 * charge)
			local s = newSim(mode, 60, limits)
			local waited = 0
			for k = 1, 4 do
				s.C.Spot.Fire({ p = Vector3.new(k, 0, 0) })
				Harness.Frames(s.Sim, 1)
			end
			Harness.StepUntil(s.Sim, function()
				waited += if Flush.Pending(s.Rt) then 1 else 0
				return #s.Log == 4
			end, 120, "the last record")
			expect(waited).toBeGreaterThan(0)
			expect({ s.Log[4], Flush.Pending(s.Rt) }).toEqual({ "Spot 4 nil", false })
		end
	end)

	it("gives the watchdog its turn before it asks about a resimulation, which may throw", function()
		-- Try both the tab's owner and another member.
		for _, name in { "Small", "Pair" } do
			local s = Harness.Resimulating(open, "Integrity", 143.9)
			local rt, T = s.Rt, s.Rt.Tab
			s.Early = nil
			local function fires(): number
				return if T[Slot.OWNER] then T[Slot.FIRES] + (T[Slot.AT] - Tab.HEAD) / T[Slot.BODY] else rt._Fires
			end
			local function send()
				if name == "Small" then
					s.C.Small.Fire(1, 1)
				else
					s.C.Pair.Fire({ a = 1, b = 1 })
				end
			end
			for _ = fires() + 2, Caps.WatchdogEveryFires do
				send()
			end
			expect(T[Slot.OWNER] ~= false).toBe(name == "Small")
			local probe, seen = rt.Host.IsResimulating, nil
			rt.Host.IsResimulating = function()
				seen = fires()
				error("the probe failed", 0)
			end
			expect((pcall(send))).toBe(false)
			rt.Host.IsResimulating = probe
			expect(seen).toBe(0)
		end
	end)

	it("asks about a resimulation on every path or, where the place has none, on no path", function()
		for _, never in { true, false } do
			local s = if never then newSim("Integrity", 61.3) else Harness.Resimulating(newSim, "Integrity", 61.3)
			local rt, asked = s.Rt, 0
			rt.Host.IsResimulating = function()
				asked += 1
				return false
			end
			local paths = { Unarmed = 0, Armed = 0, Direct = 0, Tab = 0 }
			for k = 1, 8 do
				for name, value in { Small = k, Text = "ab", Look = k, Tick = k } do
					local ms = rt.Members[Net._Internal.BundleRecord(Bundle).ByPath[name]]
					local path = if ms == nil or ms.Fast == nil
						then "Unarmed"
						elseif rt.Tab[Slot.OWNER] == ms then "Tab"
						elseif ms._Direct ~= nil then "Direct"
						else "Armed"
					local before = asked
					s.C[name].Fire(value, if name == "Small" then 1 else nil)
					paths[path] += 1
					expect({ path, asked > before }).toEqual({ path, not never })
				end
				Harness.Frames(s.Sim, 1)
				for _ = 1, 3 do
					s.C.Small.Fire(k, 2)
					paths.Tab += if rt.Tab[Slot.OWNER] then 1 else 0
					Harness.Frames(s.Sim, 1)
				end
			end
			for path, n in paths do
				expect(`{path} {n > 0}`).toBe(`{path} true`)
			end
			expect(asked > 0).toBe(not never)
			expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
		end
	end)
end)
