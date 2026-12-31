--!native
--!optimize 2
--!strict
-- Token buckets refill on demand, limit debt and let gap credit expire. Spend tokens
-- first so credit cannot increase the normal burst.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Defaults = require(script.Parent.Parent.Core.Defaults)

type Bucket = Shapes.Bucket

local Caps = Defaults.Caps
local GAP_GRACE = Caps.GapCreditGrace
local GAP_MAX = Caps.GapCreditMaxSeconds
local GAP_EXPIRY = Caps.GapCreditExpiry

local Bucket = {}

-- A cached timestamp can predate the bucket. Never refill backwards.
local function refill(b: Bucket, now: number): number
	local tokens = b.Tokens
	local dt = now - b.Last
	if dt > 0 then
		tokens += dt * b.Rate
		local cap = b.Cap
		if tokens > cap then
			tokens = cap
		end
		b.Tokens = tokens
		b.Last = now
	end
	return tokens
end

Bucket.Refill = refill

function Bucket.New(rate: number, cap: number, now: number, factor: number?, floor: number?): Bucket
	return {
		Tokens = cap,
		Last = now,
		Rate = rate * (factor or 1),
		Cap = cap,
		Floor = floor or 0,
		Credit = 0,
		CreditUntil = 0,
		Spilled = 0,
	}
end

--- Spends tokens and then credit. Fanout inlines the refill and first branch for armed
--- client sends, so both versions need identical arithmetic.
function Bucket.Take(b: Bucket, cost: number, now: number): boolean
	local tokens = refill(b, now)
	if tokens >= cost then
		b.Tokens = tokens - cost
		return true
	end
	local credit = b.Credit
	if credit > 0 then
		if now >= b.CreditUntil then
			b.Credit = 0
		elseif tokens + credit >= cost then
			b.Credit = credit - (cost - tokens)
			b.Tokens = 0
			return true
		end
	end
	return false
end

function Bucket.Available(b: Bucket, now: number): number
	local tokens = b.Tokens
	local dt = now - b.Last
	if dt > 0 then
		tokens += dt * b.Rate
		if tokens > b.Cap then
			tokens = b.Cap
		end
	end
	if b.Credit > 0 and now < b.CreditUntil then
		tokens += b.Credit
	end
	return tokens
end

function Bucket.Debit(b: Bucket, cost: number, now: number, lowest: number?): ()
	local tokens = refill(b, now) - cost
	local floor = lowest or b.Floor
	if tokens < floor then
		tokens = floor
	end
	b.Tokens = tokens
end

function Bucket.Refund(b: Bucket, cost: number): ()
	local tokens = b.Tokens + cost
	local cap = b.Cap
	if tokens > cap then
		tokens = cap
	end
	b.Tokens = tokens
end

--- Restores refill lost to a full bucket, up to the gap's allowance less a grace
--- period. Gate.level, Bank.Level and Records.level add overflow to Spilled even during
--- the gap. Count each token once and cap the total with unexpired credit at five
--- seconds of refill.
function Bucket.Credit(b: Bucket, gap: number, now: number): ()
	local rate, spilled = b.Rate, b.Spilled
	local dt = now - b.Last
	if dt > 0 then
		local tokens, cap = b.Tokens + dt * rate, b.Cap
		if tokens > cap then
			spilled += tokens - cap
			tokens = cap
		end
		b.Tokens, b.Last, b.Spilled = tokens, now, spilled
	end
	local credit = math.min(spilled, rate * gap) - rate * GAP_GRACE
	if credit <= 0 then
		return
	end
	if now < b.CreditUntil then
		credit += b.Credit
	end
	b.Credit, b.CreditUntil, b.Spilled = math.min(credit, rate * GAP_MAX), now + GAP_EXPIRY, 0
end

function Bucket.SetRate(b: Bucket, rate: number, cap: number, now: number): ()
	refill(b, now) -- elapsed time at the previous rate
	b.Rate = rate
	b.Cap = cap
	if b.Floor < 0 then
		b.Floor = -cap -- debt limit follows burst
	end
	if b.Tokens > cap then
		b.Tokens = cap
	end
end

return Bucket
