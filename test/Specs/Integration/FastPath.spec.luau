--!nonstrict
-- Armed sends must match the general path, including when a hook or a value requires
-- further validation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local nestedFaces: any = nil -- server faces used by Nested's converter
local nestedTarget: any = nil -- recipient of Note from NestedOne's converter
local relayFaces: any = nil -- client faces used by Relay's converter

local Bundle = Net.Define("IntegrationFastPath", {
	Snap = Net.ToClient(
		t.Array(t.Struct({ id = t.U16, pos = t.Vector3(), alive = t.Bool, crouching = t.Bool }), 64),
		{ Broadcast = "Always" }
	),
	Tagged = Net.ToClient(t.Struct({ part = t.Instance.BasePart, n = t.U8 }), { Broadcast = "Always" }),
	Shout = Net.ToClient(t.String(32), { Broadcast = "Always" }),
	Big = Net.ToClient(t.Array(t.U32, 4096), { Broadcast = "Always" }),
	Nested = Net.ToClient(
		t.Wrap(t.U8, function(v: number): number
			nestedFaces.Shout.FireAll(`nested {v}`)
			return v
		end, function(v: number): number
			return v
		end),
		{ Broadcast = "Always" }
	),
	Note = Net.ToClient(t.String(32)),
	Bump = Net.ToClientArgs(function(_code: number, _value: number) end)(t.U8, t.F32),
	NestedU = Net.ToClient(t.Wrap(t.U8, function(v: number): number
		nestedFaces.Note.FireAll(`nested {v}`)
		return v
	end, function(v: number): number
		return v
	end)),
	NestedOne = Net.ToClient(t.Wrap(t.U8, function(v: number): number
		nestedFaces.Note.Fire(nestedTarget, `one {v}`)
		return v
	end, function(v: number): number
		return v
	end)),
	ThrowOne = Net.ToClient(t.Wrap(t.U8, function(v: number): number
		nestedFaces.Note.Fire(nestedTarget, `one {v}`)
		if v == 99 then
			error("converter failed")
		end
		return v
	end, function(v: number): number
		return v
	end)),
	Rec = Net.ToClient(t.Wrap(t.U8, function(v: number): number
		if v > 0 then
			nestedFaces.Rec.FireAll(v - 1)
		end
		return v
	end, function(v: number): number
		return v
	end)),
	QuietAll = Net.ToClientArgs(function(_a: number) end, { OnInvalid = "Drop" })(t.U8),
	-- QueueBeforeReady is false, so a loading player's copy drops.
	Faint = Net.ToClient(t.U8, { Priority = "Low" }),
	Ping = Net.ToServerArgs(function(_code: number, _value: number) end, { Hot = true })(t.U8, t.F32),
	Report = Net.ToServer(t.Struct({ a = t.U8, s = t.String(16) })),
	Tick = Net.ToServer(t.U16),
	Move = Net.ToServerArgs(function(_a: number, _b: number) end, { Delivery = "Unreliable" })(t.U8, t.U16),
	Relay = Net.ToServer(t.Wrap(t.U8, function(v: number): number
		relayFaces.Tick.Fire(v + 1000)
		return v
	end, function(v: number): number
		return v
	end)),
	Capped = Net.ToServerArgs(function(_a: number) end, { RateLimit = { PerSecond = 1, Burst = 2 } })(t.U8),
	Costly = Net.ToServerArgs(function(_a: number) end, { Cost = 200 })(t.U8),
	Quiet = Net.ToServerArgs(function(_a: number) end, { OnInvalid = "Drop" })(t.U8),
})
local Paths = Internal.BundleRecord(Bundle).ByPath

-- Late registration, replacement and mismatched defines can all change
-- the routing decision.
local LateAll = Net.Define("IntegrationFastPathLate", { Tell = Net.ToClient(t.U16) })
local Vague = Net.Define("IntegrationFastPathVague", {
	Puff = Net.ToClient(t.Struct({ id = t.U16, at = t.Vector3() }), { Delivery = "Unreliable" }),
	Name = Net.ToClient(t.String(200), { Delivery = "Unreliable", Priority = "Low" }),
	Hit = Net.ToClient(t.Struct({ part = t.Instance.BasePart, n = t.U8 }), { Delivery = "Unreliable" }),
	Pair = Net.ToClientArgs(function(_a: number, _b: number) end, { Delivery = "Unreliable" })(t.U8, t.F32),
	Nest = Net.ToClient(
		t.Wrap(t.U8, function(v: number): number
			nestedFaces.Name.FireAll(`nested {v}`)
			return v
		end, function(v: number): number
			return v
		end),
		{ Delivery = "Unreliable" }
	),
})
local GrantedAll = Net.Define("IntegrationFastPathGranted", { Banner = Net.ToClient(t.U8) }, { Audience = "Granted" })
local ShopServer = Net.Define("IntegrationFastPathShop", { Price = Net.ToClient(t.U8) })
local ShopClient = Net.Define("IntegrationFastPathShop", { Price = Net.ToClient(t.U16) })

-- Capture the bytes, refs, priority and member of record k.
local function record(s, k)
	local start = if k == 1 then 0 else s.Ends[k - 1]
	local refStart = if k == 1 then 0 else s.RefEnds[k - 1]
	local refs = {}
	for i = refStart + 1, s.RefEnds[k] do
		table.insert(refs, s.Refs[i])
	end
	return {
		Bytes = buffer.readstring(s.Buf, start, s.Ends[k] - start),
		Refs = refs,
		Prio = s.Prio[k],
		Member = s.Member[k],
	}
end

-- Mark Use active with no hook installed to force the general path without
-- changing the payload.
local function forceGeneral(rt, on: boolean)
	rt.Use.Active = on
	rt._UseOutbound = on
	require(Signet.Sched.Armed).Open(rt)
end

-- Send through the fast path and then the general path. Return the two adjacent records
-- at k and k + 1.
local function both(rt, s, send)
	local k = s.Count + 1
	send()
	expect(s.Count).toBe(k)
	forceGeneral(rt, true)
	send()
	forceGeneral(rt, false)
	expect(s.Count).toBe(k + 1)
	return record(s, k), record(s, k + 1)
end

local function snapshot(seed: number)
	local list = {}
	for i = 1, 40 do
		list[i] = {
			id = seed * 100 + i,
			pos = Vector3.new(i * 1.5, -i, seed + 0.25),
			alive = i % 3 ~= 0,
			crouching = i % 5 == 0,
		}
	end
	return list
end

describe("send fast paths (CPU pass)", function()
	it("FireAll on the B lane writes the general path's bRecord, refs, priority and member", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local bs = server.Sched.BStream
		local snaps, tagged = 0, {}
		sim.As(alice).Snap.On(function(list)
			snaps += 1
			expect(#list).toBe(40)
		end)
		sim.As(alice).Tagged.On(function(v)
			table.insert(tagged, v)
		end)
		local fast, general = both(server, bs, function()
			sim.Server.Snap.FireAll(snapshot(3))
		end)
		expect(fast.Bytes).toEqualBytes(general.Bytes)
		expect(fast.Prio).toBe(general.Prio)
		expect(fast.Member).toBe(general.Member)
		local part = Instance.new("Part")
		part.Parent = workspace
		local fastRef, generalRef = both(server, bs, function()
			sim.Server.Tagged.FireAll({ part = part, n = 9 })
		end)
		expect(fastRef.Bytes).toEqualBytes(generalRef.Bytes)
		expect(fastRef.Refs).toEqual({ part })
		expect(generalRef.Refs).toEqual({ part })
		sim.Step(2)
		expect(snaps).toBe(2)
		expect(#tagged).toBe(2)
		expect(tagged[1].n).toBe(9)
		expect(tagged[2].n).toBe(9)
		part:Destroy()
	end)

	it("FireAll of an Unreliable event writes the general path's record on the V lane", function()
		local sim = track.Loopback(Vague, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local S, vs = sim.Server, server.Sched.VStream
		nestedFaces = S
		local part = Instance.new("Part")
		part.Parent = workspace
		local members = Internal.BundleRecord(Vague).ByPath
		local direct, plains, appendB, appendStructB = 0, 0, Stream.AppendB, Stream.AppendStructB
		Stream.AppendB = function(...)
			direct += 1
			return appendB(...)
		end
		Stream.AppendStructB = function(...)
			local status, bodyLen = appendStructB(...)
			direct += if status == nil then 1 else 0
			return status, bodyLen
		end
		local cases = {
			{ "Puff", 1, { id = 7, at = Vector3.new(1, 2, 3) } },
			{ "Puff", 1, setmetatable({ id = 8 }, { __index = { at = Vector3.one } }) },
			{ "Name", 1, "Ada" },
			{ "Name", 1, string.rep("x", 150) },
			{ "Hit", 1, { part = part, n = 9 } },
			{ "Pair", 1, 5, 0.5 },
			{ "Nest", 2, 5 },
		} :: { any }
		local ok, err = pcall(function()
			for _, case in cases do
				local ms = Internal.Runtime.Member(server, members[case[1]])
				local out = {}
				for pass = 1, 2 do
					forceGeneral(server, pass == 2)
					local taps, k = {}, vs.Count
					server.Debug.Tap = function(way, player, tapped, lane, bytes, ...)
						table.insert(taps, { way, tostring(player), tapped.FullName, lane, bytes, ... })
					end
					server.Sched.Hot = false
					local sent, bytes, before = ms.Stats.Sent, ms.Stats.BytesOut, direct
					S[case[1]].FireAll(table.unpack(case, 3))
					server.Debug.Tap = nil
					local records = {}
					for i = k + 1, vs.Count do
						local r: any = record(vs, i)
						r.Born, r.Gen = vs.Born[i], vs.Gen[i]
						table.insert(records, r)
					end
					expect(#records).toBe(case[2])
					local custom = type(case[3]) == "table" and getmetatable(case[3]) ~= nil
					local plain = ms.Record.Payload.S2C._EncodeMode ~= nil and not custom
					expect(direct - before).toBe(if pass == 1 and plain then 1 else 0)
					plains += if plain then 1 else 0
					out[pass] = {
						Records = records,
						Taps = taps,
						Sent = ms.Stats.Sent - sent,
						BytesOut = ms.Stats.BytesOut - bytes,
						Hot = server.Sched.Hot,
					}
				end
				forceGeneral(server, false)
				expect(out[1]).toEqual(out[2])
				expect(out[1].Sent).toBe(1)
				expect(out[1].Hot).toBe(true)
				expect(out[1].Taps[#out[1].Taps][4]).toBe("V")
			end
			local texts = {}
			for pass = 1, 2 do
				forceGeneral(server, pass == 2)
				local count = vs.Count
				local fine, text = pcall(S.Puff.FireAll, { id = 1, at = "north" })
				expect({ fine, vs.Count }).toEqual({ false, count })
				texts[pass] = text
			end
			forceGeneral(server, false)
			expect(texts[1]).toBe(texts[2])
			expect(plains >= 2 * 2).toBe(true) -- Puff and Pair
			local count = vs.Count
			S.Puff.FireAllEach({ { id = 1, at = Vector3.zero }, { id = 1, at = Vector3.one } })
			expect(vs.Count).toBe(count + 2)
		end)
		Stream.AppendB, Stream.AppendStructB = appendB, appendStructB
		if not ok then
			error(err, 0)
		end
		local got = {}
		for _, name in { "Puff", "Name", "Hit", "Pair", "Nest" } do
			sim.As(alice)[name].On(function()
				got[name] = (got[name] or 0) + 1
			end)
		end
		sim.Step(3)
		expect(got).toEqual({ Puff = 6, Name = 6, Hit = 2, Pair = 2, Nest = 2 })
		expect(#sim.Violations(alice)).toBe(0)
		part:Destroy()
		nestedFaces = nil
	end)

	it("FireAll's in-place length field takes 1, 2 or 3 bytes; a FireAll nested in its converter goes first", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local bs = server.Sched.BStream
		nestedFaces = sim.Server
		local got = {}
		for _, name in { "Shout", "Snap", "Big", "Nested" } do
			sim.As(alice)[name].On(function(v)
				table.insert(got, name .. ":" .. (if type(v) == "table" then tostring(#v) else tostring(v)))
			end)
		end
		sim.Server.Shout.FireAll("epoch")
		local function compare(send): { string }
			local lists = {}
			for pass = 1, 2 do
				forceGeneral(server, pass == 2)
				local k = bs.Count + 1
				send()
				local list = {}
				for i = k, bs.Count do
					table.insert(list, record(bs, i).Bytes)
				end
				lists[pass] = list
			end
			forceGeneral(server, false)
			expect(lists[1]).toEqual(lists[2])
			return lists[1]
		end
		-- Count the length bytes after the variable-length id.
		local function lengthBytes(bytes: string): number
			local i = 1
			while string.byte(bytes, i) >= 0x80 do
				i += 1
			end
			local n = 1
			while string.byte(bytes, i + n) >= 0x80 do
				n += 1
			end
			return n
		end
		local short = compare(function()
			sim.Server.Shout.FireAll("hi")
		end)
		expect(#short).toBe(1)
		expect(lengthBytes(short[1])).toBe(1)
		local snap = compare(function()
			sim.Server.Snap.FireAll(snapshot(4))
		end)
		expect(lengthBytes(snap[1])).toBe(2)
		local list = table.create(3000)
		for i = 1, 3000 do
			list[i] = i * 7919 % 4294967296
		end
		local big = compare(function()
			sim.Server.Big.FireAll(list)
		end)
		expect(lengthBytes(big[1])).toBe(3)
		local nested = compare(function()
			sim.Server.Nested.FireAll(5)
		end)
		expect(#nested).toBe(2)
		sim.Step(12)
		expect(got).toEqual({
			"Shout:epoch",
			"Shout:hi",
			"Shout:hi",
			"Snap:40",
			"Snap:40",
			"Big:3000",
			"Big:3000",
			"Shout:nested 5",
			"Nested:5",
			"Shout:nested 5",
			"Nested:5",
		})
		nestedFaces = nil
	end)

	it("FireAll stages the general path's canonical copy for a player still loading; it arrives once", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.2 })
		local server = Harness.Server(sim)
		local got = {}
		sim.As(alice).Tagged.On(function(v)
			table.insert(got, v.n)
		end)
		local part = Instance.new("Part")
		part.Parent = workspace
		sim.Server.Tagged.FireAll({ part = part, n = 1 })
		local session = Harness.Session(sim, alice)
		expect(session).never.toBeNil()
		-- A loading session takes canonical copies.
		expect(session.DrainComplete).never.toBe(true)
		local fast, general = both(server, session.Rel, function()
			sim.Server.Tagged.FireAll({ part = part, n = 2 })
		end)
		expect(fast.Bytes).toEqualBytes(general.Bytes)
		expect(fast.Refs).toEqual({ part })
		expect(general.Refs).toEqual({ part })
		expect(fast.Prio).toBe(general.Prio)
		expect(fast.Member).toBe(general.Member)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		sim.Step(3)
		expect(got).toEqual({ 1, 2, 2 })
		part:Destroy()
	end)

	it("Fire to a ready player through the armed closure writes the general path's record and counts", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local rel = Harness.Session(sim, alice).Rel
		local got = {}
		sim.As(alice).Note.On(function(v)
			table.insert(got, v)
		end)
		sim.As(alice).Bump.On(function(code, value)
			table.insert(got, `{code}/{value}`)
		end)
		sim.Server.Note.Fire(alice, "first")
		sim.Server.Bump.Fire(alice, 1, 0.5)
		local port = 0
		local fire = Runtime.Fire
		Runtime.Fire = function(rt, ...)
			if rt == server then
				port += 1
			end
			return fire(rt, ...)
		end
		local taps = {}
		server.Debug.Tap = function(dir, player, ms, lane, bytes, ...)
			table.insert(taps, { dir, player, ms.FullName, lane, bytes, ... })
		end
		for _, case in { { "Note", "hello there" }, { "Bump", 7, 0.25 } } do
			local name = case[1]
			local ms = Runtime.Member(server, Paths[name])
			expect(ms.Fast).never.toBeNil()
			local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
			local k = rel.Count + 1
			local session = Harness.Session(sim, alice)
			session._Marked = false
			table.clear(server.Sched.Active)
			sim.Server[name].Fire(alice, table.unpack(case, 2))
			expect(port).toBe(0)
			expect(server.Sched.Active[1]).toBe(session)
			expect(session._Marked).toBe(true)
			forceGeneral(server, true)
			sim.Server[name].Fire(alice, table.unpack(case, 2))
			forceGeneral(server, false)
			expect(port).toBe(1)
			port = 0
			expect(rel.Count).toBe(k + 1)
			local fast, general = record(rel, k), record(rel, k + 1)
			expect(fast.Bytes).toEqualBytes(general.Bytes)
			expect(fast.Prio).toBe(general.Prio)
			expect(fast.Member).toBe(general.Member)
			expect(rel.Born[k]).toBe(rel.Born[k + 1])
			expect(ms.Stats.Sent - sent).toBe(2)
			expect(ms.Stats.BytesOut - bytesOut).toBe(2 * #fast.Bytes)
			expect(#taps).toBe(2)
			expect(taps[1]).toEqual(taps[2])
			expect(taps[1][2]).toBe(alice)
			table.clear(taps)
		end
		server.Debug.Tap = nil
		Runtime.Fire = fire
		sim.Step(2)
		expect(got).toEqual({ "first", "1/0.5", "hello there", "hello there", "7/0.25", "7/0.25" })
	end)

	it(
		"the server's armed closure leaves a player it cannot route Direct, and failures, to the general path",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true })
			local alice = sim.Players[1]
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 300, "Ready")
			local server = Harness.Server(sim)
			local got = {}
			local function listen(name, player)
				sim.As(player).Bump.On(function(code)
					table.insert(got, `{name}:{code}`)
				end)
			end
			listen("alice", alice)
			sim.Server.Bump.Fire(alice, 1, 1)
			local bump = Runtime.Member(server, Paths.Bump)
			expect(bump.Fast).never.toBeNil()
			local bob = sim.AddPlayer({ LoadDelay = 0.2 })
			listen("bob", bob)
			-- Bob is still loading, so the closure must let the general path queue the
			-- record for his drain.
			local session = Harness.Session(sim, bob)
			expect(session).never.toBeNil()
			expect(session.DrainComplete).never.toBe(true)
			sim.Server.Bump.Fire(bob, 2, 1)
			sim.Server.Bump.Fire(alice, 3, 1)
			expect(bump.Fast).never.toBeNil()
			local rel = Harness.Session(sim, alice).Rel
			local count = rel.Count
			local fastOk, fastErr = pcall(sim.Server.Bump.Fire, alice, 256, 1)
			forceGeneral(server, true)
			local generalOk, generalErr = pcall(sim.Server.Bump.Fire, alice, 256, 1)
			forceGeneral(server, false)
			expect(fastOk).toBe(false)
			expect(generalOk).toBe(false)
			expect(fastErr).toBe(generalErr)
			expect(rel.Count).toBe(count)
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, bob)
			end, 300, "Ready")
			sim.Step(3)
			expect(got).toEqual({ "alice:1", "alice:3", "bob:2" })
		end
	)

	it("a client Fire through the armed closure writes the general path's record, charges and counts", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local cs = client.Client
		local C = sim.As(alice)
		local got = {}
		for _, name in { "Ping", "Report", "Tick", "Move" } do
			sim.Server[name].On(function(_, ...)
				table.insert(got, { name, ... })
			end)
		end
		C.Ping.Fire(1, 0.25)
		C.Report.Fire({ a = 1, s = "x" })
		C.Tick.Fire(1)
		C.Move.Fire(1, 2)
		local port = 0
		local fire = Runtime.Fire
		Runtime.Fire = function(rt, ...)
			if rt == client then
				port += 1
			end
			return fire(rt, ...)
		end
		local events = cs.Mirror.Events
		for _, case in
			{
				{ "Ping", cs.Rel, 7, 0.5 },
				{ "Report", cs.Rel, { a = 9, s = "hello" } },
				{ "Tick", cs.Rel, 65535 },
				{ "Move", cs.Dgram, 3, 4 },
			}
		do
			local name, stream = case[1], case[2]
			local ms = Runtime.Member(client, Paths[name])
			expect(ms.Fast).never.toBeNil()
			local before, rate = events.Tokens, ms.RateBucket.Tokens
			local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
			local k = stream.Count + 1
			C[name].Fire(table.unpack(case, 3))
			expect(port).toBe(0)
			forceGeneral(client, true)
			C[name].Fire(table.unpack(case, 3))
			forceGeneral(client, false)
			expect(port).toBe(1)
			port = 0
			expect(stream.Count).toBe(k + 1)
			local fast, general = record(stream, k), record(stream, k + 1)
			expect(fast.Bytes).toEqualBytes(general.Bytes)
			expect(fast.Prio).toBe(general.Prio)
			expect(fast.Member).toBe(general.Member)
			expect(stream.Born[k]).toBe(stream.Born[k + 1])
			expect(stream.Gen[k]).toBe(stream.Gen[k + 1])
			expect(before - events.Tokens).toBeCloseTo(2, 5)
			expect(rate - ms.RateBucket.Tokens).toBeCloseTo(2, 5)
			expect(ms.Stats.Sent - sent).toBe(2)
			expect(ms.Stats.BytesOut - bytesOut).toBe(2 * #fast.Bytes)
		end
		Runtime.Fire = fire
		sim.Step(2)
		expect(got).toEqual({
			{ "Ping", 1, 0.25 },
			{ "Report", { a = 1, s = "x" } },
			{ "Tick", 1 },
			{ "Ping", 7, 0.5 },
			{ "Ping", 7, 0.5 },
			{ "Report", { a = 9, s = "hello" } },
			{ "Report", { a = 9, s = "hello" } },
			{ "Tick", 65535 },
			{ "Tick", 65535 },
			{ "Move", 1, 2 },
			{ "Move", 3, 4 },
			{ "Move", 3, 4 },
		})
	end)

	it("the armed closure raises, drops, taps and ticks the watchdog as the general path does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local valid = { Ping = { 1, 1 }, Report = { { a = 1, s = "" } } }
		C.Ping.Fire(1, 1)
		C.Report.Fire({ a = 1, s = "" })
		C.Quiet.Fire(1)
		local rel = client.Client.Rel
		local count = rel.Count
		for _, case in
			{
				{ "Ping", 300, 1 },
				{ "Ping", "7", 1 },
				{ "Ping", 1 },
				{ "Report", { a = 1000, s = "" } },
			}
		do
			local name = case[1]
			local face = C[name]
			expect(Runtime.Member(client, Paths[name]).Fast).never.toBeNil()
			local events = client.Client.Mirror.Events
			local before = events.Tokens
			local fastOk, fastErr = pcall(face.Fire, table.unpack(case, 2))
			expect(before - events.Tokens).toBeCloseTo(1, 5)
			forceGeneral(client, true)
			local generalOk, generalErr = pcall(face.Fire, table.unpack(case, 2))
			forceGeneral(client, false)
			expect(before - events.Tokens).toBeCloseTo(2, 5)
			expect(fastOk).toBe(false)
			expect(generalOk).toBe(false)
			expect(fastErr).toBe(generalErr)
			expect((string.find(tostring(fastErr), `Signet: IntegrationFastPath.{name}.Fire: `, 1, true))).never.toBeNil()
			expect(rel.Count).toBe(count)
			face.Fire(table.unpack(valid[name]))
			count = rel.Count
		end
		local quiet = Runtime.Member(client, Paths.Quiet)
		expect(quiet.Fast).never.toBeNil()
		C.Quiet.Fire(300)
		expect(quiet.Stats.Dropped.Invalid).toBe(1)
		expect(rel.Count).toBe(count)
		local taps = {}
		client.Debug.Tap = function(dir, player, ms, lane, bytes, ...)
			table.insert(taps, { dir, player == nil, ms.FullName, lane, bytes, ... })
		end
		C.Ping.Fire(5, 0.5, "extra")
		forceGeneral(client, true)
		C.Ping.Fire(5, 0.5, "extra")
		forceGeneral(client, false)
		client.Debug.Tap = nil
		expect(#taps).toBe(2)
		expect(taps[1]).toEqual(taps[2])
		expect(taps[1]).toEqual({ "Out", true, "IntegrationFastPath.Ping", "R", 6, 5, 0.5, "extra" })
		C.Ping.Fire(1, 1)
		expect(Runtime.Member(client, Paths.Ping).Fast).never.toBeNil()
		local p: any = client
		local every = require(Signet.Core.Defaults).Caps.WatchdogEveryFires
		p._Fires = every - 3
		C.Ping.Fire(1, 1)
		C.Ping.Fire(1, 1)
		expect(p._Fires).toBe(every - 1)
		local port = 0
		local fire = Runtime.Fire
		Runtime.Fire = function(rt, ...)
			if rt == client then
				port += 1
			end
			return fire(rt, ...)
		end
		C.Ping.Fire(1, 1)
		Runtime.Fire = fire
		expect(port).toBe(1)
		expect(p._Fires).toBe(0)
	end)

	it(
		"the armed closure leaves a mirror refusal to the general path: dropped and counted once, tokens as before",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local C = sim.As(alice)
			local rel = client.Client.Rel
			local got = 0
			sim.Server.Capped.On(function()
				got += 1
			end)
			C.Capped.Fire(1)
			local capped = Runtime.Member(client, Paths.Capped)
			expect(capped.Fast).never.toBeNil()
			C.Capped.Fire(2)
			local count = rel.Count
			C.Capped.Fire(3)
			expect(rel.Count).toBe(count)
			expect(capped.Stats._ByReason.RateLocal).toBe(1)
			expect(capped.Fast).never.toBeNil()
			-- When the global mirror refuses the send, both paths must refund the
			-- member's token.
			C.Ping.Fire(1, 1)
			local ping = Runtime.Member(client, Paths.Ping)
			expect(ping.Fast).never.toBeNil()
			local events = client.Client.Mirror.Events
			events.Tokens = 0
			events.Last = client.FrameNow
			local rate = ping.RateBucket.Tokens
			count = rel.Count
			C.Ping.Fire(2, 2)
			expect(rel.Count).toBe(count)
			expect(ping.Stats._ByReason.GlobalLocal).toBe(1)
			expect(rate - ping.RateBucket.Tokens).toBeCloseTo(1, 5)
			events.Tokens = events.Cap
			sim.Step(2)
			expect(got).toBe(2)
		end
	)

	it("a client send inside an armed send's encode goes first, as on the general path", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		relayFaces = C
		local got = {}
		for _, name in { "Relay", "Tick" } do
			sim.Server[name].On(function(_, v)
				table.insert(got, `{name}:{v}`)
			end)
		end
		C.Tick.Fire(1)
		C.Relay.Fire(1)
		expect(Runtime.Member(client, Paths.Relay).Fast).never.toBeNil()
		expect(Runtime.Member(client, Paths.Tick).Fast).never.toBeNil()
		local rel = client.Client.Rel
		local lists = {}
		for pass = 1, 2 do
			forceGeneral(client, pass == 2)
			local k = rel.Count + 1
			C.Relay.Fire(5)
			local list = {}
			for i = k, rel.Count do
				table.insert(list, record(rel, i).Bytes)
			end
			lists[pass] = list
		end
		forceGeneral(client, false)
		expect(#lists[1]).toBe(2)
		expect(lists[1]).toEqual(lists[2])
		sim.Step(2)
		expect(got).toEqual({ "Tick:1", "Tick:1001", "Relay:1", "Tick:1005", "Relay:5", "Tick:1005", "Relay:5" })
		relayFaces = nil
	end)

	it("the armed closure disarms on a new key series and while a Net.Use hook is registered", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local got = {}
		sim.Server.Ping.On(function(_, code)
			table.insert(got, code)
		end)
		local readies = 0
		sim.ServerNet.Server.OnReady(function()
			readies += 1
		end)
		local ping = Runtime.Member(client, Paths.Ping)
		C.Ping.Fire(1, 1)
		local first = ping.Fast
		expect(first).never.toBeNil()
		C.Ping.Fire(2, 1)
		sim.Step(2)
		-- REHELLO starts a new key series and clears the ids. The next call must disarm
		-- the closure so sends can queue.
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		Harness.StepUntil(sim, function()
			return client.Client.IdsC2S == nil
		end, 60, "the REHELLO")
		C.Ping.Fire(3, 1)
		expect(ping.Fast).toBeNil()
		Harness.StepUntil(sim, function()
			return readies == 1 and client.Client.State == "Ready"
		end, 300, "re-key")
		C.Ping.Fire(4, 1)
		local second = ping.Fast
		expect(second).never.toBeNil()
		expect(second).never.toBe(first)
		C.Ping.Fire(5, 1)
		sim.Step(2)
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		Harness.StepUntil(sim, function()
			return readies == 2 and client.Client.State == "Ready"
		end, 300, "second re-key")
		expect(ping.Fast).toBe(second)
		C.Ping.Fire(6, 1)
		expect(ping.Fast).never.toBeNil()
		expect(ping.Fast).never.toBe(second)
		local seen = 0
		sim.ClientNet(alice).Use({
			Name = "IntegrationFastPathArmed",
			Outbound = function()
				seen += 1
				return true
			end,
		})
		C.Ping.Fire(7, 1)
		C.Ping.Fire(8, 1)
		expect(seen).toBe(2)
		expect(ping.Fast).toBeNil()
		sim.Step(3)
		expect(got).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8 })
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("an inbound-only Net.Use hook keeps the send fast paths and still sees every received event", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		local seen = { Server = 0, Client = 0 }
		sim.ServerNet.Use({
			Name = "IntegrationFastPathInbound",
			Inbound = function()
				seen.Server += 1
				return true
			end,
		})
		sim.ClientNet(alice).Use({
			Name = "IntegrationFastPathInbound",
			Inbound = function()
				seen.Client += 1
				return true
			end,
		})
		local port = 0
		local fire = Runtime.Fire
		Runtime.Fire = function(...)
			port += 1
			return fire(...)
		end
		for i = 1, 3 do
			sim.As(alice).Ping.Fire(i, 0.5)
			sim.Server.Note.Fire(alice, `n{i}`)
		end
		Runtime.Fire = fire
		expect(port).toBe(2)
		expect(Runtime.Member(client, Paths.Ping).Fast).never.toBeNil()
		expect(Runtime.Member(server, Paths.Note).Fast).never.toBeNil()
		sim.Step(3)
		expect(seen).toEqual({ Server = 3, Client = 3 })
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("takes the general path whenever it must: outbound hooks run, a resimulated Fire is dropped", function()
		local sim = Harness.Resimulating(track.Loopback, Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local seen = 0
		sim.ClientNet(alice).Use({
			Name = "IntegrationFastPathHook",
			Outbound = function()
				seen += 1
				return true
			end,
		})
		sim.As(alice).Ping.Fire(1, 1)
		expect(seen).toBe(1)
		local resimulating = client.Host.IsResimulating
		client.Host.IsResimulating = function()
			return true
		end
		local count = client.Client.Rel.Count
		sim.As(alice).Ping.Fire(2, 2)
		client.Host.IsResimulating = resimulating
		expect(client.Client.Rel.Count).toBe(count)
		local ms = Runtime.Member(client, Internal.BundleRecord(Bundle).ByPath.Ping)
		expect(ms.Stats._ByReason.Resimulating).toBe(1)
	end)

	it(
		"the armed closure runs sendReady's tests on every call (its inlined copy): each one declines, charging nothing",
		function()
			local sim = Harness.Resimulating(track.Loopback, Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local Env = require(Signet.Core.Env)
			sim.As(alice).Ping.Fire(1, 1)
			local ping = Runtime.Member(client, Paths.Ping)
			local armed = ping.Fast
			expect(armed).never.toBeNil()
			local p: any = client
			local events, rate = client.Client.Mirror.Events, ping.RateBucket
			local function declines()
				local fires, tokens, own, count = p._Fires, events.Tokens, rate.Tokens, client.Client.Rel.Count
				expect(armed(2, 2)).toBe(false)
				expect(p._Fires).toBe(fires)
				expect(events.Tokens).toBe(tokens)
				expect(rate.Tokens).toBe(own)
				expect(client.Client.Rel.Count).toBe(count)
				expect(ping.Fast).toBe(armed)
			end
			-- An owner failure closes the gate until Lifecycle calls Sched/Armed.Open
			-- on recovery. The closure must decline sends while staying armed.
			local Armed = require(Signet.Sched.Armed)
			p._OwnerFailed = true
			Armed.Open(client)
			declines()
			p._OwnerFailed = false
			Armed.Open(client)
			Env.Override({ Actor = true })
			Env.InActor()
			declines()
			Env.Override(nil)
			local resimulating = client.Host.IsResimulating
			client.Host.IsResimulating = function()
				return true
			end
			declines()
			client.Host.IsResimulating = resimulating
			local count = client.Client.Rel.Count
			expect(armed(3, 3)).toBe(true)
			expect(client.Client.Rel.Count).toBe(count + 1)
		end
	)

	-- Compare the armed closure's inline refill with Bucket.Take at the
	-- same clock readings.
	it("the armed closure's bucket takes are Bucket.Take's, step for step (its inlined copy)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local Bucket = require(Signet.Gate.Bucket)
		local C = sim.As(alice)
		local p: any = client
		local rel = client.Client.Rel
		local events = client.Client.Mirror.Events
		local FIELDS = { "Tokens", "Last", "Credit", "CreditUntil" }
		local frameNow, fires = p.FrameNow, p._Fires
		local function lockstep(name: string, script: (any) -> ())
			events.Tokens = events.Cap
			C[name].Fire(1)
			local ms = Runtime.Member(client, Paths[name])
			local armed = ms.Fast
			expect(armed).never.toBeNil()
			local rate, cost = ms.RateBucket, ms.Record.Options.Cost
			local shadow = { Rate = table.clone(rate), Events = table.clone(events) }
			local base = if p.FrameNow > 0 then p.FrameNow else client.Clock.Now()
			local steps = 0
			local api = {}
			function api.Fire(offset: number)
				steps += 1
				local at = base + offset
				p.FrameNow = at
				-- Keep the WatchdogEveryFires tick out of the comparison.
				p._Fires = 0
				local count = rel.Count
				local want = Bucket.Take(shadow.Rate, 1, at)
				if want and not Bucket.Take(shadow.Events, cost, at) then
					Bucket.Refund(shadow.Rate, 1)
					want = false
				end
				local got = armed(steps % 200)
				expect({ name, steps, offset, got }).toEqual({ name, steps, offset, want })
				expect(rel.Count).toBe(count + (if want then 1 else 0))
				for _, pair in { { "Rate", rate }, { "Events", events } } do
					local label, live = pair[1], pair[2]
					for _, key in FIELDS do
						expect({ name, steps, offset, label, key, live[key] }).toEqual({
							name,
							steps,
							offset,
							label,
							key,
							shadow[label][key],
						})
					end
				end
				return want
			end
			function api.Set(label: string, key: string, value: number)
				local live = if label == "Rate" then rate else events
				live[key] = value
				shadow[label][key] = value
			end
			-- Give both buckets the same gap credit from tokens that
			-- would otherwise spill.
			function api.Credit(label: string, gap: number, offset: number, spilled: number)
				local live = if label == "Rate" then rate else events
				api.Set(label, "Spilled", spilled)
				Bucket.Credit(live, gap, base + offset)
				Bucket.Credit(shadow[label], gap, base + offset)
				expect(live.Credit).toBe(shadow[label].Credit)
				return live.Credit
			end
			api.Rate, api.Cost = rate, cost
			script(api)
			expect(ms.Fast).toBe(armed)
		end

		lockstep("Capped", function(api)
			expect(api.Rate.Cap).toBe(2)
			expect(api.Fire(0)).toBe(true)
			expect(api.Fire(0)).toBe(false)
			expect(api.Fire(0)).toBe(false)
			expect(api.Fire(0.5)).toBe(false) -- refill of 0.45 tokens
			expect(api.Fire(0.5)).toBe(false)
			expect(api.Fire(1.7)).toBe(true) -- 0.45 plus a refill of 1.08
			expect(api.Fire(11.7)).toBe(true)
			expect(api.Fire(11.7)).toBe(true)
			expect(api.Fire(11.7)).toBe(false)
			-- A timestamp before Last must leave Last unchanged and add no tokens.
			expect(api.Fire(11.2)).toBe(false)
			expect(api.Credit("Rate", 5.2, 11.75, 2.6)).toBeGreaterThan(2)
			expect(api.Fire(11.75)).toBe(true)
			expect(api.Fire(11.75)).toBe(true)
			expect(api.Fire(11.75)).toBe(false)
			expect(api.Fire(22)).toBe(true)
			expect(api.Fire(22)).toBe(true)
			expect(api.Fire(22)).toBe(false)
			expect(api.Rate.Credit).toBe(0)
			-- If the global mirror refuses after the member pays, the member must get
			-- its token back.
			expect(api.Fire(30)).toBe(true)
			api.Set("Events", "Tokens", 0.4)
			api.Set("Events", "Last", p.FrameNow)
			expect(api.Fire(30)).toBe(false)
			expect(api.Rate.Tokens).toBe(1)
			expect(api.Fire(30.001)).toBe(false)
			expect(api.Fire(30.002)).toBe(true)
			api.Set("Rate", "Tokens", 2)
			api.Set("Events", "Tokens", 0.2)
			expect(api.Credit("Events", 5.2, 30.002, 100)).toBeGreaterThan(1)
			expect(api.Fire(30.002)).toBe(true)
			expect(api.Fire(30.002)).toBe(true)
		end)

		-- Costly uses Cost 200 and the Default rate limit. A seeded sequence mixes idle
		-- gaps, bursts at one timestamp, empty mirrors and gap credit.
		lockstep("Costly", function(api)
			local rng = Random.new(53)
			local GAPS = { 0, 0, 0, 0.0005, 0.004, 1 / 60, 0.3, 1.2, 4 }
			local offset, sent, refused = 0, 0, 0
			for _ = 1, 150 do
				offset += GAPS[rng:NextInteger(1, #GAPS)]
				local roll = rng:NextInteger(1, 25)
				if roll == 1 then
					api.Set("Events", "Tokens", rng:NextNumber() * api.Cost * 1.5)
				elseif roll == 2 then
					local label = if rng:NextInteger(1, 2) == 1 then "Rate" else "Events"
					api.Credit(label, rng:NextNumber() * 6, offset, 1e6)
				end
				if api.Fire(offset) then
					sent += 1
				else
					refused += 1
				end
			end
			expect(sent).toBeGreaterThan(5)
			expect(refused).toBeGreaterThan(5)
		end)
		p.FrameNow, p._Fires = frameNow, fires
	end)

	it(
		"after an idle stretch the armed closure sends one burst: then RateLocal, or GlobalLocal for the mirror",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local C = sim.As(alice)
			local rel = client.Client.Rel
			local got = { Capped = 0, Costly = 0 }
			for name in got do
				sim.Server[name].On(function()
					got[name] += 1
				end)
			end
			C.Capped.Fire(1)
			C.Costly.Fire(1)
			local capped, costly = Runtime.Member(client, Paths.Capped), Runtime.Member(client, Paths.Costly)
			expect(capped.Fast).never.toBeNil()
			expect(costly.Fast).never.toBeNil()
			local port = 0
			local fire = Runtime.Fire
			Runtime.Fire = function(rt, ...)
				if rt == client then
					port += 1
				end
				return fire(rt, ...)
			end
			-- Let both buckets refill to capacity before sending more
			-- than the allowed burst.
			sim.Run(5)
			local count = rel.Count
			for i = 1, 5 do
				C.Capped.Fire(i)
			end
			expect(rel.Count - count).toBe(2)
			expect(port).toBe(3)
			expect(capped.Stats._ByReason.RateLocal).toBe(3)
			expect(capped.Stats._ByReason.GlobalLocal or 0).toBe(0)
			-- A global refusal still needs to leave the member's limiter in the same
			-- state on both paths.
			sim.Run(5)
			port = 0
			count = rel.Count
			for i = 1, 8 do
				C.Costly.Fire(i)
			end
			Runtime.Fire = fire
			expect(rel.Count - count).toBe(6)
			expect(port).toBe(2)
			expect(costly.Stats._ByReason.GlobalLocal).toBe(2)
			expect(costly.Stats._ByReason.RateLocal or 0).toBe(0)
			expect(costly.RateBucket.Tokens).toBe(costly.RateBucket.Cap - 8)
			expect(client.Client.Mirror.Events.Tokens).toBe(0)
			sim.Step(2)
			expect(got).toEqual({ Capped = 3, Costly = 7 })
			expect(sim.Violations(alice)).toEqual({})
		end
	)
end)

local function countPort(server, fn): number
	local port = 0
	local fireAll = Runtime.FireAll
	Runtime.FireAll = function(rt, ...)
		if rt == server then
			port += 1
		end
		return fireAll(rt, ...)
	end
	local ok, err = pcall(fn)
	Runtime.FireAll = fireAll
	if not ok then
		error(err, 0)
	end
	return port
end

local function pairs2(streams, ks)
	for i, s in streams do
		local k = ks[i]
		expect(s.Count).toBe(k + 1)
		local fast, general = record(s, k), record(s, k + 1)
		expect(fast.Bytes).toEqualBytes(general.Bytes)
		expect(fast.Refs).toEqual(general.Refs)
		expect(fast.Prio).toBe(general.Prio)
		expect(fast.Member).toBe(general.Member)
		expect(s.Born[k]).toBe(s.Born[k + 1])
		expect(s.Gen[k]).toBe(s.Gen[k + 1])
	end
end

local function nextOf(streams)
	local ks = {}
	for i, s in streams do
		ks[i] = s.Count + 1
	end
	return ks
end

-- A small Auto broadcast or a Never broadcast can arm the unicast path
-- after its first FireAll.
describe("the armed FireAll of unicast copies", function()
	it("writes the general path's copy into every player's Rel, and counts, taps and marks as it does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Harness.Server(sim)
		local got = {}
		for _, p in { alice, bob } do
			sim.As(p).Note.On(function(v)
				table.insert(got, `{p.Name}:{v}`)
			end)
			sim.As(p).Bump.On(function(code, value)
				table.insert(got, `{p.Name}:{code}/{value}`)
			end)
		end
		sim.Server.Note.FireAll("first")
		sim.Server.Bump.FireAll(1, 0.5)
		local taps = {}
		server.Debug.Tap = function(dir, player, ms, lane, bytes, ...)
			table.insert(taps, { dir, player == nil, ms.FullName, lane, bytes, ... })
		end
		local rels = { Harness.Session(sim, alice).Rel, Harness.Session(sim, bob).Rel }
		for _, case in { { "Note", "hello there" }, { "Bump", 7, 0.25 } } do
			local name = case[1]
			local ms = Runtime.Member(server, Paths[name])
			expect(ms.FastAll).never.toBeNil()
			expect(ms.SendPlan.UnicastAll).toBe(true)
			local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
			local ks = nextOf(rels)
			server.Sched.Dirty = false
			expect(countPort(server, function()
				sim.Server[name].FireAll(table.unpack(case, 2))
			end)).toBe(0)
			expect(server.Sched.Dirty).toBe(true)
			forceGeneral(server, true)
			expect(countPort(server, function()
				sim.Server[name].FireAll(table.unpack(case, 2))
			end)).toBe(1)
			forceGeneral(server, false)
			pairs2(rels, ks)
			expect(ms.Stats.Sent - sent).toBe(2)
			expect(ms.Stats.BytesOut - bytesOut).toBe(2 * #record(rels[1], ks[1]).Bytes)
			expect(#taps).toBe(2)
			expect(taps[1]).toEqual(taps[2])
			expect(taps[1][2]).toBe(true)
			expect(taps[1][4]).toBe("R")
			sim.Server[name].FireAll(table.unpack(case, 2))
			expect(ms.FastAll).never.toBeNil()
			table.clear(taps)
		end
		server.Debug.Tap = nil
		sim.Step(2)
		table.sort(got)
		expect(got).toEqual({
			"Player1:1/0.5",
			"Player1:7/0.25",
			"Player1:7/0.25",
			"Player1:7/0.25",
			"Player1:first",
			"Player1:hello there",
			"Player1:hello there",
			"Player1:hello there",
			"Player2:1/0.5",
			"Player2:7/0.25",
			"Player2:7/0.25",
			"Player2:7/0.25",
			"Player2:first",
			"Player2:hello there",
			"Player2:hello there",
			"Player2:hello there",
		})
		expect(sim.Violations(alice)).toEqual({})
		expect(sim.Violations(bob)).toEqual({})
	end)

	it("leaves a player it cannot route Direct to the general path's step: a loading player's copy waits", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true })
		local alice = sim.Players[1]
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		local server = Harness.Server(sim)
		local got = {}
		local function listen(name, player)
			sim.As(player).Bump.On(function(code)
				table.insert(got, `{name}:{code}`)
			end)
		end
		listen("alice", alice)
		sim.Server.Bump.FireAll(1, 1)
		local bump = Runtime.Member(server, Paths.Bump)
		expect(bump.FastAll).never.toBeNil()
		local bob = sim.AddPlayer({ LoadDelay = 0.2 })
		listen("bob", bob)
		local session = Harness.Session(sim, bob)
		expect(session).never.toBeNil()
		-- While Bob loads, copyTo puts his copy in the startup queue.
		expect(session.DrainComplete).never.toBe(true)
		local rels = { Harness.Session(sim, alice).Rel, session.Rel }
		local ks = nextOf(rels)
		expect(countPort(server, function()
			sim.Server.Bump.FireAll(2, 1)
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Bump.FireAll(2, 1)
		forceGeneral(server, false)
		pairs2(rels, ks)
		sim.Server.Bump.FireAll(3, 1)
		expect(bump.FastAll).never.toBeNil()
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, bob)
		end, 300, "Ready")
		sim.Step(3)
		expect(got).toEqual({ "alice:1", "alice:2", "alice:2", "alice:3", "bob:2", "bob:2", "bob:3" })
		expect(sim.Violations(alice)).toEqual({})
		expect(sim.Violations(bob)).toEqual({})
	end)

	it("raises, drops, defers to hooks and ticks the watchdog as the general path does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local rel = Harness.Session(sim, alice).Rel
		local notes = {}
		sim.As(alice).Note.On(function(v)
			table.insert(notes, v)
		end)
		sim.Server.Bump.FireAll(1, 1)
		sim.Server.QuietAll.FireAll(1)
		sim.Server.Note.FireAll("arm")
		local count = rel.Count
		for _, case in
			{
				{ "Bump", 300, 1 },
				{ "Bump", "7", 1 },
				{ "Bump", 1 },
				{ "Note", string.rep("x", 40) },
			}
		do
			local name = case[1]
			local ms = Runtime.Member(server, Paths[name])
			expect(ms.FastAll).never.toBeNil()
			local sent = ms.Stats.Sent
			local fastOk, fastErr = pcall(sim.Server[name].FireAll, table.unpack(case, 2))
			forceGeneral(server, true)
			local generalOk, generalErr = pcall(sim.Server[name].FireAll, table.unpack(case, 2))
			forceGeneral(server, false)
			expect(fastOk).toBe(false)
			expect(generalOk).toBe(false)
			expect(fastErr).toBe(generalErr)
			expect((string.find(tostring(fastErr), `Signet: IntegrationFastPath.{name}.FireAll: `, 1, true))).never.toBeNil()
			expect(rel.Count).toBe(count)
			expect(ms.Stats.Sent).toBe(sent)
			sim.Server[name].FireAll(table.unpack(if name == "Bump" then { 1, 1 } else { "arm" }))
			count = rel.Count
		end
		local quiet = Runtime.Member(server, Paths.QuietAll)
		expect(quiet.FastAll).never.toBeNil()
		sim.Server.QuietAll.FireAll(300)
		expect(quiet.Stats.Dropped.Invalid).toBe(1)
		expect(quiet.FastAll).never.toBeNil()
		expect(rel.Count).toBe(count)
		local note = Runtime.Member(server, Paths.Note)
		local seen = 0
		sim.ServerNet.Use({
			Name = "IntegrationFastPathAll",
			Outbound = function(_context, data)
				seen += 1
				return data ~= "veto"
			end,
		})
		expect(countPort(server, function()
			sim.Server.Note.FireAll("hooked")
			sim.Server.Note.FireAll("veto")
		end)).toBe(2)
		expect(seen).toBe(2)
		expect(note.FastAll).toBeNil()
		expect(note.Stats._ByReason.UseVeto).toBe(1)
		sim.ServerNet.Use({
			Name = "IntegrationFastPathAll",
			Inbound = function()
				return true
			end,
		})
		expect(countPort(server, function()
			sim.Server.Note.FireAll("again")
			sim.Server.Note.FireAll("armed")
		end)).toBe(1)
		expect(note.FastAll).never.toBeNil()
		local p: any = server
		local every = require(Signet.Core.Defaults).Caps.WatchdogEveryFires
		p._Fires = every - 2
		expect(countPort(server, function()
			sim.Server.Note.FireAll("tick")
		end)).toBe(0)
		expect(p._Fires).toBe(every - 1)
		expect(countPort(server, function()
			sim.Server.Note.FireAll("watchdog")
		end)).toBe(1)
		expect(p._Fires).toBe(0)
		sim.Step(2)
		expect(notes).toEqual({ "arm", "arm", "hooked", "again", "armed", "tick", "watchdog" })
		expect(sim.Violations(alice)).toEqual({})
	end)

	it("routes as routeServer: a mismatched player is counted, a late define is held in fire order", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0, Defines = { ShopServer } })
		local alice = sim.AddPlayer({ LoadDelay = 0.05 })
		local bob = sim.AddPlayer({ LoadDelay = 0.05 })
		-- Bob's stale client script gives Shop a different layout. Its failed
		-- acknowledgement leaves the define NotRequired.
		Runtime.Register(Harness.Client(sim, bob), Internal.BundleRecord(ShopClient))
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and Harness.Ready(sim, bob)
		end, 300, "Ready")
		sim.Step(3)
		local server = Harness.Server(sim)
		local shop = sim.ServerOf(ShopServer)
		local prices = {}
		sim.AsOf(ShopServer, alice).Price.On(function(v)
			table.insert(prices, v)
		end)
		shop.Price.FireAll(1)
		local price = Runtime.Member(server, Internal.BundleRecord(ShopServer).ByPath.Price)
		expect(price.FastAll).never.toBeNil()
		local aliceRel = Harness.Session(sim, alice).Rel
		local ks = nextOf({ aliceRel })
		local before = price.Stats._ByReason.NotRequired or 0
		expect(countPort(server, function()
			shop.Price.FireAll(2)
		end)).toBe(0)
		expect(price.Stats._ByReason.NotRequired).toBe(before + 1)
		forceGeneral(server, true)
		shop.Price.FireAll(2)
		forceGeneral(server, false)
		expect(price.Stats._ByReason.NotRequired).toBe(before + 2)
		pairs2({ aliceRel }, ks)
		-- Late registration gives each client a different hold window.
		local lateRecord = Internal.BundleRecord(LateAll)
		Runtime.Register(server, lateRecord)
		Runtime.Register(Harness.Client(sim, bob), lateRecord)
		sim.Step(3)
		local face = Internal.Faces.Build(server, lateRecord, "Server")
		local got = { [alice] = {}, [bob] = {} }
		local function listenLate(p)
			Internal.Faces.Build(Harness.Client(sim, p), lateRecord, "Client").Tell.On(function(v)
				table.insert(got[p], v)
			end)
		end
		listenLate(bob)
		local n = 0
		local function fire()
			n += 1
			face.Tell.FireAll(n)
		end
		fire()
		local tell = Runtime.Member(server, lateRecord.ByPath.Tell)
		expect(tell.FastAll).never.toBeNil()
		-- A new session can need its first hold queue after FireAll has already armed.
		local carol = sim.AddPlayer()
		got[carol] = {}
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, carol)
		end, 300, "Ready")
		local carolFrom = n + 1
		-- Sending inside the acknowledgement handler can append to a hold
		-- queue while it drains.
		local lateDs = server.DefinesByName.IntegrationFastPathLate
		local draining = 0
		sim.Server.Ping.On(function(who)
			local held = server.PlayerStates[who].Holds[lateDs]
			local session = Harness.Session(sim, who)
			local heldCount, relCount = if held ~= nil then held.Records.Count else 0, session.Rel.Count
			local acked = session.Acks[session.SlotOf[lateDs]] == 0
			fire()
			if held ~= nil and acked then
				draining += 1
				expect(held.Records.Count).toBe(heldCount + 1)
				expect(session.Rel.Count).toBe(relCount)
			end
		end)
		local port = countPort(server, function()
			for _ = 1, 10 do
				fire()
				Harness.Frames(sim, 1)
			end
			for _, p in { alice, carol } do
				Runtime.Register(Harness.Client(sim, p), lateRecord)
				listenLate(p)
				sim.As(p).Ping.Fire(1, 1)
				for _ = 1, 10 do
					fire()
					Harness.Frames(sim, 1)
				end
			end
		end)
		expect(port).toBe(0)
		sim.Step(10)
		local all, fromCarol = {}, {}
		for i = 1, n do
			all[i] = i
			if i >= carolFrom then
				table.insert(fromCarol, i)
			end
		end
		expect(n).toBe(33) -- 31 here and two from the Ping listener
		expect(draining).toBe(2)
		expect(got[bob]).toEqual(all)
		expect(got[alice]).toEqual(all)
		expect(got[carol]).toEqual(fromCarol)
		expect(server.PlayerStates[alice].Holds[lateDs]).toBeNil()
		expect(server.PlayerStates[carol].Holds[lateDs]).toBeNil()
		expect(sim.Violations(carol)).toEqual({})
		sim.Step(2)
		expect(prices).toEqual({ 1, 2, 2 })
		expect(sim.Violations(alice)).toEqual({})
		expect(sim.Violations(bob)).toEqual({})
	end)

	it("an armed Fire to one player declines for a failed owner, a revoked define and in an Actor", function()
		local Env = require(Signet.Core.Env)
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice, server = sim.Players[1], Harness.Server(sim)
		local got = {}
		sim.As(alice).Bump.On(function(code)
			table.insert(got, code)
		end)
		sim.Server.Bump.Fire(alice, 1, 1)
		sim.Server.Bump.Fire(alice, 2, 1)
		local bump, p = Runtime.Member(server, Paths.Bump), server :: any
		local armed = bump.Fast
		expect(armed).never.toBeNil()
		for _, case in { { p, "_OwnerFailed" }, { bump.Define, "_Revoked" } } do
			local target, key = case[1], case[2]
			local before, fires, sent = target[key], p._Fires, bump.Stats.Sent
			target[key] = true
			expect({ key, armed(alice, 9, 9) }).toEqual({ key, false })
			target[key] = before
			expect({ key, p._Fires, bump.Stats.Sent }).toEqual({ key, fires, sent })
		end
		local fires, sent = p._Fires, bump.Stats.Sent
		Env.Override({ Actor = true })
		Env.InActor()
		local inside = armed(alice, 9, 9)
		Env.Override(nil)
		expect(Env.InActor()).toBe(false)
		expect({ inside, p._Fires, bump.Stats.Sent }).toEqual({ false, fires, sent })
		expect(armed(alice, 3, 1)).toBe(true)
		sim.Step(3)
		expect(got).toEqual({ 1, 2, 3 })
	end)

	it("a re-key queues canonical copies as the general path does; sendReady and a hot reload decline", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2, Defines = { ShopServer } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Harness.Server(sim)
		local got = {}
		for _, p in { alice, bob } do
			sim.As(p).Bump.On(function(code)
				table.insert(got, `{p.Name}:{code}`)
			end)
		end
		sim.Server.Bump.FireAll(1, 1)
		local bump = Runtime.Member(server, Paths.Bump)
		local armed = bump.FastAll
		expect(armed).never.toBeNil()
		-- REHELLO leaves Alice in Est but clears DrainComplete. Her copies must queue
		-- with canonical ids until the new keys arrive.
		local session = Harness.Session(sim, alice)
		require(Signet.Session.Server).Rehello(server, session, 2)
		expect(session.State).toBe("Est")
		expect(session.DrainComplete).toBe(false)
		local rels = { session.Rel, Harness.Session(sim, bob).Rel }
		for code = 2, 4 do
			local ks = nextOf(rels)
			expect(countPort(server, function()
				sim.Server.Bump.FireAll(code, 1)
			end)).toBe(0)
			forceGeneral(server, true)
			sim.Server.Bump.FireAll(code, 1)
			forceGeneral(server, false)
			pairs2(rels, ks)
			sim.Server.Bump.FireAll(code, 1)
			armed = bump.FastAll
		end
		local Env = require(Signet.Core.Env)
		local p: any = server
		local function declines(port: number)
			local fires, counts = p._Fires, { rels[1].Count, rels[2].Count }
			local sent, reached = bump.Stats.Sent, 0
			local fireAll = Runtime.FireAll
			Runtime.FireAll = function(rt)
				reached += if rt == server then 1 else 0
				return nil
			end
			pcall(sim.Server.Bump.FireAll, 9, 9)
			Runtime.FireAll = fireAll
			expect(reached).toBe(port)
			expect(p._Fires).toBe(fires)
			expect({ rels[1].Count, rels[2].Count }).toEqual(counts)
			expect(bump.Stats.Sent).toBe(sent)
			expect(bump.FastAll).toBe(armed)
		end
		for _, case in { { p, "_OwnerFailed", 1 }, { bump.Define, "Mismatch", 0 }, { bump.Define, "_Revoked", 1 } } do
			local target, key = case[1], case[2]
			local before = target[key]
			target[key] = true
			declines(case[3])
			target[key] = before
		end
		Env.Override({ Actor = true })
		Env.InActor()
		declines(1)
		local ok, err = pcall(sim.Server.Bump.FireAll, 9, 9)
		Env.Override(nil)
		expect(ok).toBe(false)
		expect((string.find(tostring(err), "inside an Actor", 1, true))).never.toBeNil()
		-- Ready can still describe the previous session during a handshake. Wait for
		-- the new keys.
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and #got >= 20
		end, 300, "re-key")
		sim.Step(3)
		table.sort(got)
		expect(got).toEqual({
			"Player1:1",
			"Player1:2",
			"Player1:2",
			"Player1:2",
			"Player1:3",
			"Player1:3",
			"Player1:3",
			"Player1:4",
			"Player1:4",
			"Player1:4",
			"Player2:1",
			"Player2:2",
			"Player2:2",
			"Player2:2",
			"Player2:3",
			"Player2:3",
			"Player2:3",
			"Player2:4",
			"Player2:4",
			"Player2:4",
		})
		expect(sim.Violations(alice)).toEqual({})
		local shop = sim.ServerOf(ShopServer)
		shop.Price.FireAll(1)
		local price = Runtime.Member(server, Internal.BundleRecord(ShopServer).ByPath.Price)
		local old = price.FastAll
		expect(old).never.toBeNil()
		Runtime.Register(server, Internal.BundleRecord(ShopClient))
		expect(price.Record).toBe(Internal.BundleRecord(ShopClient).ByPath.Price)
		expect(pcall(shop.Price.FireAll, 300)).toBe(true)
		expect(price.FastAll).never.toBe(old)
	end)

	it(
		"a unicast FireAll nested in its converter goes first, as on the general path; a stopped runtime refuses",
		function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local server = Harness.Server(sim)
			nestedFaces = sim.Server
			local got = {}
			for _, p in { alice, bob } do
				for _, name in { "Note", "NestedU" } do
					sim.As(p)[name].On(function(v)
						table.insert(got, `{p.Name}:{name}:{v}`)
					end)
				end
			end
			sim.Server.NestedU.FireAll(1)
			expect(Runtime.Member(server, Paths.NestedU).FastAll).never.toBeNil()
			expect(Runtime.Member(server, Paths.Note).FastAll).never.toBeNil()
			local rels = { Harness.Session(sim, alice).Rel, Harness.Session(sim, bob).Rel }
			local lists = {}
			for pass = 1, 2 do
				forceGeneral(server, pass == 2)
				local ks = nextOf(rels)
				local port = countPort(server, function()
					sim.Server.NestedU.FireAll(5)
				end)
				expect(port).toBe(if pass == 1 then 0 else 2)
				local list = {}
				for i, rel in rels do
					for k = ks[i], rel.Count do
						table.insert(list, record(rel, k).Bytes)
					end
				end
				lists[pass] = list
			end
			forceGeneral(server, false)
			expect(#lists[1]).toBe(4)
			expect(lists[1]).toEqual(lists[2])
			sim.Step(3)
			nestedFaces = nil
			local function of(name)
				local list = {}
				for _, entry in got do
					if string.sub(entry, 1, #name) == name then
						table.insert(list, string.sub(entry, #name + 2))
					end
				end
				return list
			end
			local expected = {
				"Note:nested 1",
				"NestedU:1",
				"Note:nested 5",
				"NestedU:5",
				"Note:nested 5",
				"NestedU:5",
			}
			expect(of("Player1")).toEqual(expected)
			expect(of("Player2")).toEqual(expected)
			local note = Runtime.Member(server, Paths.Note)
			sim.Server.Note.FireAll("armed")
			expect(note.FastAll).never.toBeNil()
			Runtime.Stop(server)
			local ok, err = pcall(sim.Server.Note.FireAll, "stopped")
			expect(ok).toBe(false)
			expect((string.find(tostring(err), "IntegrationFastPath.Note", 1, true))).never.toBeNil()
			expect(note.FastAll).toBeNil()
		end
	)
end)

-- An armed broadcast can write directly into the broadcast stream.
describe("the armed FireAll of broadcast defines", function()
	it("arms after a B-lane FireAll and writes the general path's bRecord, counts, taps and marks", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Harness.Server(sim)
		local bs = server.Sched.BStream
		local got = {}
		for _, p in { alice, bob } do
			sim.As(p).Snap.On(function(list)
				table.insert(got, `{p.Name}:{list[1].id}`)
			end)
		end
		sim.Server.Snap.FireAll(snapshot(1))
		local ms = Runtime.Member(server, Paths.Snap)
		expect(ms.SendPlan.Broadcast).toBe(true)
		expect(ms.FastAll).never.toBeNil()
		local taps = {}
		server.Debug.Tap = function(dir, player, m, lane, bytes)
			table.insert(taps, { dir, player == nil, m.FullName, lane, bytes })
		end
		local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
		local k = bs.Count + 1
		server.Sched.Hot = false
		expect(countPort(server, function()
			sim.Server.Snap.FireAll(snapshot(2))
		end)).toBe(0)
		expect(server.Sched.Hot).toBe(true)
		forceGeneral(server, true)
		expect(countPort(server, function()
			sim.Server.Snap.FireAll(snapshot(2))
		end)).toBe(1)
		forceGeneral(server, false)
		expect(ms.FastAll).toBeNil()
		expect(bs.Count).toBe(k + 1)
		local fast, general = record(bs, k), record(bs, k + 1)
		expect(fast.Bytes).toEqualBytes(general.Bytes)
		expect(fast.Refs).toEqual(general.Refs)
		expect(fast.Prio).toBe(general.Prio)
		expect(fast.Member).toBe(general.Member)
		expect(bs.Born[k]).toBe(bs.Born[k + 1])
		expect(ms.Stats.Sent - sent).toBe(2)
		expect(#taps).toBe(2)
		expect(taps[1]).toEqual(taps[2])
		expect(taps[1][2]).toBe(true)
		expect(taps[1][4]).toBe("B")
		expect(ms.Stats.BytesOut - bytesOut).toBe(2 * taps[1][5])
		server.Debug.Tap = nil
		sim.Server.Snap.FireAll(snapshot(3))
		expect(ms.FastAll).never.toBeNil()
		sim.Step(2)
		table.sort(got)
		expect(got).toEqual({
			"Player1:101",
			"Player1:201",
			"Player1:201",
			"Player1:301",
			"Player2:101",
			"Player2:201",
			"Player2:201",
			"Player2:301",
		})
		expect(sim.Violations(alice)).toEqual({})
		expect(sim.Violations(bob)).toEqual({})
	end)

	it("raises as the general path does, keeps refs, and leaves the watchdog's call to the general path", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local bs = server.Sched.BStream
		local shouts, tagged = {}, 0
		sim.As(alice).Shout.On(function(v)
			table.insert(shouts, v)
		end)
		sim.As(alice).Tagged.On(function()
			tagged += 1
		end)
		sim.Server.Shout.FireAll("arm")
		local ms = Runtime.Member(server, Paths.Shout)
		expect(ms.FastAll).never.toBeNil()
		local count, sent = bs.Count, ms.Stats.Sent
		local fastOk, fastErr = pcall(sim.Server.Shout.FireAll, string.rep("x", 40))
		forceGeneral(server, true)
		local generalOk, generalErr = pcall(sim.Server.Shout.FireAll, string.rep("x", 40))
		forceGeneral(server, false)
		expect(fastOk).toBe(false)
		expect(generalOk).toBe(false)
		expect(fastErr).toBe(generalErr)
		expect(bs.Count).toBe(count)
		expect(ms.Stats.Sent).toBe(sent)
		sim.Server.Shout.FireAll("again")
		local part = Instance.new("Part")
		part.Parent = workspace
		sim.Server.Tagged.FireAll({ part = part, n = 1 })
		local tag = Runtime.Member(server, Paths.Tagged)
		expect(tag.FastAll).never.toBeNil()
		local k = bs.Count + 1
		expect(countPort(server, function()
			sim.Server.Tagged.FireAll({ part = part, n = 2 })
		end)).toBe(0)
		expect(record(bs, k).Refs).toEqual({ part })
		local p: any = server
		local every = require(Signet.Core.Defaults).Caps.WatchdogEveryFires
		p._Fires = every - 2
		expect(countPort(server, function()
			sim.Server.Shout.FireAll("tick")
		end)).toBe(0)
		expect(p._Fires).toBe(every - 1)
		expect(countPort(server, function()
			sim.Server.Shout.FireAll("watchdog")
		end)).toBe(1)
		expect(p._Fires).toBe(0)
		expect(ms.FastAll).never.toBeNil()
		sim.Step(2)
		expect(shouts).toEqual({ "arm", "again", "tick", "watchdog" })
		expect(tagged).toBe(2)
		expect(sim.Violations(alice)).toEqual({})
		part:Destroy()
	end)
end)

-- A disarmed FireAll must return to the general routing checks.
describe("an armed broadcast across a group key rotation", function()
	it("writes the new key's ids", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local got = {}
		sim.As(alice).Shout.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Shout.FireAll("one")
		sim.Server.Shout.FireAll("two")
		sim.Step(3)
		local ids = server.GroupKey.Ids
		sim.Run(6)
		sim.ServerNet.Server.RotateGroupKey()
		sim.Run(1)
		expect(server.GroupKey.Ids == ids).toBe(false)
		expect(countPort(server, function()
			sim.Server.Shout.FireAll("three")
		end)).toBe(0)
		sim.Step(3)
		expect(got).toEqual({ "one", "two", "three" })
		expect(Harness.Security(Harness.Client(sim, alice)).DecodeFailures.Structural).toBe(0)
	end)
end)

describe("the fused FireAll face", function()
	-- Stub the port to return nil and count calls to Runtime.FireAll during fn. Only
	-- the face sees the artificial session state.
	local function stubPort(server, fn): number
		local reached = 0
		local fireAll = Runtime.FireAll
		Runtime.FireAll = function(rt)
			reached += if rt == server then 1 else 0
			return nil
		end
		local ok, err = pcall(fn)
		Runtime.FireAll = fireAll
		if not ok then
			error(err, 0)
		end
		return reached
	end

	it("never arms a Granted member, nor on a runtime in edit mode", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2, Defines = { GrantedAll } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Harness.Server(sim)
		local grantedRecord = Internal.BundleRecord(GrantedAll)
		local seen = {}
		for _, p in { alice, bob } do
			Internal.Faces.Build(Harness.Client(sim, p), grantedRecord, "Client").Banner.On(function(v)
				table.insert(seen, `{p.Name}:{v}`)
			end)
		end
		sim.ServerNet.Server.Grant(alice, "IntegrationFastPathGranted")
		Harness.StepUntil(sim, function()
			return Harness.Client(sim, alice).DefinesByName.IntegrationFastPathGranted.Acked
		end, 120, "alice acks the granted define")
		local banner = sim.ServerOf(GrantedAll).Banner
		local ms = Runtime.Member(server, grantedRecord.ByPath.Banner)
		for i = 1, 3 do
			expect(countPort(server, function()
				banner.FireAll(i)
			end)).toBe(1)
			expect(ms.FastAll).toBeNil()
		end
		expect(ms.SendPlan.UnicastAll).toBe(false)
		expect(ms.SendPlan.Broadcast).toBe(false)
		sim.Step(3)
		expect(seen).toEqual({ "Player1:1", "Player1:2", "Player1:3" })
		-- Runtime.New fixes edit mode at creation. Check the point where FireAll would
		-- arm the face, since edit mode must prevent it.
		local note = Runtime.Member(server, Paths.Note)
		local p: any = server
		p.EditMode = true
		sim.Server.Note.FireAll("edit")
		p.EditMode = false
		expect(note.FastAll).toBeNil()
		sim.Server.Note.FireAll("live")
		expect(note.FastAll).toBe(note.SendPlan)
		expect(countPort(server, function()
			sim.Server.Note.FireAll("armed")
		end)).toBe(0)
	end)

	it("hands every disarm and decline to Runtime.FireAll and arms again once the general path ran", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local server = Harness.Server(sim)
		local p: any = server
		local Env = require(Signet.Core.Env)
		local every = require(Signet.Core.Defaults).Caps.WatchdogEveryFires
		for _, name in { "Note", "Shout" } do
			local face = sim.Server[name]
			local ms = Runtime.Member(server, Paths[name])
			face.FireAll("arm")
			local plan = ms.FastAll
			expect(plan).toBe(ms.SendPlan)
			local function fused()
				expect(countPort(server, function()
					face.FireAll("fused")
				end)).toBe(0)
				expect(ms.FastAll).toBe(plan)
			end
			fused()
			forceGeneral(server, true)
			expect(countPort(server, function()
				face.FireAll("hook")
			end)).toBe(1)
			expect(ms.FastAll).toBeNil()
			forceGeneral(server, false)
			face.FireAll("again")
			fused()
			for _, case in { { p, "_EngineState", "Cold" }, { ms, "Record", {} } } do
				local target, key = case[1], case[2]
				local before = target[key]
				target[key] = case[3]
				expect(stubPort(server, function()
					face.FireAll("disarm")
				end)).toBe(1)
				target[key] = before
				expect(ms.FastAll).toBeNil()
				face.FireAll("again")
				fused()
			end
			local declines =
				{ { p, "_OwnerFailed", true }, { ms.Define, "_Revoked", true }, { p, "_Fires", every - 1 } }
			if name == "Shout" then
				table.insert(declines, { p, "GroupKey", nil })
			end
			for _, case in declines do
				local target, key = case[1], case[2]
				local before = target[key]
				target[key] = case[3]
				local fires = p._Fires
				expect(stubPort(server, function()
					face.FireAll("decline")
				end)).toBe(1)
				expect(p._Fires).toBe(fires)
				target[key] = before
				fused()
			end
			Env.Override({ Actor = true })
			Env.InActor()
			local ok, err = pcall(face.FireAll, "actor")
			Env.Override(nil)
			expect(ok).toBe(false)
			expect((string.find(tostring(err), "inside an Actor", 1, true))).never.toBeNil()
			fused()
			local before = ms.Define.Mismatch
			ms.Define.Mismatch = true
			local reached = 0
			expect(function()
				reached = stubPort(server, function()
					face.FireAll("mismatch")
				end)
			end).toThrow("schema differs from the server's")
			ms.Define.Mismatch = before
			expect(reached).toBe(0)
			fused()
		end
		Runtime.Stop(server)
		for _, name in { "Note", "Shout" } do
			local ok, err = pcall(sim.Server[name].FireAll, "stopped")
			expect(ok).toBe(false)
			expect((string.find(tostring(err), "stopped runtime", 1, true))).never.toBeNil()
			expect(Runtime.Member(server, Paths[name]).FastAll).toBeNil()
		end
	end)

	it("encodes once in place into the first session, after a record its converter nests there", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local server = Harness.Server(sim)
		local first = next(server.Sessions)
		local other = if first == sim.Players[1] then sim.Players[2] else sim.Players[1]
		nestedFaces, nestedTarget = sim.Server, first
		local got = {}
		for _, player in { first, other } do
			for _, name in { "Note", "NestedOne" } do
				sim.As(player)[name].On(function(v)
					table.insert(got, `{player == first}:{name}:{v}`)
				end)
			end
		end
		sim.Server.NestedOne.FireAll(1)
		expect(Runtime.Member(server, Paths.NestedOne).FastAll).never.toBeNil()
		local firstRel, otherRel = Harness.Session(sim, first).Rel, Harness.Session(sim, other).Rel
		local lists = {}
		for pass = 1, 2 do
			forceGeneral(server, pass == 2)
			local k1, k2 = firstRel.Count, otherRel.Count
			expect(countPort(server, function()
				sim.Server.NestedOne.FireAll(5)
			end)).toBe(pass - 1)
			-- The converter sends to the first player before NestedOne. Only the last
			-- record in that stream belongs in the second player's copy.
			expect(firstRel.Count).toBe(k1 + 2)
			expect(otherRel.Count).toBe(k2 + 1)
			lists[pass] = { record(firstRel, k1 + 1), record(firstRel, k1 + 2), record(otherRel, k2 + 1) }
			expect(lists[pass][2].Member).toBe(Runtime.Member(server, Paths.NestedOne))
			expect(lists[pass][3].Member).toBe(Runtime.Member(server, Paths.NestedOne))
		end
		forceGeneral(server, false)
		expect(lists[1]).toEqual(lists[2])
		sim.Step(3)
		nestedFaces, nestedTarget = nil, nil
		table.sort(got)
		expect(got).toEqual({
			"false:NestedOne:1",
			"false:NestedOne:5",
			"false:NestedOne:5",
			"true:NestedOne:1",
			"true:NestedOne:5",
			"true:NestedOne:5",
			"true:Note:one 1",
			"true:Note:one 5",
			"true:Note:one 5",
		})
		-- A FRAG in flight can leave a consumed prefix. Copies must use absolute
		-- offsets for the record written in place.
		sim.Server.Note.FireAll("a")
		sim.Server.Note.FireAll("b")
		Stream.Consume(firstRel, firstRel.Count - 1)
		expect(firstRel.Head).toBe(firstRel.Count)
		expect(firstRel.HeadOff > 0).toBe(true)
		local ks = nextOf({ firstRel, otherRel })
		expect(countPort(server, function()
			sim.Server.Note.FireAll("c")
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Note.FireAll("c")
		forceGeneral(server, false)
		pairs2({ firstRel, otherRel }, ks)
	end)

	it("routes a first session that is still draining (a REHELLO) as the general path does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local server = Harness.Server(sim)
		local first = next(server.Sessions)
		local other = if first == sim.Players[1] then sim.Players[2] else sim.Players[1]
		local got = {}
		for _, player in { first, other } do
			sim.As(player).Bump.On(function(code)
				table.insert(got, `{player == first}:{code}`)
			end)
		end
		sim.Server.Bump.FireAll(1, 1)
		expect(Runtime.Member(server, Paths.Bump).FastAll).never.toBeNil()
		local session = Harness.Session(sim, first)
		require(Signet.Session.Server).Rehello(server, session, 2)
		expect(session.State).toBe("Est")
		expect(session.DrainComplete).toBe(false)
		local rels = { session.Rel, Harness.Session(sim, other).Rel }
		local ks = nextOf(rels)
		expect(countPort(server, function()
			sim.Server.Bump.FireAll(2, 1)
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Bump.FireAll(2, 1)
		forceGeneral(server, false)
		-- The first session needs a canonical copy while it waits for keys. The other
		-- needs a salted copy.
		pairs2(rels, ks)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, first) and #got >= 6
		end, 300, "re-key")
		sim.Step(3)
		table.sort(got)
		expect(got).toEqual({ "false:1", "false:2", "false:2", "true:1", "true:2", "true:2" })
		expect(sim.Violations(first)).toEqual({})
	end)

	it("never encodes in place into a first session routed otherwise: not required, not Est, holding", function()
		-- The walk skips the session chosen by the face, so the initial routing check
		-- must cover every session state.
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local server = Harness.Server(sim)
		local first = next(server.Sessions)
		local other = if first == sim.Players[1] then sim.Players[2] else sim.Players[1]
		local ms = Runtime.Member(server, Paths.Note)
		sim.Server.Note.FireAll("arm")
		local plan = ms.FastAll
		expect(plan).never.toBeNil()
		local session = Harness.Session(sim, first)
		local firstRel, otherRel = session.Rel, Harness.Session(sim, other).Rel
		expect(session.Acks[session.SlotOf[ms.Define]]).toBe(0)
		expect(session.DrainComplete).toBe(true)
		local function notRequired(): number
			local by = ms.Stats._ByReason
			return if by ~= nil then by.NotRequired or 0 else 0
		end
		local cases = {
			{ "not required", session.NotRequired, ms.Define, true, 1 },
			{ "closed", session, "State", "Closed", 0 },
		}
		for _, case in cases do
			local target, key = case[2], case[3]
			local before = target[key]
			target[key] = case[4]
			local k1, counted = firstRel.Count, notRequired()
			local ks = nextOf({ otherRel })
			expect(countPort(server, function()
				sim.Server.Note.FireAll(case[1])
			end)).toBe(0)
			expect(ms.FastAll).toBe(plan)
			expect(firstRel.Count).toBe(k1)
			expect(notRequired()).toBe(counted + case[5])
			forceGeneral(server, true)
			sim.Server.Note.FireAll(case[1])
			forceGeneral(server, false)
			expect(firstRel.Count).toBe(k1)
			expect(notRequired()).toBe(counted + 2 * case[5])
			pairs2({ otherRel }, ks)
			target[key] = before
			sim.Server.Note.FireAll("again")
		end
		-- A drained session back in the handshake needs the canonical id even if it
		-- already has a salt.
		session.State = "Await"
		local ks = nextOf({ firstRel, otherRel })
		expect(countPort(server, function()
			sim.Server.Note.FireAll("awaiting")
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Note.FireAll("awaiting")
		forceGeneral(server, false)
		pairs2({ firstRel, otherRel }, ks)
		expect(record(firstRel, ks[1]).Bytes).never.toBe(record(otherRel, ks[2]).Bytes)
		-- Low priority skips the startup queue, so this copy must drop without
		-- counting as a send.
		local faint = Runtime.Member(server, Paths.Faint)
		sim.Server.Faint.FireAll(1)
		expect(faint.FastAll).toBe(faint.SendPlan)
		local by = faint.Stats._ByReason
		local reasons = if by ~= nil then table.clone(by) else {}
		ks = nextOf({ firstRel, otherRel })
		expect(countPort(server, function()
			sim.Server.Faint.FireAll(2)
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Faint.FireAll(2)
		forceGeneral(server, false)
		expect(firstRel.Count).toBe(ks[1] - 1)
		pairs2({ otherRel }, { ks[2] })
		by = faint.Stats._ByReason
		expect(if by ~= nil then table.clone(by) else {}).toEqual(reasons)
		session.State = "Est"
		sim.Server.Note.FireAll("again")
		-- Sends from the acknowledgement handler join the hold queue until
		-- its drain finishes.
		local Hold = require(Signet.Sched.Hold)
		local ps = server.PlayerStates[first]
		local holdBytes = ps.HoldBytes
		local q = { Define = ms.Define, Records = require(Signet.Sched.Stream).New(), Bytes = 0, CreatedAt = 0 }
		ps.Holds[ms.Define] = q
		Hold.CopiesChanged(server)
		local k1 = firstRel.Count
		ks = nextOf({ otherRel })
		expect(countPort(server, function()
			sim.Server.Note.FireAll("held")
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Note.FireAll("held")
		forceGeneral(server, false)
		expect(firstRel.Count).toBe(k1)
		pairs2({ q.Records, otherRel }, { 1, ks[1] })
		ps.Holds[ms.Define] = nil
		ps.HoldBytes = holdBytes
		Hold.CopiesChanged(server)
		sim.Server.Note.FireAll("again")
		ks = nextOf({ firstRel, otherRel })
		expect(countPort(server, function()
			sim.Server.Note.FireAll("restored")
		end)).toBe(0)
		forceGeneral(server, true)
		sim.Server.Note.FireAll("restored")
		forceGeneral(server, false)
		pairs2({ firstRel, otherRel }, ks)
		expect(sim.Violations(first)).toEqual({})
		expect(sim.Violations(other)).toEqual({})
	end)

	-- Capture each record after k0 with its birth frame and charge.
	local function since(s, k0)
		local out = {}
		for k = k0 + 1, s.Count do
			local r = record(s, k)
			r.Born, r.Gen = s.Born[k], s.Gen[k]
			table.insert(out, r)
		end
		return out
	end

	it("an in-place encode that fails after a nested Fire leaves the general path's records", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local server = Harness.Server(sim)
		local first = next(server.Sessions)
		local other = if first == sim.Players[1] then sim.Players[2] else sim.Players[1]
		nestedFaces, nestedTarget = sim.Server, first
		sim.Server.ThrowOne.FireAll(1)
		local ms = Runtime.Member(server, Paths.ThrowOne)
		expect(ms.FastAll).never.toBeNil()
		local firstRel, otherRel = Harness.Session(sim, first).Rel, Harness.Session(sim, other).Rel
		local results = {}
		for pass = 1, 2 do
			forceGeneral(server, pass == 2)
			local k1, k2 = firstRel.Count, otherRel.Count
			local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
			local ok, err
			expect(countPort(server, function()
				ok, err = pcall(sim.Server.ThrowOne.FireAll, 99)
			end)).toBe(pass - 1)
			results[pass] = {
				ok = ok,
				err = err,
				first = since(firstRel, k1),
				other = since(otherRel, k2),
				sent = ms.Stats.Sent - sent,
				bytes = ms.Stats.BytesOut - bytesOut,
			}
			forceGeneral(server, false)
			sim.Server.ThrowOne.FireAll(2)
		end
		nestedFaces, nestedTarget = nil, nil
		expect(results[1].ok).toBe(false)
		expect(#results[1].first).toBe(1)
		expect(#results[1].other).toBe(0)
		expect(results[1]).toEqual(results[2])
	end)

	it("a FireAll of a member inside its own in-place encode writes the general path's records", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 3 })
		local server = Harness.Server(sim)
		nestedFaces = sim.Server
		local got = {}
		for _, player in sim.Players do
			sim.As(player).Rec.On(function(v)
				table.insert(got, `{player.Name}:{v}`)
			end)
		end
		sim.Server.Rec.FireAll(0)
		local ms = Runtime.Member(server, Paths.Rec)
		expect(ms.FastAll).never.toBeNil()
		local rels = {}
		for _, player in sim.Players do
			table.insert(rels, Harness.Session(sim, player).Rel)
		end
		local lists = {}
		for pass = 1, 2 do
			forceGeneral(server, pass == 2)
			local ks = {}
			for i, s in rels do
				ks[i] = s.Count
			end
			local sent = ms.Stats.Sent
			expect(countPort(server, function()
				-- Values 3, 2 and 1 each nest another FireAll, giving four
				-- records per player.
				sim.Server.Rec.FireAll(3)
			end)).toBe(if pass == 1 then 0 else 4)
			local per = {}
			for i, s in rels do
				per[i] = since(s, ks[i])
				expect(#per[i]).toBe(4)
			end
			lists[pass] = { per = per, sent = ms.Stats.Sent - sent }
			forceGeneral(server, false)
			sim.Server.Rec.FireAll(0)
		end
		expect(lists[1]).toEqual(lists[2])
		sim.Step(3)
		nestedFaces = nil
		table.sort(got)
		local want = {}
		for _, player in sim.Players do
			for _, v in { 0, 0, 0, 1, 2, 3, 0, 0, 1, 2, 3 } do
				table.insert(want, `{player.Name}:{v}`)
			end
		end
		table.sort(want)
		expect(got).toEqual(want)
	end)

	it("with no session, encodes into a scratch stream: an invalid value raises, a valid one counts once", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 0 })
		local server = Harness.Server(sim)
		local ms = Runtime.Member(server, Paths.Note)
		sim.Server.Note.FireAll("arm")
		expect(ms.FastAll).never.toBeNil()
		local counts = {}
		for pass = 1, 2 do
			forceGeneral(server, pass == 2)
			local sent, bytesOut = ms.Stats.Sent, ms.Stats.BytesOut
			expect(countPort(server, function()
				sim.Server.Note.FireAll("hello")
			end)).toBe(pass - 1)
			local ok, err = pcall(sim.Server.Note.FireAll, string.rep("x", 40))
			counts[pass] = { ms.Stats.Sent - sent, ms.Stats.BytesOut - bytesOut, ok, err }
			forceGeneral(server, false)
			sim.Server.Note.FireAll("again")
		end
		expect(counts[1]).toEqual(counts[2])
		expect(counts[1][1]).toBe(1)
		expect(counts[1][3]).toBe(false)
	end)

	it("raises at the caller's line with the general path's text; a colon call is refused first", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		sim.Server.Note.FireAll("arm")
		sim.Server.Shout.FireAll("arm")
		for _, name in { "Note", "Shout" } do
			local face = sim.Server[name]
			expect(Runtime.Member(server, Paths[name]).FastAll).never.toBeNil()
			local function fire(v)
				face.FireAll(v)
			end
			local fusedOk, fusedErr = pcall(fire, string.rep("x", 40))
			forceGeneral(server, true)
			local generalOk, generalErr = pcall(fire, string.rep("x", 40))
			forceGeneral(server, false)
			expect(fusedOk).toBe(false)
			expect(generalOk).toBe(false)
			expect(fusedErr).toBe(generalErr)
			expect((string.find(tostring(fusedErr), "FastPath.spec", 1, true))).never.toBeNil()
			face.FireAll("again")
			local ok, err = pcall(function()
				face:FireAll("colon")
			end)
			expect(ok).toBe(false)
			expect((string.find(tostring(err), "call it with '.' not ':'", 1, true))).never.toBeNil()
			expect((string.find(tostring(err), "FastPath.spec", 1, true))).never.toBeNil()
		end
	end)
end)

describe("engine deferral (CPU pass)", function()
	it("creates a runtime's engine state on its first need, not at Runtime.New", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Manual = true, Players = 0 })
		local alice = sim.AddPlayer({ LoadDelay = 0.2 })
		local client = Harness.Client(sim, alice)
		expect(client.Crypto).toBeNil()
		expect(client.Sched).toBeNil()
		expect(client.Registry).never.toBeNil()
		expect(Runtime.IsReady(client, nil)).toBe(false)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 300, "Ready")
		expect(client.Crypto).never.toBeNil()
		expect(client.Sched).never.toBeNil()
	end)
end)

-- Two sends arm the client closure before each case changes one condition. The next
-- Fire must decline the fast path.
local GrantedA = Net.Define("IntegrationFastPathGrantedA", { Up = Net.ToServer(t.U8) }, { Audience = "Granted" })
local GrantedB = Net.Define("IntegrationFastPathGrantedB", { Up = Net.ToServer(t.U8) }, { Audience = "Granted" })
local HotA = Net.Define("IntegrationFastPathHot", { Up = Net.ToServer(t.U8) })
-- Reload the same layout first.
local HotB = Net.Define("IntegrationFastPathHot", { Up = Net.ToServer(t.U8) })
-- This reload changes the layout.
local HotC = Net.Define("IntegrationFastPathHot", { Up = Net.ToServer(t.U16) })

describe("the armed client Fire after a change it checks", function()
	it("an outbound hook added beside an inbound one runs on the armed event's next Fire", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local net = sim.ClientNet(alice)
		net.Use({
			Name = "IntegrationFastPathIn",
			Inbound = function()
				return true
			end,
		})
		local C = sim.As(alice)
		local ping = Runtime.Member(client, Paths.Ping)
		C.Ping.Fire(1, 1)
		C.Ping.Fire(2, 1)
		expect(ping.Fast).never.toBeNil()
		local rel = client.Client.Rel
		local count, vetoed = rel.Count, 0
		net.Use({
			Name = "IntegrationFastPathVeto",
			Outbound = function()
				vetoed += 1
				return false
			end,
		})
		C.Ping.Fire(3, 1)
		expect(vetoed).toBe(1)
		expect(rel.Count).toBe(count)
		expect(ping.Fast).toBeNil()
	end)

	it("a new key series in Off mode disarms: the next Fire queues for the handshake", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local ping = Runtime.Member(client, Paths.Ping)
		C.Ping.Fire(1, 1)
		C.Ping.Fire(2, 1)
		expect(ping.Fast).never.toBeNil()
		sim.Step(2)
		require(Signet.Session.Server).Rehello(Harness.Server(sim), Harness.Session(sim, alice), 2)
		Harness.StepUntil(sim, function()
			return client.Client.IdsC2S == nil
		end, 60, "the REHELLO")
		local startup, rel = client.Client.Startup.Count, client.Client.Rel.Count
		C.Ping.Fire(3, 1)
		expect(ping.Fast).toBeNil()
		expect(client.Client.Startup.Count).toBe(startup + 1)
		expect(client.Client.Rel.Count).toBe(rel)
	end)

	it("a REVOKE of two slots disarms both events", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { GrantedA, GrantedB } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local server = sim.ServerNet.Server
		local defs, ups = {}, {}
		for i, bundle in { GrantedA, GrantedB } do
			local name = Internal.BundleRecord(bundle).Name
			server.Grant(alice, name)
			defs[i] = client.DefinesByName[name]
			ups[i] = Runtime.Member(client, Internal.BundleRecord(bundle).ByPath.Up)
		end
		Harness.StepUntil(sim, function()
			return defs[1].Acked and defs[2].Acked
		end, 120, "alice acks both")
		local faces = { sim.AsOf(GrantedA, alice).Up, sim.AsOf(GrantedB, alice).Up }
		for i, face in faces do
			face.Fire(i)
			face.Fire(i)
			expect(ups[i].Fast).never.toBeNil()
		end
		require(Signet.Session.Client).OnRevoke(client, { defs[1].Slot, defs[2].Slot })
		local rel = client.Client.Rel
		local count = rel.Count
		for i, face in faces do
			-- Revocation counts the queued record when it removes it.
			local dropped = ups[i].Stats._ByReason.NotGranted or 0
			pcall(face.Fire, 3)
			expect(ups[i].Fast).toBeNil()
			expect(ups[i].Stats._ByReason.NotGranted).toBe(dropped + 1)
		end
		expect(rel.Count).toBe(count)
	end)

	it("Runtime.Stop disarms: the next Fire queues nothing", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local C = sim.As(alice)
		local ping = Runtime.Member(client, Paths.Ping)
		C.Ping.Fire(1, 1)
		C.Ping.Fire(2, 1)
		expect(ping.Fast).never.toBeNil()
		Runtime.Stop(client)
		local rel = client.Client.Rel
		local count = rel.Count
		pcall(C.Ping.Fire, 3, 1)
		expect(ping.Fast).toBeNil()
		expect(rel.Count).toBe(count)
	end)

	it("a hot reload disarms: the closure armed on the old record declines, same layout or not", function()
		for _, reload in { HotB, HotC } do
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { HotA } })
			local alice = sim.Players[1]
			local client = Harness.Client(sim, alice)
			local C = sim.AsOf(HotA, alice)
			local up = Runtime.Member(client, Internal.BundleRecord(HotA).ByPath.Up)
			C.Up.Fire(1)
			C.Up.Fire(2)
			local armed = up.Fast
			expect(armed).never.toBeNil()
			Runtime.Register(client, Internal.BundleRecord(reload))
			expect(up.Record).toBe(Internal.BundleRecord(reload).ByPath.Up)
			local count = client.Client.Rel.Count
			expect(armed(3)).toBe(false)
			expect(up.Fast).toBeNil()
			expect(client.Client.Rel.Count).toBe(count)
			C.Up.Fire(3)
			-- A changed layout has to wait until the server has the same layout.
			local same = reload == HotB
			expect(client.Client.Rel.Count).toBe(if same then count + 1 else count)
			expect(client.Client.Hold.Count).toBe(if same then 0 else 1)
			expect(up.Fast ~= nil).toBe(same)
		end
	end)
end)

describe("the direct unreliable FireAll", function()
	local action: (() -> ())? = nil
	local offsets: { number } = {}
	local function wrap(v)
		local current = action
		action = nil
		if current ~= nil then
			current()
		end
		return v
	end
	local bundle = Net.Define("IntegrationFastPathUnrel", {
		Notice = Net.ToClient(
			t.Wrap(t.U8, wrap, function(v)
				return v
			end),
			{ Delivery = "Unreliable" }
		),
		Tagged = Net.ToClient(
			t.Custom({
				Id = "IntegrationFastPathTagged",
				MinSize = 2,
				MaxSize = 2,
				Write = function(b, at, v)
					table.insert(offsets, at)
					buffer.writeu8(b, at, v)
					buffer.writeu8(b, at + 1, at % 256)
					return 2
				end,
				Read = function(b, at)
					return buffer.readu8(b, at), 2
				end,
			}),
			{ Delivery = "Unreliable", Hot = true }
		),
	})
	local paths = Internal.BundleRecord(bundle).ByPath
	afterEach(function()
		action = nil
		table.clear(offsets)
	end)

	it("asks outbound middleware that the payload's converter installed", function()
		local sim = track.Loopback(bundle, { Mode = "Integrity" })
		local calls, got = 0, {}
		sim.As(sim.Players[1]).Notice.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Notice.FireAll(1)
		sim.Step(3)
		action = function()
			sim.ServerNet.Use({
				Name = "IntegrationFastPathVeto",
				Outbound = function()
					calls += 1
					return false
				end,
			})
		end
		sim.Server.Notice.FireAll(2)
		sim.Step(3)
		local ms = Runtime.Member(Harness.Server(sim), paths.Notice)
		expect({ calls, got, ms.Stats.Sent, ms.Stats._ByReason.UseVeto or 0 }).toEqual({ 1, { 1 }, 1, 1 })
	end)

	it("gives a t.Custom payload the write offsets of the ordinary path", function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		sim.Server.Tagged.FireAll(11)
		sim.Server.Tagged.FireAll(22)
		local s = Harness.Server(sim).Sched.VStream
		local bytes = {}
		for k = 1, s.Count do
			table.insert(bytes, buffer.readu8(s.Buf, s.Ends[k] - 1))
		end
		expect({ offsets, bytes }).toEqual({ { 1, 1 }, { 1, 1 } })
	end)
end)
