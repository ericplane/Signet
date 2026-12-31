--!strict
-- Each Player keeps the same limits and memory charges across rekeys so a client cannot
-- reset them. Charge queues that clients can fill before retaining their data.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Bank = require(script.Parent.Parent.Gate.Bank)

local REFILL = Defaults.Caps.BucketRefillServer

local SLOTS = Bank.Slots
local BLANK = table.create(SLOTS.UBYTES + 8, false)

local PlayerState = {}

function PlayerState.Init(rt: Shapes.Runtime): ()
	rt.PlayerStates = {}
end

function PlayerState.Ensure(rt: Shapes.Runtime, player: Shapes.PlayerRef): Shapes.PlayerState
	local states = rt.PlayerStates
	local existing = states[player]
	if existing then
		return existing
	end
	local now = rt.Clock.Now()
	local limits = rt.Config.Server.Limits
	local cpu = rt.Config.Server.HandlerCpu
	-- Server buckets refill above the declared rates to allow for clock skew against
	-- slower client mirrors. Excess heap use counts as debt that delays later frames.
	local ps: Shapes.PlayerState = {
		Player = player,
		UserId = rt.Host.UserId(player),
		Uncharged = 0,
		UnchargedAt = -math.huge, -- full allowance
		PerMember = {},
		SustainedOver = {},
		LastRAt = 0,
		Gap = 0,
		GapAt = 0,
		ScoreHigh = 0,
		ScoreLow = 0,
		LowAt = now,
		LowAccrual = {},
		Strikes = {},
		Quarantined = false,
		Folds = {},
		RpcInFlight = 0,
		RpcPerMember = {},
		RpcIn = {},
		Zombies = 0,
		Idempotency = {},
		IdemBytes = 0,
		IdemCount = 0,
		SuspendedListeners = 0,
		PreListenerCount = 0,
		IterCount = 0,
		Holds = {},
		HoldBytes = 0,
		StartupDropped = 0,
		Drops = nil,
		Inbound = { Entries = {}, Head = 1, Count = 0, Bytes = 0 },
		InboundLost = 0,
		LastRehelloAt = -math.huge,
		Rekeys = 0,
		RekeyFreeAt = math.huge,
		LastNewKeyAt = -math.huge,
		ExpectRehello = false,
		BudgetOverride = nil,
		Memory = 0,
		BytesIn = 0,
		BytesOut = 0,
		MeterAt = now,
		MeterIn = 0,
		MeterOut = 0,
		CpuMember = nil,
		-- Gate/Shield treats the first debt as a spike because the player has never
		-- been held.
		CpuUntil = -math.huge,
		CpuBy = nil,
		CpuHeld = 0,
		CpuHeldFrom = math.huge,
		CpuChainHeld = 0,
	}
	local private: any = ps
	private._CryptoScore = 0
	table.move(BLANK, 1, #BLANK, 1, private)
	private[SLOTS.TWICE] = 0
	Bank.New(ps, SLOTS.RFRAMES, limits.RelFps, limits.RelFpsBurst, now, REFILL, 0)
	Bank.New(ps, SLOTS.RBYTES, limits.RelBps, limits.RelBpsBurst, now, REFILL, 0)
	Bank.New(ps, SLOTS.UFRAMES, limits.UnrelFps, limits.UnrelFpsBurst, now, REFILL, 0)
	Bank.New(ps, SLOTS.UBYTES, limits.UnrelBps, limits.UnrelBpsBurst, now, REFILL, 0)
	Bank.New(ps, SLOTS.HEAP, limits.HeapPerSecond, limits.HeapBurst, now, REFILL, -limits.HeapBurst)
	Bank.New(ps, SLOTS.EVENTS, limits.EventsPerSecond, limits.EventsBurst, now, REFILL, 0)
	Bank.New(ps, SLOTS.CPU, cpu.PerSecond, cpu.Burst, now, 1, -cpu.Burst)
	states[player] = ps
	return ps
end

function PlayerState.Get(rt: Shapes.Runtime, player: Shapes.PlayerRef): Shapes.PlayerState?
	return rt.PlayerStates[player]
end

function PlayerState.Charge(rt: Shapes.Runtime, ps: Shapes.PlayerState, bytes: number): boolean
	if bytes <= 0 then
		return true
	end
	local after = ps.Memory + bytes
	-- A NaN charge would corrupt every later balance. Negating <= rejects NaN too.
	if not (after <= rt.Config.Server.MemoryCeiling) then
		local security = rt.Stats.Security
		security.MemoryCeilingHits = (security.MemoryCeilingHits or 0) + 1
		return false
	end
	ps.Memory = after
	return true
end

function PlayerState.Release(_rt: Shapes.Runtime, ps: Shapes.PlayerState, bytes: number): ()
	local after = ps.Memory - bytes
	-- A double release must never raise the available memory above the ceiling.
	ps.Memory = if after > 0 then after else 0
end

function PlayerState.Drop(rt: Shapes.Runtime, player: Shapes.PlayerRef): ()
	rt.PlayerStates[player] = nil
end

return PlayerState
