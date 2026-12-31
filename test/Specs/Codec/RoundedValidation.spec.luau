--!nonstrict
-- These cases check how rounding and conversion affect keys and validation errors.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Zero = require(Signet.Codec.Zero)
local Validate = require(Signet.Codec.Validate)
local H = require(script.Parent.CodecHelper)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function collect()
	for _ = 1, 5 do
		local weak = setmetatable({}, { __mode = "k" })
		weak[{}] = true
		local spins = 0
		while next(weak) ~= nil do
			local _ = table.create(32)
			spins += 1
			assert(spins < 5000000, "the collector never ran")
		end
	end
end

describe("rounded keys and validation", function()
	it("checks the numeric branch of an Either without treating strings as numbers", function()
		local schema = t.Set(t.Either(t.String(3), t.F16), 8)
		local data = { [-1e-10] = true, [1e-10] = true }
		expect((pcall(Net.Encode, schema, data))).toBe(false)
		expect(Validate.Default(schema, data, "default")).never.toBeNil()
		local distinct = { a = true, b = true, [0] = true, [1] = true }
		expect(Net.Decode(schema, Net.Encode(schema, distinct)).Value).toEqual(distinct)
	end)

	it("does not pass an unverified nested Wrap to a refinement while explaining a conversion failure", function()
		local calls, converted = 0, 0
		local box = t.Wrap(t.U8, function()
			converted += 1
			error("not a box", 0)
		end, function(v)
			return v
		end)
		local schema = t.Refine({ box = box }, function()
			calls += 1
			return false
		end, "a special box")
		local ok, err = pcall(Net.Encode, schema, { box = false })
		expect(ok).toBe(false)
		expect(converted).toBe(1)
		expect(calls).toBe(0)
		expect(tostring(err)).toContain("not a box")
	end)

	it("keeps a refined scalar's signed zero rule", function()
		local key = t.Refine(
			t.Refine(t.F16, function()
				return true
			end),
			function()
				return true
			end
		)
		expect((pcall(Net.Encode, t.Set(key, 4), { [-1e-10] = true, [1e-10] = true }))).toBe(false)
	end)

	it("refuses two keys that a refined scalar writes identically", function()
		local key = t.Refine(t.F16, function()
			return true
		end)
		local schema = t.Map(key, t.U8, 8)
		local ok, bytes = pcall(Net.Encode, schema, { [1] = 23, [1.0001] = 54 })
		if ok then
			expect(Net.Decode(schema, bytes).Ok).toBe(true)
		end
		expect(ok).toBe(false)
	end)

	it("does not call an outer check on the rejected map during Net.Encode diagnostics", function()
		local calls = 0
		local schema = t.Refine(t.Map(t.F16, t.U8, 8), function()
			calls += 1
			return true
		end)
		expect((pcall(Net.Encode, schema, { [1] = 23, [1.0001] = 54 }))).toBe(false)
		expect(calls).toBe(0)
	end)

	it("rejects a map Default with two keys the writer refuses", function()
		local schema = t.Map(t.F16, t.U8, 8)
		local value = { [1] = 23, [1.0001] = 54 }
		expect((pcall(Net.Encode, schema, value))).toBe(false)
		expect(Validate.Default(schema, value, "default")).never.toBeNil()
	end)

	it("catches duplicate keys at Net.Define, before server registration", function()
		local schema = t.Map(t.F16, t.U8, 8)
		local value = { [1] = 23, [1.0001] = 54 }
		local ok = pcall(Net.Define, "ReviewRounded", { V = Net.Value(schema, { Default = value }) })
		expect(ok).toBe(false)
	end)

	it("uses the same rules as scalar writers in defaults and diagnostics", function()
		for _, case in
			{
				{ t.F16, -1e-10, 1e-10 },
				{ t.F24, -1e-30, 1e-30 },
				{ t.F32, 1, 1 + 1e-10 },
				{ t.Raw.F32, -1e-50, 1e-50 },
				{ t.Float(0, 5), 1, 1 + 1e-10 },
				{ t.Float(0, 5, 2), 4.7, 5 },
				{ t.Clamp(t.Float(0, 5, 2)), 5, 7 },
				{ t.Angle, 1, 1 + 1e-10 },
				{ t.Timestamp, 1, 1.0001 },
			}
		do
			local schema = t.Set(case[1], 8)
			local value = { [case[2]] = true, [case[3]] = true }
			local codec = H.Codec(schema)
			expect((select(3, H.Encode(codec, value)))).toBe(H.Status.EncodeFail)
			expect(codec.Explain(value)).never.toBeNil()
			expect(Validate.Default(schema, value, "default")).never.toBeNil()
			expect(Validate.Default(schema, { [0] = true, [2] = true }, "default")).toBeNil()
		end
	end)
end)

describe("vector defaults", function()
	for _, kind in { "Vector3", "Vector2", "CFrame" } do
		it(kind .. " chooses a value the component can write", function()
			for _, comp in { t.Float(0.7, 1), t.Float(0.7, 1, 0.1), t.Int(16777217, 16777220) } do
				local schema = if kind == "CFrame" then t.CFrame({ Position = comp }) else t[kind](comp)
				local ok, value = Zero.Of(schema)
				expect(ok).toBe(true)
				local _, _, st = H.Encode(H.Codec(schema), value)
				expect(st).toBeNil()
			end
		end)
	end

	it("starts a clamped default where the wire would put zero, for either spelling", function()
		for _, comp in { t.Clamp(t.Float(5, 6)), t.Float(5, 6, nil, { Clamp = true }) } do
			local ok, v = Zero.Of(t.Vector3(comp))
			expect(ok).toBe(true)
			expect(v.X).toBe(5)
		end
	end)

	it("reports when a vector's interval contains no representable coordinate", function()
		local schema = t.Vector3(t.Int(16777217, 16777217))
		expect(Zero.Missing(schema)).toBe(schema)
	end)
end)

describe("normalization after a failure or a nested call", function()
	it("does not retain an invalid schema while waiting for the next call", function()
		local refs = setmetatable({}, { __mode = "v" })
		local function bad()
			local schema = {}
			schema.loop = schema
			refs.schema = schema
			assert(not pcall(Net.Encode, schema, {}), "cyclic schema accepted")
		end
		bad()
		collect()
		expect(refs.schema == nil).toBe(true)
	end)

	it("keeps the active set when an iterator uses a different schema", function()
		local count = 0
		local schema = {}
		setmetatable(schema, {
			__iter = function(self)
				count += 1
				assert(count < 5, "missed the cycle")
				Net.Encode(t.U8, 42)
				return next, { loop = self }
			end,
		})
		local ok, err = pcall(Net.Encode, schema, {})
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("this schema table contains itself")
	end)
end)

local function oneByte(write)
	return t.Custom({
		Id = "ReviewOneByte",
		MinSize = 1,
		MaxSize = 1,
		Write = write,
		Read = function(b, c)
			return buffer.readu8(b, c), 1
		end,
	})
end

describe("standalone streams", function()
	it("preserves order when a yielding converter returns after another encode", function()
		local schema = t.Struct({
			a = t.String(8),
			b = t.Wrap(t.U8, function(v)
				coroutine.yield()
				return v
			end, function(v)
				return v
			end),
		})
		local thread = coroutine.create(function()
			return Net.Encode(schema, { a = "before", b = 8 })
		end)
		expect((coroutine.resume(thread))).toBe(true)
		expect(coroutine.status(thread)).toBe("suspended")
		Net.Encode(t.String(10), "other")
		local ok, bytes = coroutine.resume(thread)
		expect(ok).toBe(true)
		expect(Net.Decode(schema, bytes).Value).toEqual({ a = "before", b = 8 })
	end)

	it("does not share the writer buffer with an unrelated save", function()
		local held
		local schema = oneByte(function(b, c, v)
			buffer.writeu8(b, c, v)
			held = b
			return 1
		end)
		Net.Encode(schema, 42)
		Net.Encode(t.U8, 77)
		expect(buffer.readu8(held, 0)).toBe(42)
	end)

	it("does not carry an unrelated byte into a custom codec's padding bits", function()
		local schema = oneByte(function(b, c, v)
			(buffer :: any).writebits(b, 8 * c, 1, v)
			return 1
		end)
		Net.Encode(t.U8, 254)
		expect(buffer.readu8(Net.Encode(schema, 1), 5)).toBe(1)
	end)

	it("releases a stream grown past KEEP if the coroutine is closed", function()
		local refs = setmetatable({}, { __mode = "v" })
		local schema = t.Struct({
			a = t.String(20000),
			b = oneByte(function(b)
				refs.buf = b
				coroutine.yield()
				return 1
			end),
		})
		Net.Encode(t.U8, 7)
		local function abandon()
			local thread = coroutine.create(function()
				Net.Encode(schema, { a = string.rep("a", 20000), b = 1 })
			end)
			assert(coroutine.resume(thread))
			assert(coroutine.status(thread) == "suspended", "expected a suspended converter")
			assert(buffer.len(refs.buf) > 4096, "stream should have grown beyond KEEP")
			assert(coroutine.close(thread))
		end
		abandon()
		Net.Encode(t.U8, 8)
		collect()
		expect(refs.buf == nil).toBe(true)
	end)

	it("resumes pooling after a caller closes a yielding wrap", function()
		local schema = t.Wrap(t.U8, function(v)
			coroutine.yield()
			return v
		end, function(v)
			return v
		end)
		Net.Encode(t.U8, 1)
		local thread = coroutine.create(function()
			Net.Encode(schema, 2)
		end)
		assert(coroutine.resume(thread))
		assert(coroutine.status(thread) == "suspended", "expected a suspended converter")
		assert(coroutine.close(thread))
		Net.Encode(t.U8, 3)
		local calls, new = 0, H.Writer.NewStream
		H.Writer.NewStream = function(...)
			calls += 1
			return new(...)
		end
		local ok, err = pcall(Net.Encode, t.U8, 4)
		H.Writer.NewStream = new
		assert(ok, err)
		expect(calls).toBe(0)
	end)
end)
