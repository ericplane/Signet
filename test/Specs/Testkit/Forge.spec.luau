--!nonstrict
-- Forge skips validation so tests can encode invalid values
-- in the ordinary wire layout.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local net = { _Internal = { Codec = Fakes.Codec(), FakePlayers = setmetatable({}, { __mode = "k" }) } }

-- Plain tables with the fields of Core/Shapes.SchemaNode stand in for schema nodes.
local function n(kind, fields)
	local node = fields or {}
	node.Kind = kind
	return node
end
local function struct(fields)
	local order = {}
	for key in fields do
		table.insert(order, key)
	end
	table.sort(order)
	return n("Struct", { Fields = fields, FieldOrder = order })
end
local U8, U16, F32, Bool = n("U8"), n("U16"), n("F32"), n("Bool")

local function hex(b: buffer, len: number): string
	local parts = {}
	for i = 0, len - 1 do
		parts[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(parts, " ")
end

local function encodeWithRefs(schema, ...)
	local b, len, refs = Forge.Encode(net, schema, false, "C2S", ...)
	return hex(b, len), refs
end

local function encode(schema, ...): string
	return (encodeWithRefs(schema, ...))
end
local function encodeTuple(args, ...)
	local b, len = Forge.Encode(net, args, true, "C2S", ...)
	return hex(b, len)
end

local function part(name, className, parentName)
	return { Name = name, ClassName = className, Parent = { Name = parentName } }
end

describe("layout", function()
	it("writes a struct header, sorted fields and a C2S binding tag", function()
		local Hit = struct({ target = n("Instance", { ClassName = "BasePart" }), damage = U16, crit = Bool })
		local target = part("Head", "Part", "Dummy")
		local bytes, refs = encodeWithRefs(Hit, { target = target, damage = 25, crit = true })
		local tag = net._Internal.Codec.Refs.BindTag(target)
		expect(bytes).toBe(string.format("01 19 00 %02x %02x", tag % 256, tag // 256))
		expect(refs).toEqual({ target })
	end)

	it("writes no binding tag server->client and none for t.Ref with Bind = false", function()
		local schema = struct({
			a = n("Instance", { ClassName = "Part" }),
			b = n("Ref", { ClassName = "Tool", Policy = { Bind = false } }),
		})
		local a, b = part("A", "Part", "W"), part("B", "Tool", "W")
		local body, len, refs = Forge.Encode(net, schema, false, "S2C", { a = a, b = b })
		expect(len).toBe(0)
		expect(buffer.len(body) >= 0).toBe(true)
		expect(refs).toEqual({ a, b })
		local c2s = encode(schema, { a = a, b = b })
		-- A 2-byte tag takes 5 characters in hex with a space between the bytes.
		expect(#c2s).toBe(5)
	end)

	it("puts a tuple's flags in one header, in argument order", function()
		local bytes = encodeTuple({ n("Vector3"), F32, Bool }, Vector3.new(0, 0, 0), 16, true)
		expect(bytes).toBe("01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 80 41")
	end)

	it("packs bools, presence bits, selectors and small tags in member order", function()
		local schema = struct({
			a = Bool,
			b = n("Optional", { Inner = U8 }),
			c = n("Enum", { Values = { "x", "y", "z" } }),
			d = n("Either", { A = U8, B = n("String", { MaxLength = 8 }) }),
		})
		-- Bit 0 holds a = 1 and bit 1 marks b present. Bits 2 and 3 hold tag 2 for c,
		-- and bit 4 selects B for d.
		expect(encode(schema, { a = true, b = 5, c = "z", d = "hi" })).toBe("1b 05 02 68 69")
		expect(encode(schema, { a = false, c = "x", d = 7 })).toBe("00 07")
	end)

	it("gives nested structs and flag values outside a scope their own header", function()
		local inner = struct({ on = Bool, v = U8 })
		local schema = struct({ inner = inner, list = n("Array", { Item = n("Optional", { Inner = Bool }) }) })
		-- The inner header 01 precedes v. The trailing nil leaves a list of length 1,
		-- so the count is 01, the presence bitmap is 0b01
		-- and the sole Bool has header 01.
		expect(encode(schema, { inner = { on = true, v = 9 }, list = { true, nil } })).toBe("01 09 01 01 01")
	end)

	it("packs arrays of bools as a bitmap", function()
		local schema = n("Array", { Item = Bool })
		expect(encode(schema, { true, false, true, true, false, false, false, false, true })).toBe("09 0d 01")
	end)

	it("writes results, variants and maps", function()
		local result = n("Result", { Ok = U8, Err = n("String", {}) })
		expect(encode(result, { Ok = true, Value = 7 })).toBe("01 07")
		expect(encode(result, { Ok = false, Error = "no" })).toBe("00 02 6e 6f")
		local variant = n("Variant", { Cases = { A = U8, B = U16 }, CaseOrder = { "A", "B" } })
		expect(encode(variant, { Type = "B", Value = 1 })).toBe("01 01 00")
		local map = n("Map", { Key = n("String", {}), Value = U8 })
		expect(encode(map, { k = 3 })).toBe("01 01 6b 03")
	end)

	it("applies t.Wrap's ToWire and looks through t.Clamp", function()
		local wrap = n("Wrap", {
			Inner = U8,
			ToWire = function(v)
				return v.Id
			end,
		})
		expect(encode(wrap, { Id = 42 })).toBe("2a")
		expect(encode(n("Clamp", { Inner = n("F16") }), 1)).toBe("00 3c")
	end)
end)

describe("validation off", function()
	it("writes out-of-range quantized floats as raw indexes (4 -> 5120 > 2048 steps)", function()
		local aim = n("Float", { Min = -1, Max = 1, Step = 1 / 1024 })
		expect(encode(aim, 4)).toBe("00 14")
	end)

	it("writes out-of-range t.Int values that fit the slot", function()
		expect(encode(n("Int", { Min = 1, Max = 9 }), 200)).toBe("c7")
		expect(encode(n("Int", { Min = 1, Max = 9 }), 256)).toBe("ff")
		expect(encode(n("Int", { Min = -5, Max = 300 }), 65530)).toBe("ff ff")
	end)

	it("names the value it was given, and what the slot holds, when a t.Int cannot carry it", function()
		for _, value in { 500, 257, 0, -3 } do
			expect(function()
				encode(struct({ qty = n("Int", { Min = 1, Max = 9 }) }), { qty = value })
			end).toThrow(`SignetTest: Forge: data.qty: {value} does not fit t.Int (its 1 B hold 1 to 256)`)
		end
		expect(function()
			encode(n("Int", { Min = -5, Max = 300 }), 65531)
		end).toThrow("65531 does not fit t.Int (its 2 B hold -5 to 65530)")
		expect(function()
			encode(n("Int", { Min = 1, Max = 9 }), 1.5)
		end).toThrow("1.5 does not fit t.Int (its 1 B hold 1 to 256)")
	end)

	it("throws when the value does not fit the field width at all", function()
		expect(function()
			encode(U8, 300)
		end).toThrow("SignetTest: Forge: data: 300 does not fit t.U8 (1 byte)")
		expect(function()
			encode(struct({ hp = U8 }), { hp = 1.5 })
		end).toThrow("data.hp")
		expect(function()
			encodeTuple({ U8, U16 }, 1, 70000)
		end).toThrow("argument 2")
	end)

	it("writes NaN and infinities as IEEE patterns", function()
		expect(encode(n("F16"), 0 / 0)).toBe("00 7e")
		expect(encode(n("F16"), math.huge)).toBe("00 7c")
		expect(encode(n("F16"), -math.huge)).toBe("00 fc")
		expect(encode(n("F16"), 1e9)).toBe("00 7c")
		expect(encode(F32, math.huge)).toBe("00 00 80 7f")
		expect(encode(n("F24"), 0 / 0)).toBe("00 00 7f")
	end)

	it("writes over-long strings and arrays with their real length", function()
		expect(encode(n("String", { MaxLength = 2 }), "abcd")).toBe("04 61 62 63 64")
		expect(encode(n("Array", { Item = U8, MaxLength = 1 }), { 1, 2, 3 })).toBe("03 01 02 03")
	end)

	it("writes a non-member as the first out-of-range tag when the width has room", function()
		local three = n("Enum", { Values = { "a", "b", "c" } })
		expect(encode(three, "zzz")).toBe("03")
		local four = n("Enum", { Values = { "a", "b", "c", "d" } })
		expect(function()
			encode(four, "zzz")
		end).toThrow("no spare value")
		local values = {}
		for i = 1, 20 do
			values[i] = "m" .. i
		end
		expect(encode(n("Enum", { Values = values }), "nope")).toBe("14")
	end)

	it("passes wrong Instance classes through with a matching binding tag", function()
		local schema = n("Instance", { ClassName = "BasePart" })
		local wrong = part("Script", "Script", "Workspace")
		local bytes, refs = encodeWithRefs(schema, wrong)
		expect(#bytes).toBe(5)
		expect(refs[1]).toBe(wrong)
		expect(function()
			encode(schema, nil)
		end).toThrow("cannot be nil")
		-- A name cannot supply an Instance binding tag. The error should tell the
		-- caller what Forge accepts.
		expect(function()
			encode(struct({ target = schema }), { target = "Head" })
		end).toThrow('SignetTest: Forge: data.target: "Head" does not fit t.Instance (expected an Instance')
		-- Without a tag, Forge can pass any value as the reference.
		local _, _, untagged = Forge.Encode(net, schema, false, "S2C", "Head")
		expect(untagged).toEqual({ "Head" })
		expect(select(2, encodeWithRefs(n("Ref", { ClassName = "Tool", Policy = { Bind = false } }), 5))).toEqual({ 5 })
	end)

	it("refuses t.Unknown and reports misuse clearly", function()
		expect(function()
			encode(n("Unknown", {}), 1)
		end).toThrow("sim.Inject")
		expect(function()
			Forge.Encode({}, U8, false, "C2S", 1)
		end).toThrow("_Internal.Codec")
		expect(function()
			Forge.Encode(net, U8, false, "Up", 1)
		end).toThrow("direction")
	end)
end)
