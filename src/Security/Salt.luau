--!native
--!optimize 2
--!strict
-- Salt permutes wire ids within the hot and cold pools. Registering new defines leaves
-- existing ids unchanged.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)

local bxor = bit32.bxor
local band = bit32.band
local extract = bit32.extract
local lshift = bit32.lshift
local rshift = bit32.rshift

local HOT_MIN = Const.Ids.HotMin
local HOT_MAX = Const.Ids.HotMax
local HOT_COUNT = Const.Ids.HotCount
local COLD_MIN = Const.Ids.ColdMin
local COLD_MAX = Const.Ids.ColdMax
local COLD_COUNT = Const.Ids.ColdCount
local MUL = Const.Ids.FeistelMul
local ROUNDS = Const.Ids.FeistelRounds

local HOT_BITS = 8
local COLD_BITS = 14

local Salt = {}

-- The product x * MUL stays below 2^32 so each round is exact across devices.
local function permute(keys: { number }, x: number, w: number): number
	local h = w // 2
	local mask = lshift(1, h) - 1
	local l: number = rshift(x, h)
	local r: number = band(x, mask)
	for i = 1, ROUNDS do
		local nextR = bxor(l, extract(bxor(keys[i], r * MUL), 7, h))
		l = r
		r = nextR
	end
	return bit32.bor(lshift(l, h), r)
end

-- Undo the rounds in reverse key order. The previous R is L' and the previous L is R'
-- xor F(L').
local function unpermute(keys: { number }, x: number, w: number): number
	local h = w // 2
	local mask = lshift(1, h) - 1
	local l: number = rshift(x, h)
	local r: number = band(x, mask)
	for i = ROUNDS, 1, -1 do
		local prevL = bxor(r, extract(bxor(keys[i], l * MUL), 7, h))
		r = l
		l = prevL
	end
	return bit32.bor(lshift(l, h), r)
end

Salt.Permute = permute
Salt.Unpermute = unpermute

--- Passes ids outside both pools through to the registry for rejection. Wire/Ids never
--- caches them.
function Salt.Salt(keys: { number }, id: number): number
	if id >= HOT_MIN and id <= HOT_MAX then
		local y = permute(keys, id - HOT_MIN, HOT_BITS)
		while y >= HOT_COUNT do
			y = permute(keys, y, HOT_BITS)
		end
		return y + HOT_MIN
	elseif id >= COLD_MIN and id <= COLD_MAX then
		local y = permute(keys, id - COLD_MIN, COLD_BITS)
		while y >= COLD_COUNT do
			y = permute(keys, y, COLD_BITS)
		end
		return y + COLD_MIN
	end
	return id
end

function Salt.Unsalt(keys: { number }, id: number): number
	if id >= HOT_MIN and id <= HOT_MAX then
		local y = unpermute(keys, id - HOT_MIN, HOT_BITS)
		while y >= HOT_COUNT do
			y = unpermute(keys, y, HOT_BITS)
		end
		return y + HOT_MIN
	elseif id >= COLD_MIN and id <= COLD_MAX then
		local y = unpermute(keys, id - COLD_MIN, COLD_BITS)
		while y >= COLD_COUNT do
			y = unpermute(keys, y, COLD_BITS)
		end
		return y + COLD_MIN
	end
	return id
end

function Salt.New(key16: buffer, known: { [number]: Shapes.MemberState }?): Shapes.SaltTables
	-- A short key is an internal error. Both peers must be able to reproduce the same
	-- permutation.
	assert(buffer.len(key16) >= 16, "Signet: Ids.New needs a 16-byte key")
	return {
		Identity = false,
		Keys = {
			buffer.readu32(key16, 0),
			buffer.readu32(key16, 4),
			buffer.readu32(key16, 8),
			buffer.readu32(key16, 12),
		},
		Enc = {},
		Dec = {},
		Known = known,
	}
end

return Salt
