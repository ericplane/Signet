--!nonstrict
-- Net.Encode and Net.Decode keep nothing of a schema the game has let go.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

-- Runs the collector until a fresh weak entry has gone, six times over.
local function collect()
	for _ = 1, 6 do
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

local function count(map: { [any]: any }): number
	local n = 0
	for _ in map do
		n += 1
	end
	return n
end

describe("a standalone schema the game dropped", function()
	it("is collected, with its compiled codec", function()
		local used = setmetatable({}, { __mode = "k" })
		local unused = setmetatable({}, { __mode = "k" })
		for n = 1, 64 do
			local schema = t.Struct({ score = t.U16 })
			used[schema] = n
			unused[t.Struct({ score = t.U16 })] = n
			local bytes = Net.Encode(schema, { score = n })
			assert(Net.Decode(schema, bytes).Value.score == n, "the value did not come back")
		end
		collect()
		expect(count(unused)).toBe(0)
		expect(count(used)).toBe(0)
	end)

	it("still reads and writes with a schema the game kept across collections", function()
		local schema = t.Struct({ score = t.U16 })
		local bytes = Net.Encode(schema, { score = 7 })
		collect()
		expect(Net.Decode(schema, bytes).Value).toEqual({ score = 7 })
		expect(buffer.tostring(Net.Encode(schema, { score = 7 }))).toBe(buffer.tostring(bytes))
	end)
end)
