--!native
--!optimize 2
--!strict
-- A delta record takes a client from one image to the next. A keyframe starts from
-- zero. No game code runs while the server writes a record at flush, so writes can
-- share scratch space.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)

local POW2 = Ops.Pow2
local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32
local writeu8, writeu32 = buffer.writeu8, buffer.writeu32
local writestring = buffer.writestring
local bxor = bit32.bxor
local bcopy, bcreate, blen = buffer.copy, buffer.create, buffer.len
local tmove = table.move

-- These literals mirror DeltaPlan's so native code can fold them.
local INDEX, XOR, WHOLE = 2, 3, 4
local ROW_BOOL, ROW_U8, ROW_U16, ROW_XOR, ROW_WHOLE = 1, 2, 3, 5, 6
local EMPTY: { any } = table.freeze({}) :: any

type Image = any

local DeltaRecord = {}

local bitBuf = bcreate(64)
local bitN = 0
local acc, accN = 0, 0
local payBuf = bcreate(256)
local payN = 0
local payGen = 0
local changed: { boolean } = {}
local chIdx: { number } = {} -- positions of changes among kept elements
local chOld: { number } = {} -- indices in the base image
-- The matching indices refer to the current image.
local chCur: { number } = {}
local chFlags: { boolean } = {} -- F field flags per changed element
local rmIdx: { number } = {} -- a map's removed base elements
local insIdx: { number } = {} -- a map's inserted current elements

local function flushByte()
	if bitN >= blen(bitBuf) then
		local nb = bcreate(2 * blen(bitBuf))
		bcopy(nb, 0, bitBuf, 0, bitN)
		bitBuf = nb
	end
	writeu8(bitBuf, bitN, acc % 256)
	bitN += 1
	acc //= 256
	accN -= 8
end

-- Writes up to 24 bits, low bit first.
local function putBits(v: number, n: number)
	acc += v * POW2[accN]
	accN += n
	while accN >= 8 do
		flushByte()
	end
end

local function payRoom(need: number)
	if payN + need > blen(payBuf) then
		local cap = 2 * blen(payBuf)
		while cap < payN + need do
			cap *= 2
		end
		local nb = bcreate(cap)
		bcopy(nb, 0, payBuf, 0, payN)
		payBuf = nb
	end
end

local function putVar(z: number)
	payRoom(5)
	while z >= 128 do
		writeu8(payBuf, payN, z % 128 + 128)
		payN += 1
		z //= 128
	end
	writeu8(payBuf, payN, z)
	payN += 1
end

-- Reads an unsigned Index component from w little-endian bytes.
local function readLE(b: buffer, at: number, w: number): number
	if w == 1 then
		return readu8(b, at)
	elseif w == 2 then
		return readu16(b, at)
	elseif w == 3 then
		return readu16(b, at) + readu8(b, at + 2) * 65536
	end
	return readu32(b, at)
end
DeltaRecord.ReadLE = readLE

local function sameBytes(a: buffer, ao: number, b: buffer, bo: number, n: number): boolean
	local k = 0
	while k + 4 <= n do
		if readu32(a, ao + k) ~= readu32(b, bo + k) then
			return false
		end
		k += 4
	end
	while k < n do
		if readu8(a, ao + k) ~= readu8(b, bo + k) then
			return false
		end
		k += 1
	end
	return true
end

-- A nil base represents the zero element.
local function compare(
	plan: any,
	bn: buffer,
	bo: number,
	bw: { any }?,
	bs: number,
	cn: buffer,
	co: number,
	cw: { string },
	cs: number
): number
	local count = 0
	for i, f in plan.Fields do
		local diff: boolean
		local size = f.Size
		if f.Class == WHOLE then
			local old = if bw ~= nil then bw[bs + f.Slot] else (plan.ZeroWhole :: any)[f.Slot]
			diff = old ~= cw[cs + f.Slot]
		elseif size == 4 then
			diff = readu32(bn, bo + f.Off) ~= readu32(cn, co + f.Off)
		elseif size == 1 then
			diff = readu8(bn, bo + f.Off) ~= readu8(cn, co + f.Off)
		elseif size == 2 then
			diff = readu16(bn, bo + f.Off) ~= readu16(cn, co + f.Off)
		else
			diff = not sameBytes(bn, bo + f.Off, cn, co + f.Off, size)
		end
		changed[i] = diff
		if diff then
			count += 1
		end
	end
	return count
end

-- Changed fields --------------------------------------------------------------
local function putChanges(plan: any, bn: buffer, bo: number, cn: buffer, co: number, cw: { string }, cs: number)
	for i, f in plan.Fields do
		if not changed[i] then
			continue
		end
		local class = f.Class
		if class == INDEX then
			local w, mod = f.Width, f.Mod
			local at = f.Off
			for _ = 1, f.Comps do
				local d
				if w == 2 then
					d = (readu16(cn, co + at) - readu16(bn, bo + at)) % mod
				elseif w == 1 then
					d = (readu8(cn, co + at) - readu8(bn, bo + at)) % mod
				else
					d = (readLE(cn, co + at, w) - readLE(bn, bo + at, w)) % mod
				end
				if d >= mod / 2 then
					d -= mod
				end
				putVar(if d >= 0 then 2 * d else -2 * d - 1)
				at += w
			end
		elseif class == XOR then
			local w, lb = f.Width, f.LBits
			local at = f.Off
			local lens, place = 0, 1
			for _ = 1, f.Comps do
				local len = 0
				if w == 4 then
					-- The XOR length omits high zero bytes.
					local x = bxor(readu32(cn, co + at), readu32(bn, bo + at))
					len = if x == 0
						then 0
						elseif x < 0x100 then 1
						elseif x < 0x10000 then 2
						elseif x < 0x1000000 then 3
						else 4
					payRoom(4)
					writeu32(payBuf, payN, x)
					payN += len
				else
					for k = w - 1, 0, -1 do
						if readu8(cn, co + at + k) ~= readu8(bn, bo + at + k) then
							len = k + 1
							break
						end
					end
					payRoom(len)
					for k = 0, len - 1 do
						writeu8(payBuf, payN, bxor(readu8(cn, co + at + k), readu8(bn, bo + at + k)))
						payN += 1
					end
				end
				lens += len * place
				place *= POW2[lb]
				at += w
			end
			putBits(lens, lb * f.Comps) -- up to twelve bits for three component lengths
		elseif class == WHOLE then
			local bytes = cw[cs + f.Slot]
			payRoom(#bytes)
			writestring(payBuf, payN, bytes)
			payN += #bytes
			if f.Charge > 0 then
				payGen += f.Charge + #bytes
			end
		end
	end
end

local function putFieldBits(plan: any)
	local F = plan.F
	local i = 1
	while i <= F do
		local last = math.min(F, i + 23)
		local v, place = 0, 1
		for j = i, last do
			if changed[j] then
				v += place
			end
			place *= 2
		end
		putBits(v, last - i + 1)
		i = last + 1
	end
end

local function varLen(n: number): number
	local len = 1
	while n >= 128 do
		n //= 128
		len += 1
	end
	return len
end
DeltaRecord.VarLen = varLen

local function writeVar(b: buffer, c: number, n: number): number
	while n >= 128 do
		writeu8(b, c, n % 128 + 128)
		n //= 128
		c += 1
	end
	writeu8(b, c, n)
	return c + 1
end

local function kept(
	plan: any,
	k: number,
	p: number,
	i: number,
	j: number,
	bn: buffer,
	bw: any,
	cn: buffer,
	cw: any
): number
	local numW, nw, F = plan.NumW, plan.NW, plan.F
	if compare(plan, bn, (i - 1) * numW, bw, (i - 1) * nw, cn, (j - 1) * numW, cw, (j - 1) * nw) == 0 then
		return k
	end
	k += 1
	chIdx[k], chOld[k], chCur[k] = p, i, j
	local at = (k - 1) * F
	for f = 1, F do
		chFlags[at + f] = changed[f]
	end
	return k
end

local function keptChanges(plan: any, jj: number, bn: buffer, cn: buffer, cw: { string })
	local F = plan.F
	local at = (jj - 1) * F
	for f = 1, F do
		changed[f] = chFlags[at + f]
	end
	if F > 1 then
		putFieldBits(plan)
	end
	local i, j = chOld[jj], chCur[jj]
	putChanges(plan, bn, (i - 1) * plan.NumW, cn, (j - 1) * plan.NumW, cw, (j - 1) * plan.NW)
end

local function gapsLen(list: { number }, n: number): number
	local bytes, prev = 0, 0
	for j = 1, n do
		bytes += varLen(list[j] - prev)
		prev = list[j]
	end
	return bytes
end

local function writeGaps(out: buffer, c: number, list: { number }, n: number): number
	local prev = 0
	for j = 1, n do
		c = writeVar(out, c, list[j] - prev)
		prev = list[j]
	end
	return c
end

-- Small patches ---------------------------------------------------------------
--- A small patch keeps both versions of each changed row together in old and new. For
--- field changes alone, this produces the same bytes as Write without comparing whole
--- images. Returns nil when the record needs a bitmap.
function DeltaRecord.Patch(
	plan: any,
	old: buffer,
	oldWhole: { string },
	new: buffer,
	newWhole: { string },
	chg: { number },
	cn: number,
	n: number
): Shapes.ValueRecord?
	local numW, nw, F, rowPay = plan.NumW, plan.NW, plan.F, plan.RowPay
	local kinds, offs, slots = plan.Kinds, plan.Offs, plan.Slots
	-- One buffer holds up to five bytes per index gap, six bytes per row for bits and
	-- the payload.
	local bitsFrom, payFrom = 5 * cn, 11 * cn
	payN = 0
	payRoom(payFrom + cn * rowPay + 4)
	local buf = payBuf
	local g, b, p = 0, bitsFrom, payFrom
	local k, last, wait, waitN = 0, 0, 0, 0
	for c = 1, cn do
		local o, slot = (c - 1) * numW, (c - 1) * nw
		local flags, place, lens, bits = 0, 1, 0, if F > 1 then F else 0
		for fi = 1, F do
			local kind, at = kinds[fi], o + offs[fi]
			if kind == ROW_U16 then
				local d = readu16(new, at) - readu16(old, at)
				if d ~= 0 then
					flags += place
					if d >= 32768 then
						d -= 65536
					elseif d < -32768 then
						d += 65536
					end
					local z = if d >= 0 then 2 * d else -2 * d - 1
					if z < 128 then
						writeu8(buf, p, z)
						p += 1
					else
						p = writeVar(buf, p, z)
					end
				end
			elseif kind == ROW_BOOL then
				if readu8(new, at) ~= readu8(old, at) then
					flags += place
				end
			elseif kind == ROW_U8 then
				local d = readu8(new, at) - readu8(old, at)
				if d ~= 0 then
					flags += place
					if d >= 128 then
						d -= 256
					elseif d < -128 then
						d += 256
					end
					local z = if d >= 0 then 2 * d else -2 * d - 1
					if z < 128 then
						writeu8(buf, p, z)
						p += 1
					else
						p = writeVar(buf, p, z)
					end
				end
			elseif kind == ROW_WHOLE then
				local bytes = newWhole[slot + slots[fi]]
				if bytes ~= oldWhole[slot + slots[fi]] then
					flags += place
					payN = p
					payRoom(#bytes + (cn - c + 1) * rowPay + 4)
					buf = payBuf
					writestring(buf, p, bytes)
					p += #bytes
				end
			else
				local f = plan.Fields[fi]
				if not sameBytes(old, at, new, at, f.Size) then
					flags += place
					local w = f.Width
					for _ = 1, f.Comps do
						if kind == ROW_XOR then
							local x = bxor(readu32(new, at), readu32(old, at))
							local len = if x == 0
								then 0
								elseif x < 0x100 then 1
								elseif x < 0x10000 then 2
								elseif x < 0x1000000 then 3
								else 4
							writeu32(buf, p, x)
							p += len
							lens += len * POW2[bits]
							bits += f.LBits
						else
							local d = (readLE(new, at, w) - readLE(old, at, w)) % f.Mod
							if d >= f.Mod / 2 then
								d -= f.Mod
							end
							p = writeVar(buf, p, if d >= 0 then 2 * d else -2 * d - 1)
						end
						at += w
					end
				end
			end
			place *= 2
		end
		if flags > 0 then -- different values can encode to the same bytes
			k += 1
			local gap = chg[c] - last
			last += gap
			if gap < 128 then
				writeu8(buf, g, gap)
				g += 1
			else
				g = writeVar(buf, g, gap)
			end
			wait += (if F > 1 then flags + lens else lens) * POW2[waitN]
			waitN += bits
			while waitN >= 8 do
				writeu8(buf, b, wait % 256)
				b += 1
				wait //= 256
				waitN -= 8
			end
		end
	end
	if waitN > 0 then
		writeu8(buf, b, wait)
		b += 1
	end
	if 8 * (g + varLen(k + 1) - 1) >= n then
		return nil
	end
	local bitN2, payN2 = b - bitsFrom, p - payFrom
	local size = 2 * varLen(n) + (if plan.Keyed then 1 else 0) + varLen(k + 1) + g + bitN2 + payN2
	local out = bcreate(size)
	local at = writeVar(out, writeVar(out, 0, n), n)
	if plan.Keyed then
		at = writeVar(out, at, 1) -- no key is removed
	end
	at = writeVar(out, at, k + 1)
	bcopy(out, at, buf, 0, g)
	bcopy(out, at + g, buf, bitsFrom, bitN2)
	bcopy(out, at + g + bitN2, buf, payFrom, payN2)
	return { Buf = out, N = size, Same = if k == 0 then true else nil }
end

-- Comparing images ------------------------------------------------------------
--- A nil base produces a keyframe from the zero state. The stream omits the lead byte
--- for AppendBody.
function DeltaRecord.Write(plan: any, base: Image?, cur: Image): Shapes.ValueRecord
	bitN, acc, accN, payN, payGen = 0, 0, 0, 0, 0
	local numW, nw = plan.NumW, plan.NW
	local zeroNum = plan.ZeroNum
	local cn, cw = cur.Num, cur.Whole
	local bn: buffer = if base ~= nil then base.Num else zeroNum
	local bw: { any }? = if base ~= nil then base.Whole else nil
	local array, keyed = plan.Array, plan.Keyed
	local nOld = if base ~= nil then base.N else 0
	local nNew = cur.N
	local k, m, r, ins = 0, 0, 0, 0
	local h, hr, listBytes, rmBytes = 0, 0, 0, 0
	-- A patch against this base records every element that can differ.
	local chg: { number }? = nil
	if base ~= nil then
		if cur.From == base.Id then
			chg = cur.Chg
		elseif cur.Root == base.Id then
			-- Only fields changed since this base, so Rm and Ins are empty.
			chg = cur.RootChg
		end
	end
	if keyed and chg ~= nil then
		local rm, insList = cur.Rm or EMPTY, cur.Ins or EMPTY
		r, ins = #rm, #insList
		m = nOld - r
		tmove(rm, 1, r, 1, rmIdx)
		tmove(insList, 1, ins, 1, insIdx)
		local a, q = 0, 0 -- insertions before j and removals before i
		for x = 1, #chg do
			local j = chg[x]
			while a < ins and insList[a + 1] < j do
				a += 1
			end
			local p = j - a
			while q < r and rm[q + 1] <= p + q do
				q += 1
			end
			k = kept(plan, k, p, p + q, j, bn, bw, cn, cw)
		end
	elseif keyed then
		-- Both key lists are sorted by encoded bytes.
		local bk: { string } = if base ~= nil then base.Keys :: any else EMPTY
		local ck: { string } = cur.Keys :: any
		local i, j = 1, 1
		while i <= nOld or j <= nNew do
			local a, b = bk[i], ck[j]
			if a == b then
				m += 1
				if nw > 0 or not sameBytes(bn, (i - 1) * numW, cn, (j - 1) * numW, numW) then
					k = kept(plan, k, m, i, j, bn, bw, cn, cw)
				end
				i += 1
				j += 1
			elseif b == nil or (a ~= nil and a < b) then
				r += 1
				rmIdx[r] = i
				i += 1
			else
				ins += 1
				insIdx[ins] = j
				j += 1
			end
		end
	elseif array then
		m = math.min(nOld, nNew)
		if chg ~= nil then
			for x = 1, #chg do
				local i = chg[x]
				k = kept(plan, k, i, i, i, bn, bw, cn, cw)
			end
		else
			for i = 1, m do
				local o = (i - 1) * numW
				if nw == 0 and sameBytes(bn, o, cn, o, numW) then
					continue
				end
				k = kept(plan, k, i, i, i, bn, bw, cn, cw)
			end
		end
	else
		k = compare(plan, bn, 0, bw, 0, cn, 0, cw, 0)
		putFieldBits(plan)
		putChanges(plan, bn, 0, cn, 0, cw, 0)
	end
	if keyed then
		rmBytes = gapsLen(rmIdx, r)
		if 8 * (rmBytes + varLen(r + 1) - 1) < nOld then
			hr = r + 1
		else
			rmBytes = 0
			local x = 1
			for i2 = 1, nOld do
				if x <= r and rmIdx[x] == i2 then
					putBits(1, 1)
					x += 1
				else
					putBits(0, 1)
				end
			end
		end
	end
	if array then
		-- Use the shorter of the bitmap and the index gaps. The decoder requires a
		-- bitmap on a tie.
		listBytes = gapsLen(chIdx, k)
		if 8 * (listBytes + varLen(k + 1) - 1) < m then
			h = k + 1
			for jj = 1, k do
				keptChanges(plan, jj, bn, cn, cw)
			end
		else
			listBytes = 0
			local jj = 1
			for p = 1, m do
				if jj <= k and chIdx[jj] == p then
					putBits(1, 1)
					keptChanges(plan, jj, bn, cn, cw)
					jj += 1
				else
					putBits(0, 1)
				end
			end
		end
		-- Added array elements and map entries are relative to zero. A map key precedes
		-- its fields.
		local ck = cur.Keys
		for x = 1, nNew - m do
			local j = if keyed then insIdx[x] else m + x
			local o, s = (j - 1) * numW, (j - 1) * nw
			compare(plan, zeroNum, 0, nil, 0, cn, o, cw, s)
			putFieldBits(plan)
			if ck ~= nil then
				local bytes = ck[j]
				payRoom(#bytes)
				writestring(payBuf, payN, bytes)
				payN += #bytes
			end
			putChanges(plan, zeroNum, 0, cn, o, cw, s)
		end
	end
	if accN > 0 then
		putBits(0, 8 - accN) -- zero padding to the byte
	end
	local head = 0
	if array then
		head = varLen(nOld) + varLen(nNew) + varLen(h) + listBytes
		if keyed then
			head += varLen(hr) + rmBytes
		end
	end
	local n = head + bitN + payN
	local out = bcreate(n)
	local c = 0
	if array then
		c = writeVar(out, c, nOld)
		c = writeVar(out, c, nNew)
		if keyed then
			c = writeVar(out, c, hr)
			if hr > 0 then
				c = writeGaps(out, c, rmIdx, r)
			end
		end
		c = writeVar(out, c, h)
		if h > 0 then
			c = writeGaps(out, c, chIdx, k)
		end
	end
	bcopy(out, c, bitBuf, 0, bitN)
	bcopy(out, c + bitN, payBuf, 0, payN)
	local record: Shapes.ValueRecord = { Buf = out, N = n }
	if base ~= nil and k + r + ins == 0 and nOld == nNew then
		record.Same = true
	end
	if payGen > 0 then
		record.Gen = math.min(payGen, cur.Gen :: number)
	end
	return record
end

return DeltaRecord
