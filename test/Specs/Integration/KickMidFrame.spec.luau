--!nonstrict
-- If a handler, Guard or hook removes a player, nothing else in that frame may reach a
-- listener or leave state behind.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("KickMidFrame", {
	Kick = Net.ToServer(t.U8),
	Guarded = Net.ToServer(t.U8),
	Unheard = Net.ToServer(t.U8),
	Polled = Net.ToServer(t.U8),
	Ask = Net.Call(t.U8, t.U8),
	GuardKicks = Net.ToServer(t.U8),
})

local function size(map)
	local n = 0
	for _ in map or {} do
		n += 1
	end
	return n
end

local function held(sim)
	local rt = Harness.Server(sim)
	local record = Harness.Internal.BundleRecord(Bundle)
	local unheard = Harness.Internal.Runtime.Member(rt, record.ByPath.Unheard).PreQueue
	local polled = Harness.Internal.Runtime.Member(rt, record.ByPath.Polled).IterQueue
	local accepted = 0
	for _, byPlayer in rt.Sched.Dispatch.LastAccepted do
		accepted += size(byPlayer)
	end
	return {
		Accepted = accepted,
		Unheard = if unheard then unheard.Tail - unheard.Head + 1 + size(unheard.PerPlayer) else 0,
		Polled = if polled then size(polled.PerPlayer) else 0,
	}
end

for _, hooked in { false, true } do
	it(`drops the rest of the frame, inbound hook = {hooked}`, function()
		local sim = track.Loopback(Bundle, { Players = 3 })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		if hooked then
			sim.ServerNet.Use({
				Name = "Remover",
				Inbound = function(ctx)
					if ctx.Event == "KickMidFrame.Unheard" and ctx.Player == carol then
						sim.RemovePlayer(carol)
					end
				end,
			})
		end
		local ran = {}
		sim.Server.Kick.On(function(player)
			sim.RemovePlayer(player)
		end)
		sim.Server.Guarded.Guard(function()
			return true
		end)
		sim.Server.Guarded.On(function(player, value)
			table.insert(ran, { player.UserId, value })
		end)
		local _ = Net.Iter(sim.Server.Polled)
		sim.Server.Ask.Handle(function(player, value)
			table.insert(ran, { player.UserId, value })
			return value
		end)
		sim.Server.GuardKicks.Guard(function(player)
			sim.RemovePlayer(player)
			return true
		end)
		sim.Server.GuardKicks.On(function(player, value)
			table.insert(ran, { player.UserId, value })
		end)

		sim.As(alice).Kick.Fire(1)
		sim.As(alice).Guarded.Fire(2)
		sim.As(alice).Unheard.Fire(3)
		sim.As(alice).Polled.Fire(4)
		sim.Spawn(function()
			sim.As(alice).Ask.Try(5)
		end)
		sim.As(bob).GuardKicks.Fire(6)
		sim.As(carol).Guarded.Fire(7)
		if hooked then
			sim.As(carol).Unheard.Fire(8)
		end
		sim.Step(4)
		expect(ran).toEqual({ { carol.UserId, 7 } })
		expect(held(sim)).toEqual({ Accepted = if hooked then 0 else 1, Unheard = 0, Polled = 0 })
	end)
end
