--!nonstrict
-- An unmodified client can send large uploads, lose an upload or still have frames and
-- datagrams in flight under previous keys. Service references, a device without X25519
-- and Studio reloads must also leave honest players free of strikes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local SessionServer = require(Signet.Session.Server)
local X25519 = require(Signet.Security.X25519)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Workspace = game:GetService("Workspace")
local LOOSE = { RateLimit = { PerSecond = 500, Burst = 500 } }
local Main = Net.Define("HonestEdges", {
	Mark = Net.ToServer(t.U32, LOOSE),
	Aim = Net.ToServer(t.U32, { Delivery = "Unreliable", RateLimit = LOOSE.RateLimit }),
	Plan = Net.ToServer({ text = t.Buffer(900), on = t.Array(t.Instance.BasePart, 4) }, LOOSE),
	Touch = Net.ToServer(t.Instance.BasePart, LOOSE),
	Any = Net.ToServer(t.AnyInstance, LOOSE),
	Held = Net.ToServer({ item = t.AnyInstance }, LOOSE),
	Many = Net.ToServer({ list = t.Array(t.Instance.Workspace, 4) }, LOOSE),
	Rows = Net.ToServer(t.Array({ n = t.U8, item = t.AnyInstance }, 4), LOOSE),
	Where = Net.CallClient(t.U8, t.AnyInstance),
	Show = Net.ToClient(t.AnyInstance),
})

local function start(mode: string, config: any?, options: any?)
	local all = { Mode = mode, Players = 1, Seed = 5, Config = config }
	for name, value in options or {} do
		all[name] = value
	end
	local sim = track.Loopback(Main, all)
	return sim, sim.Players[1], sim.As(sim.Players[1])
end

local function clean(sim, player)
	expect({ Harness.PlayerState(sim, player).Strikes, sim.ServerNet.Server.Score(player) }).toEqual({ {}, 0 })
end

local function parts(n: number): { BasePart }
	local out = {}
	for i = 1, n do
		out[i] = Instance.new("Part")
		out[i].Name = `Edge{i}`
		out[i].Parent = Workspace
	end
	return out
end

-- Keeps the client's reliable frames back until the returned function is called.
local function hold(sim, player): () -> ()
	local transport = Harness.Client(sim, player).Transport
	local fire, held = transport.FireServer, {}
	transport.FireServer = function(lane, ...)
		if lane == "R" then
			table.insert(held, table.pack(lane, ...))
		else
			fire(lane, ...)
		end
	end
	return function()
		transport.FireServer = fire
		for _, args in held do
			fire(table.unpack(args, 1, args.n))
		end
	end
end

local SLOW = { MaxRelFrame = 300, RelBps = 3000, RelBpsBurst = 400 }

-- Freeze the connection as soon as the first upload chunk arrives.
local function freeze(sim, player, seconds: number)
	Harness.StepUntil(sim, function()
		return Harness.Session(sim, player).Reasm ~= nil
	end, 60, "the first chunk")
	local release = hold(sim, player)
	Harness.Frames(sim, seconds * 60)
	release()
	Harness.Frames(sim, 60)
end

describe("the largest uploads", function()
	it("arrive, as an event and as a call with the longest key", function()
		local options = { RateLimit = "Upload", Idempotent = true }
		local Uploads = Net.Define("HonestEdgesUploads", {
			Send = Net.ToServer(t.Buffer(65533), { RateLimit = "Upload" }),
			Ask = Net.Call(t.Buffer(65533), t.U32, options),
		})
		expect((pcall(Net.Define, "HonestEdgesLarger", { Ask = Net.Call(t.Buffer(65534), t.U32, options) }))).toBe(
			false
		)
		local limits = { RelBps = 500000, RelBpsBurst = 131072 }
		for _, mode in Harness.Modes do
			local sim = track.Loopback(Uploads, { Mode = mode, Config = { Server = { Limits = limits } } })
			local alice = sim.Players[1]
			local size = 0
			sim.Server.Send.On(function(_, b)
				size = buffer.len(b)
			end)
			sim.Server.Ask.Handle(function(_, b)
				return buffer.len(b)
			end)
			sim.As(alice).Send.Fire(buffer.create(65533))
			local answer = sim.Await(function()
				return sim.As(alice).Ask.Try(buffer.create(65533), { Key = string.rep("k", 64) })
			end)
			expect({ size, answer.Value }).toEqual({ 65533, 65533 })
			clean(sim, alice)
		end
	end)
end)

describe("an upload the server gives up on", function()
	for _, mode in Harness.Modes do
		-- The first and middle frames precede the final frame with the Instances. Queue
		-- more events behind the upload to check that each keeps its own reference.
		local function given(config: any, stop: (sim: any, alice: any) -> ())
			local sim, alice, me = start(mode, config)
			local list, plans, touched = parts(8), 0, {}
			sim.Server.Plan.On(function()
				plans += 1
			end)
			sim.Server.Touch.On(function(_, part)
				table.insert(touched, part)
			end)
			me.Plan.Fire({ text = buffer.create(700), on = table.move(list, 1, 4, 1, {}) })
			for i = 5, 8 do
				me.Touch.Fire(list[i])
			end
			stop(sim, alice)
			expect(plans).toBe(0)
			expect(touched).toEqual(table.move(list, 5, 8, 1, {}))
			expect(Harness.Server(sim).Stats.Security.FragAbandoned).toBe(1)
			clean(sim, alice)
			me.Plan.Fire({ text = buffer.create(10), on = { list[1] } })
			Harness.Frames(sim, 30)
			expect(plans).toBe(1)
			for _, part in list do
				part:Destroy()
			end
		end

		it(`{mode}: for want of memory`, function()
			given({ Server = { MemoryCeiling = 600, Limits = { MaxRelFrame = 300 } } }, function(sim)
				Harness.Frames(sim, 60)
			end)
		end)

		it(`{mode}: as the connection stood still for over two minutes`, function()
			given({ Server = { Limits = SLOW } }, function(sim, alice)
				freeze(sim, alice, 121)
			end)
		end)
	end
end)

describe("an upload that takes its time arrives", function()
	for _, mode in Harness.Modes do
		it(`{mode}: as the connection stood still for a while`, function()
			local sim, alice, me = start(mode, { Server = { Limits = SLOW } })
			local got = 0
			sim.Server.Plan.On(function(_, plan)
				got = buffer.len(plan.text)
			end)
			me.Plan.Fire({ text = buffer.create(700), on = {} })
			freeze(sim, alice, 45)
			expect(got).toBe(700)
			clean(sim, alice)
		end)

		it(`{mode}: as a very low RelBps lets a chunk through every 20 s`, function()
			local sim, alice, me =
				start(mode, { Server = { Limits = { MaxRelFrame = 64, RelBps = 5, RelBpsBurst = 64 } } })
			local list, got = parts(1), {}
			sim.Server.Plan.On(function(_, plan)
				table.insert(got, plan.on[1])
			end)
			me.Plan.Fire({ text = buffer.create(300), on = list })
			Harness.StepUntil(sim, function()
				return #got > 0
			end, 200 * 60, "the upload")
			expect(got).toEqual(list)
			expect(Harness.Server(sim).Stats.Security.FragAbandoned).toBe(0)
			clean(sim, alice)
			list[1]:Destroy()
		end)
	end
end)

describe("what the keys before new ones sent", function()
	local function rekey(sim, player)
		local session = Harness.Session(sim, player)
		local generation = session.Generation
		SessionServer.Rehello(Harness.Server(sim), session, Harness.Const.Rehello.InboundOverflow)
		return function()
			return session.Generation > generation
		end
	end

	for _, mode in Harness.Modes do
		it(`{mode}: reliable frames that the new Hello overtakes`, function()
			for late = 0, 6 do
				local sim, alice, me = start(mode)
				me.Mark.Fire(1)
				Harness.Frames(sim, 30)
				local release = hold(sim, alice)
				me.Mark.Fire(2)
				Harness.Frames(sim, 2)
				rekey(sim, alice)
				Harness.StepUntil(sim, function()
					return Harness.Session(sim, alice).State ~= "Est"
				end, 60, "the new Hello")
				Harness.Frames(sim, late)
				release()
				Harness.Frames(sim, 60)
				clean(sim, alice)
				expect(Harness.Ready(sim, alice)).toBe(true)
			end
		end)
	end

	it("datagrams that come late, or a second time", function()
		local sim, alice, me = start("Integrity")
		local sent = Harness.CaptureC2S(sim, alice, "U")
		for i = 1, 100 do
			me.Aim.Fire(i)
			Harness.Frames(sim, 1)
		end
		expect(#sent > 90).toBe(true)
		Harness.StepUntil(sim, rekey(sim, alice), 120, "new keys")
		Harness.StepUntil(sim, function()
			return Harness.Session(sim, alice).State == "Est"
		end, 120, "CONFIRM")
		local heard = 0
		sim.Server.Aim.On(function()
			heard += 1
		end)
		-- Replay datagrams both inside and beyond the replay window.
		for _, copy in { sent[1], sent[20], sent[#sent - 5], sent[#sent] } do
			sim.Inject(alice, "U", copy)
			sim.Inject(alice, "U", copy)
		end
		Harness.Frames(sim, 5)
		expect(heard).toBe(0)
		clean(sim, alice)
		local forged = sent[#sent]
		buffer.writeu8(forged, buffer.len(forged) - 1, bit32.bxor(buffer.readu8(forged, buffer.len(forged) - 1), 1))
		sim.Inject(alice, "U", forged)
		Harness.Frames(sim, 5)
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({ Mac = 1 })
	end)
end)

describe("a service", function()
	it("is refused by the client's own send, with the reason, and arrives from a server", function()
		for _, mode in Harness.Modes do
			local sim, alice, me = start(mode)
			local list, heard, shown = parts(1), {}, nil
			sim.Server.Any.On(function(_, value)
				table.insert(heard, value)
			end)
			me.Show.On(function(value)
				shown = value
			end)
			me.Where.Handle(function(n)
				return if n == 1 then list[1] else Workspace
			end)
			for name, value in
				{
					Any = Workspace,
					Held = { item = Workspace },
					Many = { list = { Workspace } },
					Rows = { { n = 1, item = Workspace } },
				}
			do
				local ok, why = pcall(me[name].Fire, value)
				expect(ok).toBe(false)
				expect(string.find(why, "an Instance inside a service", 1, true) ~= nil).toBe(true)
				expect(string.find(why, "a client cannot send the service", 1, true) ~= nil).toBe(true)
			end
			me.Any.Fire(list[1])
			sim.Server.Show.Fire(alice, Workspace)
			local function where(n: number)
				return sim.Await(function()
					return sim.Server.Where.Try(alice, n)
				end)
			end
			expect({ where(1).Value, where(2).Ok }).toEqual({ list[1], false })
			expect({ heard, shown }).toEqual({ { list[1] }, Workspace })
			local loose = Instance.new("Folder")
			local inside = Instance.new("Part")
			inside.Parent = loose
			-- Neither object belongs to a service. Both arrive
			-- as nil, just as in Roblox.
			for _, value in { loose, inside } do
				me.Any.Fire(value)
				me.Held.Fire({ item = value })
				me.Rows.Fire({ { n = 1, item = value } })
			end
			Harness.Frames(sim, 10)
			expect(heard).toEqual({ list[1] })
			clean(sim, alice)
			list[1]:Destroy()
		end
	end)
end)

describe("a device whose X25519 ladder gives no usable key", function()
	for name, byte in { ["all zeros"] = 0, ["all ones"] = 255 } do
		it(`joins with the server's random and reports itself ({name})`, function()
			local step = X25519.Step
			X25519.Step = function(job, ...)
				local public = job.Private ~= nil and job.Private.Kind == "Public"
				local done = step(job, ...)
				if done and public then
					job.Result = buffer.create(32)
					buffer.fill(job.Result, 0, byte, 32)
				end
				return done
			end
			local ok, why = pcall(function()
				local sim, alice = start("Integrity", { Client = { KeyExchange = "X25519" } }, { Manual = true })
				Harness.StepUntil(sim, function()
					return Harness.Ready(sim, alice)
				end, 300, "Ready")
				expect(Harness.PlayerState(sim, alice).Rekeys).toBe(0)
				expect(Harness.Server(sim).Stats.Security.CryptoSelfTestFailed).toBe(1)
				clean(sim, alice)
			end)
			X25519.Step = step
			if not ok then
				error(why, 0)
			end
		end)
	end
end)

describe("a define module that Studio reloads with other types", function()
	local function make(schema: any, more: boolean?)
		return Net.Define("HonestEdgesReload", {
			Ping = Net.ToServer(schema, LOOSE),
			Pong = Net.ToClient(schema),
			Film = Net.ToClient({ data = t.Buffer(60000), at = schema }),
			Ask = Net.CallClient(schema, schema),
			Score = Net.Value(schema, { Default = 7 }),
			Extra = if more then Net.ToServer(t.U8) else nil,
		})
	end

	local PACED = { Server = { OutboundBurst = 24000, OutboundBytesPerSecond = 480000 } }

	-- During the first second after a reload the server should send only the handshake
	-- and leave queued records unsent.
	local function quiet(sim)
		local lane = Harness.Server(sim).Stats.Lanes.R
		local before = lane.BytesOut
		Harness.Frames(sim, 60)
		expect(lane.BytesOut - before < 2000).toBe(true)
	end

	for _, mode in Harness.Modes do
		it(`{mode}, with the same types: keeps its keys, and what waits to leave`, function()
			local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1 })
			local alice, heard, seen = sim.Players[1], {}, {}
			Harness.Join(sim, alice)
			local keys = Harness.Session(sim, alice).Generation
			sim.Server.Ping.On(function(_, value)
				table.insert(heard, value)
			end)
			sim.As(alice).Pong.On(function(value)
				table.insert(seen, value)
			end)
			sim.As(alice).Ping.Fire(5)
			sim.Server.Pong.FireAll(6)
			local record = Harness.Internal.BundleRecord(make(t.U8))
			for _, rt in { Harness.Server(sim), Harness.Client(sim, alice) } do
				rt.Studio = true
				Harness.Internal.Runtime.Register(rt, record)
			end
			Harness.Frames(sim, 30)
			expect({ heard, seen, Harness.Session(sim, alice).Generation }).toEqual({ { 5 }, { 6 }, keys })
			clean(sim, alice)
		end)

		it(`{mode}, at any moment of a join: what waited goes, and the define works on`, function()
			local met = {}
			for after = 0, 17 do
				for _, order in { { "Server", "Client" }, { "Client", "Server" } } do
					local sim = track.Loopback(
						make(t.U8),
						{ Mode = mode, Players = 1, Manual = true, Conditions = { Latency = 0.04 }, Config = PACED }
					)
					local alice, seen, asked = sim.Players[1], {}, nil
					local runtimes = { Server = Harness.Server(sim), Client = Harness.Client(sim, alice) }
					runtimes.Server.Studio, runtimes.Client.Studio = true, true
					sim.As(alice).Pong.On(function(value)
						table.insert(seen, value)
					end)
					sim.As(alice).Film.On(function(value)
						table.insert(seen, value.at)
					end)
					sim.As(alice).Ask.Handle(function()
						task.wait(60)
						return 1
					end)
					local film = { data = buffer.create(60000), at = 2 }
					sim.Server.Film.Fire(alice, film)
					sim.Server.Pong.Fire(alice, 1)
					task.spawn(function()
						asked = { pcall(sim.Server.Ask.Invoke, alice, 1) }
					end)
					Harness.Frames(sim, after)
					local session = Harness.Session(sim, alice)
					met[session.State] = true
					met.Half = met.Half or session.Rel.HeadOff > 0
					sim.Server.Pong.Fire(alice, 1)
					table.clear(seen)
					local record = Harness.Internal.BundleRecord(make(t.U32))
					local faces = {}
					for _, side in order do
						Harness.Internal.Runtime.Register(runtimes[side], record)
						faces[side] = Harness.Internal.Faces.Build(runtimes[side], record, side)
					end
					quiet(sim)
					expect(asked[1]).toBe(false)
					faces.Server.Film.Fire(alice, { data = film.data, at = 80000 })
					faces.Server.Pong.Fire(alice, 90000)
					Harness.Frames(sim, 30)
					expect({ after, seen }).toEqual({ after, { 80000, 90000 } })
					clean(sim, alice)
					track.Cleanup()
				end
			end
			met.Keyx = met.Keyx or mode == "Off" -- no key exchange in Off mode
			expect(met).toEqual({ Connecting = true, Keyx = true, Await = true, Est = true, Half = true })
		end)

		it(`{mode}, while a client is still loading it: what was held goes, and the define works on`, function()
			local met = {}
			for after = 0, 8 do
				local other = Net.Define("HonestEdgesOther", { Any = Net.ToClient(t.U8) })
				local sim = track.Loopback(other, { Mode = mode, Players = 1, Config = PACED })
				local alice, seen = sim.Players[1], {}
				Harness.Join(sim, alice)
				local runtimes = { Server = Harness.Server(sim), Client = Harness.Client(sim, alice) }
				local function load(side: string, schema: any): any
					local record = Harness.Internal.BundleRecord(make(schema))
					runtimes[side].Studio = true
					Harness.Internal.Runtime.Register(runtimes[side], record)
					return Harness.Internal.Faces.Build(runtimes[side], record, side)
				end
				local film = buffer.create(60000)
				local old = load("Server", t.U8)
				old.Film.Fire(alice, { data = film, at = 2 })
				old.Pong.Fire(alice, 1)
				Harness.Frames(sim, 3)
				if after > 0 then
					load("Client", t.U8)
					Harness.Frames(sim, after)
				end
				local _, held = next(Harness.PlayerState(sim, alice).Holds)
				met[if held == nil then "Sent" elseif held.Records.HeadOff > 0 then "Half" else "Held"] = true
				local new = load("Server", t.U32)
				if after == 0 then
					-- The client loads the new module first in this case.
					Harness.Frames(sim, 30)
				end
				local mine = load("Client", t.U32)
				mine.Film.On(function(value)
					table.insert(seen, value.at)
				end)
				mine.Pong.On(function(value)
					table.insert(seen, value)
				end)
				quiet(sim)
				new.Film.Fire(alice, { data = film, at = 80000 })
				new.Pong.Fire(alice, 90000)
				Harness.Frames(sim, 30)
				expect({ after, seen }).toEqual({ after, { 80000, 90000 } })
				clean(sim, alice)
				track.Cleanup()
			end
			expect(met).toEqual({ Held = true, Half = true, Sent = true })
		end)

		it(`{mode}: an open call ends at once, and says why`, function()
			local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1 })
			local alice, asked = sim.Players[1], nil
			Harness.Join(sim, alice)
			sim.As(alice).Ask.Handle(function()
				task.wait(60)
				return 1
			end)
			task.spawn(function()
				asked = { pcall(sim.Server.Ask.Invoke, alice, 1) }
			end)
			Harness.Frames(sim, 10)
			expect(asked).toBeNil()
			Harness.Internal.Runtime.Register(Harness.Server(sim), Harness.Internal.BundleRecord(make(t.U32)))
			Harness.Frames(sim, 1)
			local why = "HonestEdgesReload was reloaded with another schema; the call was abandoned."
			expect({ asked[1], string.find(asked[2].Detail, why, 1, true) ~= nil }).toEqual({ false, true })
		end)

		it(`{mode}: one revoked just before, with an event on its way`, function()
			local function granted(schema: any)
				return Net.Define("HonestEdgesTaken", { Ping = Net.ToServer(schema, LOOSE) }, { Audience = "Granted" })
			end
			local sim = track.Loopback(granted(t.U8), { Mode = mode, Players = 1, Conditions = { Latency = 0.1 } })
			local alice, rt, server = sim.Players[1], Harness.Server(sim), sim.ServerNet.Server
			Harness.Join(sim, alice)
			server.Grant(alice, "HonestEdgesTaken")
			Harness.Frames(sim, 60)
			sim.As(alice).Ping.Fire(5)
			Harness.Frames(sim, 2)
			expect(sim.Stats().Definitions["HonestEdgesTaken.Ping"].Received).toBe(0)
			server.Revoke(alice, "HonestEdgesTaken")
			rt.Studio = true
			Harness.Internal.Runtime.Register(rt, Harness.Internal.BundleRecord(granted(t.U32)))
			Harness.Frames(sim, 60)
			clean(sim, alice)
			expect(Harness.Ready(sim, alice)).toBe(true)
		end)

		it(`{mode}: a quarantined player stays quarantined`, function()
			local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1 })
			local alice = sim.Players[1]
			Harness.Join(sim, alice)
			local session = Harness.Session(sim, alice)
			SessionServer.Quarantine(Harness.Server(sim), session)
			Harness.Internal.Runtime.Register(Harness.Server(sim), Harness.Internal.BundleRecord(make(t.U32)))
			Harness.Frames(sim, 30)
			expect(session.State).toBe("Quarantined")
		end)

		it(`{mode}, on a client alone: its sends wait, and a line says why`, function()
			local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1 })
			local alice, heard, logs = sim.Players[1], {}, Harness.Logs()
			Harness.Join(sim, alice)
			local rt = Harness.Client(sim, alice)
			rt.Studio, Harness.Server(sim).Studio = true, true
			sim.Server.Ping.On(function(_, value)
				table.insert(heard, value)
			end)
			local function reload(schema: any): any
				local record = Harness.Internal.BundleRecord(make(schema))
				Harness.Internal.Runtime.Register(rt, record)
				return Harness.Internal.Faces.Build(rt, record, "Client")
			end
			reload(t.U32)
			reload(t.U32).Ping.Fire(70000)
			sim.Run(12)
			logs.Stop()
			local lines = logs.Find("SCHEMA_MISMATCH")
			-- The server reports the mismatch immediately, before the client's message.
			expect(#lines).toBe(2)
			expect(string.find(lines[2].Message, "HonestEdgesReload was reloaded on this client", 1, true) ~= nil).toBe(
				true
			)
			expect(#logs.Find("DEFINE_NOT_REGISTERED")).toBe(0)
			reload(t.U8).Ping.Fire(5)
			Harness.Frames(sim, 10)
			expect(heard).toEqual({ 5 })
			clean(sim, alice)
		end)

		for _, case in
			{
				{ "Server", "Client", true },
				{ "Client", "Server", true },
				{ "Server", "Client" },
				{ "Client", "Server" },
			} :: { any }
		do
			local when = if case[3] then "used before" else "first used after"
			it(`{mode}, {string.lower(case[1])} first: a member that is gone raises, in a module {when}`, function()
				local function build(all: boolean)
					local fast = { Delivery = "Unreliable", RateLimit = LOOSE.RateLimit }
					local newest = { Delivery = "Latest", RateLimit = LOOSE.RateLimit }
					local kept: any = { Keep = Net.ToServer(t.U8, LOOSE), Turn = Net.ToClient(t.U8) }
					local more = {
						Keep = kept.Keep,
						Turn = Net.ToServer(t.U8, LOOSE), -- direction changes on reload
						Event = Net.ToServer(t.U8, LOOSE),
						Shot = Net.ToServer(t.U8, fast),
						Aim = Net.ToServer(t.U8, newest),
						Ask = Net.Call(t.U8, t.U8, LOOSE),
						Tell = Net.ToClient(t.U8),
						Query = Net.CallClient(t.U8, t.U8),
						Score = Net.Value(t.U8, { Default = 7 }),
						Bag = Net.Value(t.Map(t.U8, t.U8), { Default = {}, Delta = true }),
					}
					return Net.Define("HonestEdgesGone", { A = if all then more else kept })
				end
				local sim = track.Loopback(build(true), { Mode = mode, Players = 1 })
				local alice, heard, answers = sim.Players[1], {}, {}
				Harness.Join(sim, alice)
				local runtimes = { Server = Harness.Server(sim), Client = Harness.Client(sim, alice) }
				local old = { Server = sim.Server, Client = sim.As(alice) }
				if case[3] then
					expect({ type(old.Client.A.Keep), type(old.Server.A.Keep) }).toEqual({ "table", "table" })
				end
				for i = 1, 2 do
					local rt = runtimes[case[i]]
					rt.Studio = true
					Harness.Internal.Runtime.Register(rt, Harness.Internal.BundleRecord(build(false)))
				end
				Harness.Frames(sim, 60)
				for _, send in
					{
						{ "Client", "Event", "Fire", 1 },
						{ "Client", "Turn", "Fire", 1 },
						{ "Client", "Shot", "Fire", 1 },
						{ "Client", "Aim", "Fire", 1 },
						{ "Client", "Ask", "Invoke", 1 },
						{ "Client", "Ask", "Try", 1 },
						{ "Server", "Tell", "FireAll", 1 },
						{ "Server", "Query", "Invoke", alice, 1 },
						{ "Server", "Score", "Set", 9 },
						{ "Server", "Score", "SetFor", alice, 9 },
						{ "Server", "Bag", "Patch", { [1] = 2 } },
					} :: { any }
				do
					task.spawn(function()
						local ok, why = pcall(function()
							old[send[1]].A[send[2]][send[3]](send[4], send[5])
						end)
						table.insert(answers, `{send[2]}.{send[3]}: {if ok then "nothing" else tostring(why)}`)
					end)
				end
				Harness.Frames(sim, 30)
				expect(#answers).toBe(11)
				for _, answer in answers do
					local text = string.match(answer, "^[^:]+") :: string
					if case[3] and text == "Ask.Try" then
						text = "Ask.Invoke"
					end
					local why = `Signet: HonestEdgesGone.A.{text}: HonestEdgesGone was reloaded without it`
					expect({ answer, string.find(answer, why, 1, true) ~= nil }).toEqual({ answer, true })
				end
				old.Server.A.Keep.On(function(_, value)
					table.insert(heard, value)
				end)
				old.Client.A.Keep.Fire(80)
				Harness.Frames(sim, 30)
				expect(heard).toEqual({ 80 })
				clean(sim, alice)
			end)
		end

		it(`{mode}, twice in a row: a client that is ahead waits for the server`, function()
			for after = 0, 14, 2 do
				local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1, Conditions = { Latency = 0.04 } })
				local alice, heard, wanted, logs = sim.Players[1], {}, {}, Harness.Logs()
				Harness.Join(sim, alice)
				local runtimes = { Server = Harness.Server(sim), Client = Harness.Client(sim, alice) }
				local function load(side: string, schema: any): any
					local record = Harness.Internal.BundleRecord(make(schema))
					runtimes[side].Studio = true
					Harness.Internal.Runtime.Register(runtimes[side], record)
					return Harness.Internal.Faces.Build(runtimes[side], record, side)
				end
				local before = load("Server", t.U16)
				Harness.Frames(sim, after)
				local mine = load("Client", t.U32)
				for i = 1, 30 do
					mine.Pong.On(function() end):Disconnect()
					mine.Ping.Fire(70000 + i)
					before.Pong.FireAll(i)
					table.insert(wanted, 70000 + i)
					Harness.Frames(sim, 1)
				end
				logs.Stop()
				-- Only the server should report the mismatch.
				expect({ after, #logs.Find("SCHEMA_MISMATCH") }).toEqual({ after, 1 })
				load("Server", t.U32).Ping.On(function(_, value)
					table.insert(heard, value)
				end)
				Harness.Frames(sim, 60)
				expect({ after, heard }).toEqual({ after, wanted })
				for _, rt in { runtimes.Server, runtimes.Client } do
					expect(rt.Stats.Security["DecodeFailures.Structural"]).toBe(0)
				end
				clean(sim, alice)
				track.Cleanup()
			end
		end)

		it(`{mode}: a client that stays behind, or goes back, is told that the types differ`, function()
			local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1 })
			local alice = sim.Players[1]
			Harness.Join(sim, alice)
			local function load(rt: any, side: string, schema: any): any
				local record = Harness.Internal.BundleRecord(make(schema))
				rt.Studio = true
				Harness.Internal.Runtime.Register(rt, record)
				return Harness.Internal.Faces.Build(rt, record, side)
			end
			local function differs(face: any)
				local ok, why = pcall(face.Ping.Fire, 1)
				expect({ ok, string.find(why, "schema differs", 1, true) ~= nil }).toEqual({ false, true })
			end
			local server, client = Harness.Server(sim), Harness.Client(sim, alice)
			load(server, "Server", t.U32)
			Harness.Frames(sim, 30)
			differs(sim.As(alice))
			differs(load(client, "Client", t.U8)) -- reload the client's original schema
			local new = load(client, "Client", t.U32)
			Harness.Frames(sim, 30)
			new.Ping.Fire(70000)
			load(server, "Server", t.U16)
			Harness.Frames(sim, 30)
			differs(new)
			clean(sim, alice)
		end)

		it(`{mode}, on a live server: a client answers once, whatever it reloads`, function()
			local sim = track.Loopback(make(t.U8), { Mode = mode, Players = 1 })
			local alice = sim.Players[1]
			Harness.Join(sim, alice)
			local rt = Harness.Client(sim, alice)
			rt.Studio, Harness.Server(sim).Studio = false, false
			local record = Harness.Internal.BundleRecord(make(t.U32))
			Harness.Internal.Runtime.Register(rt, record)
			local ok, why = pcall(Harness.Internal.Faces.Build(rt, record, "Client").Ping.Fire, 1)
			expect({ ok, string.find(why, "schema differs", 1, true) ~= nil }).toEqual({ false, true })
			Harness.Frames(sim, 30)
			clean(sim, alice)
		end)

		for _, case in
			{
				{ "the server first", { "Server", "Client" }, 0 },
				{ "the client first", { "Client", "Server" }, 0 },
				{ "the server first, the client late", { "Server", "Client" }, 40 },
				{ "the client first, the server late", { "Client", "Server" }, 40 },
				{ "the server first, a member more", { "Server", "Client" }, 3, true },
				{ "the client first, a member more", { "Client", "Server" }, 3, true },
			}
		do
			it(`{mode}, {case[1]}: works on, and strikes no one`, function()
				local old = make(t.U8)
				local sim = track.Loopback(old, { Mode = mode, Players = 2 })
				local alice, bob = sim.Players[1], sim.Players[2]
				local runtimes = { Server = Harness.Server(sim), Client = Harness.Client(sim, alice) }
				for _, rt in { runtimes.Server, runtimes.Client, Harness.Client(sim, bob) } do
					rt.Studio = true
				end
				local heard, seen = {}, {}
				sim.Server.Ping.On(function(player, value)
					table.insert(heard, if player == alice then value else "bob")
				end)
				sim.As(alice).Pong.On(function(value)
					table.insert(seen, value)
				end)
				local faces = { Server = sim.Server, Client = sim.As(alice) }
				local function play()
					pcall(faces.Client.Ping.Fire, 1)
					-- Bob keeps the original module.
					pcall(sim.As(bob).Ping.Fire, 1)
					pcall(faces.Server.Pong.FireAll, 1)
					pcall(faces.Server.Score.Set, 9)
				end
				play()
				local record, fresh = Harness.Internal.BundleRecord(make(t.U32, case[4])), {}
				for _, side in case[2] do
					Harness.Internal.Runtime.Register(runtimes[side], record)
					faces[side] = Harness.Internal.Faces.Build(runtimes[side], record, side)
					if side == "Client" then
						-- The module connects and sends as soon as it loads.
						faces.Client.Pong.On(function(value)
							table.insert(fresh, value)
						end)
						faces.Client.Ping.Fire(65000)
					end
					for _ = 1, case[3] do
						play()
						Harness.Frames(sim, 1)
					end
				end
				play()
				Harness.Frames(sim, 60)
				expect(table.find(heard, 65000) ~= nil).toBe(true)
				table.clear(heard)
				table.clear(seen)
				table.clear(fresh)
				faces.Client.Ping.Fire(70000)
				faces.Server.Pong.FireAll(80000)
				faces.Server.Score.Set(90000)
				if case[4] then
					faces.Client.Extra.Fire(1)
				end
				expect((pcall(sim.As(bob).Ping.Fire, 1))).toBe(false)
				Harness.Frames(sim, 30)
				expect({ heard, seen, fresh, faces.Client.Score.Get() }).toEqual({
					{ 70000 },
					{ 80000 },
					{ 80000 },
					90000,
				})
				for _, player in { alice, bob } do
					clean(sim, player)
					expect(Harness.Ready(sim, player)).toBe(true)
				end
			end)
		end
	end
end)
