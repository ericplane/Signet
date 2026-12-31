--!strict
-- OldKeys removes unused LatestKey entries a few at a time during regular timer
-- checks. The first key starts a round. While keys remain, another round is due a
-- minute after the last began. No Heartbeat wakes just for cleanup.
--
-- Only the frame number tells the receiver which value is newer. A sender can forget
-- an idle slot once Refresh is done with it. A receiver can forget a number once
-- every frame the replay window still accepts has a higher number.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local PlayerState = require(script.Parent.Parent.Session.PlayerState)
local LatestRx = require(script.Parent.LatestRx)

type Runtime = Shapes.Runtime
type State = { Frame: number, Round: Round? }
type Round = {
	Mark: number, -- frame in which the previous round started
	At: number, -- start time of this round in seconds
	Room: number, -- remaining key budget for this check
	Left: boolean, -- whether another round is needed
	-- Track completed sessions and key tables. Mark a lane's slots when any are
	-- removed. For a Refresh list, store how many entries remain to check.
	Seen: { [any]: any },
}

local Caps = Defaults.Caps
local LOOK_KEYS = Caps.LatestKeys -- keys per check, enough for one event
local TABLE_KEYS = 4 -- extra cost per table in units of keys
local COUNT, OLD, KEY_BYTES = LatestRx.COUNT, LatestRx.OLD, LatestRx.KEY_BYTES

-- Each runtime keeps the start frame of its last round and any unfinished round.
local states = setmetatable({}, { __mode = "k" }) :: { [Runtime]: State }

local OldKeys = {}

local function fits(round: Round, keys: number): boolean
	if keys > round.Room and round.Room < LOOK_KEYS then
		return false
	end
	round.Room -= keys + TABLE_KEYS
	return true
end

-- Drop only idle slots last written before the previous round. Refresh must no longer
-- resend the value or suppress an identical write.
local function done(slot: any, mark: number, now: number): boolean
	return slot.Frame < mark
		and not slot._Pending
		and (not slot.Sent or slot.Resends >= Caps.RefreshResends and now - slot.SentAt >= slot.Refresh)
end

-- Remove unused slots one member at a time. Pending row blocks keep their keys
-- outside Tokens until a later pass. Replace emptied tables to release their
-- capacity. Return the lane's slot table and whether this round has finished with it.
local function sent(rt: Runtime, round: Round, slots: any, now: number): (any, boolean)
	local metas = rt.Sched.Datagram.Meta
	local meta = metas[slots]
	local seen, mark = round.Seen, round.Mark
	if meta == nil or seen[meta] then
		return slots, true
	end
	for ms, tokens in meta.Tokens do
		if seen[tokens] then
			continue
		end
		local count = meta.Counts[ms] or 0
		if not fits(round, count) then
			return slots, false
		end
		local gone = 0
		for _, slot in tokens do
			gone += if done(slot, mark, now) then 1 else 0
		end
		seen[tokens] = true
		if gone > 0 then
			local kept: any = if gone < count then {} else nil
			for key, slot in tokens do
				if done(slot, mark, now) then
					slots[slot] = nil
				else
					kept[key] = slot
				end
			end
			meta.Tokens[ms], meta.Counts[ms], meta.Old[ms] = kept, if kept ~= nil then count - gone else nil, nil
			seen[slots] = true
			if kept ~= nil then
				seen[kept] = true
			end
		end
	end
	local fresh = meta.Fresh
	local at = math.min(seen[fresh] or math.huge, #fresh)
	while at > 0 do
		if round.Room <= 0 then
			seen[fresh] = at
			return slots, false
		end
		if slots[fresh[at]._Token] ~= fresh[at] then
			local n = #fresh
			fresh[at] = fresh[n]
			fresh[n] = nil
		end
		at -= 1
		round.Room -= 1
	end
	seen[fresh] = 0
	local kept = 0
	for _, count in meta.Counts do
		kept += count
	end
	for ms, block in meta.Blocks or {} do
		if block._Pending or block.Frame >= mark then
			kept += 1
		else
			meta.Blocks[ms] = nil
		end
	end
	if kept == 0 and next(slots) == nil then
		return {}, true
	elseif seen[slots] and kept <= LOOK_KEYS then
		-- Larger tables can shrink on rehash when a new key finds them full.
		if not fits(round, kept) then
			return slots, false
		end
		local new = {}
		-- selene: allow(manual_table_clone) -- (table.clone would keep the size)
		for token, slot in slots do
			new[token] = slot
		end
		metas[slots], metas[new] = nil, meta
		slots = new
	end
	round.Left = round.Left or kept > 0
	seen[meta] = true
	return slots, true
end

-- Remove sequence numbers outside the lane's replay window and release their charge
-- to ps. Return whether this round has finished with the lane.
local function heard(rt: Runtime, round: Round, scope: any, lane: Shapes.Lane, rx: Shapes.RxState?, ps: any): boolean
	local byLane = scope[lane]
	if byLane == nil or round.Seen[byLane] then
		return true
	elseif rx == nil then
		round.Left = true
		return true
	end
	local count, kept = byLane[COUNT], 0
	if not fits(round, count) then
		return false
	end
	local passed = rx.Highest - rx.Window
	for key, seq in byLane do
		if key ~= COUNT and key ~= OLD and seq > passed then
			kept += 1
		end
	end
	if kept < count then
		local new: any = nil
		if kept > 0 then
			new = { [COUNT] = kept }
			for key, seq in byLane do
				if key ~= COUNT and key ~= OLD and seq > passed then
					new[key] = seq
				end
			end
			-- Keep the eviction order at the 1,024-key limit. Sorting again could put
			-- a recently received key first just because its frame arrived late.
			local old: any = byLane[OLD]
			if old ~= nil then
				local keys, seqs = {}, {}
				for i, key in old.Keys do
					if new[key] == old.Seqs[i] then
						table.insert(keys, key)
						table.insert(seqs, old.Seqs[i])
					end
				end
				new[OLD] = { Keys = keys, Seqs = seqs }
			end
		end
		scope[lane] = new
		byLane = new
		if ps ~= nil then
			PlayerState.Release(rt, ps, (count - kept) * KEY_BYTES)
		end
	end
	if byLane ~= nil then
		round.Seen[byLane] = true
		round.Left = true
	end
	return true
end

local function clientLook(rt: Runtime, round: Round, now: number): boolean
	local cs = rt.Client
	if cs == nil then
		return true
	end
	local slots, through = sent(rt, round, cs.Latest, now)
	cs.Latest = slots
	if not through then
		return false
	end
	local group: any = rt.GroupKey
	local epoch = if group ~= nil and group.Current ~= nil then group.Epochs[group.Current] else nil
	local rxV = if epoch ~= nil then epoch.RxV else nil
	for _, ms in rt.Members do
		local root = if ms.Record.Options.LatestKey ~= nil then ms.LatestRx else nil
		if root ~= nil and not (heard(rt, round, root, "U", cs.RxU) and heard(rt, round, root, "V", rxV)) then
			return false
		end
	end
	return true
end

local function serverLook(rt: Runtime, round: Round, now: number): boolean
	local S = rt.Sched
	local slots, through = sent(rt, round, S.VLatest, now)
	S.VLatest = slots
	if not through then
		return false
	end
	for player, session in rt.Sessions do
		if round.Seen[session] then
			continue
		end
		slots, through = sent(rt, round, session.Latest, now)
		session.Latest = slots
		if not through then
			return false
		end
		local ps = rt.PlayerStates[player]
		for ms in S.Datagram.RxMembers do
			local root = if ms.Record.Options.LatestKey ~= nil then ms.LatestRx else nil
			local scope = if root ~= nil then root[player] else nil
			if scope ~= nil then
				if not heard(rt, round, scope, "U", session.RxU, ps) then
					return false
				elseif next(scope) == nil then
					root[player] = nil
				end
			end
		end
		round.Seen[session] = true
	end
	return true
end

--- Checks a share of the keys when KeysAt is due, outside the flush's send steps.
function OldKeys.Look(rt: Runtime, now: number): ()
	local state: State = states[rt] or { Frame = 0 }
	states[rt] = state
	local current: any = state.Round
	if current == nil then
		local seen = setmetatable({}, { __mode = "k" })
		current = { Mark = state.Frame, At = now, Room = 0, Left = false, Seen = seen }
		state.Frame, state.Round = rt.Frame, current
	end
	current.Room = LOOK_KEYS
	if if rt.Realm == "Server" then serverLook(rt, current, now) else clientLook(rt, current, now) then
		state.Round = nil
		rt.Sched.Datagram.KeysAt = if current.Left then current.At + Caps.LatestKeySeconds else math.huge
	else
		-- A new key may arrive on a lane this round has already checked.
		current.Left = true
	end
end

return OldKeys
