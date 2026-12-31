--!nonstrict
-- Compact strings use six bits per character when possible. Each text has only one
-- valid encoding.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local Net = require(H.Signet)
local Canon = require(H.Signet.Schema.Canon)
local Ops = require(H.Signet.Codec.Ops)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t, S = H.T, H.Status

local SYMBOLS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _"
local compact = t.String(256, { Compact = true })

local function textOf(n: number, from: number): string
	local parts = table.create(n)
	for i = 1, n do
		local at = (from + i * 7) % 64 + 1
		parts[i] = string.sub(SYMBOLS, at, at)
	end
	return table.concat(parts)
end

-- All reader modes must agree on the status.
local function status(codec: any, b: buffer): number
	local st = H.Decode(codec, b)
	for _, options in { { Interpreted = true }, { Skip = true } } do
		expect((H.Decode(codec, b, nil, options))).toBe(st)
	end
	return st
end

describe("t.String with Compact", function()
	it("keeps the bytes it once wrote (Net.Encode stores them)", function()
		local codec = H.Codec(compact)
		local function bytes(text: string): string
			return H.Hex(H.Encode(codec, text) :: buffer)
		end
		expect(bytes("abcda")).toBe("85 40 20 0c 00")
		expect(bytes("Iron Sword_2")).toBe("8c 62 e4 34 3e 6b 39 d1 f0 db")
		expect(bytes(string.sub(SYMBOLS, 1, 32))).toBe(
			"a0 40 20 0c 44 61 1c 48 a2 2c 4c e3 3c 50 24 4d 54 65 5d 58 a6 6d 5c e7 7d"
		)
		expect(bytes(string.sub(SYMBOLS, 33))).toBe(
			"a0 60 28 8e 64 69 9e 68 aa ae 6c eb be 70 2c cf 74 6d df 78 ae ef 7c ef ff"
		)
		expect(bytes("abc")).toBe("03 61 62 63")
		expect(bytes("en-US")).toBe("05 65 6e 2d 55 53")
		expect(bytes(string.rep("a", 128))).toBe(`81 00{string.rep(" 00", 96)}`)
		expect(bytes(string.rep("-", 130))).toBe(`80 02{string.rep(" 2d", 130)}`)
	end)

	it("carries every length both ways and charges for the text, not for its bytes", function()
		for _, direction in { "S2C", "C2S" } do
			local codec = H.Codec(compact, direction)
			for n = 0, 256 do
				local text = textOf(n, n)
				local odd = if n > 0 then string.sub(text, 2) .. "-" else ""
				for _, v in { text, odd, if n > 0 then "." .. string.sub(text, 2) else "" } do
					local bytes, _, st, stream = H.Encode(codec, v)
					local packs = v == text and n > 3
					local size = (if n < 128 then 1 else 2) + (if packs then math.ceil(n * 6 / 8) else n)
					local rst, c, out, r = H.Decode(codec, bytes :: buffer)
					local skipped, stop, none, idle = H.Decode(codec, bytes :: buffer, nil, { Skip = true })
					if
						st ~= nil
						or buffer.len(bytes :: buffer) ~= size
						or rst ~= 0
						or c ~= size
						or out[1] ~= v
						or r.HeapUsed ~= Ops.ChargeString + n
						or stream.Heap ~= Ops.ChargeString + n
						or skipped ~= 0
						or stop ~= size
						or none[1] ~= nil
						or idle.HeapUsed ~= 0
					then
						error(`{direction} {n} "{v}": {tostring(st)} {rst} {c} of {size}, {tostring(out[1])}`)
					end
				end
			end
		end
	end)

	it(
		"tells the 64 symbols from every other byte, in a group and behind it, when it writes and when it reads",
		function()
			local codec = H.Codec(compact)
			for byte = 0, 255 do
				local char = string.char(byte)
				local packs = string.find(SYMBOLS, char, 1, true) ~= nil
				for _, v in { `{char}aaa`, `aa{char}a`, `aaaa{char}`, `aaaa{char}aa` } do
					local back, bytes = H.RoundTrip(codec, v)
					if back ~= v or (buffer.readu8(bytes, 0) > 128) ~= packs then
						error(`byte {byte} in a text of {#v}`)
					end
				end
			end
		end
	)

	it("needs no more room than the text and its length (Datagram.WriteStructB)", function()
		local codec = H.Codec(compact)
		for n = 0, 256 do
			local room = n + (if n < 128 then 1 else 2)
			for _, v in { textOf(n, 5), string.rep("-", n) } do
				local s = H.Writer.NewStream(math.max(room, 1))
				local buf = s.Buf
				local b, _, st = codec.Encode(s, buf, 0, v)
				if st ~= nil or b ~= buf then
					error(`{n}: {tostring(st)}, grew: {b ~= buf}`)
				end
			end
		end
	end)

	it("writes nothing outside its bytes and leaves no old bit in the last one", function()
		local codec = H.Codec(compact)
		for n = 4, 11 do
			local s = H.Writer.NewStream(64)
			buffer.fill(s.Buf, 0, 255)
			local b, c = codec.Encode(s, s.Buf, 2, textOf(n, 3))
			expect(c).toBe(3 + math.ceil(n * 6 / 8))
			expect(buffer.readu16(b, 0)).toBe(65535)
			expect(buffer.readu8(b, 3 + n)).toBe(255)
			local own = buffer.create(c - 2)
			buffer.copy(own, 0, b, 2, c - 2)
			expect(status(codec, own)).toBe(0)
		end
	end)

	it("checks lengths and what a client may send as a plain text does", function()
		local schema = t.String(6, { Compact = true, Min = 4, NoRichText = true })
		local codec, open = H.Codec(schema, "C2S"), H.Codec(schema)
		for _, v in { "abcd<", "abc\0", "ab\255\255", "\u{202E}a" } do
			expect((H.Encode(codec, v))).toBeNil()
			local back, bytes = H.RoundTrip(open, v)
			expect(back).toBe(v)
			expect(status(codec, bytes :: buffer)).toBe(S.String)
		end
		expect((H.RoundTrip(codec, "a>b?"))).toBe("a>b?")
		for _, v in { "abc", "abcdefg", 5, false, { 1, 2, 3, 4 } } :: { any } do
			for _, each in { codec, open } do
				local bytes, _, st = H.Encode(each, v)
				expect(bytes).toBeNil()
				expect(st).toBe(S.EncodeFail)
			end
		end
		expect(status(codec, H.Bytes("03 61 62 63"))).toBe(S.Range)
		expect(status(codec, H.Bytes("87 00 00 00 00 00 00"))).toBe(S.CountOverMax)
		expect(status(H.Codec(compact), H.Bytes("81 81"))).toBe(S.CountOverMax)
		expect(status(H.Codec(compact), H.Bytes("80 ff"))).toBe(S.CountOverMax)
		local loud = H.Codec(t.String(8, { Compact = true, AllowControl = true }), "C2S")
		expect((H.RoundTrip(loud, "a\7b\0"))).toBe("a\7b\0")
	end)

	it("refuses a second form of a text, set padding, unused heads and every cut", function()
		for _, direction in { "S2C", "C2S" } do
			local codec = H.Codec(compact, direction)
			expect(status(codec, H.Bytes("04 61 62 63 64"))).toBe(S.Padding)
			expect(status(codec, H.Bytes(`80 00{string.rep(" 61", 128)}`))).toBe(S.Padding)
			expect(status(codec, H.Bytes("82"))).toBe(S.Malformed)
			expect(status(codec, H.Bytes("83 00 00"))).toBe(S.Malformed)
			for n = 5, 7 do
				local bytes = H.Encode(codec, string.rep("_", n)) :: buffer
				local last = buffer.len(bytes) - 1
				local used = 8 - 2 * (n % 4)
				expect(buffer.readu8(bytes, last)).toBe(2 ^ used - 1)
				for bit = used, 7 do
					buffer.writeu8(bytes, last, 2 ^ used - 1 + 2 ^ bit)
					expect(status(codec, bytes)).toBe(S.Padding)
				end
			end
			for _, v in { string.rep("_", 129), string.rep("-", 129), "hello", "abc", "こんにちは" } do
				local bytes = H.Encode(codec, v) :: buffer
				for i = 0, buffer.len(bytes) - 1 do
					local cut = buffer.create(i)
					buffer.copy(cut, 0, bytes, 0, i)
					expect(status(codec, cut)).toBe(S.Truncated)
				end
			end
		end
	end)

	it("sits in structs, lists, maps, sets, choices and arguments as any text does", function()
		local row = t.Struct({ name = compact, title = t.Optional(compact), n = t.U8, on = t.Bool })
		local rows = {
			{ name = "Blue", n = 1, on = true },
			{ name = "Green one", title = "x-y", n = 2, on = false },
			{ name = "", title = "Long_title", n = 3, on = true },
		}
		local cases: { { any } } = {
			{ row, rows[2] },
			{ t.Array(row, 4), rows },
			{ t.Array(compact, 4), { "Blue", "a.b.c", "" } },
			{ t.Array(t.Optional(compact), 4), { "Blue", "a.b.c" } },
			{ t.Map(compact, t.Array(row, 4), 2), { Blue = rows, ["a.b.c"] = rows } },
			{ t.Set(compact, 3), { Blue = true, ["a.b.c"] = true } },
			{ t.Either(t.U8, compact), "Blue" },
			{ t.Variant({ Say = compact, Stop = t.None }), { Type = "Say", Value = "Blue" } },
			{ t.Result(compact, compact), { Ok = false, Error = "not_found" } },
			{ t.Refine(compact, function(v)
				return v ~= "no"
			end), "Blue" },
		}
		for _, direction in { "S2C", "C2S" } do
			for i, case in cases do
				local codec = H.Codec(case[1], direction)
				local back, bytes = H.RoundTrip(codec, case[2])
				if not H.DeepEqual(back, case[2]) then
					error(`{direction} case {i}`)
				end
				expect(status(codec, bytes :: buffer)).toBe(0)
			end
			local args = H.Args({ compact, row, t.Optional(compact) }, direction)
			local bytes, refs = H.Encode(args, "Blue", rows[3], nil)
			local st, c, out = H.Decode(args, bytes :: buffer, refs)
			expect(st).toBe(0)
			expect(c).toBe(buffer.len(bytes :: buffer))
			expect(H.DeepEqual(out, { "Blue", rows[3] })).toBe(true)
		end
	end)

	it("is a layout of its own, on the network and in saved bytes", function()
		local plain, off = t.String(256), t.String(256, { Compact = false })
		-- Both codecs write the same body for "hello!". Only
		-- the layout can distinguish them.
		local saved = Net.Encode(compact, "hello!")
		expect(Net.Decode(compact, saved)).toEqual({ Ok = true, Value = "hello!" })
		expect(Net.Decode(plain, saved).Ok).toBe(false)
		expect(Net.Decode(compact, Net.Encode(plain, "hello!")).Ok).toBe(false)
		expect(Net.Decode(t.String(9, { Compact = true }), saved)).toEqual({ Ok = true, Value = "hello!" })
		expect(buffer.tostring(Net.Encode(off, "hello"))).toBe(buffer.tostring(Net.Encode(plain, "hello")))
		expect(Canon.Text(compact)).toBe("string(256,compact)")
		expect((Canon.NodeDigest(compact))).never.toBe((Canon.NodeDigest(plain)))
		expect((Canon.NodeDigest(off))).toBe((Canon.NodeDigest(plain)))
	end)

	it("says what is wrong with its options", function()
		expect(function()
			t.String(257, { Compact = true })
		end).toThrow("Signet: t.String expects a max of at most 256 bytes with Compact, got 257")
		expect(function()
			t.String(16, { Compact = 1 } :: any)
		end).toThrow("Signet: t.String expects a boolean or nil for Compact, got number")
		expect(t.String(nil, { Compact = true }).MaxLength).toBe(256)
	end)
end)
