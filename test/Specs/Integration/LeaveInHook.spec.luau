--!nonstrict
-- A hook or Guard can kick the sender and still accept the event. PlayerRemoving
-- has already run, so no listener or handler may see the departed player and no
-- call may retain them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationLeaveInHook", {
	Up = Net.ToServer(t.U8),
	Ask = Net.Call(t.U8, t.U8, { Idempotent = false }),
	Buy = Net.Call(t.U8, t.U8, { Idempotent = true }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local KICK = 9

describe("a sender kicked while their event is judged", function()
	for _, mode in Harness.Modes do
		for _, where in { "hook", "guard" } do
			for _, member in { "Up", "Ask", "Buy" } do
				it(`by a {where}: {member} runs nothing for them, {mode}`, function()
					local sim = track.Loopback(Bundle, { Players = 2, Mode = mode })
					local alice, bob = sim.Players[1], sim.Players[2]
					local srt = Harness.Server(sim)
					local left, ran = {}, {}
					sim.OnPlayerRemoving(function(player)
						left[player] = true
					end)
					local function run(player, value)
						table.insert(ran, { player, value, left[player] == true })
						return value
					end
					sim.Server.Up.On(run)
					sim.Server.Ask.Handle(run)
					sim.Server.Buy.Handle(run)
					local function judge(player, value)
						if value == KICK then
							sim.RemovePlayer(player)
						end
						return true
					end
					if where == "guard" then
						sim.Server[member].Guard(judge)
					else
						sim.ServerNet.Use({
							Name = "kicks",
							Inbound = function(context, value)
								return judge(context.Player, value)
							end,
						})
					end
					local function send(player, value)
						if member == "Up" then
							sim.As(player).Up.Fire(value)
						else
							sim.Spawn(function()
								sim.As(player)[member]
									.Try(value, if member == "Buy" then { Key = `buy{value}` } else nil)
							end)
						end
					end
					send(alice, 1)
					send(bob, 2)
					sim.Step(3)
					expect(#ran).toBe(2)
					table.clear(ran)
					send(alice, KICK)
					send(bob, 3)
					sim.Step(3)
					expect(left[alice]).toBe(true)
					expect(#ran).toBe(1)
					expect(ran[1][1]).toBe(bob)
					expect(ran[1][3]).toBe(false)
					expect(srt.PlayerStates[alice]).toBeNil()
					for calls in srt.Rpc.In do
						expect((next(calls))).toBeNil()
					end
					local keeper = next(srt.Rpc.Idem)
					expect(keeper).toBe(if member == "Buy" then srt.PlayerStates[bob] else nil)
				end)
			end
		end
	end
end)
