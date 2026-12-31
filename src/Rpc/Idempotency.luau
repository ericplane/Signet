--!strict
-- A retry must not run a handler twice. Keep encoded replies by player and key across
-- rekeys, even if the memory charge fails. Rebuild the header with current session ids
-- on replay.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)

type IdemRecord = Shapes.IdemRecord

local Caps = Defaults.Caps
-- The record, key string and waiter list incur a fixed charge in bytes.
local RECORD_OVERHEAD = 96

local Idempotency = {}

local function cacheKey(ms: Shapes.MemberState, key: string): string
	return ms.FullName .. "\0" .. key
end

local function ttl(ms: Shapes.MemberState): number
	return math.max(Caps.IdempotencyTtlMin, Caps.IdempotencyTtlTimeoutFactor * ms.Record.Options.Timeout)
end

local function remove(rt: Shapes.Runtime, ps: Shapes.PlayerState, k: string, record: IdemRecord)
	if ps.Idempotency[k] ~= record then
		return
	end
	ps.Idempotency[k] = nil
	ps.IdemCount = math.max(0, ps.IdemCount - 1)
	ps.IdemBytes = math.max(0, ps.IdemBytes - record.Bytes)
	PlayerState.Release(rt, ps, (record :: any)._Charged or 0)
end

-- PlayerState.Charge counts a ceiling hit but the record stays cached. Track the bytes
-- actually charged so removal releases only that amount.
local function charge(rt: Shapes.Runtime, ps: Shapes.PlayerState, record: IdemRecord, bytes: number)
	if bytes > 0 and PlayerState.Charge(rt, ps, bytes) then
		local private: any = record
		private._Charged = (private._Charged or 0) + bytes
	end
end

local function oldestDone(ps: Shapes.PlayerState, except: IdemRecord?): (string?, IdemRecord?)
	local bestKey: string?, best: IdemRecord? = nil, nil
	for k, record in ps.Idempotency do
		if record.State == "Done" and record ~= except and (best == nil or record.Expires < best.Expires) then
			bestKey, best = k, record
		end
	end
	return bestKey, best
end

function Idempotency.Lookup(
	rt: Shapes.Runtime,
	ps: Shapes.PlayerState,
	ms: Shapes.MemberState,
	key: string
): (string, Shapes.IdemRecord?)
	local k = cacheKey(ms, key)
	local record = ps.Idempotency[k]
	if record ~= nil then
		if record.State == "Done" and record.Expires <= rt.Clock.Now() then
			remove(rt, ps, k, record)
		else
			return record.State, record
		end
	end
	if ps.IdemCount >= Caps.IdempotencyRecords then
		-- A Guard or the limit on calls in flight can still refuse the request. Leave
		-- eviction to Begin.
		local oldKey, old = oldestDone(ps, nil)
		if oldKey == nil or old == nil then
			return "Full", nil
		end
	end
	return "New", nil
end

function Idempotency.Begin(
	rt: Shapes.Runtime,
	ps: Shapes.PlayerState,
	ms: Shapes.MemberState,
	key: string
): Shapes.IdemRecord
	local record: IdemRecord = {
		State = "Running",
		Member = ms,
		Key = key,
		Status = nil,
		Body = nil,
		Len = 0,
		Refs = nil,
		Waiters = {},
		Expires = rt.Clock.Now() + ttl(ms),
		Bytes = 0,
	}
	if ps.IdemCount >= Caps.IdempotencyRecords then
		local oldKey, old = oldestDone(ps, nil)
		if oldKey ~= nil and old ~= nil then
			remove(rt, ps, oldKey, old)
		end
	end
	ps.Idempotency[cacheKey(ms, key)] = record
	ps.IdemCount += 1
	charge(rt, ps, record, RECORD_OVERHEAD)
	return record
end

-- selene: allow(unused_variable) -- the shared signature keeps every parameter
function Idempotency.Park(rt: Shapes.Runtime, record: Shapes.IdemRecord, parked: Shapes.InboundCall): boolean
	if #record.Waiters >= Caps.IdempotencyWaiters then
		return false
	end
	table.insert(record.Waiters, parked)
	return true
end

--- Copies the encoded reply and references because the caller reuses the buffer.
function Idempotency.Finish(
	rt: Shapes.Runtime,
	ps: Shapes.PlayerState,
	record: Shapes.IdemRecord,
	status: number,
	body: buffer?,
	len: number,
	refs: { any }?,
	gen: number?
): ()
	local copy: buffer? = nil
	if body ~= nil and len > 0 then
		copy = buffer.create(len)
		buffer.copy(copy :: buffer, 0, body, 0, len)
	end
	local refCopy = if refs ~= nil and #refs > 0 then table.clone(refs) else nil
	local bytes = len
	-- Evict completed replies first to stay within the per-player byte cap.
	while ps.IdemBytes + bytes > Caps.IdempotencyReplyBytes do
		local oldKey, old = oldestDone(ps, record)
		if oldKey == nil or old == nil then
			break
		end
		remove(rt, ps, oldKey, old)
	end
	record.State = "Done"
	record.Status = status
	record.Body = copy
	record.Len = len
	record.Gen = gen
	record.Refs = refCopy
	record.Bytes = bytes
	record.Expires = rt.Clock.Now() + ttl(record.Member)
	ps.IdemBytes += bytes
	charge(rt, ps, record, bytes)
end

--- Forgets a failed handler so the caller can retry.
function Idempotency.Fail(rt: Shapes.Runtime, ps: Shapes.PlayerState, record: Shapes.IdemRecord): ()
	remove(rt, ps, cacheKey(record.Member, record.Key), record)
end

function Idempotency.Expire(rt: Shapes.Runtime, ps: Shapes.PlayerState, now: number): ()
	if ps.IdemCount == 0 then
		return
	end
	local expired: { string }? = nil
	for k, record in ps.Idempotency do
		-- A timed-out handler can still commit, so never expire a running record.
		if record.State == "Done" and record.Expires <= now then
			expired = expired or {}
			table.insert(expired :: { string }, k)
		end
	end
	if expired ~= nil then
		for _, k in expired do
			remove(rt, ps, k, ps.Idempotency[k])
		end
	end
end

function Idempotency.Clear(rt: Shapes.Runtime, ps: Shapes.PlayerState): ()
	local released = 0
	for _, record in ps.Idempotency do
		released += (record :: any)._Charged or 0
	end
	table.clear(ps.Idempotency)
	ps.IdemCount = 0
	ps.IdemBytes = 0
	if released > 0 then
		PlayerState.Release(rt, ps, released)
	end
end

return Idempotency
