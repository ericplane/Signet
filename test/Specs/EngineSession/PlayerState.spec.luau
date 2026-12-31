--!nonstrict
-- Player state keeps the gate buckets and memory charges across a rekey.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local PlayerState = require(Signet.Session.PlayerState)
local Defaults = require(Signet.Core.Defaults)

local rt, player

beforeEach(function()
	Fakes.Reset()
	rt = Fakes.Runtime("Server")
	player = Fakes.Player(rt, 5)
end)

describe("Ensure", function()
	it("creates one state per Player with the declared bursts refilling at 1.1x", function()
		local ps = PlayerState.Ensure(rt, player)
		expect(PlayerState.Ensure(rt, player)).toBe(ps)
		expect(PlayerState.Get(rt, player)).toBe(ps)
		local limits = rt.Config.Server.Limits
		expect(ps.UserId).toBe(5)
		expect(Buckets(ps).RFrames.Cap).toBe(limits.RelFpsBurst)
		expect(Buckets(ps).RFrames.Rate).toBeCloseTo(limits.RelFps * 1.1, 6)
		expect(Buckets(ps).RBytes.Cap).toBe(limits.RelBpsBurst)
		expect(Buckets(ps).UFrames.Cap).toBe(limits.UnrelFpsBurst)
		expect(Buckets(ps).UBytes.Cap).toBe(limits.UnrelBpsBurst)
		expect(Buckets(ps).Heap.Cap).toBe(limits.HeapBurst)
		expect(Buckets(ps).Events.Cap).toBe(limits.EventsBurst)
		expect(ps.Quarantined).toBe(false)
		expect(ps.Inbound.Count).toBe(0)
		expect(ps.LastRehelloAt).toBe(-math.huge)
	end)
end)

describe("memory account", function()
	it("charges up to the ceiling and refuses past it, counting the refusal", function()
		local ps = PlayerState.Ensure(rt, player)
		local ceiling = Defaults.Config.Server.MemoryCeiling
		expect(PlayerState.Charge(rt, ps, ceiling)).toBe(true)
		expect(PlayerState.Charge(rt, ps, 1)).toBe(false)
		expect(rt.Stats.Security.MemoryCeilingHits).toBe(1)
		PlayerState.Release(rt, ps, 100)
		expect(ps.Memory).toBe(ceiling - 100)
		expect(PlayerState.Charge(rt, ps, 100)).toBe(true)
	end)

	it("refuses a NaN charge and never releases below zero", function()
		local ps = PlayerState.Ensure(rt, player)
		expect(PlayerState.Charge(rt, ps, 0 / 0)).toBe(false)
		expect(ps.Memory).toBe(0)
		expect(PlayerState.Charge(rt, ps, math.huge)).toBe(false)
		PlayerState.Release(rt, ps, 50)
		expect(ps.Memory).toBe(0)
	end)
end)

describe("Drop", function()
	it("removes the player's state (0 residual keys)", function()
		PlayerState.Ensure(rt, player)
		PlayerState.Drop(rt, player)
		expect(PlayerState.Get(rt, player)).toBe(nil)
		expect(next(rt.PlayerStates)).toBe(nil)
	end)
end)
