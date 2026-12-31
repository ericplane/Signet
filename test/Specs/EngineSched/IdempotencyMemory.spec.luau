--!nonstrict
-- A retry must never run the handler twice. Keep the idempotency record even when the
-- memory ceiling prevents a charge, then refund only what the player paid.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Idempotency = Fakes.Sched.Idempotency

Fakes.Hooks(JestGlobals)

-- The fake Charge always succeeds, so use the two rules from Session/PlayerState.
local function setup()
	local rt = Fakes.Runtime("Server")
	local ps = Fakes.PlayerState(rt, Fakes.Player())
	local ms = Fakes.Member(rt, { Kind = "Call", Idempotent = true, Timeout = 10 })
	Fakes.Set("PlayerState.Charge", function(_, state, bytes)
		if bytes <= 0 then
			return true
		end
		local after = state.Memory + bytes
		if not (after <= rt.Config.Server.MemoryCeiling) then
			rt.Stats.Security.MemoryCeilingHits = (rt.Stats.Security.MemoryCeilingHits or 0) + 1
			return false
		end
		state.Memory = after
		return true
	end)
	Fakes.Set("PlayerState.Release", function(_, state, bytes)
		state.Memory = math.max(0, state.Memory - bytes)
	end)
	return rt, ps, ms
end

describe("Idempotency memory", function()
	it("releases nothing for a record the ceiling never charged", function()
		local rt, ps, ms = setup()
		local ceiling = rt.Config.Server.MemoryCeiling
		ps.Memory = ceiling -- other queues fill the allowance
		local record = Idempotency.Begin(rt, ps, ms, "k")
		Idempotency.Finish(rt, ps, record, 0, buffer.create(200), 200, nil)
		expect(ps.Memory).toBe(ceiling)
		Idempotency.Expire(rt, ps, rt.Clock.Now() + 121)
		expect((Idempotency.Lookup(rt, ps, ms, "k"))).toBe("New")
		-- Other queues still hold every byte, so the balance must stay at the ceiling.
		expect(ps.Memory).toBe(ceiling)
	end)

	it("Clear releases what was charged, no more", function()
		local rt, ps, ms = setup()
		local charged = Idempotency.Begin(rt, ps, ms, "a")
		Idempotency.Finish(rt, ps, charged, 0, buffer.create(50), 50, nil)
		local own = ps.Memory
		expect(own).toBe(96 + 50)
		local ceiling = rt.Config.Server.MemoryCeiling
		ps.Memory = ceiling
		local refused = Idempotency.Begin(rt, ps, ms, "b")
		Idempotency.Finish(rt, ps, refused, 0, buffer.create(70), 70, nil)
		Idempotency.Clear(rt, ps)
		expect(ps.Memory).toBe(ceiling - own)
	end)

	it("counts one ceiling hit for each refused charge", function()
		local rt, ps, ms = setup()
		ps.Memory = rt.Config.Server.MemoryCeiling
		local hits = rt.Stats.Security.MemoryCeilingHits or 0
		local record = Idempotency.Begin(rt, ps, ms, "k")
		Idempotency.Finish(rt, ps, record, 0, buffer.create(200), 200, nil)
		expect((rt.Stats.Security.MemoryCeilingHits or 0) - hits).toBe(2)
	end)
end)
