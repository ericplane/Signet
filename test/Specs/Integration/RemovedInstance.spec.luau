--!nonstrict
-- The server can remove an Instance while a record is in flight. That race must never
-- cost the sender a strike.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("RemovedInstance", {
	Hit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16 }),
})

it("hits on targets destroyed in flight, second after second, never strike the shooter", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local alice = sim.Players[1]
	local got = 0
	sim.Server.Hit.On(function()
		got += 1
	end)
	local folder = Instance.new("Folder")
	folder.Name = "Enemies"
	folder.Parent = workspace
	for second = 1, 5 do
		local enemy = Instance.new("Part")
		enemy.Name = "Enemy"
		enemy.Parent = folder
		sim.As(alice).Hit.Fire({ target = enemy, damage = second })
		-- Before the hit arrives the server either destroys the target or takes it out
		-- of the world as a pool would.
		if second % 2 == 0 then
			enemy:Destroy()
		else
			enemy.Parent = nil
		end
		sim.Run(1.1)
	end
	local kinds = {}
	for _, violation in sim.Violations(alice) do
		table.insert(kinds, violation.Kind .. " " .. violation.Severity)
	end
	local reasons = sim.Stats().Definitions["RemovedInstance.Hit"].DroppedByReason
	expect(got).toBe(0)
	expect(kinds).toEqual({})
	expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	expect(reasons.RefMismatch).toBeNil()
	sim.Destroy()
end)

it("an optional Instance that went in flight arrives as nil, and the event with it", function()
	local Optional = Net.Define("RemovedOptional", {
		Shot = Net.ToServer({ n = t.U8, target = t.Optional(t.Instance.BasePart), by = t.Optional(t.Player) }),
	})
	local sim = SignetTest.Loopback(Optional, { Players = 2, Conditions = { Latency = 0.05 } })
	local alice, bob = sim.Players[1], sim.Players[2]
	local got = {}
	sim.Server.Shot.On(function(_, shot)
		got[shot.n] = { shot.target ~= nil, shot.by ~= nil }
	end)
	local function part()
		local new = Instance.new("Part")
		new.Parent = workspace
		return new
	end
	local pooled, stays = part(), part()
	sim.As(alice).Shot.Fire({ n = 1, target = pooled, by = bob })
	sim.As(alice).Shot.Fire({ n = 2, target = stays, by = alice })
	pooled.Parent = nil
	sim.RemovePlayer(bob)
	sim.Run(0.2)
	expect(got).toEqual({ { false, false }, { true, true } })
	-- A different Instance in place of a target that still exists must be refused.
	sim.As(alice).Shot.Fire({ n = 3, target = stays })
	stays.Name = "Another"
	sim.Run(0.2)
	expect(#got).toBe(2)
	expect(sim.Stats().Definitions["RemovedOptional.Shot"].DroppedByReason.RefMismatch).toBe(1)
	expect(sim.Violations(alice)).toEqual({})
	stays:Destroy()
	sim.Destroy()
end)
