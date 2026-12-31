--!nonstrict
-- Gate keeps a player's buckets in the array part of PlayerState. Compare the in-place
-- calculations with Gate/Bucket so both follow the same rules.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Bank = require(Signet.Gate.Bank)
local Bucket = require(Signet.Gate.Bucket)
local Gate = require(Signet.Gate.Gate)
local MIN_CHARGE = require(Signet.Core.Defaults).Caps.MinFrameCharge
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
-- A running game cannot read a script's Source.
local itLune = if TestHost.IsLune then it else it.skip

local BUCKETS = { "RFRAMES", "RBYTES", "HEAP", "EVENTS", "CPU", "UFRAMES", "UBYTES" }

describe("The slots of a player's array", function()
	it("are apart, eight behind each bucket's", function()
		local used, count = {}, 0
		for name, slot in Bank.Slots do
			count += 1
			local bucket = table.find(BUCKETS, name) ~= nil
			for at = if bucket then slot + 1 else slot, if bucket then slot + 8 else slot do
				expect(`{name} shares {used[at]}`).toBe(`{name} shares nil`)
				used[at] = name
			end
		end
		expect(count).toBe(#BUCKETS + 8)
	end)

	itLune("have the same numbers in every module", function()
		local checked = {}
		for _, path in { "Gate/Bank", "Gate/Gate", "Wire/Records", "Sched/FlushServer" } do
			local names = string.split(path, "/")
			local source = Signet[names[1]][names[2]].Source
			for left, right in string.gmatch(source, "\nlocal ([A-Z][A-Z, ]*) = ([%d, ]+)") do
				local a, b = string.split(left, ", "), string.split(right, ", ")
				for i, name in a do
					-- FlushServer also declares Stream.Air slots with some of these
					-- names.
					local air = path == "Sched/FlushServer" and a[1] ~= "ANSWERED"
					if Bank.Slots[name] ~= nil and #a == #b and not air then
						checked[path] = (checked[path] or 0) + 1
						expect(`{path}: {name} = {tonumber(b[i])}`).toBe(`{path}: {name} = {Bank.Slots[name]}`)
					end
				end
			end
		end
		expect(checked).toEqual({
			["Gate/Bank"] = 4,
			["Gate/Gate"] = 13,
			["Wire/Records"] = 2,
			["Sched/FlushServer"] = 2,
		})
	end)
end)

describe("Bank", function()
	it("keeps a bucket as it was set, and runs Bucket's functions on it", function()
		local ps: any = {}
		for i, name in BUCKETS do
			local b = Bucket.New(100 * i, 10 * i, i, 1.1, -i)
			b.Credit, b.CreditUntil, b.Spilled = i / 2, i + 5, i / 4
			Bank.Set(ps, Bank.Slots[name], b)
		end
		for i, name in BUCKETS do
			local fresh: any = {}
			Bank.New(fresh, Bank.Slots[name], 100 * i, 10 * i, i, 1.1, -i)
			expect(Bank.Get(fresh, Bank.Slots[name])).toEqual(Bucket.New(100 * i, 10 * i, i, 1.1, -i))
			local want = Bucket.New(100 * i, 10 * i, i, 1.1, -i)
			want.Credit, want.CreditUntil, want.Spilled = i / 2, i + 5, i / 4
			expect(Bank.Get(ps, Bank.Slots[name])).toEqual(want)
			expect(Bank.Do(Bucket.Take, ps, Bank.Slots[name], 3, i)).toBe(Bucket.Take(want, 3, i))
			Bank.Do(Bucket.Debit, ps, Bank.Slots[name], 1000, i + 1, -7)
			Bucket.Debit(want, 1000, i + 1, -7)
			expect(Bank.Get(ps, Bank.Slots[name])).toEqual(want)
		end
	end)

	it("Level refills as Bucket.Take does, and notes what found the bucket full", function()
		local random = Random.new(6)
		for _ = 1, 2000 do
			local cap, now = random:NextInteger(1, 50), 100
			local b = Bucket.New(random:NextInteger(0, 300), cap, now - random:NextInteger(-1, 3) / 10)
			b.Tokens = math.min(random:NextInteger(-2, 2 * cap) / 2, cap)
			local ps: any = {}
			Bank.Set(ps, Bank.Slots.EVENTS, b)
			b.Spilled = math.max(b.Tokens + math.max(now - b.Last, 0) * b.Rate - cap, 0)
			Bucket.Take(b, 0, now)
			expect(Bank.Level(ps, Bank.Slots.EVENTS, now)).toBe(b.Tokens)
			expect(Bank.Get(ps, Bank.Slots.EVENTS)).toEqual(b)
		end
	end)

	it("Close forgets the session it was open for", function()
		local known = {}
		local ps: any = { known, {}, {}, 3, {}, known }
		Bank.Close(ps)
		expect({ ps[1], ps[2], ps[3] }).toEqual({ false, false, false })
		expect(ps[6]).toBe(known)
		ps[1] = known
		Bank.Forget(ps)
		expect({ ps[1], ps[6] }).toEqual({ false, false })
		Bank.Close(nil)
		Bank.Forget(nil)
	end)
end)

describe("Admission", function()
	it("takes from the four buckets what Bucket's functions take, over 20,000 states", function()
		local random = Random.new(4)
		local admitted, short = 0, 0
		local session: any = { AmpMax = 1, RefAmpMax = 0 }
		for _ = 1, 20000 do
			local ps: any, twin, last = {}, {}, {}
			local now = 100
			for _, name in BUCKETS do
				local cap = random:NextInteger(1, 200)
				local b = Bucket.New(random:NextInteger(0, 300), cap, now - random:NextInteger(-1, 3) / 10)
				b.Tokens = random:NextInteger(-2, 2 * cap) / 2
				b.Tokens = math.min(b.Tokens, cap)
				if random:NextInteger(1, 3) == 1 then
					b.Credit, b.CreditUntil = random:NextInteger(1, 100), now + random:NextInteger(-1, 1)
				end
				twin[name], last[name] = b, b.Last
				Bank.Set(ps, Bank.Slots[name], b)
			end
			session.AmpMax, session.RefAmpMax = random:NextInteger(0, 3), random:NextInteger(0, 4)
			local len, refs = random:NextInteger(1, 90), random:NextInteger(0, 3)
			local charge = math.max(MIN_CHARGE, len)
			local reserve = math.min(len * session.AmpMax + refs * session.RefAmpMax, twin.HEAP.Cap)
			local want = false
			if Bucket.Take(twin.RFRAMES, 1, now) then
				if Bucket.Take(twin.RBYTES, charge, now) then
					if reserve == 0 or Bucket.Take(twin.HEAP, reserve, now) then
						want = Bucket.Available(twin.EVENTS, now) >= 1
						if not want and reserve > 0 then
							Bucket.Refund(twin.HEAP, reserve)
						end
					end
					if not want then
						Bucket.Refund(twin.RBYTES, charge)
					end
				end
				if not want then
					Bucket.Refund(twin.RFRAMES, 1)
				end
			end
			local g = { Reserved = -1 }
			expect(Gate.AdmitR({ Gate = g } :: any, ps, session, len, now, refs)).toBe(want)
			expect(g.Reserved).toBe(if want then reserve else -1)
			for _, name in { "RFRAMES", "RBYTES", "HEAP", "EVENTS" } do
				local got, b: any = Bank.Get(ps, Bank.Slots[name]) :: any, twin[name]
				-- An untouched bucket can have an older timestamp. Compare both
				-- balances at the same time.
				if Bucket.Available(got, now) ~= Bucket.Available(b, now) or got.Credit ~= b.Credit then
					error(`{name}: {got.Tokens} at {got.Last}, not {b.Tokens} at {b.Last}`)
				elseif got.Last < last[name] then
					error(`{name}: its time went back from {last[name]} to {got.Last}`)
				end
			end
			admitted += if want then 1 else 0
			short += if want then 0 else 1
		end
		expect(admitted > 3000 and short > 3000).toBe(true)
	end)
end)
