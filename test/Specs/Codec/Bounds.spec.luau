--!nonstrict
-- Bounds and refinements apply on both sides of the wire.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status
local Signet = H.Signet
local Canon = require(Signet.Schema.Canon)
local Validate = require(Signet.Codec.Validate)
local Zero = require(Signet.Codec.Zero)
local Delta = require(Signet.Codec.Delta)
local Writer = require(Signet.Codec.Writer)

local function explain(schema, value)
	return H.Codec(schema).Explain(value)
end

local function sends(schema, value): boolean
	local _, _, st = H.Encode(H.Codec(schema), value)
	return st == nil
end

local function digest(node): string
	local d0, d1 = Canon.NodeDigest(node)
	return `{d0}:{d1}`
end

-- Returns the server's status for the client's bytes and the value if accepted.
local function received(schema, hex: string): (number, any)
	local bytes = H.Bytes(hex)
	local st, c, out = H.Decode(H.Codec(schema, "C2S"), bytes)
	expect(c).toBe(buffer.len(bytes))
	if st ~= 0 then
		expect(out[1]).toBeNil()
	end
	return st, out[1]
end

describe("Min", function()
	it("is a whole number up to the max; Min = 0 is no Min", function()
		expect(t.String(8, { Min = 3 }).MinLength).toBe(3)
		expect(t.String(8, { Min = 0 }).MinLength).toBeNil()
		expect(t.Array(t.U8, 4, { Min = 0 })).toBe(t.Array(t.U8, 4))
		expect(t.Array(t.U8, 4, { Min = 1 })).never.toBe(t.Array(t.U8, 4))
		expect(t.Buffer(32, { Min = 32 }).MinLength).toBe(32)
		expect(function()
			t.String(8, { Min = 9 })
		end).toThrow("Signet: t.String expects a whole-number Min in 0..8 (the max), got 9")
		expect(function()
			t.Array(t.U8, 4, { Min = 1.5 })
		end).toThrow("Signet: t.Array expects a whole-number Min in 0..4 (the max), got 1.5")
		expect(function()
			t.Map(t.U8, t.U8, 4, { Min = "1" })
		end).toThrow("Signet: t.Map expects a whole-number Min in 0..4 (the max), got string")
		expect(function()
			t.Set(t.U8, nil, { Min = -1 })
		end).toThrow("Signet: t.Set expects a whole-number Min in 0..64 (the max), got -1")
		expect(function()
			t.Buffer(4, { Mn = 1 })
		end).toThrow("Signet: t.Buffer: unknown option 'Mn' (did you mean 'Min'? valid: Min)")
		expect(function()
			t.Array(t.U8, 4, 1)
		end).toThrow("Signet: t.Array expects a table or nil for the options, got number")
	end)

	it("keeps the digest and the canonical text of a schema without one", function()
		expect(digest(t.String(8, { Min = 0 }))).toBe(digest(t.String(8)))
		expect(digest(t.Map(t.U8, t.U8, 4, { Min = 0 }))).toBe(digest(t.Map(t.U8, t.U8, 4)))
		expect(digest(t.String(8, { Min = 1 }))).never.toBe(digest(t.String(8)))
		expect(digest(t.String(8, { Min = 1 }))).never.toBe(digest(t.String(8, { Min = 2 })))
		expect(digest(t.Array(t.U8, 4, { Min = 1 }))).never.toBe(digest(t.Array(t.U8, 4)))
		expect(digest(t.Set(t.U8, 4, { Min = 1 }))).never.toBe(digest(t.Set(t.U8, 4)))
		expect(digest(t.Buffer(4, { Min = 4 }))).never.toBe(digest(t.Buffer(4)))
		expect(Canon.Text(t.String(8))).toBe("string(8)")
		expect(Canon.Text(t.String(8, { Min = 1, NoRichText = true }))).toBe("string(8,min1,norichtext)")
		expect(Canon.Text(t.Array(t.U8, 4, { Min = 2 }))).toBe("array(u8,4,min2)")
		expect(Canon.Text(t.Map(t.U8, t.Bool, 4, { Min = 1 }))).toBe("map(u8,bool,4,min1)")
		expect(Canon.Text(t.Set(t.U8, 4, { Min = 1 }))).toBe("set(u8,4,min1)")
		expect(Canon.Text(t.Buffer(32, { Min = 32 }))).toBe("buffer(32,min32)")
		expect(Validate.Describe(t.String(8, { Min = 1 }))).toBe("t.String(8, { Min = 1 })")
		expect(Validate.Describe(t.String(nil, { Min = 1 }))).toBe("t.String(256, { Min = 1 })")
		expect(Validate.Describe(t.Array(t.U8, nil, { Min = 1 }))).toBe("t.Array(t.U8, 256, { Min = 1 })")
		expect(Validate.Describe(t.Set(t.U8))).toBe("t.Set(t.U8)")
	end)

	it("refuses a send below it, with the reason", function()
		expect(explain(t.String(8, { Min = 1 }), "")).toBe(
			"data: expected string of at least 1 byte (t.String), got 0 bytes"
		)
		expect(explain(t.Buffer(4, { Min = 4 }), buffer.create(3))).toBe(
			"data: expected buffer of at least 4 bytes (t.Buffer), got 3 bytes"
		)
		expect(explain(t.Array(t.U8, 4, { Min = 2 }), { 1 })).toBe(
			"data: expected at least 2 items (t.Array), got 1 item"
		)
		expect(explain(t.Map(t.U8, t.U8, 4, { Min = 1 }), {})).toBe(
			"data: expected at least 1 entry (t.Map), got 0 entries"
		)
		expect(explain(t.Set(t.U8, 4, { Min = 2 }), { [3] = true })).toBe(
			"data: expected at least 2 keys (t.Set), got 1 key"
		)
		expect(explain({ name = t.String(8, { Min = 1 }) }, { name = "" })).toBe(
			"data.name: expected string of at least 1 byte (t.String), got 0 bytes"
		)
		expect(sends(t.String(8, { Min = 1 }), "")).toBe(false)
		expect(sends(t.String(8, { Min = 1 }), "a")).toBe(true)
		expect(sends(t.Buffer(4, { Min = 4 }), buffer.create(3))).toBe(false)
		expect(sends(t.Buffer(4, { Min = 4 }), buffer.create(4))).toBe(true)
		expect(sends(t.Array(t.U8, 4, { Min = 2 }), { 1 })).toBe(false)
		expect(sends(t.Array(t.U8, 4, { Min = 2 }), { 1, 2 })).toBe(true)
		expect(sends(t.Array(t.Bool, 9, { Min = 9 }), table.create(8, true))).toBe(false)
		expect(sends(t.Map(t.U8, t.U8, 4, { Min = 1 }), {})).toBe(false)
		expect(sends(t.Map(t.U8, t.U8, 4, { Min = 1 }), { [1] = 2 })).toBe(true)
		expect(sends(t.Set(t.U8, 4, { Min = 2 }), { [3] = true })).toBe(false)
		local row = { id = t.U8, name = t.String(8, { Min = 1 }), tag = t.Optional(t.String(4, { Min = 2 })) }
		expect(sends(row, { id = 1, name = "" })).toBe(false)
		expect(sends(row, { id = 1, name = "a", tag = "x" })).toBe(false)
		expect(sends(row, { id = 1, name = "a", tag = "xy" })).toBe(true)
		expect(sends(row, { id = 1, name = "a" })).toBe(true)
		local rows = t.Array(row, 8)
		expect(sends(rows, { { id = 1, name = "a" }, { id = 2, name = "" } })).toBe(false)
		expect(sends(rows, { { id = 1, name = "a" }, { id = 2, name = "b", tag = "x" } })).toBe(false)
		expect(sends(rows, { { id = 1, name = "a" }, { id = 2, name = "b", tag = "xy" } })).toBe(true)
	end)

	it("does not send a list of booleans past its maximum, nor a text for one", function()
		expect(sends(t.Array(t.Bool, 9), table.create(9, true))).toBe(true)
		expect(sends(t.Array(t.Bool, 9), table.create(10, true))).toBe(false)
		expect(sends(t.Array(t.Bool, 9), "")).toBe(false)
	end)

	it("drops a client's value below it as Range, reading the rest of the body", function()
		expect((received(t.String(8, { Min = 1 }), "00"))).toBe(S.Range)
		expect(select(2, received(t.String(8, { Min = 1 }), "01 61"))).toBe("a")
		expect((received(t.Buffer(4, { Min = 4 }), "03 00 00 00"))).toBe(S.Range)
		expect((received(t.Array(t.U8, 4, { Min = 2 }), "01 05"))).toBe(S.Range)
		expect((received(t.Array(t.Bool, 4, { Min = 2 }), "01 01"))).toBe(S.Range)
		expect((received(t.Array(t.Optional(t.U8), 4, { Min = 2 }), "01 01 05"))).toBe(S.Range)
		expect((received(t.Map(t.U8, t.U8, 4, { Min = 1 }), "00"))).toBe(S.Range)
		expect((received(t.Set(t.U8, 4, { Min = 2 }), "01 03"))).toBe(S.Range)
		expect(select(2, received(t.Set(t.U8, 4, { Min = 2 }), "02 03 04"))).toEqual({ [3] = true, [4] = true })
		-- A field follows the bounded string so the reader has to find the next field,
		-- both in one struct and in an array of structs.
		local row = { a = t.String(8, { Min = 1 }), b = t.U8 }
		expect((received(row, "00 07"))).toBe(S.Range)
		expect(select(2, received(row, "01 61 07"))).toEqual({ a = "a", b = 7 })
		expect((received(t.Array(row, 4), "02 01 61 07 00 08"))).toBe(S.Range)
		expect(select(2, received(t.Array(row, 4), "01 01 61 07"))).toEqual({ { a = "a", b = 7 } })
		expect(H.Const.StatusViolation[S.Range]).toBe("Range")
	end)

	it("leaves a schema with a Min without a zero value, and a delta value refuses a Set below it", function()
		expect(Zero.Missing(t.String(8, { Min = 1 }))).never.toBeNil()
		expect(Zero.Missing(t.Array(t.U8, 4, { Min = 1 }))).never.toBeNil()
		expect(Zero.Missing(t.Struct({ a = t.Map(t.U8, t.U8, 4, { Min = 1 }) }))).never.toBeNil()
		expect(Zero.Missing(t.String(8))).toBeNil()
		local scratch = Writer.NewStream()
		local list = Delta.Plan(t.Array({ id = t.U8, hp = t.U8 }, 8, { Min = 1 }), "BoundsList")
		expect(Delta.Image(list, {}, scratch)).toBeNil()
		expect(Delta.Image(list, { { id = 1, hp = 2 } }, scratch)).never.toBeNil()
		local bag = Delta.Plan(t.Map(t.U8, { n = t.U8 }, 8, { Min = 1 }), "BoundsBag")
		expect(Delta.Image(bag, {}, scratch)).toBeNil()
		expect(Delta.Image(bag, { [1] = { n = 1 } }, scratch)).never.toBeNil()
		-- Integration/ValuePatch covers a Patch below the minimum.
	end)
end)

describe("t.Refine", function()
	local function nonEmpty(s: string): boolean
		return #s > 0
	end
	local Name = t.Refine(t.String(16), function(s)
		return string.lower(s) ~= "admin"
	end, "a name other than admin")

	it("is the inner schema on the wire, described as a refinement", function()
		expect(H.Hex((H.Encode(H.Codec(Name), "ann")))).toBe(H.Hex((H.Encode(H.Codec(t.String(16)), "ann"))))
		expect(Validate.Describe(Name)).toBe("t.Refine(t.String(16))")
		expect(Canon.Text(Name)).toBe("refine(string(16))")
		expect(Canon.Text(t.Wrap(t.String(16), tostring, tostring))).toBe("wrap(string(16))")
		expect(function()
			t.Refine(t.U8, "positive")
		end).toThrow("Signet: t.Refine expects (inner, check, what?) with a check function, got string")
		expect(function()
			t.Refine(t.U8, nonEmpty, 5)
		end).toThrow("Signet: t.Refine expects a string or nil for what, got number")
	end)

	it("refuses a send its check refuses, after the inner schema's checks", function()
		expect(explain(Name, "Admin")).toBe('data: expected a name other than admin (t.Refine), got "Admin"')
		expect(explain(Name, 5)).toBe("data: expected string (t.String), got 5")
		expect(explain(Name, "ann")).toBeNil()
		expect(sends(Name, "Admin")).toBe(false)
		expect(sends(Name, "ann")).toBe(true)
		local plain = t.Refine(t.String(4), nonEmpty)
		expect(explain(plain, "")).toBe('data: expected a value its check accepts (t.Refine), got ""')
		local Point = t.Refine({ x = t.I16, y = t.I16 }, function(p)
			return math.abs(p.x) <= 100 and math.abs(p.y) <= 100
		end, "a point on the map")
		expect(explain({ at = Point }, { at = { x = 500, y = 0 } })).toBe(
			"data.at: expected a point on the map (t.Refine), got a table with 2 entries"
		)
		expect(sends(t.Array(Point, 4), { { x = 1, y = 2 }, { x = 1, y = 200 } })).toBe(false)
	end)

	it("runs the check only on a value its inner schema has written", function()
		local seen = 0
		local Point = t.Refine({ x = t.U8, y = t.U8 }, function(p)
			seen += 1
			return p.x + p.y <= 10
		end, "a point with x + y <= 10")
		local codec = H.Codec(Point, "C2S")
		expect((select(3, H.Encode(codec, { x = 300, y = 1 })))).toBe(S.EncodeFail)
		expect((select(3, H.Encode(codec, { x = "bad", y = 1 })))).never.toBeNil()
		expect((select(3, H.Encode(codec, nil)))).never.toBeNil()
		expect(seen).toBe(0)
		expect((select(3, H.Encode(codec, { x = 8, y = 8 })))).toBe("throw")
		expect(seen).toBe(1)
		expect((H.RoundTrip(codec, { x = 3, y = 4 }))).toEqual({ x = 3, y = 4 })
		expect(seen).toBe(3)
	end)

	it("drops a client's value its check refuses as CustomInvalid, with no zero value when the zero fails", function()
		expect((received(Name, "05 61 64 6d 69 6e"))).toBe(S.CustomInvalid)
		expect(select(2, received(Name, "03 61 6e 6e"))).toBe("ann")
		expect(H.Const.StatusViolation[S.CustomInvalid]).toBe("Range")
		expect(Zero.Missing(t.Refine(t.String(8), nonEmpty))).never.toBeNil()
		expect(Zero.Missing(Name)).toBeNil()
	end)
end)
