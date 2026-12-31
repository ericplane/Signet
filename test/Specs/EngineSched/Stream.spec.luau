--!nonstrict
-- Check how Stream commits successful writes, rolls back failures, copies bytes,
-- translates records and reuses scratch buffers.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)
local Codec = require(script.Parent.Parent.Codec.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Stream = Fakes.Sched.Stream
local Const = Fakes.Const

Fakes.Hooks(JestGlobals)

describe("Append", function()
	it("numeric kernels match the protected path at value and buffer boundaries", function()
		local schemas = {
			{ Codec.T.U8 },
			{ Codec.T.U16 },
			{ Codec.T.F32 },
			{ Codec.T.U8, Codec.T.U8 },
			{ Codec.T.U8, Codec.T.U16 },
			{ Codec.T.U8, Codec.T.F32 },
			{ Codec.T.U16, Codec.T.U8 },
			{ Codec.T.U16, Codec.T.U16 },
			{ Codec.T.U16, Codec.T.F32 },
			{ Codec.T.F32, Codec.T.U8 },
			{ Codec.T.F32, Codec.T.U16 },
			{ Codec.T.F32, Codec.T.F32 },
		}
		local values = table.pack(
			0,
			-0,
			1,
			255,
			256,
			65535,
			65536,
			-1,
			1.5,
			0 / 0,
			math.huge,
			-math.huge,
			3.4028234e38,
			3.5e38,
			1e308,
			nil,
			"5",
			false,
			{}
		)
		for _, schema in schemas do
			local codec = if #schema == 1 then Codec.Codec(schema[1]) else Codec.Args(schema)
			-- Resolve the encoder before cloning the codec.
			local encode = codec.Encode
			local protected = table.clone(codec)
			protected.Encode = encode
			protected._EncodeMode = "Plain"
			expect(codec._EncodeMode).toBe("Numeric")
			for position = 1, #schema do
				for i = 1, values.n do
					local args = { 1, 1 }
					args[position] = values[i]
					local a, b = Stream.New(1), Stream.New(1)
					local ast = Stream.Append(a, codec, 300, 2, nil, 0, table.unpack(args, 1, #schema))
					local bst = Stream.Append(b, protected, 300, 2, nil, 0, table.unpack(args, 1, #schema))
					expect(ast).toBe(bst)
					expect({ a.N, a.Heap, a.RefN, a.GenericLeft }).toEqual({ b.N, b.Heap, b.RefN, b.GenericLeft })
					expect(Fakes.Hex(a.Buf, 0, a.N)).toBe(Fakes.Hex(b.Buf, 0, b.N))
				end
			end
		end
	end)

	it("AppendNumeric leaves exactly Append's stream, status and LastBytes, inline or through Append", function()
		local schemas = {
			{ Codec.T.U8 },
			{ Codec.T.U16 },
			{ Codec.T.F32 },
			{ Codec.T.U8, Codec.T.F32 },
			{ Codec.T.U16, Codec.T.U8 },
			{ Codec.T.F32, Codec.T.F32 },
		}
		local values = table.pack(0, 255, 256, 65535, 65536, -1, 1.5, 0 / 0, math.huge, 3.5e38, nil, "5", {})
		local function state(s)
			return {
				s.N,
				s.Count,
				s.Heap,
				s.RefN,
				s.RefCommitted,
				s.GenericLeft,
				s.Hwm,
				s.Ends[s.Count],
				s.RefEnds[s.Count],
				s.Prio[s.Count],
				s.Born[s.Count],
				s.Member[s.Count],
				s.Gen[s.Count],
				Fakes.Hex(s.Buf, 0, s.N),
			}
		end
		local member = { FullName = "M" }
		for _, schema in schemas do
			local codec = if #schema == 1 then Codec.Codec(schema[1]) else Codec.Args(schema)
			expect(codec._EncodeMode).toBe("Numeric")
			for _, wire in { 5, 300 } do
				-- At 64 bytes the widest record fits inline. With 1 byte the stream
				-- must grow through Append.
				for _, cap in { 64, 1 } do
					for position = 1, #schema do
						for i = 1, values.n do
							local args = { 1, 1 }
							args[position] = values[i]
							local a, b = Stream.New(cap), Stream.New(cap)
							for _, s in { a, b } do
								-- Start with a committed record and a leftover generic
								-- charge that the next commit must reset.
								expect(Stream.Append(s, codec, 7, 1, member, 3, 2, 2)).toBeNil()
								s.GenericLeft = 77
							end
							Stream.LastBytes, Stream.LastError = -1, "stale"
							local ast =
								Stream.AppendNumeric(a, codec, wire, 2, member, 4, table.unpack(args, 1, #schema))
							local aBytes, aError = Stream.LastBytes, Stream.LastError
							Stream.LastBytes, Stream.LastError = -1, "stale"
							local bst = Stream.Append(b, codec, wire, 2, member, 4, table.unpack(args, 1, #schema))
							expect(ast).toBe(bst)
							expect({ aBytes, aError }).toEqual({ Stream.LastBytes, Stream.LastError })
							expect(state(a)).toEqual(state(b))
						end
					end
				end
			end
		end
	end)

	it("keeps numeric buffer-growth failures protected", function()
		local codec = Codec.Args({ Codec.T.F32, Codec.T.F32 })
		local encode = codec.Encode
		local grow = Codec.Writer.Grow
		local s = Stream.New(16)
		expect(Stream.Append(s, codec, 1, 2, nil, 0, 1, 2)).toBeNil()
		local before = Fakes.Hex(s.Buf, 0, s.N)
		s.GenericLeft = 123
		codec.Encode = function(w, b, c, ...)
			if c + 8 > w.Cap then
				Codec.Writer.Grow(w, c + 8, c, b)
			end
			return encode(w, b, c, ...)
		end
		-- Simulate an allocation failure without requesting a giant buffer.
		Codec.Writer.Grow = function()
			error("forced numeric growth failure")
		end
		local ok, status = pcall(Stream.Append, s, codec, 1, 2, nil, 0, 3, 4)
		Codec.Writer.Grow = grow
		expect(ok).toBe(true)
		expect(status).toBe(Const.Status.EncodeFail)
		expect(Stream.LastError).toMatch("forced numeric growth failure")
		expect(s.Count).toBe(1)
		expect(s.N).toBe(9)
		expect(s.GenericLeft).toBe(123)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe(before)
		codec.Encode = encode
		expect(Stream.Append(s, codec, 1, 2, nil, 0, 3, 4)).toBeNil()
		expect(s.Count).toBe(2)
	end)

	it("scalar tuple fast paths isolate invalid numeric arguments with yielding metamethods", function()
		for _, case in { { "__idiv", Codec.T.U8 }, { "__lt", Codec.T.F32 }, { "__sub", Codec.T.Raw.F32 } } do
			local method, node = case[1], case[2]
			local codec = Codec.Args({ node, Codec.T.U8 })
			local encode = codec.Encode
			local context
			codec.Encode = function(w, ...)
				context = w
				return encode(w, ...)
			end
			local s = Stream.New()
			expect(Stream.Append(s, codec, 1, 2, nil, 0, 7, 1)).toBeNil()
			expect(context).toBe(s)
			local calls = 0
			local value = setmetatable({}, {
				[method] = function()
					calls += 1
					coroutine.yield()
					return if method == "__lt" then true else 0
				end,
			})
			local co = coroutine.create(function()
				return Stream.Append(s, codec, 1, 2, nil, 0, value, 1)
			end)
			local started, startError = coroutine.resume(co)
			if not started then
				error(startError)
			end
			expect(context == s).toBe(false)
			if coroutine.status(co) == "suspended" then
				expect(calls).toBe(1)
				expect(Stream.Settle()).toBe(1)
				expect(Stream.Append(s, codec, 1, 2, nil, 0, 8, 2)).toBeNil()
				local before = Fakes.Hex(s.Buf, 0, s.N)
				local ok, status = coroutine.resume(co)
				expect(ok).toBe(true)
				expect(status).toBe(Const.Status.EncodeYielded)
				expect(Fakes.Hex(s.Buf, 0, s.N)).toBe(before)
			else
				expect(startError).toBe(Const.Status.EncodeFail)
				expect(s.Count).toBe(1)
			end
			if method == "__sub" then
				expect(calls).toBe(1)
			end
		end
	end)

	it("writes the varint id and the body, then commits the record", function()
		local s = Stream.New()
		local codec = Fakes.Codec("u8")
		expect(Stream.Append(s, codec, 300, Const.Prio.Normal, "ms", 7, 42)).toBeNil()
		expect(s.N).toBe(3)
		expect(Fakes.Hex(s.Buf, 0, 3)).toBe("ac 02 2a")
		expect(s.Count).toBe(1)
		expect(s.Ends[1]).toBe(3)
		expect(s.Prio[1]).toBe(Const.Prio.Normal)
		expect(s.Born[1]).toBe(7)
		expect(s.Member[1]).toBe("ms")
		expect((Stream.Pending(s))).toBe(3)
	end)

	it("commits nothing when the encoder reports a value status", function()
		local s = Stream.New()
		local codec = Fakes.Codec("u8")
		Stream.Append(s, codec, 1, 2, nil, 0, 1)
		expect(Stream.Append(s, codec, 1, 2, nil, 0, 300)).toBe(Const.Status.Range)
		expect(s.N).toBe(2)
		expect(s.Count).toBe(1)
		-- The next record must overwrite the stray bytes.
		Stream.Append(s, codec, 9, 2, nil, 0, 5)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("01 01 09 05")
	end)

	it("treats a throwing encoder as a failure (one pcall)", function()
		local s = Stream.New()
		expect(Stream.Append(s, Fakes.Codec("throws"), 1, 2, nil, 0, {})).toBe(Const.Status.EncodeFail)
		expect(s.Count).toBe(0)
		expect(s.N).toBe(0)
	end)

	it("restores the heap and generic charges when an encode throws midway (Codec #2)", function()
		local s = Stream.New()
		s.Heap = 10
		s.GenericLeft = 500
		local charging = {
			Encode = function(stream, _b, _c)
				stream.Heap += 64
				stream.GenericLeft -= 100
				error("a nil field reached arithmetic")
			end,
		}
		expect(Stream.Append(s, charging, 1, 2, nil, 0, {})).toBe(Const.Status.EncodeFail)
		expect(s.Heap).toBe(10)
		expect(s.GenericLeft).toBe(500)
		expect(Stream.AppendCall(s, charging, 1, 7, nil, 2, nil, 0, {})).toBe(Const.Status.EncodeFail)
		expect(s.Heap).toBe(10)
		expect(s.GenericLeft).toBe(500)
		expect(s.Count).toBe(0)
	end)

	it("discards refs of a failed encode before the next one", function()
		local s = Stream.New()
		local codec = Fakes.Codec("ref")
		local refA, refB = {}, {}
		Stream.Append(s, codec, 1, 2, nil, 0, { Ref = refA, V = 1 })
		-- Simulate an encoder failing after it adds a ref.
		s.RefN += 1
		s.Refs[s.RefN] = "stray"
		Stream.Append(s, codec, 1, 2, nil, 0, { Ref = refB, V = 2 })
		expect(s.RefCommitted).toBe(2)
		expect(s.Refs[1]).toBe(refA)
		expect(s.Refs[2]).toBe(refB)
		expect(s.RefEnds[1]).toBe(1)
		expect(s.RefEnds[2]).toBe(2)
	end)

	it("keeps committed bytes when a failed encode grew the buffer", function()
		local s = Stream.New(8)
		local codec = Fakes.Codec("bytes")
		Stream.Append(s, codec, 1, 2, nil, 0, "abc")
		local before = Fakes.Hex(s.Buf, 0, s.N)
		-- A body of 2 + 100 bytes forces growth. The next value fails its length check.
		Stream.Append(s, codec, 1, 2, nil, 0, string.rep("x", 100))
		expect(Stream.Append(s, codec, 1, 2, nil, 0, string.rep("y", 5000))).toBe(Const.Status.String)
		expect(Fakes.Hex(s.Buf, 0, 6)).toBe(before)
		expect(s.Count).toBe(2)
	end)

	it("releases every uncommitted ref after a failed or throwing encode", function()
		for _, throws in { false, true } do
			local s = Stream.New()
			local committed, abandoned = {}, {}
			Stream.Append(s, Fakes.Codec("ref"), 1, 2, nil, 0, { Ref = committed, V = 1 })
			local codec = {
				Encode = function(w, b, c)
					w.RefN += 1
					w.Refs[w.RefN] = abandoned
					if throws then
						error("failed after a ref")
					end
					return b, c, Const.Status.EncodeFail
				end,
			}
			expect(Stream.Append(s, codec, 2, 2, nil, 0)).toBe(Const.Status.EncodeFail)
			expect(s.RefN).toBe(1)
			expect(s.Refs[1]).toBe(committed)
			expect(s.Refs[2]).toBeNil()
			Stream.Clear(s)
			expect(next(s.Refs)).toBeNil()
		end
	end)

	it("AppendCall writes [id][varint corr][keyLen key] before the body", function()
		local s = Stream.New()
		expect(Stream.AppendCall(s, Fakes.Codec("u8"), 200, 513, "ab", 2, nil, 0, 7)).toBeNil()
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("c8 01 81 04 02 61 62 07")
		Stream.AppendCall(s, Fakes.Codec("u8"), 3, 1, nil, 2, nil, 0, 8)
		expect(Fakes.Hex(s.Buf, s.Ends[1], s.N - s.Ends[1])).toBe("03 01 08")
	end)
end)

describe("byte copies", function()
	it("AppendRaw copies a whole record and its refs verbatim", function()
		local s = Stream.New()
		local src = Fakes.Bytes(function(w)
			w.u8(5)
			w.u8(6)
		end)
		local ref = {}
		Stream.AppendRaw(s, src, 0, 2, { ref }, 1, 1, "m", 3)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("05 06")
		expect(s.Refs[1]).toBe(ref)
		expect(s.RefEnds[1]).toBe(1)
	end)

	it("AppendBody writes the varint id in front of an id-less body", function()
		local s = Stream.New()
		local body = Fakes.Bytes(function(w)
			w.u8(0xAA)
		end)
		Stream.AppendBody(s, 129, body, 0, 1, nil, 0, 1, nil, 0)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("81 01 aa")
	end)

	it("CopyRecord re-ids a record and copies only its refs", function()
		local src = Stream.New()
		local codec = Fakes.Codec("ref")
		local r1, r2 = {}, {}
		Stream.Append(src, codec, 1, 2, "a", 0, { Ref = r1, V = 1 })
		Stream.Append(src, codec, 140, 3, "b", 0, { Ref = r2, V = 2 })
		local dst = Stream.New()
		Stream.CopyRecord(src, 2, dst, 7, 9)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe("07 02")
		expect(dst.Refs[1]).toBe(r2)
		expect(dst.RefCommitted).toBe(1)
		expect(dst.Prio[1]).toBe(3)
		expect(dst.Member[1]).toBe("b")
		expect(dst.Born[1]).toBe(9)
		Stream.CopyRecord(src, 2, dst, nil, 9)
		expect(Fakes.Hex(dst.Buf, 2, dst.N - 2)).toBe("8c 01 02")
	end)
end)

describe("CopyRun (same-id BATCH records of a unicast R frame)", function()
	-- Each entry supplies the bytes of one raw record. Matching entries in refs and
	-- gens give its single ref and generic charge.
	local function source(records: { { number } }, refs: { [number]: any }?, gens: { [number]: number }?): any
		local src = Stream.New()
		for i, rec in records do
			local b = buffer.create(#rec)
			for j, v in rec do
				buffer.writeu8(b, j - 1, v)
			end
			local ref = if refs then refs[i] else nil
			local list = if ref then { ref } else nil
			Stream.AppendRaw(
				src,
				b,
				0,
				#rec,
				list,
				if list then 1 else 0,
				2,
				"m" .. i,
				0,
				if gens then gens[i] else nil
			)
		end
		return src
	end
	local function run()
		return { On = true, N = 0, At = 0, Id = 0, Id2 = 0, Last = 0, CountAt = 0 }
	end
	local function copyAll(src, dst, r, from: number?, to: number?)
		for k = from or 1, to or src.Count do
			Stream.CopyRun(src, k, dst, 5, r)
		end
	end

	it("keeps four records of a 1-byte id plain and folds them when a fifth saves a byte", function()
		local src = source({ { 7, 0xAA }, { 7, 0xBB, 0xBB }, { 7 }, { 7, 0xCC }, { 7, 0xDD }, { 7, 0xEE } })
		local dst, r = Stream.New(), run()
		copyAll(src, dst, r, 1, 4)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe("07 aa 07 bb bb 07 07 cc")
		copyAll(src, dst, r, 5, 6)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe("00 0e 07 06 aa bb bb cc dd ee")
		expect(dst.Count).toBe(6)
		expect({ dst.Ends[1], dst.Ends[2], dst.Ends[3], dst.Ends[4], dst.Ends[5], dst.Ends[6] }).toEqual({
			5,
			7,
			7,
			8,
			9,
			10,
		})
		expect({ dst.Member[1], dst.Member[6], dst.Born[6] }).toEqual({ "m1", "m6", 5 })
	end)

	it("folds 2-byte ids at the third record", function()
		local src = source({ { 0xC8, 0x01, 1 }, { 0xC8, 0x01, 2 }, { 0xC8, 0x01, 3 }, { 0xC8, 0x01, 4 } })
		local dst, r = Stream.New(), run()
		copyAll(src, dst, r, 1, 2)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe("c8 01 01 c8 01 02")
		copyAll(src, dst, r, 3, 4)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe("00 0e c8 01 04 01 02 03 04")
	end)

	it("ends a run at another id, a control record, a different id width and another writer's record", function()
		local recs = {}
		for _ = 1, 5 do
			table.insert(recs, { 7, 1 })
		end
		table.insert(recs, { 0, 6, 1 })
		for _ = 1, 4 do
			table.insert(recs, { 7, 2 })
		end
		-- Encoding 7 as a two-byte varint changes the id bytes.
		table.insert(recs, { 0x87, 0x00, 3 })
		table.insert(recs, { 8, 4 })
		local src = source(recs)
		local dst, r = Stream.New(), run()
		copyAll(src, dst, r)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe(
			"00 0e 07 05 01 01 01 01 01 00 06 01 07 02 07 02 07 02 07 02 87 00 03 08 04"
		)
		-- A value or FRAG chunk from another writer must also end the run.
		local more = source({ { 7, 1 }, { 7, 1 }, { 7, 1 }, { 7, 1 }, { 7, 1 } })
		local out, r2 = Stream.New(), run()
		copyAll(more, out, r2, 1, 2)
		Stream.AppendBody(out, 7, buffer.create(1), 0, 1, nil, 0, 2, nil, 0)
		copyAll(more, out, r2, 3, 5)
		expect(Fakes.Hex(out.Buf, 0, out.N)).toBe("07 01 07 01 07 00 07 01 07 01 07 01")
	end)

	it("closes a BATCH at 255 records; the next one starts a new run", function()
		local recs = {}
		for i = 1, 256 + 4 do
			table.insert(recs, { 7, i % 256 })
		end
		local src = source(recs)
		local dst, r = Stream.New(), run()
		copyAll(src, dst, r)
		expect(Fakes.Hex(dst.Buf, 0, 4)).toBe("00 0e 07 ff")
		expect(Fakes.Hex(dst.Buf, 4 + 255, 9)).toBe("00 0e 07 05 00 01 02 03 04")
		expect(dst.N).toBe(4 + 255 + 4 + 5)
		expect(dst.Count).toBe(260)
	end)

	it("carries refs and generic charge per record", function()
		local a, b = {}, {}
		local src = source(
			{ { 7, 1 }, { 7, 2 }, { 7, 3 }, { 7, 4 }, { 7, 5 } },
			{ [1] = a, [3] = b },
			{ [2] = 40, [5] = 2 }
		)
		local dst, r = Stream.New(), run()
		copyAll(src, dst, r)
		expect(Fakes.Hex(dst.Buf, 0, dst.N)).toBe("00 0e 07 05 01 02 03 04 05")
		expect(dst.Refs[1]).toBe(a)
		expect(dst.Refs[2]).toBe(b)
		expect({ dst.RefEnds[1], dst.RefEnds[2], dst.RefEnds[3], dst.RefEnds[5] }).toEqual({ 1, 1, 2, 2 })
		expect(Stream.Charged(dst)).toBe(42)
		expect(dst.Gen[2]).toBe(40)
	end)
end)

describe("AppendB (FireAll's bRecord, encoded in place)", function()
	-- Write v.N bytes in the pattern i % 251 and use v itself for each of v.Refs
	-- references.
	local blob = {
		Encode = function(s, b, c, v)
			if c + v.N > s.Cap then
				b = Fakes.Modules.Writer.Grow(s, c + v.N, c)
			end
			for i = 0, v.N - 1 do
				buffer.writeu8(b, c + i, i % 251)
			end
			for _ = 1, v.Refs do
				s.RefN += 1
				s.Refs[s.RefN] = v
			end
			return b, c + v.N, nil
		end,
	}
	-- Build the broadcast record that Records.BroadcastWrap would produce from the
	-- canonical body.
	local function expected(wireId, n, refs)
		return Fakes.Hex(Fakes.Bytes(function(w)
			w.var(wireId)
			w.var(n * 2 + (if refs > 0 then 1 else 0))
			if refs > 0 then
				w.u8(refs)
			end
			for i = 0, n - 1 do
				w.u8(i % 251)
			end
		end))
	end

	it("writes ids of one byte up to 127 and of two from 128 on", function()
		for _, wireId in { 1, 127, 128, 129, 16383 } do
			local s = Stream.New(16)
			expect((Fakes.AppendB(s, blob, wireId, 1, 3, "b", 4, { N = 5, Refs = 0 }))).toBeNil()
			expect(Fakes.Hex(s.Buf, 0, s.N)).toBe(expected(wireId, 5, 0))
		end
	end)

	it("writes BroadcastWrap's bytes whatever the length guess, behind a record already there", function()
		for _, n in { 0, 1, 63, 64, 8191, 8192, 9000 } do
			for _, refs in { 0, 2 } do
				for guess = 1, 4 do
					local s = Stream.New(16)
					Stream.Append(s, Fakes.Codec("u8"), 9, 2, "first", 0, 7)
					local v = { N = n, Refs = refs }
					local status, bodyLen, head, target = Fakes.AppendB(s, blob, 300, guess, 3, "b", 4, v)
					expect(status).toBeNil()
					expect(target).toBe(s)
					expect(bodyLen).toBe(n)
					local start = s.Ends[1]
					expect(Fakes.Hex(s.Buf, start, s.N - start)).toBe(expected(300, n, refs))
					local hasRefs = if refs > 0 then 1 else 0
					expect(head).toBe(Stream.VarLen(n * 2 + hasRefs) + hasRefs)
					expect({ s.Count, s.Ends[2], s.RefEnds[2], s.RefCommitted, s.Prio[2], s.Born[2], s.Member[2] }).toEqual({
						2,
						s.N,
						refs,
						refs,
						3,
						4,
						"b",
					})
					expect(Stream.LastBytes).toBe(s.N - start)
					expect(s.Hwm >= s.N).toBe(true)
					expect(s.Refs[refs]).toBe(if refs > 0 then v else nil)
				end
			end
		end
	end)

	it("leaves the stream as it was when the encode fails or throws", function()
		local s = Stream.New()
		Stream.Append(s, Fakes.Codec("u8"), 9, 2, "first", 0, 7)
		local before = Fakes.Hex(s.Buf, 0, s.N)
		local failing = {
			Encode = function(w, b, c)
				w.RefN += 1
				w.Refs[w.RefN] = "ref"
				return b, c, Const.Status.Range
			end,
		}
		local throwing = {
			Encode = function()
				error("a converter failed")
			end,
		}
		for _, codec in { failing, throwing } do
			local status, bodyLen = Fakes.AppendB(s, codec, 300, 2, 2, "b", 0, 1)
			expect(status).never.toBeNil()
			expect(bodyLen).toBe(0)
			expect({ s.Count, s.RefCommitted, s.RefN }).toEqual({ 1, 0, 0 })
			expect(Fakes.Hex(s.Buf, 0, s.N)).toBe(before)
			expect(s.Refs[1]).toBeNil()
		end
	end)
end)

describe("Translate", function()
	it("salts the canonical id in place and keeps the varint length", function()
		local s = Stream.New()
		local codec = Fakes.Codec("u8")
		Stream.Append(s, codec, 3, 2, nil, 0, 1)
		Stream.Append(s, codec, 200, 2, nil, 0, 2)
		local ids = Fakes.Salt(5)
		local off, len = Stream.Translate(s, 1, ids)
		expect(off).toBe(0)
		expect(len).toBe(2)
		expect(buffer.readu8(s.Buf, 0)).toBe(Fakes.SaltEncode(ids, 3))
		off, len = Stream.Translate(s, 2, ids)
		expect(off).toBe(2)
		expect(len).toBe(3)
		expect((Fakes.ReadVar(s.Buf, 2))).toBe(Fakes.SaltEncode(ids, 200))
	end)

	it("leaves control records and identity tables alone", function()
		local s = Stream.New()
		Stream.AppendRaw(
			s,
			Fakes.Bytes(function(w)
				w.u8(0)
				w.u8(3)
			end),
			0,
			2,
			nil,
			0,
			0,
			nil,
			0
		)
		Stream.Translate(s, 1, Fakes.Salt(5))
		expect(Fakes.Hex(s.Buf, 0, 2)).toBe("00 03")
		Stream.Append(s, Fakes.Codec("u8"), 3, 2, nil, 0, 1)
		Stream.Translate(s, 2, Fakes.Identity())
		expect(buffer.readu8(s.Buf, 2)).toBe(3)
	end)
end)

describe("bookkeeping", function()
	it("Consume advances the head and clears the stream when drained", function()
		local s = Stream.New()
		local codec = Fakes.Codec("u8")
		for i = 1, 3 do
			Stream.Append(s, codec, 1, 2, nil, 0, i)
		end
		Stream.Consume(s, 1)
		expect(s.Head).toBe(2)
		expect(s.HeadOff).toBe(2)
		local bytes, records = Stream.Pending(s)
		expect(bytes).toBe(4)
		expect(records).toBe(2)
		Stream.Consume(s, 3)
		expect(s.Count).toBe(0)
		expect(s.N).toBe(0)
		expect(s.Head).toBe(1)
		expect((Stream.Pending(s))).toBe(0)
	end)

	it("Clear releases refs", function()
		local s = Stream.New()
		Stream.Append(s, Fakes.Codec("ref"), 1, 2, nil, 0, { Ref = {}, V = 1 })
		Stream.Clear(s)
		expect(s.Refs[1]).toBeNil()
		expect(s.RefCommitted).toBe(0)
	end)

	it("Shrink halves an oversized buffer after a quiet 10 s window", function()
		local s = Stream.New()
		local codec = Fakes.Codec("bytes")
		Stream.Append(s, codec, 1, 2, nil, 0, string.rep("x", 3000))
		expect(s.Cap >= 3000).toBe(true)
		Stream.Clear(s)
		Stream.Shrink(s, 0) -- start the window with a high of 3003 bytes
		s.Hwm = 0
		Stream.Append(s, codec, 1, 2, nil, 0, "small")
		Stream.Shrink(s, 5)
		expect(s.Cap >= 3000).toBe(true)
		Stream.Shrink(s, 11)
		expect(s.Cap).toBe(256)
		expect(Fakes.Hex(s.Buf, 0, 3)).toBe("01 05 00")
	end)
end)

describe("scratch pool", function()
	it("gives nested sends their own stream and restores the depth", function()
		expect(Stream.Depth()).toBe(0)
		local outer = Stream.Acquire()
		Stream.Append(outer, Fakes.Codec("u8"), 1, 2, nil, 0, 1)
		local inner = Stream.Acquire()
		expect(inner).never.toBe(outer)
		expect(inner.Count).toBe(0)
		Stream.Release()
		expect(outer.Count).toBe(1)
		Stream.Release()
		expect(Stream.Depth()).toBe(0)
		expect(Stream.Acquire()).toBe(outer)
		expect(outer.Count).toBe(0)
		Stream.Release()
	end)
end)

describe("nested writes (a send inside an encode into the same stream)", function()
	local function room(s, b, c, n)
		if c + n <= s.Cap then
			return b
		end
		local cap = s.Cap
		while cap < c + n do
			cap *= 2
		end
		local grown = buffer.create(cap)
		buffer.copy(grown, 0, s.Buf, 0, c)
		s.Buf = grown
		s.Cap = cap
		return grown
	end
	-- The callback reenters the stream after the first write and before the encoder
	-- finishes.
	local nest = {
		Encode = function(s, b, c, v)
			b = room(s, b, c, 1)
			buffer.writeu8(b, c, v.A)
			c += 1
			if v.Ref ~= nil then
				s.RefN += 1
				s.Refs[s.RefN] = v.Ref
			end
			s.GenericLeft -= v.Gen or 0
			s.Heap += 5
			if v.Inside ~= nil then
				v.Inside()
			end
			local pad = v.Pad or 0
			b = room(s, b, c, pad + 1)
			for i = 0, pad - 1 do
				buffer.writeu8(b, c + i, 0xEE)
			end
			c += pad
			buffer.writeu8(b, c, v.A + 1)
			s.GenericLeft -= v.After or 0
			if v.Throw then
				error("a converter failed")
			end
			return b, c + 1, v.Fail
		end,
	}
	local function record(s, k)
		local start = Stream.Start(s, k)
		return Fakes.Hex(s.Buf, start, s.Ends[k] - start)
	end
	local function members(s)
		local out = {}
		for k = 1, s.Count do
			table.insert(out, s.Member[k])
		end
		return out
	end
	local function pads(n)
		return string.rep(" ee", n)
	end

	it("diverts a nested Append and splices it in ahead of the outer record: bytes, refs, charges intact", function()
		local s = Stream.New(16)
		Stream.Append(s, Fakes.Codec("u8"), 9, 2, "first", 1, 5)
		local outerRef, innerRef = {}, {}
		local innerStatus, innerBytes, during
		local status = Stream.Append(s, nest, 1, Const.Prio.High, "outer", 7, {
			A = 0x10,
			Ref = outerRef,
			Gen = 100,
			After = 50,
			Pad = 20,
			Inside = function()
				during = { Stream.Encoding(), Stream.Target(s) ~= s, s.N, s.Count }
				innerStatus = Stream.Append(s, nest, 2, Const.Prio.Low, "inner", 8, {
					A = 0x20,
					Ref = innerRef,
					Gen = 30,
					Pad = 300,
				})
				innerBytes = Stream.LastBytes
			end,
		})
		expect(status).toBeNil()
		expect(innerStatus).toBeNil()
		-- The destination must stay unchanged while encoding is in progress.
		expect(during).toEqual({ 1, true, 2, 1 })
		expect(innerBytes).toBe(303)
		expect(Stream.LastBytes).toBe(23)
		expect(Stream.Encoding()).toBe(0)
		expect(Stream.Target(s)).toBe(s)
		expect(s.Count).toBe(3)
		expect(record(s, 1)).toBe("09 05")
		expect(record(s, 2)).toBe("02 20" .. pads(300) .. " 21")
		expect(record(s, 3)).toBe("01 10" .. pads(20) .. " 11")
		expect(s.N).toBe(2 + 303 + 23)
		expect(members(s)).toEqual({ "first", "inner", "outer" })
		expect({ s.Prio[2], s.Prio[3] }).toEqual({ Const.Prio.Low, Const.Prio.High })
		expect({ s.Born[2], s.Born[3] }).toEqual({ 8, 7 })
		-- Each record gets its full budget. The outer charge is 100 + 50 and the nested
		-- encode pays its own 30.
		expect({ Stream.Charge(s, 1), Stream.Charge(s, 2), Stream.Charge(s, 3) }).toEqual({ 0, 30, 150 })
		expect({ s.RefEnds[1], s.RefEnds[2], s.RefEnds[3] }).toEqual({ 0, 1, 2 })
		expect(s.Refs[1]).toBe(innerRef)
		expect(s.Refs[2]).toBe(outerRef)
		expect({ s.RefCommitted, s.RefN }).toEqual({ 2, 2 })
		Stream.Append(s, Fakes.Codec("u8"), 3, 2, "next", 9, 4)
		expect(record(s, 4)).toBe("03 04")
	end)

	it("keeps the nested record alone when the outer encode then fails or throws, rolled back cleanly", function()
		for _, how in { "fail", "throw" } do
			local s = Stream.New()
			Stream.Append(s, Fakes.Codec("u8"), 9, 2, "first", 1, 5)
			s.Heap = 10
			local innerRef = {}
			local status = Stream.Append(s, nest, 1, 2, "outer", 7, {
				A = 0x10,
				Ref = {},
				Gen = 100,
				Pad = 3,
				Fail = if how == "fail" then Const.Status.Range else nil,
				Throw = how == "throw",
				Inside = function()
					Stream.Append(s, nest, 2, 2, "inner", 8, { A = 0x20, Ref = innerRef, Gen = 30 })
				end,
			})
			expect(status).toBe(if how == "fail" then Const.Status.Range else Const.Status.EncodeFail)
			expect(members(s)).toEqual({ "first", "inner" })
			expect(record(s, 2)).toBe("02 20 21")
			expect(Stream.Charge(s, 2)).toBe(30)
			expect(s.Refs[1]).toBe(innerRef)
			expect({ s.RefCommitted, s.RefN, s.RefEnds[2] }).toEqual({ 1, 1, 1 })
			expect(s.Heap).toBe(10)
			expect(s.GenericLeft).toBe(Stream.Ceiling)
			expect(Stream.Encoding()).toBe(0)
			Stream.Append(s, Fakes.Codec("u8"), 3, 2, "next", 9, 4)
			expect(record(s, 3)).toBe("03 04")
		end
	end)

	it("lets go of a refused outer record's Instances when the nested one has none", function()
		for _, how in { "fail", "throw" } do
			local s = Stream.New()
			Stream.Append(s, nest, 1, 2, "outer", 7, {
				A = 0x10,
				Ref = {},
				Fail = if how == "fail" then Const.Status.Range else nil,
				Throw = how == "throw",
				Inside = function()
					Stream.Append(s, nest, 2, 2, "inner", 8, { A = 0x20 })
				end,
			})
			expect(members(s)).toEqual({ "inner" })
			expect({ s.Refs[1] == nil, s.RefCommitted, s.RefN }).toEqual({ true, 0, 0 })
		end
	end)

	it("orders records by completion at any depth and across streams", function()
		local s, other = Stream.New(), Stream.New()
		Stream.Append(s, nest, 1, 2, "A", 0, {
			A = 0x10,
			Inside = function()
				Stream.Append(s, nest, 2, 2, "B", 0, {
					A = 0x20,
					Inside = function()
						Stream.Append(s, nest, 3, 2, "C", 0, { A = 0x30 })
						Stream.Append(other, nest, 4, 2, "D", 0, {
							A = 0x40,
							Inside = function()
								Stream.Append(s, nest, 5, 2, "E", 0, { A = 0x50 })
								Stream.Append(other, nest, 6, 2, "F", 0, { A = 0x60 })
								expect(Stream.Encoding()).toBe(3)
							end,
						})
					end,
				})
				Stream.Append(s, nest, 7, 2, "G", 0, { A = 0x70 })
			end,
		})
		expect(members(s)).toEqual({ "C", "E", "B", "G", "A" })
		expect(members(other)).toEqual({ "F", "D" })
		local hex = {}
		for k = 1, s.Count do
			table.insert(hex, record(s, k))
		end
		expect(hex).toEqual({ "03 30 31", "05 50 51", "02 20 21", "07 70 71", "01 10 11" })
		expect({ record(other, 1), record(other, 2) }).toEqual({ "06 60 61", "04 40 41" })
		expect(Stream.Encoding()).toBe(0)
	end)

	it(
		"AppendB nested in its own encode: the inner record goes first, the outer length lands where it moved",
		function()
			local s = Stream.New()
			local ref = {}
			local inner
			local status, bodyLen, head, target = Fakes.AppendB(s, nest, 1, 1, 2, "outer", 0, {
				A = 0x10,
				Pad = 70,
				Inside = function()
					inner = table.pack(Fakes.AppendB(s, nest, 2, 2, 2, "inner", 0, { A = 0x20, Ref = ref }))
				end,
			})
			-- Twice 72 needs two bytes as a varint, so the one-byte estimate must grow.
			expect({ status, bodyLen, head }).toEqual({ nil, 72, 2 })
			expect(target).toBe(s)
			expect({ inner[1], inner[2], inner[3] }).toEqual({ nil, 2, 2 })
			expect(inner[4]).never.toBe(s)
			expect(members(s)).toEqual({ "inner", "outer" })
			expect(record(s, 1)).toBe("02 05 01 20 21")
			expect(record(s, 2)).toBe("01 90 01 10 " .. string.rep("ee ", 70) .. "11")
			expect(s.Refs[1]).toBe(ref)
			expect({ s.RefEnds[1], s.RefEnds[2] }).toEqual({ 1, 1 })
			expect(Stream.Encoding()).toBe(0)
		end
	)

	it("diverts every write entry point while the stream is being encoded into", function()
		local s = Stream.New()
		local src = Stream.New()
		Stream.Append(src, nest, 140, 3, "src", 4, { A = 0x30 })
		local body = Fakes.Bytes(function(w)
			w.u8(0xAB)
		end)
		Stream.Append(s, nest, 1, 2, "outer", 0, {
			A = 0x10,
			Inside = function()
				expect(Stream.AppendCall(s, Fakes.Codec("u8"), 2, 513, nil, 2, "call", 0, 7)).toBeNil()
				Stream.AppendBody(s, 3, body, 0, 1, nil, 0, 2, "body", 0)
				Stream.AppendRaw(s, body, 0, 1, nil, 0, 2, "raw", 0)
				Stream.CopyRecord(src, 1, s, 4, 0)
				Stream.CopyRange(src, 1, 0, s, nil, nil, "copy", 0)
				local status, _, _, target = Fakes.AppendB(s, nest, 5, 2, 2, "bcast", 0, { A = 0x30 })
				expect(status).toBeNil()
				expect(target).never.toBe(s)
				expect(s.Count).toBe(0)
				expect(s.N).toBe(0)
			end,
		})
		expect(members(s)).toEqual({ "call", "body", "raw", "src", "copy", "bcast", "outer" })
		local hex = {}
		for k = 1, s.Count do
			table.insert(hex, record(s, k))
		end
		expect(hex).toEqual({ "02 81 04 07", "03 ab", "ab", "04 30 31", "8c 01 30 31", "05 04 30 31", "01 10 11" })
	end)

	it("Settle releases an encode that yielded: what it held back goes out, and it fails if it resumes", function()
		local s = Stream.New()
		local yielded = coroutine.create(function()
			return Stream.Append(s, nest, 1, 2, "yielded", 0, {
				A = 0x10,
				Inside = function()
					Stream.Append(s, Fakes.Codec("u8"), 4, 2, "nested", 0, 9)
					coroutine.yield()
				end,
			})
		end)
		coroutine.resume(yielded)
		expect(Stream.Encoding()).toBe(1)
		Stream.Append(s, Fakes.Codec("u8"), 2, 2, "meanwhile", 0, 7)
		expect(s.Count).toBe(0)
		local held = s.Buf
		expect(Stream.Settle()).toBe(1)
		expect(Stream.Encoding()).toBe(0)
		expect(s.Buf).never.toBe(held)
		expect(members(s)).toEqual({ "nested", "meanwhile" })
		Stream.Append(s, Fakes.Codec("u8"), 3, 2, "after", 0, 8)
		-- The resumed encoder writes its last byte to the buffer it still holds before
		-- reporting failure.
		local ok, status = coroutine.resume(yielded)
		expect(ok).toBe(true)
		expect(status).toBe(Const.Status.EncodeYielded)
		expect(Stream.Encoding()).toBe(0)
		expect(members(s)).toEqual({ "nested", "meanwhile", "after" })
		expect({ record(s, 1), record(s, 2), record(s, 3) }).toEqual({ "04 09", "02 07", "03 08" })
		expect(Stream.Settle()).toBe(0)
	end)

	it("never diverts outside an encode, nor writes into a stream nobody is encoding into", function()
		local s, other = Stream.New(), Stream.New()
		expect(Stream.Target(s)).toBe(s)
		Stream.Append(s, nest, 1, 2, "outer", 0, {
			A = 0x10,
			Inside = function()
				expect(Stream.Target(other)).toBe(other)
				Stream.Append(other, Fakes.Codec("u8"), 2, 2, "other", 0, 1)
				expect(other.Count).toBe(1)
			end,
		})
		expect(members(s)).toEqual({ "outer" })
		expect(Stream.Target(s)).toBe(s)
	end)

	it("isolates a scalar's encode unless the codec has a mode", function()
		for _, case in { { nil, 1, true }, { "Plain", 0, false } } do
			local s = Stream.New(16)
			local during
			local scalar = {
				Arity = 1,
				_EncodeMode = case[1],
				Encode = function(w, b, c, v)
					during = { Stream.Encoding(), w ~= s }
					buffer.writeu8(b, c, v)
					return b, c + 1
				end,
			}
			expect(Stream.Append(s, scalar, 1, 2, "m", 0, 7)).toBeNil()
			expect({ tostring(case[1]), during }).toEqual({ tostring(case[1]), { case[2], case[3] } })
			expect(record(s, 1)).toBe("01 07")
		end
	end)

	-- Encoders cannot yield. Resuming an abandoned encode must never corrupt the
	-- stream.
	local function yielding(s, wireId, member, a, extra)
		local v = { A = a, Inside = coroutine.yield }
		for key, value in extra or {} do
			v[key] = value
		end
		local co = coroutine.create(function()
			return Stream.Append(s, nest, wireId, 2, member, 0, v)
		end)
		coroutine.resume(co)
		return co
	end

	it("an encode that ends below one still open abandons it: no write ever lands on bytes it holds", function()
		local s1, s2 = Stream.New(), Stream.New()
		local first = yielding(s1, 1, "first", 0x10)
		local second = yielding(s2, 2, "second", 0x20) -- level 2 above the first encode
		expect(Stream.Encoding()).toBe(2)
		-- Ending level 1 with level 2 still open abandons level 2.
		local ok, status = coroutine.resume(first)
		expect(ok).toBe(true)
		expect(status).toBeNil()
		expect(Stream.Encoding()).toBe(0)
		expect(Stream.Target(s2)).toBe(s2)
		Stream.Append(s2, Fakes.Codec("u8"), 3, 2, "direct", 0, 7)
		Stream.Append(s2, Fakes.Codec("u8"), 4, 2, "direct2", 0, 8)
		-- The second encoder still writes its last byte before it fails.
		ok, status = coroutine.resume(second)
		expect(ok).toBe(true)
		expect(status).toBe(Const.Status.EncodeYielded)
		expect(members(s1)).toEqual({ "first" })
		expect(members(s2)).toEqual({ "direct", "direct2" })
		expect({ record(s2, 1), record(s2, 2) }).toEqual({ "03 07", "04 08" })
		expect(Stream.Encoding()).toBe(0)
	end)

	it("abandons a send nested in a side stream that is still open when its outer encode ends", function()
		local s = Stream.New()
		local spawned
		Stream.Append(s, nest, 1, 2, "outer", 0, {
			A = 0x10,
			Inside = function()
				spawned = yielding(s, 2, "spawned", 0x20)
				Stream.Append(s, Fakes.Codec("u8"), 3, 2, "nested", 0, 9)
			end,
		})
		expect(Stream.Encoding()).toBe(0)
		expect(members(s)).toEqual({ "nested", "outer" })
		-- Reuse level 1 and its side stream.
		Stream.Append(s, nest, 4, 2, "later", 0, {
			A = 0x40,
			Inside = function()
				Stream.Append(s, Fakes.Codec("u8"), 5, 2, "inner", 0, 6)
			end,
		})
		local ok, status = coroutine.resume(spawned)
		expect(ok).toBe(true)
		expect(status).toBe(Const.Status.EncodeYielded)
		expect(members(s)).toEqual({ "nested", "outer", "inner", "later" })
		expect({ record(s, 1), record(s, 2), record(s, 3), record(s, 4) }).toEqual({
			"03 09",
			"01 10 11",
			"05 06",
			"04 40 41",
		})
	end)

	it("a reset of a stream an abandoned encode was writing into (Clear, Filter) releases it first", function()
		local s = Stream.New()
		local co = yielding(s, 1, "yielded", 0x10)
		Stream.Append(s, Fakes.Codec("u8"), 2, 2, "diverted", 0, 7)
		expect(s.Count).toBe(0)
		-- A new handshake can discard the session's queues.
		Stream.Clear(s)
		expect(Stream.Encoding()).toBe(0)
		expect(s.Count).toBe(0)
		Stream.Append(s, Fakes.Codec("u8"), 3, 2, "after", 0, 8)
		local ok, status = coroutine.resume(co)
		expect(ok).toBe(true)
		expect(status).toBe(Const.Status.EncodeYielded)
		expect(members(s)).toEqual({ "after" })
		expect(record(s, 1)).toBe("03 08")

		local f = Stream.New()
		Stream.Append(f, Fakes.Codec("u8"), 1, 2, "keep", 0, 1)
		local co2 = yielding(f, 2, "yielded", 0x20)
		Stream.Append(f, Fakes.Codec("u8"), 3, 2, "drop", 0, 2)
		Stream.Append(f, Fakes.Codec("u8"), 4, 2, "keep", 0, 3)
		expect(Stream.Filter(f, function(src, k)
			return src.Member[k] == "drop"
		end)).toBe(1)
		expect(Stream.Encoding()).toBe(0)
		ok, status = coroutine.resume(co2)
		expect(status).toBe(Const.Status.EncodeYielded)
		expect({ record(f, 1), record(f, 2) }).toEqual({ "01 01", "04 03" })
	end)

	it("an abandoned encode that grows after it resumes never swaps the stream's buffer (Writer.Grow)", function()
		local Writer = Fakes.Modules.Writer
		local s = Stream.New(16)
		local grower = {
			Encode = function(stream, b, c, v)
				buffer.writeu8(b, c, v)
				c += 1
				coroutine.yield()
				local need = c + 100
				if need > stream.Cap then
					b = Writer.Grow(stream, need, c, b)
				end
				for i = 0, 99 do
					buffer.writeu8(b, c + i, 0xAB)
				end
				return b, c + 100, nil
			end,
		}
		local co = coroutine.create(function()
			return Stream.Append(s, grower, 1, 2, "yielded", 0, 0x10)
		end)
		coroutine.resume(co)
		Stream.Settle()
		-- Commit bytes beyond the point where the abandoned encoder stopped.
		for i = 1, 6 do
			Stream.Append(s, Fakes.Codec("u8"), 2, 2, "later", 0, i)
		end
		local buf = s.Buf
		local ok, status = coroutine.resume(co)
		expect(ok).toBe(true)
		expect(status).toBe(Const.Status.EncodeYielded)
		expect(s.Buf == buf).toBe(true)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("02 01 02 02 02 03 02 04 02 05 02 06")
		-- Growing the stream's current buffer must replace it.
		local held = s.Buf
		local grown = Writer.Grow(s, 64, s.N, held)
		expect(s.Buf == grown).toBe(true)
		-- Growing the previous buffer must make a private copy.
		local private = Writer.Grow(s, 128, 4, held)
		expect(s.Buf == grown).toBe(true)
		expect(buffer.len(private) >= 128).toBe(true)
	end)

	it("releases a closed coroutine's scratch leases without releasing its caller's", function()
		local parent = Stream.Acquire()
		Stream.Append(parent, Fakes.Codec("u8"), 1, 2, "parent", 0, 7)
		local co = coroutine.create(function()
			Stream.Acquire()
			Stream.Acquire()
			coroutine.yield()
		end)
		coroutine.resume(co)
		expect(Stream.Depth()).toBe(3)
		coroutine.close(co)
		Stream.ReleaseOwned(co)
		expect(Stream.Depth()).toBe(1)
		expect(parent.Count).toBe(1)
		expect(buffer.readu8(parent.Buf, 1)).toBe(7)
		Stream.Release(parent)
		expect(Stream.Depth()).toBe(0)
	end)

	it("Settle takes a suspended send's scratch stream out of the pool; its later Release changes nothing", function()
		local co = coroutine.create(function()
			local scratch = Stream.Acquire()
			Stream.Append(scratch, nest, 1, 2, "held", 0, { A = 1, Inside = coroutine.yield })
			Stream.Release(scratch)
		end)
		coroutine.resume(co)
		expect(Stream.Depth()).toBe(1)
		expect(Stream.Settle()).toBe(1)
		expect(Stream.Depth()).toBe(0)
		local fresh = Stream.Acquire()
		Stream.Append(fresh, Fakes.Codec("u8"), 2, 2, "fresh", 0, 7)
		expect((coroutine.resume(co))).toBe(true)
		expect(coroutine.status(co)).toBe("dead")
		expect(Stream.Depth()).toBe(1)
		expect(record(fresh, 1)).toBe("02 07")
		Stream.Release(fresh)
		expect(Stream.Depth()).toBe(0)
	end)

	it("a second argument whose metamethod sends keeps both records whole", function()
		local s = Stream.New()
		local codec = Codec.Args({ Codec.T.U8, Codec.T.Angle })
		local angle = setmetatable({}, {
			__mod = function()
				Stream.Append(s, Fakes.Codec("u8"), 2, 2, "nested", 0, 9)
				return 0
			end,
		})
		Stream.Append(s, codec, 1, 2, "outer", 0, 7, 0)
		local plain = record(s, 1)
		Stream.Clear(s)
		expect(Stream.Append(s, codec, 1, 2, "outer", 0, 7, angle)).toBeNil()
		expect(members(s)).toEqual({ "nested", "outer" })
		expect({ record(s, 1), record(s, 2) }).toEqual({ "02 09", plain })
	end)

	it("refuses a send nested more than MaxNested encodes deep; the ones above it commit", function()
		local s = Stream.New()
		local deepest
		local function nested(depth)
			return {
				A = depth,
				Inside = function()
					if depth <= Stream.MaxNested then
						local status = Stream.Append(s, nest, depth + 1, 2, depth + 1, 0, nested(depth + 1))
						if depth == Stream.MaxNested then
							deepest = status
						end
					end
				end,
			}
		end
		expect(Stream.Append(s, nest, 1, 2, 1, 0, nested(1))).toBeNil()
		expect(deepest).toBe(Const.Status.EncodeNested)
		expect(s.Count).toBe(Stream.MaxNested)
		local order = members(s)
		expect(order[1]).toBe(Stream.MaxNested)
		expect(order[Stream.MaxNested]).toBe(1)
		expect(Stream.Encoding()).toBe(0)
	end)

	it("LastError is what a failed encode threw, nil when it returned a status", function()
		local s = Stream.New()
		expect(Stream.Append(s, Fakes.Codec("throws"), 1, 2, nil, 0, {})).toBe(Const.Status.EncodeFail)
		expect(Stream.LastError).never.toBeNil()
		expect(Stream.Append(s, Fakes.Codec("u8"), 1, 2, nil, 0, 300)).toBe(Const.Status.Range)
		expect(Stream.LastError).toBeNil()
	end)
end)

describe("Filter", function()
	it("removes the selected pending records in place, keeping order, members, refs and birth frames", function()
		local s = Stream.New()
		local codec = Fakes.Codec("ref")
		local refs = { {}, {}, {} }
		for i = 1, 3 do
			Stream.Append(s, codec, i, Const.Prio.Normal, "m" .. i, 10 + i, { Ref = refs[i], V = i })
		end
		local asked = 0
		local removed = Stream.Filter(s, function(src, k)
			asked += 1
			return src.Member[k] == "m2"
		end)
		expect(removed).toBe(1)
		expect(asked).toBe(3)
		expect(s.Count).toBe(2)
		expect(s.Member[1]).toBe("m1")
		expect(s.Member[2]).toBe("m3")
		expect(s.Born[2]).toBe(13)
		expect(s.Refs[1]).toBe(refs[1])
		expect(s.Refs[2]).toBe(refs[3])
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("01 01 03 03")
	end)

	it("keeps a head record whose FRAG is in flight, with its offset", function()
		local s = Stream.New()
		local codec = Fakes.Codec("u8")
		Stream.Append(s, codec, 1, 2, "a", 0, 1)
		Stream.Append(s, codec, 2, 2, "a", 0, 2)
		Stream.Append(s, codec, 3, 2, "b", 0, 3)
		Stream.Consume(s, 1)
		s.HeadOff += 1 -- first byte of record 2 sent as a FRAG chunk
		expect(Stream.Filter(s, function(src, k)
			return src.Member[k] == "a"
		end)).toBe(0)
		Stream.Append(s, codec, 4, 2, "a", 0, 4)
		expect(Stream.Filter(s, function(src, k)
			return src.Member[k] == "a"
		end)).toBe(1)
		expect(s.Count).toBe(2)
		expect(s.Head).toBe(1)
		expect(s.HeadOff).toBe(1)
		expect(Fakes.Hex(s.Buf, 0, s.N)).toBe("02 02 03 03")
	end)

	it("allocates nothing and asks once per record when nothing is selected", function()
		local s = Stream.New()
		Stream.Append(s, Fakes.Codec("u8"), 1, 2, "a", 0, 1)
		local before = s.Buf
		expect(Stream.Filter(s, function()
			return false
		end)).toBe(0)
		expect(s.Buf).toBe(before)
		expect(Stream.Filter(Stream.New(), function()
			return true
		end)).toBe(0)
	end)
end)

describe("generic budget (t.Unknown / t.Custom)", function()
	-- Like Codec/Generic, charge GenericLeft before writing one byte and fail if the
	-- balance would go below zero.
	local function generic(cost)
		return {
			Encode = function(s, b, c, _v)
				local left = s.GenericLeft - cost
				if left < 0 then
					return b, c, Const.Status.EncodeFail
				end
				s.GenericLeft = left
				buffer.writeu8(b, c, 1)
				return b, c + 1, nil
			end,
		}
	end

	it("encodes every record against the whole per-record ceiling, however much the stream carried before", function()
		local s = Stream.New(4096)
		local codec = generic(1000)
		local records = math.ceil(3 * Stream.Ceiling / 1000)
		for i = 1, records do
			expect(Stream.Append(s, codec, 1, 2, nil, 0, i)).toBeNil()
			expect(Stream.AppendCall(s, codec, 1, i % 65536, nil, 2, nil, 0, i)).toBeNil()
			if s.N > 3000 then
				-- Reuse the drained stream with a fresh budget.
				Stream.Consume(s, s.Count)
			end
		end
		expect(Stream.Charge(s, s.Count)).toBe(1000)
		-- A reused stream must give the next record its full budget.
		s.GenericLeft = 10
		expect(Stream.Append(s, codec, 1, 2, nil, 0, 0)).toBeNil()
		expect(Stream.Charge(s, s.Count)).toBe(1000)
	end)

	it("refuses one record above the ceiling and keeps the stream as it was", function()
		local s = Stream.New()
		Stream.Append(s, generic(5), 1, 2, nil, 0, 0)
		expect(Stream.Append(s, generic(Stream.Ceiling + 1), 1, 2, nil, 0, 0)).toBe(Const.Status.EncodeFail)
		expect(s.Count).toBe(1)
		expect(Stream.Charged(s)).toBe(5)
		expect(Stream.Append(s, generic(Stream.Ceiling), 1, 2, nil, 0, 0)).toBeNil()
		expect(Stream.Charge(s, 2)).toBe(Stream.Ceiling)
		expect(Stream.Charged(s)).toBe(Stream.Ceiling + 5)
	end)

	it("records each record's charge and carries it through every copy", function()
		local s = Stream.New()
		Stream.Append(s, generic(7), 1, 2, "a", 0, 0)
		Stream.Append(s, Fakes.Codec("u8"), 2, 2, "b", 0, 9)
		Stream.Append(s, generic(300), 3, 2, "c", 0, 0)
		expect(Stream.Charge(s, 1)).toBe(7)
		expect(Stream.Charge(s, 2)).toBe(0)
		expect(Stream.Charge(s, 3)).toBe(300)
		expect(Stream.Charged(s)).toBe(307)
		local dst = Stream.New()
		Stream.CopyRecord(s, 3, dst, 9, 0)
		Stream.CopyRange(s, 1, 0, dst, nil, nil, nil, 0)
		expect((Fakes.AppendB(dst, generic(300), 5, 2, 2, "c", 0, 0))).toBeNil()
		Stream.AppendBody(dst, 4, s.Buf, 0, 2, nil, 0, 2, nil, 0, 11)
		Stream.AppendBody(dst, 4, s.Buf, 0, 2, nil, 0, 2, nil, 0)
		expect({ Stream.Charge(dst, 1), Stream.Charge(dst, 2), Stream.Charge(dst, 3), Stream.Charge(dst, 4) }).toEqual({
			300,
			7,
			300,
			11,
		})
		expect(Stream.Charge(dst, 5)).toBe(0)
		expect(Stream.Charged(dst)).toBe(618)
		-- Filtering must preserve the charges of retained records.
		Stream.Filter(s, function(src, k)
			return src.Member[k] == "b"
		end)
		expect(s.Count).toBe(2)
		expect(Stream.Charge(s, 1)).toBe(7)
		expect(Stream.Charge(s, 2)).toBe(300)
		Stream.Clear(s)
		expect(Stream.Charged(s)).toBe(0)
	end)

	it("hands out scratch streams with the whole budget", function()
		local scratch = Stream.Acquire()
		scratch.GenericLeft = 0
		Stream.Release()
		expect(Stream.Acquire().GenericLeft).toBe(Stream.Ceiling)
		Stream.Release()
	end)
end)
