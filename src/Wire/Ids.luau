--!native
--!optimize 2
--!strict
-- Each session maps global member IDs to wire IDs and back. Unsalted sessions use the
-- identity mapping.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)

local HOT_MIN = Const.Ids.HotMin
local COLD_MAX = Const.Ids.ColdMax

local Ids = {}

local salt: (keys: { number }, id: number) -> number = nil :: any
local unsalt: (keys: { number }, id: number) -> number = nil :: any
CryptoLink.On(function(modules)
	salt = modules.Salt.Salt
	unsalt = modules.Salt.Unsalt
end)

function Ids.New(key16: buffer?, known: { [number]: Shapes.MemberState }?): Shapes.SaltTables
	if key16 == nil then
		return { Identity = true, Keys = {}, Enc = {}, Dec = {}, Known = known }
	end
	return CryptoLink.Load().Salt.New(key16, known)
end

local function encodeSlow(t: Shapes.SaltTables, globalId: number): number
	local wire = if t.Identity then globalId else salt(t.Keys, globalId)
	-- Never cache IDs outside the pool because the sender chooses them.
	if globalId >= HOT_MIN and globalId <= COLD_MAX then
		t.Enc[globalId] = wire
		t.Dec[wire] = globalId
	end
	return wire
end

local function decodeSlow(t: Shapes.SaltTables, wireId: number): number
	local global = if t.Identity then wireId else unsalt(t.Keys, wireId)
	-- With a known ID map, cache only registered members.
	local known = t.Known
	if wireId >= HOT_MIN and wireId <= COLD_MAX and (known == nil or known[global] ~= nil) then
		t.Dec[wireId] = global
		t.Enc[global] = wireId
	end
	return global
end

function Ids.Encode(t: Shapes.SaltTables, globalId: number): number
	local wire = t.Enc[globalId]
	if wire ~= nil then
		return wire
	end
	return encodeSlow(t, globalId)
end

function Ids.Decode(t: Shapes.SaltTables, wireId: number): number
	local global = t.Dec[wireId]
	if global ~= nil then
		return global
	end
	return decodeSlow(t, wireId)
end

return Ids
