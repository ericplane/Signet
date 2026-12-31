--!nonstrict
-- Codec/Rows writes structs field by field. Each row must match the struct encoder's
-- bytes and stop at the first value that encoder refuses.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local Rows = require(H.Signet.Codec.Rows)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = H.T

local x = 77
local function rnd(n: number): number
	x = (x * 1103515245 + 12345) % 2147483648
	return x // 65536 % n + 1
end
local function pick(list: { any }): any
	return list[rnd(#list)]
end
local ODD = {
	0,
	-0.0,
	1,
	-1,
	0.5,
	255,
	256,
	65535,
	65536,
	2 ^ 32 - 1,
	2 ^ 32,
	2 ^ 53,
	1e39,
	-1e39,
	math.huge,
	-math.huge,
	0 / 0,
}
local BAD = { "5", true, {}, Vector3.one, buffer.create(1) }
local function whole(from: number, to: number): () -> any
	return function()
		return pick({ from, to, from + rnd(200) - 1, to - rnd(100) + 1, pick(ODD) })
	end
end
local function real(): any
	return pick({ rnd(1000) / 7, -rnd(1000) / 3, rnd(60000), pick(ODD) })
end
local function spot(): any
	return if rnd(12) == 1
		then Vector3.new(real(), real(), real())
		else Vector3.new(rnd(999) / 7, -rnd(999), rnd(99) / 64)
end
local wide = {}
for i = 1, 300 do
	wide[i] = `Item{i}`
end
local KINDS: { { any } } = {
	{ t.U8, whole(0, 255) },
	{ t.U16, whole(0, 65535) },
	{ t.U24, whole(0, 2 ^ 24 - 1) },
	{ t.U32, whole(0, 2 ^ 32 - 1) },
	{ t.I8, whole(-128, 127) },
	{ t.I16, whole(-32768, 32767) },
	{ t.I24, whole(-2 ^ 23, 2 ^ 23 - 1) },
	{ t.I32, whole(-2 ^ 31, 2 ^ 31 - 1) },
	{ t.F16, real },
	{ t.F24, real },
	{ t.F32, real },
	{ t.F64, real },
	{ t.Angle, real },
	{ t.Float(-100, 100, 0.5), real },
	{ t.Int(-5, 700), whole(-5, 700) },
	{ t.Vector3(), spot },
	{ t.Vector3(t.F24), spot },
	{ t.Vector3(t.Angle), spot },
	{
		t.Bool,
		function()
			return rnd(2) == 1
		end,
	},
	{
		t.Enum("Idle", "Run", "Jump"),
		function()
			return pick({ "Idle", "Run", "Jump" })
		end,
	},
	{
		t.Enum(table.unpack(wide)),
		function()
			return pick(wide)
		end,
	},
	{
		t.Literal(5),
		function()
			return 5
		end,
	},
}

it("writes the bytes of the struct's own encoder, up to the first value that one refuses", function()
	local full, cut, plans = 0, 0, 0
	for _ = 1, 700 do
		local schema, make, names = {}, {}, {}
		for i = 1, rnd(9) do
			local kind = pick(KINDS)
			local name = string.char(96 + rnd(26)) .. i
			schema[name], make[name], names[i] = kind[1], kind[2], name
		end
		local codec = H.Codec(t.Struct(schema))
		local rows = Rows.Of(codec, names[1])
		if codec.Size.Fixed == 0 then
			expect(rows).toBe(false)
			continue
		end
		plans += 1
		expect(rows.Size).toBe(codec.Size.Fixed)
		local n, values = rnd(12), {}
		local expected, good, open = {}, 0, true
		for i = 1, n do
			local v = {}
			for name, of in make do
				v[name] = if rnd(150) == 1 then pick(BAD) else of()
			end
			if rnd(80) == 1 then
				v[names[1]] = nil
			end
			values[i] = v
			if open then
				local bytes = H.Encode(codec, v)
				if bytes == nil then
					open = false
				else
					good = i
					expected[i] = buffer.tostring(bytes)
				end
			end
		end
		local b = buffer.create(3 + n * rows.Size + 2)
		buffer.fill(b, 0, 171)
		expect(rows.Plain(values, n)).toBe(n)
		expect(rows.Write(rows, b, 3, values, 1, n)).toBe(good)
		expect(buffer.readstring(b, 3, good * rows.Size)).toEqualBytes(table.concat(expected))
		expect({ buffer.readstring(b, 0, 3), buffer.readstring(b, 3 + n * rows.Size, 2) }).toEqual({
			"\171\171\171",
			"\171\171",
		})
		if good == n then
			full += 1
			-- Omitting the key column must leave its bytes untouched.
			if rows.Same then
				rows.Write(rows, b, 3, values, 1, n, true)
				expect(buffer.readstring(b, 3, n * rows.Size)).toEqualBytes(table.concat(expected))
			end
			-- Write the second half first so the first half cannot set up its offsets.
			local half = n // 2
			buffer.fill(b, 3, 171)
			expect(rows.Write(rows, b, 3 + half * rows.Size, values, half + 1, n)).toBe(n)
			expect(buffer.readu8(b, 2 + half * rows.Size)).toBe(171)
			expect(rows.Write(rows, b, 3, values, 1, half)).toBe(half)
			expect(buffer.readstring(b, 3, n * rows.Size)).toEqualBytes(table.concat(expected))
		else
			cut += 1
		end
	end
	expect({ full > 100, cut > 100, plans > 600 }).toEqual({ true, true, true })
end)

it("leaves out just the key's column, and stops at a value that is no plain table", function()
	local rows = Rows.Of(H.Codec(t.Struct({ a = t.U8, id = t.U16, z = t.U8 })), "id")
	local b = buffer.create(8)
	buffer.fill(b, 0, 9)
	local values: { any } =
		{ { a = 1, id = 2, z = 3 }, { a = 4, id = 5, z = 6 }, setmetatable({ a = 1, id = 1, z = 1 }, {}), 7 }
	expect(rows.Write(rows, b, 0, values, 1, 2, true)).toBe(2)
	expect(buffer.tostring(b)).toEqualBytes("\1\9\9\3\4\9\9\6")
	expect({ rows.Plain(values, 2), rows.Plain(values, 4), rows.Plain({ values[1], 7 }, 2) }).toEqual({ 2, 2, 1 })
end)

it("has rows for structs of a fixed size only", function()
	local function has(schema: any): boolean
		return Rows.Of(H.Codec(t.Struct(schema)), nil) ~= false
	end
	expect({
		has({ a = t.U8 }),
		has({ a = t.U8, b = t.String(5) }),
		has({ a = t.Optional(t.U8) }),
		has({ a = t.AnyInstance }),
		has({ a = t.VarUInt }),
		has({ a = t.Array(t.U8, 4) }),
	}).toEqual({ true, false, false, false, false, false })
	-- A row can need more than one byte for its length. Several such rows must still
	-- fit a datagram.
	local big = {}
	for i = 1, 33 do
		big[`f{i}`] = t.F64
	end
	expect(has(big)).toBe(false)
end)
