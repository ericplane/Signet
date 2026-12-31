--!nonstrict
-- MicroProfiler labels must balance in Studio and incur no calls on a live runtime.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Signet = ReplicatedStorage.Packages.Signet
local Flush = require(Signet.Sched.Flush)
local FlushServer = require(Signet.Sched.FlushServer)
local Use = require(Signet.Features.Use)
local Records = require(Signet.Wire.Records)
local Frame = require(Signet.Core.CryptoLink).Frame

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local MockNet = Harness.MockNet
local t = Net.T
local CALMFRAME, NOTEEND = Harness.Slot.CALMFRAME, Harness.Slot.NOTEEND

local Bundle = Net.Define("ProfileLabels", {
	Ping = Net.ToServer(t.U16),
	Move = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
	Note = Net.ToClient(t.U16),
	Tick = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Drift = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Slab = Net.ToClient(t.Buffer(12000), { Broadcast = "Always" }),
	Bell = Net.ToClient(t.U16),
	Ask = Net.CallClient(t.U16, t.U16, { Timeout = 5 }),
})
local record = Internal.BundleRecord(Bundle)

local FRAMES = 600
local SETTLE = 60
local SLAB, SLABS = 10000, 8 -- together exceed one 64 KB broadcast frame
-- Each case gives IsStudio, ProfileDetail and the number of labels open in the
-- listener. Studio opens Signet:recv and adds the definition's label with
-- ProfileDetail.
local MODES = { { true, true, 2 }, { true, false, 1 }, { false, true, 0 } }
local mocks = {}
local patched = {}

-- The runtime looks up this function on every call, so a wrapper can count calls until
-- restore puts the original back.
local function patch(module, key: string, wrap)
	table.insert(patched, { module, key, module[key] })
	module[key] = wrap(module[key])
end

local function restore()
	for i = #patched, 1, -1 do
		local entry = patched[i]
		entry[1][entry[2]] = entry[3]
	end
	table.clear(patched)
end

afterEach(function()
	restore()
	if TestHost.IsLune then
		TestHost.Raw.Profile.Enable(false)
		TestHost.Raw.Profile.Clear()
	end
	for _, mock in mocks do
		MockNet.Destroy(mock)
	end
	table.clear(mocks)
end)

-- The mock records listener errors so stepping can continue past them.
local function stepThrough(mock, frames: number)
	for _ = 1, frames do
		MockNet.Step(mock)
		MockNet.TakeErrors(mock)
	end
end

local function step(mock)
	MockNet.Step(mock)
	local errors = MockNet.TakeErrors(mock)
	if errors[1] ~= nil then
		error(errors[1], 0)
	end
end

-- Set IsStudio on the host and start the runtime in Api.Start order.
local function boot(mock, seams, realm: string, studio: boolean, detail: boolean)
	local host = table.clone(seams.Host)
	host.IsStudio = studio
	local rt = Runtime.New({
		Realm = realm,
		Name = realm,
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = host,
	})
	Runtime.Register(rt, record)
	expect(rt.Studio).toBe(studio)
	expect(Runtime.Configure(rt, { Debug = { ProfileDetail = detail } })).toBeNil()
	local started = false
	MockNet.Spawn(mock, function()
		Runtime.Preload(rt, function()
			return rt.State == "Created"
		end)
		Runtime.Start(rt)
		started = true
	end)
	for _ = 1, FRAMES do
		if started then
			return rt
		end
		step(mock)
	end
	error(`{realm} did not start within {FRAMES} frames`, 0)
end

-- Return a ready server and client with their faces and the client runtime.
local function pair(serverStudio: boolean, clientStudio: boolean, detail: boolean)
	local mock = MockNet.New({
		Seed = 1,
		FakePlayers = Internal.FakePlayers,
		Blake3 = Internal.Platform.Roblox.Blake3(),
	})
	table.insert(mocks, mock)
	local server = boot(mock, MockNet.ServerSeams(mock), "Server", serverStudio, detail)
	local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
	local client = boot(mock, MockNet.ClientSeams(mock, player), "Client", clientStudio, detail)
	for _ = 1, FRAMES do
		if Runtime.IsReady(client, nil) and Runtime.IsReady(server, player) then
			break
		end
		step(mock)
	end
	expect(Runtime.IsReady(server, player)).toBe(true)
	-- Let the joiner's drain and acknowledgements finish before measuring profile
	-- calls.
	for _ = 1, SETTLE do
		step(mock)
	end
	return mock,
		server,
		player,
		Internal.Faces.Build(server, record, "Server"),
		Internal.Faces.Build(client, record, "Client"),
		client
end

-- Count profile calls on each lane after the handshake settles.
local function traffic(serverStudio: boolean, clientStudio: boolean, detail: boolean): ({ [string]: number }, number)
	local mock, _, player, s, c = pair(serverStudio, clientStudio, detail)
	local got = {}
	for _, name in { "Ping", "Move" } do
		s[name].On(function(_, v)
			got[name] = v
		end)
	end
	for _, name in { "Note", "Tick", "Wave", "Drift" } do
		c[name].On(function(v)
			got[name] = v
		end)
	end
	TestHost.Raw.Profile.Clear()
	TestHost.Raw.Profile.Enable(true)
	c.Ping.Fire(1)
	c.Move.Fire(2)
	s.Note.Fire(player, 3)
	s.Tick.Fire(player, 4)
	s.Wave.FireAll(5)
	s.Drift.FireAll(6)
	for _ = 1, 20 do
		step(mock)
	end
	TestHost.Raw.Profile.Enable(false)
	expect(got).toEqual({ Ping = 1, Move = 2, Note = 3, Tick = 4, Wave = 5, Drift = 6 })
	return TestHost.Raw.Profile.Labels(), TestHost.Raw.Profile.Ends()
end

local function names(labels: { [string]: number }): { string }
	local out = {}
	for name, n in labels do
		expect(n > 0).toBe(true)
		table.insert(out, name)
	end
	table.sort(out)
	return out
end

local function total(labels: { [string]: number }): number
	local n = 0
	for _, count in labels do
		n += count
	end
	return n
end

-- Unmatched profile begins give the number of labels still open.
local function depth(): number
	return total(TestHost.Raw.Profile.Labels()) - TestHost.Raw.Profile.Ends()
end

local function on(...: string): { string }
	local out = {}
	for _, member in { ... } do
		table.insert(out, `Signet:on:ProfileLabels.{member}`)
	end
	return out
end

local function sorted(...: { string }): { string }
	local out = {}
	for _, list in { ... } do
		table.move(list, 1, #list, #out + 1, out)
	end
	table.sort(out)
	return out
end

describe("MicroProfiler labels", function()
	itLune("outside Studio: no label call on either realm, with or without ProfileDetail", function()
		for _, detail in { false, true } do
			local labels, ends = traffic(false, false, detail)
			expect(names(labels)).toEqual({})
			expect(ends).toBe(0)
		end
	end)

	itLune("outside Studio, ProfileDetail leaves a broadcast-only Heartbeat on the lean path", function()
		local mock, server, _, s, c = pair(false, false, true)
		local waves = {}
		c.Wave.On(function(v)
			table.insert(waves, v)
		end)
		-- Only the general seal lists references in S.BRefs before sending. This
		-- distinguishes it from leanBroadcast, as in LeanFrame.spec.
		local wrote = 0
		server.Sched.BRefs = setmetatable({}, {
			__newindex = function(self, key, value)
				wrote += 1
				rawset(self, key, value)
			end,
		})
		for i = 1, 3 do
			s.Wave.FireAll(i)
			step(mock)
		end
		step(mock)
		expect(waves).toEqual({ 1, 2, 3 })
		expect(wrote).toBe(0)
	end)

	itLune("outside Studio with ProfileDetail: a lone unicast and a broadcast past one frame call no label", function()
		local mock, _, player, s, c = pair(false, false, true)
		local notes, bytes = {}, 0
		c.Note.On(function(v)
			table.insert(notes, v)
		end)
		c.Slab.On(function(b)
			bytes += buffer.len(b)
		end)
		TestHost.Raw.Profile.Clear()
		TestHost.Raw.Profile.Enable(true)
		-- A reliable unicast alone in its Heartbeat takes unicastWhole.
		s.Note.Fire(player, 7)
		for _ = 1, 4 do
			step(mock)
		end
		-- More than one frame of records forces the general sealBroadcast loop.
		for _ = 1, SLABS do
			s.Slab.FireAll(buffer.create(SLAB))
		end
		for _ = 1, 20 do
			step(mock)
		end
		TestHost.Raw.Profile.Enable(false)
		expect(notes).toEqual({ 7 })
		expect(bytes).toBe(SLAB * SLABS)
		expect(names(TestHost.Raw.Profile.Labels())).toEqual({})
		expect(TestHost.Raw.Profile.Ends()).toBe(0)
	end)

	itLune("in Studio: Signet:recv and Signet:flush on both realms, nothing else without ProfileDetail", function()
		local labels, ends = traffic(true, true, false)
		expect(names(labels)).toEqual({ "Signet:flush", "Signet:recv" })
		expect(ends).toBe(total(labels))
	end)

	itLune("in Studio with ProfileDetail: also seal, decode, open and one label per definition", function()
		local labels, ends = traffic(true, true, true)
		expect(names(labels)).toEqual(
			sorted(
				{ "Signet:decode", "Signet:flush", "Signet:open", "Signet:recv", "Signet:seal" },
				on("Drift", "Move", "Note", "Ping", "Tick", "Wave")
			)
		)
		expect(ends).toBe(total(labels))
	end)

	itLune("each realm decides from its own host: a Studio server beside a live client", function()
		local labels, ends = traffic(true, false, true)
		expect(names(labels)).toEqual(
			sorted({ "Signet:decode", "Signet:flush", "Signet:open", "Signet:recv", "Signet:seal" }, on("Move", "Ping"))
		)
		expect(ends).toBe(total(labels))
	end)

	itLune("each realm decides from its own host: a live server beside a Studio client", function()
		local labels, ends = traffic(false, true, true)
		expect(names(labels)).toEqual(sorted({ "Signet:flush", "Signet:recv" }, on("Drift", "Note", "Tick", "Wave")))
		expect(ends).toBe(total(labels))
	end)

	itLune("every lane's handler on both realms, hello and tripwires too, is one Signet:recv in Studio only", function()
		for _, studio in { true, false } do
			local mock, _, player = pair(studio, studio, false)
			local got, want = {}, {}
			for realm, handlers in { Server = mock.ServerHandlers, Client = mock.Conns[player].Listeners } do
				for _, lane in { "H", "R", "U", "B", "V" } do
					TestHost.Raw.Profile.Clear()
					TestHost.Raw.Profile.Enable(true)
					-- Each handler drops a one-byte frame but must still open and close
					-- its label.
					if realm == "Server" then
						handlers[lane][1].Fn(player, buffer.create(1))
					else
						handlers[lane][1].Fn(buffer.create(1))
					end
					TestHost.Raw.Profile.Enable(false)
					got[`{realm} {lane}`] = { TestHost.Raw.Profile.Labels(), TestHost.Raw.Profile.Ends() }
					want[`{realm} {lane}`] = if studio then { { ["Signet:recv"] = 1 }, 1 } else { {}, 0 }
				end
			end
			expect(got).toEqual(want)
		end
	end)

	-- Keep both sides busy because a calm Heartbeat ends before the flush thread runs.
	local function busy(server, client)
		server.Sched.Air[AIR.CALMFRAME] = 0
		client.Tab[CALMFRAME], client.Tab[NOTEEND] = 0, 0
	end

	itLune("the flush thread calls Flush.Heartbeat as replaced after start, in Signet:flush in Studio only", function()
		for _, studio in { true, false } do
			local mock, server, _, _, _, client = pair(studio, studio, false)
			busy(server, client)
			local depths = {}
			patch(Flush, "Heartbeat", function(real)
				return function(rt, dt)
					table.insert(depths, depth())
					real(rt, dt)
					busy(server, client)
				end
			end)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			for _ = 1, 4 do
				step(mock)
			end
			TestHost.Raw.Profile.Enable(false)
			restore()
			expect(depths).toEqual(table.create(8, if studio then 1 else 0))
			expect(TestHost.Raw.Profile.Labels()["Signet:flush"]).toBe(if studio then 8 else nil)
		end
	end)

	itLune("in Studio with ProfileDetail: two listeners, a yielding one and a queued event run in the label", function()
		local mock, _, player, s, c = pair(false, true, true)
		local depths = {}
		local function mark(name: string)
			return function()
				depths[name] = depth()
			end
		end
		local parked = {}
		-- Yield on the first event and measure the label depth after resuming.
		local function yielding(name: string)
			return function(v)
				if v == 1 then
					parked[name] = coroutine.running()
					coroutine.yield()
				end
				depths[`{name} {v}`] = depth()
			end
		end
		TestHost.Raw.Profile.Clear()
		TestHost.Raw.Profile.Enable(true)
		-- Two listeners put Note on the list path. Tick's only listener gets a direct
		-- call.
		c.Note.On(mark("Note, first listener"))
		c.Note.On(yielding("Note"))
		c.Tick.On(yielding("Tick"))
		s.Note.Fire(player, 1)
		s.Tick.Fire(player, 1)
		-- Without a listener the client queues Wave until Connect.
		s.Wave.FireAll(1)
		for _ = 1, 20 do
			step(mock)
		end
		-- Resuming outside receive reveals any label left open at the yield.
		coroutine.resume(parked.Note)
		coroutine.resume(parked.Tick)
		-- Once Tick yields, its next event also goes through the listener list.
		s.Note.Fire(player, 2)
		s.Tick.Fire(player, 2)
		for _ = 1, 20 do
			step(mock)
		end
		c.Wave.On(mark("Wave"))
		TestHost.Raw.Profile.Enable(false)
		local labels = TestHost.Raw.Profile.Labels()
		expect(depths).toEqual({
			["Note, first listener"] = 2,
			["Note 1"] = 0,
			["Note 2"] = 2,
			["Tick 1"] = 0,
			["Tick 2"] = 2,
			Wave = 1,
		})
		expect({ labels[on("Note")[1]], labels[on("Tick")[1]], labels[on("Wave")[1]] }).toEqual({ 4, 2, 1 })
		expect(TestHost.Raw.Profile.Ends()).toBe(total(labels))
	end)

	itLune("in Studio with ProfileDetail: a server's two listeners on one member each run in its label", function()
		local mock, _, _, s, c = pair(true, false, true)
		local depths = {}
		s.Ping.On(function()
			table.insert(depths, depth())
		end)
		s.Ping.On(function()
			table.insert(depths, depth())
		end)
		TestHost.Raw.Profile.Clear()
		TestHost.Raw.Profile.Enable(true)
		c.Ping.Fire(1)
		for _ = 1, 10 do
			step(mock)
		end
		TestHost.Raw.Profile.Enable(false)
		local labels = TestHost.Raw.Profile.Labels()
		expect({ depths, labels[on("Ping")[1]] }).toEqual({ { 2, 2 }, 2 })
		expect(TestHost.Raw.Profile.Ends()).toBe(total(labels))
	end)

	itLune("in Studio with ProfileDetail: the server opens, decodes and seals inside open, decode and seal", function()
		local mock, server, player, s, c = pair(true, false, true)
		local inside = { open = {}, decode = {}, seal = {} }
		patch(Frame, "Open", function(real)
			return function(crypto, rx, fp, dgram, ...)
				if crypto == server.Crypto and not dgram then
					table.insert(inside.open, depth())
				end
				return real(crypto, rx, fp, dgram, ...)
			end
		end)
		patch(Records, "Parse", function(real)
			return function(rt, ...)
				if rt == server then
					table.insert(inside.decode, depth())
				end
				return real(rt, ...)
			end
		end)
		patch(Frame, "Seal", function(real)
			return function(crypto, tx, profile, dgram, ...)
				if crypto == server.Crypto and not dgram then
					table.insert(inside.seal, depth())
				end
				return real(crypto, tx, profile, dgram, ...)
			end
		end)
		TestHost.Raw.Profile.Clear()
		TestHost.Raw.Profile.Enable(true)
		c.Ping.Fire(1)
		s.Note.Fire(player, 2)
		s.Tick.Fire(player, 3)
		s.Wave.FireAll(4)
		s.Drift.FireAll(5)
		for _ = 1, 4 do
			step(mock)
		end
		s.Note.Fire(player, 6)
		for _ = 1, 4 do
			step(mock)
		end
		-- ProfileDetail keeps this broadcast off the lean path because that seal has no
		-- label.
		s.Wave.FireAll(7)
		for _ = 1, 4 do
			step(mock)
		end
		for _ = 1, SLABS do
			s.Slab.FireAll(buffer.create(SLAB))
		end
		for _ = 1, 20 do
			step(mock)
		end
		TestHost.Raw.Profile.Enable(false)
		restore()
		local labels = TestHost.Raw.Profile.Labels()
		for name, depths in inside do
			expect({ name, #depths > 0, depths, labels[`Signet:{name}`] }).toEqual({
				name,
				true,
				table.create(#depths, 2),
				#depths,
			})
		end
	end)

	itLune("a listener that throws, on the list or the direct path, leaves no label open, in every mode", function()
		for _, mode in MODES do
			local studio, detail, open = mode[1], mode[2], mode[3]
			local mock, _, player, s, c = pair(false, studio, detail)
			local depths = {}
			c.Note.On(function(v)
				if v == 1 then
					error("thrown", 0)
				end
				depths[`Note, first listener {v}`] = depth()
			end)
			c.Note.On(function(v)
				depths[`Note, second listener {v}`] = depth()
			end)
			c.Bell.On(function(v)
				if v == 1 then
					error("thrown", 0)
				end
				depths[`Bell {v}`] = depth()
			end)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			for v = 1, 2 do
				s.Note.Fire(player, v)
			end
			for v = 1, 2 do
				s.Bell.Fire(player, v)
			end
			stepThrough(mock, 20)
			TestHost.Raw.Profile.Enable(false)
			expect({ studio, detail, depths }).toEqual({
				studio,
				detail,
				{
					["Note, first listener 2"] = open,
					["Note, second listener 1"] = open,
					["Note, second listener 2"] = open,
					["Bell 2"] = open,
				},
			})
			expect(TestHost.Raw.Profile.Ends()).toBe(total(TestHost.Raw.Profile.Labels()))
		end
	end)

	itLune("a listener that yields closes its label at the yield, and its later return or throw closes none", function()
		for _, mode in MODES do
			local studio, detail, open = mode[1], mode[2], mode[3]
			local mock, _, player, s, c = pair(false, studio, detail)
			local depths, parked = {}, {}
			c.Note.On(function(v)
				if v == 1 then
					parked.Note = coroutine.running()
					coroutine.yield()
					depths["Note, first listener resumed"] = depth()
					return
				end
				depths[`Note, first listener {v}`] = depth()
			end)
			c.Note.On(function(v)
				depths[`Note, second listener {v}`] = depth()
			end)
			c.Bell.On(function(v)
				if v == 1 then
					parked.Bell = coroutine.running()
					coroutine.yield()
					error("thrown after its resume", 0)
				end
				depths[`Bell {v}`] = depth()
			end)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			for v = 1, 2 do
				s.Note.Fire(player, v)
			end
			for v = 1, 2 do
				s.Bell.Fire(player, v)
			end
			stepThrough(mock, 20)
			local ends = TestHost.Raw.Profile.Ends()
			-- Resume both outside receive so one returns and the other throws.
			coroutine.resume(parked.Note)
			local resumed = coroutine.resume(parked.Bell)
			TestHost.Raw.Profile.Enable(false)
			expect({ studio, detail, depths, resumed, TestHost.Raw.Profile.Ends() - ends }).toEqual({
				studio,
				detail,
				{
					["Note, first listener 2"] = open,
					["Note, second listener 1"] = open,
					["Note, second listener 2"] = open,
					["Note, first listener resumed"] = 0,
					["Bell 2"] = open,
				},
				false,
				0,
			})
			expect(TestHost.Raw.Profile.Ends()).toBe(total(TestHost.Raw.Profile.Labels()))
		end
	end)

	itLune(
		"in Studio with ProfileDetail: a listener resumed inside a later run's listener leaves that label open",
		function()
			local mock, _, player, s, c = pair(false, true, true)
			local seen, parked = {}, nil
			c.Note.On(function()
				parked = coroutine.running()
				coroutine.yield()
				seen.Note = depth()
			end)
			c.Bell.On(function()
				local ends = TestHost.Raw.Profile.Ends()
				seen.Before = depth()
				coroutine.resume(parked)
				seen.After = depth()
				seen.Ends = TestHost.Raw.Profile.Ends() - ends
			end)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			s.Note.Fire(player, 1)
			for _ = 1, 20 do
				step(mock)
			end
			s.Bell.Fire(player, 2)
			for _ = 1, 20 do
				step(mock)
			end
			TestHost.Raw.Profile.Enable(false)
			local labels = TestHost.Raw.Profile.Labels()
			-- Note closes its label at the yield. Its return must leave Signet:recv and
			-- Bell open, with no extra ends.
			expect(seen).toEqual({ Note = 2, Before = 2, After = 2, Ends = 0 })
			expect({ labels[on("Note")[1]], labels[on("Bell")[1]] }).toEqual({ 1, 1 })
			expect(TestHost.Raw.Profile.Ends()).toBe(total(labels))
		end
	)

	itLune(
		"a listener that throws or yields in a runner parked by an earlier frame closes its label, in every mode",
		function()
			for _, mode in MODES do
				local studio, detail, open = mode[1], mode[2], mode[3]
				local mock, _, player, s, c = pair(false, studio, detail)
				local depths = {}
				local function stop(v)
					if v == 1 then
						error("thrown", 0)
					elseif v == 3 then
						coroutine.yield()
					end
				end
				c.Note.On(stop)
				c.Note.On(function(v)
					depths[`Note {v}`] = depth()
				end)
				c.Bell.On(function(v)
					stop(v)
					depths[`Bell {v}`] = depth()
				end)
				TestHost.Raw.Profile.Clear()
				TestHost.Raw.Profile.Enable(true)
				-- Start each run with the listener that throws or yields so the frame
				-- runner must recover.
				for _, frame in
					{
						{ "Note", 0, "Bell", 0 },
						{ "Note", 1 },
						{ "Bell", 1, "Bell", 2 },
						{ "Note", 3 },
						{ "Bell", 3, "Bell", 4 },
					}
				do
					for i = 1, #frame, 2 do
						s[frame[i]].Fire(player, frame[i + 1])
					end
					stepThrough(mock, 10)
				end
				TestHost.Raw.Profile.Enable(false)
				expect({ studio, detail, depths }).toEqual({
					studio,
					detail,
					{
						["Note 0"] = open,
						["Note 1"] = open,
						["Note 3"] = open,
						["Bell 0"] = open,
						["Bell 2"] = open,
						["Bell 4"] = open,
					},
				})
				expect(TestHost.Raw.Profile.Ends()).toBe(total(TestHost.Raw.Profile.Labels()))
			end
		end
	)

	itLune(
		"a Once listener runs in its definition's label as an On listener does, on the list and the direct path",
		function()
			for _, mode in MODES do
				local studio, detail, open = mode[1], mode[2], mode[3]
				local mock, _, player, s, c = pair(false, studio, detail)
				local depths = {}
				c.Note.On(function(v)
					depths[`Note, On {v}`] = depth()
				end)
				c.Note.Once(function(v)
					depths[`Note, Once {v}`] = depth()
				end)
				c.Bell.Once(function(v)
					depths[`Bell, Once {v}`] = depth()
				end)
				TestHost.Raw.Profile.Clear()
				TestHost.Raw.Profile.Enable(true)
				-- Note starts with two listeners and has one left for event 2. Bell has
				-- one throughout and takes the direct path.
				s.Note.Fire(player, 1)
				s.Bell.Fire(player, 1)
				s.Note.Fire(player, 2)
				for _ = 1, 20 do
					step(mock)
				end
				TestHost.Raw.Profile.Enable(false)
				local labels = TestHost.Raw.Profile.Labels()
				expect({ studio, detail, depths, labels[on("Note")[1]], labels[on("Bell")[1]] }).toEqual({
					studio,
					detail,
					{ ["Note, On 1"] = open, ["Note, Once 1"] = open, ["Bell, Once 1"] = open, ["Note, On 2"] = open },
					if open == 2 then 3 else nil,
					if open == 2 then 1 else nil,
				})
				expect(TestHost.Raw.Profile.Ends()).toBe(total(labels))
			end
		end
	)

	itLune("in Studio with ProfileDetail: a run that throws or yields with no label of its own closes none", function()
		local setups = {
			["a request handler that throws"] = function(c)
				c.Ask.Handle(function()
					error("thrown", 0)
				end)
			end,
			["a request handler that yields"] = function(c)
				c.Ask.Handle(function()
					coroutine.yield()
					return 0
				end)
			end,
			["a Use hook that throws"] = function(_, client)
				Use.Add(client, {
					Name = "Throws",
					Inbound = function(context)
						if context.Event == "ProfileLabels.Bell" then
							error("thrown", 0)
						end
						return true
					end,
				})
			end,
			["a Use hook that yields"] = function(_, client)
				Use.Add(client, {
					Name = "Yields",
					Inbound = function(context)
						if context.Event == "ProfileLabels.Bell" then
							coroutine.yield()
						end
						return true
					end,
				})
			end,
			["an error that kills the runner outside a listener"] = function(_, client)
				Use.Add(client, {
					Name = "Passes",
					Inbound = function()
						return true
					end,
				})
				patch(Use, "Inbound", function(real)
					return function(rt, ms, ...)
						if ms.FullName == "ProfileLabels.Bell" then
							error("thrown", 0)
						end
						return real(rt, ms, ...)
					end
				end)
			end,
		}
		for name, setup in setups do
			local mock, _, player, s, c, client = pair(false, true, true)
			local seen = {}
			c.Note.On(function()
				seen.Note = depth()
			end)
			setup(c, client)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			MockNet.Spawn(mock, function()
				s.Ask.Try(player, 1)
			end)
			s.Bell.Fire(player, 2)
			s.Note.Fire(player, 3)
			stepThrough(mock, 20)
			TestHost.Raw.Profile.Enable(false)
			restore()
			expect({ name, seen.Note, TestHost.Raw.Profile.Ends() - total(TestHost.Raw.Profile.Labels()) }).toEqual({
				name,
				2,
				0,
			})
		end
	end)

	itLune("a Heartbeat that throws closes its Signet:flush in Studio, and calls no label outside", function()
		for _, studio in { true, false } do
			local mock, server, _, _, _, client = pair(studio, studio, false)
			busy(server, client)
			local thrown = 0
			patch(Flush, "Heartbeat", function(real)
				return function(rt, dt)
					if thrown < 2 then
						thrown += 1
						error("thrown", 0)
					end
					real(rt, dt)
					busy(server, client)
				end
			end)
			TestHost.Raw.Profile.Clear()
			TestHost.Raw.Profile.Enable(true)
			for _ = 1, 4 do
				MockNet.Step(mock)
			end
			TestHost.Raw.Profile.Enable(false)
			restore()
			expect({ studio, thrown, TestHost.Raw.Profile.Labels()["Signet:flush"], TestHost.Raw.Profile.Ends() }).toEqual({
				studio,
				2,
				if studio then 8 else nil,
				if studio then 8 else 0,
			})
		end
	end)

	itLune(
		"a manual flush is one Signet:flush in Studio, ProfileDetail or not, with its seals inside, none outside, closed if it throws",
		function()
			-- Each pair selects IsStudio and ProfileDetail on the server.
			for _, mode in { { true, true }, { true, false }, { false, true } } do
				local studio, detail = mode[1], mode[2]
				local _, server, player, s = pair(studio, false, detail)
				local depths = {}
				patch(Frame, "Seal", function(real)
					return function(crypto, tx, profile, dgram, ...)
						if crypto == server.Crypto and not dgram then
							table.insert(depths, depth())
						end
						return real(crypto, tx, profile, dgram, ...)
					end
				end)
				TestHost.Raw.Profile.Clear()
				TestHost.Raw.Profile.Enable(true)
				s.Note.Fire(player, 1)
				Runtime.Flush(server)
				local flushed = { TestHost.Raw.Profile.Labels()["Signet:flush"], depths }
				patch(FlushServer, "SendSteps", function()
					return function()
						error("thrown", 0)
					end
				end)
				s.Note.Fire(player, 2)
				Runtime.Flush(server)
				TestHost.Raw.Profile.Enable(false)
				restore()
				local labels = TestHost.Raw.Profile.Labels()
				expect({ studio, detail, flushed, labels["Signet:flush"], TestHost.Raw.Profile.Ends() - total(labels) }).toEqual({
					studio,
					detail,
					-- ProfileDetail adds the seal's own label.
					if studio then { 1, { if detail then 2 else 1 } } else { nil, { 0 } },
					if studio then 2 else nil,
					0,
				})
			end
		end
	)
end)
