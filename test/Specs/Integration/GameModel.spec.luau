--!nonstrict
-- GameModel checks random games against the guide's promises. For a longer run use the
-- following command.
-- lune run lune/play-games -- --games=2000 --seed=1000 --shrink
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Games = require(script.Parent.Games)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local BATCHES, EACH = 5, 20

describe("random games keep every promise of the guide", function()
	for batch = 1, BATCHES do
		local first = (batch - 1) * EACH + 1
		it(`games {first} to {first + EACH - 1}`, function()
			local broken, heard = {}, 0
			for seed = first, first + EACH - 1 do
				local result = Games.Play(Games.Make(seed))
				for _, one in result.Broken do
					table.insert(
						broken,
						`{one.Promise}: {one.Detail} (lune run lune/play-games -- --only={seed} --shrink)`
					)
				end
				for what, count in result.Counts do
					if string.find(what, "^heard") then
						heard += count
					end
				end
			end
			expect(broken).toEqual({})
			expect(heard).toBeGreaterThan(20 * EACH)
		end, 60000)
	end
end)
