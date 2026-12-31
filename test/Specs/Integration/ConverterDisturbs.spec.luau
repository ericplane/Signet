--!nonstrict
-- A converter or metatable can send again or change the first session while FireAll
-- encodes. Other players must still receive both the first send and later sends through
-- the armed closure.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local Net = Harness.Net
local t = Net.T

local during: (() -> ())? = nil
local function same(v)
	return v
end
local Disturbing = t.Wrap(t.U16, function(v)
	local fn = during
	during = nil
	if fn ~= nil then
		fn()
	end
	return v
end, same)
local Bundle = Net.Define("IntegrationConverterDisturbs", {
	Flat = Net.ToClient(t.Struct({ x = t.U16 })),
	Evt = Net.ToClient(Disturbing),
	Shared = Net.ToClient(Disturbing, { Broadcast = "Always" }),
	Loose = Net.ToClient(Disturbing, { Delivery = "Unreliable" }),
})

local track = Harness.Tracker()
afterEach(function()
	during = nil
	track.Cleanup()
end)

describe("a converter that disturbs the first recipient of a FireAll", function()
	for _, armed in { false, true } do
		local when = if armed then "armed" else "first"
		local function begin()
			local sim = track.Loopback(Bundle, { Players = 2 })
			local got = {}
			for _, player in sim.Players do
				got[player] = {}
				sim.As(player).Evt.On(function(v)
					table.insert(got[player], v)
				end)
			end
			if armed then
				sim.Server.Evt.FireAll(1)
				sim.Step(2)
			end
			local first = next(Harness.Server(sim).Sessions)
			local other = if first == sim.Players[1] then sim.Players[2] else sim.Players[1]
			return sim, first, function()
				local values = got[other]
				return values[#values]
			end
		end

		it(`by lifting its quarantine still reaches the others ({when} send)`, function()
			local sim, first, last = begin()
			sim.ServerNet.Server.Flag(first, "test", "Critical")
			during = function()
				sim.ServerNet.Server.Unquarantine(first)
			end
			sim.Server.Evt.FireAll(2)
			sim.Step(10)
			expect(last()).toBe(2)
		end)

		it(`by removing it still reaches the others ({when} send)`, function()
			local sim, first, last = begin()
			during = function()
				sim.RemovePlayer(first)
			end
			sim.Server.Evt.FireAll(2)
			sim.Step(4)
			expect(last()).toBe(2)
		end)

		it(`from a payload's __index still reaches the others ({when} send)`, function()
			local sim, first = begin()
			local got = {}
			for _, player in sim.Players do
				if player ~= first then
					sim.As(player).Flat.On(function(v)
						table.insert(got, v.x)
					end)
				end
			end
			if armed then
				sim.Server.Flat.FireAll({ x = 1 })
			end
			local once = true
			sim.Server.Flat.FireAll(setmetatable({}, {
				__index = function(_, key)
					if once then
						once = false
						sim.ServerNet.Server.Flag(first, "test", "Critical")
						sim.ServerNet.Server.Unquarantine(first)
					end
					return if key == "x" then 42 else nil
				end,
			}))
			sim.Step(4)
			expect(got).toEqual(if armed then { 1, 42 } else { 42 })
		end)

		it(`by yielding in a thread that is then closed leaves no scratch stream leased ({when} send)`, function()
			local sim, _, last = begin()
			during = coroutine.yield
			local thread = coroutine.create(sim.Server.Evt.FireAll)
			coroutine.resume(thread, 2)
			expect(coroutine.status(thread)).toBe("suspended")
			coroutine.close(thread)
			sim.Step(1)
			expect({ Stream.Encoding(), Stream.Depth() }).toEqual({ 0, 0 })
			sim.Server.Evt.FireAll(3)
			sim.Step(3)
			expect(last()).toBe(3)
		end)
	end

	it("an armed FireAll made inside another send's converter reaches everyone with its own value", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local first = next(Harness.Server(sim).Sessions)
		local got = {}
		for i, player in sim.Players do
			got[i] = {}
			sim.As(player).Flat.On(function(v)
				table.insert(got[i], v.x)
			end)
		end
		sim.Server.Flat.FireAll({ x = 1 })
		-- The inner send waits in the stream the outer send is writing to.
		sim.Server.Flat.Fire(first, { x = 2 })
		during = function()
			sim.Server.Flat.FireAll({ x = 3 })
		end
		sim.Server.Evt.Fire(first, 4)
		sim.Step(3)
		for i, player in sim.Players do
			expect(got[i]).toEqual(if player == first then { 1, 2, 3 } else { 1, 3 })
		end
	end)

	for _, name in { "Shared", "Loose" } do
		it(`a broadcast made after the converter added a hook is not written over ({name})`, function()
			local sim = track.Loopback(Bundle, { Players = 2 })
			local got = {}
			for i, player in sim.Players do
				got[i] = {}
				sim.As(player)[name].On(function(v)
					table.insert(got[i], v)
				end)
			end
			-- The third send encodes directly into the shared stream.
			for v = 1, 3 do
				sim.Server[name].FireAll(v)
				sim.Step(3)
			end
			during = function()
				local hook = sim.ServerNet.Use({ Name = "Passing", Outbound = function() end })
				sim.Server[name].FireAll(4)
				hook:Disconnect()
			end
			sim.Server[name].FireAll(5)
			sim.Step(3)
			expect(got).toEqual({ { 1, 2, 3, 4, 5 }, { 1, 2, 3, 4, 5 } })
		end)
	end
end)
