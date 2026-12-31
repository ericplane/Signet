--!optimize 2
--!strict
-- One frame reads five of a player's seven buckets. With cold caches, separate tables
-- cost more than the arithmetic, so all seven buckets share the array part of
-- PlayerState. Each uses eight slots starting at `at + 1` in the order load reads them.
-- Bank.Do copies the numbers into the table Gate/Bucket expects.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Bucket = require(script.Parent.Bucket)

local Bank = {}

-- The compiler folds constants only within a module. Readers declare their own slots
-- with these names so EngineSession/Bank can compare them.
Bank.Slots = table.freeze({
	-- Gate.OnR reads frames directly when OPEN holds the records cached by Gate.learn.
	-- The session must be established and free of quarantine, skipped frames, backlog
	-- and CPU debt. A change closes the gate until an accepted frame opens it again.
	OPEN = 1,
	-- The session, R receive state, AmpMax and runtime _FastEpoch belong to the same
	-- opening of the gate.
	SESSION = 2,
	RX = 3,
	AMP = 4,
	EPOCH = 5,
	KNOWN = 6, -- cached records retained while OPEN is false
	-- FlushServer.Answer tracks the Heartbeat of its last send to this player and the
	-- deadline for counting second frames.
	ANSWERED = 7,
	TWICE = 8,
	RFRAMES = 8,
	RBYTES = 16,
	HEAP = 24,
	EVENTS = 32,
	CPU = 40,
	UFRAMES = 48,
	UBYTES = 56,
})
local OPEN, SESSION, RX, KNOWN = 1, 2, 3, 6

--- Initialises a bucket in place with the same layout as Bucket.New.
function Bank.New(
	ps: Shapes.PlayerState,
	at: number,
	rate: number,
	cap: number,
	now: number,
	factor: number,
	floor: number
): ()
	local t: any = ps
	t[at + 1], t[at + 2], t[at + 3], t[at + 4] = cap, now, rate * factor, cap
	t[at + 5], t[at + 6], t[at + 7], t[at + 8] = 0, 0, 0, floor
end

function Bank.Set(ps: Shapes.PlayerState, at: number, b: Shapes.Bucket): ()
	local t: any = ps
	t[at + 1], t[at + 2], t[at + 3], t[at + 4] = b.Tokens, b.Last, b.Rate, b.Cap
	t[at + 5], t[at + 6], t[at + 7], t[at + 8] = b.Spilled, b.Credit, b.CreditUntil, b.Floor
end

local function load(ps: Shapes.PlayerState, at: number, b: Shapes.Bucket): Shapes.Bucket
	local t: any = ps
	b.Tokens, b.Last, b.Rate, b.Cap = t[at + 1], t[at + 2], t[at + 3], t[at + 4]
	b.Spilled, b.Credit, b.CreditUntil, b.Floor = t[at + 5], t[at + 6], t[at + 7], t[at + 8]
	return b
end

--- Returns an independent copy of the bucket for inspection.
function Bank.Get(ps: Shapes.PlayerState, at: number): Shapes.Bucket
	return load(ps, at, Bucket.New(0, 0, 0))
end

-- Gate/Bucket functions run no outside code, so Bank.Do can reuse one table for
-- fn(bucket, ...).
local held = Bucket.New(0, 0, 0)
function Bank.Do(fn: (b: Shapes.Bucket, ...any) -> ...any, ps: Shapes.PlayerState, at: number, ...: any): any
	local result = fn(load(ps, at, held), ...)
	Bank.Set(ps, at, held)
	return result
end

--- Refills as Bucket.Take does, records the overflow and returns the token balance.
function Bank.Level(ps: Shapes.PlayerState, at: number, now: number): number
	local t: any = ps
	local tokens, dt = t[at + 1], now - t[at + 2]
	if dt > 0 then
		tokens += dt * t[at + 3]
		local cap = t[at + 4]
		if tokens > cap then
			t[at + 5] += tokens - cap
			tokens = cap
		end
		t[at + 1], t[at + 2] = tokens, now
	end
	return tokens
end

function Bank.Close(ps: Shapes.PlayerState?): ()
	if ps ~= nil then
		local t: any = ps
		t[OPEN], t[SESSION], t[RX] = false, false, false
	end
end

--- Closes the gate and discards what it knows about the session's records.
function Bank.Forget(ps: Shapes.PlayerState?): ()
	Bank.Close(ps)
	if ps ~= nil then
		(ps :: any)[KNOWN] = false
	end
end

return Bank
