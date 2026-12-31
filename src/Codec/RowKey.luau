--!strict
-- A ROWS record stores the first integer key and counts upwards, skipping gaps. This
-- saves writing a key for every row.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)

export type RowKey = {
	Size: number, -- bytes of the key
	Body: number, -- bytes of a whole row
	At: number, -- byte offset of the key within the row
	Min: number, -- key represented by all zero bytes
	Max: number,
}

local MAX: { [number]: number } = {
	[Ops.U8] = 255,
	[Ops.U16] = 65535,
	[Ops.U24] = 16777215,
	[Ops.U32] = 4294967295,
}

local RowKey = {}

local BITS: { [number]: number } = { [0] = 0 }
for byte = 1, 255 do
	BITS[byte] = BITS[byte // 2] + byte % 2
end

local known: { [any]: { [any]: RowKey | false } } = setmetatable({}, { __mode = "k" }) :: any

local function find(P: any, field: string): RowKey | false
	if P.Size == nil or P.Size > 255 then
		return false
	end
	local at = P.HeaderBytes
	for i = 1, P.N do
		local op, sub = P.Ops[i], P.Subs[i]
		if P.Keys[i] == field then
			if MAX[op] ~= nil then
				return { Size = sub.Size, Body = P.Size, At = at, Min = 0, Max = MAX[op] }
			elseif op == Ops.INT and sub.Width <= 4 then
				return { Size = sub.Width, Body = P.Size, At = at, Min = sub.Min, Max = sub.Max }
			end
			break
		end
		at += sub.Size
	end
	return false
end

--- Returns nil unless the struct has a fixed size of at most 255 bytes and the key
--- field is an integer of at most four bytes.
function RowKey.Of(codec: Shapes.CompiledCodec, field: string?): RowKey?
	if field == nil or codec._EncodeMode ~= "Struct" then
		return nil
	end
	local P = codec.Private.Plan
	local memo = known[P]
	if memo == nil then
		memo = {}
		known[P] = memo
	end
	if memo[field] == nil then
		memo[field] = find(P, field)
	end
	return memo[field] or nil
end

function RowKey.Write(b: buffer, at: number, size: number, raw: number): ()
	if size == 2 then
		buffer.writeu16(b, at, raw)
	elseif size == 4 then
		buffer.writeu32(b, at, raw)
	elseif size == 1 then
		buffer.writeu8(b, at, raw)
	else
		buffer.writeu16(b, at, raw % 65536)
		buffer.writeu8(b, at + 2, raw // 65536)
	end
end

function RowKey.Read(b: buffer, at: number, size: number): number
	if size == 2 then
		return buffer.readu16(b, at)
	elseif size == 4 then
		return buffer.readu32(b, at)
	elseif size == 1 then
		return buffer.readu8(b, at)
	end
	return buffer.readu16(b, at) + buffer.readu8(b, at + 2) * 65536
end

--- Start after the gap count. If keys are missing, a bitmap precedes the first key.
--- Each position in the span has a bit and each row has one set bit. Returns the first
--- key minus Min, the span, the bitmap offset or zero, and the first row offset. A
--- first result of -1 means the header is malformed.
function RowKey.Header(
	key: RowKey,
	b: buffer,
	at: number,
	gaps: number,
	count: number,
	stop: number
): (number, number, number, number)
	local span, present = count + gaps, 0
	if gaps > 0 then
		present = at
		at += (span + 7) // 8
	end
	if at + key.Size + count * (key.Body - key.Size) ~= stop then
		return -1, span, present, at
	end
	local first = RowKey.Read(b, at, key.Size)
	local bits = if present > 0 then 0 else count
	for c = present, if present > 0 then at - 1 else -1 do
		bits += BITS[buffer.readu8(b, c)]
	end
	if
		bits ~= count
		or first + span - 1 > key.Max - key.Min
		or present > 0
			and (
				buffer.readu8(b, present) % 2 == 0
				-- The last key must be present and all padding bits must be zero.
				or buffer.readu8(b, present + (span - 1) // 8) // 2 ^ ((span - 1) % 8) ~= 1
			)
	then
		return -1, span, present, at
	end
	return first, span, present, at + key.Size
end

return table.freeze(RowKey)
