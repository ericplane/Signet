--!nonstrict
-- What the position history of HitAt and PositionAt records, how long it remembers and
-- when it refuses to answer.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, scratch, character, part, context = S.fakePlayer, S.scratch, S.character, S.part, S.context

local epoch = 40000
local function stretch(): number
	epoch += 100
	return epoch
end

local function hitAt(options: any?)
	return Guards.HitAt(function(_, data)
		return data.target
	end, function(_, data)
		return data.at
	end, function(_, data)
		return data.when
	end, options)
end

local function shot(target: any, at: Vector3, stamp: number)
	return { target = target, at = at, when = stamp }
end

-- Samples at `rate` per second while `target` follows `path`.
local function drive(target: BasePart, path: (number) -> Vector3, from: number, to: number, rate: number)
	for i = 0, math.floor((to - from) * rate + 0.5) do
		local time = from + i / rate
		target.Position = path(time)
		Guards.Sample(time)
	end
end

local function still(position: Vector3): (number) -> Vector3
	return function()
		return position
	end
end

local function x(position: Vector3?): number?
	return if position ~= nil then math.round(position.X * 100) / 100 else nil
end

describe("the position history's length", function()
	it("reaches back far enough for a ping of 1 s with a wide Interp and Band at 60 Hz", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		local function path(time: number): Vector3
			return Vector3.new(32 * (time - t0), 3, 0)
		end
		drive(target, path, t0, t0 + 2.5, 60)
		local now = t0 + 2.5
		local guard = hitAt({ Interp = 0.4, Band = 0.4 })
		local shooter = fakePlayer({ Ping = 1 })
		expect(guard(shooter, shot(target, path(now - 1.7), now - 0.85), context(now, 0))).toBe(true)
	end)

	it("does not shrink on a server that samples at 240 Hz", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		local function path(time: number): Vector3
			return Vector3.new(32 * (time - t0), 3, 0)
		end
		drive(target, path, t0, t0 + 2, 240)
		local now = t0 + 2
		-- 162 samples taken every frame would cover 0.7 s.
		expect(math.abs(x(Guards.PositionAt(target, now - 1.4)) :: number - 0.6 * 32) < 0.1).toBe(true)
		local shooter = fakePlayer({ Ping = 0.4 })
		expect(hitAt()(shooter, shot(target, path(now - 0.55), now - 0.2), context(now, 0))).toBe(true)
	end)
end)

describe("the position history at every Heartbeat rate", function()
	it("covers the 2 s that HitAt can look back", function()
		for _, rate in { 60, 79, 81, 144, 240 } do
			local t0 = stretch()
			local target = part(Vector3.zero)
			Guards.Track(target)
			drive(target, function(time: number): Vector3
				return Vector3.new(10 * (time - t0), 0, 0)
			end, t0, t0 + 2.5, rate)
			local seen = x(Guards.PositionAt(target, t0 + 0.52))
			expect({ rate, seen ~= nil and math.abs(seen - 5.2) < 0.02 }).toEqual({ rate, true })
		end
	end)
end)

describe("gaps in the position history", function()
	it("positions more than 1 s apart are not joined to a path", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, still(Vector3.zero), t0, t0 + 0.5, 60)
		target.Position = Vector3.new(100, 0, 0)
		Guards.Sample(t0 + 2)
		Guards.Sample(t0 + 2.1)
		expect(x(Guards.PositionAt(target, t0 + 1.25))).never.toBe(50)
		local now = context(t0 + 2.1, 0)
		local shooter = fakePlayer({ Ping = 1 })
		expect(hitAt()(shooter, shot(target, Vector3.new(50, 0, 0), t0 + 2), now)).toBe(false)
		expect(hitAt()(shooter, shot(target, Vector3.new(100, 0, 0), t0 + 2.05), now)).toBe(true)
	end)

	it("positions 0.9 s apart are joined", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		Guards.Sample(t0)
		target.Position = Vector3.new(9, 0, 0)
		Guards.Sample(t0 + 0.9)
		expect(x(Guards.PositionAt(target, t0 + 0.3))).toBe(3)
	end)

	it("the way between two positions counts from where the window begins", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		Guards.Sample(t0)
		target.Position = Vector3.new(90, 0, 0)
		Guards.Sample(t0 + 0.9)
		local now = t0 + 0.9
		-- Without ping the window is the 0.2 s of Interp and begins at 70 studs.
		local guard, shooter = hitAt(), fakePlayer()
		expect(guard(shooter, shot(target, Vector3.new(72, 0, 0), now), context(now, 0))).toBe(true)
		expect(guard(shooter, shot(target, Vector3.new(65, 0, 0), now), context(now, 0))).toBe(false)
	end)

	it("PositionAt answers nil when nothing was recorded within 1 s", function()
		local t0 = stretch()
		local target = part(Vector3.new(7, 0, 0))
		Guards.Track(target)
		Guards.Sample(t0)
		expect(x(Guards.PositionAt(target, t0 + 0.9))).toBe(7)
		expect(Guards.PositionAt(target, t0 + 1.1)).toBeNil()
		Guards.Sample(t0 + 5)
		expect(Guards.PositionAt(target, t0 + 2.5)).toBeNil()
	end)

	it("a last position more than 1 s old says nothing, however far back the window begins", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		Guards.Sample(t0)
		local function claim(guard, ping: number, after: number, lag: number): boolean
			local now = t0 + after
			return (guard(fakePlayer({ Ping = ping }), shot(target, Vector3.zero, now - lag), context(now, 0)))
		end
		expect(claim(hitAt(), 0, 0.95, 0)).toBe(true)
		expect(claim(hitAt(), 0, 1.125, 0)).toBe(false)
		expect(claim(hitAt({ Interp = 0.5, Band = 0.5 }), 1, 2.875, 1)).toBe(false)
	end)

	it("without a recent position the event is refused as unreadable", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, still(Vector3.zero), t0, t0 + 1, 60)
		local shooter = fakePlayer()
		local claim = shot(target, Vector3.zero, t0 + 3)
		expect(hitAt()(shooter, claim, context(t0 + 3, 0))).toBe(false)
		expect(Guards.Not(hitAt())(shooter, claim, context(t0 + 3, 0))).toBe(false)
	end)

	it("a target without any sample yet is unreadable, as is one that was just teleported", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		local shooter, miss = fakePlayer(), Guards.Not(hitAt())
		local claim, now = shot(target, Vector3.new(50, 0, 0), t0), context(t0, 0)
		expect(miss(shooter, claim, now)).toBe(false)
		Guards.Sample(t0)
		expect(miss(shooter, claim, now)).toBe(true)
		Guards.Teleported(target)
		expect(miss(shooter, claim, now)).toBe(false)
	end)
end)

describe("what the position history records", function()
	it("the HumanoidRootPart of an R6 character, whose PrimaryPart is the Head", function()
		local t0 = stretch()
		local rig = S.headed(Vector3.new(0, 3, 0), Vector3.new(0, 4.5, 0))
		Guards.Track(rig)
		drive(rig.HumanoidRootPart, still(Vector3.new(0, 3, 0)), t0, t0 + 0.5, 60)
		expect(Guards.PositionAt(rig, t0 + 0.5)).toEqual(Vector3.new(0, 3, 0))
		local guard, shooter = hitAt(), fakePlayer({ Ping = 0.05 })
		local now = context(t0 + 0.5, 0)
		-- The soles are 3 studs below the root and 4.5 below the Head.
		expect(guard(shooter, shot(rig, Vector3.new(0.5, 0, 0), t0 + 0.45), now)).toBe(true)
		expect(guard(shooter, shot(rig, Vector3.new(0, 7.2, 0), t0 + 0.45), now)).toBe(false)
	end)

	it("a HumanoidRootPart also in a Model without a PrimaryPart", function()
		local t0 = stretch()
		local npc = character(Vector3.new(50, 0, 0))
		Guards.Track(npc)
		Guards.Sample(t0)
		expect(Guards.PositionAt(npc, t0)).toEqual(Vector3.new(50, 0, 0))
	end)

	it("the character, not the limb: a claimed Head with a point at the feet passes", function()
		local t0 = stretch()
		local rig = S.headed(Vector3.new(0, 3, 0), Vector3.new(0, 4.5, 0))
		Guards.Track(rig)
		Guards.Sample(t0)
		expect(hitAt()(fakePlayer(), shot(rig.Head, Vector3.zero, t0), context(t0, 0))).toBe(true)
	end)

	it("nothing while the target is out of the world, and a new history when it is back", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, still(Vector3.zero), t0, t0 + 0.5, 60)
		target.Parent = nil
		Guards.Sample(t0 + 0.55)
		target.Position = Vector3.new(100, 0, 0)
		target.Parent = Workspace
		drive(target, still(Vector3.new(100, 0, 0)), t0 + 0.6, t0 + 0.8, 60)
		expect(Guards.PositionAt(target, t0 + 0.4)).toBeNil()
		local guard, shooter = hitAt(), fakePlayer({ Ping = 0.2 })
		local now = context(t0 + 0.8, 0)
		for _, place in { 0, 50 } do
			expect(guard(shooter, shot(target, Vector3.new(place, 0, 0), t0 + 0.65), now)).toBe(false)
		end
		expect(guard(shooter, shot(target, Vector3.new(100, 0, 0), t0 + 0.75), now)).toBe(true)
	end)

	it("nothing in ServerStorage either, nor in a folder that left the world", function()
		for _, away in { "target", "folder" } do
			local t0 = stretch()
			local folder, target = scratch("Folder", Workspace), part(Vector3.zero)
			target.Parent = folder
			Guards.Track(target)
			drive(target, still(Vector3.zero), t0, t0 + 0.5, 60)
			if away == "target" then
				target.Parent = game:GetService("ServerStorage")
			else
				folder.Parent = nil
			end
			Guards.Sample(t0 + 0.55)
			target.Position = Vector3.new(100, 0, 0)
			target.Parent, folder.Parent = folder, Workspace
			Guards.Sample(t0 + 0.6)
			expect({ away, x(Guards.PositionAt(target, t0 + 0.4)) }).toEqual({ away })
			expect({ away, x(Guards.PositionAt(target, t0 + 0.6)) }).toEqual({ away, 100 })
		end
	end)

	itLune("takes a Player for their character", function()
		local t0 = stretch()
		local victim = TestHost.AddPlayer({ UserId = 7731, Ping = 0 })
		S.Defer(function()
			TestHost.RemovePlayer(victim)
		end)
		victim.Character = character(Vector3.new(2, 0, 0))
		Guards.Track(victim.Character)
		Guards.Sample(t0)
		local guard, shooter, now = hitAt(), fakePlayer(), context(t0, 0)
		expect(guard(shooter, shot(victim, Vector3.new(2, 0, 0), t0), now)).toBe(true)
		expect(guard(shooter, shot(victim, Vector3.new(9, 0, 0), t0), now)).toBe(false)
	end)
end)

describe("the ping that HitAt allows for", function()
	it("forgets a spike from before a pause", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		local guard, player = hitAt(), fakePlayer({ Ping = 0.5 })
		Guards.Sample(t0)
		expect(guard(player, shot(target, Vector3.zero, t0), context(t0, 0))).toBe(true)
		player.Ping = 0.05
		drive(target, still(Vector3.zero), t0 + 59, t0 + 60, 60)
		-- 50 ms of ping and a Band of 0.1 s allow a stamp 0.15 s old.
		expect(guard(player, shot(target, Vector3.zero, t0 + 59.7), context(t0 + 60, 0))).toBe(false)
		expect(guard(player, shot(target, Vector3.zero, t0 + 59.9), context(t0 + 60, 0))).toBe(true)
	end)
end)

describe("SignetGuards.Track", function()
	it("warns once for a Model with neither a HumanoidRootPart nor a PrimaryPart", function()
		local warned = S.captureWarnings()
		Guards.Track(character(Vector3.zero))
		local pivoted = scratch("Model", Workspace)
		local base = part(Vector3.zero)
		base.Parent = pivoted
		pivoted.PrimaryPart = base
		Guards.Track(pivoted)
		Guards.Track(part(Vector3.zero))
		expect(#warned).toBe(0)
		for _ = 1, 2 do
			local loose = scratch("Model", Workspace)
			part(Vector3.zero).Parent = loose
			Guards.Track(loose)
		end
		expect(#warned).toBe(1)
		expect(warned[1]).toContain("SignetGuards.Track: ")
	end)
end)

describe("SignetGuards.Sample", function()
	-- A fresh copy of the package, because the clock belongs to the whole server.
	local function fresh(): (any, BasePart)
		TestHost.Pause()
		local copy = TestHost.Raw.NewRequireScope()(ReplicatedStorage.Packages.SignetGuards)
		local npc = part(Vector3.zero)
		copy.Track(npc)
		return copy, npc
	end

	itLune("without a time takes one more sample and leaves the Heartbeat recording on", function()
		local Fresh, npc = fresh()
		TestHost.Step(2)
		npc.Position = Vector3.new(5, 0, 0)
		Fresh.Sample()
		expect(x(Fresh.PositionAt(npc, Workspace:GetServerTimeNow()))).toBe(5)
		npc.Position = Vector3.new(100, 0, 0)
		TestHost.Step(5)
		expect(x(Fresh.PositionAt(npc, Workspace:GetServerTimeNow()))).toBe(100)
	end)

	itLune("with a time stops the Heartbeat recording", function()
		local Fresh, npc = fresh()
		Fresh.Sample(Workspace:GetServerTimeNow())
		npc.Position = Vector3.new(100, 0, 0)
		TestHost.Step(5)
		expect(x(Fresh.PositionAt(npc, Workspace:GetServerTimeNow()))).toBe(0)
	end)

	itLune("a change to one's own clock clears what the Heartbeat recorded", function()
		local Fresh, npc = fresh()
		TestHost.Step(5)
		local recorded = Workspace:GetServerTimeNow()
		expect(x(Fresh.PositionAt(npc, recorded))).toBe(0)
		npc.Position = Vector3.new(7, 0, 0)
		Fresh.Sample(50)
		expect(x(Fresh.PositionAt(npc, 50))).toBe(7)
		expect(Fresh.PositionAt(npc, recorded)).toBeNil()
	end)

	itLune("a change of the clock forgets the average ping, which has the times of the other one", function()
		local Fresh, npc = fresh()
		local guard = Fresh.HitAt(function()
			return npc
		end, function()
			return Vector3.zero
		end, S.identity)
		local player, now = fakePlayer({ Ping = 0.5 }), Workspace:GetServerTimeNow()
		Fresh.Sample()
		expect(guard(player, now, context(now, 0))).toBe(true)
		player.Ping = 0.05
		Fresh.Sample(49.5)
		Fresh.Sample(50)
		-- 50 ms of ping and a Band of 0.1 s allow a stamp 0.15 s old.
		expect(guard(player, 49.7, context(50, 0))).toBe(false)
		expect(guard(player, 49.9, context(50, 0))).toBe(true)
	end)

	itLune("without a time goes back to the server's clock and clears the own one", function()
		local Fresh, npc = fresh()
		Fresh.Sample(50)
		Fresh.Sample()
		expect(Fresh.PositionAt(npc, 50)).toBeNil()
		npc.Position = Vector3.new(9, 0, 0)
		TestHost.Step(5)
		expect(x(Fresh.PositionAt(npc, Workspace:GetServerTimeNow()))).toBe(9)
	end)
end)
