--!native
--!optimize 2
--!strict
-- The generic codec bounds the tagged values used by t.Unknown and the t.Custom bridge.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Signal = require(script.Parent.Parent.Core.Signal)
local Ops = require(script.Parent.Ops)

local Status = Const.Status
local FAIL = Status.EncodeFail
local MAX_DEPTH = Const.Wire.UnknownDepth

local G_TABLE = Ops.GenericTable
local G_KEY = Ops.GenericKey
local G_SLOT = Ops.GenericSlot
local G_STRING = Ops.GenericString
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero

local TAG_NIL, TAG_FALSE, TAG_TRUE = 0, 1, 2
local TAG_I8, TAG_I16, TAG_I32, TAG_F64 = 3, 4, 5, 6
local TAG_STRING, TAG_BUFFER, TAG_VECTOR, TAG_TABLE = 7, 8, 9, 10

local Generic = {}

local function grow(s: Shapes.Stream, need: number, used: number, held: buffer): buffer
	local cap = s.Cap
	while cap < need do
		cap *= 2
	end
	local nb = buffer.create(cap)
	if held ~= s.Buf then
		-- An abandoned encode grows a private buffer to preserve committed bytes.
		buffer.copy(nb, 0, held, 0, used)
		return nb
	end
	buffer.copy(nb, 0, s.Buf, 0, used)
	s.Buf = nb
	s.Cap = cap
	return nb
end

local function wvar(b: buffer, c: number, n: number): number
	while n >= 128 do
		buffer.writeu8(b, c, n % 128 + 128)
		n = n // 128
		c += 1
	end
	buffer.writeu8(b, c, n)
	return c + 1
end

-- Reads a minimal LEB128 length in at most four groups. Returns the status, length and
-- next byte position.
local function rlen(b: buffer, c: number, limit: number): (number, number, number)
	local result, mul = 0, 1
	for group = 1, 4 do
		if c >= limit then
			return Status.Truncated, 0, c
		end
		local x = buffer.readu8(b, c)
		c += 1
		if x < 128 then
			if x == 0 and group > 1 then
				return Status.VarIntTooLong, 0, c -- non-minimal
			end
			return 0, result + x * mul, c
		end
		result += (x - 128) * mul
		mul *= 128
	end
	return Status.VarIntTooLong, 0, c
end

local function isArrayKey(k: any, n: number): boolean
	return type(k) == "number" and k >= 1 and k <= n and k % 1 == 0
end

-- A custom iterator may give different answers on a second pass. Take one snapshot so
-- the count matches the payload without calling __index or __len.
local function snapshot(v: any, most: number): { [any]: any }?
	local copy = {}
	local n = 0
	for k, x in v do
		n += 1
		if n > most or k ~= k then
			return nil
		end
		copy[k] = x
	end
	return copy
end

-- Diagnostics use raw entries because __metatable can hide an iterator.
local function rawSnapshot(v: any, most: number): { [any]: any }?
	local copy = {}
	local n = 0
	for k, x in next, v do
		n += 1
		if n > most or k ~= k then
			return nil
		end
		copy[k] = x
	end
	return copy
end

-- Encoding --------------------------------------------------------------------
-- The byte limit stop is exclusive. Returns the buffer, cursor and optional status.
local function put(
	s: Shapes.Stream,
	b: buffer,
	c: number,
	v: any,
	depth: number,
	stop: number
): (buffer, number, number?)
	local kind = type(v)
	if kind == "number" or kind == "vector" or kind == "string" or kind == "buffer" then
		if c + 13 > s.Cap then
			b = grow(s, c + 13, c, b)
		end
	elseif c + 1 > s.Cap then
		b = grow(s, c + 1, c, b)
	end
	if v == nil then
		buffer.writeu8(b, c, TAG_NIL)
		c += 1
	elseif v == false then
		buffer.writeu8(b, c, TAG_FALSE)
		c += 1
	elseif v == true then
		buffer.writeu8(b, c, TAG_TRUE)
		c += 1
	elseif kind == "number" then
		if v - v ~= 0 then
			return b, c, FAIL
		end
		if v % 1 == 0 and v >= -2147483648 and v <= 2147483647 then
			if v >= -128 and v <= 127 then
				buffer.writeu8(b, c, TAG_I8)
				buffer.writei8(b, c + 1, v)
				c += 2
			elseif v >= -32768 and v <= 32767 then
				buffer.writeu8(b, c, TAG_I16)
				buffer.writei16(b, c + 1, v)
				c += 3
			else
				buffer.writeu8(b, c, TAG_I32)
				buffer.writei32(b, c + 1, v)
				c += 5
			end
		else
			buffer.writeu8(b, c, TAG_F64)
			buffer.writef64(b, c + 1, v)
			c += 9
		end
	elseif kind == "string" or kind == "buffer" then
		local n = if kind == "string" then #v else buffer.len(v)
		local left = s.GenericLeft - (G_STRING + n)
		if left < 0 then
			return b, c, FAIL
		end
		s.GenericLeft = left
		local groups = 1
		local x = n
		while x >= 128 do
			x //= 128
			groups += 1
		end
		if c + 1 + groups + n > stop then -- tag, length and bytes must all fit
			return b, c, FAIL
		end
		if c + 6 + n > s.Cap then
			b = grow(s, c + 6 + n, c, b)
		end
		buffer.writeu8(b, c, if kind == "string" then TAG_STRING else TAG_BUFFER)
		c = wvar(b, c + 1, n)
		if kind == "string" then
			buffer.writestring(b, c, v, n)
		else
			buffer.copy(b, c, v, 0, n)
		end
		c += n
	elseif kind == "vector" then
		if VECTOR_IO then
			if v - v ~= ZERO then
				return b, c, FAIL
			end
			buffer.writevectorf32x3(b, c + 1, v)
		else
			local x, y, z = v.X, v.Y, v.Z
			if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
				return b, c, FAIL
			end
			buffer.writef32(b, c + 1, x)
			buffer.writef32(b, c + 5, y)
			buffer.writef32(b, c + 9, z)
		end
		buffer.writeu8(b, c, TAG_VECTOR)
		c += 13
	elseif kind == "table" then
		if depth >= MAX_DEPTH then
			return b, c, FAIL
		end
		local left = s.GenericLeft - G_TABLE
		-- Every entry costs at least one slot, so the remaining budget bounds each
		-- walk.
		local most = left // G_SLOT
		if getmetatable(v) ~= nil then
			local copy = snapshot(v, most)
			if copy == nil then
				return b, c, FAIL
			end
			v = copy
		end
		local n = 0
		while v[n + 1] ~= nil do
			if n >= most then
				return b, c, FAIL
			end
			n += 1
		end
		left -= G_SLOT * n
		local m = 0
		for k in v do
			if not isArrayKey(k, n) then
				m += 1
				left -= G_KEY
				if left < 0 then
					return b, c, FAIL
				end
			end
		end
		if left < 0 then
			return b, c, FAIL
		end
		s.GenericLeft = left
		if c + 5 > s.Cap then
			b = grow(s, c + 5, c, b)
		end
		buffer.writeu8(b, c, TAG_TABLE)
		c = wvar(b, c + 1, n)
		local st
		for i = 1, n do
			b, c, st = put(s, b, c, v[i], depth + 1, stop)
			if st then
				return b, c, st
			end
		end
		if c + 4 > s.Cap then
			b = grow(s, c + 4, c, b)
		end
		c = wvar(b, c, m)
		for k, x in v do
			if not isArrayKey(k, n) then
				b, c, st = put(s, b, c, k, depth + 1, stop)
				if st then
					return b, c, st
				end
				b, c, st = put(s, b, c, x, depth + 1, stop)
				if st then
					return b, c, st
				end
			end
		end
	else
		return b, c, FAIL
	end
	if c > stop then
		return b, c, FAIL
	end
	return b, c, nil
end

function Generic.Encode(s: Shapes.Stream, b: buffer, c: number, value: any, maxBytes: number): (buffer, number, number?)
	return put(s, b, c, value, 0, c + maxBytes)
end

-- Decoding --------------------------------------------------------------------
-- Structural and budget errors below 30 stop the read. Value errors from 30 up still
-- consume the whole value.
local function get(r: Shapes.Reader, b: buffer, c: number, limit: number, depth: number): (number, number, any)
	if c >= limit then
		return Status.Truncated, c, nil
	end
	local tag = buffer.readu8(b, c)
	c += 1
	local skip = r.Skip
	if tag == TAG_NIL then
		return 0, c, nil
	elseif tag == TAG_FALSE then
		return 0, c, false
	elseif tag == TAG_TRUE then
		return 0, c, true
	elseif tag == TAG_I8 then
		if c + 1 > limit then
			return Status.Truncated, c, nil
		end
		return 0, c + 1, buffer.readi8(b, c)
	elseif tag == TAG_I16 then
		if c + 2 > limit then
			return Status.Truncated, c, nil
		end
		return 0, c + 2, buffer.readi16(b, c)
	elseif tag == TAG_I32 then
		if c + 4 > limit then
			return Status.Truncated, c, nil
		end
		return 0, c + 4, buffer.readi32(b, c)
	elseif tag == TAG_F64 then
		if c + 8 > limit then
			return Status.Truncated, c, nil
		end
		local x = buffer.readf64(b, c)
		if x - x ~= 0 then
			return Status.NonFinite, c + 8, nil
		end
		return 0, c + 8, x
	elseif tag == TAG_STRING or tag == TAG_BUFFER then
		local st, n
		st, n, c = rlen(b, c, limit)
		if st ~= 0 then
			return st, c, nil
		end
		if c + n > limit then
			return Status.Truncated, c, nil
		end
		if skip then
			return 0, c + n, nil
		end
		local left = r.GenericLeft - (G_STRING + n)
		if left < 0 then
			return Status.DecodeBudget, c, nil
		end
		r.GenericLeft = left
		if tag == TAG_STRING then
			return 0, c + n, buffer.readstring(b, c, n)
		end
		local out = buffer.create(n)
		buffer.copy(out, 0, b, c, n)
		return 0, c + n, out
	elseif tag == TAG_VECTOR then
		if c + 12 > limit then
			return Status.Truncated, c, nil
		end
		if VECTOR_IO then
			local v: vector = buffer.readvectorf32x3(b, c) :: any
			if v - v ~= ZERO then
				return Status.NonFinite, c + 12, nil
			end
			return 0, c + 12, v
		end
		local x, y, z = buffer.readf32(b, c), buffer.readf32(b, c + 4), buffer.readf32(b, c + 8)
		if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
			return Status.NonFinite, c + 12, nil
		end
		return 0, c + 12, Vector3.new(x, y, z)
	elseif tag == TAG_TABLE then
		if depth >= MAX_DEPTH then
			return Status.Malformed, c, nil
		end
		local st, n
		st, n, c = rlen(b, c, limit)
		if st ~= 0 then
			return st, c, nil
		end
		if n > limit - c then -- every item is at least one byte
			return Status.CountOverRemaining, c, nil
		end
		local out: { [any]: any }? = nil
		if not skip then
			local left = r.GenericLeft - (G_TABLE + G_SLOT * n)
			if left < 0 then
				return Status.DecodeBudget, c, nil
			end
			r.GenericLeft = left
			out = table.create(n)
		end
		local fail = 0
		local v
		for i = 1, n do
			st, c, v = get(r, b, c, limit, depth + 1)
			if st ~= 0 then
				if st < 30 then
					return st, c, nil
				end
				if fail == 0 then
					fail = st
				end
			elseif out then
				out[i] = v
			end
		end
		local m
		st, m, c = rlen(b, c, limit)
		if st ~= 0 then
			return st, c, nil
		end
		if 2 * m > limit - c then -- every pair is at least two bytes
			return Status.CountOverRemaining, c, nil
		end
		if out then
			local left = r.GenericLeft - G_KEY * m
			if left < 0 then
				return Status.DecodeBudget, c, nil
			end
			r.GenericLeft = left
		end
		local k
		for _ = 1, m do
			st, c, k = get(r, b, c, limit, depth + 1)
			if st ~= 0 then
				if st < 30 then
					return st, c, nil
				end
				if fail == 0 then
					fail = st
				end
			end
			local stv
			stv, c, v = get(r, b, c, limit, depth + 1)
			if stv ~= 0 then
				if stv < 30 then
					return stv, c, nil
				end
				if fail == 0 then
					fail = stv
				end
			end
			if st == 0 and stv == 0 and not skip then
				if k == nil then
					if fail == 0 then
						fail = Status.Range
					end
				elseif out and out[k] ~= nil then
					if fail == 0 then
						fail = Status.DuplicateKey
					end
				elseif out then
					out[k] = v
				end
			end
		end
		return fail, c, out
	end
	return Status.BadTag, c, nil
end

function Generic.Decode(r: Shapes.Reader, c: number, maxBytes: number): (number, number, any)
	local limit = r.Limit
	if c + maxBytes < limit then
		limit = c + maxBytes
	end
	return get(r, r.Buf, c, limit, 0)
end

-- Diagnostic sizes ------------------------------------------------------------
--- Diagnostic sizing omits generic charges. Raw-only diagnostics refuse custom
--- iteration.
function Generic.Size(value: any, maxBytes: number, rawOnly: boolean?): number?
	local function size(v: any, depth: number): number?
		local kind = type(v)
		if v == nil or kind == "boolean" then
			return 1
		elseif kind == "number" then
			if v - v ~= 0 then
				return nil
			end
			if v % 1 == 0 and v >= -2147483648 and v <= 2147483647 then
				return if v >= -128 and v <= 127 then 2 elseif v >= -32768 and v <= 32767 then 3 else 5
			end
			return 9
		elseif kind == "string" or kind == "buffer" then
			local n = if kind == "string" then #v else buffer.len(v)
			local groups = 1
			local x = n
			while x >= 128 do
				x //= 128
				groups += 1
			end
			return 1 + groups + n
		elseif kind == "vector" then
			local x, y, z = v.X, v.Y, v.Z
			if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
				return nil
			end
			return 13
		elseif kind == "table" then
			if depth >= MAX_DEPTH then
				return nil
			end
			local meta: any = getmetatable(v)
			if meta ~= nil then
				if rawOnly and (type(meta) ~= "table" or rawget(meta, "__iter") ~= nil) then
					return nil
				end
				-- Each entry needs at least one byte, so maxBytes bounds all three
				-- walks.
				local copy = if rawOnly then rawSnapshot(v, maxBytes) else snapshot(v, maxBytes)
				if copy == nil then
					return nil
				end
				v = copy
			end
			local total = 1
			local n = 0
			while v[n + 1] ~= nil do
				n += 1
				local item = size(v[n], depth + 1)
				if item == nil then
					return nil
				end
				total += item
				if total > maxBytes then
					return nil
				end
			end
			local m = 0
			for k, x in v do
				if not isArrayKey(k, n) then
					m += 1
					local ks, xs = size(k, depth + 1), size(x, depth + 1)
					if ks == nil or xs == nil then
						return nil
					end
					total += ks + xs
					if total > maxBytes then
						return nil
					end
				end
			end
			local function groups(x: number): number
				local g = 1
				while x >= 128 do
					x //= 128
					g += 1
				end
				return g
			end
			return total + groups(n) + groups(m)
		end
		return nil
	end
	local n = size(value, 0)
	if n == nil or n > maxBytes then
		return nil
	end
	return n
end

-- Custom codecs ---------------------------------------------------------------
function Generic.EncodeCustom(
	spec: Shapes.CustomSpec,
	s: Shapes.Stream,
	b: buffer,
	c: number,
	value: any,
	c2s: boolean?
): (buffer, number, number?)
	local max = spec.MaxSize
	if c + max > s.Cap then
		b = grow(s, c + max, c, b)
	end
	local n = spec.Write(b, c, value)
	if type(n) ~= "number" or n % 1 ~= 0 or n < spec.MinSize or n > max then
		return b, c, FAIL
	end
	if c2s then
		-- A server refusal counts against the player, so the client tries Read and
		-- Validate first. Later fields can follow this one. Give Read the full maximum
		-- so a reader that consumes those fields also fails here.
		local ok, back, read = Signal.SealedRead(spec.Read, b, c, max)
		if not ok then
			error(`t.Custom("{spec.Id}"): Read raised: {Signal.Text(Signal.Refusal(back, "it must not yield"))}`, 0)
		elseif read ~= n then
			error(`t.Custom("{spec.Id}"): Read took {Signal.Text(read)} bytes where Write wrote {n}`, 0)
		end
		value = back
	end
	local check = spec.Validate
	if check ~= nil and check(value) ~= true then
		if c2s then
			error(`t.Custom("{spec.Id}"): Validate refuses the value that Read returns for it`, 0)
		end
		return b, c, FAIL
	end
	local left = s.GenericLeft - (G_TABLE + n)
	if left < 0 then
		return b, c, FAIL
	end
	s.GenericLeft = left
	return b, c + n, nil
end

function Generic.DecodeCustom(spec: Shapes.CustomSpec, r: Shapes.Reader, c: number): (number, number, any)
	local available = r.Limit - c
	if available > spec.MaxSize then
		available = spec.MaxSize
	end
	if available < spec.MinSize then
		return Status.Truncated, c, nil
	end
	-- Read and Validate may not yield. A yielding validator does not strike the sender.
	local ok, value, n = Signal.SealedRead(spec.Read, r.Buf, c, available)
	if not ok or type(n) ~= "number" or n % 1 ~= 0 or n < spec.MinSize or n > available then
		if not ok and r.Direction == "C2S" then
			r.ReadFailure = Signal.Text(value)
		end
		return Status.Malformed, c, nil
	end
	c += n
	if not r.Skip then
		local left = r.GenericLeft - (G_TABLE + n)
		if left < 0 then
			return Status.DecodeBudget, c, nil
		end
		r.GenericLeft = left
	end
	local check = spec.Validate
	if check ~= nil then
		local okValid, valid = Signal.Sealed1(check, value)
		if not okValid and valid == Signal.Yield then
			return Status.CustomYielded, c, nil
		elseif not okValid or valid ~= true then
			return Status.CustomInvalid, c, nil
		end
	end
	return 0, c, value
end

return Generic
