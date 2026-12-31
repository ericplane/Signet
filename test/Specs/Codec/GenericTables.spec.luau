--!nonstrict
--#selene: allow(mixed_table) -- t.Unknown carries mixed tables: they are the subject here
-- The generic codec copies the entries yielded by iteration. It must not invoke proxy
-- indexing or length methods.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)
local Validate = require(H.Signet.Codec.Validate)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local S = H.Status

local RUNAWAY = 100000

local function counter(): (() -> (), () -> number)
	local calls = 0
	return function()
		calls += 1
		if calls > RUNAWAY then
			error("metamethod probe ran away")
		end
	end, function()
		return calls
	end
end

-- Without __iter, iteration must still ignore the default supplied by __index and the
-- false length from __len.
local function defaulted(raw: { [any]: any }): ({ [any]: any }, () -> number)
	local count, calls = counter()
	return setmetatable(raw, {
		__index = function()
			count()
			return 0
		end,
		__len = function()
			count()
			return math.huge
		end,
	}),
		calls
end

-- The read-only view has no raw entries. Reads go through __index and iteration goes
-- through __iter.
local function readOnly(data: { [any]: any }): ({ [any]: any }, () -> number)
	local count, calls = counter()
	return setmetatable({}, {
		__index = function(_, key)
			count()
			return data[key]
		end,
		__iter = function()
			count()
			return next, data
		end,
		__len = function()
			count()
			return #data
		end,
		__newindex = function()
			error("read-only")
		end,
	}),
		calls
end

-- On pass i, __iter yields the key and value pairs in walks[i]. Once the script runs
-- out, every later pass is endless.
local function scripted(walks: { { { any } } }): ({ [any]: any }, () -> number)
	local count, calls = counter()
	local runs = 0
	return setmetatable({}, {
		__iter = function()
			runs += 1
			local walk = walks[runs]
			local i = 0
			return function()
				count()
				i += 1
				if walk == nil then
					return i, true
				end
				local entry = walk[i]
				if entry == nil then
					return nil
				end
				return entry[1], entry[2]
			end
		end,
	}),
		function()
			return runs
		end,
		calls
end

describe("t.Unknown sends a table with a metatable as its iteration yields it", function()
	it("a default-value table sends its entries; __index and __len never run", function()
		local value, calls = defaulted({ 1, 2, x = 3, nested = { 4 } })
		local out = H.RoundTrip(H.Codec(t.Unknown(256)), value)
		expect(calls()).toBe(0)
		expect(getmetatable(out)).toBeNil()
		expect(H.DeepEqual(out, { 1, 2, x = 3, nested = { 4 } })).toBe(true)
		local inner, innerCalls = defaulted({ "a", "b" })
		local outer, outerCalls = defaulted({ inner, k = inner })
		expect(H.DeepEqual(H.RoundTrip(H.Codec(t.Unknown(256)), outer), { { "a", "b" }, k = { "a", "b" } })).toBe(true)
		expect(innerCalls() + outerCalls()).toBe(0)
	end)

	it("a strict table (an __index that raises on a miss) sends its entries", function()
		local strict = setmetatable({ a = 1, b = { 2 } }, {
			__index = function(_, key)
				error(`no field {tostring(key)}`)
			end,
		})
		expect(H.DeepEqual(H.RoundTrip(H.Codec(t.Unknown(64)), strict), { a = 1, b = { 2 } })).toBe(true)
	end)

	it("a read-only proxy with an __iter sends its data, nested or not", function()
		local codec = H.Codec(t.Unknown(256))
		local list = readOnly({ 10, 20, 30 })
		expect(H.DeepEqual(H.RoundTrip(codec, list), { 10, 20, 30 })).toBe(true)
		local record, recordCalls = readOnly({ score = 5 })
		expect(H.DeepEqual(H.RoundTrip(codec, record), { score = 5 })).toBe(true)
		expect(recordCalls()).toBe(1)
		local mixed = readOnly({ "a", tag = readOnly({ 1, 2, deep = true }) })
		expect(H.DeepEqual(H.RoundTrip(codec, { mixed, n = 1 }), { { "a", tag = { 1, 2, deep = true } }, n = 1 })).toBe(
			true
		)
	end)

	it("a proxy without an __iter sends its raw entries, as `for k, v in value` would see them", function()
		local count, calls = counter()
		local data = { 1, 2, 3 }
		local proxy = setmetatable({ own = true }, {
			__index = function(_, key)
				count()
				return data[key]
			end,
		})
		expect(H.DeepEqual(H.RoundTrip(H.Codec(t.Unknown(64)), proxy), { own = true })).toBe(true)
		expect(calls()).toBe(0)
	end)

	it("a stateful __iter is walked once, so the count always matches the entries", function()
		local value, runs = scripted({ { { "a", 1 } }, { { "a", 1 }, { "b", 2 } } })
		local out = H.RoundTrip(H.Codec(t.Unknown(64)), value)
		expect(H.DeepEqual(out, { a = 1 })).toBe(true)
		expect(runs()).toBe(1)
	end)

	it("duplicate keys and nil values from an __iter collapse as table assignment would", function()
		local value = scripted({ { { "a", 1 }, { "a", 2 }, { "b", nil }, { 1, "x" } } })
		local out = H.RoundTrip(H.Codec(t.Unknown(64)), value)
		expect(H.DeepEqual(out, { "x", a = 2 })).toBe(true)
	end)

	it("an __iter that never ends or yields a NaN key fails the encode within the budget", function()
		local codec = H.Codec(t.Unknown(4096))
		local endless, _, calls = scripted({})
		local _, _, status = H.Encode(codec, endless)
		expect(status).toBe(S.EncodeFail)
		-- The generic budget allows 262,144 bytes. The table costs 64 bytes and each
		-- slot takes another 16.
		expect(calls()).toBeLessThan(16385)
		local nested = scripted({})
		local _, _, nestedStatus = H.Encode(codec, { 1, { inner = nested } })
		expect(nestedStatus).toBe(S.EncodeFail)
		local nan = scripted({ { { 0 / 0, 1 } } })
		local _, _, nanStatus = H.Encode(codec, nan)
		expect(nanStatus).toBe(S.EncodeFail)
	end)

	it("a huge plain array or map is refused within the generic budget, without walking all of it", function()
		local codec = H.Codec(t.Unknown(4096))
		local array = table.create(2000000, true)
		local started = os.clock()
		local _, _, status = H.Encode(codec, array)
		expect(status).toBe(S.EncodeFail)
		local map = {}
		for i = 1, 200000 do
			map["k" .. i] = i
		end
		local _, _, mapStatus = H.Encode(codec, map)
		expect(mapStatus).toBe(S.EncodeFail)
		-- At 16 bytes per slot and 64 bytes per key, the 262,144-byte budget stops each
		-- pass within 16,384 entries.
		expect(os.clock() - started).toBeLessThan(1)
	end)

	it("Validate.Default sizes tables as the encoder reads them; Explain never runs a metamethod", function()
		local node = H.Node.Normalize(t.Unknown(64), "Test.X")
		local value, calls = defaulted({ 1, 2, 3 })
		expect(Validate.Explain(node, value, "Test.X", "S2C")).toBeNil()
		expect(Validate.Default(node, value, "Test.X")).toBeNil()
		expect(Validate.Explain(node, { inner = value }, "Test.X", "S2C")).toBeNil()
		expect(calls()).toBe(0)
		expect(Validate.Explain(node, table.create(2000000, true), "Test.X", "S2C")).never.toBeNil()
		-- Default follows the proxy's __iter up to its limit. Explain must report the
		-- value without calling __iter.
		local proxy, proxyCalls = readOnly({ score = 5 })
		expect(Validate.Default(node, proxy, "Test.X")).toBeNil()
		expect(proxyCalls()).toBe(1)
		expect(Validate.Explain(node, { proxy }, "Test.X", "S2C")).never.toBeNil()
		expect(proxyCalls()).toBe(1)
		-- A decoy __metatable hides __iter from getmetatable. Explain must still read
		-- only raw entries.
		local hidden, hiddenCalls = readOnly({ score = 5 })
		local meta = getmetatable(hidden :: any)
		meta.__metatable = {}
		Validate.Explain(node, { hidden }, "Test.X", "S2C")
		expect(hiddenCalls()).toBe(0)
		local endless, _, endlessCalls = scripted({})
		expect(Validate.Default(node, endless, "Test.X")).never.toBeNil()
		expect(endlessCalls()).toBeLessThan(100)
	end)
end)
