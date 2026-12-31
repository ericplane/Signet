--!nonstrict
-- Cooldown keeps a schedule: an event may come early by Slack, and the time it was
-- early is added to the next wait.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, context, identity = S.fakePlayer, S.context, S.identity

-- Sends an event every 60 Hz frame for `seconds` and counts those that pass.
local function spam(guard, player, seconds: number): number
	local passed = 0
	for frame = 0, math.ceil(seconds * 60) - 1 do
		if guard(player, nil, context(100 + frame / 60, 0)) then
			passed += 1
		end
	end
	return passed
end

describe("SignetGuards.Cooldown's schedule", function()
	it("lets an event come 0.1 s early and adds that time to the next wait", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10.89, 0))).toBe(false)
		expect(guard(player, nil, context(10.91, 0))).toBe(true)
		-- The next event is due at 12, not at 11.91.
		expect(guard(player, nil, context(11.89, 0))).toBe(false)
		expect(guard(player, nil, context(11.91, 0))).toBe(true)
	end)

	it("counts from the event when it came late", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(15, 0))).toBe(true)
		expect(guard(player, nil, context(15.89, 0))).toBe(false)
		expect(guard(player, nil, context(15.91, 0))).toBe(true)
	end)

	it("counts Slack for at most half of seconds", function()
		local player = fakePlayer()
		local wide = Guards.Cooldown(1, { Slack = 0.9 })
		expect(wide(player, nil, context(10, 0))).toBe(true)
		expect(wide(player, nil, context(10.49, 0))).toBe(false)
		expect(wide(player, nil, context(10.51, 0))).toBe(true)
		-- The default of 0.1 s becomes 0.05 s for a cooldown of 0.1 s.
		local quick = Guards.Cooldown(0.1)
		expect(quick(player, nil, context(10, 0))).toBe(true)
		expect(quick(player, nil, context(10.04, 0))).toBe(false)
		expect(quick(player, nil, context(10.06, 0))).toBe(true)
	end)

	it("goes by the wait that is running, not by the one that the next event asks for", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(identity, { Slack = 0.2 })
		-- After 0.05 s the next event may come 0.025 s early, however long it waits itself.
		expect(guard(player, 0.05, context(10, 0))).toBe(true)
		expect(guard(player, 1.5, context(10, 0))).toBe(false)
		expect(guard(player, 1.5, context(10.03, 0))).toBe(true)
		-- That one is due at 11.55 and lets the next come at 11.35.
		expect(guard(player, 0.05, context(11.3, 0))).toBe(false)
		expect(guard(player, 0.05, context(11.4, 0))).toBe(true)
	end)

	it("accepts a cooldown shorter than the default Slack", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1 / 60)
		expect(guard(player, nil, context(10, 0))).toBe(true)
		expect(guard(player, nil, context(10.005, 0))).toBe(false)
		expect(guard(player, nil, context(10.02, 0))).toBe(true)
	end)

	it("a refused event moves nothing", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1, { Slack = 0 })
		expect(guard(player, nil, context(10, 0))).toBe(true)
		for i = 1, 9 do
			expect(guard(player, nil, context(10 + i * 0.1, 0))).toBe(false)
		end
		expect(guard(player, nil, context(11, 0))).toBe(true)
	end)

	it("never refuses an honest player whose jitter stays below Slack", function()
		local random = Random.new(1230)
		for _, seconds in { 0.1, 0.25, 0.5, 1 } do
			local guard, player = Guards.Cooldown(seconds), fakePlayer()
			local slack = math.min(0.1, seconds / 2)
			local arrived, refused = 0, 0
			for i = 0, 999 do
				-- Events keep their order, so a late one can hold back the next.
				arrived = math.max(arrived, 100 + i * seconds + random:NextNumber(0, slack * 0.99))
				if not guard(player, nil, context(arrived, 0)) then
					refused += 1
				end
			end
			expect({ seconds, refused }).toEqual({ seconds, 0 })
		end
	end)

	it("gives a spammer one event per `seconds`, plus the one that Slack brings forward", function()
		-- Without Slack the events pass at 0, 0.5, ... 9.5 s.
		expect(spam(Guards.Cooldown(0.5, { Slack = 0 }), fakePlayer(), 10)).toBe(20)
		-- With it they pass at 0, 0.4, 0.9, ... 9.9 s, however long the spam lasts.
		expect(spam(Guards.Cooldown(0.5), fakePlayer(), 10)).toBe(21)
		expect(spam(Guards.Cooldown(0.5), fakePlayer(), 100)).toBe(201)
	end)

	it("one guard on two events is one cooldown", function()
		local player = fakePlayer()
		local shared = Guards.Cooldown(1)
		local swing, cast = context(100, 0), context(100.5, 0)
		swing.Event, cast.Event = "Combat.Swing", "Combat.Cast"
		expect(shared(player, nil, swing)).toBe(true)
		expect(shared(player, nil, cast)).toBe(false)
		cast.Now = 101
		expect(shared(player, nil, cast)).toBe(true)
	end)

	it("keeps a schedule for every key", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(1, { Key = identity })
		expect(guard(player, "Dash", context(10, 0))).toBe(true)
		expect(guard(player, "Dash", context(10.91, 0))).toBe(true)
		expect(guard(player, "Jump", context(11, 0))).toBe(true)
		expect(guard(player, "Dash", context(11.89, 0))).toBe(false)
		expect(guard(player, "Jump", context(11.91, 0))).toBe(true)
	end)
end)
