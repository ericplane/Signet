--!nonstrict
-- Latest broadcast shortcuts must match the slots, frames and deliveries from the
-- general send path.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local Datagram = require(ReplicatedStorage.Packages.Signet.Sched.Datagram)
local Ids = require(ReplicatedStorage.Packages.Signet.Wire.Ids)
local Armed = require(ReplicatedStorage.Packages.Signet.Sched.Armed)
local Budget = require(ReplicatedStorage.Packages.Signet.Sched.Budget)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local wrapFaces: any = nil -- server faces used by Wrapped's converter
local wrapStop: any = nil -- converter callback for value 99

local Unit = t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle })
local Bundle = Net.Define("IntegrationLatestFast", {
	Unit = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id" }),
	Named = Net.ToClient(
		t.Struct({ id = t.U8, name = t.String(16), aim = t.Vector3(t.Angle), hp = t.Optional(t.U8) }),
		{ Delivery = "Latest", LatestKey = "id" }
	),
	Level = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Pair = Net.ToClientArgs(function(_code: number, _value: number) end, { Delivery = "Latest" })(t.U8, t.F32),
	Held = Net.ToClient(t.Struct({ id = t.U8, part = t.Instance.BasePart }), { Delivery = "Latest", LatestKey = "id" }),
	Wide = Net.ToClient(t.Struct({ id = t.U8, text = t.String(200) }), { Delivery = "Latest", LatestKey = "id" }),
	Wrapped = Net.ToClient(
		t.Struct({
			id = t.U8,
			n = t.Wrap(t.U8, function(v: number): number
				if v == 99 then
					wrapStop()
				elseif v > 100 then
					wrapFaces.Level.FireAll(v)
				end
				return v
			end, function(v: number): number
				return v
			end),
		}),
		{ Delivery = "Latest", LatestKey = "id" }
	),
	Strict = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Error" }),
	Loose = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }),
	Note = Net.ToClient(t.Struct({ id = t.U16, text = t.String(24) })),
	Snap = Net.ToClient(t.Struct({ id = t.U16, text = t.String(24) }), { Broadcast = "Always" }),
	Spark = Net.ToClient(t.Struct({ id = t.U16, at = t.Vector3() }), { Delivery = "Unreliable" }),
	Token = Net.ToClient(t.Struct({ id = t.U8, ticket = t.Ticket("gift") }), { Delivery = "Latest", LatestKey = "id" }),
	Up = Net.ToServer(t.U8),
	Both = Net.Duplex(Unit, { Delivery = "Latest", LatestKey = "id" }),
})
local Record = Harness.Internal.BundleRecord(Bundle)
local Granted = Net.Define("IntegrationLatestFastGranted", {
	Unit = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id" }),
}, { Audience = "Granted" })

-- Compare cold keyed Unit with a hot member, a shared slot, Bool flags and Refresh.
-- Nest sends HotUnit values during encoding, either separately or through FireAllEach.
local nest: any = nil
local Run = Net.Define("IntegrationLatestRun", {
	HotUnit = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id", Hot = true }),
	Last = Net.ToClient(Unit, { Delivery = "Latest" }),
	Flags = Net.ToClient(
		t.Struct({ id = t.U8, on = t.Bool, up = t.Bool, hp = t.U8 }),
		{ Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }
	),
	Fresh = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id", Refresh = 30 }),
	Nest = Net.ToClient(
		t.Struct({
			id = t.U8,
			n = t.Wrap(t.U8, function(v: number): number
				if nest.Each then
					nest.Faces.HotUnit.FireAllEach(nest.List)
				else
					for _, u in nest.List do
						nest.Faces.HotUnit.FireAll(u)
					end
				end
				return v
			end, function(v: number): number
				return v
			end),
		}),
		{ Delivery = "Latest", LatestKey = "id" }
	),
})
local RunRecord = Harness.Internal.BundleRecord(Run)
-- Down sends itself until Stream.MaxNested encodes are open, then sends HotUnit values
-- using the same options as nest.
local deep: any = nil
local Deep = Net.Define("IntegrationLatestDeep", {
	HotUnit = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id", Hot = true, OnInvalid = "Drop" }),
	Down = Net.ToClient(t.Wrap(t.U8, function(v: number): number
		if Stream.Encoding() < Stream.MaxNested then
			deep.Faces.Down.FireAll(v)
		elseif deep.Each then
			deep.Got = table.pack(pcall(deep.Faces.HotUnit.FireAllEach, deep.List))
		else
			deep.Got = table.pack(pcall(function()
				for _, u in deep.List do
					deep.Faces.HotUnit.FireAll(u)
				end
			end))
		end
		return v
	end, function(v: number): number
		return v
	end)),
})
local DeepRecord = Harness.Internal.BundleRecord(Deep)

local function member(rt, path: string)
	return Runtime.Member(rt, Record.ByPath[path] or RunRecord.ByPath[path])
end

-- As in FastPath.spec, marking Net.Use active without a hook forces the general path.
local function forceGeneral(rt, on: boolean)
	rt.Use.Active = on
	rt._UseOutbound = on
	Armed.Open(rt)
end

-- Read the slot's bytes, refs, charge and pending frame on the chosen lane. The default
-- is the broadcast lane.
local function slot(rt, ms, key: any, lane: any)
	local slots = lane or rt.Sched.VLatest
	local token: any = ms
	if ms.Record.Options.LatestKey ~= nil then
		token = rt.Sched.Datagram.Meta[slots].Tokens[ms][key]
	end
	local s = slots[token]
	expect(s).never.toBeNil()
	local refs = {}
	for i = 1, s.RefN do
		refs[i] = s.Refs[i]
	end
	return { Bytes = buffer.readstring(s.Buf, 0, s.Len), Refs = refs, Gen = s.Gen, Prio = s.Prio, Frame = s.Frame }
end

local function has(text: any, part: string): boolean
	return type(text) == "string" and string.find(text, part, 1, true) ~= nil
end

local function unit(id: number, seq: number)
	return { id = id, seq = seq, pos = Vector3.new(id * 1.5, -seq, 0.25), yaw = (id % 6) - 3 }
end

-- Compare the resulting slots and debug tap on the fast and general paths.
local function both(rt, ms, key: any, send: () -> (), lane: any)
	local out = {}
	for pass = 1, 2 do
		forceGeneral(rt, pass == 2)
		local taps = {}
		rt.Debug.Tap = function(direction, player, tapped, on, bytes)
			table.insert(taps, { direction, player, tapped, on, bytes })
		end
		local sent, bytes = ms.Stats.Sent, ms.Stats.BytesOut
		rt.Sched.Hot = false
		send()
		rt.Debug.Tap = nil
		out[pass] = {
			Slot = slot(rt, ms, key, lane),
			Sent = ms.Stats.Sent - sent,
			BytesOut = ms.Stats.BytesOut - bytes,
			Taps = taps,
			Hot = rt.Sched.Hot,
		}
	end
	forceGeneral(rt, false)
	return out[1], out[2]
end

describe("a Latest member's FireAll", function()
	it("writes the general path's record into its key's slot, and counts, taps and marks as it does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local S = sim.Server
		local part = Instance.new("Part")
		part.Parent = workspace
		local cases = {
			{
				"Unit",
				7,
				function()
					S.Unit.FireAll(unit(7, 3))
				end,
			},
			{
				"Named",
				2,
				function()
					S.Named.FireAll({ id = 2, name = "Ada", aim = Vector3.new(0.5, 1, -1), hp = 9 })
				end,
			},
			{
				"Named",
				3,
				function()
					S.Named.FireAll({ id = 3, name = "", aim = Vector3.zero })
				end,
			},
			{
				"Level",
				nil,
				function()
					S.Level.FireAll(4096)
				end,
			},
			{
				"Pair",
				nil,
				function()
					S.Pair.FireAll(9, 0.5)
				end,
			},
			{
				"Held",
				1,
				function()
					S.Held.FireAll({ id = 1, part = part })
				end,
			},
			{
				"Wide",
				4,
				function()
					S.Wide.FireAll({ id = 4, text = string.rep("w", 180) })
				end,
			},
			{
				"Wrapped",
				5,
				function()
					S.Wrapped.FireAll({ id = 5, n = 8 })
				end,
			},
		}
		for _, case in cases do
			local ms = member(server, case[1])
			local fast, general = both(server, ms, case[2], case[3])
			expect(fast.Slot.Bytes).toEqualBytes(general.Slot.Bytes)
			expect(fast.Slot.Refs).toEqual(general.Slot.Refs)
			expect(fast.Slot.Gen).toBe(general.Slot.Gen)
			expect(fast.Slot.Prio).toBe(general.Slot.Prio)
			expect(fast.Sent).toBe(1)
			expect(general.Sent).toBe(1)
			expect(fast.BytesOut).toBe(general.BytesOut)
			expect(fast.Taps).toEqual(general.Taps)
			expect(#fast.Taps).toBe(1)
			expect(fast.Taps[1][4]).toBe("V")
			expect(fast.Hot).toBe(true)
			expect(general.Hot).toBe(true)
		end
		expect(slot(server, member(server, "Held"), 1).Refs).toEqual({ part })
		local units = {}
		sim.As(alice).Unit.On(function(u)
			table.insert(units, u)
		end)
		sim.Step(2)
		expect(#units).toBe(1)
		expect(units[1].seq).toBe(3)
		expect(#sim.Violations(alice)).toBe(0)
		part:Destroy()
	end)

	it("takes a value its check refuses through the protected encode: the same error, drop and bytes", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		local S = sim.Server
		-- Check a proxy and a table whose vector field contains the wrong type.
		local proxy = setmetatable({}, { __index = unit(9, 1) })
		local ms = member(server, "Unit")
		local fast, general = both(server, ms, 9, function()
			S.Unit.FireAll(proxy)
		end)
		expect(fast.Slot.Bytes).toEqualBytes(general.Slot.Bytes)
		for _, bad in { { id = 1, seq = 1, pos = "north", yaw = 0 }, { id = 1, seq = 1, yaw = 0 }, 5 } do
			local texts = {}
			for pass = 1, 2 do
				forceGeneral(server, pass == 2)
				local ok, err = pcall(S.Strict.FireAll, bad)
				expect(ok).toBe(false)
				texts[pass] = err
			end
			forceGeneral(server, false)
			expect(texts[1]).toBe(texts[2])
			expect(has(texts[1], "IntegrationLatestFast.Strict.FireAll")).toBe(true)
		end
		local loose = member(server, "Loose")
		local sent = loose.Stats.Sent
		S.Loose.FireAll({ id = 1, seq = 1, pos = Vector3.new(0 / 0, 0, 0), yaw = 0 })
		expect(loose.Stats.Sent).toBe(sent)
		expect(loose.Stats.Dropped ~= nil).toBe(true)
	end)

	it("sends nothing from a copy that does not own its realm, as any send", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		sim.Step(3)
		sim.Server.Unit.FireAll(unit(1, 1))
		-- RefreshOwner marks a second live copy as failed.
		server.Lifecycle.Owner = "Failed"
		server._OwnerFailed = true
		local ok, err = pcall(sim.Server.Unit.FireAll, unit(1, 2))
		expect({ ok, has(err, "another live copy of Signet owns this realm"), member(server, "Unit").Stats.Sent }).toEqual({
			false,
			true,
			1,
		})
	end)

	it("leaves a Granted define, an outbound hook and a stopped runtime to the general path", function()
		local sim = track.Loopback(Granted, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local got = {}
		sim.ServerNet.Server.Grant(alice, "IntegrationLatestFastGranted")
		sim.As(alice).Unit.On(function(u)
			table.insert(got, u.seq)
		end)
		sim.Step(3)
		sim.Server.Unit.FireAll(unit(1, 5))
		sim.Server.Unit.FireAllEach({ unit(2, 6), unit(3, 7) })
		expect(next(server.Sched.VLatest)).toBeNil()
		sim.Step(2)
		table.sort(got)
		expect(got).toEqual({ 5, 6, 7 })

		local sim2 = track.Loopback(Bundle, { Mode = "Integrity" })
		local bob = sim2.Players[1]
		local seen, heard = {}, {}
		sim2.ServerNet.Use({
			Name = "veto",
			Outbound = function(_ctx, value)
				table.insert(seen, value.seq)
				return value.seq ~= 2
			end,
		})
		sim2.As(bob).Unit.On(function(u)
			table.insert(heard, u.seq)
		end)
		sim2.Server.Unit.FireAllEach({ unit(1, 1), unit(2, 2), unit(3, 3) })
		sim2.Step(2)
		table.sort(heard)
		expect(seen).toEqual({ 1, 2, 3 })
		expect(heard).toEqual({ 1, 3 })

		Runtime.Stop(Harness.Server(sim2))
		local ok, err = pcall(sim2.Server.Unit.FireAllEach, { unit(1, 1) })
		expect(ok).toBe(false)
		expect(has(err, "stopped runtime")).toBe(true)
	end)
end)

describe("a Latest member's FireAll and a hook its own encode installs", function()
	it("gives the hook its say on that send, as the general path does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		local ms = member(server, "Wrapped")
		local heard, calls = 0, 0
		sim.As(sim.Players[1]).Wrapped.On(function()
			heard += 1
		end)
		sim.Step(2)
		sim.Server.Wrapped.FireAll({ id = 1, n = 5 })
		expect(ms.Stats.Sent).toBe(1)
		wrapStop = function()
			sim.ServerNet.Use({
				Name = "IntegrationLatestFastDuring",
				Outbound = function(context, value)
					calls += 1
					return not (context.Event == "IntegrationLatestFast.Wrapped" and value.id == 2)
				end,
			})
		end
		sim.Server.Wrapped.FireAll({ id = 2, n = 99 })
		wrapStop = nil
		sim.Step(3)
		expect({ calls, heard, ms.Stats.Sent, ms.Stats._ByReason.UseVeto }).toEqual({ 1, 1, 1, 1 })
	end)
end)

describe("FireAllEach", function()
	it("leaves in every key's slot what a FireAll per value leaves, with its counts and taps", function()
		local sims, results = {}, {}
		-- Enabling the tap forces the list through individual sends.
		for pass = 1, 4 do
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 5 })
			sims[pass] = sim
			local server = Harness.Server(sim)
			local ms = member(server, "Unit")
			local list = {}
			for id = 1, 150 do
				list[id] = unit(id, 40)
			end
			local taps = {}
			if pass > 2 then
				server.Debug.Tap = function(direction, _player, tapped, lane, bytes, value)
					table.insert(taps, { direction, lane, bytes, value.id, tapped.Stats.Sent })
				end
			end
			if pass % 2 == 1 then
				sim.Server.Unit.FireAllEach(list)
			else
				for id = 1, 150 do
					sim.Server.Unit.FireAll(list[id])
				end
			end
			server.Debug.Tap = nil
			-- The list is waiting as rows.
			Datagram.Dissolve(server, server.Sched.VLatest)
			local slots = {}
			for id = 1, 150 do
				local s = slot(server, ms, id)
				slots[id] = { s.Bytes, s.Gen, s.Prio }
			end
			results[pass] = {
				Slots = slots,
				Sent = ms.Stats.Sent,
				BytesOut = ms.Stats.BytesOut,
				Taps = taps,
				Hot = server.Sched.Hot,
			}
		end
		expect(results[1].Sent).toBe(150)
		expect(results[1]).toEqual(results[2])
		expect(results[3]).toEqual(results[4])
		expect(results[3].Slots).toEqual(results[1].Slots)
		expect({ #results[3].Taps, results[3].Taps[150][5] }).toEqual({ 150, 150 })
		local got = {}
		sims[1].As(sims[1].Players[1]).Unit.On(function(u)
			got[u.id] = u
		end)
		sims[1].Step(4)
		for id = 1, 150 do
			expect(got[id].seq).toBe(40)
			expect(got[id].pos).toBe(unit(id, 40).pos)
		end
	end)

	it("hands a value that is not a plain struct to FireAll and goes on with the next", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		local got = {}
		sim.As(alice).Unit.On(function(u)
			got[u.id] = u.seq
		end)
		local proxy = setmetatable({}, { __index = unit(2, 12) })
		sim.Server.Unit.FireAllEach({ unit(1, 11), proxy, unit(3, 13) })
		expect(member(server, "Unit").Stats.Sent).toBe(3)
		sim.Step(2)
		expect(got).toEqual({ 11, 12, 13 })

		-- With Error the first invalid value stops the list. The message names that
		-- value and earlier sends stand.
		local strict = member(server, "Strict")
		local ok, err =
			pcall(sim.Server.Strict.FireAllEach, { unit(1, 1), unit(2, 2), { id = 3, seq = "x" }, unit(4, 4) })
		expect(ok).toBe(false)
		expect(has(err, "IntegrationLatestFast.Strict.FireAll:")).toBe(true)
		expect(has(err, "(value 3 of FireAllEach's list)")).toBe(true)
		expect(strict.Stats.Sent).toBe(2)
		-- With Drop each invalid value counts as a drop and the rest of
		-- the list goes through.
		local loose = member(server, "Loose")
		sim.Server.Loose.FireAllEach({ unit(1, 1), { id = 2 }, unit(3, 3), 7, unit(5, 5) })
		expect(loose.Stats.Sent).toBe(3)
		-- Even a plain struct can end the run if the encoder finds NaN or an
		-- out-of-range number.
		local nan = { id = 6, seq = 6, pos = Vector3.new(0 / 0, 0, 0), yaw = 0 }
		local wide = { id = 70000, seq = 7, pos = Vector3.zero, yaw = 0 }
		sim.Server.Loose.FireAllEach({ unit(8, 8), nan, wide, unit(9, 9) })
		expect(loose.Stats.Sent).toBe(5)
		expect(loose.Stats.Dropped.Invalid).toBe(4)
		local okNan, errNan = pcall(sim.Server.Strict.FireAllEach, { unit(8, 8), nan, unit(9, 9) })
		expect(okNan).toBe(false)
		expect(has(errNan, "(value 2 of FireAllEach's list)")).toBe(true)
		expect(strict.Stats.Sent).toBe(3)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("is a FireAll per value for a record too long for the one-byte length, a converter and a nested send", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local server = Harness.Server(sim)
		wrapFaces = sim.Server
		local wide, wrapped, levels = {}, {}, {}
		sim.As(alice).Wide.On(function(v)
			wide[v.id] = #v.text
		end)
		sim.As(alice).Wrapped.On(function(v)
			wrapped[v.id] = v.n
		end)
		sim.As(alice).Level.On(function(v)
			table.insert(levels, v)
		end)
		sim.Server.Wide.FireAllEach({ { id = 1, text = string.rep("a", 150) }, { id = 2, text = "b" } })
		sim.Server.Wrapped.FireAllEach({ { id = 1, n = 5 }, { id = 2, n = 120 }, { id = 3, n = 6 } })
		expect(member(server, "Wide").Stats.Sent).toBe(2)
		expect(member(server, "Wrapped").Stats.Sent).toBe(3)
		sim.Step(2)
		expect(wide).toEqual({ 150, 1 })
		expect(wrapped).toEqual({ 5, 120, 6 })
		expect(levels).toEqual({ 120 })
		wrapFaces = nil
	end)

	it("stops where a value's converter stopped the runtime, as the FireAll after it would", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		wrapStop = function()
			Runtime.Stop(server)
		end
		local ok, err =
			pcall(sim.Server.Wrapped.FireAllEach, { { id = 1, n = 5 }, { id = 2, n = 99 }, { id = 3, n = 6 } })
		wrapStop = nil
		expect(ok).toBe(false)
		expect(has(err, "stopped runtime")).toBe(true)
		expect(has(err, "(value 3 of FireAllEach's list)")).toBe(true)
		expect(member(server, "Wrapped").Stats.Sent).toBe(2)
		local sim2 = track.Loopback(Bundle, { Mode = "Integrity" })
		local server2 = Harness.Server(sim2)
		local stops = setmetatable({}, {
			__index = function(_, key)
				Runtime.Stop(server2)
				return unit(2, 2)[key]
			end,
		})
		local ok2, err2 = pcall(sim2.Server.Unit.FireAllEach, { unit(1, 1), stops, unit(3, 3), unit(4, 4) })
		expect(ok2).toBe(false)
		expect(has(err2, "stopped runtime")).toBe(true)
		expect(has(err2, "(value 3 of FireAllEach's list)")).toBe(true)
		expect(member(server2, "Unit").Stats.Sent).toBe(2)
	end)

	it("marks the flush for a run whose first value was dropped", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		local got = {}
		sim.As(sim.Players[1]).Loose.On(function(u)
			table.insert(got, u.id)
		end)
		sim.Step(3)
		server.Sched.Hot = false
		-- FireAll drops the first invalid value under Drop. The next two
		-- values form the run.
		sim.Server.Loose.FireAllEach({ { id = "bad" }, unit(2, 1), unit(3, 1) })
		expect({ server.Sched.Hot, member(server, "Loose").Stats.Sent }).toEqual({ true, 2 })
		sim.Step(3)
		table.sort(got)
		expect(got).toEqual({ 2, 3 })
	end)

	it("sends nothing after a list's own code or a tap stopped the runtime", function()
		-- A list can stop the runtime inside __index. Even the value returned by that
		-- lookup must stay unsent.
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		local list = setmetatable({ unit(1, 1) }, {
			__len = function()
				return 3
			end,
			__index = function(_, i)
				Runtime.Stop(server)
				return unit(i, i)
			end,
		})
		local ok, err = pcall(sim.Server.Unit.FireAllEach, list)
		expect({ ok, has(err, "stopped runtime"), member(server, "Unit").Stats.Sent }).toEqual({ false, true, 1 })
		-- Stopping the runtime from the second send's tap must prevent the third send.
		local sim2 = track.Loopback(Bundle, { Mode = "Integrity" })
		local server2 = Harness.Server(sim2)
		local calls = 0
		server2.Debug.Tap = function()
			calls += 1
			if calls == 2 then
				Runtime.Stop(server2)
			end
		end
		local ok2, err2 = pcall(sim2.Server.Unit.FireAllEach, { unit(1, 1), unit(2, 2), unit(3, 3) })
		expect({ ok2, has(err2, "(value 3 of FireAllEach's list)"), member(server2, "Unit").Stats.Sent }).toEqual({
			false,
			true,
			2,
		})
	end)

	it("sends reliable, broadcast and unreliable members' values in order, as FireAll does", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local notes, snaps, sparks = {}, {}, {}
		sim.As(alice).Note.On(function(v)
			table.insert(notes, v.text)
		end)
		sim.As(alice).Snap.On(function(v)
			table.insert(snaps, v.text)
		end)
		sim.As(alice).Spark.On(function(v)
			table.insert(sparks, v.id)
		end)
		sim.Server.Note.FireAllEach({ { id = 1, text = "a" }, { id = 2, text = "b" }, { id = 3, text = "c" } })
		sim.Server.Snap.FireAllEach({ { id = 1, text = "x" }, { id = 2, text = "y" } })
		sim.Server.Spark.FireAllEach({ { id = 4, at = Vector3.one }, { id = 5, at = Vector3.zero } })
		sim.Server.Note.FireAllEach({})
		sim.Step(2)
		expect(notes).toEqual({ "a", "b", "c" })
		expect(snaps).toEqual({ "x", "y" })
		table.sort(sparks)
		expect(sparks).toEqual({ 4, 5 })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("keeps the verb a face built: the same function at every index, across collections", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local first = sim.Server.Unit.FireAllEach
		for _ = 1, 3 do
			local sentinel = setmetatable({}, { __mode = "k" })
			sentinel[{}] = true
			while next(sentinel) ~= nil do
				local _ = table.create(64)
			end
		end
		expect(sim.Server.Unit.FireAllEach == first).toBe(true)
	end)

	it("is built at a face's first use, and refuses what a list cannot carry", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local S = sim.Server
		-- A face creates its closure only on first use.
		expect(rawget(S.Unit, "FireAllEach")).toBeNil()
		expect(type(S.Unit.FireAllEach)).toBe("function")
		expect(type(S.Both.FireAllEach)).toBe("function")
		local function refused(fn, ...): string
			local ok, err = pcall(fn, ...)
			expect(ok).toBe(false)
			return err
		end
		expect(refused(S.Unit.FireAllEach, S.Unit)).toBe(
			"Signet: IntegrationLatestFast.Unit.FireAllEach: called with ':'; call it with '.' not ':'"
		)
		expect(has(refused(S.Unit.FireAllEach, 5), "expected a list of values, got number 5")).toBe(true)
		expect(has(refused(S.Pair.FireAllEach, { 1 }), "takes one value per element")).toBe(true)
		expect(has(refused(S.Token.FireAllEach, {}), "carries t.Ticket")).toBe(true)
		local client = sim.As(sim.Players[1])
		expect(has(
			refused(function()
				return client.Unit.FireAllEach
			end),
			"is server->client; clients can On/Once/Wait it"
		)).toBe(true)
		expect(has(
			refused(function()
				return S.Up.FireAllEach
			end),
			"IntegrationLatestFast.Up has no member 'FireAllEach'"
		)).toBe(true)
	end)
end)

-- Each value starts at the beginning of the same scratch stream. The run writes the
-- slot from there without committing the stream.
describe("FireAllEach's run, value by value as FireAll", function()
	local TWO_PI = 2 * math.pi
	local F32_MAX = 3.4028234663852886e38
	local function wide(id: number, yaw: number)
		return { id = id, seq = 65535, pos = Vector3.new(F32_MAX, -F32_MAX, 1e-45), yaw = yaw }
	end
	-- Use a fresh simulation for each list so previous slots cannot
	-- affect the comparison.
	local function script(each: boolean)
		local sim = track.Loopback(Run, { Mode = "Integrity", Seed = 9 })
		local server = Harness.Server(sim)
		local S = sim.Server
		local got = {}
		for _, path in { "HotUnit", "Last", "Flags", "Fresh" } do
			got[path] = {}
			sim.As(sim.Players[1])[path].On(function(v)
				table.insert(got[path], v)
			end)
		end
		local lists = {
			HotUnit = {
				{},
				{ unit(1, 1) },
				{ unit(2, 1), unit(3, 1), unit(2, 2) },
				{ wide(4, 0), wide(5, -0), wide(6, TWO_PI - 1e-12), wide(7, TWO_PI), wide(8, -1e-9), wide(9, 1e6) },
				{ wide(10, -1e6), wide(11, math.pi), wide(12, TWO_PI * 65535 / 65536 + 1e-7) },
			},
			Last = { { unit(1, 1), unit(2, 2), unit(3, 3) } },
			Flags = {
				{ { id = 1, on = true, up = false, hp = 255 }, { id = 2, on = false, up = true, hp = 0 } },
				-- A number in a Bool field and a string in a numeric field must both
				-- drop as they do with FireAll.
				{ { id = 3, on = 1, up = true, hp = 1 }, { id = 4, on = true, up = true, hp = "1" } },
				{ { id = 5, on = true, up = true, hp = 5 } },
			},
			Fresh = { { unit(1, 1), unit(2, 2) } },
		}
		-- A run nested inside another encode must leave the same values as separate
		-- FireAll calls.
		nest = { Faces = S, Each = each, List = { unit(40, 1), unit(41, 1), unit(40, 2) } }
		S.Nest.FireAll({ id = 1, n = 5 })
		nest = nil
		for _, path in { "HotUnit", "Last", "Flags", "Fresh" } do
			for _, list in lists[path] do
				if each then
					S[path].FireAllEach(list)
				else
					for _, v in list do
						S[path].FireAll(v)
					end
				end
			end
		end
		lists.HotUnit[6] = { unit(40, 2), unit(41, 1) }
		local queued = server.Sched.Datagram.Meta[server.Sched.VLatest].Pending -- by priority
		local out = { Hot = server.Sched.Hot, Pending = { #queued[1], #queued[2], #queued[3] } }
		for path, list in lists do
			local ms = member(server, path)
			local slots = {}
			for _, l in list do
				for _, v in l do
					local key = if path == "Last" then nil else v.id
					local tokens = server.Sched.Datagram.Meta[server.Sched.VLatest].Tokens[ms]
					if key == nil or tokens[key] ~= nil then
						local sl = slot(server, ms, key)
						local hex = string.gsub(sl.Bytes, ".", function(ch: string): string
							return string.format("%02x", string.byte(ch))
						end)
						slots[tostring(key)] = { hex, sl.Gen, sl.Prio }
					end
				end
			end
			out[path] = { slots, ms.Stats.Sent, ms.Stats.BytesOut, ms.Stats.Dropped.Invalid or 0 }
		end
		sim.Step(3)
		-- Within Refresh only a changed value should send again. Identical bytes leave
		-- the slot quiet.
		local fresh = { unit(1, 1), unit(2, 3) }
		if each then
			S.Fresh.FireAllEach(fresh)
		else
			S.Fresh.FireAll(fresh[1])
			S.Fresh.FireAll(fresh[2])
		end
		out.FreshPending = Datagram.PendingCount(server, server.Sched.VLatest)
		sim.Step(3)
		out.Got = got
		return out
	end

	-- Sort keys so differences in nested tables are easy to read.
	local function text(v: any): string
		if type(v) == "table" then
			local keys = {}
			for key in v do
				table.insert(keys, key)
			end
			table.sort(keys, function(a, b)
				return tostring(a) < tostring(b)
			end)
			local parts = {}
			for _, key in keys do
				table.insert(parts, `{tostring(key)}={text(v[key])}`)
			end
			return "{" .. table.concat(parts, ",") .. "}"
		elseif type(v) == "number" then
			return string.format("%.17g", v)
		elseif typeof(v) == "Vector3" then
			return `({text(v.X)},{text(v.Y)},{text(v.Z)})`
		end
		return tostring(v)
	end

	it("leaves what a FireAll per value leaves: an empty list, one value, a repeated id, the widest values", function()
		local run, each = script(true), script(false)
		for key, x in each do
			expect(`{key} {text(run[key])}`).toBe(`{key} {text(x)}`)
		end
		expect(run.HotUnit[2]).toBe(16) -- 1 + 3 + 6 + 3 plus three nested sends
		expect(run.Flags[2]).toBe(3)
		expect(run.Flags[4]).toBe(2)
		expect(#run.Got.HotUnit).toBe(14)
		expect(#run.Got.Last).toBe(1)
		expect(run.Got.Last[1].seq).toBe(3)
		expect(#run.Got.Fresh).toBe(3)
		expect(run.FreshPending).toBe(1) -- only the changed value pending
	end)

	it("inside Stream.MaxNested encodes, OnInvalid Drop: each value dropped as a FireAll per value drops it", function()
		local out = {}
		for _, each in { true, false } do
			local sim = track.Loopback(Deep, { Mode = "Integrity" })
			deep = { Faces = sim.Server, Each = each, List = { unit(1, 1), unit(2, 1), unit(3, 1) } }
			sim.Server.Down.FireAll(1)
			local got = deep.Got
			deep = nil
			local stats = Runtime.Member(Harness.Server(sim), DeepRecord.ByPath.HotUnit).Stats
			table.insert(out, { got.n, got[1], stats.Sent, stats.Dropped.Invalid })
		end
		expect(out).toEqual({ { 1, true, 0, 3 }, { 1, true, 0, 3 } })
	end)

	it("after a throw at the first, a middle or the last value, the next run and flush are clean", function()
		for _, at in { 1, 3, 5 } do
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local server = Harness.Server(sim)
			local strict = member(server, "Strict")
			local got = {}
			sim.As(sim.Players[1]).Strict.On(function(u)
				got[u.id] = u.seq
			end)
			-- Check a refused field, a NaN angle and a field lookup that throws
			-- through a metatable.
			local throws = setmetatable(unit(at, 1), {
				__index = function()
					error("no field", 0)
				end,
			})
			throws.yaw = nil
			for _, bad in { { id = at, seq = "x" }, { id = at, seq = 1, pos = Vector3.zero, yaw = 0 / 0 }, throws } do
				local list = { unit(1, 1), unit(2, 1), unit(3, 1), unit(4, 1), unit(5, 1) }
				list[at] = bad
				local sent = strict.Stats.Sent
				local ok, err = pcall(sim.Server.Strict.FireAllEach, list)
				expect(ok).toBe(false)
				expect(has(err, `(value {at} of FireAllEach's list)`)).toBe(true)
				expect(strict.Stats.Sent - sent).toBe(at - 1)
			end
			local list = {}
			for id = 1, 5 do
				list[id] = unit(id, 2)
			end
			sim.Server.Strict.FireAllEach(list)
			sim.Step(3)
			expect(got).toEqual({ 2, 2, 2, 2, 2 })
			expect(#sim.Violations(sim.Players[1])).toBe(0)
		end
	end)

	it("a frame that mixes members: two runs and a FireAll between them", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local client = sim.As(sim.Players[1])
		local units, boths, levels = {}, {}, {}
		client.Unit.On(function(u)
			units[u.id] = u.seq
		end)
		client.Both.On(function(u)
			boths[u.id] = u.seq
		end)
		client.Level.On(function(v)
			table.insert(levels, v)
		end)
		local frames = Harness.CaptureS2C(sim, sim.Players[1], "V")
		for round = 1, 3 do
			sim.Server.Unit.FireAllEach({ unit(1, round), unit(2, round) })
			sim.Server.Level.FireAll(round)
			sim.Server.Both.FireAllEach({ unit(1, 10 + round), unit(3, 10 + round) })
			sim.Server.Unit.FireAllEach({ unit(2, 20 + round) })
			sim.Step(2)
		end
		expect(units).toEqual({ 3, 23 })
		expect(boths).toEqual({ [1] = 13, [3] = 13 })
		expect(levels).toEqual({ 1, 2, 3 })
		expect(#frames).toBe(3)
	end)
end)

describe("a Latest slot's lifetime on the direct path", function()
	it("makes no slot for a member's first FireAll that its check refuses", function()
		local Def = Net.Define("IntegrationLatestFastFirst", {
			State = Net.ToClient(
				t.Struct({ a = t.U16, b = t.U16 }),
				{ Delivery = "Latest", Refresh = 1, OnInvalid = "Drop" }
			),
		})
		local sim = track.Loopback(Def)
		local rt = Harness.Server(sim)
		local function slots(): number
			local n = 0
			for _ in rt.Sched.VLatest do
				n += 1
			end
			return n
		end
		sim.Server.State.FireAll({ a = 1, b = "bad" })
		expect({ slots(), rt.Sched.Datagram.AnyFresh == true }).toEqual({ 0, false })
		sim.Server.State.FireAll({ a = 1, b = 2 })
		expect({ slots(), rt.Sched.Datagram.AnyFresh == true }).toEqual({ 1, true })
	end)

	it("lets go of the refs a reloaded member's earlier record held when its flat record writes the slot", function()
		local V1 = Net.Define("IntegrationLatestFastRefs", {
			Obj = Net.ToClient(
				t.Struct({ id = t.U16, part = t.AnyInstance }),
				{ Delivery = "Latest", LatestKey = "id" }
			),
		})
		local sim = track.Loopback(V1)
		local rt = Harness.Server(sim)
		sim.Server.Obj.FireAll({ id = 1, part = game:GetService("Workspace") })
		sim.Step(3)
		local V2 = Net.Define("IntegrationLatestFastRefs", {
			Obj = Net.ToClient(t.Struct({ id = t.U16, x = t.U16 }), { Delivery = "Latest", LatestKey = "id" }),
		})
		local record = Harness.Internal.BundleRecord(V2)
		Runtime.Register(rt, record)
		local ms = rt.Members[record.ByPath.Obj]
		Runtime.FireAll(rt, ms, { id = 1, x = 42 })
		local meta = rt.Sched.Datagram.Meta[rt.Sched.VLatest]
		local written = rt.Sched.VLatest[meta.Tokens[ms][1]]
		expect({ written.RefN, written.Refs[1] }).toEqual({ 0 })
	end)

	it("at the key cap evicts the key written longest ago, a run's in-place write counting as a write", function()
		local sim = track.Loopback(Bundle)
		local rt = Harness.Server(sim)
		local ms = member(rt, "Unit")
		sim.Step(3)
		local cap = 1024
		local all = {}
		for id = 1, cap do
			all[id] = unit(id, 1)
		end
		-- Split the lists into groups too short to keep as rows. Rows would
		-- bypass slot creation.
		local function each(list: { any })
			for i = 1, #list, 7 do
				sim.Server.Unit.FireAllEach(table.move(list, i, math.min(i + 6, #list), 1, {}))
			end
		end
		each(all)
		sim.Step(40)
		local again = {}
		for id = 1, cap // 2 do
			again[id] = unit(id, 2)
		end
		-- The run rewrites idle slots in place.
		each(again)
		sim.Step(40)
		local tokens = rt.Sched.Datagram.Meta[rt.Sched.VLatest].Tokens[ms]
		expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(0)
		sim.Server.Unit.FireAll(unit(cap + 1, 1))
		local kept = 0
		for id = 1, cap // 2 do
			if tokens[id] ~= nil then
				kept += 1
			end
		end
		expect(kept).toBe(cap // 2)
		expect(tokens[cap + 1]).never.toBeNil()
	end)
end)

describe("FireAllEach's armed run", function()
	it("queues only the changed values of a Refresh key once the run is armed", function()
		local sim = track.Loopback(Run, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		local pending = {}
		for round = 1, 3 do
			-- The first two rounds arm the run and send both keys. The third repeats
			-- key 1 and changes key 2.
			sim.Server.Fresh.FireAllEach({ unit(1, 1), unit(2, if round == 3 then 3 else 2) })
			table.insert(pending, Datagram.PendingCount(server, server.Sched.VLatest))
			sim.Step(3)
		end
		expect(pending).toEqual({ 2, 0, 1 })
	end)
end)

-- Enough Latest members force the last names in sort order to use two-byte ids.
local wideMembers = {}
for i = 1, 150 do
	wideMembers[`Filler{i}`] = Net.ToClient(t.U8, { Delivery = "Latest" })
end
for i = 1, 12 do
	wideMembers[`ZCrowd{i}`] = Net.ToClient(Unit, { Delivery = "Latest", LatestKey = "id" })
end
local Wide = Net.Define("IntegrationLatestWide", wideMembers)
local WideRecord = Harness.Internal.BundleRecord(Wide)

describe("FireAllEach with two-byte wire ids", function()
	it("delivers every value of every member", function()
		local sim = track.Loopback(Wide, { Mode = "Integrity" })
		local server = Harness.Server(sim)
		local client = sim.As(sim.Players[1])
		local got, wide = {}, 0
		for i = 1, 12 do
			local path = `ZCrowd{i}`
			got[path] = {}
			client[path].On(function(v)
				got[path][v.id] = v.seq
			end)
			local ms = Runtime.Member(server, WideRecord.ByPath[path])
			if Ids.Encode(server.GroupKey.Ids, ms.GlobalS2C) >= 0x80 then
				wide += 1
			end
		end
		for i = 1, 12 do
			sim.Server[`ZCrowd{i}`].FireAllEach({ unit(1, i), unit(2, i + 100), unit(3, i + 200) })
		end
		sim.Step(4)
		expect(wide > 0).toBe(true)
		for i = 1, 12 do
			expect(got[`ZCrowd{i}`]).toEqual({ i, i + 100, i + 200 })
		end
	end)

	it("writes both id bytes of a new key's record once the run is armed", function()
		local sim = track.Loopback(Wide, { Mode = "Integrity" })
		local client = sim.As(sim.Players[1])
		local got = {}
		for i = 1, 12 do
			local path = `ZCrowd{i}`
			got[path] = {}
			client[path].On(function(v)
				got[path][v.id] = v.seq
			end)
		end
		for round = 0, 2 do
			for i = 1, 12 do
				-- The first round arms the run. Each later round rewrites keys 1 and 2
				-- and adds a new key.
				sim.Server[`ZCrowd{i}`].FireAllEach({ unit(1, i + round), unit(2, i + 100), unit(3 + round, i + 200) })
			end
			sim.Step(4)
		end
		for i = 1, 12 do
			expect(got[`ZCrowd{i}`]).toEqual({ i + 2, i + 100, i + 200, i + 200, i + 200 })
		end
	end)
end)

local Charged = Net.Define("IntegrationLatestCharge", {
	Obj = Net.ToClient(t.Struct({ id = t.U16, part = t.AnyInstance }), { Delivery = "Latest", LatestKey = "id" }),
})

describe("V-lane budget", function()
	it("charges each V frame, its call and its refs to every established player's main bucket", function()
		local sim = track.Loopback(Charged)
		local rt = Harness.Server(sim)
		sim.Step(3)
		local frames = Harness.CaptureS2C(sim, sim.Players[1], "V")
		local before = {}
		for player, session in rt.Sessions do
			session.Bucket.Rate = 0
			before[player] = session.Bucket.Tokens
		end
		local workspace = game:GetService("Workspace")
		for id = 1, 3 do
			sim.Server.Obj.FireAll({ id = id, part = workspace })
		end
		sim.Step(1)
		expect(#frames).toBe(1)
		local want = buffer.len(frames[1]) + Budget.CallBytes + 3 * Budget.RefBytes
		for player, session in rt.Sessions do
			expect(before[player] - session.Bucket.Tokens).toBe(want)
		end
	end)

	it("charges the frames of a V pack that threw with the next flush's", function()
		local logs = Harness.Logs()
		local sim = track.Loopback(Charged)
		local rt = Harness.Server(sim)
		sim.Step(3)
		local transport = rt.Transport
		local fireAll = transport.FireAllClients
		local want = 0
		transport.FireAllClients = function(lane, frame, ...)
			if lane == "V" then
				want += buffer.len(frame) + Budget.CallBytes + select("#", ...) * Budget.RefBytes
			end
			return fireAll(lane, frame, ...)
		end
		local before = {}
		for player, session in rt.Sessions do
			session.Bucket.Rate = 0
			before[player] = session.Bucket.Tokens
		end
		local S = rt.Sched
		local emit = S.EmitBroadcast
		S.EmitBroadcast = function(...)
			emit(...)
			S.EmitBroadcast = emit
			error("the seal of a V frame threw")
		end
		local workspace = game:GetService("Workspace")
		for id = 1, 3 do
			sim.Server.Obj.FireAll({ id = id, part = workspace })
		end
		sim.Step(1)
		for id = 4, 5 do
			sim.Server.Obj.FireAll({ id = id, part = workspace })
		end
		sim.Step(2)
		transport.FireAllClients = fireAll
		expect(#logs.Find("FLUSH_ERROR")).toBe(1)
		logs.Stop()
		expect(want).toBeGreaterThan(0)
		for player, session in rt.Sessions do
			expect(before[player] - session.Bucket.Tokens).toBe(want)
		end
	end)
end)

describe("client batch receive", function()
	it("keeps each key's newest frame across reordered V frames", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local client = sim.As(sim.Players[1])
		local got = {}
		client.Unit.On(function(v)
			table.insert(got, v.id * 1000 + v.seq)
		end)
		sim.Step(3)
		local transport = sim._ServerRuntime.Transport
		local fireAll = transport.FireAllClients
		local held = {}
		transport.FireAllClients = function(lane, frame, ...)
			if lane == "V" then
				table.insert(held, table.pack(lane, frame, ...))
				return
			end
			return fireAll(lane, frame, ...)
		end
		for s = 1, 3 do
			-- Three records leave separately.
			sim.Server.Unit.FireAllEach({ unit(1, s), unit(2, s), unit(3, s) })
			sim.Step(1)
		end
		transport.FireAllClients = fireAll
		expect(#held).toBe(3)
		for _, i in { 1, 3, 2 } do
			fireAll(table.unpack(held[i], 1, held[i].n))
		end
		sim.Step(3)
		expect(got).toEqual({ 1001, 2001, 3001, 1003, 2003, 3003 })
	end)

	it("drops each key of a batch older than the key's last batch, and counts every drop", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local player = sim.Players[1]
		local client = sim.As(player)
		local crt = Harness.Client(sim, player)
		local got = {}
		client.Unit.On(function(v)
			table.insert(got, v.id * 1000 + v.seq)
		end)
		sim.Step(3)
		local transport = sim._ServerRuntime.Transport
		local fireAll = transport.FireAllClients
		local held = {}
		transport.FireAllClients = function(lane, frame, ...)
			if lane == "V" then
				table.insert(held, table.pack(lane, frame, ...))
				return
			end
			return fireAll(lane, frame, ...)
		end
		for s = 1, 3 do
			local list = {}
			for id = 1, 5 do
				list[id] = unit(id, s)
			end
			-- Five records of the same member share a BATCH header.
			sim.Server.Unit.FireAllEach(list)
			sim.Step(1)
		end
		transport.FireAllClients = fireAll
		expect(#held).toBe(3)
		for _, i in { 1, 3, 2 } do
			fireAll(table.unpack(held[i], 1, held[i].n))
		end
		sim.Step(3)
		expect(got).toEqual({ 1001, 2001, 3001, 4001, 5001, 1003, 2003, 3003, 4003, 5003 })
		expect(member(crt, "Unit").Stats._ByReason.LatestOlder).toBe(5)
	end)
end)

describe("a Latest member reloaded with another priority", function()
	it("keeps an existing key in the queue of the priority it was made with", function()
		local shape = t.Struct({ id = t.U8, x = t.U8 })
		local function define(prio)
			return Net.Define("IntegrationLatestFastReload", {
				A = Net.ToClient(shape, { Delivery = "Latest", LatestKey = "id", Priority = prio }),
				B = Net.ToClient(shape, { Delivery = "Latest", LatestKey = "id", Priority = "Normal" }),
			})
		end
		local sim = track.Loopback(define("Low"), { Mode = "Integrity", Manual = true })
		local first = sim.Players[1]
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, first)
		end, 600, "first client's handshake")
		sim.Step(2)
		local initial = { { id = 2, x = 1 }, { id = 1, x = 1 } }
		sim.Server.A.FireAllEach(initial)
		sim.Server.B.FireAllEach(initial)
		sim.Step(3)
		local nextRecord = Harness.Internal.BundleRecord(define("High"))
		local rt = Harness.Server(sim)
		Harness.Internal.Runtime.Register(rt, nextRecord)
		local peer = sim.AddPlayer({ LoadDelay = 0.1 })
		local client = Harness.Client(sim, peer)
		Harness.Internal.Runtime.Register(client, nextRecord)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, peer)
		end, 600, "new client's handshake")
		sim.Step(2)
		local serverFaces = Harness.Internal.Faces.Build(rt, nextRecord, "Server")
		local clientFaces = Harness.Internal.Faces.Build(client, nextRecord, "Client")
		local order = {}
		clientFaces.A.On(function(v)
			if v.id == 1 then
				table.insert(order, "A")
			end
		end)
		clientFaces.B.On(function(v)
			if v.id == 1 then
				table.insert(order, "B")
			end
		end)
		local update = { { id = 2, x = 2 }, { id = 1, x = 2 } }
		serverFaces.A.FireAllEach(update)
		serverFaces.B.FireAllEach(update)
		sim.Step(3)
		expect(order).toEqual({ "B", "A" })
	end)
end)

describe("a Latest member's Fire", function()
	it("writes the general path's record into the peer's slot, both ways, new, pending, sent and refused", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		sim.Step(3)
		local alice, bob = table.unpack(sim.Players)
		local server, client = Harness.Server(sim), Harness.Client(sim, alice)
		local toAlice = Harness.Session(sim, alice).Latest
		local writes, writeLatest = 0, Datagram.WriteLatest
		Datagram.WriteLatest = function(...)
			writes += 1
			return writeLatest(...)
		end
		local ok, err = pcall(function()
			-- The first round creates slots. The second overwrites pending slots and
			-- the third overwrites sent ones.
			for round = 1, 3 do
				for _, case in
					{
						{ server, "Unit", 7, sim.Server.Unit.Fire, unit(7, round), alice, toAlice },
						{ server, "Both", 9, sim.Server.Both.Fire, unit(9, round), alice, toAlice },
						{ client, "Both", 9, sim.As(alice).Both.Fire, unit(9, round), nil, client.Client.Latest },
					} :: { any }
				do
					local rt, path, key, fire, value, player, lane = table.unpack(case, 1, 7)
					local before = writes
					local fast, general = both(rt, member(rt, path), key, function()
						if player ~= nil then
							fire(player, value)
						else
							fire(value)
						end
					end, lane)
					expect(fast).toEqual(general)
					expect(fast.Sent).toBe(1)
					expect(fast.Taps[1][4]).toBe("U")
					-- Only the general pass writes here.
					expect(writes - before).toBe(1)
				end
				if round == 2 then
					sim.Step(2)
				end
			end
		end)
		Datagram.WriteLatest = writeLatest
		assert(ok, err)

		local texts = {}
		for pass = 1, 2 do
			forceGeneral(server, pass == 2)
			local fine, text = pcall(sim.Server.Strict.Fire, alice, { id = 1, seq = "x", pos = Vector3.zero, yaw = 0 })
			expect(fine).toBe(false)
			texts[pass] = text
		end
		forceGeneral(server, false)
		expect(texts[1]).toBe(texts[2])

		local got = { {}, {}, {} }
		sim.As(alice).Unit.On(function(u)
			table.insert(got[1], u.seq)
		end)
		sim.As(bob).Unit.On(function(u)
			table.insert(got[2], u.seq)
		end)
		sim.Server.Both.On(function(player, u)
			table.insert(got[3], { player, u.seq })
		end)
		sim.Step(2)
		expect(got).toEqual({ { 3 }, {}, { { alice, 3 } } })
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
