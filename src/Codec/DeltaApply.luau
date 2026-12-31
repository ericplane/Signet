--!native
--!optimize 2
--!strict
-- Validates and applies delta records to the client's image. The published value is
-- read-only so unchanged elements can be shared across updates.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Delta = require(script.Parent.Delta)
local ReadField = require(script.Parent.Reader).ReadField

type Reader = Shapes.Reader

local Status = Const.Status
local OK = Status.Ok
local TRUNC = Status.Truncated
local RANGE = Status.Range
local PADDING = Status.Padding
local LONG = Status.VarIntTooLong
local OVER = Status.CountOverMax
local BASE = Status.DeltaBase
local DUP = Status.DuplicateKey
local NONFINITE = Status.NonFinite
local POW2 = Ops.Pow2
local U8, U16, U32, I8, I16, I32, F32, VEC3 = Ops.U8, Ops.U16, Ops.U32, Ops.I8, Ops.I16, Ops.I32, Ops.F32, Ops.VEC3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local LENGTH_GROUPS = Const.Wire.LengthGroups
local BOOL, INDEX, XOR, WHOLE = Delta.Bool, Delta.Index, Delta.Xor, Delta.Whole
local varLen, readLE, lowerBound = Delta.VarLen, Delta.ReadLE, Delta.LowerBound

local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32
local readi8, readi16, readi32, readf32 = buffer.readi8, buffer.readi16, buffer.readi32, buffer.readf32
local readvectorf32x3 = buffer.readvectorf32x3
local writeu8, writeu16, writeu32 = buffer.writeu8, buffer.writeu16, buffer.writeu32
local bxor = bit32.bxor
local bcopy, bcreate, blen = buffer.copy, buffer.create, buffer.len
local readstring, writestring = buffer.readstring, buffer.writestring
local clone, freeze, isfrozen = table.clone, table.freeze, table.isfrozen

local Apply = {}

-- A new element must supply every field that lacks a zero.
local NO_ZERO = newproxy()
local NO_KEYS: { any } = freeze({}) :: any
local NO_SET: { [any]: boolean } = freeze({}) :: any

-- Map elements follow their encoded keys in byte order. LKeys holds the corresponding
-- decoded keys.
export type Rx = {
	Held: number,
	N: number,
	Num: buffer,
	Vals: any,
	Keys: { string },
	LKeys: { any },
	Set: { [any]: boolean },
	Out: { [any]: any },
	Chg: { any }?, -- keys changed by the last update for observers in Wire/Records
}

local rxFlags: { number } = {} -- F bits per listed element
local rxElems: { number } = {} -- element index of each listed element
local rxLens: { number } = {} -- XOR lengths in order
local rxList: { number } = {} -- kept elements named by index gaps
local rxRm: { number } = {} -- a map's removed base elements
local rmBytes: { [string]: boolean } = {} -- encoded keys of removed entries
-- The merge also checks for collisions between decoded keys.
local rmKeys: { [any]: boolean } = {}
local insKeys: { [any]: boolean } = {}
local tmp: { any } = {}
local stNum = bcreate(64)
local stVals: { any } = {}
local stN = 0

local function writeLE(b: buffer, at: number, w: number, v: number)
	if w == 1 then
		writeu8(b, at, v)
	elseif w == 2 then
		writeu16(b, at, v)
	elseif w == 3 then
		writeu16(b, at, v % 65536)
		writeu8(b, at + 2, v // 65536)
	else
		writeu32(b, at, v)
	end
end

-- Reads the shortest LEB128 representation in at most `groups` groups.
local function readVar(b: buffer, c: number, limit: number, groups: number): (number, number, number)
	local v, mul = 0, 1
	for g = 1, groups do
		if c >= limit then
			return TRUNC, 0, c
		end
		local x = readu8(b, c)
		c += 1
		if x < 128 then
			if x == 0 and g > 1 then
				return LONG, 0, c
			end
			return OK, v + x * mul, c
		end
		v += (x - 128) * mul
		mul *= 128
	end
	return LONG, 0, c
end

local function decodeAt(f: any, r: Reader, b: buffer, at: number): (number, any)
	local op = f.Plan.Op
	if op == U16 then
		return OK, readu16(b, at)
	elseif op == U8 then
		return OK, readu8(b, at)
	elseif op == F32 then
		local x = readf32(b, at)
		if x - x ~= 0 then
			return NONFINITE, nil
		end
		return OK, x
	elseif op == VEC3 then
		if VECTOR_IO then
			local v: vector = readvectorf32x3(b, at) :: any
			if v - v ~= ZERO then
				return NONFINITE, nil
			end
			return OK, v
		end
	elseif op == U32 then
		return OK, readu32(b, at)
	elseif op == I16 then
		return OK, readi16(b, at)
	elseif op == I32 then
		return OK, readi32(b, at)
	elseif op == I8 then
		return OK, readi8(b, at)
	end
	local buf, limit, skip = r.Buf, r.Limit, r.Skip
	r.Buf = b
	r.Limit = blen(b)
	r.Skip = false
	r.FailStatus = 0
	local st, _, v = ReadField(f.Plan, r, at, 0, 0)
	if st == OK then
		st = r.FailStatus
	end
	r.Buf = buf
	r.Limit = limit
	r.Skip = skip
	return st, v
end

-- Initial values --------------------------------------------------------------
-- Freeze plain tables recursively. A metatable marks a game object such as a t.Wrap
-- value, which must stay untouched.
local function seal(v: any): any
	if type(v) == "table" and not isfrozen(v) and getmetatable(v) == nil then
		for k, x in v do
			seal(k)
			seal(x)
		end
		freeze(v)
	end
	return v
end

local function wholeZero(f: any, r: Reader, bytes: string | false): any
	if not bytes then
		return NO_ZERO
	end
	local zb = bcreate(#bytes)
	writestring(zb, 0, bytes)
	local buf, limit, skip = r.Buf, r.Limit, r.Skip
	r.Buf, r.Limit, r.Skip = zb, #bytes, false
	local st = f.Codec.Decode(r, 0, tmp, 1)
	r.Buf, r.Limit, r.Skip = buf, limit, skip
	local z = if st == OK then seal(tmp[1]) else NO_ZERO
	tmp[1] = nil
	return z
end

local function zeros(plan: any, r: Reader)
	if plan.Zeros then
		return
	end
	Delta.Compile(plan)
	local zeroNum = plan.ZeroNum
	for _, f in plan.Fields do
		local class = f.Class
		if class == BOOL then
			f.Zero = false
		elseif f.ArrivalRelative then
			plan.ArrivalRelative = true -- decode on each keyframe or insertion
		elseif class == WHOLE then
			f.Zero = wholeZero(f, r, (plan.ZeroWhole :: any)[f.Slot])
		else
			local st, v = decodeAt(f, r, zeroNum, f.Off)
			f.Zero = if st == OK then v else NO_ZERO
		end
	end
	plan.Zeros = true
end

local function zeroElement(plan: any): any
	if not plan.Struct then
		return (plan.Fields[1] :: any).Zero
	end
	local e = {}
	for _, f in plan.Fields do
		local z = f.Zero
		if z ~= NO_ZERO then
			e[f.Key] = z
		end
	end
	return e
end

-- Merge kept and inserted entries in encoded key order. Refuse duplicate or reinserted
-- keys and decoded keys that collide.
local function merge(
	rx: Rx,
	lead: number,
	nRm: number,
	m: number,
	nNew: number,
	numW: number,
	num: buffer,
	vals: { any },
	keys: { string },
	lkeys: { any }
): (number, buffer, { any }, { string }, { any })
	if nNew == m then
		return OK, num, vals, keys, lkeys
	end
	local set = if lead == 0 then NO_SET else rx.Set
	table.clear(rmBytes)
	table.clear(rmKeys)
	table.clear(insKeys)
	if lead ~= 0 then
		for x = 1, nRm do
			local i = rxRm[x]
			rmBytes[rx.Keys[i]] = true
			rmKeys[rx.LKeys[i]] = true
		end
	end
	for q = m + 1, nNew do
		local lk = lkeys[q]
		if rmBytes[keys[q]] then
			return RANGE, num, vals, keys, lkeys
		elseif (set[lk] and not rmKeys[lk]) or insKeys[lk] then
			return DUP, num, vals, keys, lkeys
		end
		insKeys[lk] = true
	end
	local fNum = bcreate(nNew * numW)
	local fVals: { any }, fKeys: { string }, fLKeys: { any } =
		table.create(nNew) :: any, table.create(nNew) :: any, table.create(nNew) :: any
	local d = 0
	local function run(from: number, to: number)
		local len = to - from + 1
		if len > 0 then
			bcopy(fNum, d * numW, num, (from - 1) * numW, len * numW)
			table.move(vals, from, to, d + 1, fVals)
			table.move(keys, from, to, d + 1, fKeys)
			table.move(lkeys, from, to, d + 1, fLKeys)
			d += len
		end
	end
	local a = 1
	for q = m + 1, nNew do
		local kb = keys[q]
		local lo = lowerBound(keys, a, m + 1, kb) -- the first kept key above kb
		if lo <= m and keys[lo] == kb then
			return RANGE, num, vals, keys, lkeys
		end
		run(a, lo - 1)
		run(q, q)
		a = lo
	end
	run(a, m)
	return OK, fNum, fVals, fKeys, fLKeys
end

local readRecord: (plan: any, rx: Rx, r: Reader, c: number, out: { any }, at: number) -> (number, number)

-- Applying a record -----------------------------------------------------------
--- Commit the image only after the whole record validates. After a recoverable value
--- error, continue reading to the record boundary.
function Apply.Read(plan: any, rx: Rx, r: Reader, c: number, out: { any }, at: number): (number, number)
	local status, nextC = readRecord(plan, rx, r, c, out, at)
	if status ~= OK then
		rx.Held = 0
	end
	for i = 1, stN do
		stVals[i] = nil
	end
	stN = 0
	return status, nextC
end

function readRecord(plan: any, rx: Rx, r: Reader, c: number, out: { any }, at: number): (number, number)
	zeros(plan, r)
	local b, limit = r.Buf, r.Limit
	if c >= limit then
		return TRUNC, c
	end
	local lead = readu8(b, c)
	c += 1
	local fields, F = plan.Fields, plan.F
	local numW = plan.NumW
	local array, keyed = plan.Array, plan.Keyed
	local fail = if lead == 0 or (rx.Held ~= 0 and lead == rx.Held) then OK else BASE
	local oldN = if lead == 0 then 0 else rx.N
	local oldNum = if lead == 0 then plan.ZeroNum else rx.Num
	local nOld, nNew = 0, 1
	local st
	if array then
		st, nOld, c = readVar(b, c, limit, LENGTH_GROUPS)
		if st ~= OK then
			return st, c
		end
		st, nNew, c = readVar(b, c, limit, LENGTH_GROUPS)
		if st ~= OK then
			return st, c
		end
		if nOld > plan.Max or nNew > plan.Max then
			return OVER, c
		end
		if fail == OK and nOld ~= oldN then
			fail = BASE
		elseif fail == OK and nNew < plan.Min then
			fail = RANGE
		end
	end
	-- A zero removal header selects a base-entry bitmap. Otherwise the header is one
	-- plus the number of index gaps.
	local hr, nRm, rmLen = 0, 0, 0
	if keyed then
		st, hr, c = readVar(b, c, limit, LENGTH_GROUPS)
		if st ~= OK then
			return st, c
		end
		if hr > 0 then
			nRm = hr - 1
			if nRm > nOld then
				return OVER, c
			end
			local index = 0
			for j = 1, nRm do
				local g
				local from = c
				st, g, c = readVar(b, c, limit, LENGTH_GROUPS)
				if st ~= OK then
					return st, c
				end
				rmLen += c - from
				index += g
				if (g == 0 or index > nOld) and fail == OK then
					fail = RANGE
				end
				rxRm[j] = index
			end
		end
	end
	local m = if keyed then nOld - nRm elseif array then math.min(nOld, nNew) else 0
	-- A zero change header selects a kept-entry bitmap. Otherwise the header is one
	-- plus the number of index gaps.
	local h, k, gapBytes = 0, 0, 0
	if array then
		st, h, c = readVar(b, c, limit, LENGTH_GROUPS)
		if st ~= OK then
			return st, c
		end
		if h > 0 then
			k = h - 1
			if k > m then
				return OVER, c
			end
			local index = 0
			for j = 1, k do
				local g
				local from = c
				st, g, c = readVar(b, c, limit, LENGTH_GROUPS)
				if st ~= OK then
					return st, c
				end
				gapBytes += c - from
				index += g
				if (g == 0 or index > m) and fail == OK then
					fail = RANGE
				end
				rxList[j] = index
			end
		end
	end
	-- The bit section carries element and field masks and XOR lengths, low bits first.
	local bits, have = 0, 0
	local function take(n: number): number?
		while have < n do
			if c >= limit then
				return nil
			end
			bits += readu8(b, c) * POW2[have]
			c += 1
			have += 8
		end
		local scale = POW2[n]
		local v = bits % scale
		bits = (bits - v) / scale
		have -= n
		return v
	end
	if keyed then
		if hr == 0 then
			local prev = 0
			for i = 1, nOld do
				local e = take(1)
				if e == nil then
					return TRUNC, c
				end
				if e == 1 then
					nRm += 1
					rxRm[nRm] = i
					rmLen += varLen(i - prev)
					prev = i
				end
			end
			-- The shorter encoding is required. A bitmap wins ties.
			if 8 * (rmLen + varLen(nRm + 1) - 1) < nOld and fail == OK then
				fail = RANGE
			end
			m = nOld - nRm
			if k > m then
				return OVER, c
			elseif k > 0 and rxList[k] > m and fail == OK then
				fail = RANGE
			end
		elseif 8 * (rmLen + varLen(hr) - 1) >= nOld and fail == OK then
			fail = RANGE
		end
		if nNew < m then
			return OVER, c
		end
	end
	local listed = 0 -- elements indexed in rxFlags and rxElems
	local lens = 0
	-- Each listed element has F field bits followed by lengths for changed XOR fields.
	-- Implied field bits are all ones.
	local function fieldBits(index: number, all: boolean): number?
		listed += 1
		rxElems[listed] = index
		local base = (listed - 1) * F
		local any = 0
		local i = 1
		while i <= F do
			local last = math.min(F, i + 23)
			local v: number? = POW2[last - i + 1] - 1
			if all then
				v = take(last - i + 1)
				if v == nil then
					return nil
				end
			end
			local x = v :: number
			if x ~= 0 then
				any = 1
			end
			for j = i, last do
				rxFlags[base + j] = x % 2
				x //= 2
			end
			i = last + 1
		end
		for j = 1, F do
			local f = fields[j]
			if rxFlags[base + j] == 1 and f.Class == XOR then
				local lb = f.LBits
				local x = take(lb * f.Comps)
				if x == nil then
					return nil
				end
				local scale = POW2[lb]
				for _ = 1, f.Comps do
					lens += 1
					rxLens[lens] = x % scale
					x //= scale
				end
			end
		end
		return any
	end
	if h > 0 then
		for j = 1, k do
			local got = fieldBits(rxList[j], F > 1)
			if got == nil then
				return TRUNC, c
			elseif got == 0 and fail == OK then
				fail = RANGE
			end
		end
		if 8 * (gapBytes + varLen(h) - 1) >= m and fail == OK then
			fail = RANGE
		end
	elseif array then
		local prev = 0
		for i = 1, m do
			local e = take(1)
			if e == nil then
				return TRUNC, c
			end
			if e == 1 then
				local got = fieldBits(i, F > 1)
				if got == nil then
					return TRUNC, c
				elseif got == 0 and fail == OK then
					fail = RANGE
				end
				k += 1
				gapBytes += varLen(i - prev)
				prev = i
			end
		end
		if 8 * (gapBytes + varLen(k + 1) - 1) < m and fail == OK then
			fail = RANGE
		end
	end
	for i = m + 1, nNew do
		if fieldBits(i, true) == nil then
			return TRUNC, c
		end
	end
	if bits ~= 0 and fail == OK then
		fail = PADDING -- the last byte's unused bits
	end
	-- Stage kept elements first, then additions relative to zero.
	local live = fail == OK
	-- When the keys match, stage only listed changes until the whole record validates.
	local same = keyed and lead ~= 0 and nRm == 0 and nNew == oldN
	local newNum = if same then stNum else bcreate(nNew * numW)
	local vals: any = nil
	local keys: { string } = NO_KEYS :: any
	local lkeys: { any } = NO_KEYS
	if live then
		-- The same timestamp bytes stand for a later time at a later keyframe or
		-- insertion.
		if plan.ArrivalRelative and (lead == 0 or (array and nNew > m)) then
			for _, f in plan.WholeFields do
				if f.ArrivalRelative then
					f.Zero = wholeZero(f, r, (plan.ZeroWhole :: any)[f.Slot])
				end
			end
		end
		if same then
			vals, keys, lkeys = rx.Vals, rx.Keys, rx.LKeys -- shared immutable key arrays
			if listed * numW > blen(stNum) then
				stNum = bcreate(math.max(listed * numW, 2 * blen(stNum)))
				newNum = stNum
			end
			stN = listed
		elseif keyed then
			vals, keys, lkeys = table.create(nNew), table.create(nNew) :: any, table.create(nNew) :: any
			local dst, from = 0, 1
			for x = 1, nRm + 1 do
				local stop = if x <= nRm then rxRm[x] else oldN + 1
				local len = stop - from
				if len > 0 then
					bcopy(newNum, dst * numW, oldNum, (from - 1) * numW, len * numW)
					table.move(rx.Vals, from, stop - 1, dst + 1, vals)
					table.move(rx.Keys, from, stop - 1, dst + 1, keys)
					table.move(rx.LKeys, from, stop - 1, dst + 1, lkeys)
					dst += len
				end
				from = stop + 1
			end
		else
			if numW > 0 then
				bcopy(newNum, 0, oldNum, 0, math.min(oldN, nNew) * numW)
			end
			if array then
				vals = table.create(nNew)
				table.move(rx.Vals, 1, m, 1, vals)
			else
				vals = if lead == 0 then zeroElement(plan) else clone(rx.Vals)
			end
		end
	end
	local lenAt = 0
	local skip = r.Skip
	local prevKey: string? = nil
	for entry = 1, listed do
		local index = rxElems[entry]
		local appended = if array then index > m else lead == 0
		local o = if array then (index - 1) * numW else 0
		if same then
			o = (entry - 1) * numW
			if live then
				bcopy(newNum, o, oldNum, (index - 1) * numW, numW)
			end
		end
		if keyed and appended then
			-- Inserted keys must increase in encoded byte order.
			local from = c
			r.Skip = not live
			local kst, c2 = plan.KeyCodec.Decode(r, c, tmp, 1)
			r.Skip = skip
			local key = tmp[1]
			tmp[1] = nil
			if Const.StatusClass(kst) == "Structural" or kst == Status.DecodeBudget then
				return kst, c2
			end
			c = c2
			if kst ~= OK then
				if live then
					fail, live = kst, false
				end
			elseif live then
				local bytes = readstring(b, from, c - from)
				if key == nil or key ~= key or (prevKey ~= nil and bytes <= prevKey) then
					fail, live = RANGE, false -- invalid table key or unordered keys
				else
					keys[index], lkeys[index] = bytes, key
					prevKey = bytes
				end
			end
		end
		local elem: any = nil
		if live then
			if not array then
				elem = vals
			elseif appended then
				elem = zeroElement(plan)
			elseif plan.Struct then
				elem = clone(vals[index])
			end
		end
		local base = (entry - 1) * F
		for i = 1, F do
			local f = fields[i]
			local class = f.Class
			if rxFlags[base + i] == 0 then
				if appended and f.Zero == NO_ZERO and live then
					-- Retry the zero converter if it failed when the plan was built.
					local z = if class == WHOLE then wholeZero(f, r, Delta.ZeroBytes(f)) else NO_ZERO
					if z == NO_ZERO then
						fail, live = RANGE, false
					elseif plan.Struct then
						f.Zero, elem[f.Key] = z, z
					else
						f.Zero, elem = z, z
					end
				end
				continue
			end
			local value: any = nil
			if class == BOOL then
				if live then
					local at2 = o + f.Off
					local now = 1 - readu8(newNum, at2)
					writeu8(newNum, at2, now)
					value = now == 1
				end
			elseif class == INDEX then
				local w, mod = f.Width, f.Mod
				local nz = false
				local at2 = o + f.Off
				for _ = 1, f.Comps do
					local z
					st, z, c = readVar(b, c, limit, f.Groups)
					if st ~= OK then
						return st, c
					end
					if z >= mod then
						if live then
							fail, live = RANGE, false
						end
					elseif live then
						local d = if z % 2 == 0 then z // 2 else -(z + 1) // 2
						if w == 2 then
							writeu16(newNum, at2, (readu16(newNum, at2) + d) % mod)
						else
							writeLE(newNum, at2, w, (readLE(newNum, at2, w) + d) % mod)
						end
					end
					if z ~= 0 then
						nz = true
					end
					at2 += w
				end
				if not nz and live then
					fail, live = RANGE, false
				end
				if live then
					st, value = decodeAt(f, r, newNum, o + f.Off)
					if st ~= OK then
						fail, live = st, false
					end
				end
			elseif class == XOR then
				local w = f.Width
				local nz = false
				local at2 = o + f.Off
				for _ = 1, f.Comps do
					lenAt += 1
					local len = rxLens[lenAt]
					if c + len > limit then
						return TRUNC, c
					end
					if len > w then
						if live then
							fail, live = RANGE, false -- length exceeds component width
						end
					elseif len > 0 then
						nz = true
						if readu8(b, c + len - 1) == 0 and live then
							fail, live = RANGE, false -- redundant high bytes
						end
					end
					if live then
						if w == 4 then
							local v = if len == 0 then 0 else readLE(b, c, len)
							writeu32(newNum, at2, bxor(readu32(newNum, at2), v))
						else
							for x = 0, len - 1 do
								writeu8(newNum, at2 + x, bxor(readu8(newNum, at2 + x), readu8(b, c + x)))
							end
						end
					end
					c += len
					at2 += w
				end
				if not nz and live then
					fail, live = RANGE, false
				end
				if live then
					st, value = decodeAt(f, r, newNum, o + f.Off)
					if st ~= OK then
						fail, live = st, false
					end
				end
			else
				r.Skip = not live
				local c2
				st, c2 = f.Codec.Decode(r, c, tmp, 1)
				r.Skip = skip
				value = tmp[1]
				tmp[1] = nil
				if Const.StatusClass(st) == "Structural" or st == Status.DecodeBudget then
					return st, c2
				end
				c = c2
				if st ~= OK and live then
					fail, live = st, false
				end
				if live then
					value = seal(value)
				end
			end
			if live then
				if plan.Struct then
					elem[f.Key] = value
				else
					elem = value
				end
			end
		end
		if live and same then
			stVals[entry] = if plan.Struct then freeze(elem) else elem
		elseif live and array then
			vals[index] = if plan.Struct then freeze(elem) else elem
		end
	end
	if fail ~= OK then
		return fail, c
	end
	local result: any = vals
	if same then
		local num, from = rx.Num, rx.Out
		local map = clone(from)
		local named, changes = table.create(listed), 0
		for entry = 1, listed do
			local index = rxElems[entry]
			bcopy(num, (index - 1) * numW, stNum, (entry - 1) * numW, numW)
			local elem = stVals[entry]
			local key = lkeys[index]
			vals[index] = elem
			map[key] = elem
			if not rawequal(from[key], elem) then
				changes += 1
				named[changes] = key
			end
		end
		result = freeze(map)
		rx.Out = result
		rx.Held = lead % 255 + 1
		if skip then
			rx.Chg = nil
		else
			rx.Chg = freeze(named)
			out[at] = result
		end
		return OK, c
	elseif keyed then
		local stageVals, stageKeys = vals, lkeys
		st, newNum, vals, keys, lkeys = merge(rx, lead, nRm, m, nNew, numW, newNum, vals, keys, lkeys)
		if st ~= OK then
			return st, c
		end
		local set, map = rx.Set, nil
		local from = rx.Out
		local named: any, changes = nil, 0
		if lead == 0 then
			set, map = {}, {}
		else
			map = clone(from)
			named = table.create(nRm + listed)
			for x = 1, nRm do
				local key = rx.LKeys[rxRm[x]]
				set[key] = nil
				map[key] = nil
				if from[key] ~= nil and (nNew == m or not insKeys[key]) then
					changes += 1
					named[changes] = key
				end
			end
		end
		for entry = 1, listed do
			local index = rxElems[entry]
			local key = stageKeys[index]
			map[key] = stageVals[index]
			if index > m then
				set[key] = true
			end
			if named ~= nil and not rawequal(from[key], stageVals[index]) then
				changes += 1
				named[changes] = key
			end
		end
		rx.Set = set
		rx.Keys = keys
		rx.LKeys = lkeys
		result = freeze(map)
		rx.Out = result
		if named ~= nil and not skip then
			rx.Chg = freeze(named)
		else
			rx.Chg = nil
		end
	else
		freeze(vals)
	end
	rx.Held = if lead == 0 then 1 else lead % 255 + 1
	rx.N = nNew
	rx.Num = newNum
	rx.Vals = vals
	if not skip then
		out[at] = result
	end
	return OK, c
end

function Apply.NewRx(): Rx
	return { Held = 0, N = 0, Num = bcreate(0), Vals = {}, Keys = {}, LKeys = {}, Set = {}, Out = {} }
end

return Apply
