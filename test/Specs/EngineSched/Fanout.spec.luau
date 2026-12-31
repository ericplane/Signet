--!nonstrict
-- Check how readiness and delivery mode determine who receives a record and when one
-- encoding serves every recipient.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Fanout = Fakes.Sched.Fanout
local Stream = Fakes.Sched.Stream
local Datagram = Fakes.Sched.Datagram

Fakes.Hooks(JestGlobals)

local function serverWithPlayer(opts)
	local rt = Fakes.Runtime("Server", opts)
	local player = Fakes.Player()
	local session, ps = Fakes.Session(rt, player, { Salt = 5 })
	return rt, player, session, ps
end

local function firstId(s, k)
	return (Fakes.ReadVar(s.Buf, Stream.Start(s, k or 1)))
end

describe("SendReady (the fast paths' readiness test)", function()
	it("passes only when precheck would pass with no side effect and no Net.Use hook is registered", function()
		local Env = require(game:GetService("ReplicatedStorage").Packages.Signet.Core.Env)
		for _, realm in { "Server", "Client" } do
			local rt = Fakes.Runtime(realm)
			local ds = Fakes.Define(rt)
			local resimulating = false
			rt.Host.IsResimulating = function()
				return resimulating
			end
			-- Before Use.Init the outbound mirror is nil.
			expect(Fanout.SendReady(rt, ds)).toBe(false)
			rt._UseOutbound = false
			expect(Fanout.SendReady(rt, ds)).toBe(true)
			for _, case in
				{
					{ rt, "_UseOutbound", true },
					{ rt, "_OwnerFailed", true },
					{ rt, "EditMode", true },
					{ ds, "Mismatch", true },
					{ ds, "_Revoked", true },
				}
			do
				local target, key, value = case[1], case[2], case[3]
				local before = target[key]
				target[key] = value
				expect(Fanout.SendReady(rt, ds)).toBe(false)
				target[key] = before
			end
			Env.Override({ Actor = true })
			Env.InActor()
			expect(Fanout.SendReady(rt, ds)).toBe(false)
			Env.Override(nil)
			-- Only a client resimulates. The server host never asks the engine.
			resimulating = true
			expect(Fanout.SendReady(rt, ds)).toBe(realm == "Server")
			resimulating = false
			expect(Fanout.SendReady(rt, ds)).toBe(true)
		end
	end)
end)

describe("Fire (server)", function()
	it("encodes straight into the ready player's Rel with the salted id", function()
		local rt, player, session = serverWithPlayer()
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Fakes.Ack(session, ms.Define)
		expect(Fanout.Fire(rt, ms, player, 9)).toBeNil()
		expect(session.Rel.Count).toBe(1)
		expect(firstId(session.Rel)).toBe(Fakes.SaltEncode(session.IdsS2C, 3))
		expect(ms.Stats.Sent).toBe(1)
		expect(ms.Stats.BytesOut).toBe(2)
		expect(rt.Sched.Dirty).toBe(false)
		expect(rt.Sched.Hot).toBe(true)
		expect(#rt.Sched.Active).toBe(1)
		expect(rt.Sched.Active[1]).toBe(session)
		expect(Fanout.Fire(rt, ms, player, 10)).toBeNil()
		expect(#rt.Sched.Active).toBe(1)
		expect(Stream.Depth()).toBe(0)
	end)

	it("marks the flush by lane: a broadcast-lane FireAll hot only, a fan-out its players", function()
		local rt, player, session = serverWithPlayer()
		local all = Fakes.Member(rt, { GlobalS2C = 3, Broadcast = "Always" })
		local uni = Fakes.Member(rt, { Define = all.Define, GlobalS2C = 4 })
		Fakes.Ack(session, all.Define)
		rt.Sched.Dirty = false
		expect(Fanout.FireAll(rt, all, 1)).toBeNil()
		expect(rt.Sched.Hot).toBe(true)
		expect(rt.Sched.Dirty).toBe(false)
		expect(next(rt.Sched.Active)).toBeNil()
		expect(Fanout.FireList(rt, uni, { player }, 1)).toBeNil()
		expect(rt.Sched.Dirty).toBe(false)
		expect(rt.Sched.Active[1] == session and #rt.Sched.Active == 1).toBe(true)
	end)

	it("Studio OnInvalid returns the path-precise message; nothing is committed", function()
		local rt, player, session = serverWithPlayer({ Studio = true })
		local ms = Fakes.Member(rt, { Name = "Hit", GlobalS2C = 3 })
		Fakes.Ack(session, ms.Define)
		local err = Fanout.Fire(rt, ms, player, 300)
		expect(err).toBe("Signet: " .. ms.FullName .. ".Fire: data: expected integer 0..255 (t.U8), got 300")
		expect(session.Rel.Count).toBe(0)
	end)

	it("live OnInvalid drops, counts and logs SEND_INVALID without the value", function()
		local rt, player, session = serverWithPlayer()
		local ms = Fakes.Member(rt, { Name = "Hit", GlobalS2C = 3 })
		Fakes.Ack(session, ms.Define)
		expect(Fanout.Fire(rt, ms, player, 300)).toBeNil()
		expect(ms.Stats._Reasons.Invalid).toBe(1)
		local logs = Fakes.Called("Log.Throttled")
		expect(logs[1][3]).toBe("SEND_INVALID")
		expect(logs[1][5]).toBe("Signet: " .. ms.FullName .. ".Fire: data: expected integer 0..255 (t.U8)")
		-- A member can request an error even in a live game.
		ms.Record.Options.OnInvalid = "Error"
		expect(Fanout.Fire(rt, ms, player, 300)).never.toBeNil()
	end)

	it("queues reliable records for a session that is not ready, with the canonical id", function()
		local rt, player, session = serverWithPlayer()
		session.State = "Await"
		session.DrainComplete = false
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		expect(session.Rel.Count).toBe(1)
		expect(firstId(session.Rel)).toBe(3)
		local low = Fakes.Member(rt, { GlobalS2C = 4, Priority = "Low" })
		Fanout.Fire(rt, low, player, 1)
		local unrel = Fakes.Member(rt, { GlobalS2C = 5, Delivery = "Unreliable" })
		Fanout.Fire(rt, unrel, player, 1)
		expect(session.Rel.Count).toBe(1)
		expect(low.Stats._Reasons.PreHandshake).toBe(1)
		expect(unrel.Stats._Reasons.PreHandshake).toBe(1)
	end)

	it("holds records of a define the client has not acked", function()
		local rt, player, _session, ps = serverWithPlayer()
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		local hold = ps.Holds[ms.Define]
		expect(hold).never.toBeNil()
		expect(hold.Records.Count).toBe(1)
		expect(firstId(hold.Records)).toBe(3)
	end)

	it("never counts a record its queue refused as Sent (a define the player is not granted)", function()
		local rt, player, _session, ps = serverWithPlayer()
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Fakes.Set("Registry.Visible", function()
			return false
		end)
		for _ = 1, 3 do
			Fanout.Fire(rt, ms, player, 1)
		end
		expect(ms.Stats.Sent).toBe(0)
		expect(ms.Stats.BytesOut).toBe(0)
		expect(ms.Stats._Reasons.NotGranted).toBe(3)
		expect(next(ps.Holds)).toBeNil()
	end)

	it("drops records of a NotRequired define", function()
		local rt, player, session = serverWithPlayer()
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		session.NotRequired[ms.Define] = true
		Fanout.Fire(rt, ms, player, 1)
		expect(ms.Stats._Reasons.NotRequired).toBe(1)
	end)

	it("routes by delivery: Bulk, unreliable and latest", function()
		local rt, player, session = serverWithPlayer()
		local ds = Fakes.Define(rt)
		Fakes.Ack(session, ds)
		local bulk = Fakes.Member(rt, { Define = ds, GlobalS2C = 130, Priority = "Bulk" })
		local unrel = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Delivery = "Unreliable" })
		local latest = Fakes.Member(rt, { Define = ds, GlobalS2C = 5, Delivery = "Latest" })
		Fanout.Fire(rt, bulk, player, 1)
		Fanout.Fire(rt, unrel, player, 2)
		Fanout.Fire(rt, latest, player, 3)
		Fanout.Fire(rt, latest, player, 4)
		expect(session.Bulk.Count).toBe(1)
		expect(session.Dgram.Count).toBe(1)
		expect(Datagram.PendingCount(rt, session.Latest)).toBe(1)
		local slot = session.Latest[latest]
		expect(buffer.readu8(slot.Buf, 0)).toBe(Fakes.SaltEncode(session.IdsS2C, 5))
		expect(buffer.readu8(slot.Buf, 1)).toBe(4)
	end)

	it("a Net.Use outbound veto drops the record before it reaches the session", function()
		local rt, player, session = serverWithPlayer()
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Fakes.Ack(session, ms.Define)
		Fakes.Set("Use.Active", function()
			return true
		end)
		Fakes.Set("Use.Outbound", function()
			return false
		end)
		Fanout.Fire(rt, ms, player, 1)
		expect(session.Rel.Count).toBe(0)
		expect(ms.Stats._Reasons.UseVeto).toBe(1)
		expect(Stream.Depth()).toBe(0)
		-- When the hook allows the send, the record must come from the scratch stream.
		Fakes.Set("Use.Outbound", function()
			return true
		end)
		Fanout.Fire(rt, ms, player, 1)
		expect(session.Rel.Count).toBe(1)
		expect(firstId(session.Rel)).toBe(Fakes.SaltEncode(session.IdsS2C, 3))
	end)

	it("returns the guard text of Lifecycle.AssertNetwork and the mismatch message", function()
		local rt, player = serverWithPlayer()
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Fakes.Set("Lifecycle.AssertNetwork", function()
			return "Signet: called inside an Actor"
		end)
		expect(Fanout.Fire(rt, ms, player, 1)).toBe("Signet: called inside an Actor")
		Fakes.Set("Lifecycle.AssertNetwork", function()
			return nil
		end)
		ms.Define.Mismatch = true
		expect(Fanout.Fire(rt, ms, player, 1)).toBe(
			`Signet: {ms.Define.Record.Name} schema differs from the server's (this client's is {ms.Define.Record.HashHex}). Client and server must run the same definitions.`
		)
	end)

	it("splits Chunk = true arrays into datagram-sized records", function()
		local rt, player, session = serverWithPlayer()
		local codec = Fakes.Codec("u8")
		codec.Node = { Kind = "Array", MaxLength = 1000 }
		codec.Size = { MinSize = 1, MaxSize = 2 + 4000, Refs = 0 }
		local encoded = 0
		codec.Encode = function(s, b, c, array)
			encoded += 1
			if c + #array > s.Cap then
				b = Fakes.Modules.Writer.Grow(s, c + #array, c)
			end
			for i, v in array do
				buffer.writeu8(b, c + i - 1, v)
			end
			return b, c + #array, nil
		end
		local ms = Fakes.Member(rt, { GlobalS2C = 3, Delivery = "Unreliable", Chunk = true, Codec = codec })
		Fakes.Ack(session, ms.Define)
		Fanout.Fire(rt, ms, player, table.create(1000, 1))
		expect(encoded).toBe(5)
		expect(session.Dgram.Count).toBe(5)
	end)
end)

describe("FireAll", function()
	local function three()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local sessions = {}
		for i = 1, 3 do
			local session = Fakes.Session(rt, Fakes.Player(), { Salt = i })
			Fakes.Ack(session, ds)
			sessions[i] = session
		end
		return rt, ds, sessions
	end

	it("sends small auto records as unicast copies, each with its session's salt", function()
		local rt, ds, sessions = three()
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		expect(Fanout.FireAll(rt, ms, 5)).toBeNil()
		for _, session in sessions do
			expect(session.Rel.Count).toBe(1)
			expect(firstId(session.Rel)).toBe(Fakes.SaltEncode(session.IdsS2C, 3))
		end
		expect(rt.Sched.BStream.Count).toBe(0)
		expect(ms.Stats.Sent).toBe(1)
	end)

	it(
		"puts records above 256 B on the B lane: encoded once, bRecord framing, canonical copies at fire time",
		function()
			local rt, ds, sessions = three()
			-- A fourth player is still draining the startup queue and needs a canonical
			-- copy in fire order.
			local draining = Fakes.Session(rt, Fakes.Player(), { Salt = 4, DrainComplete = false })
			local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 1000) })
			Fanout.FireAll(rt, ms, "hello")
			local bs = rt.Sched.BStream
			expect(bs.Count).toBe(1)
			expect(firstId(bs)).toBe(Fakes.SaltEncode(rt._Group.Ids, 3))
			expect(draining.Rel.Count).toBe(1)
			expect(firstId(draining.Rel)).toBe(3)
			for _, session in sessions do
				expect(session.Rel.Count).toBe(0)
			end
			expect(#Fakes.Called("Records.BroadcastWrap")).toBe(1)
		end
	)

	it(
		"the direct B path writes the general path's bRecords, staged copies, ordinals, stats and budget bytes",
		function()
			local function run(direct)
				local rt, ds = three()
				local draining = Fakes.Session(rt, Fakes.Player(), { Salt = 4, DrainComplete = false })
				if direct then
					-- Set the outbound mirror so Fanout.SendReady can pass.
					rt._UseOutbound = false
					rt.GroupKey = { Ids = rt._Group.Ids }
				end
				local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 1000) })
				local wraps = #Fakes.Called("Records.BroadcastWrap")
				-- Length fields of 1, 2 and 1 byte force the header estimate to shrink,
				-- grow and shrink again.
				for _, v in { "hello", string.rep("x", 70), "" } do
					expect(Fanout.FireAll(rt, ms, v)).toBeNil()
				end
				expect(#Fakes.Called("Records.BroadcastWrap") - wraps).toBe(if direct then 0 else 3)
				local bs, rel = rt.Sched.BStream, draining.Rel
				local plan = ms.SendPlan
				return {
					B = Fakes.Hex(bs.Buf, 0, bs.N),
					BEnds = table.move(bs.Ends, 1, bs.Count, 1, {}),
					Copies = Fakes.Hex(rel.Buf, 0, rel.N),
					CopyEnds = table.move(rel.Ends, 1, rel.Count, 1, {}),
					Ordinal = draining._BCopied,
					Appended = rt.Sched.BAppended,
					Sent = ms.Stats.Sent,
					BytesOut = ms.Stats.BytesOut,
					Window = { plan.BWindow, plan.BBytes },
					Depth = Stream.Depth(),
				}
			end
			local direct, general = run(true), run(false)
			expect(direct).toEqual(general)
			expect(direct.Ordinal).toBe(3)
			-- Each canonical record adds a 1-byte id and a 2-byte length to the string.
			expect(direct.BytesOut).toBe(3 * 3 + 5 + 70)
		end
	)

	it("honours Broadcast = Always / Never and puts Bulk on B", function()
		local rt, ds, sessions = three()
		local always = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Broadcast = "Always" })
		Fanout.FireAll(rt, always, 1)
		expect(rt.Sched.BStream.Count).toBe(1)
		local never =
			Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Broadcast = "Never", Codec = Fakes.Codec("bytes", 4000) })
		Fanout.FireAll(rt, never, "big")
		expect(sessions[1].Rel.Count).toBe(1)
		expect(rt.Sched.BStream.Count).toBe(1)
		local bulk = Fakes.Member(rt, { Define = ds, GlobalS2C = 130, Priority = "Bulk" })
		Fanout.FireAll(rt, bulk, 1)
		expect(rt.Sched.BStream.Count).toBe(2)
	end)

	it("puts unreliable records on V and latest records in the broadcast latest slots", function()
		local rt, ds = three()
		local unrel = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Delivery = "Unreliable" })
		local latest = Fakes.Member(rt, { Define = ds, GlobalS2C = 4, Delivery = "Latest" })
		Fanout.FireAll(rt, unrel, 1)
		Fanout.FireAll(rt, latest, 1)
		Fanout.FireAll(rt, latest, 2)
		expect(rt.Sched.VStream.Count).toBe(1)
		expect(Datagram.PendingCount(rt, rt.Sched.VLatest)).toBe(1)
	end)

	it("broadcasts each array chunk once, preserving every element, and an empty array as one record", function()
		for _, count in { 0, 3, 1000 } do
			local rt, ds = three()
			local codec = Fakes.Codec("u8")
			codec.Node = { Kind = "Array", MaxLength = 1000 }
			codec.Size = { MinSize = 1, MaxSize = 4002, Refs = 0 }
			local values = {}
			local encodes = 0
			codec.Encode = function(s, b, c, array)
				encodes += 1
				if c + #array > s.Cap then
					b = Fakes.Modules.Writer.Grow(s, c + #array, c)
				end
				for i, v in array do
					table.insert(values, v)
					buffer.writeu8(b, c + i - 1, v)
				end
				return b, c + #array, nil
			end
			local ms = Fakes.Member(rt, {
				Define = ds,
				GlobalS2C = 3,
				Delivery = "Unreliable",
				Chunk = true,
				Codec = codec,
			})
			local array = table.create(count)
			for i = 1, count do
				array[i] = i % 256
			end
			expect(Fanout.FireAll(rt, ms, array)).toBeNil()
			expect(values).toEqual(array)
			expect(rt.Sched.VStream.Count).toBe(encodes)
			expect(ms.Stats.Sent).toBe(encodes)
			expect(encodes).toBe(if count == 1000 then 5 else 1)
			expect(Stream.Depth()).toBe(0)
		end
	end)

	it("reports invalid chunked broadcast data through FireAll without routing to a player", function()
		local rt = Fakes.Runtime("Server", { Studio = true })
		local ms = Fakes.Member(rt, { GlobalS2C = 3, Delivery = "Unreliable", Chunk = true })
		local err = Fanout.FireAll(rt, ms, "invalid")
		expect(err).toContain(".FireAll: data: expected integer 0..255")
		expect(rt.Sched.VStream.Count).toBe(0)
		expect(Stream.Depth()).toBe(0)
	end)

	it("queues copies for sessions still loading (canonical ids)", function()
		local rt, ds, sessions = three()
		sessions[2].State = "Await"
		sessions[2].DrainComplete = false
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.FireAll(rt, ms, 1)
		expect(firstId(sessions[2].Rel)).toBe(3)
		expect(firstId(sessions[1].Rel)).toBe(Fakes.SaltEncode(sessions[1].IdsS2C, 3))
	end)
end)

describe("targeted fan-out", function()
	local function setup()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local players = {}
		for i = 1, 3 do
			local p = Fakes.Player()
			local session = Fakes.Session(rt, p, { Salt = i })
			Fakes.Ack(session, ds)
			players[i] = p
		end
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		return rt, ms, players
	end

	it("FireList delivers duplicates once and encodes once", function()
		local rt, ms, players = setup()
		local encodes = 0
		local encode = ms.Record.Payload.S2C.Encode
		ms.Record.Payload.S2C.Encode = function(...)
			encodes += 1
			return encode(...)
		end
		Fanout.FireList(rt, ms, { players[1], players[1], players[2] }, 1)
		expect(encodes).toBe(1)
		expect(rt.Sessions[players[1]].Rel.Count).toBe(1)
		expect(rt.Sessions[players[2]].Rel.Count).toBe(1)
		expect(rt.Sessions[players[3]].Rel.Count).toBe(0)
	end)

	it("FireExcept takes one player or a list and never uses the broadcast lane", function()
		local rt, ms, players = setup()
		ms.Record.Options.Broadcast = "Always"
		Fanout.FireExcept(rt, ms, players[1], 1)
		Fanout.FireExcept(rt, ms, { players[2], players[3] }, 2)
		expect(rt.Sessions[players[1]].Rel.Count).toBe(1)
		expect(rt.Sessions[players[2]].Rel.Count).toBe(1)
		expect(rt.Sessions[players[3]].Rel.Count).toBe(1)
		expect(rt.Sched.BStream.Count).toBe(0)
	end)

	it("FireFilter asks the predicate once per ready player", function()
		local rt, ms, players = setup()
		rt.Sessions[players[3]].ReadyFired = false
		local asked = {}
		Fanout.FireFilter(rt, ms, function(p)
			table.insert(asked, p)
			return p == players[2]
		end, 1)
		expect(#asked).toBe(2)
		expect(rt.Sessions[players[2]].Rel.Count).toBe(1)
		expect(rt.Sessions[players[1]].Rel.Count).toBe(0)
	end)

	it("FireGroup copies to the group's members", function()
		local rt, ms, players = setup()
		Fanout.FireGroup(rt, ms, { __Group = true, List = { players[3] } }, 1)
		expect(rt.Sessions[players[3]].Rel.Count).toBe(1)
		expect(Fanout.FireGroup(rt, ms, {}, 1)).never.toBeNil()
	end)
end)

describe("Fire (client)", function()
	it("sends with the salted C2S id once keyed and matched", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { Salt = 3 })
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 7 })
		Fanout.Fire(rt, ms, nil, 1)
		expect(firstId(cs.Rel)).toBe(Fakes.SaltEncode(cs.IdsC2S, 7))
	end)

	it("queues id-less bodies before the handshake and drops unreliable ones", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { State = "Hello" })
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 7 })
		local unrel = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 8, Delivery = "Unreliable" })
		Fanout.Fire(rt, ms, nil, 42)
		Fanout.Fire(rt, unrel, nil, 1)
		expect(cs.Startup.Count).toBe(1)
		expect(Fakes.Hex(cs.Startup.Buf, 0, cs.Startup.N)).toBe("2a")
		expect(unrel.Stats._Reasons.PreHandshake).toBe(1)
		cs.State = "Rejected"
		Fanout.Fire(rt, ms, nil, 1)
		expect(ms.Stats._Reasons.Rejected).toBe(1)
	end)

	it("drops locally once the per-event mirror bucket is empty (0.9x) and warns once in Studio", function()
		local rt = Fakes.Runtime("Client", { Studio = true })
		local cs = Fakes.ClientSession(rt)
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 7, RateLimit = { PerSecond = 10, Burst = 3 } })
		for i = 1, 5 do
			Fanout.Fire(rt, ms, nil, i)
		end
		expect(cs.Rel.Count).toBe(3)
		expect(ms.Stats._Reasons.RateLocal).toBe(2)
		local warns = Fakes.Called("Log.Emit")
		expect(#warns).toBe(1)
		expect(warns[1][4]).toBe(
			"Signet: "
				.. ms.FullName
				.. " fired faster than its RateLimit (10/s); extra fires are dropped. Raise RateLimit or fire less often."
		)
		expect(ms.RateBucket.Rate).toBe(9)
	end)

	it("charges a latest event's mirrors once per flush when its record leaves, never per Fire", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		local Bucket = Fakes.Modules.Bucket
		cs.Mirror = { Events = Bucket.New(600, 1000, rt.Clock.Now(), 0.9) }
		local ms = Fakes.Member(
			rt,
			{ Kind = "ToServer", GlobalC2S = 7, Delivery = "Latest", RateLimit = { PerSecond = 10, Burst = 1 } }
		)
		local plain = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 8, Delivery = "Unreliable" })
		-- Simulate RenderStepped sends. Each Fire replaces the slot without spending a
		-- token.
		for i = 1, 50 do
			Fanout.Fire(rt, ms, nil, i)
		end
		expect((ms.Stats._Reasons or {}).RateLocal).toBe(nil)
		expect(cs.Mirror.Events.Tokens).toBe(1000)
		local admit = function(member, undo)
			return Fanout.MirrorLatest(rt, member, undo)
		end
		local function flush()
			local sent = {}
			Datagram.Pack(rt, cs, 1, 954, function(payload, len)
				table.insert(sent, buffer.readstring(payload, 0, len))
			end, nil, admit)
			return sent
		end
		expect(flush()).toEqual({ "\7\50" })
		expect(cs.Mirror.Events.Tokens).toBe(999)
		Fanout.Fire(rt, ms, nil, 51)
		Fanout.Fire(rt, plain, nil, 1)
		-- With no member token left, Latest waits in its slot while the plain record
		-- leaves.
		expect(flush()).toEqual({ "\8\1" })
		expect(Datagram.PendingCount(rt, cs.Latest)).toBe(1)
		-- The plain record spends its token at Fire and gets no refund.
		expect(cs.Mirror.Events.Tokens).toBe(998)
		-- At 0.9 x 10 tokens per second, 0.2 seconds restores the member's token.
		Fakes.Advance(rt, 0.2)
		Fanout.Fire(rt, ms, nil, 52)
		expect(flush()).toEqual({ "\7\52" })
		expect(Datagram.PendingCount(rt, cs.Latest)).toBe(0)
	end)

	it(
		"a latest event the global mirror refuses keeps its member's token, and leaves with it once the mirror refills",
		function()
			local rt = Fakes.Runtime("Client")
			local cs = Fakes.ClientSession(rt)
			local Bucket = Fakes.Modules.Bucket
			cs.Mirror = { Events = Bucket.New(4, 5, rt.Clock.Now(), 1) }
			local ms = Fakes.Member(rt, {
				Kind = "ToServer",
				GlobalC2S = 7,
				Delivery = "Latest",
				Cost = 3,
				RateLimit = { PerSecond = 1, Burst = 2 },
			})
			expect(Fanout.MirrorLatest(rt, ms)).toBe(true)
			for _ = 1, 5 do
				expect(Fanout.MirrorLatest(rt, ms)).toBe(false)
			end
			expect({ cs.Mirror.Events.Tokens, ms.RateBucket.Tokens }).toEqual({ 2, 1 })
			Fakes.Advance(rt, 0.25)
			expect(Fanout.MirrorLatest(rt, ms)).toBe(true)
			expect(cs.Mirror.Events.Tokens).toBe(0)
		end
	)

	it("gives back a latest slot's mirror tokens when its record then finds no room in the datagram", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		local Bucket = Fakes.Modules.Bucket
		cs.Mirror = { Events = Bucket.New(600, 1000, rt.Clock.Now(), 0.9) }
		local rate = { PerSecond = 10, Burst = 2 }
		local a = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 7, Delivery = "Latest", RateLimit = rate })
		local b = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 8, Delivery = "Latest", RateLimit = rate })
		local admit = function(member, undo)
			return Fanout.MirrorLatest(rt, member, undo)
		end
		local function flush()
			local sent = {}
			-- Only one 2-byte record fits.
			Datagram.Pack(rt, cs, 1, 3, function(payload, len)
				table.insert(sent, buffer.readstring(payload, 0, len))
			end, nil, admit)
			return sent
		end
		Fanout.Fire(rt, a, nil, 1)
		Fanout.Fire(rt, b, nil, 2)
		-- In fire order, b passes admission but finds the datagram full. Both tokens
		-- must be refunded while b waits.
		expect(flush()).toEqual({ "\7\1" })
		expect(cs.Mirror.Events.Tokens).toBe(999)
		expect(b.RateBucket.Tokens).toBe(2)
		expect(Datagram.PendingCount(rt, cs.Latest)).toBe(1)
		Fanout.Fire(rt, a, nil, 3)
		expect(flush()).toEqual({ "\8\2" })
		expect(cs.Mirror.Events.Tokens).toBe(998)
		expect(a.RateBucket.Tokens).toBe(1)
		expect(flush()).toEqual({ "\7\3" })
		expect(cs.Mirror.Events.Tokens).toBe(997)
		expect(a.RateBucket.Tokens).toBe(0)
		expect(Datagram.PendingCount(rt, cs.Latest)).toBe(0)
	end)

	it("drops a send of a revoked define locally: an error in Studio, counted NotGranted live", function()
		for _, studio in { true, false } do
			local rt = Fakes.Runtime("Client", { Studio = studio })
			local cs = Fakes.ClientSession(rt)
			local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 7 })
			ms.Define._Revoked = true
			local err = Fanout.Fire(rt, ms, nil, 1)
			if studio then
				expect(err).toBe(Fanout.NotGranted(ms, "Fire"))
				expect((string.find(err, "is not granted to this client any more (Net.Server.Revoke)", 1, true))).never.toBeNil()
			else
				expect(err).toBe(nil)
			end
			expect(cs.Rel.Count).toBe(0)
			expect(ms.Stats._Reasons.NotGranted).toBe(1)
		end
	end)
end)
