--!optimize 2
--!strict
-- Reliable fragments arrive in order and must reassemble into exactly one record other
-- than FRAG. Grow the buffer as bytes arrive instead of allocating the declared total.
-- References and the generic charge travel with the last chunk.

local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Shapes = require(script.Parent.Parent.Core.Shapes)

type Stream = Shapes.Stream

local readu8 = buffer.readu8
local writeu8 = buffer.writeu8

local CTRL_FRAG = Const.Ctrl.Frag
local FIRST = Const.FragFlags.First
local LAST = Const.FragFlags.Last
local REFS = Const.FragFlags.Refs
local FLAG_MASK = FIRST + LAST + REFS
local MIN_CHUNK = Const.Wire.FragMinChunk
local STATUS = Const.Status
local IDLE_SECONDS = Defaults.Caps.FragIdleSeconds
local INITIAL_REASSEMBLY = 256
-- Lengths use at most four varint groups.
local LENGTH_GROUPS = Const.Wire.LengthGroups

local Frag = {}

Frag.IdleSeconds = IDLE_SECONDS

local function varUIntSize(n: number): number
	if n < 0x80 then
		return 1
	elseif n < 0x4000 then
		return 2
	elseif n < 0x200000 then
		return 3
	end
	return 4
end

local function writeVarUInt(b: buffer, c: number, n: number): number
	while n >= 0x80 do
		writeu8(b, c, bit32.bor(bit32.band(n, 0x7F), 0x80))
		n = bit32.rshift(n, 7)
		c += 1
	end
	writeu8(b, c, n)
	return c + 1
end

local function readVarUInt(b: buffer, c: number, limit: number): (number?, number)
	local value = 0
	local shift = 0
	for _ = 1, LENGTH_GROUPS do
		if c >= limit then
			return nil, c
		end
		local byte = readu8(b, c)
		c += 1
		value += bit32.band(byte, 0x7F) * 2 ^ shift
		if byte < 0x80 then
			return value, c
		end
		shift += 7
	end
	return nil, c
end

local function reserve(s: Stream, need: number)
	if need <= s.Cap then
		return
	end
	local cap = math.max(s.Cap, 16)
	while cap < need do
		cap *= 2
	end
	local grown = buffer.create(cap)
	buffer.copy(grown, 0, s.Buf, 0, s.N)
	s.Buf = grown
	s.Cap = cap
end

local function commit(s: Stream, n: number, born: number, charge: number)
	local k = s.Count + 1
	s.N = n
	s.Count = k
	s.Ends[k] = n
	s.RefEnds[k] = s.RefCommitted
	s.Prio[k] = Const.Prio.High
	s.Born[k] = born
	s.Member[k] = nil
	s.Gen[k] = charge
end

function Frag.WriteRecord(
	s: Stream,
	flags: number,
	total: number?,
	chunk: buffer,
	off: number,
	len: number,
	refN: number?
): ()
	local first = bit32.band(flags, FIRST) ~= 0
	local refs = refN or 0
	if refs > 0 then
		flags += REFS
	end
	local size = 3
		+ (if refs > 0 then 1 else 0)
		+ (if first then varUIntSize(total or 0) else 0)
		+ varUIntSize(len)
		+ len
	-- A control record always falls between complete records. Discard any references
	-- left by an unfinished encode.
	s.RefN = s.RefCommitted
	reserve(s, s.N + size)
	local b = s.Buf
	local c = s.N
	writeu8(b, c, 0)
	writeu8(b, c + 1, CTRL_FRAG)
	writeu8(b, c + 2, flags)
	c += 3
	if refs > 0 then
		writeu8(b, c, refs)
		c += 1
	end
	if first then
		c = writeVarUInt(b, c, total or 0)
	end
	c = writeVarUInt(b, c, len)
	buffer.copy(b, c, chunk, off, len)
	commit(s, c + len, 0, 0)
end

function Frag.Split(dst: Stream, src: Stream, k: number, room: number, broadcast: boolean): number
	local recStart = if k > 1 then src.Ends[k - 1] else 0
	local recEnd = src.Ends[k]
	local from = recStart
	if k == src.Head and src.HeadOff > recStart then
		from = src.HeadOff
	end
	local remaining = recEnd - from
	if remaining <= 0 then
		return 0
	end
	local total = recEnd - recStart
	local first = from == recStart
	local refFrom = if k > 1 then src.RefEnds[k - 1] else 0
	local refN = src.RefEnds[k] - refFrom
	-- Estimate with the largest possible varints so the written chunk always fits room.
	local maxChunk = math.min(remaining, room)
	local inner = 2 + (if refN > 0 then 1 else 0) + (if first then varUIntSize(total) else 0) + varUIntSize(maxChunk)
	local header = 1 + inner -- one byte for the zero wire ID
	if broadcast then
		header += varUIntSize(2 * (inner + maxChunk))
	end
	local chunk = math.min(remaining, room - header)
	if chunk < remaining and chunk < MIN_CHUNK then
		return 0
	end
	if chunk <= 0 then
		return 0
	end
	local last = chunk == remaining
	if not last then
		refN = 0 -- references travel with the last chunk
	end
	local flags = (if first then FIRST else 0) + (if last then LAST else 0) + (if refN > 0 then REFS else 0)
	local bodyLen = 2
		+ (if refN > 0 then 1 else 0)
		+ (if first then varUIntSize(total) else 0)
		+ varUIntSize(chunk)
		+ chunk
	local charge = 0
	local size = if broadcast then 1 + varUIntSize(2 * bodyLen) + bodyLen else 1 + bodyLen

	dst.RefN = dst.RefCommitted
	reserve(dst, dst.N + size)
	local b = dst.Buf
	local c = dst.N
	writeu8(b, c, 0)
	c += 1
	if broadcast then
		c = writeVarUInt(b, c, 2 * bodyLen)
	end
	writeu8(b, c, CTRL_FRAG)
	writeu8(b, c + 1, flags)
	c += 2
	if refN > 0 then
		writeu8(b, c, refN)
		c += 1
	end
	if first then
		c = writeVarUInt(b, c, total)
	end
	c = writeVarUInt(b, c, chunk)
	buffer.copy(b, c, src.Buf, from, chunk)
	c += chunk
	if last then
		-- Put refs in the final fragment's frame, where reassembly is parsed.
		local refs = dst.Refs
		local n = dst.RefCommitted
		local srcRefs = src.Refs
		for i = 1, refN do
			refs[n + i] = srcRefs[refFrom + i]
		end
		n += refN
		dst.RefN = n
		dst.RefCommitted = n
		charge = src.Gen[k] or 0
	end
	commit(dst, c, src.Born[k] or 0, charge)
	src.HeadOff = from + chunk
	return size
end

--- Returns the status, flags, total on the first chunk, chunk offset and length, next
--- record offset and reference count. Only the status is valid after a parse failure.
function Frag.ReadRecord(b: buffer, c: number, limit: number): (number, number, number?, number, number, number, number)
	if c >= limit then
		return STATUS.Truncated, 0, nil, 0, 0, c, 0
	end
	local flags = readu8(b, c)
	c += 1
	if bit32.band(flags, bit32.bnot(FLAG_MASK)) ~= 0 then
		return STATUS.Malformed, flags, nil, 0, 0, c, 0
	end
	local refN = 0
	if bit32.band(flags, REFS) ~= 0 then
		if c >= limit then
			return STATUS.Truncated, flags, nil, 0, 0, c, 0
		end
		refN = readu8(b, c)
		c += 1
		if refN == 0 or bit32.band(flags, LAST) == 0 then
			return STATUS.Malformed, flags, nil, 0, 0, c, 0
		end
	end
	local total: number? = nil
	if bit32.band(flags, FIRST) ~= 0 then
		local t, nextC = readVarUInt(b, c, limit)
		if t == nil then
			return STATUS.Malformed, flags, nil, 0, 0, nextC, 0
		end
		total = t
		c = nextC
	end
	local len, afterLen = readVarUInt(b, c, limit)
	if len == nil then
		return STATUS.Malformed, flags, total, 0, 0, afterLen, 0
	end
	if afterLen + len > limit then
		return STATUS.Truncated, flags, total, 0, 0, afterLen, 0
	end
	return STATUS.Ok, flags, total, afterLen, len, afterLen + len, refN
end

function Frag.New(total: number, lane: Shapes.Lane, now: number): Shapes.Reassembly
	return {
		Total = total,
		Got = 0,
		Buf = buffer.create(math.min(total, INITIAL_REASSEMBLY)),
		LastChunkAt = now,
		Lane = lane,
	}
end

function Frag.Feed(
	re: Shapes.Reassembly,
	flags: number,
	total: number?,
	b: buffer,
	off: number,
	len: number,
	now: number,
	cap: number
): (number, buffer?)
	if bit32.band(flags, bit32.bnot(FLAG_MASK)) ~= 0 then
		return STATUS.Malformed, nil
	end
	local first = bit32.band(flags, FIRST) ~= 0
	if first then
		if re.Got ~= 0 or total ~= re.Total then
			return STATUS.Frag, nil
		end
		if re.Total < 1 or re.Total > cap then
			return STATUS.Frag, nil
		end
	elseif re.Got == 0 then
		return STATUS.Frag, nil
	end
	local last = bit32.band(flags, LAST) ~= 0
	local got = re.Got + len
	if len < 1 or off < 0 or off + len > buffer.len(b) then
		return STATUS.Malformed, nil
	end
	-- The final chunk must end exactly at Total. Every earlier chunk must leave room
	-- for it.
	if (last and got ~= re.Total) or (not last and got >= re.Total) then
		return STATUS.Malformed, nil
	end
	local buf = re.Buf
	local capacity = buffer.len(buf)
	if got > capacity then
		local grown = math.max(capacity, 1)
		while grown < got do
			grown *= 2
		end
		grown = math.min(grown, re.Total)
		local nb = buffer.create(grown)
		buffer.copy(nb, 0, buf, 0, re.Got)
		buf = nb
		re.Buf = nb
	end
	buffer.copy(buf, re.Got, b, off, len)
	re.Got = got
	re.LastChunkAt = now
	if last then
		-- Growth is capped at Total, so a completed buffer is exactly Total bytes long.
		return STATUS.Ok, buf
	end
	return STATUS.Ok, nil
end

function Frag.Expired(re: Shapes.Reassembly, now: number): boolean
	return now - re.LastChunkAt >= IDLE_SECONDS
end

function Frag.ExpiresAt(re: Shapes.Reassembly): number
	return re.LastChunkAt + IDLE_SECONDS
end

return Frag
