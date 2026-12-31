--!native
--!optimize 2
--!strict
-- Each struct array plan resolves field kinds once for the loops that read and write
-- its elements.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Utf8 = require(script.Parent.Utf8)
local Refs = require(script.Parent.Refs)
local PUT = require(script.Parent.Put)
local Writer = require(script.Parent.Writer)
local Reader = require(script.Parent.Reader)

type Stream = Shapes.Stream
type Reader = Shapes.Reader

local Status = Const.Status
local FAIL = Status.EncodeFail
local TRUNC = Status.Truncated
local PADDING, NONFINITE, BADSTRING, OVERMAX = Status.Padding, Status.NonFinite, Status.String, Status.CountOverMax
local RANGE = Status.Range
local F32_MAX = 3.4028234663852886e38
local U8, U16, F32, VEC3, INST, STRING, OPT, STRUCT =
	Ops.U8, Ops.U16, Ops.F32, Ops.VEC3, Ops.INST, Ops.STRING, Ops.OPT, Ops.STRUCT
local ENUMH = Ops.ENUMH
local POW2 = Ops.Pow2
local CHARGE_STRING = Ops.ChargeString
local writeu8, writeu16, writef32 = buffer.writeu8, buffer.writeu16, buffer.writef32
local readu8, readu16, readf32 = buffer.readu8, buffer.readu16, buffer.readf32
local readvectorf32x3, writevectorf32x3 = buffer.readvectorf32x3, buffer.writevectorf32x3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local writestring, readstring = buffer.writestring, buffer.readstring
local clone = table.clone
local band = bit32.band
local grow = Writer.Grow
local wvar = Writer.VarUInt
local writeHeader = Writer.Header
local writeField = Writer.WriteValue
local rvar = Reader.Var
local readField = Reader.ReadField
local readInst = Reader.Inst
local readHeader = Reader.Header
local note = Reader.Note
local GET = Reader.Get
local utf8Buffer = Utf8.Buffer
local checkClass = Refs.CheckClass
local bindTag = Refs.BindTag

local K_U8, K_U16, K_F32, K_STR, K_OSTR, K_VEC3, K_INST, K_SCALAR, K_ENUM, K_ANY = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10

local EMPTY: { [any]: number } = {}

local Items = {}

type ItemsWriter = (s: Stream, b: buffer, c: number, v: { any }, n: number) -> (buffer, number, number?)
type ItemsReader = (r: Reader, c: number, n: number, out: { any }?) -> (number, number)

-- Unsupported flags or item shapes fall back to the per-element codec.
local function shape(p: any): (any, { number }?, { any }?)
	local rowBits = p.RowBits
	local P = if rowBits then p.Row else p.Item
	if P.Op ~= STRUCT or P.Template == nil or (rowBits and rowBits > 24) then
		return P, nil, nil
	end
	for j = 1, P.NFlags do
		if P.FlagKind[j] == 3 and P.FlagPlan[j].Op ~= ENUMH then
			return P, nil, nil
		end
	end
	local n = P.N
	local codes, plans = table.create(n, K_ANY), table.create(n)
	for i = 1, n do
		local op, sub = P.Ops[i], P.Subs[i]
		local code = K_ANY
		if op == U8 then
			code = K_U8
		elseif op == U16 then
			code = K_U16
		elseif op == F32 then
			code = K_F32
		elseif op == STRING then
			code = K_STR
		elseif op == OPT and sub.Inner.Op == STRING then
			code, sub = K_OSTR, sub.Inner
		elseif op == VEC3 then
			code = K_VEC3
		elseif op == INST then
			code = K_INST
		elseif op == ENUMH then
			code = K_ENUM
		elseif PUT[op] then
			code = K_SCALAR
		end
		codes[i], plans[i] = code, sub
	end
	return P, codes, plans
end

-- Keep string limits and policies in field order to avoid looking them up in the plan
-- for every element.
local function stringMeta(
	N: number,
	codes: { number },
	plans: { any }
): ({ number }, { number }, { any }, { any }, { any })
	local maxLens, minLens, policies, allowCtrls, noRiches =
		table.create(N, 0), table.create(N, 0), table.create(N, false), table.create(N, false), table.create(N, false)
	for i = 1, N do
		local code = codes[i]
		if code == K_STR or code == K_OSTR then
			local sp = plans[i]
			maxLens[i], minLens[i], policies[i] = sp.MaxLength, sp.MinLength, sp.Policy
			allowCtrls[i], noRiches[i] = sp.AllowControl, sp.NoRichText
		end
	end
	return maxLens, minLens, policies, allowCtrls, noRiches
end

-- Writing arrays --------------------------------------------------------------
function Items.Writer(p: any): ItemsWriter?
	local P, codes, plans = shape(p)
	if codes == nil or plans == nil then
		return nil
	end
	local nf, N = P.NFlags, P.N
	local fk, fmask, fkind = P.FlagKeys, P.FlagMask, P.FlagKind
	local f1, f2, f3, f4 = fk[1], fk[2], fk[3], fk[4]
	local m1, m2, m3, m4 = fmask[1], fmask[2], fmask[3], fmask[4]
	local q1, q2, q3, q4 = fkind[1], fkind[2], fkind[3], fkind[4]
	local indexes = table.create(nf, EMPTY) -- bits by enum member for each header field
	-- A custom writer can see the capacity, so keep writeScope's reservation for short
	-- strings when the header includes an enum.
	local general, shortPrefix = nf > 4, 4
	for f = 1, nf do
		if fkind[f] == 3 then
			general, shortPrefix = true, 1
			local bits: { [any]: number } = {}
			for member, index in P.FlagPlan[f].Index do
				bits[member] = index * fmask[f]
			end
			indexes[f] = bits
		end
	end
	local keys, rest = P.Keys, P.Rest
	local block, retained, hbytes = P.Block, P.Retained, P.HeaderBytes
	local rowBits = p.RowBits or 0
	local maxLens, minLens, policies, allowCtrls, noRiches = stringMeta(N, codes, plans)
	return function(s: Stream, b: buffer, c: number, v: { any }, n: number): (buffer, number, number?)
		local rp = c -- bit row before the element bodies
		if rowBits > 0 then
			c += (n * rowBits + 7) // 8
		end
		local acc, pos, heap = 0, 0, 0
		for j = 1, n do
			local e = v[j]
			if type(e) ~= "table" then
				return b, c, FAIL
			end
			if c + block > s.Cap then
				b = grow(s, c + block, c, b)
			end
			-- Check flags in scope order. Reading a later key first could call a
			-- throwing __index before the invalid flag is reported.
			local bits = 0
			if general then
				for f = 1, nf do
					local y = e[fk[f]]
					local kind = fkind[f]
					if kind == 3 then
						local add = indexes[f][y]
						if add == nil then
							return b, c, FAIL
						end
						bits += add
					elseif kind == 2 then
						if y ~= nil then
							bits += fmask[f]
						end
					elseif y == true then
						bits += fmask[f]
					elseif y ~= false then
						return b, c, FAIL
					end
				end
			elseif nf > 0 then
				local y = e[f1]
				if q1 == 2 then
					if y ~= nil then
						bits = m1
					end
				elseif y == true then
					bits = m1
				elseif y ~= false then
					return b, c, FAIL
				end
				if nf > 1 then
					y = e[f2]
					if q2 == 2 then
						if y ~= nil then
							bits += m2
						end
					elseif y == true then
						bits += m2
					elseif y ~= false then
						return b, c, FAIL
					end
					if nf > 2 then
						y = e[f3]
						if q3 == 2 then
							if y ~= nil then
								bits += m3
							end
						elseif y == true then
							bits += m3
						elseif y ~= false then
							return b, c, FAIL
						end
						if nf > 3 then
							y = e[f4]
							if q4 == 2 then
								if y ~= nil then
									bits += m4
								end
							elseif y == true then
								bits += m4
							elseif y ~= false then
								return b, c, FAIL
							end
						end
					end
				end
			end
			if rowBits > 0 then
				acc += bits * POW2[pos]
				pos += rowBits
				while pos >= 8 do
					writeu8(b, rp, acc % 256)
					rp += 1
					acc //= 256
					pos -= 8
				end
			elseif hbytes == 1 then
				writeu8(b, c, bits)
				c += 1
			elseif hbytes > 0 then
				c = writeHeader(b, c, hbytes, bits)
			end
			for i = 1, N do
				local code = codes[i]
				local x = e[keys[i]]
				if code == K_U8 then
					if band(x, 255) ~= x then
						return b, c, FAIL
					end
					writeu8(b, c, x)
					c += 1
				elseif code == K_U16 then
					if band(x, 65535) ~= x then
						return b, c, FAIL
					end
					writeu16(b, c, x)
					c += 2
				elseif code == K_STR or code == K_OSTR then
					if x ~= nil or code == K_STR then
						if type(x) ~= "string" then
							return b, c, FAIL
						end
						local len = #x
						if len > maxLens[i] or len < minLens[i] then
							return b, c, FAIL
						end
						local need = c + (if len < 128 then shortPrefix else 4) + len + rest[i]
						if need > s.Cap then
							b = grow(s, need, c, b)
						end
						if len < 128 then
							writeu8(b, c, len)
							c += 1
						else
							c = wvar(b, c, len)
						end
						writestring(b, c, x, len)
						if policies[i] and not utf8Buffer(b, c, len, allowCtrls[i], noRiches[i]) then
							return b, c, FAIL
						end
						heap += CHARGE_STRING + len
						c += len
					end
				elseif code == K_F32 then
					if not (x >= -F32_MAX and x <= F32_MAX) then
						return b, c, FAIL
					end
					writef32(b, c, x)
					c += 4
				elseif code == K_VEC3 then
					if VECTOR_IO and type(x) == "vector" then
						if x - x ~= ZERO then
							return b, c, FAIL
						end
						writevectorf32x3(b, c, x)
					else
						local vx, vy, vz = x.X, x.Y, x.Z
						if vx - vx ~= 0 or vy - vy ~= 0 or vz - vz ~= 0 then
							return b, c, FAIL
						end
						writef32(b, c, vx)
						writef32(b, c + 4, vy)
						writef32(b, c + 8, vz)
					end
					c += 12
				elseif code == K_INST then
					local sp = plans[i]
					if not checkClass(x, sp.ClassName, sp.C2S) then
						return b, c, FAIL
					end
					local refN = s.RefN + 1
					s.Refs[refN] = x
					s.RefN = refN
					if sp.Bind then
						writeu16(b, c, bindTag(x))
						c += 2
					end
				elseif code == K_SCALAR then
					local sp = plans[i]
					if PUT[sp.Op](sp, b, c, x) then
						return b, c, FAIL
					end
					c += sp.Size
				elseif code ~= K_ENUM then -- enums are in the header
					local st
					b, c, st = writeField(plans[i], s, b, c, x)
					if st then
						return b, c, st
					end
					local need = c + rest[i]
					if need > s.Cap then
						b = grow(s, need, c, b)
					end
				end
			end
		end
		if pos > 0 then
			writeu8(b, rp, acc)
		end
		-- Array charges commit on success. A failed encode restores the stream's heap
		-- budget.
		s.Heap += heap + n * retained
		return b, c, nil
	end
end

-- Reading arrays --------------------------------------------------------------
function Items.Reader(p: any): ItemsReader?
	local P, codes, plans = shape(p)
	if codes == nil or plans == nil then
		return nil
	end
	local N = P.N
	local keys, shifts, rest = P.Keys, P.Shifts, P.RestMin
	local nb, bk, bm = P.NBools, P.BoolKeys, P.BoolMasks
	local minBlock, retained, hbytes, headerLimit = P.MinBlock, P.Retained, P.HeaderBytes, P.HeaderLimit
	local template = P.Template
	local rowBits = p.RowBits or 0
	local rowLimit = POW2[rowBits]
	local hbits = if rowBits > 0 then rowBits else P.HeaderBits
	local hlimit = POW2[hbits]
	-- With up to four header bits, each header value has a frozen template with its
	-- Bools already set.
	local templates: { any }? = nil
	if hbits <= 4 and nb > 0 then
		local list = table.create(hlimit)
		for h = 0, hlimit - 1 do
			local t = clone(template)
			for j = 1, nb do
				t[bk[j]] = (h // bm[j]) % 2 == 1
			end
			list[h + 1] = table.freeze(t)
		end
		templates = list
	end
	local maxLens, minLens, policies, allowCtrls, noRiches = stringMeta(N, codes, plans)
	local shiftDivs = table.create(N, 1)
	for i = 1, N do
		shiftDivs[i] = POW2[shifts[i]] or 1
	end
	return function(r: Reader, c: number, n: number, out: { any }?): (number, number)
		local b = r.Buf
		local limit = r.Limit
		local rp = c -- the row's next byte
		if rowBits > 0 then
			c += (n * rowBits + 7) // 8
		end
		-- The accumulator holds unread row bits. Add pending heap charges before every
		-- return.
		local acc, pos, heap = 0, 0, 0
		for j = 1, n do
			local h = 0
			if rowBits > 0 then
				while pos < rowBits do
					acc += readu8(b, rp) * POW2[pos]
					rp += 1
					pos += 8
				end
				h = acc % rowLimit
				acc //= rowLimit
				pos -= rowBits
			end
			if out then
				heap += retained
			end
			if c + minBlock > limit then
				r.HeapUsed += heap
				return TRUNC, c
			end
			if hbytes > 0 then
				h = if hbytes == 1 then readu8(b, c) else readHeader(b, c, hbytes)
				c += hbytes
				if h >= headerLimit then
					note(r, PADDING, P)
				end
			end
			local t: any = nil
			if out then
				local list = templates
				if list then
					t = clone(list[h % hlimit + 1])
				else
					t = clone(template)
					for f = 1, nb do
						t[bk[f]] = (h // bm[f]) % 2 == 1
					end
				end
				out[j] = t
			end
			for i = 1, N do
				local code = codes[i]
				if code == K_U8 then
					if t then
						t[keys[i]] = readu8(b, c)
					end
					c += 1
				elseif code == K_U16 then
					if t then
						t[keys[i]] = readu16(b, c)
					end
					c += 2
				elseif code == K_F32 then
					local x = readf32(b, c)
					if x - x ~= 0 then
						note(r, NONFINITE, plans[i])
					end
					if t then
						t[keys[i]] = x
					end
					c += 4
				elseif code == K_VEC3 then
					if VECTOR_IO then
						local v: vector = readvectorf32x3(b, c) :: any
						if v - v ~= ZERO then
							note(r, NONFINITE, plans[i])
						end
						if t then
							t[keys[i]] = v
						end
					else
						local x, y, z = readf32(b, c), readf32(b, c + 4), readf32(b, c + 8)
						if x - x ~= 0 or y - y ~= 0 or z - z ~= 0 then
							note(r, NONFINITE, plans[i])
						end
						if t then
							t[keys[i]] = vector.create(x, y, z)
						end
					end
					c += 12
				elseif code == K_STR or code == K_OSTR then
					local x: string? = nil
					if code == K_STR or (h // shiftDivs[i]) % 2 == 1 then
						if c >= limit then
							r.HeapUsed += heap
							return TRUNC, c
						end
						local len = readu8(b, c)
						if len < 128 then
							c += 1
						else
							local st
							st, len, c = rvar(b, c, limit, 4)
							if st ~= 0 then
								r.HeapUsed += heap
								return st, c
							end
						end
						if len > maxLens[i] then
							r.HeapUsed += heap
							return OVERMAX, c
						elseif c + len > limit then
							r.HeapUsed += heap
							return TRUNC, c
						elseif len < minLens[i] then
							note(r, RANGE, plans[i])
						elseif policies[i] and not utf8Buffer(b, c, len, allowCtrls[i], noRiches[i]) then
							note(r, BADSTRING, plans[i])
						elseif t then
							heap += CHARGE_STRING + len
							x = readstring(b, c, len)
						end
						c += len
					end
					if t then
						t[keys[i]] = x
					end
					if c + rest[i] > limit then
						r.HeapUsed += heap
						return TRUNC, c
					end
				elseif code == K_SCALAR or code == K_ENUM then
					local sp = plans[i]
					local x = GET[sp.Op](sp, r, b, c, h, shifts[i])
					if t then
						t[keys[i]] = x
					end
					c += sp.Size
				else
					local st, x
					if code == K_INST then
						st, c, x = readInst(plans[i], r, c, false)
					else
						st, c, x = readField(plans[i], r, c, h, shifts[i])
					end
					if st ~= 0 then
						r.HeapUsed += heap
						return st, c
					end
					if t then
						t[keys[i]] = x
					end
					if c + rest[i] > limit then
						r.HeapUsed += heap
						return TRUNC, c
					end
				end
			end
		end
		r.HeapUsed += heap
		return 0, c
	end
end

return Items
