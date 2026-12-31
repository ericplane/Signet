--!nonstrict
-- Jest suites share these host resets, checks for focused tests and matchers.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage:WaitForChild("DevPackages"):WaitForChild("JestGlobals"))
local expect, jest = JestGlobals.expect, JestGlobals.jest

-- Async fixtures need the real scheduler. Simulations control their own clocks.
jest.useRealTimers()
JestGlobals.beforeEach(function()
	jest.useRealTimers()
end)

-- Reset host state so specs cannot inherit another spec's players, clock or realm.
-- selene: allow(global_usage)
local host = (_G :: any).__SignetHost
if host ~= nil then
	JestGlobals.afterEach(function()
		host.ResetToggles()
	end)
	JestGlobals.afterAll(function()
		host.Reset()
	end)
end

-- Define names and the game's own network outlive a suite. Clear both so that the next
-- suite can reuse the names and does not find a second live copy of Signet.
JestGlobals.afterAll(function()
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	local signet = if packages then packages:FindFirstChild("Signet") else nil
	if signet == nil then
		return
	end
	local ok, Net = pcall(require, signet)
	local internal = if ok and type(Net) == "table" then Net._Internal else nil
	if internal ~= nil and internal.Define ~= nil then
		Net.Stop()
		internal.Define.Reset()
	end
end)

local function forbidFocus()
	error("Focused tests are forbidden: use SIGNET_SPECS or SIGNET_TEST_NAME to select tests", 2)
end
-- The aliases fit and fdescribe call the same tables. Guard the tables themselves so a
-- copy of JestGlobals cannot leave an alias usable.
for _, focused in { JestGlobals.it.only, JestGlobals.describe.only, JestGlobals.it.concurrent.only } do
	focused.each = forbidFocus
	focused.failing = forbidFocus
	setmetatable(focused, { __call = forbidFocus })
end

-- Invalid UTF-8 in an error message can hide the whole suite's results. Compare the
-- full payload, then report the first differing byte in printable hex.
local function sameBytes(received: buffer, expected: buffer, kind: string)
	local receivedLength, expectedLength = buffer.len(received), buffer.len(expected)
	local equal = buffer.tostring(received) == buffer.tostring(expected)
	return {
		pass = equal,
		message = function()
			if equal then
				return string.format("Expected %s to differ (%d bytes)", string.lower(kind), receivedLength)
			end
			local offset = math.min(receivedLength, expectedLength)
			for index = 0, offset - 1 do
				if buffer.readu8(received, index) ~= buffer.readu8(expected, index) then
					offset = index
					break
				end
			end
			local function byteAt(value, length)
				return if offset < length then string.format("0x%02X", buffer.readu8(value, offset)) else "<end>"
			end
			return string.format(
				"%s differ at byte offset %d: received %s, expected %s (lengths %d and %d)",
				kind,
				offset,
				byteAt(received, receivedLength),
				byteAt(expected, expectedLength),
				receivedLength,
				expectedLength
			)
		end,
	}
end

expect.extend({
	toEqualBuffer = function(_self, received, expected)
		assert(type(received) == "buffer" and type(expected) == "buffer", "toEqualBuffer expects two buffers")
		return sameBytes(received, expected, "Buffer contents")
	end,
	-- Records read from a stream arrive as byte strings.
	toEqualBytes = function(_self, received, expected)
		assert(type(received) == "string" and type(expected) == "string", "toEqualBytes expects two strings")
		return sameBytes(buffer.fromstring(received), buffer.fromstring(expected), "Byte strings")
	end,
	-- Hex strings with spaces such as "0a ff 10" must match "0aff10".
	toEqualHex = function(_self, received, expectedHex)
		assert(type(received) == "buffer", "toEqualHex expects a buffer")
		local clean = string.gsub(expectedHex, "%s", "")
		local parts = table.create(buffer.len(received))
		for index = 0, buffer.len(received) - 1 do
			parts[index + 1] = string.format("%02x", buffer.readu8(received, index))
		end
		local actual = table.concat(parts)
		local pass = actual == string.lower(clean)
		return {
			pass = pass,
			message = function()
				if pass then
					return "Expected bytes to differ from " .. clean
				end
				return string.format("Expected bytes %s\n     received %s", string.lower(clean), actual)
			end,
		}
	end,
	-- Codec tolerances include the boundary and measure absolute error. Jest's decimal
	-- precision matcher uses a different rule.
	toBeWithin = function(_self, received, expected, tolerance)
		local limit = if tolerance == nil then 1e-7 else tolerance
		assert(type(received) == "number" and type(expected) == "number", "toBeWithin expects two numbers")
		assert(type(limit) == "number" and limit >= 0 and limit < math.huge, "tolerance must be finite and nonnegative")
		return {
			pass = math.abs(received - expected) <= limit,
			message = function()
				return string.format(
					"Expected %s to be within %s of %s",
					tostring(received),
					tostring(limit),
					tostring(expected)
				)
			end,
		}
	end,
})

-- Each Jest expect() builds about 250 closures and two errors at a cost of a tenth of a
-- millisecond. Handle obvious matches here. Jest still decides failures, other matchers
-- and comparisons that need to inspect tables with metatables.
local function plainlyEqual(a: any, b: any, depth: number): boolean
	if rawequal(a, b) then
		-- Object.is distinguishes 0 from -0.
		return a ~= 0 or 1 / a == 1 / b
	elseif type(a) == "number" and type(b) == "number" then
		return a ~= a and b ~= b
	elseif type(a) ~= "table" or type(b) ~= "table" or depth > 20 then
		return false
	elseif getmetatable(a) ~= nil or getmetatable(b) ~= nil then
		return false
	end
	for key, value in a do
		if not plainlyEqual(value, b[key], depth + 1) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local callable = getmetatable(expect :: any)
if not callable.Quick then
	local full = callable.__call
	callable.Quick = true
	callable.__call = function(self, value: any, ...: any)
		if select("#", ...) > 0 then
			return full(self, value, ...)
		end
		return setmetatable({
			toBe = function(want: any)
				if type(value) == "table" and not rawequal(value, want) or not plainlyEqual(value, want, 0) then
					full(self, value).toBe(want)
				else
					expect.getState().assertionCalls += 1
				end
			end,
			toEqual = function(want: any)
				if not plainlyEqual(value, want, 0) then
					full(self, value).toEqual(want)
				else
					expect.getState().assertionCalls += 1
				end
			end,
		}, {
			__index = function(_, name)
				return full(self, value)[name]
			end,
		})
	end
end

return nil
