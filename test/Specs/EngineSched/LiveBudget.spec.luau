--!nonstrict
-- Net.Configure takes effect immediately. The next flush must charge broadcasts against
-- the new outbound budget.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Mock = require(RS.DevPackages.SignetTest.MockNet)
local Net = require(RS.Packages.Signet)
local describe, it, expect = Jest.describe, Jest.it, Jest.expect
local bundle = Net.Define("ServerLiveBudgetCheck", {
	Map = Net.ToClient(Net.T.Buffer(16384)),
	Puff = Net.ToClient(Net.T.U8, { Delivery = "Unreliable" }),
}, { Audience = "Everyone" })

describe("a changed outbound limit", function()
	for _, mode in { "Off", "Integrity" } do
		it(`spends the newly reduced burst before deciding whether V fits ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 1, Seed = 7 })
			sim.Step(10)
			local p = sim.Players[1]
			local got = {}
			sim.As(p).Puff.On(function(v)
				table.insert(got, v)
			end)
			local size = 0
			sim.As(p).Map.On(function(v)
				size = buffer.len(v)
			end)
			sim.ServerNet.Configure({ Server = { OutboundBurst = 8192 } })
			sim.Server.Map.FireAll(buffer.create(9000))
			sim.Server.Puff.FireAll(1)
			Mock.Step(sim._MockNet)
			sim.Step(8)
			expect(size).toBe(9000)
			expect(#got).toBe(0)
			sim.Server.Puff.FireAll(2)
			sim.Step(8)
			expect(got).toEqual({ 2 })
			sim.Destroy()
		end)

		it(`uses the new refill rate for elapsed time after Configure and keeps overrides ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 2, Seed = 7 })
			sim.Step(10)
			local rt = sim._ServerRuntime
			local p, q = sim.Players[1], sim.Players[2]
			sim.ServerNet.Server.SetBudget(q, 900)
			local b, override = rt.Sessions[p].Bucket, rt.Sessions[q].Bucket
			sim.ServerNet.Configure({ Server = { OutboundBytesPerSecond = 1024, OutboundBurst = 8192 } })
			expect(b.Rate).toBe(1024)
			expect(override.Rate).toBe(900)
			expect(override.Cap).toBe(8192)
			expect(b.Tokens <= 8192).toBe(true)
			sim.Destroy()
		end)
	end

	it("holds for a player whose budget the game sets in PlayerAdded", function()
		local sim = Test.Loopback(bundle, { Mode = "Integrity", Players = 1, Seed = 7 })
		sim.OnPlayerAdded(function(player)
			sim.ServerNet.Server.SetBudget(player, 900)
		end)
		local player = sim.AddPlayer()
		expect(sim._ServerRuntime.Sessions[player].Bucket.Rate).toBe(900)
		expect(sim._ServerRuntime.Sessions[sim.Players[1]].Bucket.Rate).toBeGreaterThan(900)
		sim.Destroy()
	end)
end)
