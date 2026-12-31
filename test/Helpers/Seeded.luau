--!strict
-- Roblox may change the numbers that its Random draws from a seed. Specs that compare
-- with recorded bytes draw from the test kit's generator, which stays the same.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)

local Seeded = {}

--- Returns a generator with the two methods of Random that the specs use.
function Seeded.new(seed: number)
	local stream = Rng.New(seed)
	local self = {}
	function self.NextNumber(_self, min: number?, max: number?): number
		local low, high = min or 0, max or 1
		return low + (high - low) * Rng.Float(stream)
	end
	function self.NextInteger(_self, min: number, max: number): number
		return Rng.Int(stream, min, max)
	end
	return self
end

return Seeded
