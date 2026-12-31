--!strict
-- Each broadcast epoch has its own keys. Rotation waits for queued broadcasts to drain.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Const = require(script.Parent.Parent.Core.Const)
local Wake = require(script.Parent.Parent.Sched.Wake)
local KeySchedule = require(script.Parent.KeySchedule)
local Drbg = require(script.Parent.Drbg)

local MANUAL_MIN = Defaults.Caps.ManualRotateMinSeconds
local EPOCH_MAX = Const.Wire.EpochMax

local GroupKeys = {}

--- Derives keys from the REKEY seed on clients. Servers draw 32 fresh bytes from the
--- DRBG.
function GroupKeys.Keys(rt: Shapes.Runtime, epoch: number, g32: buffer?): Shapes.GroupKeys
	local crypto = rt.Crypto :: any
	return KeySchedule.Group(crypto, epoch, g32 or Drbg.Bytes(crypto.Drbg, 32))
end

--- Defers a due rotation to the next Heartbeat while broadcasts remain queued.
@native
function GroupKeys.MaybeRotate(
	rt: Shapes.Runtime,
	st: any,
	now: number,
	canRotate: boolean?,
	newEpoch: (Shapes.Runtime, any, number, number) -> ()
): boolean
	local current = st.Keys
	if current == nil then
		return false -- no first broadcast epoch yet
	end
	local age = now - st.RotatedAt
	local every = rt.Config.Server.RotateEvery
	local due = age >= every or (st.RotateDue and age >= MANUAL_MIN)
	if not due or canRotate == false then
		Wake.At(rt, if due then now else st.RotatedAt + if st.RotateDue then math.min(every, MANUAL_MIN) else every)
		return false
	end
	st.RotateDue = false
	-- Bit 7 of the B epoch byte marks a single record, leaving epochs 1 through 127.
	-- Zero is reserved. Manual rotations are at least five seconds apart, so an epoch
	-- cannot wrap during the V grace period.
	newEpoch(rt, st, current.Epoch % EPOCH_MAX + 1, now)
	local keys = st.Keys :: Shapes.GroupKeys
	-- Loading Records here breaks the require cycle through CryptoLink.
	local Records = (require :: any)(script.Parent.Parent.Wire.Records)
	local queued = false
	for _, session in rt.Sessions do
		local s = session.State
		if session.DrainComplete and (s == "Est" or s == "Quarantined") then
			-- A draining session must wait for REKEY so new broadcasts cannot overtake
			-- its startup copies.
			Records.WriteRekey(session.Ctrl, keys.Epoch, keys.G, 0, 0)
			queued = true
		end
	end
	if queued then
		(require :: any)(script.Parent.Parent.Sched.Flush).MarkDirty(rt)
	end
	return true
end

return GroupKeys
