--!nonstrict
-- FlatStruct writes U32, Angle and Vector3 inline. Every slot must match putPlain on
-- bytes, cursor, buffer growth and heap charge, even for the partial prefix of a
-- refused record.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = H.T
local Writer = H.Writer
local Ops = require(H.Signet.Codec.Ops)
local Flat = require(H.Signet.Codec.Flat)
local FAIL = H.Status.EncodeFail

local function reference(P, s, b, at, v, checked)
	if at + P.Block > s.Cap then
		b = Writer.Grow(s, at + P.Block, at, b)
	end
	local mask = 0
	for i = 1, P.NFlags do
		local x = v[P.FlagKeys[i]]
		if x ~= true and x ~= false then
			return b, at, FAIL
		end
		if x then
			mask += P.FlagMask[i]
		end
	end
	buffer.writeu8(b, at, mask)
	at += 1
	for i = 1, P.N do
		local field = v[P.Keys[i]]
		if checked and type(field) ~= (if P.Ops[i] == Ops.VEC3 then "vector" else "number") then
			return b, at, FAIL
		end
		local n = Flat.PutPlain(P.Ops[i], P.Subs[i], P.Subs[i].Size, b, at, field)
		if n < 0 then
			return b, at, FAIL
		end
		at = n
	end
	s.Heap += P.Retained
	return b, at, nil
end

local function seeded(cap)
	local s = Writer.NewStream(cap)
	s.Heap = 41
	buffer.fill(s.Buf, 0, 213, s.Cap)
	return s
end

it("writes each inline slot as putPlain does, down to a refused record's prefix, growth and charges", function()
	local tiny, large, sub = 2 ^ -149, (2 - 2 ^ -23) * 2 ^ 127, 2 ^ -1074
	local angles = { 0, -0.0, sub, -sub, math.huge, -math.huge, 0 / 0, 1.7976931348623157e308, -1.7976931348623157e308 }
	for _, k in { 0, 1, 31, 32767, 32768, 65534, 65535, 65536, 65537, -1, -32768, -65537 } do
		local halfway = (k + 0.5) * (math.pi / 32768)
		for _, x in { halfway * (1 - 2 ^ -52), halfway, halfway * (1 + 2 ^ -52) } do
			table.insert(angles, x)
		end
	end
	local values = {
		[Ops.U32] = {
			-sub,
			sub,
			0,
			-0.0,
			2147483648,
			4294967295,
			4294967295 - 2 ^ -21,
			4294967296,
			math.huge,
			0 / 0,
			false,
		},
		[Ops.ANGLE] = angles,
		[Ops.VEC3] = {
			vector.create(large, -0.0, tiny),
			vector.create(-tiny, -large, 0),
			vector.create(0, 0, 0 / 0),
			vector.create(math.huge, 0, 0),
			vector.create(0, -math.huge, 0),
			{ X = 1, Y = 2, Z = 3 },
		},
	}
	local types = { t.Angle, t.Vector3(), t.U32, t.U32 }
	local count, differ = 0, {}
	for offset = 0, 3 do
		local shape = { f = t.Bool, g = t.Bool, h = t.Bool, i = t.Bool }
		for i, k in { "a", "b", "c", "d" } do
			shape[k] = types[(offset + i - 1) % 4 + 1]
		end
		local P = H.Codec(shape).Private.Plan
		for _, checked in { true, false } do
			local encode = Writer.FlatStruct(P, checked)
			expect(encode).never.toBeNil()
			for slot = 1, 4 do
				for _, item in values[P.Ops[slot]] do
					local row = { f = true, g = false, h = true, i = true }
					for j = 1, 4 do
						row[P.Keys[j]] = if j == slot
							then item
							elseif P.Ops[j] == Ops.VEC3 then vector.create(1, 2, -3)
							else 7
					end
					for _, cap in { 9, 9 + P.Block, 80 } do
						local s, ref = seeded(cap), seeded(cap)
						local ok, b, n, st = pcall(encode, s, s.Buf, 9, row)
						local refOk, wanted, endAt, status = pcall(reference, P, ref, ref.Buf, 9, row, checked)
						local same = ok == refOk
						if not ok and not refOk then
							same = b == wanted -- the same error
							b, wanted = s.Buf, ref.Buf
						end
						if
							not same
							or n ~= endAt
							or st ~= status
							or s.Heap ~= ref.Heap
							or s.Cap ~= ref.Cap
							or s.Buf ~= b
							or buffer.tostring(b) ~= buffer.tostring(wanted)
						then
							table.insert(
								differ,
								`offset {offset} checked {checked} slot {slot} cap {cap}: {tostring(item)}`
							)
						end
						count += 1
					end
				end
			end
		end
	end
	expect(differ).toEqual({})
	expect(count).toBe(1752)
end)

it("runs a stand-in's metamethods inside putPlain unchecked; checked refuses it before any metamethod", function()
	local P = H.Codec({ a = t.U32, b = t.Angle, c = t.Vector3() }).Private.Plan
	local called, reads, trace = 0, {}, ""
	local angle = setmetatable({}, {
		__mod = function()
			called += 1
			trace = debug.traceback()
			error("angle refusal", 0)
		end,
	})
	local src = { a = 4294967295, b = angle, c = vector.zero }
	local row = setmetatable({}, {
		__index = function(_, k)
			table.insert(reads, k)
			return src[k]
		end,
	})
	for _, checked in { false, true } do
		local s = Writer.NewStream(80)
		buffer.fill(s.Buf, 0, 199, s.Cap)
		s.Heap = 73
		local ok, why, _, status = pcall(Writer.FlatStruct(P, checked), s, s.Buf, 2, row)
		if checked then
			expect({ ok, status }).toEqual({ true, FAIL })
		else
			expect({ ok, why }).toEqual({ false, "angle refusal" })
		end
		expect({ s.Heap, buffer.readu32(s.Buf, 2), buffer.readu8(s.Buf, 6) }).toEqual({ 73, 4294967295, 199 })
	end
	expect(reads).toEqual({ "a", "b", "a", "b" })
	expect(called).toBe(1)
	expect(trace).toContain("putPlain")
end)
