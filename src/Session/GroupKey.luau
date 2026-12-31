--!optimize 2
--!strict
-- Broadcasts keep their keys and salted ids until the queue drains. After rotation,
-- only datagrams can still use a retired epoch during its grace period.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Plain = require(script.Parent.Parent.Wire.Plain)
local Ids = require(script.Parent.Parent.Wire.Ids)
local Armed = require(script.Parent.Parent.Sched.Armed)
local Wake = require(script.Parent.Parent.Sched.Wake)

local Frame = CryptoLink.Frame

type Runtime = Shapes.Runtime

type Epoch = {
	Keys: Shapes.GroupKeys,
	RxB: Shapes.RxState,
	RxV: Shapes.RxState,
	Ids: Shapes.SaltTables,
	RetiredAt: number?,
}

type State = {
	Keys: Shapes.GroupKeys?,
	TxB: Shapes.TxState?,
	TxV: Shapes.TxState?,
	Ids: Shapes.SaltTables?,
	RotatedAt: number,
	RotateDue: boolean,
	Epochs: { [number]: Epoch },
	Current: number?,
}

local LANE_B = Const.LaneId.B
local LANE_V = Const.LaneId.V
local WINDOW = Const.Wire.ReplayWindow
local RETIRED_SECONDS = Defaults.Caps.RetiredEpochSeconds
local MANUAL_MIN = Defaults.Caps.ManualRotateMinSeconds

local DatagramModule: any = nil
local function datagram(): any
	if DatagramModule == nil then
		DatagramModule = require(script.Parent.Parent.Sched.Datagram) :: any
	end
	return DatagramModule
end

local GroupKey = {}

local function state(rt: Runtime): State
	return rt.GroupKey :: State
end

local function salted(rt: Runtime): boolean
	return rt.Profile.SaltIds and rt.Profile.Mode ~= Const.Mode.Off
end

-- REKEY needs a seed field even in Off mode, where frames have no tags or salted ids.
local function groupKeys(rt: Runtime, epoch: number, g32: buffer?): Shapes.GroupKeys
	if rt.Crypto == nil then
		return Plain.GroupKeys(epoch, g32)
	end
	return CryptoLink.Load().GroupKeys.Keys(rt, epoch, g32)
end

local function newEpoch(rt: Runtime, st: State, epoch: number, now: number)
	local keys = groupKeys(rt, epoch, nil)
	st.Keys = keys
	st.TxB = Frame.NewTx(keys.B, LANE_B)
	st.TxV = Frame.NewTx(keys.V, LANE_V)
	st.Ids = Ids.New(if salted(rt) then keys.Perm else nil)
	st.RotatedAt = now
	-- FireAll caches a salted id and a single frame can hold the key. Both depend on
	-- the epoch.
	Armed.Bump(rt)
	Wake.At(rt, now) -- next rotation scheduled by MaybeRotate
end

local function ensure(rt: Runtime): State
	local st = state(rt)
	if st.Keys == nil then
		newEpoch(rt, st, 1, rt.Clock.Now())
	end
	return st
end

function GroupKey.Init(rt: Runtime): ()
	local st: State = {
		Keys = nil,
		TxB = nil,
		TxV = nil,
		Ids = nil,
		RotatedAt = 0,
		RotateDue = false,
		Epochs = {},
		Current = nil,
	}
	rt.GroupKey = st
end

--- Discards the cached epoch when the mode, id salting or tag size changes before the
--- first handshake. Clients derive ids and keys from the profile, and Security/Frame
--- uses one tag size per key.
function GroupKey.ProfileChanged(rt: Runtime, before: Shapes.Profile): ()
	local st = rt.GroupKey :: State?
	local now = rt.Profile
	if st ~= nil and (before.Mode ~= now.Mode or before.SaltIds ~= now.SaltIds or before.TagBytes ~= now.TagBytes) then
		st.Keys = nil -- ensure rebuilds the epoch on demand
		-- Fanout can read ids without first requesting keys.
		st.Ids = nil
	end
end

function GroupKey.Current(rt: Runtime): Shapes.GroupKeys
	return ensure(rt).Keys :: Shapes.GroupKeys
end

function GroupKey.RequestRotation(rt: Runtime): ()
	local st = state(rt)
	st.RotateDue = true
	Wake.At(rt, st.RotatedAt + MANUAL_MIN)
end

function GroupKey.MaybeRotate(rt: Runtime, now: number, canRotate: boolean?): boolean
	return CryptoLink.Load().GroupKeys.MaybeRotate(rt, state(rt), now, canRotate, newEpoch)
end

function GroupKey.BroadcastIds(rt: Runtime): Shapes.SaltTables
	return ensure(rt).Ids :: Shapes.SaltTables
end

function GroupKey.Tx(rt: Runtime, lane: "B" | "V"): Shapes.TxState
	local st = ensure(rt)
	return (if lane == "B" then st.TxB else st.TxV) :: Shapes.TxState
end

function GroupKey.Install(rt: Runtime, epoch: number, key32: buffer, bStart: number, vStart: number): ()
	local st = state(rt)
	local now = rt.Clock.Now()
	local keys = groupKeys(rt, epoch, key32)
	local rxB = Frame.NewRx(keys.B, LANE_B, WINDOW, true)
	rxB.Last = bStart
	rxB.Skip = bStart
	local rxV = Frame.NewRx(keys.V, LANE_V, WINDOW)
	if vStart > 0 then
		rxV.Highest = vStart
		-- The drain already covers sequences below vStart. Mark the window as seen so
		-- late datagrams count as duplicates.
		local ring = rxV.Ring
		local window = rxV.Window
		for seq = math.max(1, vStart - window + 1), vStart do
			ring[seq % window + 1] = seq
		end
	end
	local previous = st.Current
	if previous ~= nil and previous ~= epoch then
		local old = st.Epochs[previous]
		if old ~= nil then
			old.RetiredAt = now
		end
	end
	for e, ep in st.Epochs do
		local retired = ep.RetiredAt
		-- A reused epoch number must refer to the new keys even if the retired keys are
		-- still within their grace period.
		if retired ~= nil and (now - retired > RETIRED_SECONDS or e == epoch) then
			st.Epochs[e] = nil
			for _, ds in rt.DefineList do
				if ds.LiveEpoch == e then
					ds.LiveEpoch = 0
				end
			end
		end
	end
	st.Epochs[epoch] = {
		Keys = keys,
		RxB = rxB,
		RxV = rxV,
		Ids = Ids.New(if salted(rt) then keys.Perm else nil),
		RetiredAt = nil,
	}
	st.Current = epoch
	-- Latest compares sequence numbers, which start over in the new broadcast epoch.
	local D = datagram()
	D.ResetLatestRx(rt, "B")
	D.ResetLatestRx(rt, "V")
end

function GroupKey.ForEpoch(
	rt: Runtime,
	epoch: number,
	lane: "B" | "V",
	now: number?
): (Shapes.GroupKeys?, Shapes.RxState?)
	local ep = state(rt).Epochs[epoch]
	if ep == nil then
		return nil, nil
	end
	local retired = ep.RetiredAt
	if retired ~= nil then
		-- Ordered delivery puts REKEY before the new B epoch. Only V can arrive out of
		-- order and needs a grace period for retired keys.
		if lane == "B" or (if now ~= nil then now else rt.Clock.Now()) - retired > RETIRED_SECONDS then
			local security = rt.Stats.Security
			security.StaleEpoch = (security.StaleEpoch or 0) + 1
			return nil, nil
		end
	end
	return ep.Keys, if lane == "B" then ep.RxB else ep.RxV
end

function GroupKey.ForReceive(rt: Runtime, epoch: number, lane: "B" | "V"): (Shapes.RxState?, Shapes.SaltTables?)
	local ep = (rt.GroupKey :: State).Epochs[epoch]
	if ep == nil then
		return nil, nil
	end
	local retired = ep.RetiredAt
	if retired ~= nil then
		if lane == "B" or rt.Clock.Now() - retired > RETIRED_SECONDS then
			local security = rt.Stats.Security
			security.StaleEpoch = (security.StaleEpoch or 0) + 1
			return nil, nil
		end
	end
	return (if lane == "B" then ep.RxB else ep.RxV), ep.Ids
end

function GroupKey.EpochIds(rt: Runtime, epoch: number): Shapes.SaltTables?
	local ep = state(rt).Epochs[epoch]
	return if ep ~= nil then ep.Ids else nil
end

function GroupKey.CurrentEpoch(rt: Runtime): number?
	return state(rt).Current
end

function GroupKey.Reset(rt: Runtime): ()
	local st = state(rt)
	table.clear(st.Epochs)
	st.Current = nil
end

return GroupKey
