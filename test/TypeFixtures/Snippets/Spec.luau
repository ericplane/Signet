--!strict
-- Runs as a Jest spec under Studio or the Lune host.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local Combat = require(ReplicatedStorage.Shared.Net.Combat)

it("delivers a hit and rejects garbage", function()
	local sim = SignetTest.Loopback(Combat, { Players = 2, Seed = 7 })
	local alice = sim.Players[1]
	local got = {}
	sim.Server.Hit.On(function(player, hit) table.insert(got, { player, hit.crit }) end)
	local target = workspace:WaitForChild("Baseplate") :: BasePart
	sim.As(alice).Hit.Fire({ target = target, weapon = "sword", charge = 1, crit = true })
	sim.Step() -- one frame: client flush, server gate + dispatch
	expect(got[1][1]).toBe(alice)

	sim.Forge(alice, "Aim", Vector3.new(4, 0, 0)) -- encoded with send validation OFF: index 5120 > 2048 steps
	sim.Step() -- sealed correctly, but out of schema
	expect(sim.Violations(alice)[1].Kind).toBe("Range") -- high severity; the event never reaches a listener

	sim.Inject(alice, "R", buffer.create(32))
	sim.Step()
	expect(sim.Violations(alice)[2].Kind).toBe("Replay") -- rejected before any MAC work

	sim.ServerNet.Server.OnViolation(function(player, v) print(player, v.Kind) end)
	local bob = sim.AddPlayer({ LoadDelay = 0.5 })
	sim.Run(1)
	local stats = sim.Stats()
	print(stats.Security, sim.ClientNet(bob).Client.IsReady())
	local function rewards(net: typeof(Net)) return net.Ok(net.Now()) end
	print(rewards(sim.ServerNet).Value + rewards(sim.ClientNet(bob)).Value, rewards(Net).Value)
	local bound: { Net.RealmApi } = { sim.ServerNet, Net }
	print(bound[1].Now())
	local n = sim.Await(function()
		sim.As(bob).Ready.Fire()
		return 1
	end, 60)
	print(n + 1)
	sim.Stall(10)
	sim.RemovePlayer(bob)
	sim.Destroy()
end)
