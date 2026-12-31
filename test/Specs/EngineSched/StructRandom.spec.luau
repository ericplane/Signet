--!nonstrict
-- Compare fast and general paths on random structs with valid and damaged fields. Check
-- Compile.Checked against protected Append, struct decoding against the scope reader,
-- F24 vectors against three components and small-float tables against their formula.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)
local H = require(script.Parent.Parent.Codec.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Stream = Fakes.Sched.Stream
local Quant = require(H.Signet.Codec.Quant)
local T, Reader, Writer = H.T, H.Reader, H.Writer
local V = vector.create

Fakes.Hooks(JestGlobals)

local function names(n: number): { string }
	local list = {}
	for i = 1, n do
		list[i] = "m" .. i
	end
	return list
end

local function whole(min: number, max: number)
	return function(r: Random)
		return r:NextInteger(min, max)
	end
end
local function real(min: number, max: number)
	return function(r: Random)
		return H.F32(r:NextNumber(min, max))
	end
end
local function vec(make: (r: Random) -> number)
	return function(r: Random)
		return V(make(r), make(r), make(r))
	end
end
local function text(max: number)
	return function(r: Random)
		return string.rep("x", if r:NextInteger(1, 4) == 1 then max else r:NextInteger(0, max))
	end
end
local function member(n: number)
	return function(r: Random)
		return "m" .. r:NextInteger(1, n)
	end
end

local NUMBERS = {
	{ T.U8, whole(0, 255) },
	{ T.U16, whole(0, 65535) },
	{ T.U24, whole(0, 16777215) },
	{ T.U32, whole(0, 4294967295) },
	{ T.I8, whole(-128, 127) },
	{ T.I16, whole(-32768, 32767) },
	{ T.I24, whole(-8388608, 8388607) },
	{ T.I32, whole(-2147483648, 2147483647) },
	{ T.Int(-5, 300), whole(-5, 300) },
	{ T.Int(0, 2 ^ 40), whole(0, 2 ^ 40) },
	{ T.F16, real(-65504, 65504) },
	{ T.F24, real(-1e6, 1e6) },
	{ T.F32, real(-1e6, 1e6) },
	{ T.F64, real(-1e6, 1e6) },
	{ T.Raw.F32, real(-1, 1) },
	{ T.Raw.F64, real(-1, 1) },
	{ T.Angle, real(-9, 9) },
	{ T.Timestamp, real(0, 60000) },
	{ T.Float(-1, 1), real(-1, 1) },
	{ T.Float(-1, 1, 1 / 1024), real(-1, 1) },
	{ T.Float(0, 1, 0.3), real(0, 1) },
	{ T.Float(0, 100000, 0.01), real(0, 100000) },
	{ T.Clamp(T.F16), real(-1e6, 1e6) },
	{ T.Clamp(T.F24), real(-1e12, 1e12) },
	{ T.Clamp(T.Float(0, 10, 0.25)), real(-5, 15) },
	{ T.VarInt, whole(-1e6, 1e6) },
	{ T.VarUInt, whole(0, 1e6) },
}
local OTHERS = {
	{ T.String(9), text(9) },
	{ T.String(40), text(40) },
	{ T.String(200), text(200) },
	{
		T.Buffer(20),
		function(r: Random)
			return buffer.create(r:NextInteger(0, 20))
		end,
	},
	{ T.Enum(table.unpack(names(5))), member(5) },
	{ T.Enum(table.unpack(names(200))), member(200) },
	{ T.Enum(table.unpack(names(300))), member(300) },
	{
		T.Literal("only"),
		function()
			return "only"
		end,
	},
	{
		T.Bool,
		function(r: Random)
			return r:NextInteger(0, 1) == 1
		end,
	},
}
local VECTORS = {
	{ T.Vector3(), vec(real(-1e6, 1e6)) },
	{ T.Vector3(T.F24), vec(real(-2000, 2000)) },
	{ T.Vector3(T.F16), vec(real(-2000, 2000)) },
	{ T.Vector3(T.Angle), vec(real(-9, 9)) },
	{ T.Vector3(T.Clamp(T.F24)), vec(real(-1e12, 1e12)) },
	{ T.Vector3(T.Float(-1, 1, 1 / 1024)), vec(real(-1, 1)) },
}

type Field = { any }
local function field(r: Random): Field
	local x = r:NextInteger(1, 10)
	local list = if x <= 4 then NUMBERS elseif x <= 7 then OTHERS else VECTORS
	local pick = list[r:NextInteger(1, #list)]
	if list == VECTORS or r:NextInteger(1, 4) > 1 then
		return pick
	end
	return {
		T.Optional(pick[1]),
		function(rng: Random)
			return if rng:NextInteger(1, 3) == 1 then nil else pick[2](rng)
		end,
	}
end

local function struct(r: Random): ({ [string]: any }, { [string]: Field })
	local schema, fields = {}, {}
	for i = 1, r:NextInteger(1, 9) do
		local key = string.char(96 + r:NextInteger(1, 26)) .. i
		fields[key] = field(r)
		schema[key] = fields[key][1]
	end
	return schema, fields
end

local NAN = 0 / 0
local ODD: { any } = {
	NAN,
	math.huge,
	-math.huge,
	0,
	-0,
	-1,
	0.5,
	256,
	65535.5,
	2 ^ 31,
	4294950912,
	2 ^ 32,
	2 ^ 60,
	3.5e38,
	"5",
	"m1",
	string.rep("x", 201),
	true,
	{},
	buffer.create(21),
	V(1, 2, NAN),
	V(-math.huge, 0, 0),
	V(0, 1e30, 0),
	{ X = 1, Y = 2, Z = 3 },
	setmetatable({}, {
		__index = function(_, key)
			return if key == "X" then 1 elseif key == "Y" then 2 else 3
		end,
		__idiv = function()
			error("no division")
		end,
	}),
}
local function build(r: Random, fields: { [string]: Field }): (any, boolean)
	local value, good = {}, r:NextInteger(1, 2) == 1
	for key, f in fields do
		value[key] = f[2](r)
	end
	if not good then
		value[next(fields) :: any] = ODD[r:NextInteger(1, #ODD)]
		for key in fields do
			if r:NextInteger(1, 6) == 1 then
				value[key] = if r:NextInteger(1, 5) == 1 then nil else ODD[r:NextInteger(1, #ODD)]
			end
		end
	end
	return value, good
end

local function protected(codec: any): any
	-- Resolve the encoder before cloning the codec.
	local encode = codec.Encode
	local copy = table.clone(codec)
	copy.Encode, copy._EncodeMode = encode, nil
	return copy
end

local function state(s: any): string
	return `{s.N} {s.Count} {s.Heap} {s.RefN} {s.GenericLeft} {s.Ends[s.Count]} {s.Gen[s.Count]} {Fakes.Hex(
		s.Buf,
		0,
		s.N
	)}`
end

describe("random structs", function()
	for _, direction in { "S2C", "C2S" } do
		it(`{direction}: a checked encoder leaves what the protected one leaves, and its own room is enough`, function()
			local taken, refused, small, problems = 0, 0, 0, {}
			for seed = 1, 250 do
				local r = Random.new(seed)
				local schema, fields = struct(r)
				local codec = H.Codec(schema, direction)
				expect(codec._EncodeMode).toBe("Struct")
				local twin, checked = protected(codec), H.Compile.Checked(codec)
				for round = 1, 12 do
					local value, good = build(r, fields)
					local cap, wire = ({ 16, 67, 256, 2048 })[r:NextInteger(1, 4)], ({ 5, 300 })[r:NextInteger(1, 2)]
					local a, b = Stream.New(cap), Stream.New(cap)
					for _ = 1, 2 do
						local x = Stream.AppendStruct(a, codec, wire, 2, "m", 9, value)
						local y = Stream.Append(b, twin, wire, 2, "m", 9, value)
						if x ~= y or state(a) ~= state(b) then
							table.insert(problems, `seed {seed}.{round}: {x} {state(a)} / {y} {state(b)}`)
						end
					end
					-- Below 64 bytes, give the encoder only the maximum body size after
					-- the header, as in Datagram's scratch stream. Larger schemas get
					-- 27 extra bytes to allow for lengths such as text of 128 bytes or
					-- more. Neither case should grow the buffer.
					local s = Stream.New(3 + codec.Size.MaxSize + (if codec.Size.MaxSize < 64 then 0 else 27))
					local buf = s.Buf
					local _, c, st = checked(s, buf, 3, value)
					if good and st ~= nil or s.Buf ~= buf then
						table.insert(problems, `seed {seed}.{round}: status {st}, grown {s.Buf ~= buf}`)
					elseif st ~= nil then
						refused += 1
						if s.Heap ~= 0 then
							table.insert(problems, `seed {seed}.{round}: a refusal charged {s.Heap}`)
						end
					else
						taken += 1
						small += if codec.Size.MaxSize < 64 then 1 else 0
						local w = Writer.NewStream(4096)
						local _, c2, st2 = twin.Encode(w, w.Buf, 3, value)
						local same = Fakes.Hex(buf, 3, c - 3) == Fakes.Hex(w.Buf, 3, c2 - 3)
						if st2 ~= nil or c ~= c2 or s.Heap ~= w.Heap or not same then
							table.insert(problems, `seed {seed}.{round}: taken, but not as Encode writes it`)
						end
						-- Try an exact fit, one byte short and a single byte.
						for _, room in { c - 3, c - 4, 1 } do
							local tight = Writer.NewStream(math.max(room, 1))
							local ok, b3, c3 = pcall(codec.Encode, tight, tight.Buf, 0, value)
							if not ok or c3 ~= c - 3 or Fakes.Hex(b3, 0, c3) ~= Fakes.Hex(buf, 3, c - 3) then
								table.insert(problems, `seed {seed}.{round}: in {room} bytes: {if ok then c3 else b3}`)
							end
						end
					end
				end
			end
			expect(problems).toEqual({})
			expect({ taken > 1200, refused > 400, small > 200 }).toEqual({ true, true, true })
		end)

		it(`{direction}: a struct's decoder answers as the scope reader does, whole, damaged and cut`, function()
			local read, failed, problems = 0, 0, {}
			for seed = 1, 250 do
				local r = Random.new(1000 + seed)
				local schema, fields = struct(r)
				local codec = H.Codec(schema, direction)
				local P = codec.Private.Plan
				local alones = {}
				for key, f in fields do
					alones[key] = H.Codec(f[1], direction)
				end
				for round = 1, 6 do
					local bytes, value
					repeat
						value = build(r, fields)
						bytes = H.Encode(codec, value)
					until bytes
					-- Decode fields separately to bypass the scope loop and compare
					-- with the full struct.
					local _, _, full = H.Decode(codec, bytes, nil, { ServerTime = 1000 })
					for key, one in alones do
						local _, _, alone =
							H.Decode(one, (H.Encode(one, value[key])) :: buffer, nil, { ServerTime = 1000 })
						if not H.DeepEqual(full[1][key], alone[1]) then
							table.insert(problems, `seed {seed}.{round}: {key} is {full[1][key]}, alone {alone[1]}`)
						end
					end
					local size = buffer.len(bytes)
					for try = 1, 5 do
						if try > 1 and size > 0 then
							local b = ({ 0, 1, 127, 128, 254, 255 })[r:NextInteger(1, 6)]
							buffer.writeu8(bytes, r:NextInteger(0, size - 1), b)
						end
						local limit = if try % 2 == 0 then r:NextInteger(0, size) else size
						local seen = {}
						for i = 1, 2 do
							local reader = Reader.New()
							Reader.Reset(reader, bytes, 0, limit, {}, 0, direction)
							reader.ServerTime = 1000
							reader.Skip = try == 5
							local out = {}
							local st, c
							if i == 1 then
								st, c = codec.Decode(reader, 0, out, 1)
							else
								local v
								st, c, v = Reader.ReadField(P, reader, 0, 0, 0)
								if st == 0 then
									st = reader.FailStatus
									out[1] = if st == 0 and not reader.Skip then v else nil
								end
							end
							seen[i] = { st, c, out, `{reader.HeapUsed} {reader.FailStatus} {reader.FailPath}` }
						end
						local a, b = seen[1], seen[2]
						read += if a[1] == 0 then 1 else 0
						failed += if a[1] == 0 then 0 else 1
						if a[1] ~= b[1] or a[2] ~= b[2] or a[4] ~= b[4] or not H.DeepEqual(a[3], b[3]) then
							table.insert(
								problems,
								`seed {seed}.{round}.{try}: {a[1]} {a[2]} {a[4]} / {b[1]} {b[2]} {b[4]}`
							)
						end
					end
				end
			end
			expect(problems).toEqual({})
			expect({ read > 2000, failed > 1500 }).toEqual({ true, true })
		end)
	end

	it("writes and reads an F24 vector as its three numbers", function()
		local r = Random.new(3)
		local edges =
			{ 0, -0, 2 ^ -30, 2 ^ -31, 2 ^ -47, 2 ^ -149, 2 ^ 31, 4294950912, 4294967040, 2 ^ 32, math.huge, NAN }
		local function number(): number
			local x = r:NextInteger(1, 6)
			if x == 1 then
				local e = edges[r:NextInteger(1, #edges)]
				return if r:NextInteger(1, 2) == 1 then -e else e
			elseif x == 2 then
				local u = buffer.create(4) -- arbitrary f32 bit pattern
				buffer.writeu32(u, 0, r:NextInteger(0, 4294967295))
				return buffer.readf32(u, 0)
			-- Try a rounding tie and its neighbours.
			elseif x == 3 then
				local u = buffer.create(4)
				local half = r:NextInteger(0x30800000 // 64, 0x4F700000 // 64) * 64 + 32 + r:NextInteger(-1, 1)
				buffer.writeu32(u, 0, half + (if r:NextInteger(1, 2) == 1 then 0x80000000 else 0))
				return buffer.readf32(u, 0)
			end
			return H.F32((r:NextNumber() - 0.5) * 10 ^ r:NextInteger(-12, 11))
		end
		local problems, taken = {}, 0
		for _, comp in { T.F24, T.Clamp(T.F24) } do
			local one, three = H.Codec({ v = T.Vector3(comp) }), H.Codec({ x = comp, y = comp, z = comp })
			for i = 1, 4000 do
				local x, y, z = number(), number(), number()
				local a, b = H.Encode(one, { v = V(x, y, z) }), H.Encode(three, { x = x, y = y, z = z })
				if (a and H.Hex(a)) ~= (b and H.Hex(b)) then
					table.insert(problems, `{i}: {x}, {y}, {z}`)
				end
				taken += if a then 1 else 0
				local noise = buffer.create(9)
				for k = 0, 8 do
					local e = r:NextInteger(1, 3)
					buffer.writeu8(noise, k, if e == 1 then 126 elseif e == 2 then 254 else r:NextInteger(0, 255))
				end
				local bytes = a or noise
				local st, c, out, ra = H.Decode(one, bytes)
				local st2, c2, out2, rb = H.Decode(three, bytes)
				local v, w = out[1] and out[1].v, out2[1]
				if st ~= st2 or c ~= c2 or ra.FailStatus ~= rb.FailStatus then
					table.insert(problems, `{i}: read {st} {c} / {st2} {c2}`)
				elseif w then
					for _, pair in { { v.X, w.x }, { v.Y, w.y }, { v.Z, w.z } } do
						if pair[1] ~= pair[2] or 1 / pair[1] ~= 1 / pair[2] then
							table.insert(problems, `{i}: read {pair[1]} for {pair[2]}`)
						end
					end
				end
			end
		end
		expect(problems).toEqual({})
		expect(taken).toBeGreaterThan(3000)
	end)

	it("reads every half and the edges and a sample of every f24 exponent by their formula", function()
		local wrong = {}
		local function check(value: (number) -> number?, h: number, sign: number, e: number, m: number, bits: number)
			local top = if bits == 10 then 31 else 63
			local bias = top // 2
			local want: number? = nil
			if e == 0 then
				want = sign * (m * 2 ^ (1 - bias - bits))
			elseif e < top then
				want = sign * ((2 ^ bits + m) * 2 ^ (e - bias - bits))
			end
			local got = value(h)
			if got ~= want or (got == 0 and 1 / got ~= 1 / (want :: number)) then
				table.insert(wrong, `{bits} {h}: {got} for {want}`)
			end
		end
		for h = 0, 65535 do
			check(Quant.F16Value, h, if h >= 32768 then -1 else 1, h // 1024 % 32, h % 1024, 10)
		end
		local r = Random.new(5)
		for top = 0, 127 do
			for _, sign in { 1, -1 } do
				for i = 1, 40 do
					local m = ({ 0, 1, 65535, 65536, 65537, 131071 })[i] or r:NextInteger(0, 131071)
					local e = top // 2
					check(Quant.F24Value, (if sign < 0 then 0x800000 else 0) + e * 131072 + m, sign, e, m, 17)
				end
			end
		end
		expect(wrong).toEqual({})
	end)
end)
