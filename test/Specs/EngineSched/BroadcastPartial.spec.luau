--!nonstrict
-- While a player loads, a large broadcast takes one FireClient call per recipient. If a
-- call throws, the next flush must reach just the players still waiting for the frame.
local RS = game:GetService("ReplicatedStorage")
local AIR = require(RS.Packages.Signet.Sched.Stream).Air
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Mock = require(RS.DevPackages.SignetTest.MockNet)
local Net = require(RS.Packages.Signet)
local describe, it, expect = Jest.describe, Jest.it, Jest.expect
local bundle = Net.Define("ServerPartialCheck", {
	Map = Net.ToClient(Net.T.Buffer(4096)),
}, { Audience = "Everyone" })

-- The scheduler table must fit in 64 hash slots.
local function schedulerSize(s)
	local set, count = {}, 0
	for k in s do
		set[k] = true
	end
	for _, name in { "Lean", "BEditAt", "BEditOld", "Loading", "EmitTx", "EmitProfile", "ProfileRef" } do
		set[name] = true
	end
	for _ in set do
		count += 1
	end
	return count
end

local function payload(v)
	local b = buffer.create(1450)
	buffer.fill(b, 0, v)
	return b
end

describe("a broadcast that a throw cuts off between two players", function()
	for _, mode in { "Off", "Integrity" } do
		it(`keeps a staged join behind the pending broadcast through retries ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 2, Seed = 7, Manual = true })
			sim.Run(0.75)
			local rt = sim._ServerRuntime
			local slow = sim.AddPlayer({ LoadDelay = 0.1 })
			local got, established = {}, {}
			sim.As(slow).Map.On(function(v)
				table.insert(got, buffer.readu8(v, 0))
			end)
			sim.As(sim.Players[1]).Map.On(function(v)
				table.insert(established, buffer.readu8(v, 0))
			end)
			local fire = rt.Transport.FireClient
			local calls = 0
			rt.Transport.FireClient = function(lane, player, b, ...)
				if lane == "B" then
					calls += 1
					if calls > 1 and calls <= 3 then
						error("refused")
					end
				end
				return fire(lane, player, b, ...)
			end
			sim.Server.Map.FireAll(payload(77))
			for _ = 1, 4 do
				Mock.Step(sim._MockNet)
			end
			sim.Server.Map.FireAll(payload(78))
			sim.Run(1)
			expect(calls >= 4).toBe(true)
			expect(got).toEqual({ 77, 78 })
			expect(established).toEqual(got)
			sim.Destroy()
		end)
		for _, leave in { false, true } do
			it(`skips completed recipients after a throw ({mode}, last loading player leaves {leave})`, function()
				local sim = Test.Loopback(bundle, { Mode = mode, Players = 3, Seed = 7 })
				sim.Step(10)
				local rt = sim._ServerRuntime
				local calls, errors, listeners = 0, 0, {}
				for _, player in sim.Players do
					local got = {}
					table.insert(listeners, got)
					sim.As(player).Map.On(function(v)
						table.insert(got, buffer.readu8(v, 0))
					end)
				end
				local slow = Mock.AddPlayer(sim._MockNet, { LoadDelay = 4 })
				local fire = rt.Transport.FireClient
				rt.Transport.FireClient = function(lane, player, b, ...)
					if lane == "B" then
						calls += 1
						if calls == 2 then
							errors += 1
							error("transport refused this one recipient")
						end
					end
					return fire(lane, player, b, ...)
				end
				-- A resting server would flush twice in this step.
				rt.Sched.Air[AIR.RESTING] = false
				sim.Server.Map.FireAll(payload(23))
				Mock.Step(sim._MockNet)
				expect(errors).toBe(1)
				expect(#rt.Sched.BFrames).toBe(1)
				if leave then
					Mock.RemovePlayer(sim._MockNet, slow)
				end
				sim.Server.Map.FireAll(payload(24))
				for _ = 1, 8 do
					Mock.Step(sim._MockNet)
				end
				expect(#rt.Sched.BFrames).toBe(0)
				expect(schedulerSize(rt.Sched) <= 64).toBe(true)
				for _, got in listeners do
					expect(got).toEqual({ 23, 24 })
				end
				sim.Destroy()
			end)
		end
	end
end)
