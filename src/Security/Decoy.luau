--!optimize 2
--!strict
-- When a client tag fails, the server checks the previous keys during rekey grace and
-- the current decoy key.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Violations = require(script.Parent.Parent.Gate.Violations)

local Frame = CryptoLink.Frame

local OK, OLD, DUPLICATE = Const.Frame.Ok, Const.Frame.Old, Const.Frame.Duplicate

local Decoy = {}

local function count(rt: Shapes.Runtime, key: string)
	local security = rt.Stats.Security
	security[key] = (security[key] or 0) + 1
end

--- Recognises frames signed with previous keys during the grace period so the gate can
--- drop them silently.
@native
function Decoy.PreviousKey(
	rt: Shapes.Runtime,
	session: Shapes.ServerSession,
	fp: Shapes.FrameProfile,
	dgram: boolean,
	frame: buffer,
	now: number
): boolean
	if now >= session.PrevUntil then
		return false
	end
	local prev = if dgram then session.PrevRxU else session.PrevRxR
	if prev == nil then
		return false
	end
	local status, seq = Frame.Check(prev, fp, dgram, 0, frame)
	-- A late or duplicate datagram can be genuine. Check its tag too.
	if status ~= OK and status ~= OLD and status ~= DUPLICATE then
		return false
	end
	local opened = Frame.Open(rt.Crypto, prev, fp, dgram, 0, frame, seq)
	if opened ~= OK then
		return false
	end
	count(rt, "RehandshakeDropped")
	return true
end

--- Issues a Critical strike if the tag verifies under the current decoy key, which
--- indicates use of a copied key.
@native
function Decoy.Key(
	rt: Shapes.Runtime,
	player: Shapes.PlayerRef,
	rx: Shapes.RxState,
	fp: Shapes.FrameProfile,
	dgram: boolean,
	frame: buffer,
	seq: number,
	drops: string
): boolean
	if not Frame.DecoyOpens(rt.Crypto, rx, fp, dgram, 0, frame, seq) then
		return false
	end
	count(rt, "DecoyKeys")
	count(rt, drops)
	Violations.Strike(rt, player, "DecoyKey")
	return true
end

return Decoy
