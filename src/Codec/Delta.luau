--!native
--!optimize 2
--!strict
-- The server builds an image of each value. A delta record transforms one image into
-- the next byte for byte. A keyframe starts from zero. Map entries follow their encoded
-- keys in byte order.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Ops = require(script.Parent.Ops)
local Zero = require(script.Parent.Zero)
local DeltaPlan = require(script.Parent.DeltaPlan)
local DeltaRecord = require(script.Parent.DeltaRecord)

type Stream = Shapes.Stream

local U8, U16, U32, F32, VEC3 = Ops.U8, Ops.U16, Ops.U32, Ops.F32, Ops.VEC3
local VECTOR_IO, ZERO = Ops.VectorIO, vector.zero
local F32_MAX = 3.4028234663852886e38

local readu8, readu16, readu32 = buffer.readu8, buffer.readu16, buffer.readu32
local writeu8, writeu16, writeu32, writef32 = buffer.writeu8, buffer.writeu16, buffer.writeu32, buffer.writef32
local writevectorf32x3 = buffer.writevectorf32x3
local bcopy, bcreate, blen = buffer.copy, buffer.create, buffer.len
local readstring = buffer.readstring
local clone = table.clone
local type = type
local tcreate, tmove, bfill = table.create, table.move, buffer.fill

-- These literals mirror DeltaPlan's field classes so native code can fold them.
local BOOL, INDEX, XOR, WHOLE = 1, 2, 3, 4
local ROW_BOOL, ROW_U8, ROW_U16, ROW_WHOLE = 1, 2, 3, 6

local Delta = {}
Delta.Bool, Delta.Index, Delta.Xor, Delta.Whole = BOOL, INDEX, XOR, WHOLE
-- A converter can suspend while Image still needs its base. Features/Values counts
-- active Image calls across all threads so no other call reuses or edits those blocks
-- in place.
Delta.InFlight = 0

local WriteValue: any = nil
local FIXED: any = { Cap = math.huge, Heap = 0 }
local NO_KEYS: { string } = table.freeze({}) :: any
local NO_BY: { [any]: string } = table.freeze({}) :: any

Delta.Plan = DeltaPlan.Plan
Delta.ReadLE, Delta.VarLen = DeltaRecord.ReadLE, DeltaRecord.VarLen

--- Returns false if the field has no encoded zero. The client can retry a failed
--- converter at a keyframe.
function Delta.ZeroBytes(f: any, s: Stream?): string | false
	local ok, zero = Zero.Of(f.Node)
	return if ok then Zero.Encoded(f.Codec, s or (require :: any)(script.Parent.Writer).NewStream(), zero) else false
end

local function compileFields(plan: any)
	if plan.Ready then
		return
	end
	local Compile = (require :: any)(script.Parent.Parent.Schema.Compile)
	local Writer = (require :: any)(script.Parent.Writer)
	WriteValue = Writer.WriteValue
	local s = Writer.NewStream()
	local zeroWhole = table.create(plan.NW)
	local function payload(node: any, path: string): any
		return Compile.Payload(node, {
			Direction = "S2C",
			Path = path,
			AllowUnknown = false,
			AllowCustom = false,
			Studio = false,
			Warn = function() end,
		})
	end
	if plan.Keyed then
		plan.KeyCodec = payload(plan.KeyNode, `{plan.Path}[key]`)
		local op = plan.KeyCodec.Private.Plan.Op
		plan.SignedZeroKey = op == Ops.F16 or op == Ops.F24 or op == Ops.F32 or op == Ops.FLOAT or op == Ops.RAWF32
	end
	for _, f in plan.Fields do
		if f.Class ~= BOOL then
			f.Codec = payload(f.Node, if f.Key then `{plan.Path}.{f.Key}` else plan.Path)
			if f.Class ~= WHOLE then
				f.Plan = f.Codec.Private.Plan -- numeric fields have no header bits
			end
		end
		if f.Class == WHOLE then
			zeroWhole[f.Slot] = Delta.ZeroBytes(f, s)
		end
	end
	plan.ZeroWhole = zeroWhole
	DeltaPlan.Rows(plan)
	plan.Ready = true
end
Delta.Compile = compileFields

-- Only the newest image keeps Snap so the next Set can reuse unchanged fields. Chg and
-- Ins index this image. Rm indexes the base. Unlisted elements keep their base bytes.
export type Image = { N: number, Num: buffer, Whole: { string }, Keys: { string }?, LKeys: { any }?, ByKey: any } & {
	Snap: { any }?,
	Place: { [any]: number }?,
	Id: number,
	Dense: number?,
	From: number?,
	Chg: { number }?,
	Rm: { number }?,
	Ins: { number }?,
	Root: number?,
	RootChg: { number }?,
	Held: boolean?,
	Rec: Shapes.ValueRecord?, -- the record from the image `From` to this one
	-- When a patch takes this image's blocks, Next points to the new image and its Back
	-- points here. Num and Whole keep just the replaced rows in Next.Chg order.
	Next: any,
	Back: any,
	Gen: number?, -- generic budget in bytes for the full image, checked by counted
}

local lastId = 0
local DENSE_SETS = 32 -- calls to Set between density checks
local DENSE_PROBE = 16 -- elements sampled per density check
local CEILING = math.max(Const.Wire.GenericCeilingMin, 16 * Const.Wire.MaxRelFrame)
-- Encoding an image measures its custom data against this allowance. The function
-- counted checks the total against the actual ceiling.
local COUNTER = 2 ^ 40
local UNSTABLE = table.freeze({}) -- sentinel for mutable values that need fresh bytes
local NO_WHOLE: { string } = table.freeze({}) :: any
-- A map starts from this empty image.
local EMPTY: any = table.freeze({ N = 0, Id = -1, Keys = NO_KEYS, LKeys = NO_KEYS, ByKey = NO_BY })

-- Equal values can reuse bytes only when their zero signs agree. A table may change in
-- place and must be encoded again.
local function same(v: any, held: any): boolean
	local tv = type(v)
	if tv == "number" then
		return type(held) == "number" and v == held and (v ~= 0 or 1 / v == 1 / held)
	elseif tv == "boolean" or tv == "string" or tv == "nil" then
		return v == held
	elseif tv == "vector" and type(held) == "vector" and v == held then
		local x, y, z = v.X, v.Y, v.Z
		return (x ~= 0 or 1 / x == 1 / held.X) and (y ~= 0 or 1 / y == 1 / held.Y) and (z ~= 0 or 1 / z == 1 / held.Z)
	end
	return false
end

local function snapOf(v: any): any
	local tv = type(v)
	return if tv == "number" or tv == "boolean" or tv == "string" or tv == "nil" or tv == "vector" then v else UNSTABLE
end

Delta.Same = same
Delta.DenseSets = DENSE_SETS

-- Exact fields distinguish the signs of zero. Snap holds only primitives and a private
-- sentinel, so equality cannot call user code.
local function makeDiffers(plan: any): (any, { any }, number) -> boolean
	local fields, F = plan.Fields, plan.F
	local keys, exacts = tcreate(F), tcreate(F)
	local anyExact = false
	for i, f in fields do
		keys[i], exacts[i] = f.Key, f.Exact
		anyExact = anyExact or exacts[i]
	end
	local k1, k2, k3 = keys[1], keys[2], keys[3]
	if anyExact or F > 3 then
		return function(e: any, snap: { any }, sAt: number): boolean
			for fi = 1, F do
				local v, h = e[keys[fi]], snap[sAt + fi]
				if v ~= h or (exacts[fi] and not same(v, h)) then
					return true
				end
			end
			return false
		end
	elseif F == 1 then
		return function(e: any, snap: { any }, sAt: number): boolean
			return e[k1] ~= snap[sAt + 1]
		end
	elseif F == 2 then
		return function(e: any, snap: { any }, sAt: number): boolean
			return e[k1] ~= snap[sAt + 1] or e[k2] ~= snap[sAt + 2]
		end
	end
	return function(e: any, snap: { any }, sAt: number): boolean
		return e[k1] ~= snap[sAt + 1] or e[k2] ~= snap[sAt + 2] or e[k3] ~= snap[sAt + 3]
	end
end

-- Reusing image blocks --------------------------------------------------------
-- Allocating blocks over 1 KB is slow on a live server. Features/Values returns unused
-- blocks only when no Image call can read its base. To match different lengths, index
-- buffers by length and lists by negative length. Each time returns exceed FREE_BYTES,
-- age the young blocks and release the previous generation.
local FREE_MIN, FREE_MAX, FREE_BYTES = 1024, 262144, 524288
local young: { [number]: { any } }, aged: { [number]: { any } } = {}, {}
local came = 0 -- bytes returned to the young generation

local function give(length: number, bytes: number, block: any)
	if bytes < FREE_MIN or bytes > FREE_MAX then
		return
	end
	came += bytes
	if came > FREE_BYTES then
		young, aged, came = {}, young, bytes
	end
	local list = young[length]
	if list == nil then
		young[length] = { block }
	else
		list[#list + 1] = block
	end
end

local function take(length: number): any?
	local list = young[length]
	if list == nil or #list == 0 then
		list = aged[length]
	end
	return if list ~= nil then table.remove(list) else nil
end

local function takeNum(len: number): buffer
	return take(len) or bcreate(len)
end

local function copyWhole(from: { string }): { string }
	local list = take(-#from)
	return if list ~= nil then tmove(from, 1, #from, 1, list) else clone(from)
end

local function unlink(img: any)
	img.Next.Back = nil
	img.Next, img.Num, img.Whole = nil, nil, nil
end

-- Rebuild the base from its successor's blocks by putting back the rows the patch
-- replaced.
local function rebuild(img: any)
	local from, rows, wholes = img.Next, img.Num, img.Whole
	local len = blen(from.Num)
	local numW, nw = len // from.N, #from.Whole // from.N
	local num = takeNum(len)
	bcopy(num, 0, from.Num, 0, len)
	local whole = if nw > 0 then copyWhole(from.Whole) else NO_WHOLE
	for c, i in from.Chg do
		bcopy(num, (i - 1) * numW, rows, (c - 1) * numW, numW)
		if nw > 0 then
			tmove(wholes, (c - 1) * nw + 1, c * nw, (i - 1) * nw + 1, whole)
		end
	end
	unlink(img)
	img.Num, img.Whole = num, whole
end

function Delta.Recycle(img: any)
	if img.Next ~= nil then
		unlink(img)
	elseif img.Back ~= nil then
		rebuild(img.Back)
	end
	local num: buffer? = img.Num
	if num == nil then
		return
	end
	local whole: { string } = img.Whole
	img.Num, img.Whole = nil, nil
	give(blen(num), blen(num), num)
	local n = #whole
	if n * 16 >= FREE_MIN then
		table.clear(whole) -- release strings from the discarded value
		give(-n, n * 16, whole)
	end
end

local CHAIN_MAX = 512

-- Merges two ascending lists of positions in order, keeping each position once.
local function union(a: { number }, b: { number }): { number }
	local na, nb = #a, #b
	local out: { number } = tcreate(na + nb) :: any
	local i, j, n = 1, 1, 0
	while i <= na and j <= nb do
		local x, y = a[i], b[j]
		n += 1
		if x < y then
			out[n] = x
			i += 1
		elseif y < x then
			out[n] = y
			j += 1
		else
			out[n] = x
			i += 1
			j += 1
		end
	end
	if i <= na then
		tmove(a, i, na, n + 1, out)
	elseif j <= nb then
		tmove(b, j, nb, n + 1, out)
	end
	return out
end

local patchImage: (
	plan: any,
	value: any,
	s: Stream,
	prev: Image,
	own: boolean?,
	sc: any,
	n: number,
	removed: { any }?
) -> Image?
local fullImage: (plan: any, value: any, s: Stream, sc: any, n: number, dense: number?, lkeys: { any }?) -> Image?

local function image(plan: any, value: any, s: Stream, prev: Image?, own: boolean?, sc: any, removed: { any }?): Image?
	if removed ~= nil then
		if prev == nil or prev.Snap == nil or prev.ByKey == nil then
			return false :: any -- encode the whole map without a base
		end
		return patchImage(plan, value, s, prev, own, sc, 0, removed)
	elseif not plan.Keyed then
		-- A custom __len can run game code, so read the length only once.
		local n = if plan.Array then #value else 1
		if n > plan.Max or n < plan.Min or n % 1 ~= 0 then
			return nil
		end
		local dense = if prev ~= nil then prev.Dense else nil
		if prev ~= nil and prev.Snap ~= nil and (dense == nil or dense <= 0) then
			local img: any = patchImage(plan, value, s, prev, own, sc, n)
			if img ~= false then
				return img
			end
			dense = DENSE_SETS + 1
		end
		local img = fullImage(plan, value, s, sc, n, if dense ~= nil and dense > 0 then dense - 1 else nil)
		if img ~= nil and own and prev ~= nil then
			prev.Snap = nil
		end
		return img
	elseif prev == nil or prev.ByKey == nil or (prev.Snap == nil and (prev.Dense or 0) <= 0) then
		return patchImage(plan, value, s, EMPTY, false, sc, 0)
	end
	return patchImage(plan, value, s, prev, own, sc, 0)
end

-- Building an image -----------------------------------------------------------
-- Changes go into scratch space in base order, followed by additions. A nested encode
-- needs its own space.
local spare: any = nil

--- Builds an image or returns nil for an invalid value. A removal list limits a patch
--- to the named map entries. An empty patch returns prev. If the base is unusable,
--- false tells the caller to pass the whole map with removed set to false so the next
--- patch has a base. The ceiling limits custom data.
function Delta.Image(
	plan: any,
	value: any,
	s: Stream,
	prev: Image?,
	own: boolean?,
	removed: ({ any } | false)?,
	ceiling: number?
): Image?
	compileFields(plan)
	if type(value) ~= "table" then
		return nil
	end
	local sc, nested = spare, spare == nil
	spare = nil
	sc = sc
		or { Ch = {}, Rm = {}, Num = bcreate(256), Whole = {}, Snap = {}, At = {}, Places = {}, One = {}, Moved = {} }
	sc.Ceiling = ceiling or CEILING
	sc.Patched = removed == false
	-- A nested Set may still be reading the outer Set's snapshot and keys.
	local img = image(plan, value, s, prev, own and not nested, sc, removed or nil)
	spare = sc
	-- An empty patch returns prev itself.
	if nested and own and img ~= nil and img ~= prev and prev ~= nil then
		prev.Snap, prev.ByKey = nil, nil
	end
	return img
end

local function writeNum(f: any, buf: buffer, at: number, v: any): boolean
	local op = f.Plan.Op
	if op == U16 then
		if type(v) ~= "number" or v ~= v // 1 or v < 0 or v > 65535 then
			return false
		end
		writeu16(buf, at, v)
		return true
	elseif op == U8 then
		if type(v) ~= "number" or v ~= v // 1 or v < 0 or v > 255 then
			return false
		end
		writeu8(buf, at, v)
		return true
	elseif op == F32 then
		if type(v) ~= "number" or not (v >= -F32_MAX and v <= F32_MAX) then
			return false
		end
		writef32(buf, at, v)
		return true
	elseif op == VEC3 then
		if VECTOR_IO and type(v) == "vector" then
			if v - v ~= ZERO then
				return false
			end
			writevectorf32x3(buf, at, v)
			return true
		end
	elseif op == U32 then
		if type(v) ~= "number" or v ~= v // 1 or v < 0 or v > 4294967295 then
			return false
		end
		writeu32(buf, at, v)
		return true
	end
	local _, n, st = WriteValue(f.Plan, FIXED, buf, at, v)
	return st == nil and n == at + f.Size
end

-- An element's encoder can change the next element, so read and encode one at a time.
-- Append after the first cn entries and return the new count, or nil on error. Each
-- position in places selects the base bytes to start from. Position zero starts a new
-- element from zero.
local function stage(
	plan: any,
	sc: any,
	s: Stream,
	prev: Image,
	snap: { any },
	places: { number },
	at: { [number]: any },
	count: number,
	cn: number
): number?
	local numW, nw, F, struct = plan.NumW, plan.NW, plan.F, plan.Struct
	local names, exacts, puts, offs, slots = plan.Names, plan.Exacts, plan.Puts, plan.Offs, plan.Slots
	local num, whole, held = sc.Num, sc.Whole, sc.Snap
	local room = cn + count
	if room * numW > blen(num) then
		local grown = bcreate(math.max(room * numW, 2 * blen(num)))
		bcopy(grown, 0, num, 0, cn * numW)
		num = grown
		sc.Num = grown
	end
	-- Large patches often repeat unchanged rows. Compare those rows before splitting
	-- them into fields.
	local first, differs, exact1 = count > 1 and 8 * count >= prev.N, plan.Differs, exacts[1]
	for x = 1, count do
		local i = places[x]
		local e = at[i]
		if struct and type(e) ~= "table" then
			return nil
		elseif first and not (if struct then differs(e, snap, (i - 1) * F) else e ~= snap[i] or exact1) then
			continue
		end
		local o, slot, hAt, sAt = cn * numW, cn * nw, cn * F, (i - 1) * F
		local open = i == 0
		if open then
			bfill(num, o, 0, numW)
		end
		for fi = 1, F do
			local key = names[fi]
			local v = if key then e[key] else e
			if i > 0 then
				local h = snap[sAt + fi]
				if v == h and (not exacts[fi] or (v ~= 0 and type(v) ~= "vector") or same(v, h)) then
					continue
				end
			end
			if not open then
				open = true
				if numW > 0 then
					bcopy(num, o, prev.Num, (i - 1) * numW, numW)
				end
				if nw > 0 then
					tmove(prev.Whole, (i - 1) * nw + 1, i * nw, slot + 1, whole)
				end
				tmove(snap, sAt + 1, sAt + F, hAt + 1, held)
			end
			local put = puts[fi]
			if put == ROW_U16 then
				if type(v) ~= "number" or v ~= v // 1 or v < 0 or v > 65535 then
					return nil
				end
				held[hAt + fi] = v
				writeu16(num, o + offs[fi], v)
			elseif put == ROW_U8 then
				if type(v) ~= "number" or v ~= v // 1 or v < 0 or v > 255 then
					return nil
				end
				held[hAt + fi] = v
				writeu8(num, o + offs[fi], v)
			elseif put == ROW_BOOL then
				if v ~= true and v ~= false then
					return nil
				end
				held[hAt + fi] = v
				writeu8(num, o + offs[fi], if v then 1 else 0)
			else
				held[hAt + fi] = snapOf(v)
				local f = plan.Fields[fi]
				if put == ROW_WHOLE then
					local b, n, st = f.Codec.Encode(s, s.Buf, 0, v)
					if st ~= nil then
						return nil
					end
					if i > 0 and f.Direct then
						-- Refund the field being replaced.
						s.GenericLeft += f.Charge + #prev.Whole[(i - 1) * nw + f.Slot]
					end
					whole[slot + slots[fi]] = readstring(b, 0, n)
				elseif not writeNum(f, num, o + offs[fi], v) then
					-- A different width violates the codec's plan.
					return nil
				end
			end
		end
		if open then
			cn += 1
			sc.Ch[cn] = i
		end
	end
	return cn
end

local function one(plan: any, sc: any, s: Stream, prev: Image, snap: { any }, i: number, e: any, cn: number): number?
	local places, at = sc.One, sc.At
	places[1], at[i] = i, e
	local count = stage(plan, sc, s, prev, snap, places, at, 1, cn)
	at[i] = nil
	return count
end

-- Counts the generic budget spent on this element's direct custom fields.
local function chargeOf(plan: any, img: Image, i: number): number
	local total = 0
	for _, f in plan.WholeFields do
		if f.Direct then
			total += f.Charge + #img.Whole[(i - 1) * plan.NW + f.Slot]
		end
	end
	return total
end

-- A joining player decodes the whole image in one frame, even when other players
-- receive only a small patch.
local function counted(sc: any, gen: number): number
	if gen > sc.Ceiling then
		error(
			string.format(
				"its t.Custom content needs %d B of the generic budget, more than one frame may carry (%d B)",
				gen,
				sc.Ceiling
			),
			0
		)
	end
	return gen
end

-- Full images -----------------------------------------------------------------
-- A dense array skips comparisons for a bounded number of Sets before sampling changes
-- again.
function fullImage(plan: any, value: any, s: Stream, sc: any, n: number, dense: number?, lkeys: { any }?): Image?
	local numW, nw, F = plan.NumW, plan.NW, plan.F
	local num = bcreate(n * numW)
	local whole: { string } = if nw > 0 then tcreate(n * nw) :: any else NO_WHOLE
	local keep = dense == nil or dense <= 0
	local snap = if keep then tcreate(n * F) else NO_KEYS
	s.Heap, s.GenericLeft = 0, COUNTER
	for i = 1, n do
		local e: any = if lkeys ~= nil then value[lkeys[i]] elseif plan.Array then value[i] else value
		if plan.Struct and type(e) ~= "table" then
			return nil
		end
		local o, slot, sAt = (i - 1) * numW, (i - 1) * nw, (i - 1) * F
		for fi, f in plan.Fields do
			local v = if f.Key ~= nil then e[f.Key] else e
			if keep then
				snap[sAt + fi] = snapOf(v)
			end
			local class = f.Class
			if class == BOOL then
				if v == true then
					writeu8(num, o + f.Off, 1)
				elseif v ~= false then
					return nil
				end
			elseif class == WHOLE then
				local b, c, st = f.Codec.Encode(s, s.Buf, 0, v)
				if st ~= nil then
					return nil
				end
				whole[slot + f.Slot] = readstring(b, 0, c)
			else
				if not writeNum(f, num, o + f.Off, v) then
					return nil
				end
			end
		end
	end
	lastId += 1
	local img: any = { N = n, Num = num, Whole = whole, Snap = if keep then snap else nil, Id = lastId, Dense = dense }
	if plan.Generic then
		img.Gen = counted(sc, COUNTER - s.GenericLeft)
	end
	return img
end

local function placePatch(plan: any, sc: any, c: number, d: number, num: buffer, whole: { string })
	local numW, nw = plan.NumW, plan.NW
	if numW > 0 then
		bcopy(num, (d - 1) * numW, sc.Num, (c - 1) * numW, numW)
	end
	if nw > 0 then
		tmove(sc.Whole, (c - 1) * nw + 1, c * nw, (d - 1) * nw + 1, whole)
	end
end

-- To avoid overwriting unread rows, move runs towards lower indices in forward order,
-- then towards higher indices in reverse order.
local function shift(list: { any }, width: number, runs: { number }, count: number, before: number, after: number)
	for x = before * width + 1, after * width do
		-- Growing one slot at a time doubles capacity as needed. Moving past the end
		-- could copy the list on every move.
		list[x] = false
	end
	for x = 1, count, 3 do
		local from, to, at = runs[x], runs[x + 1], runs[x + 2]
		if at < from then
			tmove(list, (from - 1) * width + 1, to * width, (at - 1) * width + 1)
		end
	end
	for x = count - 2, 1, -3 do
		local from, to, at = runs[x], runs[x + 1], runs[x + 2]
		if at > from then
			tmove(list, (from - 1) * width + 1, to * width, (at - 1) * width + 1)
		end
	end
	for x = before * width, after * width + 1, -1 do
		list[x] = nil
	end
end

-- Finds the first string at least as large as b from lo through hi - 1. Returns hi if
-- all are smaller.
local function lowerBound(list: { string }, lo: number, hi: number, b: string): number
	while lo < hi do
		local mid = (lo + hi) // 2
		if list[mid] < b then
			lo = mid + 1
		else
			hi = mid
		end
	end
	return lo
end
Delta.LowerBound = lowerBound

-- Collects only the keys named by Patch. Changed and removed base positions must be in
-- ascending order.
local function gather(
	plan: any,
	changes: any,
	removed: { any },
	s: Stream,
	prev: Image,
	sc: any
): (number?, number, number)
	local pBy, pk, pn, snap = prev.ByKey, prev.Keys :: { string }, prev.N, prev.Snap :: { any }
	local place: { [any]: number } = prev.Place or {}
	prev.Place = place
	local places: { number } = sc.Places
	table.clear(places)
	local rmPos, r = sc.Rm, 0
	if #removed > 0 then
		for _, k in removed do
			local b = pBy[k]
			if b ~= nil and changes[k] == nil then
				local i = place[k]
				if i == nil then
					i = lowerBound(pk, 1, pn + 1, b)
					place[k] = i
				end
				places[#places + 1] = i
			end
		end
		if #places > 1 then
			table.sort(places)
		end
		for _, i in places do
			if r == 0 or rmPos[r] ~= i then -- remove a repeated key once
				r += 1
				rmPos[r] = i
			end
		end
		table.clear(places)
	end
	local at: { [number]: any } = sc.At
	local added, np = 0, 0
	for k, e in changes do
		local i = place[k] -- only existing keys have positions
		if i == nil then
			local b = pBy[k]
			if b ~= nil then
				i = lowerBound(pk, 1, pn + 1, b)
				place[k] = i
			end
		end
		if i == nil then
			added += 1
		else
			np += 1
			places[np] = i
			at[i] = e
		end
	end
	if np > 1 then
		table.sort(places)
	end
	local cn = stage(plan, sc, s, prev, snap, places, at, np, 0)
	table.clear(at)
	return cn, r, added
end

-- Patches ---------------------------------------------------------------------
-- Encode all changes before building the image so a failed Set leaves the base intact.
function patchImage(
	plan: any,
	value: any,
	s: Stream,
	prev: Image,
	own: boolean?,
	sc: any,
	n: number,
	removed: { any }?
): Image?
	local numW, nw, F = plan.NumW, plan.NW, plan.F
	local struct, keyed, array = plan.Struct, plan.Keyed, plan.Array
	-- Capture the hint before running user code. A nested Set may take ownership of its
	-- tables.
	local snap, pBy, pk = prev.Snap :: { any }, prev.ByKey, prev.Keys :: { string }
	local pn = prev.N
	local pl: { any } = if keyed then prev.LKeys :: any else NO_KEYS
	local chPos, rmPos = sc.Ch, sc.Rm
	local cn, r, added, seen = 0, 0, 0, 0
	plan.Differs = plan.Differs or makeDiffers(plan)
	local differs, exact1 = plan.Differs, plan.Fields[1].Exact
	-- Dense maps skip comparisons temporarily and encode in key order.
	local dense = if keyed then prev.Dense else nil
	-- Patch already names the changed keys.
	local all = removed == nil and dense ~= nil and dense > 0
	s.Heap, s.GenericLeft = 0, COUNTER
	local m = math.min(n, pn)
	if removed ~= nil then
		local changed, gone, fresh = gather(plan, value, removed, s, prev, sc)
		if changed == nil then
			return nil
		elseif pn - gone + fresh > plan.Max then
			error(`the patched map would hold more than {plan.Max} entries`, 0)
		elseif pn - gone + fresh < plan.Min then
			error(`the patched map would hold {pn - gone + fresh} entries, fewer than its Min ({plan.Min})`, 0)
		elseif changed + gone + fresh == 0 then
			return prev
		end
		cn, r, seen, n = changed, gone, pn - gone, pn - gone + fresh
	end
	for i = 1, if removed ~= nil then 0 elseif keyed then pn else m do
		local e: any = if keyed then value[pl[i]] elseif array then value[i] else value
		if e == nil and keyed then
			r += 1
			rmPos[r] = i
			continue
		end
		seen += 1
		if all then
			continue
		end
		local differ
		if struct then
			if type(e) ~= "table" then
				return nil
			end
			differ = differs(e, snap, (i - 1) * F)
		else
			local h = snap[i]
			differ = e ~= h or (exact1 and not same(e, h))
		end
		if differ then
			local count = one(plan, sc, s, prev, snap, i, e, cn)
			if count == nil then
				return nil
			end
			cn = count
		end
		if seen == DENSE_PROBE and array and 4 * cn > 3 * seen then
			if not keyed then
				return false :: any
			end
			all, dense = true, DENSE_SETS + 1 -- encode the full map below
		end
	end
	if keyed then
		if removed == nil then
			n = 0
			for _ in value do
				n += 1
				if n > plan.Max then
					return nil
				end
			end
			if n < plan.Min then
				return nil
			end
		end
		m = seen
	end
	added = n - m
	local newBytes: { string } = NO_KEYS :: any
	local byNew: { [string]: any } = NO_BY :: any
	local fromId: number? = if prev.Id > 0 then prev.Id else nil -- nil for the empty base
	if keyed and added > 0 then
		local fresh, a = tcreate(added), 0
		for k in value do
			if pBy[k] == nil then
				a += 1
				fresh[a] = k
			end
		end
		if a ~= added then
			return nil
		end
		newBytes, byNew = tcreate(added) :: any, {}
		local keyCodec = plan.KeyCodec
		for j = 1, added do
			local k = fresh[j]
			local b, c, st = keyCodec.Encode(s, s.Buf, 0, k)
			if st ~= nil then
				return nil
			end
			-- A table has only one zero key, so send 0 when a tiny negative key rounds
			-- to -0.
			if plan.SignedZeroKey and readu8(b, c - 1) == 128 then
				if
					(c == 2 and readu8(b, 0) == 0)
					or (c == 3 and readu16(b, 0) == 0)
					or (c == 4 and readu32(b, 0) == 0x80000000)
				then
					writeu8(b, c - 1, 0)
				end
			end
			local bytes = readstring(b, 0, c)
			if byNew[bytes] ~= nil then
				error(`{plan.Path}: two keys encode to the same bytes ({byNew[bytes]} and {k})`, 0)
			end
			byNew[bytes] = k
			newBytes[j] = bytes
		end
		table.sort(newBytes)
		-- A new key cannot share a kept key's bytes. Reusing a removed key's bytes
		-- makes it a kept entry on the wire.
		local x = 1
		for j = 1, added do
			local b = newBytes[j]
			local lo = lowerBound(pk, 1, pn + 1, b)
			if lo <= pn and pk[lo] == b then
				while x <= r and rmPos[x] < lo do
					x += 1
				end
				if x <= r and rmPos[x] == lo then
					fromId = nil
				else
					error(`{plan.Path}: two keys encode to the same bytes ({pl[lo]} and {byNew[b]})`, 0)
				end
			end
		end
	end
	if keyed and (all or pn == 0) then
		-- Full images follow the merged key order, even while comparisons are disabled.
		local keys, lkeys = pk, pl
		if r > 0 or added > 0 then
			keys, lkeys = tcreate(n) :: any, tcreate(n)
			local i, j, x = 1, 1, 1
			for d = 1, n do
				while x <= r and rmPos[x] == i do
					i += 1
					x += 1
				end
				local a, b = pk[i], newBytes[j]
				if b == nil or (a ~= nil and a < b) then
					keys[d], lkeys[d] = a, pl[i]
					i += 1
				else
					keys[d], lkeys[d] = b, byNew[b]
					j += 1
				end
			end
		end
		local left = if all and not sc.Patched then dense :: number - 1 else nil
		local img = fullImage(plan, value, s, sc, n, left, lkeys)
		if img ~= nil then
			own = own and Delta.InFlight <= 1
			local byKey = if own and not table.isfrozen(pBy) then pBy else clone(pBy)
			for x = 1, r do
				byKey[pl[rmPos[x]]] = nil
			end
			for j = 1, added do
				byKey[byNew[newBytes[j]]] = newBytes[j]
			end
			img.Keys, img.LKeys, img.ByKey = keys, if lkeys == pl and not own then clone(pl) else lkeys, byKey
			if own then
				prev.Snap, prev.ByKey = nil, nil
			end
		end
		return img
	end
	for j = 1, added do
		local e: any = if keyed then value[byNew[newBytes[j]]] elseif array then value[m + j] else value
		if one(plan, sc, s, prev, snap, 0, e, cn + j - 1) == nil then
			return nil
		end
	end
	local gen: number? = nil
	if plan.Generic then
		local total = (prev.Gen or 0) + COUNTER - s.GenericLeft
		for x = 1, r do
			total -= chargeOf(plan, prev, rmPos[x])
		end
		for i = if keyed then pn + 1 else n + 1, pn do
			total -= chargeOf(plan, prev, i)
		end
		if total > sc.Ceiling and plan.Nested then
			-- Replaced or removed nested custom data still counts towards the estimate.
			-- Recount the whole value before rejecting it.
			if removed ~= nil then
				return false :: any
			end
			return if keyed then patchImage(plan, value, s, EMPTY, false, sc, 0) else fullImage(plan, value, s, sc, n)
		end
		gen = counted(sc, total)
	end
	own = own and Delta.InFlight <= 1 -- no more game code runs
	local chg: { number } = tcreate(cn) :: any
	local pure = r == 0 and added == 0 and n == pn
	-- For a few field changes, reuse the base blocks in place and save the replaced
	-- rows in the base.
	local few = pure and own and 8 * cn < n
	if few and prev.Back ~= nil then
		rebuild(prev.Back)
	end
	local num: buffer = if few then prev.Num else takeNum(n * numW)
	local whole: { string } = NO_WHOLE
	-- Save the replaced rows and their record for a small patch.
	local old: any, oldWhole: any, rec: Shapes.ValueRecord? = nil, nil, nil
	local newSnap: { any }
	local keys, lkeys, byKey = pk, if keyed then pl else nil, pBy
	local rm: { number }?, ins: { number }? = nil, nil
	if pure then
		local scNum, scWhole, scSnap = sc.Num, sc.Whole, sc.Snap
		if few then
			whole = prev.Whole
			old, oldWhole = bcreate(cn * numW), if nw > 0 then tcreate(cn * nw) :: any else NO_WHOLE
		else
			bcopy(num, 0, prev.Num, 0, n * numW)
			whole = if nw > 0 then copyWhole(prev.Whole) else NO_WHOLE
		end
		newSnap = if own then snap else clone(snap)
		if keyed and not own then
			-- Another line of the same value owns these key tables and can edit them in
			-- place on a later Set.
			byKey, lkeys = clone(byKey), clone(pl)
		end
		for c = 1, cn do
			local i = chPos[c]
			chg[c] = i
			local at, o = (i - 1) * numW, (c - 1) * numW
			if few then
				bcopy(old, o, num, at, numW)
			end
			bcopy(num, at, scNum, o, numW)
			if nw > 0 then
				local slot, from = (i - 1) * nw, (c - 1) * nw
				if few then
					tmove(whole, slot + 1, slot + nw, from + 1, oldWhole)
				end
				tmove(scWhole, from + 1, from + nw, slot + 1, whole)
			end
			tmove(scSnap, (c - 1) * F + 1, c * F, (i - 1) * F + 1, newSnap)
		end
		if few and prev.Held and plan.Quick then
			rec = DeltaRecord.Patch(plan, old, oldWhole, scNum, scWhole, chg, cn, n)
		end
	else
		if nw > 0 then
			whole = tcreate(n * nw) :: any
		end
		newSnap = if own then snap else tcreate(n * F)
		local moved: { number }, mn = sc.Moved, 0 -- first and last kept indices, then the new start
		local d = 0 -- elements placed
		local cp = 1 -- next changed element among the kept rows
		local function run(from: number, to: number)
			local len = to - from + 1
			if len <= 0 then
				return
			end
			bcopy(num, d * numW, prev.Num, (from - 1) * numW, len * numW)
			if nw > 0 then
				tmove(prev.Whole, (from - 1) * nw + 1, to * nw, d * nw + 1, whole)
			end
			moved[mn + 1], moved[mn + 2], moved[mn + 3] = from, to, d + 1
			mn += 3
			if keyed then
				tmove(pk, from, to, d + 1, keys :: any)
			end
			while cp <= cn and chPos[cp] <= to do
				local at = d + chPos[cp] - from + 1
				chg[cp] = at
				placePatch(plan, sc, cp, at, num, whole)
				cp += 1
			end
			d += len
		end
		if keyed then
			keys, lkeys = tcreate(n) :: any, if own then pl else tcreate(n) :: any
			-- Only the newest image needs ByKey. Record encoding reads Keys.
			byKey = if own and not table.isfrozen(pBy) then pBy else clone(pBy)
			local insList: { number } = tcreate(added) :: any
			for x = 1, r do
				byKey[pl[rmPos[x]]] = nil
			end
			local i, x, j = 1, 1, 1
			while i <= pn or j <= added do
				local stop = if x <= r then rmPos[x] else pn + 1 -- end of the kept run
				if j <= added then
					local b = newBytes[j]
					local lo = lowerBound(pk, i, stop, b)
					if lo < stop or stop > pn then
						run(i, lo - 1)
						i = lo
						d += 1
						keys[d] = b
						byKey[byNew[b]] = b
						insList[j] = d
						placePatch(plan, sc, cn + j, d, num, whole)
						j += 1
						continue
					end
				end
				run(i, stop - 1)
				i = stop + 1 -- past the removed element
				x += 1
			end
			rm = tmove(rmPos, 1, r, 1, tcreate(r) :: { number })
			ins = insList
		else
			run(1, m)
			for j = 1, added do
				placePatch(plan, sc, cn + j, m + j, num, whole)
			end
		end
		if own then
			shift(snap, F, moved, mn, pn, n)
			if keyed then
				shift(pl, 1, moved, mn, pn, n)
			end
		else
			for x = 1, mn, 3 do
				local from, to, at = moved[x], moved[x + 1], moved[x + 2]
				tmove(snap, (from - 1) * F + 1, to * F, (at - 1) * F + 1, newSnap)
				if keyed then
					tmove(pl, from, to, at, lkeys :: any)
				end
			end
		end
		for c = 1, cn + added do
			local at = if c <= cn then chg[c] elseif ins ~= nil then ins[c - cn] else m + c - cn
			tmove(sc.Snap, (c - 1) * F + 1, c * F, (at - 1) * F + 1, newSnap)
			if c > cn and ins ~= nil then
				(lkeys :: { any })[at] = byNew[newBytes[c - cn]]
			end
		end
	end
	if own then
		prev.Snap = nil
		prev.ByKey = nil
	end
	lastId += 1
	-- Growing a table allocates it again. Reserve room for all 16 fields, including
	-- those filled in later.
	local img: any = {
		N = n,
		Num = num,
		Whole = whole,
		Keys = keys,
		LKeys = lkeys,
		ByKey = byKey,
		Snap = newSnap,
		Place = if keys == pk then prev.Place else nil,
		Id = lastId,
		From = fromId,
		Chg = chg,
		RootChg = nil,
		Rec = rec,
		Held = nil,
		Next = nil,
		Back = nil,
	}
	if not pure then
		img.Rm, img.Ins = rm, ins
	end
	if gen ~= nil then
		img.Gen = gen
	end
	if array and 4 * cn > 3 * m and m > 0 then
		img.Dense = DENSE_SETS
	end
	if few then
		img.Back = prev
		prev.Num, prev.Whole, prev.Next = old, oldWhole, img
	end
	if pure and fromId ~= nil and (keyed or array) then
		-- Field changes preserve row positions. Merge the lists so a single record can
		-- take players from their base through every patch before the flush. Once the
		-- list exceeds the limit, compare every element as for unrelated images.
		local rootChg = prev.RootChg
		if prev.Held then
			img.RootChg = chg -- From supplies the root when Root is absent
		elseif rootChg ~= nil and #rootChg + cn <= CHAIN_MAX and (#rootChg + cn) * 8 <= n then
			img.Root, img.RootChg = prev.Root or prev.From, union(rootChg, chg)
		end
	end
	return img
end

-- Delta records ---------------------------------------------------------------
--- A nil base produces a keyframe from the zero state. The stream omits the lead byte
--- for AppendBody.
function Delta.Encode(plan: any, base: Image?, cur: Image): Shapes.ValueRecord
	compileFields(plan)
	if base ~= nil then
		if cur.Rec ~= nil and cur.From == base.Id then
			return cur.Rec
		elseif base.Next ~= nil then
			rebuild(base)
		end
	end
	if cur.Next ~= nil then
		rebuild(cur)
	end
	return DeltaRecord.Write(plan, base, cur)
end

local ApplyM: any = nil
local function apply(): any
	if ApplyM == nil then
		ApplyM = (require :: any)(script.Parent.DeltaApply)
	end
	return ApplyM
end

function Delta.Read(plan: any, rx: any, r: Shapes.Reader, c: number, out: { any }, at: number): (number, number)
	return apply().Read(plan, rx, r, c, out, at)
end

--- Deltas require an initial keyframe.
function Delta.NewRx(): any
	return apply().NewRx()
end

return Delta
