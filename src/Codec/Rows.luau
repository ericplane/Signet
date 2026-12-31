--!native
--!optimize 2
--!strict
-- Fixed-size structs share one field lookup per list. Write each field across all rows
-- without running game code. The resulting rows match the struct encoder byte for byte.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Quant = require(script.Parent.Quant)
local PUT = require(script.Parent.Put)
local RowKey = require(script.Parent.RowKey)
local Writer = require(script.Parent.Writer)

export type Rows = {
	Size: number, -- bytes of a row
	Retained: number, -- heap bytes charged per row
	Field: string?, -- the LatestKey
	Key: RowKey.RowKey?, -- key that can be omitted from each row
	Same: boolean, -- equal keys always encode alike, unlike signed floating zeros
	Plan: any,
	Kinds: { string | false }, -- the type each field must have
	Flags: { { [any]: number } }, -- the header bits of a flag field's value
	Plain: (values: { any }, n: number) -> number,
	Write: (any, buffer, number, { any }, number, number, boolean?, boolean?) -> number,
}

local U8, U16, F32, VEC3, ANGLE, ENUMH = Ops.U8, Ops.U16, Ops.F32, Ops.VEC3, Ops.ANGLE, Ops.ENUMH
local F32_MAX = 3.4028234663852886e38 -- same limit as Codec/Writer
local TWO_PI, ANGLE_STEPS = Quant.TwoPi, Quant.AngleSteps
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local writeu8, writeu16, writef32 = buffer.writeu8, buffer.writeu16, buffer.writef32
local writevectorf32x3 = buffer.writevectorf32x3
local band, floor = bit32.band, math.floor
local writeHeader = Writer.Header

local VECTORS = { [VEC3] = true, [Ops.VEC3A] = true, [Ops.VEC3C] = true }
local TABLED = { [Ops.ENUM8] = true, [Ops.ENUM16] = true, [Ops.LIT1] = true }
local EXACT = {
	[U8] = true,
	[U16] = true,
	[Ops.U24] = true,
	[Ops.U32] = true,
	[Ops.I8] = true,
	[Ops.I16] = true,
	[Ops.I24] = true,
	[Ops.I32] = true,
	[Ops.INT] = true,
	[Ops.ENUM8] = true,
	[Ops.ENUM16] = true,
}
-- This limit keeps the record length within two bytes and fits several rows in a
-- datagram.
local MAX_SIZE = 255

local Rows = {}

--- Returns false if the codec needs name checks, lacks a fixed size of 1 to 255
--- bytes or uses fields the row writer cannot handle.
function Rows.Of(codec: Shapes.CompiledCodec, field: string?): Rows | false
	if codec._EncodeMode ~= "Struct" or codec.Misnamed ~= nil then
		return false
	end
	local P = codec.Private.Plan
	local size: number? = P.Size
	if size == nil or size < 1 or size > MAX_SIZE then
		return false
	end
	local kinds: { string | false } = table.create(P.N, false)
	local same = false
	for i = 1, P.N do
		local op = P.Ops[i]
		if Ops.Scalar[op] then
			kinds[i] = "number"
		elseif VECTORS[op] then
			kinds[i] = "vector"
		elseif not TABLED[op] and op ~= ENUMH then
			return false
		end
		same = same or (P.Keys[i] == field and EXACT[op] == true)
	end
	local flags: { { [any]: number } } = {}
	for j = 1, P.NFlags do
		local plan, mask = P.FlagPlan[j], P.FlagMask[j]
		local bits: { [any]: number } = {}
		if plan.Op == Ops.BOOLH then
			bits[false], bits[true] = 0, mask
		elseif plan.Op == ENUMH then
			for value, index in plan.Index do
				bits[value] = index * mask
			end
		else
			return false
		end
		flags[j] = bits
	end
	return {
		Size = size,
		Retained = P.Retained,
		Field = field,
		Key = RowKey.Of(codec, field),
		Same = same,
		Plan = P,
		Kinds = kinds,
		Flags = flags,
		Plain = Rows.Plain,
		Write = Rows.Write,
	}
end

--- Plain tables can be read without running game code. Returns the length of the
--- initial run of plain tables among the first n values.
function Rows.Plain(values: { any }, n: number): number
	for i = 1, n do
		local v = values[i]
		if type(v) ~= "table" or getmetatable(v) ~= nil then
			return i - 1
		end
	end
	return n
end

--- Writes plain values from index `from` through n starting at byte `at`. Returns the
--- last valid index before the first failure. Later bytes are undefined. With skip the
--- key column is already filled in. Bare rows have no key column.
function Rows.Write(
	rows: Rows,
	b: buffer,
	at: number,
	values: { any },
	from: number,
	n: number,
	skip: boolean?,
	bare: boolean?
): number
	local P, size = rows.Plan, rows.Size
	if bare then
		size -= (rows.Key :: RowKey.RowKey).Size
	end
	local hbytes = P.HeaderBytes
	if hbytes > 0 then
		local keys, flags = P.FlagKeys, rows.Flags
		local c = at
		for i = from, n do
			local v, bits = values[i], 0
			for j, key in keys do
				local x = v[key]
				local add = if x ~= nil then flags[j][x] else nil
				if add == nil then
					n = i - 1
					break
				end
				bits += add
			end
			if i > n then
				break
			elseif hbytes == 1 then
				writeu8(b, c, bits)
			else
				writeHeader(b, c, hbytes, bits)
			end
			c += size
		end
		at += hbytes
	end
	local ops, subs, kinds, field = P.Ops, P.Subs, rows.Kinds, rows.Field
	for f, key in P.Keys do
		local op, sub, c = ops[f], subs[f], at
		if bare and key == field then
			continue
		end
		at += sub.Size
		if op == ENUMH or (skip and key == field) then
			continue
		elseif op == U16 then
			for i = from, n do
				local x = values[i][key]
				if type(x) ~= "number" or band(x, 65535) ~= x then
					n = i - 1
					break
				end
				writeu16(b, c, x)
				c += size
			end
		elseif op == U8 then
			for i = from, n do
				local x = values[i][key]
				if type(x) ~= "number" or band(x, 255) ~= x then
					n = i - 1
					break
				end
				writeu8(b, c, x)
				c += size
			end
		elseif op == F32 then
			for i = from, n do
				local x = values[i][key]
				if type(x) ~= "number" or not (x >= -F32_MAX and x <= F32_MAX) then
					n = i - 1
					break
				end
				writef32(b, c, x)
				c += size
			end
		elseif op == ANGLE then
			for i = from, n do
				local x = values[i][key]
				if type(x) ~= "number" or x - x ~= 0 then
					n = i - 1
					break
				end
				writeu16(b, c, floor((x % TWO_PI) * ANGLE_STEPS + 0.5) % 65536)
				c += size
			end
		elseif op == VEC3 then
			for i = from, n do
				local x: any = values[i][key]
				if type(x) ~= "vector" or x - x ~= ZERO then
					n = i - 1
					break
				end
				if VECTOR_IO then
					writevectorf32x3(b, c, x)
				else
					writef32(b, c, x.X)
					writef32(b, c + 4, x.Y)
					writef32(b, c + 8, x.Z)
				end
				c += size
			end
		else
			local put, kind = PUT[op], kinds[f]
			for i = from, n do
				local x = values[i][key]
				if (kind and type(x) ~= kind) or put(sub, b, c, x) then
					n = i - 1
					break
				end
				c += size
			end
		end
	end
	return n
end

return Rows
