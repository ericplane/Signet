--!nonstrict
-- Check how calls with the same member and key share a running handler or a cached
-- reply, and when the cache releases memory.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Idempotency = Fakes.Sched.Idempotency

Fakes.Hooks(JestGlobals)

local function setup()
	local rt = Fakes.Runtime("Server")
	local ps = Fakes.PlayerState(rt, Fakes.Player())
	local ms = Fakes.Member(rt, { Kind = "Call", Idempotent = true, Timeout = 10 })
	return rt, ps, ms
end

describe("Idempotency", function()
	it("New -> Running -> Done, keyed by (member, key)", function()
		local rt, ps, ms = setup()
		local other = Fakes.Member(rt, { Kind = "Call", Idempotent = true })
		expect((Idempotency.Lookup(rt, ps, ms, "k"))).toBe("New")
		local record = Idempotency.Begin(rt, ps, ms, "k")
		expect((Idempotency.Lookup(rt, ps, ms, "k"))).toBe("Running")
		expect((Idempotency.Lookup(rt, ps, other, "k"))).toBe("New")
		local body = buffer.fromstring("reply")
		local ref = {}
		Idempotency.Finish(rt, ps, record, 0, body, 5, { ref })
		-- Reuse the caller's scratch buffer to verify that the cache keeps a copy.
		buffer.writeu8(body, 0, 0)
		local state, stored = Idempotency.Lookup(rt, ps, ms, "k")
		expect(state).toBe("Done")
		expect(buffer.tostring(stored.Body)).toBe("reply")
		expect(stored.Refs[1]).toBe(ref)
		expect(ps.IdemBytes).toBe(5)
		-- The reply lives for 120 seconds or four times Timeout, whichever is longer.
		expect(stored.Expires).toBe(rt.Clock.Now() + 120)
	end)

	it("a record that made way for a new one of its key takes nothing with it when it ends", function()
		local rt, ps, ms = setup()
		local old = Idempotency.Begin(rt, ps, ms, "k")
		Idempotency.Fail(rt, ps, old)
		local new = Idempotency.Begin(rt, ps, ms, "k")
		local count, memory = ps.IdemCount, ps.Memory
		Idempotency.Fail(rt, ps, old)
		expect({ ps.IdemCount, ps.Memory }).toEqual({ count, memory })
		local state, found = Idempotency.Lookup(rt, ps, ms, "k")
		expect({ state, found == new }).toEqual({ "Running", true })
	end)

	it("parks at most 32 duplicates per record", function()
		local rt, ps, ms = setup()
		local record = Idempotency.Begin(rt, ps, ms, "k")
		for corr = 1, 32 do
			expect(Idempotency.Park(rt, record, corr)).toBe(true)
		end
		expect(Idempotency.Park(rt, record, 33)).toBe(false)
	end)

	it("evicts the oldest COMPLETED record when 64 are live, and is Full when all run", function()
		local rt, ps, ms = setup()
		local records = {}
		for i = 1, 64 do
			Fakes.Advance(rt, 1)
			records[i] = Idempotency.Begin(rt, ps, ms, "k" .. i)
		end
		expect((Idempotency.Lookup(rt, ps, ms, "new"))).toBe("Full")
		Idempotency.Finish(rt, ps, records[5], 0, nil, 0, nil)
		Fakes.Advance(rt, 1)
		Idempotency.Finish(rt, ps, records[10], 0, nil, 0, nil)
		expect((Idempotency.Lookup(rt, ps, ms, "new"))).toBe("New")
		expect((Idempotency.Lookup(rt, ps, ms, "k5"))).toBe("Done")
		Idempotency.Begin(rt, ps, ms, "new")
		expect((Idempotency.Lookup(rt, ps, ms, "k10"))).toBe("Done")
		expect((Idempotency.Lookup(rt, ps, ms, "k5"))).toBe("New")
	end)

	it("keeps stored replies within 256 KB per player", function()
		local rt, ps, ms = setup()
		local big = buffer.create(100000)
		for i = 1, 3 do
			Fakes.Advance(rt, 1)
			local record = Idempotency.Begin(rt, ps, ms, "k" .. i)
			Idempotency.Finish(rt, ps, record, 0, big, 100000, nil)
		end
		expect(ps.IdemBytes <= 262144).toBe(true)
		expect((Idempotency.Lookup(rt, ps, ms, "k1"))).toBe("New")
		expect((Idempotency.Lookup(rt, ps, ms, "k3"))).toBe("Done")
	end)

	it("Fail deletes; Expire drops completed records only; Clear empties and releases memory", function()
		local rt, ps, ms = setup()
		local failed = Idempotency.Begin(rt, ps, ms, "a")
		Idempotency.Fail(rt, ps, failed)
		expect((Idempotency.Lookup(rt, ps, ms, "a"))).toBe("New")
		local done = Idempotency.Begin(rt, ps, ms, "b")
		Idempotency.Finish(rt, ps, done, 0, buffer.create(4), 4, nil)
		Idempotency.Begin(rt, ps, ms, "c")
		Idempotency.Expire(rt, ps, rt.Clock.Now() + 121)
		expect(ps.Idempotency[ms.FullName .. "\0b"]).toBeNil()
		expect(ps.Idempotency[ms.FullName .. "\0c"]).never.toBeNil()
		Idempotency.Clear(rt, ps)
		expect(ps.IdemCount).toBe(0)
		expect(next(ps.Idempotency)).toBeNil()
		expect(ps.Memory).toBe(0)
	end)
end)
