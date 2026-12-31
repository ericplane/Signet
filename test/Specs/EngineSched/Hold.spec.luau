--!nonstrict
-- Check how reliable records wait for a handshake or a define and when those queues
-- drain, expire or release memory.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Hold = Fakes.Sched.Hold
local Flush = Fakes.Sched.Flush
local Fanout = Fakes.Sched.Fanout
local Rpc = Fakes.Sched.Rpc
local Stream = Fakes.Sched.Stream
local Const = Fakes.Const
local Stats = require(ReplicatedStorage.Packages.Signet.Features.Stats)

local charge = Fakes.Modules.PlayerState.Charge

Fakes.Hooks(JestGlobals)

local function encoded(rt, ms, value, id)
	local s = Stream.New()
	Stream.Append(s, ms.Record.Payload.S2C, id or ms.GlobalS2C or 0, Const.Prio.Normal, ms, rt.Frame, value)
	return s
end

local function hex(b, at, len)
	return (
		string.gsub(buffer.readstring(b, at, len), ".", function(c)
			return string.format("%02x", string.byte(c))
		end)
	)
end

local function beat(rt)
	Fakes.Advance(rt, 1 / 60)
	Flush.Heartbeat(rt, 1 / 60)
end

describe("server startup FIFO", function()
	it("drops a record past 4,096 records and counts it per definition, never the whole queue", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session, ps = Fakes.Session(rt, player, { State = "Await", DrainComplete = false })
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		local record = encoded(rt, ms, 1)
		for _ = 1, 4096 do
			expect(Hold.ServerQueue(rt, session, ms, record, 1)).toBe(true)
		end
		expect(Hold.ServerQueue(rt, session, ms, record, 1)).toBe(false)
		expect(session.Rel.Count).toBe(4096)
		expect(ps.StartupDropped).toBe(1)
		expect(Stats.PlayerSnapshot(rt, player).StartupDroppedByDefinition).toEqual({ [ms.FullName] = 1 })
		expect(rt.Stats.Security.StartupOverflow).toBe(1)
	end)

	it("caps the Bulk records that wait for a session at 4 MB, apart from the others", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player(), { State = "Keyx", DrainComplete = false })
		session.Bulk = Stream.New()
		local ms = Fakes.Member(rt, { GlobalS2C = 3, Priority = "Bulk", Codec = Fakes.Codec("bytes", 60000) })
		local record = encoded(rt, ms, string.rep("x", 50000))
		local fit = 4194304 // record.N
		for i = 1, fit + 1 do
			expect({ i, Hold.ServerQueue(rt, session, ms, record, 1) }).toEqual({ i, i <= fit })
		end
		expect({ session.Bulk.Count, session.Rel.Count, ps.StartupDropped }).toEqual({ fit, 0, 1 })
	end)

	it("caps the startup FIFO at 1 MB", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player(), { State = "Keyx", DrainComplete = false })
		local ms = Fakes.Member(rt, { GlobalS2C = 3, Codec = Fakes.Codec("bytes", 60000) })
		local record = encoded(rt, ms, string.rep("x", 50000))
		local accepted = 0
		for _ = 1, 30 do
			if Hold.ServerQueue(rt, session, ms, record, 1) then
				accepted += 1
			end
		end
		expect(accepted).toBe(20)
		expect(ps.StartupDropped).toBe(10)
	end)

	it("keeps pre-Ready Bulk records in the bulk FIFO (canonical ids, salted on send)", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player, { State = "Await", DrainComplete = false, Salt = 4 })
		local ds = Fakes.Define(rt)
		Fakes.Ack(session, ds)
		local bulk = Fakes.Member(rt, { Define = ds, GlobalS2C = 140, Priority = "Bulk" })
		Fanout.Fire(rt, bulk, player, 9)
		expect(session.Bulk.Count).toBe(1)
		expect(session._BulkCanon).toBe(1)
		session.State = "Est"
		beat(rt)
		beat(rt)
		local salted = Fakes.SaltEncode(session.IdsS2C, 140)
		local found = false
		for _, call in Fakes.Fired(rt, "R") do
			local records = Fakes.Records(call.Frame, { [salted] = 1 })
			for _, r in records do
				if r.Id == salted and r.Body == "\9" then
					found = true
				end
			end
		end
		expect(found).toBe(true)
		expect(session.Bulk.Count).toBe(0)
	end)
end)

describe("server hold queues", function()
	it("caps a define's queue at 256 records", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		local record = encoded(rt, ms, 1)
		for _ = 1, 257 do
			Hold.ServerQueue(rt, session, ms, record, 1)
		end
		expect(ps.Holds[ms.Define].Records.Count).toBe(256)
		expect(ms.Stats._Reasons.Held).toBe(1)
		expect(rt.Stats.Security.HoldOverflow).toBe(1)
	end)

	it("a record over the player's MemoryCeiling is dropped, counted once and charged to nobody", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		local record = encoded(rt, ms, 1)
		Fakes.Set("PlayerState.Charge", charge)
		ps.Memory = rt.Config.Server.MemoryCeiling - record.N + 1
		expect(Hold.ServerQueue(rt, session, ms, record, 1)).toBe(false)
		expect(rt.Stats.Security.MemoryCeilingHits).toBe(1)
		expect(ms.Stats._Reasons.Held).toBe(1)
		expect(ps.HoldBytes).toBe(0)
		ps.Memory -= 1
		expect(Hold.ServerQueue(rt, session, ms, record, 1)).toBe(true)
		expect(ps.Memory).toBe(rt.Config.Server.MemoryCeiling)
		expect(ps.HoldBytes).toBe(record.N)
	end)

	it("keeps <= 256 KB per player by evicting the oldest define's queue", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player())
		local codec = Fakes.Codec("bytes", 60000)
		local members = {}
		for i = 1, 6 do
			members[i] = Fakes.Member(rt, { GlobalS2C = 10 + i, Codec = codec })
		end
		for i = 1, 6 do
			Fakes.Advance(rt, 1)
			local record = encoded(rt, members[i], string.rep("h", 50000))
			Hold.ServerQueue(rt, session, members[i], record, 1)
		end
		expect(ps.HoldBytes <= 262144).toBe(true)
		expect(ps.Holds[members[1].Define]).toBeNil()
		expect(ps.Holds[members[6].Define]).never.toBeNil()
		expect(members[1].Stats._Reasons.Held).toBe(1)
		expect(ps.Memory).toBe(ps.HoldBytes)
	end)

	it("never evicts a queue that is being sent: the new record is dropped instead", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player())
		local codec = Fakes.Codec("bytes", 60000)
		local members = {}
		for i = 1, 6 do
			members[i] = Fakes.Member(rt, { GlobalS2C = 10 + i, Codec = codec })
			local record = encoded(rt, members[i], string.rep("h", 50000))
			expect(Hold.ServerQueue(rt, session, members[i], record, 1)).toBe(i < 6)
			Fakes.Ack(session, members[i].Define)
			if i < 6 then
				Hold.OnAck(rt, session, members[i].Define)
			end
		end
		for i = 1, 5 do
			expect(ps.Holds[members[i].Define].Records.Count).toBe(1)
		end
		expect(members[6].Stats._Reasons.Held).toBe(1)
		expect(rt.Stats.Security.HoldOverflow).toBe(1)
	end)

	it("drops a record of a define the client does not require, or lost, with that reason", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Hold.ServerQueue(rt, session, ms, encoded(rt, ms, 1), 1)
		session.NotRequired[ms.Define] = true
		expect(Hold.ServerQueue(rt, session, ms, encoded(rt, ms, 2), 1)).toBe(false)
		session.RevokedAt[ms.Define] = 1
		expect(Hold.ServerQueue(rt, session, ms, encoded(rt, ms, 3), 1)).toBe(false)
		-- The next expiry check must also drop the record already waiting for this
		-- define.
		Hold.Expire(rt, rt.Clock.Now())
		expect({ next(ps.Holds), ps.Memory, rt.Stats.Security.HoldExpired }).toEqual({ nil, 0, 1 })
		expect(ms.Stats._Reasons).toEqual({ NotRequired = 1, NotGranted = 1, HoldExpired = 1 })
	end)

	it("discards records of a mismatched define and of defines the player cannot see", function()
		local rt = Fakes.Runtime("Server")
		local session, ps = Fakes.Session(rt, Fakes.Player())
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		local slot = Fakes.Ack(session, ms.Define)
		session.Acks[slot] = 1
		expect(Hold.ServerQueue(rt, session, ms, encoded(rt, ms, 1), 1)).toBe(false)
		local other = Fakes.Member(rt, { GlobalS2C = 4 })
		Fakes.Set("Registry.Visible", function()
			return false
		end)
		expect(Hold.ServerQueue(rt, session, other, encoded(rt, other, 1), 1)).toBe(false)
		expect(next(ps.Holds)).toBeNil()
		-- Count a mismatch as NotRequired and a missing grant as NotGranted.
		expect(ms.Stats._Reasons.NotRequired).toBe(1)
		expect(other.Stats._Reasons.NotGranted).toBe(1)
	end)

	it("stages queueable B-lane records for draining sessions and unacked holds only", function()
		local rt = Fakes.Runtime("Server")
		local ds = Fakes.Define(rt)
		local draining = Fakes.Session(rt, Fakes.Player(), { State = "Await", DrainComplete = false })
		local unacked, psU = Fakes.Session(rt, Fakes.Player())
		local acked = Fakes.Session(rt, Fakes.Player())
		Fakes.Ack(acked, ds)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3, Codec = Fakes.Codec("bytes", 1000) })
		Fanout.FireAll(rt, ms, "snapshot")
		expect(draining.Rel.Count).toBe(1)
		expect((Fakes.ReadVar(draining.Rel.Buf, 0))).toBe(3)
		expect(psU.Holds[ds].Records.Count).toBe(1)
		expect(acked.Rel.Count).toBe(0)
		local _ = unacked
	end)

	it("a late ACK drains the hold queue in order ahead of newer records, then writes LIVE", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session, ps = Fakes.Session(rt, player)
		local ds = Fakes.Define(rt)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		Fanout.Fire(rt, ms, player, 2)
		expect(ps.Holds[ds].Records.Count).toBe(2)
		local slot = Fakes.Ack(session, ds)
		Hold.OnAck(rt, session, ds)
		-- Until the drain finishes, a new record must queue behind the held ones.
		Fanout.Fire(rt, ms, player, 3)
		expect(ps.Holds[ds].Records.Count).toBe(3)
		rt._Group.Tx.B.Seq = 12
		beat(rt)
		local records = Fakes.Records(Fakes.Fired(rt, "R")[1].Frame, { [3] = 1 })
		expect(records[1].Body).toBe("\1")
		expect(records[2].Body).toBe("\2")
		expect(records[3].Body).toBe("\3")
		expect(records[4].Type).toBe(Const.Ctrl.Live)
		expect(records[4].Slot).toBe(slot)
		expect(records[4].BSeq).toBe(12)
		expect(ps.Holds[ds]).toBeNil()
		expect(ps.HoldBytes).toBe(0)
		expect(ps.Memory).toBe(0)
		local marked = Fakes.Called("Values.MarkPlayer")
		expect(marked[1][3]).toBe(ds)
		-- After acknowledgement and drain, new records go straight to Rel.
		Fanout.Fire(rt, ms, player, 4)
		expect(session.Rel.Count).toBe(1)
	end)

	it("writes LIVE right after the drain-completing REKEY for defines acked during the drain", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player, { DrainComplete = false })
		local ds = Fakes.Define(rt)
		local slot = Fakes.Ack(session, ds)
		Hold.OnAck(rt, session, ds)
		beat(rt)
		local records = Fakes.Records(Fakes.Fired(rt, "R")[1].Frame, {})
		expect(records[1].Type).toBe(Const.Ctrl.Rekey)
		expect(records[2].Type).toBe(Const.Ctrl.Live)
		expect(records[2].Slot).toBe(slot)
	end)

	it("an ACK that comes while new keys are drained sends the held records after REKEY, then LIVE", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session, ps = Fakes.Session(rt, player)
		local ds = Fakes.Define(rt)
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		session.DrainComplete = false
		local slot = Fakes.Ack(session, ds)
		Hold.OnAck(rt, session, ds)
		expect(ps.Holds[ds].Records.Count).toBe(1)
		beat(rt)
		beat(rt)
		local order = {}
		for _, call in Fakes.Fired(rt, "R") do
			for _, r in Fakes.Records(call.Frame, { [3] = 1 }) do
				table.insert(order, if r.Id == 0 then r.Type else r.Body)
				expect(r.Type ~= Const.Ctrl.Live or r.Slot == slot).toBe(true)
			end
		end
		expect(order).toEqual({ Const.Ctrl.Rekey, "\1", Const.Ctrl.Live })
		expect(ps.Holds[ds]).toBeNil()
	end)

	it("marks a define NotRequired 30 s after Est without an ACK and drops its hold", function()
		local rt = Fakes.Runtime("Server", { Studio = true })
		local player = Fakes.Player()
		local session, ps = Fakes.Session(rt, player, { EstAt = rt.Clock.Now() })
		local ds = Fakes.Define(rt)
		session.Manifest[1] = ds
		session.SlotOf[ds] = 1
		local ms = Fakes.Member(rt, { Define = ds, GlobalS2C = 3 })
		Fanout.Fire(rt, ms, player, 1)
		Hold.Expire(rt, rt.Clock.Now() + 10)
		expect(session.NotRequired[ds]).toBeNil()
		Hold.Expire(rt, rt.Clock.Now() + 31)
		expect(session.NotRequired[ds]).toBe(true)
		expect(ps.Holds[ds]).toBeNil()
		expect(ms.Stats._Reasons.HoldExpired).toBe(1)
		expect(rt.Stats.Security.HoldExpired).toBe(1)
		expect(Fakes.Called("Log.Once")[1][3]).toBe("DEFINE_NOT_REQUIRED_BY_CLIENT")
		Fanout.Fire(rt, ms, player, 2)
		expect(ms.Stats._Reasons.NotRequired).toBe(1)
		-- A later ACK makes the define available again.
		session.Acks[1] = 0
		Hold.OnAck(rt, session, ds)
		expect(session.NotRequired[ds]).toBeNil()
	end)

	it("PlayerRemoving releases every hold and its memory", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session, ps = Fakes.Session(rt, player)
		local ms = Fakes.Member(rt, { GlobalS2C = 3 })
		Hold.ServerQueue(rt, session, ms, encoded(rt, ms, 1), 1)
		expect(ps.Memory > 0).toBe(true)
		Hold.PlayerRemoving(rt, player)
		expect(next(ps.Holds)).toBeNil()
		expect(ps.Memory).toBe(0)
		expect(ps.HoldBytes).toBe(0)
	end)
end)

describe("the reliable emitter", function()
	it("leaves room for a FRAG chunk's 3-byte length in a 64 KB frame, under a 4-byte total too", function()
		local rt = Fakes.Runtime("Server")
		local src = Stream.New()
		-- At 2^21 bytes or more the FRAG total needs 4 bytes.
		local total = 2200000
		Stream.AppendRaw(src, buffer.create(total), 0, total, nil, 0, Const.Prio.Normal, nil, rt.Frame)
		local room = 65536 - 6
		local dst = Stream.New()
		local n, finished = Hold.EmitRecord(rt, dst, src, 1, room, nil, Const.Wire.RefsS2C, room)
		expect(finished).toBe(false)
		-- The 10-byte header (3 + 4 + 3) and 65,520-byte chunk fill the frame exactly.
		expect(n).toBe(room)
		expect(dst.N).toBe(room)
		expect(src.HeadOff).toBe(65520)
		-- A 16 KB frame still uses 2-byte chunk lengths and reserves 9 bytes for the
		-- header.
		local small = Stream.New()
		n, finished = Hold.EmitRecord(rt, small, src, 1, 16384 - 6, nil, Const.Wire.RefsS2C, 16384 - 6)
		expect(finished).toBe(false)
		expect(n).toBe(3 + 2 + (16384 - 6 - 9))
	end)

	it("never leaves a bucket of a few bytes short, the last chunk's ref count included", function()
		local rt = Fakes.Runtime("Server")
		for total = 20, 40 do
			for room = 8, 12 do
				local src = Stream.New()
				Stream.AppendRaw(src, buffer.create(total), 0, total, { "ref" }, 1, Const.Prio.Normal, nil, rt.Frame)
				local refs, finished = 0, false
				while not finished do
					local dst, n = Stream.New(), nil
					n, finished = Hold.EmitRecord(rt, dst, src, 1, room, nil, Const.Wire.RefsS2C, room)
					expect(n > 0 and n <= room).toBe(true)
					refs += dst.RefCommitted
				end
				expect(refs).toBe(1)
			end
		end
	end)
end)

describe("client queues", function()
	it("shares 128 events between the startup and hold queues", function()
		local rt = Fakes.Runtime("Client", { Studio = true })
		local cs = Fakes.ClientSession(rt, { State = "Ready" })
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 3 })
		local record = encoded(rt, ms, 1, 0)
		ms.Define.Acked = false -- hold until the define becomes visible
		for _ = 1, 100 do
			Hold.ClientQueue(rt, ms, record, 1)
		end
		cs.State = "Hello" -- server requests fresh keys
		for _ = 1, 30 do
			Hold.ClientQueue(rt, ms, record, 1)
		end
		expect(cs.Hold.Count).toBe(100)
		expect(cs.Startup.Count).toBe(28)
		expect(ms.Stats._Reasons.StartupOverflow).toBe(2)
		expect(#Fakes.Called("Log.Emit")).toBe(1)
	end)

	it("keep the order of a record queued between the new keys and the flush that drains the startup queue", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { State = "Hello" })
		local ms = Fakes.Member(rt, { Define = Fakes.Define(rt, { Acked = false }), Kind = "ToServer", GlobalC2S = 3 })
		Hold.ClientQueue(rt, ms, encoded(rt, ms, 1, 0), 1)
		cs.State = "Keyed"
		Hold.ClientQueue(rt, ms, encoded(rt, ms, 2, 0), 1)
		expect({ cs.Startup.Count, cs.Hold.Count }).toEqual({ 2, 0 })
		Hold.ClientDrain(rt, 16000)
		expect(buffer.readstring(cs.Hold.Buf, 0, cs.Hold.N)).toBe("\1\2")
		-- With no older record waiting, the next record can enter the hold queue
		-- immediately.
		Hold.ClientQueue(rt, ms, encoded(rt, ms, 3, 0), 1)
		expect({ cs.Startup.Count >= cs.Startup.Head, cs.Hold.Count }).toEqual({ false, 3 })
	end)

	it("find an old event gone that no Heartbeat has looked at (the first moments after a freeze)", function()
		for _, next in { "grant", "send", "new keys" } do
			local rt = Fakes.Runtime("Client")
			local cs = Fakes.ClientSession(rt, { State = "Ready" })
			local ds = Fakes.Define(rt, { Acked = false })
			local ms = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 3 })
			Hold.ClientQueue(rt, ms, encoded(rt, ms, 1, 0), 1)
			Fakes.Advance(rt, 20)
			Hold.ClientQueue(rt, ms, encoded(rt, ms, 2, 0), 1)
			Fakes.Advance(rt, 11)
			local queue, left = nil, "\2"
			if next == "grant" then
				ds.Acked = true
				Hold.ClientRelease(rt, ds)
				queue, left = cs.Rel, string.char(Fakes.SaltEncode(cs.IdsC2S, 3)) .. "\2"
			elseif next == "send" then
				Hold.ClientQueue(rt, ms, encoded(rt, ms, 3, 0), 1)
				queue, left = cs.Hold, "\2\3"
			else
				Hold.ClientRekeyed(rt)
				queue = cs.Startup
			end
			expect((buffer.readstring(queue.Buf, 0, queue.N))).toBe(left)
			expect(rt.Stats.Security.HoldExpired).toBe(1)
			expect(ms.Stats._Reasons.HoldExpired).toBe(1)
		end
	end)

	it("find it gone in the startup queue too, where new keys put it until the next flush", function()
		for _, next in { "grant", "send" } do
			local rt = Fakes.Runtime("Client")
			local cs = Fakes.ClientSession(rt, { State = "Ready" })
			local ds = Fakes.Define(rt, { Acked = false })
			local ms = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 3 })
			for _ = 1, 128 do
				expect(Hold.ClientQueue(rt, ms, encoded(rt, ms, 1, 0), 1)).toBe(true)
			end
			Fakes.Advance(rt, 29)
			Hold.ClientRekeyed(rt)
			Fakes.Advance(rt, 2)
			if next == "grant" then
				ds.Acked = true
				Hold.ClientRelease(rt, ds)
			else
				-- Expiring the original 128 records frees space in a full queue.
				expect(Hold.ClientQueue(rt, ms, encoded(rt, ms, 2, 0), 1)).toBe(true)
			end
			Hold.ClientDrain(rt, 16000)
			expect(rt.Stats.Security.HoldExpired).toBe(128)
			expect(cs.Rel.Count).toBe(0)
			expect((buffer.readstring(cs.Hold.Buf, 0, cs.Hold.N))).toBe(if next == "send" then "\2" else "")
		end
	end)

	it("moves the startup queue in front of Rel with salted ids; unmatched records go to the hold", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { State = "Hello", Salt = 6 })
		local ds = Fakes.Define(rt)
		local other = Fakes.Define(rt, { Acked = false })
		local ms = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 3 })
		local held = Fakes.Member(rt, { Define = other, Kind = "ToServer", GlobalC2S = 4 })
		Fanout.Fire(rt, ms, nil, 1)
		Fanout.Fire(rt, held, nil, 2)
		cs.State = "Keyed"
		Fanout.Fire(rt, ms, nil, 3)
		Hold.ClientDrain(rt, 16000)
		local salted = Fakes.SaltEncode(cs.IdsC2S, 3)
		local records = Fakes.Records(buffer.fromstring(buffer.readstring(cs.Rel.Buf, 0, cs.Rel.N)), { [salted] = 1 })
		expect(#records).toBe(2)
		expect(records[1].Body).toBe("\1")
		expect(records[2].Body).toBe("\3")
		expect(cs.Hold.Count).toBe(1)
		-- Simulate DEFINES making the other define visible.
		other.Acked = true
		Hold.ClientRelease(rt, other)
		expect(cs.Hold.Count).toBe(0)
		expect(cs.Rel.Count).toBe(3)
	end)

	it("releases one define's records in order and keeps the others', in theirs", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt)
		local members = {}
		for i = 1, 2 do
			local ds = Fakes.Define(rt, { Acked = false })
			members[i] = Fakes.Member(rt, { Define = ds, Kind = "ToServer", GlobalC2S = 2 + i })
		end
		for value = 1, 6 do
			Fanout.Fire(rt, members[value % 2 + 1], nil, value)
		end
		local born = table.clone(cs.Hold.Born)
		Fakes.Advance(rt, 1)
		members[1].Define.Acked = true
		Hold.ClientRelease(rt, members[1].Define)
		expect(hex(cs.Rel.Buf, 0, cs.Rel.N)).toBe("030203040306")
		expect(hex(cs.Hold.Buf, 0, cs.Hold.N)).toBe("010305")
		-- Moving records must preserve when each starts waiting.
		expect({ cs.Hold.Count, cs.Hold.Born[1] }).toEqual({ 3, born[1] })
		members[2].Define.Acked = true
		Hold.ClientRelease(rt, members[2].Define)
		expect(hex(cs.Rel.Buf, 6, cs.Rel.N - 6)).toBe("040104030405")
	end)

	it("sends no call whose caller is gone, out of either queue, and starts the wait of a held one", function()
		for _, state in { "Ready", "Hello" } do
			local rt = Fakes.Runtime("Client")
			local cs = Fakes.ClientSession(rt, { State = state })
			local ds = Fakes.Define(rt, { Acked = false })
			local ms = Fakes.Member(rt, { Define = ds, Kind = "Call", GlobalC2S = 3 })
			for value = 1, 3 do
				task.spawn(Rpc.Invoke, rt, ms, nil, nil, value)
			end
			local corrs = {}
			for corr in cs.RpcOut do
				table.insert(corrs, corr)
			end
			table.sort(corrs)
			expect(#corrs).toBe(3)
			cs.RpcOut[corrs[2]] = nil
			if state == "Hello" then
				expect(cs.Startup.Count).toBe(3)
				cs.State = "Ready"
				Hold.ClientDrain(rt, 16000)
				expect({ cs.Hold.Count, cs.RpcOut[corrs[1]]._Hold }).toEqual({ 2, true })
			end
			ds.Acked = true
			Hold.ClientRelease(rt, ds)
			-- Ids from 128 onwards take two bytes.
			local sent = string.format("03%02x010103%02x0103", corrs[1], corrs[3])
			expect(hex(cs.Rel.Buf, 0, cs.Rel.N)).toBe(sent)
			expect(cs.RpcOut[corrs[1]].Queued).toBe(false)
		end
	end)

	it("puts the startup queue behind a record that is on its way in pieces", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { State = "Hello" })
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 3 })
		Fanout.Fire(rt, ms, nil, 1)
		local large = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 4, Codec = Fakes.Codec("bytes", 60000) })
		Stream.CopyRecord(encoded(rt, large, string.rep("x", 1000), 4), 1, cs.Rel, nil, rt.Frame)
		cs.Rel.HeadOff = 500
		cs.State = "Keyed"
		Hold.ClientDrain(rt, 16000)
		expect({ cs.Rel.Count, cs.Rel.HeadOff }).toEqual({ 2, 500 })
		expect({ cs.Rel.Member[1] == large, cs.Rel.Member[2] == ms }).toEqual({ true, true })
		expect(hex(cs.Rel.Buf, cs.Rel.N - 2, 2)).toBe("0301")
	end)

	it("drops and counts the startup queue after a Reject", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { State = "Hello" })
		local ms = Fakes.Member(rt, { Kind = "ToServer", GlobalC2S = 3 })
		Fanout.Fire(rt, ms, nil, 1)
		cs.State = "Rejected"
		Hold.ClientDrain(rt, 0)
		expect(cs.Startup.Count).toBe(0)
		expect(ms.Stats._Reasons.Rejected).toBe(1)
		expect(Hold.ClientQueue(rt, ms, encoded(rt, ms, 1, 0), 1)).toBe(false)
		expect(ms.Stats._Reasons.Rejected).toBe(2)
	end)
end)
