--!nonstrict
-- Random schemas exercise round trips, size bounds, heap charges and Explain.
-- Truncating or changing the bytes also checks the reader.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T

local ANGLE_SCALE = 2 * math.pi / 65536
local BIG = false -- request the largest encodings

local function deepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= type(b) then
		return false
	end
	if type(a) == "buffer" then
		return buffer.tostring(a) == buffer.tostring(b)
	end
	if type(a) ~= "table" then
		return false
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function show(v: any, depth: number?): string
	local d = depth or 0
	if type(v) == "table" then
		if d > 4 then
			return "{...}"
		end
		local parts = {}
		for k, x in v do
			table.insert(parts, `{tostring(k)}={show(x, d + 1)}`)
			if #parts > 12 then
				table.insert(parts, "...")
				break
			end
		end
		return "{" .. table.concat(parts, ",") .. "}"
	elseif type(v) == "buffer" then
		return `buf({buffer.len(v)})`
	elseif type(v) == "string" then
		return string.format("%q", if #v > 24 then string.sub(v, 1, 24) .. "..." else v)
	end
	return tostring(v)
end

-- Each generator supplies a schema, a description, a value maker
-- and flags for comparisons.
type Gen = { Schema: any, Text: string, Make: (rng: Random) -> any, Unordered: boolean, Nilable: boolean }

local function str(rng: Random, min: number, max: number): string
	local n = rng:NextInteger(min, max)
	local parts = table.create(n)
	for i = 1, n do
		parts[i] = string.char(rng:NextInteger(97, 122))
	end
	return table.concat(parts)
end

-- Half of them take an odd character, so they travel unpacked.
local function compactText(r: Random, min: number, max: number): string
	local text = str(r, min, max)
	if #text > 0 and r:NextInteger(0, 1) == 0 then
		local at = r:NextInteger(1, #text)
		text = string.sub(text, 1, at - 1) .. "-" .. string.sub(text, at + 1)
	end
	return text
end

local function leaf(rng: Random): Gen
	local pick = rng:NextInteger(1, 40)
	local function g(schema, text, make, nilable, unordered): Gen
		return { Schema = schema, Text = text, Make = make, Unordered = unordered == true, Nilable = nilable == true }
	end
	local function int(lo, hi)
		return function(r: Random)
			local e = r:NextInteger(1, 6)
			if BIG then
				return if e % 2 == 0 then lo else hi
			elseif e == 1 then
				return lo
			elseif e == 2 then
				return hi
			end
			return math.floor(lo + (hi - lo) * r:NextNumber())
		end
	end
	if pick == 1 then
		return g(t.U8, "U8", int(0, 255))
	elseif pick == 2 then
		return g(t.U16, "U16", int(0, 65535))
	elseif pick == 3 then
		return g(t.U24, "U24", int(0, 16777215))
	elseif pick == 4 then
		return g(t.U32, "U32", int(0, 4294967295))
	elseif pick == 5 then
		return g(t.I8, "I8", int(-128, 127))
	elseif pick == 6 then
		return g(t.I16, "I16", int(-32768, 32767))
	elseif pick == 7 then
		return g(t.I24, "I24", int(-8388608, 8388607))
	elseif pick == 8 then
		return g(t.I32, "I32", int(-2147483648, 2147483647))
	elseif pick == 9 then
		return g(t.VarUInt, "VarUInt", function(r)
			if BIG then
				return 2 ^ 53
			end
			return math.floor(2 ^ (r:NextNumber() * 53)) - 1
		end)
	elseif pick == 10 then
		return g(t.VarInt, "VarInt", function(r)
			if BIG then
				return -(2 ^ 53)
			end
			local m = math.floor(2 ^ (r:NextNumber() * 53)) - 1
			return if r:NextInteger(0, 1) == 0 then m else -m - 1
		end)
	elseif pick == 11 then
		local lo = rng:NextInteger(-1000, 1000)
		local span = math.floor(2 ^ (rng:NextNumber() * 40))
		return g(t.Int(lo, lo + span), `Int({lo},{lo + span})`, int(lo, lo + span))
	elseif pick == 12 then
		return g(t.F32, "F32", function(r)
			return H.F32((r:NextNumber() - 0.5) * 2 ^ r:NextInteger(-20, 40))
		end)
	elseif pick == 13 then
		return g(t.F64, "F64", function(r)
			return (r:NextNumber() - 0.5) * 2 ^ r:NextInteger(-200, 200)
		end)
	elseif pick == 14 then
		return g(t.F16, "F16", function(r)
			return r:NextInteger(-2048, 2048)
		end)
	elseif pick == 15 then
		return g(t.F24, "F24", function(r)
			return r:NextInteger(-65536, 65536)
		end)
	elseif pick == 16 then
		return g(t.Angle, "Angle", function(r)
			return r:NextInteger(0, 65535) * ANGLE_SCALE
		end)
	elseif pick == 17 then
		local lo = rng:NextInteger(-50, 50)
		local steps = rng:NextInteger(1, 70000)
		local step = ({ 0.5, 0.25, 1 / 1024, 2, 0.125 })[rng:NextInteger(1, 5)]
		local hi = lo + steps * step
		return g(t.Float(lo, hi, step), `Float({lo},{hi},{step})`, function(r)
			local e = r:NextInteger(1, 5)
			local q = if e == 1 then 0 elseif e == 2 then steps else r:NextInteger(0, steps)
			return lo + q * step
		end)
	elseif pick == 18 then
		return g(t.Float(-100, 100), "Float(-100,100)", function(r)
			return H.F32((r:NextNumber() - 0.5) * 199)
		end)
	elseif pick == 19 then
		return g(t.Bool, "Bool", function(r)
			return r:NextInteger(0, 1) == 1
		end)
	elseif pick == 20 then
		local count = ({ 1, 2, 3, 5, 16, 17, 40, 256, 257, 300 })[rng:NextInteger(1, 10)]
		local names = table.create(count)
		for i = 1, count do
			names[i] = "m" .. i
		end
		return g(t.Enum(table.unpack(names)), `Enum[{count}]`, function(r)
			return names[r:NextInteger(1, count)]
		end)
	elseif pick == 21 then
		local lo = rng:NextInteger(0, 3)
		local hi = lo + rng:NextInteger(0, 40)
		return g(t.String(hi, { Min = lo }), `String({hi},Min={lo})`, function(r)
			return str(r, if BIG then hi else lo, hi)
		end)
	elseif pick == 22 then
		local hi = rng:NextInteger(1, 300)
		return g(t.Buffer(hi), `Buffer({hi})`, function(r)
			return buffer.fromstring(str(r, if BIG then hi else 0, hi))
		end)
	elseif pick == 23 then
		local comp = rng:NextInteger(1, 4)
		if comp == 1 then
			return g(t.Vector3(), "Vector3", function(r)
				return vector.create(r:NextInteger(-999, 999), r:NextInteger(-999, 999), r:NextInteger(-999, 999))
			end)
		elseif comp == 2 then
			return g(t.Vector3(t.F16), "Vector3(F16)", function(r)
				return vector.create(r:NextInteger(-999, 999), r:NextInteger(-999, 999), r:NextInteger(-999, 999))
			end)
		elseif comp == 3 then
			return g(t.Vector3(t.Int(-100, 100)), "Vector3(Int)", function(r)
				return vector.create(r:NextInteger(-100, 100), r:NextInteger(-100, 100), r:NextInteger(-100, 100))
			end)
		end
		return g(t.Vector3(t.Angle), "Vector3(Angle)", function(r)
			return vector.create(
				H.F32(r:NextInteger(0, 65535) * ANGLE_SCALE),
				H.F32(r:NextInteger(0, 65535) * ANGLE_SCALE),
				H.F32(r:NextInteger(0, 65535) * ANGLE_SCALE)
			)
		end)
	elseif pick == 24 then
		return g(t.Literal("only"), "Literal1", function()
			return "only"
		end)
	elseif pick == 25 then
		return g(t.Literal(1, "two", true), "Literal3", function(r)
			return ({ 1, "two", true } :: { any })[r:NextInteger(1, 3)]
		end)
	elseif pick == 26 then
		return g(t.Unknown(200), "Unknown", function(r)
			local e = r:NextInteger(1, 6)
			if e == 1 then
				return r:NextInteger(-100000, 100000)
			elseif e == 2 then
				return str(r, 0, 10)
			elseif e == 3 then
				return { r:NextInteger(0, 9), str(r, 0, 4), true }
			elseif e == 4 then
				return { a = 1.5, b = { c = false } }
			elseif e == 5 then
				return r:NextNumber()
			end
			return true
		end, false, true)
	elseif pick == 28 then
		-- Include single-value ranges, zero maxima and empty structs.
		local lo = rng:NextInteger(-300, 300)
		return g(t.Int(lo, lo), `Int({lo},{lo})`, function()
			return lo
		end)
	elseif pick == 29 then
		local lo = rng:NextInteger(-300, 300)
		return g(t.Float(lo, lo), `Float({lo},{lo})`, function()
			return lo
		end)
	elseif pick == 30 then
		local lo = rng:NextInteger(-300, 300)
		return g(t.Float(lo, lo, 0.5), `Float({lo},{lo},0.5)`, function()
			return lo
		end)
	elseif pick == 31 then
		-- When the step leaves a remainder, include both full steps and the maximum.
		local step = ({ 0.3, 0.4, 2, 3, 0.7 })[rng:NextInteger(1, 5)]
		local whole = rng:NextInteger(1, 300)
		local part = ({ 0.25, 0.5, 0.75 })[rng:NextInteger(1, 3)]
		local hi = step * (whole + part)
		return g(t.Float(0, hi, step), `Float(0,{hi},{step})`, function(r)
			if r:NextInteger(0, 2) == 0 then
				return hi
			end
			return r:NextInteger(0, whole) * step
		end)
	elseif pick == 32 then
		return g(t.String(0), "String(0)", function()
			return ""
		end)
	elseif pick == 33 then
		return g(t.Buffer(0), "Buffer(0)", function()
			return buffer.create(0)
		end)
	elseif pick == 34 then
		return g(t.Clamp(t.F16), "Clamp(F16)", function(r)
			return r:NextInteger(-2048, 2048)
		end)
	elseif pick == 35 then
		return g(t.Clamp(t.Float(-8, 8, 0.5)), "Clamp(Float(-8,8,0.5))", function(r)
			return r:NextInteger(-16, 16) * 0.5
		end)
	elseif pick == 36 then
		local even = t.Refine(t.U8, function(v)
			return v % 2 == 0
		end, "an even number")
		return g(even, "Refine(U8)", function(r)
			return r:NextInteger(0, 127) * 2
		end)
	elseif pick == 37 then
		return g(t.UserId, "UserId", function(r)
			return r:NextInteger(-5, 2 ^ 40)
		end)
	elseif pick == 38 then
		-- This case also uses the name Unknown because it shares
		-- the generic budget per record.
		local pair = t.Custom({
			Id = "fuzz.pair",
			MinSize = 1,
			MaxSize = 3,
			Write = function(b: buffer, at: number, v: { number }): number
				buffer.writeu8(b, at, #v)
				for i = 1, #v do
					buffer.writeu8(b, at + i, v[i])
				end
				return 1 + #v
			end,
			Read = function(b: buffer, at: number, available: number): ({ number }, number)
				local n = buffer.readu8(b, at)
				assert(n <= 2 and 1 + n <= available, "bad pair")
				local v = table.create(n)
				for i = 1, n do
					v[i] = buffer.readu8(b, at + i)
				end
				return v, 1 + n
			end,
		})
		return g(pair, "Custom/Unknown", function(r)
			local v = {}
			for i = 1, r:NextInteger(0, 2) do
				v[i] = r:NextInteger(0, 255)
			end
			return v
		end)
	elseif pick == 39 then
		local ok, empty = pcall(t.Struct, {})
		if ok then
			return g(empty, "Struct()", function()
				return {}
			end)
		end
		return g(t.U8, "U8", int(0, 255))
	elseif pick == 40 then
		local lo = rng:NextInteger(0, 5)
		local hi = lo + rng:NextInteger(0, if rng:NextInteger(0, 2) == 0 then 251 else 30)
		return g(t.String(hi, { Min = lo, Compact = true }), `Compact({hi},Min={lo})`, function(r)
			return compactText(r, if BIG then hi else lo, hi)
		end)
	end
	return g(
		t.Wrap(t.U16, function(v)
			return v.id
		end, function(id)
			return { id = id }
		end),
		"Wrap(U16)",
		function(r)
			return { id = r:NextInteger(0, 65535) }
		end
	)
end

local gen: (rng: Random, depth: number) -> Gen

local function structGen(rng: Random, depth: number, maxFields: number): Gen
	local count = rng:NextInteger(1, maxFields)
	local fields, gens, texts = {}, {}, {}
	local unordered = false
	for i = 1, count do
		local key = string.char(96 + rng:NextInteger(1, 26)) .. i
		local child = gen(rng, depth + 1)
		fields[key] = child.Schema
		gens[key] = child
		unordered = unordered or child.Unordered
		table.insert(texts, `{key}={child.Text}`)
	end
	return {
		Schema = t.Struct(fields),
		Text = "{" .. table.concat(texts, ",") .. "}",
		Make = function(r)
			local v = {}
			for key, child in gens do
				v[key] = child.Make(r)
			end
			return v
		end,
		Unordered = unordered,
		Nilable = false,
	}
end

function gen(rng: Random, depth: number): Gen
	local pick = if depth >= 4 then 1 else rng:NextInteger(1, 20)
	if pick <= 8 then
		return leaf(rng)
	elseif pick <= 11 then
		return structGen(rng, depth, 7)
	elseif pick == 12 then
		local inner = gen(rng, depth + 1)
		if inner.Nilable or inner.Text == "None" then
			return inner
		end
		return {
			Schema = t.Optional(inner.Schema),
			Text = `Opt({inner.Text})`,
			Make = function(r)
				if not BIG and r:NextInteger(0, 2) == 0 then
					return nil
				end
				return inner.Make(r)
			end,
			Unordered = inner.Unordered,
			Nilable = true,
		}
	elseif pick <= 15 then
		local inner = gen(rng, depth + 1)
		local max = ({ 0, 1, 3, 8, 9, 17, 40, 130 })[rng:NextInteger(1, 8)]
		if inner.Text == "Literal1" then
			-- An item with no wire size would invalidate the array definition.
			inner = leaf(Random.new(1))
			if inner.Text == "Literal1" then
				return inner
			end
		end
		-- A present last element gives the array of optionals a definite length.
		return {
			Schema = t.Array(inner.Schema, max),
			Text = `Array({inner.Text},{max})`,
			Make = function(r)
				local n = if BIG or r:NextInteger(0, 3) == 0 then max else r:NextInteger(0, max)
				local v = table.create(n)
				for i = 1, n do
					local x = inner.Make(r)
					if x == nil and inner.Nilable then
						-- A hole needs a later element, so retry a missing last value.
						local tries = 0
						while x == nil and i == n and tries < 50 do
							x = inner.Make(r)
							tries += 1
						end
					end
					v[i] = x
				end
				if inner.Nilable then
					-- Trim trailing nils so #v agrees with the length that remains.
					local last = 0
					for i = 1, n do
						if v[i] ~= nil then
							last = i
						end
					end
					local dense = table.create(last)
					for i = 1, last do
						dense[i] = v[i]
					end
					return dense
				end
				return v
			end,
			-- A byte change can remove the last item and shorten
			-- the array that # reports.
			Unordered = inner.Unordered or inner.Nilable,
			Nilable = false,
		}
	elseif pick == 16 then
		local value = gen(rng, depth + 1)
		if value.Nilable then
			return value
		end
		local keyKind = rng:NextInteger(1, 4)
		local key = if keyKind == 1
			then t.U8
			elseif keyKind == 2 then t.String(6)
			elseif keyKind == 3 then t.Enum("a", "b", "c", "d")
			else t.String(6, { Compact = true })
		local isSet = rng:NextInteger(0, 3) == 0
		local max = rng:NextInteger(1, 12)
		return {
			Schema = if isSet then t.Set(key, max) else t.Map(key, value.Schema, max),
			Text = if isSet then `Set(k{keyKind},{max})` else `Map(k{keyKind},{value.Text},{max})`,
			Make = function(r)
				local v = {}
				for _ = 1, if BIG then max * 3 else r:NextInteger(0, math.min(max, 4)) do
					local have = 0
					for _ in v do
						have += 1
					end
					if have >= max then
						break
					end
					local k: any = if keyKind == 1
						then r:NextInteger(0, 255)
						elseif keyKind == 2 then str(r, if BIG then 6 else 0, 6)
						elseif keyKind == 3 then ({ "a", "b", "c", "d" })[r:NextInteger(1, 4)]
						else compactText(r, if BIG then 6 else 0, 6)
					v[k] = if isSet then true else value.Make(r)
				end
				return v
			end,
			Unordered = true,
			Nilable = false,
		}
	elseif pick == 17 then
		local count = ({ 1, 2, 3, 16, 17, 20 })[rng:NextInteger(1, 6)]
		local cases, gens, names = {}, {}, {}
		local unordered = false
		for i = 1, count do
			local name = "C" .. string.format("%02d", i)
			names[i] = name
			if rng:NextInteger(0, 4) == 0 then
				cases[name] = t.None
			else
				local child = if i <= 3 then gen(rng, depth + 1) else leaf(rng)
				if child.Nilable then
					cases[name] = t.None
				else
					cases[name] = child.Schema
					gens[name] = child
					unordered = unordered or child.Unordered
				end
			end
		end
		return {
			Schema = t.Variant(cases),
			Text = `Variant[{count}]`,
			Make = function(r)
				local name = names[r:NextInteger(1, count)]
				local child = gens[name]
				return { Type = name, Value = if child then child.Make(r) else nil }
			end,
			Unordered = unordered,
			Nilable = false,
		}
	elseif pick == 18 then
		local ok, err = gen(rng, depth + 1), gen(rng, depth + 1)
		return {
			Schema = t.Result(ok.Schema, err.Schema),
			Text = `Result({ok.Text},{err.Text})`,
			Make = function(r)
				if r:NextInteger(0, 1) == 0 then
					return { Ok = true, Value = ok.Make(r) }
				end
				return { Ok = false, Error = err.Make(r) }
			end,
			Unordered = ok.Unordered or err.Unordered,
			Nilable = false,
		}
	elseif pick == 19 then
		-- Use number, string and boolean so typeof distinguishes the alternatives.
		local a = { t.U8, t.Int(-5, 5), t.F32, t.VarInt, t.Bool }
		local which = rng:NextInteger(1, #a)
		local strKind = rng:NextInteger(1, 3)
		local b = if strKind == 1
			then t.String(8)
			elseif strKind == 2 then t.Enum("x", "y", "z")
			else t.String(8, { Compact = true })
		return {
			Schema = t.Either(a[which], b),
			Text = `Either({which},{strKind})`,
			Make = function(r)
				if r:NextInteger(0, 1) == 0 then
					if which == 5 then
						return r:NextInteger(0, 1) == 1
					elseif which == 2 then
						return r:NextInteger(-5, 5)
					elseif which == 3 then
						return H.F32(r:NextNumber())
					end
					return r:NextInteger(0, 255)
				end
				return if strKind == 1
					then str(r, 0, 8)
					elseif strKind == 2 then ({ "x", "y", "z" })[r:NextInteger(1, 3)]
					else compactText(r, 0, 8)
			end,
			Unordered = false,
			Nilable = false,
		}
	end
	return structGen(rng, depth, 14)
end

local function bytesEqual(a: buffer, b: buffer): boolean
	return buffer.tostring(a) == buffer.tostring(b)
end

local SCHEMAS = 300
local VALUES = 6
local ROOM = 2 ^ 40 -- more generic budget than any value needs

describe("random schemas", function()
	for _, dir in { "S2C", "C2S" } do
		it(`{dir}: tuples round trip, prefixes are refused`, function()
			local problems = {}
			local done = 0
			for seed = 1, 200 do
				local rng = Random.new(seed * 104729 + (if dir == "C2S" then 7 else 0))
				local count = rng:NextInteger(1, 6)
				local gens, schemas, texts = {}, {}, {}
				for i = 1, count do
					gens[i] = gen(rng, 2)
					schemas[i] = gens[i].Schema
					texts[i] = gens[i].Text
				end
				local okc, codec = pcall(H.Args, schemas, dir)
				if not okc then
					continue
				end
				for vi = 1, 5 do
					local values = table.create(count)
					BIG = vi == 1
					for i = 1, count do
						values[i] = gens[i].Make(rng)
					end
					BIG = false
					local tag = `tuple seed {seed} v{vi} {dir} ({string.sub(table.concat(texts, " ; "), 1, 300)})`
					local bytes, refs, est = H.Encode(codec, table.unpack(values, 1, count))
					if est ~= nil then
						table.insert(problems, `ENCODE {tostring(est)}: {tag}`)
						continue
					end
					local okd, st, c, out = pcall(H.Decode, codec, bytes, refs)
					local n = buffer.len(bytes)
					if not okd or st ~= 0 or c ~= n then
						table.insert(problems, `DECODE {tostring(st)} c={tostring(c)}/{n}: {tag}`)
						continue
					end
					done += 1
					for i = 1, count do
						if not deepEqual(out[i], values[i]) then
							table.insert(problems, `MISMATCH arg {i} got {show(out[i])} want {show(values[i])}: {tag}`)
							break
						end
					end
					local size = codec.Size
					if size.MaxSize ~= nil and n > size.MaxSize then
						table.insert(problems, `OVER MaxSize {n} > {size.MaxSize}: {tag}`)
					end
					local step = if n > 40 then math.max(1, n // 20) else 1
					for len = 0, n - 1, step do
						local b = buffer.create(len)
						buffer.copy(b, 0, bytes, 0, len)
						local okp, pst = pcall(H.Decode, codec, b, refs)
						if not okp or pst == 0 then
							table.insert(problems, `PREFIX {len}/{n} {tostring(pst)}: {tag}`)
							break
						end
					end
					for _ = 1, 4 do
						if n == 0 then
							break
						end
						local b = buffer.create(n)
						buffer.copy(b, 0, bytes, 0, n)
						buffer.writeu8(b, rng:NextInteger(0, n - 1), rng:NextInteger(0, 255))
						local okm, mst = pcall(H.Decode, codec, b, refs)
						if not okm then
							table.insert(problems, `MUTATION THREW {tostring(mst)}: {H.Hex(b)} {tag}`)
							break
						end
					end
				end
			end
			expect(done > 0).toBe(true)
			for i = 1, math.min(#problems, 20) do
				print(`FUZZ TUPLE PROBLEM {i}: {problems[i]}`)
			end
			expect(#problems).toBe(0)
		end)
	end
	for _, dir in { "S2C", "C2S" } do
		it(`{dir}: round trip, strict prefixes, mutations, re-encode`, function()
			local problems = {}
			local function problem(text: string)
				if #problems < 25 then
					table.insert(problems, text)
				end
			end
			local stats = { schemas = 0, values = 0, prefixes = 0, mutations = 0, accepted = 0 }
			for seed = 1, SCHEMAS do
				local rng = Random.new(seed * 7919 + (if dir == "C2S" then 13 else 0))
				local g = gen(rng, 0)
				local okc, codec = pcall(H.Codec, g.Schema, dir)
				if not okc then
					-- A schema can exceed the header or amplification limit. Count only
					-- those that compile.
					continue
				end
				stats.schemas += 1
				for vi = 1, VALUES do
					BIG = vi <= 2
					local value = g.Make(rng)
					BIG = false
					local tag = `seed {seed} v{vi} {dir} {string.sub(g.Text, 1, 300)} value {show(value)}`
					BIG = false
					local bytes, refs, est, stream = H.Encode(codec, value)
					if est ~= nil then
						-- Many t.Unknown values can legitimately exceed the generic
						-- budget for one record. Nothing else may refuse the value.
						local s = H.Writer.NewStream(16)
						s.GenericLeft = ROOM
						local okw, _, _, why = pcall(codec.Encode, s, s.Buf, 0, value)
						if not okw or why ~= nil or ROOM - s.GenericLeft <= H.Writer.GenericCeiling then
							problem(`ENCODE {tostring(est)}: {tag} :: {tostring(codec.Explain(value))}`)
						end
						continue
					end
					stats.values += 1
					local okd, st, c, out, r = pcall(H.Decode, codec, bytes, refs)
					if not okd then
						problem(`DECODE THREW {tostring(st)}: {tag}`)
						continue
					end
					local n = buffer.len(bytes)
					if st ~= 0 or c ~= n then
						problem(`DECODE st={st} c={c}/{n} path={tostring(r.FailPath)}: {tag}`)
						continue
					end
					if not deepEqual(out[1], value) then
						problem(`MISMATCH got {show(out[1])}: {tag}`)
						continue
					end
					local okx, why = pcall(codec.Explain, value)
					if not okx or why ~= nil then
						problem(`EXPLAIN on a value that encodes: {tostring(why)}: {tag}`)
					end
					local oks, sst, sc = pcall(H.Decode, codec, bytes, refs, { Skip = true })
					if not oks or sst ~= 0 or sc ~= n then
						problem(`SKIP WALK {tostring(sst)} c={tostring(sc)}/{n}: {tag}`)
					end
					local size = codec.Size
					if size.MaxSize ~= nil and n > size.MaxSize then
						problem(`OVER MaxSize {n} > {size.MaxSize}: {tag}`)
					end
					if n < size.MinSize then
						problem(`UNDER MinSize {n} < {size.MinSize}: {tag}`)
					end
					-- The reader must debit exactly the heap the writer charges.
					if r.HeapUsed ~= stream.Heap then
						problem(`HEAP decoder {r.HeapUsed} ~= encoder {stream.Heap}: {tag}`)
					end
					if r.HeapUsed > size.MaxRetained then
						problem(`HEAP {r.HeapUsed} > MaxRetained {size.MaxRetained}: {tag}`)
					end
					stats.maxed = (stats.maxed or 0) + (if size.MaxSize == n then 1 else 0)
					-- A strict prefix leaves the body incomplete and must be refused.
					local step = if n > 48 then math.max(1, n // 24) else 1
					for len = 0, n - 1, step do
						local b = buffer.create(len)
						buffer.copy(b, 0, bytes, 0, len)
						local okp, pst = pcall(H.Decode, codec, b, refs)
						stats.prefixes += 1
						if not okp then
							problem(`PREFIX THREW at {len}/{n} {tostring(pst)}: {tag}`)
							break
						elseif pst == 0 then
							problem(`PREFIX ACCEPTED at {len}/{n}: {tag}`)
							break
						end
					end
					-- Changing bytes must never make the decoder throw. A fully
					-- accepted body must encode again, byte for byte
					-- when its order is fixed.
					for _ = 1, 6 do
						local b = buffer.create(n)
						buffer.copy(b, 0, bytes, 0, n)
						if n == 0 then
							break
						end
						for _ = 1, rng:NextInteger(1, 3) do
							buffer.writeu8(b, rng:NextInteger(0, n - 1), rng:NextInteger(0, 255))
						end
						stats.mutations += 1
						local okm, mst, mc, mout = pcall(H.Decode, codec, b, refs)
						if not okm then
							problem(`MUTATION THREW {tostring(mst)}: hex {H.Hex(b)} :: {tag}`)
							break
						end
						local okk, kst, kc = pcall(H.Decode, codec, b, refs, { Skip = true })
						if not okk then
							problem(`SKIP WALK THREW {tostring(kst)}: hex {H.Hex(b)} :: {tag}`)
							break
						elseif kc ~= mc and (kst == 0 or mst == 0) then
							-- Skipping can miss a duplicate key. If either read
							-- succeeds, both must end at the same byte.
							problem(`SKIP WALK ended at {kc}, the read at {mc}: hex {H.Hex(b)} :: {tag}`)
							break
						end
						if mst == 0 then
							if mc > n then
								problem(`MUTATION READ PAST {mc}/{n}: {tag}`)
								break
							end
							if mc == n then
								stats.accepted += 1
								local b2, _, st2 = H.Encode(codec, mout[1])
								if st2 ~= nil then
									problem(
										`ACCEPTED BUT NOT ENCODABLE ({tostring(st2)}; {tostring(codec.Explain(mout[1]))}): got {show(
											mout[1]
										)} hex {H.Hex(b)} :: {tag}`
									)
									break
								-- Roblox writes an f32 below 2^-126 as zero, so only
								-- Lune can compare the bytes.
								elseif TestHost.IsLune and not g.Unordered and not bytesEqual(b2, b) then
									problem(
										`NON-CANONICAL accepted {H.Hex(b)} re-encodes {H.Hex(b2)}: got {show(mout[1])} :: {tag}`
									)
									break
								end
							end
						end
					end
				end
			end
			expect(stats.schemas > 0 and stats.values > 0 and stats.mutations > 0).toBe(true)
			for i, text in problems do
				print(`FUZZ PROBLEM {i}: {text}`)
			end
			expect(#problems).toBe(0)
		end)
	end
end)
