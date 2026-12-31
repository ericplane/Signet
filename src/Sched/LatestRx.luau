--!native
--!optimize 2
--!strict
-- Datagram uses LatestRx to reject older Latest values and recognise the two copies
-- of each Unordered event.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)

type Runtime = Shapes.Runtime

local MAX_KEYS = Defaults.Caps.LatestKeys
-- Each Latest key the server tracks costs this many bytes of player memory.
local RX_KEY_BYTES = 40

local WHOLE = table.freeze({ "Signet.Datagram.Whole" })
local NAN_KEY = table.freeze({ "Signet.Datagram.NaN" })
local COUNT = table.freeze({ "Signet.Datagram.Count" })
local OLD = table.freeze({ "Signet.Datagram.Old" })

local LatestRx = { COUNT = COUNT, OLD = OLD, KEY_BYTES = RX_KEY_BYTES }

local function normKey(key: any): any
	if key == nil then
		return WHOLE
	elseif key ~= key then
		return NAN_KEY
	end
	return key
end
LatestRx.NormKey = normKey

-- A resting client's clocks can stand still. Schedule OldKeys on the first key sent
-- or received without reading those clocks.
local function newKey(rt: Runtime)
	local scratch = rt.Sched.Datagram
	if scratch.KeysAt == math.huge then
		scratch.KeysAt = 0
	end
end
LatestRx.NewKey = newKey

-- At the cap, every new key evicts the one with the lowest sequence number. Sort once
-- and take keys in order, skipping any whose sequence number has changed.
local function forgetOldest(byLane: { [any]: any })
	local old: any = byLane[OLD]
	while true do
		if old == nil or old.Keys[1] == nil then
			local keys, seqs = table.create(MAX_KEYS) :: { any }, table.create(MAX_KEYS) :: { any }
			for key in byLane do
				if key ~= COUNT and key ~= OLD then
					table.insert(keys, key)
				end
			end
			table.sort(keys, function(a: any, b: any)
				return byLane[a] > byLane[b]
			end)
			for i, key in keys do
				seqs[i] = byLane[key]
			end
			old = { Keys = keys, Seqs = seqs }
			byLane[OLD] = old
		end
		local key, seq = table.remove(old.Keys), table.remove(old.Seqs)
		if byLane[key] == seq then
			byLane[key] = nil
			return
		end
	end
end

--- Rejects stale Latest values on this lane. If the player's memory is full, accepts
--- new keys without tracking them.
function LatestRx.AcceptLatest(
	rt: Runtime,
	lane: Shapes.Lane,
	ms: Shapes.MemberState,
	player: Shapes.PlayerRef?,
	key: any,
	fullSeq: number
): boolean
	if fullSeq < 0 then
		return false -- a retired broadcast epoch
	end
	local root = ms.LatestRx
	if root == nil then
		root = {}
		ms.LatestRx = root
	end
	local scope = root
	if player ~= nil then
		scope = root[player]
		if scope == nil then
			scope = {}
			root[player] = scope
			rt.Sched.Datagram.RxMembers[ms] = true
		end
	end
	local byLane = scope[lane]
	if byLane == nil then
		byLane = { [COUNT] = 0 }
		scope[lane] = byLane
	end
	local nkey = normKey(key)
	local last = byLane[nkey]
	if last ~= nil then
		if fullSeq <= last then
			return false
		end
		byLane[nkey] = fullSeq
		return true
	end
	if player ~= nil then
		local ps = rt.PlayerStates[player]
		if ps ~= nil and not PlayerState.Charge(rt, ps, RX_KEY_BYTES) then
			return true
		end
	end
	local count = byLane[COUNT] + 1
	if count > MAX_KEYS then
		forgetOldest(byLane)
		count -= 1
		if player ~= nil then
			local ps = rt.PlayerStates[player]
			if ps ~= nil then
				PlayerState.Release(rt, ps, RX_KEY_BYTES)
			end
		end
	end
	byLane[COUNT] = count
	byLane[nkey] = fullSeq
	if nkey ~= WHOLE then
		newKey(rt)
	end
	return true
end

-- Both Unordered copies share a u32 sequence number per member and peer across
-- rekeys. Next tracks the reliable stream. Bit n modulo UNORDERED_WINDOW marks a
-- datagram delivered ahead of it.
local UNORDERED_TX = table.freeze({ "Signet.Datagram.UnorderedTx" })
local UNORDERED_RX = table.freeze({ "Signet.Datagram.UnorderedRx" })
local UNORDERED_WINDOW = 128
local NUMBERS = 4294967296

local function unordered(rt: Runtime, ms: Shapes.MemberState, player: Shapes.PlayerRef?, side: any): { [any]: any }
	local root = ms.LatestRx
	if root == nil then
		root = {}
		ms.LatestRx = root
	end
	local by = root[side]
	if by == nil then
		by = {}
		root[side] = by
	end
	if player ~= nil then
		rt.Sched.Datagram.RxMembers[ms] = true
	end
	return by
end

function LatestRx.NumberUnordered(rt: Runtime, ms: Shapes.MemberState, player: Shapes.PlayerRef?): number
	local by = unordered(rt, ms, player, UNORDERED_TX)
	local key = player or WHOLE
	local n = by[key] or 0
	by[key] = (n + 1) % NUMBERS
	return n
end

--- Reliable copies advance the window in fire order, even for an event already
--- delivered. Datagrams outside the window can be discarded because their reliable
--- copies deliver them. Leave count false to probe until the frame is accepted.
function LatestRx.AcceptUnordered(
	rt: Runtime,
	lane: Shapes.Lane,
	ms: Shapes.MemberState,
	player: Shapes.PlayerRef?,
	n: number,
	count: boolean
): boolean
	local by = unordered(rt, ms, player, UNORDERED_RX)
	local key = player or WHOLE
	local st = by[key]
	if st == nil then
		st = { Next = 0, Bits = buffer.create(UNORDERED_WINDOW // 8) }
		by[key] = st
	end
	local bits: buffer = st.Bits
	local ahead = (n - st.Next) % NUMBERS
	local at, bit = n % UNORDERED_WINDOW // 8, bit32.lshift(1, n % 8)
	local early = ahead < UNORDERED_WINDOW and bit32.btest(buffer.readu8(bits, at), bit)
	if lane == "R" then
		if count then
			-- New sequence numbers reuse the bits of those leaving the window. Clear
			-- those bits first.
			if ahead >= UNORDERED_WINDOW then
				buffer.fill(bits, 0, 0)
			else
				for m = n - ahead, n do
					local i = m % UNORDERED_WINDOW
					local clear = bit32.bnot(bit32.lshift(1, i % 8))
					buffer.writeu8(bits, i // 8, bit32.band(buffer.readu8(bits, i // 8), clear))
				end
			end
			st.Next = n + 1
		end
		return not early
	elseif ahead >= UNORDERED_WINDOW or early then
		return false
	end
	if count then
		buffer.writeu8(bits, at, bit32.bor(buffer.readu8(bits, at), bit))
	end
	return true
end

--- New keys restart sequence numbers. Clears the affected lane's Latest history.
function LatestRx.ResetLatestRx(rt: Runtime, lane: Shapes.Lane): ()
	for _, ms in rt.Members do
		local root = ms.LatestRx
		if root ~= nil then
			root[lane] = nil
		end
	end
end

local function forgetPlayer(rt: Runtime, player: Shapes.PlayerRef, left: boolean?)
	local members = rt.Sched.Datagram.RxMembers
	local ps = rt.PlayerStates[player]
	for ms in members do
		local root = ms.LatestRx
		if left and root ~= nil then
			for _, side in { UNORDERED_TX, UNORDERED_RX } do
				local by = root[side]
				if by ~= nil then
					by[player] = nil
				end
			end
		end
		local scope = if root then root[player] else nil
		if scope ~= nil then
			root[player] = nil
			if ps ~= nil then
				local keys = 0
				for _, byLane in scope do
					keys += byLane[COUNT]
				end
				if keys > 0 then
					PlayerState.Release(rt, ps, keys * RX_KEY_BYTES)
				end
			end
		end
	end
end

function LatestRx.ResetPlayerRx(rt: Runtime, player: Shapes.PlayerRef): ()
	forgetPlayer(rt, player)
end

function LatestRx.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	forgetPlayer(rt, player, true)
end

return LatestRx
