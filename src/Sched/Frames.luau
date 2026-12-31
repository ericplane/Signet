--!native
--!optimize 2
--!strict
-- Frames assembles control and reliable records for both flushers and checks whether
-- an entire stream fits in one frame.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Signal = require(script.Parent.Parent.Core.Signal)
local Stats = require(script.Parent.Parent.Features.Stats)
local Bucket = require(script.Parent.Parent.Gate.Bucket)
local Stream = require(script.Parent.Stream)
local Writer = require(script.Parent.Parent.Codec.Writer)
local Hold = require(script.Parent.Hold)
local Fanout = require(script.Parent.Fanout)

type Runtime = Shapes.Runtime
type Stream = Shapes.Stream
type ServerSession = Shapes.ServerSession

local PRIO_LOW = Const.Prio.Low
local BATCH_MAX = Const.Wire.BatchMax
local readu8, writeu8 = buffer.readu8, buffer.writeu8

local Frames = {}

--- Drops the Low priority record at the head once it has waited longer than
--- LowMaxAge.
function Frames.ShedLow(rt: Runtime, s: Stream, k: number, now: number, player: Shapes.PlayerRef?): boolean
	if now - s.Born[k] <= rt.Config.Server.LowMaxAge then
		return false
	end
	rt.Stats.Security.LowShed += 1
	local ms = s.Member[k]
	if ms ~= nil then
		Stats.Drop(rt, ms, Const.Drop.LowShed, player)
	end
	Stream.Consume(s, k)
	return true
end
local shedLow = Frames.ShedLow

function Frames.Traceback(message: any): string
	return debug.traceback(Signal.Text(message), 2)
end

-- A CallClient reply uses the response codec's heap charge.
local function heapCharge(ms: any): number
	if ms == nil then
		return 0
	end
	local record = ms.Record
	local codec = if record.Kind == "CallClient" then record.Response.C2S else record.Payload.C2S or record.Request.C2S
	return if codec then codec.HeapCharge else 0
end
Frames.HeapCharge = heapCharge

--- Copies consecutive whole records of one member while they fit the frame limits.
function Frames.CopyRunMany(rt: Runtime, src: Stream, k: number, last: number, room: number): (number, number)
	local dst: Stream, run: Stream.Run, frame = rt.Sched.Pay, rt.Sched.Run, rt.Frame
	local ends, members, refEnds, gens = src.Ends, src.Member, src.RefEnds, src.Gen
	local start = if k == 1 then 0 else ends[k - 1]
	local first, ms, r0 = start, members[k], if k == 1 then 0 else refEnds[k - 1]
	local sb, b, prios, c, cap = src.Buf, dst.Buf, src.Prio, dst.N, dst.Cap
	local dEnds, dRefEnds, dPrio, dBorn, dMember, dGen = dst.Ends, dst.RefEnds, dst.Prio, dst.Born, dst.Member, dst.Gen
	local refs, kk, kk0 = dst.RefCommitted, dst.Count, dst.Count
	local n, at, id1, id2, countAt = if run.Last == kk then run.N else 0, run.At, run.Id, run.Id2, run.CountAt
	for i = k, last do
		local from, len = start, ends[i] - start
		if members[i] ~= ms or refEnds[i] ~= r0 or gens[i] ~= 0 or len > room then
			break
		end
		room, start = room - len, start + len
		if c + 1 + len > cap then
			b = Writer.Grow(dst, c + 1 + len, c)
			cap = dst.Cap
		end
		local id = readu8(sb, from)
		kk += 1
		if n > 0 and id == id1 and (id < 0x80 or readu8(sb, from + 1) == id2) then
			n += 1
			local skip = if id < 0x80 then 1 else 2
			if countAt == 0 and n == (if skip == 1 then 5 else 3) then
				dst.N, dst.Count, run.N, run.At, run.Id, run.Id2 = c, kk - 1, n - 1, at, id1, id2
				c = Stream.Fold(dst, b, run, skip)
				countAt = run.CountAt
			end
			if countAt > 0 then
				-- The batch count needs only one write when the run ends, including
				-- at the end of the loop.
				from, len = from + skip, len - skip
				if n == BATCH_MAX then
					writeu8(b, countAt, n)
					n = 0
				end
			end
		else
			if countAt > 0 and n > 0 then
				writeu8(b, countAt, n)
			end
			n, at, id1, countAt = if id == 0 then 0 else 1, c, id, 0
			id2 = if id >= 0x80 then readu8(sb, from + 1) else id2
		end
		buffer.copy(b, c, sb, from, len)
		c += len
		dEnds[kk], dRefEnds[kk], dBorn[kk] = c, refs, frame
		dPrio[kk], dMember[kk], dGen[kk] = prios[i], ms, 0
	end
	if countAt > 0 and n > 0 then
		writeu8(b, countAt, n)
	end
	dst.N, dst.Hwm, dst.RefN, dst.Count = c, math.max(dst.Hwm, c), refs, kk
	run.N, run.At, run.Id, run.Id2, run.CountAt, run.Last = n, at, id1, id2, countAt, kk
	return kk - kk0, start - first
end

-- Prepay heap for the run and refund uncopied records. Whole-byte charges match
-- individual debits only when the bucket has no gap credit.
local function takeRun(
	rt: Runtime,
	s: Stream,
	k: number,
	room: number,
	maxRefs: number,
	now: number,
	heap: Shapes.Bucket?,
	left: number
): (number, number)
	local pay: Stream = rt.Sched.Pay
	local run = rt.Sched.Run
	local ends, last = s.Ends, math.min(s.Count, k + left - 1)
	if
		not run.On
		or last < k
		or ends[k] - (if k == 1 then 0 else ends[k - 1]) > room
		or pay.RefCommitted > maxRefs
		or (heap ~= nil and heap.Credit > 0)
		or Stream.Encoding() ~= 0
	then
		return 0, 0
	end
	local charge = if heap ~= nil then heapCharge(s.Member[k]) else 0
	if charge > 0 then
		last = math.min(last, k - 1 + Bucket.Available(heap :: Shapes.Bucket, now) // charge)
		if last < k then
			return 0, 0
		elseif not Bucket.Take(heap :: Shapes.Bucket, charge * (last - k + 1), now) then
			return -1, 0
		end
	end
	local m, bytes = Frames.CopyRunMany(rt, s, k, last, room)
	if charge > 0 and m <= last - k then
		Bucket.Refund(heap :: Shapes.Bucket, charge * (last - k + 1 - m))
	end
	Stream.Consume(s, k + m - 1)
	return m, bytes
end
Frames.TakeRun = takeRun

--- Salts canonical ids at emission and holds records for unacknowledged defines.
--- Every record or fragment counts towards the client's event cap, including replies.
function Frames.DrainReliable(
	rt: Runtime,
	s: Stream,
	room: number,
	frameMax: number,
	maxRefs: number,
	now: number,
	session: ServerSession?,
	translateUpTo: number,
	heap: Shapes.Bucket?,
	maxEvents: number?
): number
	local pay: Stream = rt.Sched.Pay
	local server = rt.Realm == "Server"
	local written = 0
	local events = 0
	local runs = true
	while s.Head <= s.Count do
		local k = s.Head
		local start = if k == 1 then 0 else s.Ends[k - 1]
		local fresh = s.HeadOff <= start
		local ms = s.Member[k]
		if
			runs
			and fresh
			and ms ~= nil
			and s.Member[k + 1] == ms
			and s.RefEnds[k + 1] == s.HeadRef
			and s.Gen[k] == 0
			and s.Gen[k + 1] == 0
			and not (server and (k <= translateUpTo or s.Prio[k] == PRIO_LOW))
			and (heap == nil or heap.Tokens >= 2 * heapCharge(ms))
		then
			local left = if maxEvents ~= nil then maxEvents - events else math.huge
			local m, bytes = Frames.TakeRun(rt, s, k, room - written, maxRefs, now, heap, left)
			if m > 0 then
				written += bytes
				events += m
				continue
			elseif m < 0 then
				runs = false
			end
		end
		if maxEvents ~= nil and events >= maxEvents then
			break
		end
		if
			fresh
			and server
			and s.Prio[k] == PRIO_LOW
			and shedLow(rt, s, k, now, if session then session.Player else nil)
		then
			continue
		end
		local ids: Shapes.SaltTables? = nil
		if session ~= nil and k <= translateUpTo then
			if fresh and ms ~= nil and not Fanout.Acked(rt, session, ms.Define) then
				Hold.ServerQueue(rt, session, ms, s, k)
				Stream.Consume(s, k)
				continue
			end
			ids = session.IdsS2C
		end
		local charged = 0
		if heap ~= nil and fresh and ms ~= nil then
			local charge = heapCharge(ms)
			if charge > 0 then
				if not Bucket.Take(heap, charge, now) then
					-- A schema's maximum can exceed the whole mirror. Let a full
					-- bucket pay for one record and carry the excess as debt up to
					-- the server's limit.
					if charge <= heap.Cap or not Bucket.Take(heap, heap.Cap, now) then
						break
					end
					heap.Tokens = math.max(-heap.Cap, heap.Tokens - (charge - heap.Cap))
				end
				charged = charge
			end
		end
		local n, finished = Hold.EmitRecord(rt, pay, s, k, room - written, ids, maxRefs, frameMax)
		if n == 0 then
			if charged > 0 then
				-- A record that sends no bytes owes no heap charge.
				Bucket.Refund(heap :: Shapes.Bucket, charged)
			end
			if not finished then
				break
			end
			Stream.Consume(s, k)
			continue
		end
		written += n
		events += 1
		if not finished then
			break
		end
		Stream.Consume(s, k)
	end
	return written
end

--- Returns the pending byte range and ref offset only when the stream can go straight
--- into one frame within the byte, ref and generic limits.
function Frames.Whole(
	rt: Runtime,
	s: Stream,
	room: number,
	maxRefs: number,
	batch: boolean,
	lowMaxAge: number?,
	now: number
): (number?, number, number)
	local head, count, ends = s.Head, s.Count, s.Ends
	local start = if head == 1 then 0 else ends[head - 1]
	local stop = ends[count]
	if s.HeadOff > start or stop ~= s.N then
		return nil, 0, 0
	end
	local len = stop - start
	local refFrom = if head == 1 then 0 else s.RefEnds[head - 1]
	if len > room or s.RefCommitted - refFrom > maxRefs then
		return nil, 0, 0
	end
	local gens, b = s.Gen, s.Buf
	local gen = 0
	local run, runId, runId2 = 0, 0, 0
	local at = start
	for k = head, count do
		gen += gens[k] or 0
		if lowMaxAge ~= nil and s.Prio[k] == PRIO_LOW and now - s.Born[k] > lowMaxAge then
			return nil, 0, 0
		end
		if batch then
			local id = readu8(b, at)
			local id2 = if id >= 0x80 then readu8(b, at + 1) else 0
			if run > 0 and id == runId and id2 == runId2 then
				run += 1
				if run == (if id < 0x80 then 5 else 3) then
					return nil, 0, 0
				end
			else
				run = if id == 0 then 0 else 1
				runId, runId2 = id, id2
			end
			at = ends[k]
		end
	end
	if gen > 0 and gen > Stream.FrameCeiling(rt) then
		return nil, 0, 0
	end
	return start, len, refFrom
end

--- Advances past sealed records before the transport call. Their refs stay available
--- and later appends stay queued.
function Frames.ConsumeTo(s: Stream, last: number): ()
	s.Head = last + 1
	s.HeadOff = s.Ends[last]
	s.HeadRef = s.RefEnds[last]
end

function Frames.DrainControl(ctrl: Stream, pay: Stream, frameMax: number, rt: Runtime, max: number): number
	local moved = 0
	while ctrl.Head <= ctrl.Count and moved < max do
		local k = ctrl.Head
		local len = ctrl.Ends[k] - Stream.Start(ctrl, k)
		if pay.N > 0 and pay.N + len > frameMax then
			break
		end
		Stream.CopyRange(ctrl, k, 0, pay, nil, nil, nil, rt.Frame)
		-- Control records have no encoded payload. RPC_RES travels in the reliable
		-- queue.
		pay.GenericLeft -= ctrl.Gen[k] or 0
		Stream.Consume(ctrl, k)
		moved += 1
	end
	return moved
end

return Frames
