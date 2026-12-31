--!nonstrict
-- Keeping a long FireAllEach list as rows in Codec/Rows and Datagram.WriteRows must
-- match separate FireAll sends in frame bytes, timing, delivery order and counts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local CrowdGame = require(script.Parent.CrowdGame)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local track = Harness.Tracker()
afterEach(track.Cleanup)

local SEEDS = 4

local function compare(seed: number, mode: string, kind: string): number
	local singles = CrowdGame.Play(track, seed, mode, kind, false)
	track.Cleanup()
	local lists, taken, ran = CrowdGame.Play(track, seed, mode, kind, true, true)
	if kind == "warns" then
		expect(ran > 0).toBe(true)
	end
	track.Cleanup()
	for i = 1, math.max(#singles, #lists) do
		if singles[i] ~= lists[i] then
			local a, b = tostring(singles[i]), tostring(lists[i])
			error(
				`{kind} {seed}: line {i} of {#singles} and {#lists}\n{string.sub(a, 1, 400)}\n{string.sub(b, 1, 400)}`,
				0
			)
		end
	end
	return taken
end

describe("a list sent as rows", function()
	for k, kind in { "rich", "poor", "joins", "reloads", "warns" } do
		for _, mode in Harness.Modes do
			it(`leaves the frames of single sends in random games: {kind}, {mode}`, function()
				local taken = 0
				for seed = 1, SEEDS do
					taken += compare(1000 * k + seed, mode, kind)
				end
				-- This seed exposes how long leftover rows have waited.
				if kind == "poor" then
					taken += compare(72104, mode, kind)
				end
				expect(taken > 1000).toBe(true)
			end)
		end
	end
end)
