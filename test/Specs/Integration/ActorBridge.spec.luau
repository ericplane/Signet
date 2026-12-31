--!nonstrict
-- Each Actor queues sends in its own VM. The bridge takes each batch to the
-- main VM for delivery.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach, JestGlobals.beforeEach
local itLune = if TestHost.IsLune then it else it.skip
local Net = Harness.Net
local Signet = ReplicatedStorage.Packages.Signet
local Outbox = require(Signet.Features.ActorOutbox)
local Intake = require(Signet.Features.ActorIntake)
local Stream = require(Signet.Sched.Stream)
local Fanout = require(Signet.Sched.Fanout)
local Writer = require(Signet.Codec.Writer)
local Refs = require(Signet.Codec.Refs)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)
local t = Net.T

local Bundle = Net.Define("IntegrationActors", {
	Hit = Net.ToClient(t.U16),
	Tag = Net.ToClient({ who = t.Instance.Player, n = t.U8 }),
	Pos = Net.ToClient({ id = t.U8, x = t.F32 }, { Delivery = "Latest", LatestKey = "id" }),
	Spot = Net.ToClient({ id = t.F32, x = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Flag = Net.ToClient({ on = t.Bool, n = t.U8 }, { Delivery = "Latest", LatestKey = "on" }),
	Level = Net.ToClient(t.U8, { Delivery = "Latest" }),
	Loose = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Race = Net.ToClient(t.U16, { Delivery = "Unordered" }),
	Wide = Net.ToClient(t.String(600), { Broadcast = "Always" }),
	Held = Net.ToClient(t.Handle(t.Instance.BasePart)),
	Blob = Net.ToClient(t.Buffer(2 * 1024 * 1024)),
	Any = Net.ToClient(t.Unknown()),
	Parts = Net.ToClient(t.Array(t.U16, 4000), { Delivery = "Unreliable", Chunk = true }),
	Up = Net.ToServer(t.U16, { RateLimit = { PerSecond = 5, Burst = 5 } }),
	UpRace = Net.ToServer(t.U16, { Delivery = "Unordered" }),
	UpPos = Net.ToServer({ id = t.U8, x = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Mine = Net.ToServer(t.Ref(t.Instance.BasePart, { Owner = "Self" })),
	Ask = Net.Call(t.U8, t.U8),
	Score = Net.Value(t.U16),
})
local Private = Net.Define("IntegrationActorsGranted", { Word = Net.ToClient(t.U16) }, { Audience = "Granted" })

local track = Harness.Tracker()
local schedule, retry = Outbox.Schedule, Outbox.Retry
local scheduled, retried = 0, 0

beforeEach(function()
	scheduled, retried = 0, 0
	-- The test calls Outbox.Flush by hand. Passing true simulates the retry timer.
	Outbox.Schedule = function()
		scheduled += 1
	end
	Outbox.Retry = function()
		retried += 1
	end
end)

afterEach(function()
	Outbox.Schedule, Outbox.Retry = schedule, retry
	track.Cleanup()
end)

local function member(rt, fullName: string)
	for _, ds in rt.DefineList do
		for _, ms in ds.Members do
			if ms.FullName == fullName then
				return ms
			end
		end
	end
	error("no member " .. fullName)
end

-- The bridge copies buffers and tables between VMs. Players keep their Instance
-- identity.
local function fakeBridge(rt)
	local sent = {}
	local function crossed(list)
		local out = table.clone(list)
		for i, value in out do
			if type(value) == "table" and not rt.Host.IsPlayer(value) then
				out[i] = table.clone(value)
			end
		end
		return out
	end
	rt.Host.OwnerStamp = function()
		return `sim|{rt.Clock.Cpu()}`
	end
	rt.Host.ActorBridgeSend = function(_owner, version, b, slots, targets, refs)
		local copy = buffer.create(buffer.len(b))
		buffer.copy(copy, 0, b)
		table.insert(sent, { version, copy, table.clone(slots), crossed(targets), table.clone(refs) })
		return true
	end
	return sent
end

local function accept(rt, m)
	Intake.Accept(rt, m[1], m[2], m[3], m[4], m[5])
end

local function deliver(rt, sent)
	for _, m in sent do
		accept(rt, m)
	end
	table.clear(sent)
end

local function collect(face)
	local got = {}
	face.On(function(...)
		local values = { ... }
		for i, value in values do
			if type(value) == "buffer" then
				values[i] = buffer.tostring(value)
			end
		end
		table.insert(got, values)
	end)
	return got
end

local function firsts(got)
	local values = {}
	for i, entry in got do
		values[i] = entry[1]
	end
	return values
end

local function ready(sim)
	for _, player in sim.Players do
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, player)
		end, 300, "ready")
	end
	sim.Step(2)
end

local function hex(frame: buffer): string
	return (string.gsub(buffer.tostring(frame), ".", function(c)
		return string.format("%02x", string.byte(c))
	end))
end

local function has(text: any, part: string): boolean
	return type(text) == "string" and string.find(text, part, 1, true) ~= nil
end

local RANDOM = 10 -- random send lists per mode
local VERBS = { "Fire", "FireAll", "FireAllEach", "FireList", "FireExcept", "FireGroup" }

-- Mode Off lets us compare Actor sends with main VM sends byte for byte.
-- Handshake timing can change the Integrity keys, so in that mode we compare
-- frame counts per lane.
local function twin(bundle, options, paths: { string }, sends, frames: number?)
	local out = {}
	for _, bridged in { false, true } do
		local sim = track.Loopback(bundle, options)
		ready(sim)
		local rt = Harness.Server(sim)
		local result = { Frames = {}, Got = {}, Counts = {}, Slots = {} }
		local captured = {}
		for i, player in sim.Players do
			for _, path in paths do
				local face = sim.As(player)
				for name in string.gmatch(path, "[^.]+") do
					face = face[name]
				end
				result.Got[`{i} {path}`] = collect(face)
			end
			for _, lane in { "R", "B", "U", "V" } do
				captured[`{i} {lane}`] = Harness.CaptureS2C(sim, player, lane)
			end
		end
		local sent = fakeBridge(rt)
		local send = {}
		for _, verb in VERBS do
			send[verb] = function(name: string, ...)
				local ms = member(rt, name)
				if bridged then
					local err = Outbox[verb](rt, ms, ...)
					if err ~= nil then
						error(err, 0)
					end
				else
					local face = sim.Server
					for part in string.gmatch(ms.Record.Path, "[^.]+") do
						face = face[part]
					end
					face[verb](...)
				end
			end
		end
		-- An Actor hands its batch to the main VM at the end of the resumption cycle,
		-- before the next game step.
		function send.Sync()
			if bridged then
				Outbox.Flush(rt)
				deliver(rt, sent)
			end
		end
		sends(send, sim)
		send.Sync()
		for i, player in sim.Players do
			for _, slot in rt.Sessions[player].Latest do
				local key = `{i} {slot.Member.FullName}`
				result.Slots[key] = (result.Slots[key] or 0) + 1
			end
		end
		sim.Step(frames or 4)
		local exact = options.Mode == "Off"
		for key, list in captured do
			local texts = {}
			for _, frame in list do
				table.insert(texts, hex(frame))
			end
			result.Frames[key] = if exact then texts else #texts
		end
		for _, ds in rt.DefineList do
			for _, ms in ds.Members do
				local dropped = {}
				for reason, count in ms.Stats._ByReason or {} do
					dropped[reason] = if count ~= 0 then count else nil
				end
				result.Counts[ms.FullName] = { ms.Stats.Sent, if exact then ms.Stats.BytesOut else nil, dropped }
			end
		end
		expect(#sim.Violations(sim.Players[1])).toBe(0)
		table.insert(out, result)
	end
	return out[1], out[2]
end

-- Indexing a server face builds the faces in both simulations before the first send.
local function faces(sim, bundlePaths: { string })
	for _, path in bundlePaths do
		local face = sim.Server
		for name in string.gmatch(path, "[^.]+") do
			face = face[name]
		end
	end
end

for _, mode in Harness.Modes do
	describe(`Actor bridge in Mode {mode}: the main VM sends what its own verb would`, function()
		it("for every verb of a reliable event, in fire order", function()
			local direct, bridged = twin(Bundle, { Mode = mode, Players = 3 }, { "Hit", "Tag" }, function(send, sim)
				faces(sim, { "Hit", "Tag" })
				local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
				local team = sim.ServerNet.Group("IntegrationActorsTeam")
				team:Add(bob)
				team:Add(carol)
				for i = 1, 12 do
					send.Fire("IntegrationActors.Hit", sim.Players[i % 3 + 1], i)
				end
				send.FireAll("IntegrationActors.Hit", 100)
				send.FireList("IntegrationActors.Hit", { alice, carol, alice }, 200)
				send.FireExcept("IntegrationActors.Hit", alice, 300)
				send.FireExcept("IntegrationActors.Hit", { bob, carol }, 400)
				send.FireGroup("IntegrationActors.Hit", team, 500)
				send.FireAllEach("IntegrationActors.Hit", { 601, 602, 603 })
				-- FireList reads indices through the length of the list. That skips
				-- named fields and lets a proxy stand in for a list.
				local named: any = { 611 }
				named.extra = 612
				send.FireAllEach("IntegrationActors.Hit", named)
				send.FireAllEach(
					"IntegrationActors.Hit",
					setmetatable({}, {
						__len = function()
							return 2
						end,
						__index = function(_, i)
							return 620 + i
						end,
					})
				)
				-- Neither nil nor a non-player receives a record. Both must leave later
				-- records intact.
				send.Fire("IntegrationActors.Hit", nil, 650)
				send.Fire("IntegrationActors.Hit", "nobody", 651)
				send.FireList("IntegrationActors.Hit", { "nobody", bob, 0 }, 660)
				send.FireExcept("IntegrationActors.Hit", "nobody", 670)
				send.Fire("IntegrationActors.Tag", bob, { who = alice, n = 7 })
				send.FireAll("IntegrationActors.Tag", { who = carol, n = 8 })
				send.Fire("IntegrationActors.Hit", alice, 700)
			end)
			expect(bridged.Got).toEqual(direct.Got)
			expect(bridged.Counts).toEqual(direct.Counts)
			expect(bridged.Frames).toEqual(direct.Frames)
			expect(#direct.Got["1 Hit"]).toBe(15)
			expect(firsts(direct.Got["2 Hit"])).toEqual({
				1,
				4,
				7,
				10,
				100,
				300,
				500,
				601,
				602,
				603,
				611,
				621,
				622,
				660,
				670,
			})
			expect(direct.Got["2 Tag"][1][1].n).toBe(7)
		end)

		it("on the broadcast lane, in datagrams, in Latest slots, as an Unordered pair and over many frames", function()
			local direct, bridged = twin(
				Bundle,
				{ Mode = mode, Players = 2 },
				{ "Wide", "Pos", "Spot", "Flag", "Level", "Loose", "Race", "Any", "Blob" },
				function(send, sim)
					faces(sim, { "Wide", "Pos", "Spot", "Flag", "Level", "Loose", "Race", "Any", "Blob" })
					local alice, bob = sim.Players[1], sim.Players[2]
					send.FireAll("IntegrationActors.Wide", string.rep("w", 500))
					send.Fire("IntegrationActors.Wide", bob, string.rep("b", 40))
					for i = 1, 4 do
						send.Fire("IntegrationActors.Pos", alice, { id = 1, x = i })
						send.FireAll("IntegrationActors.Pos", { id = 2, x = 10 * i })
						send.FireList("IntegrationActors.Pos", { bob }, { id = 3 + i % 2, x = 100 * i })
					end
					-- Both keys round to the same f32 on the wire. Separate slots prove
					-- that Latest uses the keys the sender supplies.
					send.Fire("IntegrationActors.Spot", alice, { id = 16777216, x = 1 })
					send.Fire("IntegrationActors.Spot", alice, { id = 16777217, x = 2 })
					-- False is a distinct key. A Latest event without a key shares one
					-- slot across all sends.
					send.FireAll("IntegrationActors.Flag", { on = false, n = 1 })
					send.FireAll("IntegrationActors.Flag", { on = true, n = 2 })
					send.FireAll("IntegrationActors.Flag", { on = false, n = 3 })
					send.Fire("IntegrationActors.Level", alice, 4)
					send.Fire("IntegrationActors.Level", alice, 5)
					send.Fire("IntegrationActors.Loose", alice, 5)
					send.FireAll("IntegrationActors.Loose", 6)
					send.Fire("IntegrationActors.Race", alice, 7)
					send.FireAll("IntegrationActors.Race", 8)
					send.FireExcept("IntegrationActors.Race", alice, 9)
					send.Fire("IntegrationActors.Any", bob, { list = { 1, 2, 3 }, name = "generic" })
					send.Fire("IntegrationActors.Blob", bob, Harness.Filled(70000))
				end,
				120
			)
			expect(bridged.Got).toEqual(direct.Got)
			expect(bridged.Counts).toEqual(direct.Counts)
			expect(bridged.Frames).toEqual(direct.Frames)
			expect(bridged.Slots).toEqual(direct.Slots)
			for _, lane in { "1 B", "1 U", "1 V" } do
				local sent = direct.Frames[lane]
				expect((if type(sent) == "table" then #sent else sent) > 0).toBe(true)
			end
			expect(#direct.Got["1 Race"]).toBe(2)
			expect(#direct.Got["2 Race"]).toBe(2)
			expect(#direct.Got["2 Pos"]).toBe(3)
			expect(direct.Slots["1 IntegrationActors.Spot"]).toBe(2)
			expect({ #direct.Got["1 Flag"], #direct.Got["1 Level"] }).toEqual({ 2, 1 })
			expect(#direct.Got["2 Blob"][1][1]).toBe(70000)
		end)

		it("whatever is sent, to whomever, and whenever a player leaves (random sends)", function()
			local PATHS = { "Hit", "Tag", "Pos", "Flag", "Level", "Loose", "Race", "Wide", "Any" }
			for seed = 1, RANDOM do
				local direct, bridged = twin(
					Bundle,
					{ Mode = mode, Players = 3, Seed = seed },
					PATHS,
					function(send, sim)
						faces(sim, PATHS)
						local rng = Random.new(seed)
						local function roll(n: number): number
							return rng:NextInteger(1, n)
						end
						local everyone = table.clone(sim.Players)
						local team = sim.ServerNet.Group(`IntegrationActorsRandom{seed}`)
						team:Add(everyone[roll(3)])
						local make = {
							Hit = roll,
							Tag = function()
								return { who = everyone[roll(3)], n = roll(255) }
							end,
							Pos = function()
								return { id = roll(3), x = roll(100) }
							end,
							Flag = function()
								return { on = roll(2) == 1, n = roll(255) }
							end,
							Level = function()
								return roll(255)
							end,
							Loose = roll,
							Race = roll,
							Wide = function()
								return string.rep("w", roll(600))
							end,
							Any = function()
								return { list = { roll(9), "x" }, name = if roll(2) == 1 then "n" else nil }
							end,
						}
						for _ = 1, 10 + roll(40) do
							local name = PATHS[roll(#PATHS)]
							local path, value = `IntegrationActors.{name}`, make[name](60000)
							local verb = VERBS[roll(#VERBS)]
							local some = {}
							for i = 1, roll(4) - 1 do
								-- The list may repeat a player or include one who left.
								some[i] = everyone[roll(3)]
							end
							if verb == "Fire" then
								send.Fire(path, everyone[roll(3)], value)
							elseif verb == "FireAll" then
								send.FireAll(path, value)
							elseif verb == "FireAllEach" then
								send.FireAllEach(path, { value, make[name](60000), make[name](60000) })
							elseif verb == "FireGroup" then
								send.FireGroup(path, team, value)
							else
								send[verb](path, if verb == "FireExcept" and #some == 1 then some[1] else some, value)
							end
							local after = roll(12)
							if after == 1 then
								send.Sync()
								sim.Step(roll(3))
							elseif after == 2 then
								send.Sync()
								team:Add(everyone[2])
							elseif after == 3 and #sim.Players == 3 then
								send.Sync()
								sim.RemovePlayer(everyone[3])
							end
						end
					end,
					30
				)
				expect({ seed, bridged.Got }).toEqual({ seed, direct.Got })
				expect({ seed, bridged.Counts }).toEqual({ seed, direct.Counts })
				expect({ seed, bridged.Frames }).toEqual({ seed, direct.Frames })
			end
		end)

		it("to the players a Granted define is granted to, and to nobody before the handshake allows", function()
			local direct, bridged = twin(Private, { Mode = mode, Players = 3 }, { "Word" }, function(send, sim)
				faces(sim, { "Word" })
				sim.ServerNet.Server.Grant(sim.Players[1], "IntegrationActorsGranted")
				sim.ServerNet.Server.Grant(sim.Players[3], "IntegrationActorsGranted")
				sim.Step(3)
				send.FireAll("IntegrationActorsGranted.Word", 1)
				send.Fire("IntegrationActorsGranted.Word", sim.Players[2], 2)
				send.FireList("IntegrationActorsGranted.Word", sim.Players, 3)
				send.Sync()
				sim.ServerNet.Server.Revoke(sim.Players[3], "IntegrationActorsGranted")
				sim.Step(3)
				send.Fire("IntegrationActorsGranted.Word", sim.Players[3], 4)
				send.FireAll("IntegrationActorsGranted.Word", 5)
			end)
			expect(bridged.Got).toEqual(direct.Got)
			expect(bridged.Counts).toEqual(direct.Counts)
			expect(bridged.Frames).toEqual(direct.Frames)
			expect(#direct.Got["1 Word"]).toBe(3)
			expect(#direct.Got["2 Word"]).toBe(0)
			expect(#direct.Got["3 Word"]).toBe(0)
			-- Three sends fail outright and revocation withdraws two queued copies.
			expect(direct.Counts["IntegrationActorsGranted.Word"][3].NotGranted).toBe(5)
		end)

		it("from a client, through its own rate mirror and seal", function()
			local out = {}
			for _, bridged in { false, true } do
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				ready(sim)
				local crt = Harness.Client(sim, alice)
				local ups, races, spots = collect(sim.Server.Up), collect(sim.Server.UpRace), collect(sim.Server.UpPos)
				local mines = collect(sim.Server.Mine)
				local frames = { R = Harness.CaptureC2S(sim, alice, "R"), U = Harness.CaptureC2S(sim, alice, "U") }
				local sent = fakeBridge(crt)
				local up, race = member(crt, "IntegrationActors.Up"), member(crt, "IntegrationActors.UpRace")
				local pos, mine = member(crt, "IntegrationActors.UpPos"), member(crt, "IntegrationActors.Mine")
				local _up, _race, _pos = sim.As(alice).Up, sim.As(alice).UpRace, sim.As(alice).UpPos
				local _mine = sim.As(alice).Mine
				local part = Instance.new("Part")
				part.Parent = workspace
				FakePlayer.Own(alice, part)
				-- The mirror has five tokens, so it drops the last three sends.
				for i = 1, 8 do
					if bridged then
						expect(Outbox.Fire(crt, up, nil, i)).toBeNil()
						expect(Outbox.Fire(crt, race, nil, 10 * i)).toBeNil()
						expect(Outbox.Fire(crt, pos, nil, { id = i % 2, x = i })).toBeNil()
					else
						sim.As(alice).Up.Fire(i)
						sim.As(alice).UpRace.Fire(10 * i)
						sim.As(alice).UpPos.Fire({ id = i % 2, x = i })
					end
				end
				-- Only the owner may send this ref. The server checks ownership for
				-- sends from either VM.
				if bridged then
					expect(Outbox.Fire(crt, mine, nil, part)).toBeNil()
				else
					sim.As(alice).Mine.Fire(part)
				end
				-- The hook joins after the sends. Even the batch still waiting in the
				-- Actor must bypass it.
				local shown = 0
				sim.ClientNet(alice).Use({
					Name = "IntegrationActorsLate",
					Outbound = function()
						shown += 1
						return false
					end,
				})
				local held = Stream.Depth()
				if bridged then
					Outbox.Flush(crt)
					deliver(crt, sent)
				end
				expect(Stream.Depth()).toBe(held)
				sim.Step(4)
				local texts = {}
				for lane, list in frames do
					for _, frame in list do
						table.insert(texts, `{lane} {hex(frame)}`)
					end
				end
				table.insert(out, {
					Ups = ups,
					Races = races,
					Spots = spots,
					Mines = #mines,
					Shown = shown,
					Frames = texts,
					Dropped = up.Stats._ByReason.RateLocal,
					Sent = { up.Stats.Sent, race.Stats.Sent, mine.Stats.Sent },
				})
				expect(mines[1][2]).toBe(part)
				expect(#sim.Violations(alice)).toBe(0)
				part:Destroy()
			end
			expect(out[2]).toEqual(out[1])
			expect(#out[1].Ups).toBe(5)
			expect(out[1].Dropped).toBe(3)
			expect(#out[1].Races).toBe(8)
			expect(#out[1].Spots).toBe(2)
			expect({ out[1].Mines, out[1].Shown }).toEqual({ 1, 0 })
		end)
	end)
end

describe("Actor bridge: the outbox", function()
	local function setup(options)
		local sim = track.Loopback(Bundle, options or { Mode = "Integrity" })
		local alice = sim.Players[1]
		ready(sim)
		local rt = Harness.Server(sim)
		return sim, rt, alice, fakeBridge(rt)
	end

	it("sends nothing before its flush, one message a flush, and keeps fire order across batches", function()
		local sim, rt, alice, sent = setup({ Mode = "Integrity", Players = 2 })
		local bob = sim.Players[2]
		local hits, tags = collect(sim.As(alice).Hit), collect(sim.As(alice).Tag)
		local hit, tag = member(rt, "IntegrationActors.Hit"), member(rt, "IntegrationActors.Tag")
		local rel = Harness.Session(sim, alice).Rel
		local before = rel.Count
		for i = 1, 40 do
			if i % 3 == 0 then
				expect(Outbox.FireAll(rt, hit, i)).toBeNil()
			elseif i % 3 == 1 then
				expect(Outbox.Fire(rt, hit, alice, i)).toBeNil()
			else
				expect(Outbox.FireList(rt, hit, { alice }, i)).toBeNil()
			end
			if i % 10 == 0 then
				expect(Outbox.Fire(rt, tag, alice, { who = if i <= 20 then alice else bob, n = i })).toBeNil()
			end
			if i == 20 then
				expect({ #sent, rel.Count, scheduled }).toEqual({ 0, before, 1 })
				Outbox.Flush(rt)
			end
		end
		Outbox.Flush(rt)
		Outbox.Flush(rt)
		expect({ #sent, scheduled }).toEqual({ 2, 2 })
		expect({ #sent[1][3], #sent[2][3] }).toEqual({ 8, 8 })
		deliver(rt, sent)
		sim.Step(3)
		local expected = {}
		for i = 1, 40 do
			expected[i] = i
		end
		expect(firsts(hits)).toEqual(expected)
		expect(#tags).toBe(4)
		for i, entry in tags do
			expect({ entry[1].who, entry[1].n }).toEqual({ if i <= 2 then alice else bob, 10 * i })
		end
	end)

	it(
		"refuses what the schema refuses with the send's own text, and counts a drop where the policy says so",
		function()
			local sim, rt, alice, sent = setup()
			local hit = member(rt, "IntegrationActors.Hit")
			local _ = sim.Server.Hit
			local ok, raised = pcall(sim.Server.Hit.Fire, alice, "nope")
			expect(ok).toBe(false)
			expect(Outbox.Fire(rt, hit, alice, "nope")).toBe(raised)
			expect(Outbox.FireAll(rt, hit, -1)).toBe((select(2, pcall(sim.Server.Hit.FireAll, -1))))
			local each = Outbox.FireAllEach(rt, hit, { 1, 2, "three" })
			expect(has(each, "IntegrationActors.Hit.FireAll")).toBe(true)
			expect(has(each, "(value 3 of FireAllEach's list)")).toBe(true)
			expect(has(Outbox.FireFilter(rt, hit), "a predicate cannot cross to the main VM")).toBe(true)
			local parts = Outbox.FireAll(rt, member(rt, "IntegrationActors.Parts"), { 1, 2 })
			expect(has(parts, "Chunk = true cannot be sent from an Actor")).toBe(true)
			Outbox.Flush(rt)
			expect(#sent).toBe(1)
			deliver(rt, sent)
			expect(hit.Stats.Sent).toBe(2)
		end
	)

	it("runs this VM's outbound hooks, and a veto sends nothing", function()
		local sim, rt, alice, sent = setup()
		local hit = member(rt, "IntegrationActors.Hit")
		local seen = {}
		sim.ServerNet.Use({
			Name = "IntegrationActorsOut",
			Outbound = function(context, value)
				table.insert(seen, { context.Event, context.Player, context.Bytes, value })
				return value ~= 13
			end,
		})
		expect(Outbox.Fire(rt, hit, alice, 12)).toBeNil()
		expect(Outbox.Fire(rt, hit, alice, 13)).toBeNil()
		expect(Outbox.FireAll(rt, hit, 14)).toBeNil()
		expect(Outbox.FireList(rt, hit, { alice }, 15)).toBeNil()
		expect(#seen).toBe(4)
		expect(seen[1]).toEqual({ "IntegrationActors.Hit", alice, 3, 12 })
		expect(seen[2]).toEqual({ "IntegrationActors.Hit", alice, 3, 13 })
		expect({ seen[3][2], seen[3][4], seen[4][2], seen[4][4] }).toEqual({ nil, 14, nil, 15 })
		expect(hit.Stats._ByReason.UseVeto).toBe(1)
		Outbox.Flush(rt)
		expect(#sent).toBe(1)
		expect(buffer.len(sent[1][2])).toBe(3 * 7)
	end)

	it("settles who a send goes to at its call: a list changed afterwards changes nothing", function()
		local sim, rt, alice, sent = setup({ Mode = "Integrity", Players = 3 })
		local bob, carol = sim.Players[2], sim.Players[3]
		local got = { collect(sim.As(alice).Hit), collect(sim.As(bob).Hit), collect(sim.As(carol).Hit) }
		local hit = member(rt, "IntegrationActors.Hit")
		local list, except = { alice, bob }, { alice }
		expect(Outbox.FireList(rt, hit, list, 1)).toBeNil()
		expect(Outbox.FireExcept(rt, hit, except, 2)).toBeNil()
		list[2], list[3] = carol, carol
		except[1], except[2] = bob, carol
		-- The Actor must skip and report invalid targets just as the main VM does.
		local logs = Harness.Logs()
		expect(Outbox.FireList(rt, hit, { "x", carol, 0 / 0, {} }, 3)).toBeNil()
		expect(Outbox.Fire(rt, hit, "nobody", 4)).toBeNil()
		expect(Outbox.FireExcept(rt, hit, { "x", bob }, 5)).toBeNil()
		logs.Stop()
		local said = logs.Find("SEND_INVALID")
		expect(#said).toBe(3)
		expect(said[1].Message).toContain("Hit.FireList: its list holds something that is not a Player (got string x)")
		expect(said[2].Message).toContain("Hit.Fire: the first argument is not a Player (got string nobody)")
		expect(said[3].Message).toContain("Hit.FireExcept: it was given something that is not a Player (got string x)")
		Outbox.Flush(rt)
		expect(sent[1][4]).toEqual({ { alice, bob }, { alice }, { carol }, false, { bob } })
		deliver(rt, sent)
		sim.Step(3)
		expect({ firsts(got[1]), firsts(got[2]), firsts(got[3]) }).toEqual({ { 1, 5 }, { 1, 2 }, { 2, 3, 5 } })
	end)

	it("reads a Latest key once, when the value is encoded, and only as a scalar", function()
		local sim, rt, alice, sent = setup()
		local pos = member(rt, "IntegrationActors.Pos")
		-- Count key reads so the last one can return a different value.
		local function counted(answer: (asked: number) -> any)
			local asked = 0
			local value = setmetatable({ x = 1 }, {
				__index = function(_, field)
					if field ~= "id" then
						return nil
					end
					asked += 1
					return answer(asked)
				end,
			})
			return value, function()
				return asked
			end
		end
		local plain, reads = counted(function()
			return 5
		end)
		expect(Outbox.Fire(rt, pos, alice, plain)).toBeNil()
		-- The outbox reads the key once more after encoding.
		local last = reads()
		local theirs = { 1 }
		local shifty = counted(function(asked)
			return if asked < last then 6 else theirs
		end)
		expect(Outbox.Fire(rt, pos, alice, shifty)).toBeNil()
		-- A hook in this VM can change the value after encoding. Both the key and the
		-- message must keep their original values.
		sim.ServerNet.Use({
			Name = "IntegrationActorsKey",
			Outbound = function(_context, value)
				value.id = theirs
				return true
			end,
		})
		expect(Outbox.Fire(rt, pos, alice, { id = 7, x = 1 })).toBeNil()
		theirs[1] = 2
		Outbox.Flush(rt)
		expect(sent[1][4]).toEqual({ alice, 5, alice, alice, 7 })
		local verbs = {}
		-- Each record holds the slot, verb, charge, length, 5 bytes of
		-- body and ref count.
		for i = 0, 2 do
			verbs[i + 1] = buffer.readu8(sent[1][2], i * 10 + 1)
		end
		expect(verbs).toEqual({ 0x81, 1, 0x81 })
	end)

	it("refuses a t.Handle value: its ref is no Instance, and nothing else crosses as itself", function()
		local _, rt, alice, sent = setup()
		local held, hit = member(rt, "IntegrationActors.Held"), member(rt, "IntegrationActors.Hit")
		local part = Instance.new("Part")
		-- This host has no InstanceHandle. Codec/Refs unwraps a received handle, so its
		-- wrapper can stand in for one.
		local handle = Refs.NewHandle({
			Get = function()
				return part
			end,
		}, "BasePart")
		local depth = Stream.Depth()
		expect(Outbox.Fire(rt, hit, alice, 1)).toBeNil()
		local refusal = Outbox.Fire(rt, held, alice, handle)
		expect(has(refusal, "IntegrationActors.Held.Fire: a t.Handle value cannot be sent from an Actor")).toBe(true)
		expect(Stream.Depth()).toBe(depth)
		Outbox.Flush(rt)
		expect({ #sent, #sent[1][5], buffer.len(sent[1][2]) }).toEqual({ 1, 0, 7 })
		part:Destroy()
	end)

	it("hands its batch to the bridge of the copy that owns the realm, and waits while none does", function()
		local _, rt, alice, sent = setup()
		local hit = member(rt, "IntegrationActors.Hit")
		local owners = {}
		local take, cpu = rt.Host.ActorBridgeSend, rt.Clock.Cpu
		rt.Host.ActorBridgeSend = function(owner, ...)
			table.insert(owners, owner)
			return take(owner, ...)
		end
		local stamp: string? = nil
		rt.Host.OwnerStamp = function(_realm, value)
			expect(value).toBeNil()
			return stamp
		end
		rt.Clock.Cpu = function()
			return 100
		end
		expect(Outbox.Fire(rt, hit, alice, 1)).toBeNil()
		Outbox.Flush(rt)
		-- The stamp is five seconds old, so the owner has expired.
		stamp = "first|95"
		Outbox.Flush(rt, true)
		expect({ #owners, retried }).toEqual({ 0, 2 })
		stamp = "second|95.001"
		Outbox.Flush(rt, true)
		rt.Clock.Cpu = cpu
		expect(owners).toEqual({ "second" })
		expect(#sent).toBe(1)
	end)

	it("holds its batch while no main VM takes it, in order, then gives up after 30 s and says so once", function()
		local sim, rt, alice = setup()
		local hits = collect(sim.As(alice).Hit)
		local hit = member(rt, "IntegrationActors.Hit")
		rt.Host.ActorBridgeSend = nil
		local logs = Harness.Logs()
		expect(Outbox.Fire(rt, hit, alice, 1)).toBeNil()
		Outbox.Flush(rt)
		-- The next attempt is due in 50 ms.
		expect(retried).toBe(1)
		Outbox.Flush(rt)
		expect(Outbox.Fire(rt, hit, alice, 2)).toBeNil()
		-- Only one retry chain may run. New sends must not schedule another flush.
		expect({ retried, scheduled }).toEqual({ 1, 1 })
		-- A false result means the main VM has no listener yet. A bridge error also
		-- leaves the batch undelivered, so both cases need the same wait.
		rt.Host.ActorBridgeSend = function()
			return false
		end
		Outbox.Flush(rt, true)
		rt.Host.ActorBridgeSend = function()
			error("bridge failed")
		end
		Outbox.Flush(rt, true)
		expect(retried).toBe(3)
		local sent = fakeBridge(rt)
		Outbox.Flush(rt, true)
		expect(#sent).toBe(1)
		deliver(rt, sent)
		sim.Step(3)
		expect(firsts(hits)).toEqual({ 1, 2 })
		expect(#logs.Find("ACTOR_BRIDGE_MISSING")).toBe(0)
		-- After 600 tries without a bridge the outbox drops the batch and logs once.
		-- The next send starts a fresh batch.
		rt.Host.ActorBridgeSend = nil
		for value = 3, 4 do
			expect(Outbox.Fire(rt, hit, alice, value)).toBeNil()
			Outbox.Flush(rt)
			for _ = 1, 599 do
				Outbox.Flush(rt, true)
			end
			expect(#logs.Find("ACTOR_BRIDGE_MISSING")).toBe(value - 3)
			Outbox.Flush(rt, true)
		end
		local missing = logs.Find("ACTOR_BRIDGE_MISSING")
		logs.Stop()
		expect(#missing).toBe(1)
		expect(has(missing[1].Message, "1 sends waited 30 s and were dropped")).toBe(true)
		sent = fakeBridge(rt)
		expect(Outbox.Fire(rt, hit, alice, 5)).toBeNil()
		Outbox.Flush(rt)
		deliver(rt, sent)
		sim.Step(3)
		expect(firsts(hits)).toEqual({ 1, 2, 5 })
	end)

	it("gives a main VM its 30 s whatever the Actor sends meanwhile", function()
		local _, rt = setup()
		local hit = member(rt, "IntegrationActors.Hit")
		-- A shared clock lets the test run task.defer and task.delay in order.
		local tasks, clock = {}, 0
		Outbox.Schedule = function(fn, r)
			table.insert(tasks, { At = clock, Run = fn, Runtime = r })
		end
		Outbox.Retry = function(seconds, fn, r, timer)
			table.insert(tasks, { At = clock + seconds, Run = fn, Runtime = r, Timer = timer })
		end
		rt.Host.ActorBridgeSend = function()
			return false
		end
		local logs = Harness.Logs()
		-- A full batch tries to leave before the first scheduled flush.
		for _ = 1, 4096 do
			Outbox.FireAll(rt, hit, 1)
		end
		local gaveUp: number? = nil
		-- One deferred flush and 601 timed flushes fit well within 2000 steps. The
		-- limit stops a broken retry loop.
		for _ = 1, 2000 do
			if #tasks == 0 then
				break
			end
			local first = 1
			for i, entry in tasks do
				if entry.At < tasks[first].At then
					first = i
				end
			end
			local entry = table.remove(tasks, first)
			clock = entry.At
			entry.Run(entry.Runtime, entry.Timer)
			if #logs.Find("ACTOR_BRIDGE_MISSING") ~= 0 then
				gaveUp = gaveUp or clock
			else
				Outbox.FireAll(rt, hit, 2)
			end
		end
		logs.Stop()
		expect(#tasks).toBe(0)
		expect(gaveUp).never.toBeNil()
		expect(math.abs((gaveUp :: number) - 30) < 1e-6).toBe(true)
	end)

	it("sends again after the script whose send scheduled the flush was destroyed", function()
		local sim, rt, alice, sent = setup()
		local hit = member(rt, "IntegrationActors.Hit")
		local real, now = rt.Clock, 100
		rt.Clock = setmetatable({
			Cpu = function()
				return now
			end,
		}, { __index = real })
		-- The test drops the scheduled flush to simulate the engine discarding it.
		Outbox.Fire(rt, hit, alice, 1)
		expect(scheduled).toBe(1)
		now += 0.5
		Outbox.Fire(rt, hit, alice, 2)
		expect(scheduled).toBe(1)
		now += 1
		Outbox.Fire(rt, hit, alice, 3)
		expect(scheduled).toBe(2)
		-- The engine can also discard a scheduled retry.
		local take = rt.Host.ActorBridgeSend
		rt.Host.ActorBridgeSend = nil
		Outbox.Flush(rt)
		expect(retried).toBe(1)
		now += 2
		Outbox.Fire(rt, hit, alice, 4)
		expect(scheduled).toBe(3)
		rt.Host.ActorBridgeSend = take
		Outbox.Flush(rt)
		expect(#sent).toBe(1)
		rt.Clock = real
		sim.Step(1)
	end)

	it("sends again though the outbox filled up after its retry was lost", function()
		local _, rt, alice, sent = setup()
		local blob = member(rt, "IntegrationActors.Blob")
		local real, now = rt.Clock, 100
		rt.Clock = setmetatable({
			Cpu = function()
				return now
			end,
		}, { __index = real })
		local take = rt.Host.ActorBridgeSend
		rt.Host.ActorBridgeSend = nil
		local logs = Harness.Logs()
		-- This batch tries to leave at once. The test discards the scheduled retry.
		Outbox.Fire(rt, blob, alice, buffer.create(300 * 1024))
		Outbox.Fire(rt, blob, alice, buffer.create(400 * 1024))
		expect({ scheduled, retried }).toEqual({ 0, 1 })
		now += 2
		rt.Host.ActorBridgeSend = take
		Outbox.Fire(rt, blob, alice, buffer.create(100 * 1024)) -- dropped for lack of space
		expect(scheduled).toBe(1)
		Outbox.Flush(rt)
		logs.Stop()
		expect(#sent).toBe(1)
		expect(buffer.len(sent[1][2]) > 700 * 1024).toBe(true)
		expect(#logs.Find("ACTOR_BRIDGE_MISSING")).toBe(1)
		rt.Clock = real
	end)

	it("sends a full batch at once, and holds no more than the main VM takes while it waits for one", function()
		local _, rt, alice, sent = setup()
		local hit, blob = member(rt, "IntegrationActors.Hit"), member(rt, "IntegrationActors.Blob")
		for i = 1, 4097 do
			Outbox.FireAll(rt, hit, i % 100)
		end
		expect(#sent).toBe(1)
		Outbox.Flush(rt)
		expect(#sent).toBe(2)
		table.clear(sent)
		expect(Outbox.Fire(rt, blob, alice, buffer.create(1024 * 1024))).toBeNil()
		expect(#sent).toBe(1)
		local logs = Harness.Logs()
		deliver(rt, sent)
		expect({ blob.Stats.Sent, #logs.Records }).toEqual({ 1, 0 })
		-- While the main VM is unavailable the outbox holds 16,384 records. The next
		-- send must fail at the call.
		local take = rt.Host.ActorBridgeSend
		rt.Host.ActorBridgeSend = nil
		local before, held = hit.Stats.Sent, Stream.Depth()
		for i = 1, 16386 do
			expect(Outbox.FireAll(rt, hit, 7)).toBeNil()
			if i == 1 then
				Outbox.Flush(rt)
			end
		end
		local missing = logs.Find("ACTOR_BRIDGE_MISSING")
		expect(#missing).toBe(1)
		expect(has(missing[1].Message, "IntegrationActors.Hit.FireAll was dropped (the outbox holds")).toBe(true)
		expect(Stream.Depth()).toBe(held)
		rt.Host.ActorBridgeSend = take
		Outbox.Flush(rt, true)
		expect(#sent).toBe(1)
		deliver(rt, sent)
		expect({ hit.Stats.Sent - before, #logs.Find("ACTOR_BRIDGE_REFUSED") }).toEqual({ 16384, 0 })
		-- The 768 KB limit includes records already waiting in the batch.
		for round, size in { 768 * 1024 - 64, 768 * 1024 } do
			rt.Host.ActorBridgeSend = nil
			expect(Outbox.Fire(rt, hit, alice, round)).toBeNil()
			Outbox.Flush(rt, round ~= 1)
			expect(Outbox.Fire(rt, blob, alice, buffer.create(size))).toBeNil()
			rt.Host.ActorBridgeSend = take
			Outbox.Flush(rt, true)
			expect(buffer.len(sent[round][2]) <= 768 * 1024).toBe(true)
			expect(buffer.len(sent[round][2]) > size).toBe(round == 1)
		end
		-- A batch that times out after 30 seconds must give a separate log entry for
		-- the second loss.
		rt.Host.ActorBridgeSend = nil
		expect(Outbox.Fire(rt, hit, alice, 3)).toBeNil()
		Outbox.Flush(rt)
		for _ = 1, 600 do
			Outbox.Flush(rt, true)
		end
		logs.Stop()
		missing = logs.Find("ACTOR_BRIDGE_MISSING")
		expect(#missing).toBe(2)
		expect(has(missing[2].Message, "1 sends waited 30 s and were dropped")).toBe(true)
	end)
end)

describe("Actor bridge: the intake", function()
	local function setup()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		ready(sim)
		local rt = Harness.Server(sim)
		local sent = fakeBridge(rt)
		local hit = member(rt, "IntegrationActors.Hit")
		for i = 1, 3 do
			Outbox.Fire(rt, hit, alice, i)
		end
		Outbox.Flush(rt)
		local m = sent[1]
		table.clear(sent)
		return sim, rt, alice, m, Harness.Session(sim, alice).Rel, sent
	end

	-- Two refusals must send nothing and log the reason just once.
	local function refused(rt, rel, m, part: string)
		local logs = Harness.Logs()
		local before = rel.Count
		accept(rt, m)
		accept(rt, m)
		logs.Stop()
		expect(rel.Count).toBe(before)
		local found = logs.Find("ACTOR_BRIDGE_REFUSED")
		expect(#found).toBe(1)
		expect(found[1].Message).toContain(part)
	end

	it("skips the records of a define that differs here, of an unknown member and of one that is no event", function()
		local _, rt, _, m, rel = setup()
		-- Change the define hash to simulate a stale Actor copy.
		m[3][2] += 1
		refused(rt, rel, m, "define IntegrationActors differs on the main VM")
		-- Only the Actor requires this define.
		local _, rt1, _, m1, rel1 = setup()
		m1[3][1] = "OnlyInActor"
		refused(rt1, rel1, m1, "define OnlyInActor was never required on the main VM: require it there as well")
		local _, rt2, _, m2, rel2 = setup()
		m2[3][4] = "Nope"
		refused(rt2, rel2, m2, "IntegrationActors.Nope is not an event this realm sends")
		-- These slots name a value, an event in the wrong direction, a
		-- Chunk member and a call.
		for _, path in { "Score", "Up", "Parts", "Ask" } do
			local _, rt3, _, m3, rel3 = setup()
			m3[3][4] = path
			refused(rt3, rel3, m3, `IntegrationActors.{path} is not an event this realm sends`)
		end
	end)

	it("sends the known members' records of a batch that names an unknown one", function()
		local sim, rt, alice, m, _, sent = setup()
		local hits = collect(sim.As(alice).Hit)
		Outbox.Fire(rt, member(rt, "IntegrationActors.Loose"), alice, 9)
		Outbox.Fire(rt, member(rt, "IntegrationActors.Hit"), alice, 4)
		Outbox.Flush(rt)
		local mixed = sent[1]
		mixed[3][4] = "Nope"
		local logs = Harness.Logs()
		accept(rt, mixed)
		accept(rt, m)
		logs.Stop()
		sim.Step(3)
		expect(#logs.Find("ACTOR_BRIDGE_REFUSED")).toBe(1)
		expect(firsts(hits)).toEqual({ 4, 1, 2, 3 })
	end)

	it("refuses a malformed batch whole: nothing of it is sent", function()
		local faults = {
			function(m)
				local cut = buffer.create(buffer.len(m[2]) - 1)
				buffer.copy(cut, 0, m[2], 0, buffer.len(cut))
				m[2] = cut
			end,
			-- The first body extends past the end of the buffer.
			function(m)
				buffer.writeu8(m[2], 3, 0x7f)
			end,
			-- The last record names a slot missing from the message.
			function(m)
				buffer.writeu8(m[2], 14, 2)
			end,
			function(m)
				buffer.writeu8(m[2], 15, 6)
			end,
			function(m)
				buffer.writeu8(m[2], 15, 0)
			end,
			function(m)
				m[4][3] = nil
			end,
			function(m)
				buffer.writeu8(m[2], 6, 1)
			end,
			function(m)
				m[2] = "x"
			end,
			function(m)
				m[4] = 5
			end,
			-- The first target is missing even though the list keeps its length.
			function(m)
				m[4][1] = nil
			end,
			function(m)
				m[4][4] = false
			end,
			function(m)
				m[5][1] = m[4][1]
			end,
			function(m)
				m[3][5] = "IntegrationActors"
			end,
		}
		for i, fault in faults do
			local _, rt, _, m, rel = setup()
			local intact = { m[1], m[2], table.clone(m[3]), table.clone(m[4]), table.clone(m[5]) }
			local copy = buffer.create(buffer.len(m[2]))
			buffer.copy(copy, 0, m[2])
			intact[2] = copy
			fault(m)
			local okRefused, why = pcall(refused, rt, rel, m, "a malformed batch (nothing of it was sent)")
			if not okRefused then
				error(`fault {i}: {why}`, 0)
			end
			accept(rt, intact)
			expect(member(rt, "IntegrationActors.Hit").Stats.Sent).toBe(3)
		end
	end)

	it("takes a batch of 16,384 records and refuses one of more, though each record is well formed", function()
		local _, rt, _, _, _, sent = setup()
		local hit = member(rt, "IntegrationActors.Hit")
		for i = 1, 16 do
			Outbox.FireAll(rt, hit, i)
		end
		Outbox.Flush(rt)
		local m = sent[1]
		local one = buffer.len(m[2])
		local function times(n: number): buffer
			local b = buffer.create(one * n)
			for i = 0, n - 1 do
				buffer.copy(b, i * one, m[2])
			end
			return b
		end
		local logs = Harness.Logs()
		Intake.Accept(rt, m[1], times(1025), m[3], m[4], m[5])
		expect({ #logs.Find("ACTOR_BRIDGE_REFUSED"), hit.Stats.Sent }).toEqual({ 1, 0 })
		Intake.Accept(rt, m[1], times(1024), m[3], m[4], m[5])
		logs.Stop()
		expect({ #logs.Find("ACTOR_BRIDGE_REFUSED"), hit.Stats.Sent }).toEqual({ 1, 16384 })
	end)

	it("refuses a ref that is no Instance and a charge no encode makes", function()
		local sim, rt, alice, _, rel, sent = setup()
		local tag, any = member(rt, "IntegrationActors.Tag"), member(rt, "IntegrationActors.Any")
		Outbox.Fire(rt, tag, alice, { who = alice, n = 1 })
		Outbox.Flush(rt)
		local m = table.remove(sent, 1)
		expect(m[5]).toEqual({ alice })
		m[5][1] = { "not an Instance" }
		refused(rt, rel, m, "a malformed batch")
		-- The generic charge travels with the record. A direct send gives the charge
		-- the main VM should see.
		sim.Server.Any.Fire(alice, { 1, 2 })
		local charged = rel.Gen[rel.Count]
		Outbox.Fire(rt, any, alice, { 1, 2 })
		Outbox.Flush(rt)
		m = table.remove(sent, 1)
		expect(buffer.readu8(m[2], 2) > 0).toBe(true)
		accept(rt, m)
		expect({ rel.Gen[rel.Count], charged > 0 }).toEqual({ charged, true })
		-- No encode can produce a charge this large, so the main VM must refuse it.
		local grown = buffer.create(buffer.len(m[2]) + 3)
		buffer.copy(grown, 0, m[2], 0, 2)
		local over = Writer.GenericCeiling + 1
		for i = 0, 2 do
			buffer.writeu8(grown, 2 + i, 0x80 + bit32.band(bit32.rshift(over, 7 * i), 0x7F))
		end
		buffer.writeu8(grown, 5, bit32.rshift(over, 21))
		buffer.copy(grown, 6, m[2], 3)
		local _, rt2, _, _, rel2 = setup()
		refused(rt2, rel2, { m[1], grown, m[3], m[4], m[5] }, "a malformed batch")
	end)

	it("refuses a Latest key that is no scalar: nothing of a message stays in a slot", function()
		for _, key in { {}, function() end, buffer.create(1) } do
			local _, rt, alice, _, rel, sent = setup()
			Outbox.Fire(rt, member(rt, "IntegrationActors.Pos"), alice, { id = 4, x = 1 })
			Outbox.Flush(rt)
			local m = sent[1]
			expect(m[4]).toEqual({ alice, 4 })
			m[4][2] = key
			refused(rt, rel, m, "a malformed batch")
			local slots = 0
			for _ in rt.Sessions[alice].Latest do
				slots += 1
			end
			expect(slots).toBe(0)
		end
	end)

	it(
		"refuses another protocol version and a group the main VM has not made, and takes nothing once stopped",
		function()
			local sim, rt, _, m, rel, sent = setup()
			refused(rt, rel, { 2, m[2], m[3], m[4], m[5] }, "another Signet version (bridge protocol 2)")
			-- The bridge carries only the group name. The main VM loses the group
			-- before the batch arrives.
			local gone = sim.ServerNet.Group("IntegrationActorsNoSuchGroup")
			Outbox.FireGroup(rt, member(rt, "IntegrationActors.Hit"), gone, 1)
			gone:Destroy()
			Outbox.Flush(rt)
			refused(rt, rel, sent[1], 'a group the main VM has not made ("IntegrationActorsNoSuchGroup")')
			-- Once the runtime stops, a batch must send and count nothing, just
			-- like a direct call.
			local hit = member(rt, "IntegrationActors.Hit")
			Outbox.FireAll(rt, hit, 1)
			Outbox.Flush(rt)
			local late = sent[2]
			local logs = Harness.Logs()
			Harness.Internal.Runtime.Stop(rt)
			accept(rt, m)
			accept(rt, late)
			logs.Stop()
			expect({ #logs.Records, hit.Stats.Sent }).toEqual({ 0, 0 })
		end
	)

	it("lets no record stop a batch: what one raises is logged, its leases go back and the rest is sent", function()
		local sim, rt, alice, _, rel, sent = setup()
		local hit = member(rt, "IntegrationActors.Hit")
		Outbox.Fire(rt, hit, alice, 1)
		Outbox.FireList(rt, hit, { alice }, 2)
		Outbox.Fire(rt, hit, alice, 3)
		Outbox.FireList(rt, hit, { alice }, 4)
		Outbox.FireGroup(rt, hit, sim.ServerNet.Group("IntegrationActorsKinds"), 5)
		Outbox.Fire(rt, hit, alice, 6)
		Outbox.Flush(rt)
		local m = sent[1]
		-- Unlike a real outbox, this batch contains NaN as a list entry, a number
		-- in place of a list and a number in place of a group name. NaN cannot
		-- serve as a table key.
		m[4][2] = { 0 / 0 }
		m[4][4] = 7
		m[4][5] = 8
		local streams, leases, before = Stream.Depth(), Fanout.TargetDepth(), rel.Count
		local logs = Harness.Logs()
		accept(rt, m)
		expect(rel.Count).toBe(before + 3)
		expect({ Stream.Depth(), Fanout.TargetDepth() }).toEqual({ streams, leases })
		-- Removing the session stream forces an error while the fan-out holds both its
		-- scratch space and its target list.
		local session = Harness.Session(sim, alice)
		session.Rel = nil
		accept(rt, { m[1], m[2], m[3], { alice, { alice }, alice, { alice }, "IntegrationActorsKinds", alice }, m[5] })
		session.Rel = rel
		logs.Stop()
		expect({ Stream.Depth(), Fanout.TargetDepth() }).toEqual({ streams, leases })
		local found = logs.Find("ACTOR_BRIDGE_REFUSED")
		expect(#found).toBe(2)
		expect(found[1].Message).toContain("a record of IntegrationActors.Hit could not be sent: ")
		expect(found[2].Message).toContain('a group the main VM has not made ("8")')
		accept(rt, { m[1], m[2], m[3], { alice, { alice }, alice, { alice }, "IntegrationActorsKinds", alice }, m[5] })
		expect(rel.Count).toBe(before + 3 + 5)
	end)

	it(
		"leaves a send's outbound hooks to the VM that made it, tells a tap of it without its values, and says so",
		function()
			local sim, rt, alice, _, _, sent = setup()
			local hits = collect(sim.As(alice).Hit)
			local hit, pos = member(rt, "IntegrationActors.Hit"), member(rt, "IntegrationActors.Pos")
			Outbox.Fire(rt, hit, alice, 21)
			Outbox.FireAll(rt, hit, 22)
			Outbox.FireList(rt, hit, { alice }, 23)
			Outbox.Fire(rt, pos, alice, { id = 4, x = 0.5 })
			Outbox.Fire(rt, hit, nil, 24)
			Outbox.Flush(rt)
			Outbox.Fire(rt, hit, alice, 25)
			Outbox.Flush(rt)
			local tapped = {}
			rt.Debug.Tap = function(direction, player, ms, lane, bytes, ...)
				table.insert(tapped, { direction, player, ms.FullName, lane, bytes > 0, select("#", ...) })
			end
			local logs = Harness.Logs()
			accept(rt, table.remove(sent, 1))
			expect(#logs.Records).toBe(0)
			-- The main VM has no access to the Actor's original values, so its hook
			-- cannot inspect or veto these sends.
			local shown = 0
			sim.ServerNet.Use({
				Name = "IntegrationActorsMain",
				Outbound = function()
					shown += 1
					return false
				end,
			})
			accept(rt, sent[1])
			accept(rt, sent[1])
			logs.Stop()
			rt.Debug.Tap = nil
			sim.Step(3)
			expect(tapped).toEqual({
				{ "Out", alice, "IntegrationActors.Hit", "R", true, 0 },
				{ "Out", nil, "IntegrationActors.Hit", "R", true, 0 },
				{ "Out", nil, "IntegrationActors.Hit", "R", true, 0 },
				{ "Out", alice, "IntegrationActors.Pos", "U", true, 0 },
				{ "Out", alice, "IntegrationActors.Hit", "R", true, 0 },
				{ "Out", alice, "IntegrationActors.Hit", "R", true, 0 },
			})
			expect(shown).toBe(0)
			expect(firsts(hits)).toEqual({ 21, 22, 23, 25, 25 })
			expect(#logs.Records).toBe(1)
			expect(logs.Records[1].Code).toBe("ACTOR_BRIDGE_HOOKS")
			expect(logs.Records[1].Message).toContain("outbound Net.Use hooks do not see the sends an Actor makes")
		end
	)

	it("says on the main VM what its own check refuses, and keeps no scratch of it", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		ready(sim)
		local crt = Harness.Client(sim, alice)
		local sent = fakeBridge(crt)
		local up = member(crt, "IntegrationActors.Up")
		expect(Outbox.Fire(crt, up, nil, 1)).toBeNil()
		expect(Outbox.Fire(crt, up, nil, 2)).toBeNil()
		Outbox.Flush(crt)
		-- The handshake marks a define this way when its server copy differs.
		up.Define.Mismatch = true
		local held = Stream.Depth()
		local logs = Harness.Logs()
		deliver(crt, sent)
		logs.Stop()
		local said = logs.Find("SEND_INVALID")
		expect({ #said, #logs.Records, up.Stats.Sent, Stream.Depth() }).toEqual({ 1, 1, 0, held })
		expect(said[1].Message).toContain("IntegrationActors schema differs from the server's")
	end)

	it("runs a client Actor's outbound hooks at its send, before the main VM's rate mirror", function()
		local out = {}
		for _, bridged in { false, true } do
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			ready(sim)
			local crt = Harness.Client(sim, alice)
			local sent = fakeBridge(crt)
			local up = member(crt, "IntegrationActors.Up")
			local _ = sim.As(alice).Up
			local shown = 0
			sim.ClientNet(alice).Use({
				Name = "IntegrationActorsVeto",
				Outbound = function(_context, value)
					shown += 1
					return value ~= 1
				end,
			})
			for i = 1, 7 do
				if bridged then
					expect(Outbox.Fire(crt, up, nil, i)).toBeNil()
				else
					sim.As(alice).Up.Fire(i)
				end
			end
			if bridged then
				Outbox.Flush(crt)
				deliver(crt, sent)
			end
			local dropped = up.Stats._ByReason
			table.insert(out, { shown, up.Stats.Sent, dropped.UseVeto or 0, dropped.RateLocal or 0 })
		end
		expect(out[1]).toEqual({ 5, 4, 1, 2 })
		expect(out[2]).toEqual({ 7, 5, 1, 1 })
	end)
end)

describe("Actor bridge: what a game without an Actor pays", function()
	itLune("loads neither module while no Actor fires, and the intake with the first batch", function()
		local requireFresh, hasRun = TestHost.Raw.NewRequireScope()
		local SignetTest = requireFresh(ReplicatedStorage.DevPackages.SignetTest)
		local net = requireFresh(Signet)
		local tt = net.T
		local bundle = net.Define("IntegrationActorsScope", {
			Hit = net.ToClient(tt.U16),
			Up = net.ToServer(tt.U16),
		})
		local sim = SignetTest.Loopback(bundle, { Mode = "Integrity" })
		local ok, err = pcall(function()
			local alice = sim.Players[1]
			sim.Step(30)
			sim.Server.Hit.Fire(alice, 1)
			sim.Server.Hit.FireAll(2)
			sim.As(alice).Up.Fire(3)
			sim.Step(5)
			expect(hasRun(Signet.Schema.Faces)).toBe(true)
			expect(hasRun(Signet.Features.ActorOutbox)).toBe(false)
			expect(hasRun(Signet.Features.ActorIntake)).toBe(false)
		end)
		sim.Destroy()
		if not ok then
			error(err, 0)
		end
	end)
end)
