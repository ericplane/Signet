--!nonstrict
-- Check how token buckets refill, carry debt and credit players for tokens lost during
-- a stall.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = ReplicatedStorage.Packages.Signet
local Bucket = require(Signet.Gate.Bucket)
local Defaults = require(Signet.Core.Defaults)

describe("Bucket.New", function()
	it("starts full and folds the refill factor into the rate only", function()
		local b = Bucket.New(60, 300, 10, 1.1)
		expect(b.Tokens).toBe(300)
		expect(b.Cap).toBe(300)
		expect(b.Rate).toBeCloseTo(66, 6)
		expect(b.Floor).toBe(0)
		expect(b.Credit).toBe(0)
	end)

	it("keeps a negative debt floor", function()
		local b = Bucket.New(32768, 65536, 0, 1, -65536)
		expect(b.Floor).toBe(-65536)
	end)
end)

describe("Bucket.Take", function()
	it("consumes on success only and refills lazily at the rate", function()
		local b = Bucket.New(10, 20, 0)
		for _ = 1, 20 do
			expect(Bucket.Take(b, 1, 0)).toBe(true)
		end
		expect(Bucket.Take(b, 1, 0)).toBe(false)
		expect(b.Tokens).toBe(0)
		-- Half a second at 10 tokens per second restores five tokens.
		expect(Bucket.Take(b, 5, 0.5)).toBe(true)
		expect(Bucket.Take(b, 1, 0.5)).toBe(false)
	end)

	it("never refills above the cap", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Take(b, 20, 0)
		expect(Bucket.Available(b, 1000)).toBe(20)
	end)

	it("refuses a NaN cost instead of poisoning the bucket", function()
		local b = Bucket.New(10, 20, 0)
		expect(Bucket.Take(b, 0 / 0, 0)).toBe(false)
		expect(b.Tokens).toBe(20)
	end)

	it("sustains exactly 1.1x the declared rate on the server", function()
		local b = Bucket.New(60, 300, 0, Defaults.Caps.BucketRefillServer)
		Bucket.Take(b, 300, 0)
		local admitted = 0
		-- Make 6 attempts per tick for 10 seconds at 60 Hz to keep demand above the
		-- refill rate.
		for frame = 1, 600 do
			local now = frame / 60
			for _ = 1, 6 do
				if Bucket.Take(b, 1, now) then
					admitted += 1
				end
			end
		end
		-- At 1.1 x 60 tokens per second, 10 seconds earns 660 tokens. Rounding can
		-- leave the last token just short.
		expect(admitted >= 659 and admitted <= 660).toBe(true)
	end)
end)

describe("Bucket.Available", function()
	it("is pure", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Take(b, 20, 0)
		expect(Bucket.Available(b, 1)).toBe(10)
		expect(b.Tokens).toBe(0)
		expect(b.Last).toBe(0)
	end)
end)

describe("Bucket.Debit", function()
	it("goes into debt but never below the floor", function()
		local b = Bucket.New(100, 1000, 0, 1, -1000)
		Bucket.Debit(b, 1500, 0)
		expect(b.Tokens).toBe(-500)
		Bucket.Debit(b, 5000, 0)
		expect(b.Tokens).toBe(-1000)
		-- Ten seconds at 100 tokens per second clears a debt of 1,000.
		expect(Bucket.Available(b, 10)).toBe(0)
	end)
end)

describe("Bucket.Refund", function()
	it("returns tokens up to the cap", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Take(b, 5, 0)
		Bucket.Refund(b, 3)
		expect(b.Tokens).toBe(18)
		Bucket.Refund(b, 100)
		expect(b.Tokens).toBe(20)
	end)
end)

describe("Bucket.Credit (gap credit)", function()
	it("credits what the cap threw away during the gap, minus the 0.1 s grace", function()
		-- The bucket starts full, so all refill beyond the 0.1-second grace counts as
		-- overflow.
		local b = Bucket.New(10, 20, 0)
		Bucket.Credit(b, 1.0, 1.0)
		expect(b.Credit).toBeCloseTo(9, 6)
		expect(b.CreditUntil).toBe(1.0 + Defaults.Caps.GapCreditExpiry)
	end)

	it("never counts the same silence twice: an empty bucket first refills to its cap", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Take(b, 20, 0)
		-- A 2.1-second gap earns 21 tokens. After the 0.1-second grace, exactly 20 fill
		-- the empty bucket and none become credit.
		Bucket.Credit(b, 2.1, 2.1)
		expect(b.Credit).toBe(0)
		-- In 3.1 seconds the refill after grace is 30. Filling the bucket takes 20 and
		-- leaves 10 as credit.
		local c = Bucket.New(10, 20, 0)
		Bucket.Take(c, 20, 0)
		Bucket.Credit(c, 3.1, 3.1)
		expect(c.Credit).toBeCloseTo(10, 6)
	end)

	it("gives back five seconds' worth at most, of what was thrown away and not of the gap", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Credit(b, 60, 60)
		expect(b.Credit).toBeCloseTo(50, 6)
		local c = Bucket.New(10, 20, 0)
		Bucket.Take(c, 20, 0)
		-- Of 60 tokens, 20 fill the bucket and one covers the grace period, leaving 39.
		Bucket.Credit(c, 6, 6)
		expect(c.Credit).toBeCloseTo(39, 6)
	end)

	it("gives each token back once, also when the bucket was used during the gap", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Take(b, 20, 3) -- frame served from the backlog
		Bucket.Credit(b, 4, 4)
		-- The last second of refill already counts towards the token balance.
		expect(b.Credit).toBe(0)
		-- Gate.level and Records.take record overflow when they settle a full bucket.
		b.Spilled = 15
		Bucket.Credit(b, 4, 4)
		expect({ b.Tokens, b.Credit, b.Spilled }).toEqual({ 10, 14, 0 })
		expect(Bucket.Take(b, 24, 4)).toBe(true)
		-- The first Heartbeat after a stall can see a gap a frame has already reported.
		Bucket.Credit(b, 4, 4)
		expect(Bucket.Available(b, 4)).toBe(0)
	end)

	it("gives back no more than came in during the gap", function()
		local b = Bucket.New(10, 20, 0)
		b.Spilled = 1000
		Bucket.Credit(b, 1, 1)
		expect(b.Credit).toBeCloseTo(9, 6)
	end)

	it("adds to a credit that still holds, five seconds' worth together, and replaces one that has expired", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Credit(b, 2, 2)
		expect({ b.Credit, b.CreditUntil }).toEqual({ 19, 12 })
		Bucket.Credit(b, 1, 7)
		expect({ b.Credit, b.CreditUntil, b.Spilled }).toEqual({ 28, 17, 0 })
		expect(Bucket.Take(b, 28, 7)).toBe(true) -- 20 tokens and 8 from credit
		Bucket.Credit(b, 2, 12)
		expect({ b.Credit, b.CreditUntil }).toEqual({ 39, 22 })
		Bucket.Credit(b, 4, 16)
		expect({ b.Credit, b.CreditUntil }).toEqual({ 50, 26 })
		Bucket.Credit(b, 0.1, 17) -- entire gap within the grace period
		expect({ b.Credit, b.CreditUntil, b.Spilled }).toEqual({ 50, 26, 10 })
		Bucket.Credit(b, 1, 26)
		expect({ b.Credit, b.CreditUntil, b.Spilled }).toEqual({ 9, 36, 0 })
	end)

	it("lets through no more than the burst and what came in, whatever it is used for", function()
		local random = Random.new(23)
		local over, highest = -math.huge, 0
		for _ = 1, 60 do
			local rate, cap = random:NextInteger(5, 50), random:NextInteger(5, 100)
			local b = Bucket.New(rate, cap, 0)
			local now, taken = 0, 0
			for _ = 1, 300 do
				now += random:NextNumber(0, if random:NextInteger(1, 8) == 1 then 6 else 0.4)
				local kind = random:NextInteger(1, 3)
				if kind == 1 then
					Bucket.Credit(b, random:NextNumber(0, 8), now)
				-- Settle the bucket as Gate.level and Records.take do.
				elseif kind == 2 then
					local tokens = b.Tokens + (now - b.Last) * rate
					b.Spilled += math.max(0, tokens - cap)
					b.Tokens, b.Last = math.min(tokens, cap), now
				else
					local cost = Bucket.Available(b, now) * (1 - 1e-9)
					if Bucket.Take(b, cost, now) then
						taken += cost
					end
				end
				over = math.max(over, taken - (cap + rate * now))
				highest = math.max(highest, b.Credit / rate)
			end
		end
		expect(over <= 1e-6).toBe(true)
		expect(highest).toBeCloseTo(Defaults.Caps.GapCreditMaxSeconds, 6)
	end)

	it("is spent only after the tokens, and expires after 10 s", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Credit(b, 1.1, 1.1)
		expect(Bucket.Available(b, 1.1)).toBeCloseTo(30, 6)
		expect(Bucket.Take(b, 25, 1.1)).toBe(true)
		expect(b.Tokens).toBe(0)
		expect(b.Credit).toBeCloseTo(5, 6)
		-- At 11 seconds the 5 credits still supplement 20 refilled tokens. By 11.2
		-- seconds they expire and 20 cannot cover 25.
		expect(Bucket.Available(b, 11)).toBeCloseTo(25, 6)
		expect(Bucket.Take(b, 25, 11.2)).toBe(false)
		expect(b.Credit).toBe(0)
	end)

	it("ignores gaps under the grace", function()
		local b = Bucket.New(10, 20, 0)
		Bucket.Credit(b, 0.05, 1)
		expect(b.Credit).toBe(0)
	end)
end)

describe("Bucket.SetRate", function()
	it("settles elapsed time at the old rate, then applies the new rate, cap and debt floor", function()
		local b = Bucket.New(100, 1000, 0, 1, -1000)
		Bucket.Debit(b, 1000, 0)
		-- Two seconds at the old rate of 100 earn 200 tokens, below the new cap of 500.
		Bucket.SetRate(b, 200, 500, 2)
		expect(b.Tokens).toBe(200)
		expect(b.Rate).toBe(200)
		expect(b.Cap).toBe(500)
		expect(b.Floor).toBe(-500)
		expect(Bucket.Available(b, 3)).toBe(400)
	end)
end)

describe("Budget.MedianEstAvailable", function()
	it("is the lower median of Bucket.Available over established sessions, live gap credit included", function()
		local Budget = require(Signet.Sched.Budget)
		local now = 100
		local function session(tokens: number, credit: number, untilAt: number, state: string?)
			local b = Bucket.New(32768, 65536, now - 0.5, 1, -65536)
			b.Tokens, b.Last, b.Credit, b.CreditUntil = tokens, now - 0.5, credit, untilAt
			return { State = state or "Est", Bucket = b }
		end
		local a, b, c = session(100, 0, 0), session(65536, 4000, now + 1), session(-50000, 60000, now + 1)
		local rt: any = { Sched = {}, Sessions = { a = a, b = b, c = c, d = session(0, 0, 0, "Await") } }
		Budget.InitRuntime(rt)
		local function median(): number
			local list = {}
			for _, s in { a, b, c } do
				table.insert(list, Bucket.Available(s.Bucket, now))
			end
			table.sort(list)
			return list[2]
		end
		local got = { Budget.MedianEstAvailable(rt, now), median() }
		c.Bucket.CreditUntil = now -- expired credit no longer counts
		table.insert(got, Budget.MedianEstAvailable(rt, now))
		table.insert(got, median())
		expect(got).toEqual({ 26384, 26384, 16484, 16484 })
	end)

	it("is the shared balance when every established session has the same one, and sorts once one differs", function()
		local Budget = require(Signet.Sched.Budget)
		local now = 100
		local sessions = {}
		for i = 1, 5 do
			local b = Bucket.New(32768, 65536, now - 0.25, 1, -65536)
			b.Tokens = 1000.5
			sessions[i] = { State = if i == 3 then "Await" else "Est", Bucket = b }
		end
		local rt: any = { Sched = {}, Sessions = sessions }
		Budget.InitRuntime(rt)
		local got = { Budget.MedianEstAvailable(rt, now) }
		sessions[3].State = "Est"
		Budget.Moved(rt, sessions[3])
		sessions[3].Bucket.Tokens = -20
		table.insert(got, Budget.MedianEstAvailable(rt, now))
		sessions[5].Bucket.Tokens = -30
		sessions[4].Bucket.Tokens = -10
		table.insert(got, Budget.MedianEstAvailable(rt, now))
		expect(got).toEqual({ 1000.5 + 8192, 1000.5 + 8192, -10 + 8192 })
	end)
end)
