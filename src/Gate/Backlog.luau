--!optimize 2
--!strict
-- Reliable frames wait in arrival order while buckets refill. Each Heartbeat serves one
-- frame per player per round until the shield budget runs out.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Bucket = require(script.Parent.Bucket)
local Bank = require(script.Parent.Bank)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)
local Wake = require(script.Parent.Parent.Sched.Wake)

type Runtime = Shapes.Runtime
type PlayerState = Shapes.PlayerState

local Caps = Defaults.Caps
local MAX_FRAMES = Caps.InboundBacklogFrames
local MAX_BYTES = Caps.InboundBacklogBytes
local GAP_THRESHOLD = Caps.GapCreditThreshold
local GAP_GRACE = Caps.GapCreditGrace
local GAP_EXPIRY = Caps.GapCreditExpiry
local SLOTS = Bank.Slots
local LASTBEAT = 21 -- Stream.Air

local GateModule: any = nil
local ShieldModule: any = nil
local function gate(): any
	if GateModule == nil then
		GateModule = require(script.Parent.Gate) :: any
	end
	return GateModule
end
local function shield(): any
	if ShieldModule == nil then
		ShieldModule = require(script.Parent.Shield) :: any
	end
	return ShieldModule
end

local Backlog = {}

local function gateState(rt: Runtime): any
	local g = rt.Gate
	if g == nil then
		g = {}
		rt.Gate = g
	end
	return g
end

local function count(rt: Runtime, key: string, n: number)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + n
end

local function pop(rt: Runtime, ps: PlayerState): Shapes.BacklogEntry
	local q = ps.Inbound
	local head = q.Head
	local entry = q.Entries[head]
	q.Entries[head] = nil :: any
	q.Count -= 1
	local len = buffer.len(entry.Frame)
	q.Bytes -= len
	PlayerState.Release(rt, ps, len)
	if q.Count == 0 then
		q.Head = 1 -- keep indices small between bursts
		q.Bytes = 0
	else
		q.Head = head + 1
	end
	return entry
end

function Backlog.Init(rt: Runtime): ()
	local g = gateState(rt)
	g.BacklogActive = {} :: { [PlayerState]: boolean }
	g.Ring = {} :: { PlayerState } -- stable order for round-robin service
	g.InRing = {} :: { [PlayerState]: boolean }
	g.RingNext = 1
	g.Turn = {} :: { number } -- ring indices still eligible this Heartbeat
	if rt.Sched ~= nil and rt.Sched.Air ~= nil then
		rt.Sched.Air[LASTBEAT] = false
	end
end

function Backlog.Push(
	rt: Runtime,
	ps: PlayerState,
	session: Shapes.ServerSession,
	frame: buffer,
	refs: { any },
	refCount: number,
	now: number?
): boolean
	local q = ps.Inbound
	local len = buffer.len(frame)
	if q.Count >= MAX_FRAMES or q.Bytes + len > MAX_BYTES then
		return false
	end
	if not PlayerState.Charge(rt, ps, len) then
		-- Reaching the memory ceiling has the same effect as a full backlog.
		return false
	end
	local at = if now ~= nil then now else rt.Clock.Now()
	q.Entries[q.Head + q.Count] = {
		Lane = "R",
		Frame = frame,
		Refs = refs,
		RefCount = refCount,
		Generation = session.Generation,
		At = at,
		Skipped = session.RSkipped,
		Held = shield().Held(ps, at),
	}
	session.RSkipped = 0
	Bank.Close(ps)
	q.Count += 1
	q.Bytes += len
	local g = gateState(rt)
	g.BacklogActive[ps] = true
	Wake.Stir(rt)
	if not g.InRing[ps] then
		g.InRing[ps] = true
		table.insert(g.Ring, ps)
	end
	count(rt, "InboundDeferred", 1)
	return true
end

local function held(g: any, ps: PlayerState, now: number, budget: number): boolean
	return ps.CpuUntil > now or g.Shield.Used >= budget
end

function Backlog.Drain(rt: Runtime, ps: PlayerState, session: Shapes.ServerSession, now: number, max: number?): number
	local q = ps.Inbound
	local processed = 0
	local Gate = gate()
	local g = gateState(rt)
	local budget = rt.Config.Server.ShieldCpu
	local limit = max or math.huge
	while q.Count > 0 and processed < limit do
		local state = session.State
		if state ~= "Await" and state ~= "Est" then
			-- Keyx discards frames under the previous keys. Quarantined and closed
			-- sessions discard all traffic.
			if state == "Keyx" then
				count(rt, "RehandshakeDropped", q.Count)
			end
			Backlog.Clear(rt, ps)
			break
		end
		local entry = q.Entries[q.Head]
		if entry.Generation ~= session.Generation then
			pop(rt, ps)
			count(rt, "RehandshakeDropped", 1)
			continue
		end
		if held(g, ps, now, budget) then
			if ps.CpuUntil > now then
				shield().Waiting(rt, ps, entry.Held, q.Count, now)
			end
			break
		end
		if not Gate.AdmitR(rt, ps, session, buffer.len(entry.Frame), now, entry.RefCount) then
			break -- wait in order for the next refill
		end
		pop(rt, ps)
		g.FrameAt = rt.Clock.Cpu()
		Gate.ProcessR(rt, ps, session, entry.Frame, entry.Refs, entry.RefCount, now, entry.At, entry.Skipped)
		g.FrameAt = 0
		processed += 1
	end
	if q.Count == 0 then
		gateState(rt).BacklogActive[ps] = nil
	end
	return processed
end

--- Returns true when the queue is empty and the shield has no window to close at the
--- next Heartbeat.
@native
function Backlog.DrainAll(rt: Runtime, now: number): boolean
	local g = gateState(rt)
	local A: any = if rt.Sched ~= nil then rt.Sched.Air else g
	local last = A[LASTBEAT]
	A[LASTBEAT] = now
	if last and now - last > GAP_THRESHOLD then
		for _, ps in rt.PlayerStates do
			-- If the player fell silent before the server stalled, count both pauses as
			-- one gap.
			local since = if ps.LastRAt ~= 0 then math.min(last, ps.LastRAt) else last
			Backlog.GapCredit(ps, now - since, now)
		end
	end
	-- A quiet shield below an unchanged budget needs no work to close the window.
	-- Gate's spend tracks usage.
	local sh = g.Shield
	local server = rt.Config.Server
	local calm = true
	if
		sh.Used >= server.ShieldCpu
		or sh.Hot ~= 0
		or sh.Engaged
		or sh.Waited ~= 0
		or sh.Shed ~= 0
		or not (server.ShieldCpu > 0)
		or server.HandlerCpu ~= sh.CpuConfig
	then
		shield().Window(rt, now)
		calm = sh.Hot == 0 and not sh.Engaged
	end
	local active: { [PlayerState]: boolean } = g.BacklogActive
	local empty = true
	-- Calling next would leave native code every Heartbeat. A loop stays native.
	for _ in active do
		empty = false
		break
	end
	if empty then
		if g.Ring[1] ~= nil then
			-- Clear or defer can empty a queue without a drain. Release the ring so it
			-- cannot retain departed players.
			table.clear(g.Ring)
			table.clear(g.InRing)
			g.RingNext = 1
		end
		return calm
	end
	local ring: { PlayerState } = g.Ring
	local budget = server.ShieldCpu
	for ps in active do
		if not g.InRing[ps] then
			-- Include every queued player. Push keeps the ring in sync.
			g.InRing[ps] = true
			table.insert(ring, ps)
		end
	end
	local n = #ring
	local start = g.RingNext
	if start > n or start < 1 then
		start = 1
	end
	local turn: { number } = g.Turn
	for k = 1, n do
		turn[k] = (start + k - 2) % n + 1
	end
	-- The refill time stays fixed throughout a Heartbeat, so skip blocked players for
	-- the rest of this pass.
	local resume, remaining = start, n
	while remaining > 0 do
		local kept = 0
		for j = 1, remaining do
			local index = turn[j]
			local ps = ring[index]
			local session = rt.Sessions[ps.Player]
			if session == nil then
				Backlog.Clear(rt, ps)
			elseif ps.Inbound.Count > 0 and Backlog.Drain(rt, ps, session, now, 1) > 0 and ps.Inbound.Count > 0 then
				kept += 1
				turn[kept] = index
			end
			if sh.Used >= budget then
				resume = index % n + 1 -- resume after the last player served
				kept = 0
				break
			end
		end
		remaining = kept
	end
	table.clear(turn)
	-- Keep waiting players in order so the next Heartbeat can continue at resume.
	local nextIndex, kept = 1, 0
	for i = 1, n do
		local ps = ring[i]
		ring[i] = nil
		if i == resume then
			nextIndex = kept + 1
		end
		if active[ps] then
			kept += 1
			ring[kept] = ps
		else
			g.InRing[ps] = nil
		end
	end
	g.RingNext = if nextIndex > kept then 1 else nextIndex
	return false
end

function Backlog.Clear(rt: Runtime, ps: PlayerState): ()
	local q = ps.Inbound
	if q.Count > 0 then
		PlayerState.Release(rt, ps, q.Bytes)
		table.clear(q.Entries)
	end
	q.Head = 1
	q.Count = 0
	q.Bytes = 0
	local g = rt.Gate
	if g ~= nil and g.BacklogActive ~= nil then
		g.BacklogActive[ps] = nil
	end
end

function Backlog.GapCredit(ps: PlayerState, gap: number, now: number): ()
	Bank.Do(Bucket.Credit, ps, SLOTS.EVENTS, gap, now)
	-- A client sending every frame can fill the backlog almost as fast as it drains.
	-- Give the frame bucket credit too.
	Bank.Do(Bucket.Credit, ps, SLOTS.RFRAMES, gap, now)
	Bank.Do(Bucket.Credit, ps, SLOTS.RBYTES, gap, now)
	Bank.Do(Bucket.Credit, ps, SLOTS.HEAP, gap, now)
	for _, b in ps.PerMember do
		Bucket.Credit(b, gap, now)
	end
	-- Wire/Records treats a bucket created later as full throughout the gap.
	local fresh = math.min(gap, now - ps.GapAt)
	if fresh > GAP_GRACE then
		ps.Gap = if ps.Gap > 0 and now < ps.GapAt + GAP_EXPIRY then ps.Gap + fresh - GAP_GRACE else fresh
		ps.GapAt = now
	end
end

return Backlog
