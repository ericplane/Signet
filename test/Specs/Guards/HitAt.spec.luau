--!nonstrict
-- A fake clock fixes the sample times for position interpolation
-- and lag-compensated hits.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
local fakePlayer, scratch, part, context = S.fakePlayer, S.scratch, S.part, S.context
local raised, contains, captureWarnings, count = S.raised, S.contains, S.captureWarnings, S.count

local DT = 1 / 60
-- The defaults give 4 studs of reach from Radius 3 and Slack 1. Interp is 0.2 s and
-- Band is 0.1 s. A stamp can be up to 0.05 s ahead.
local REACH = 4
local INTERP = 0.2
local BAND = 0.1

-- Samples cannot go backwards, so each case starts later than the previous one.
local epoch = 1000
local function stretch(): number
	epoch += 100
	return epoch
end

-- The host's Vector3 is Luau's native vector, which has no Magnitude.
local function length(v: Vector3): number
	return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
end

local function near(a: Vector3?, b: Vector3, tolerance: number?): boolean
	return a ~= nil and length(a - b) <= (tolerance or 1e-3)
end

-- Sample the target along the path every server frame, including both endpoints.
local function drive(target: BasePart, path: (number) -> Vector3, from: number, to: number)
	local frame = 0
	while true do
		local time = from + frame * DT
		if time > to + 1e-9 then
			break
		end
		target.Position = path(time)
		Guards.Sample(time)
		frame += 1
	end
end

local function shot(target: Instance, at: Vector3, stamp: number)
	return { target = target, at = at, when = stamp }
end
local function targetOf(_, data)
	return data.target
end
local function pointOf(_, data)
	return data.at
end
local function stampOf(_, data)
	return data.when
end

local function hitAt(options: any?)
	return Guards.HitAt(targetOf, pointOf, stampOf, options)
end

-- The target moves along x at speed studs/s from the start time, 3
-- studs above the ground.
local function straight(start: number, speed: number): (number) -> Vector3
	return function(time: number): Vector3
		return Vector3.new(speed * (time - start), 3, 0)
	end
end

describe("SignetGuards position history", function()
	it(
		"PositionAt interpolates between samples, answers nil before the history and the newest for 1 s after it",
		function()
			local t0 = stretch()
			local target = part(Vector3.zero)
			Guards.Track(target)
			expect(Guards.PositionAt(target, t0)).toBe(nil)
			target.Position = Vector3.new(0, 0, 0)
			Guards.Sample(t0)
			target.Position = Vector3.new(6, 0, 0)
			Guards.Sample(t0 + 0.1)
			expect(near(Guards.PositionAt(target, t0 + 0.05), Vector3.new(3, 0, 0))).toBe(true)
			expect(near(Guards.PositionAt(target, t0), Vector3.zero)).toBe(true)
			expect(Guards.PositionAt(target, t0 - 0.01)).toBe(nil)
			expect(near(Guards.PositionAt(target, t0 + 1), Vector3.new(6, 0, 0))).toBe(true)
			expect(Guards.PositionAt(target, t0 + 1.2)).toBe(nil)
			-- An older sample must be ignored. A sample at the latest
			-- time replaces the last one.
			target.Position = Vector3.new(100, 0, 0)
			Guards.Sample(t0 + 0.05)
			expect(near(Guards.PositionAt(target, t0 + 0.05), Vector3.new(3, 0, 0))).toBe(true)
			expect(near(Guards.PositionAt(target, t0 + 1), Vector3.new(6, 0, 0))).toBe(true)
			target.Position = Vector3.new(8, 0, 0)
			Guards.Sample(t0 + 0.1)
			expect(near(Guards.PositionAt(target, t0 + 0.1), Vector3.new(8, 0, 0))).toBe(true)
		end
	)

	it("a target whose newest sample is older than the window is judged where it was last seen", function()
		local t0 = stretch()
		local target, never = part(Vector3.zero), part(Vector3.zero)
		Guards.Track(target)
		-- The last sample is at x = 5. No Heartbeat follows for 0.5 s.
		drive(target, straight(t0, 10), t0, t0 + 0.5)
		Guards.Track(never) -- tracked but still unsampled
		local player, guard = fakePlayer(), hitAt({ Interp = 0 })
		local at = context(t0 + 1, 0)
		expect(guard(player, shot(target, Vector3.new(5 + REACH - 0.1, 3, 0), t0 + 1), at)).toBe(true)
		expect(guard(player, shot(target, Vector3.new(5 + REACH + 0.1, 3, 0), t0 + 1), at)).toBe(false)
		expect(guard(player, shot(target, Vector3.new(0, 3, 0), t0 + 1), at)).toBe(false)
		expect(guard(player, shot(never, Vector3.zero, t0 + 1), at)).toBe(false)
	end)

	it("keeps 162 samples: older times answer nil", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, straight(t0, 10), t0, t0 + 3)
		-- The oldest sample kept is 161 frames old, at 0.317 s.
		expect(Guards.PositionAt(target, t0 + 0.3)).toBe(nil)
		expect(near(Guards.PositionAt(target, t0 + 0.35), Vector3.new(3.5, 3, 0), 1e-2)).toBe(true)
	end)

	it("resolves a part inside a tracked model, a player's character, and nothing untracked", function()
		local t0 = stretch()
		local model = scratch("Model", Workspace)
		local root = part(Vector3.new(1, 2, 3))
		root.Parent = model
		model.PrimaryPart = root
		local limb = part(Vector3.new(1, 4, 3))
		limb.Parent = model
		Guards.Track(model)
		Guards.Sample(t0)
		expect(near(Guards.PositionAt(model, t0), Vector3.new(1, 2, 3))).toBe(true)
		expect(near(Guards.PositionAt(limb, t0), Vector3.new(1, 2, 3))).toBe(true)
		local stranger = part(Vector3.zero)
		expect(Guards.PositionAt(stranger, t0)).toBe(nil)
		expect(Guards.PositionAt(scratch("Folder", Workspace), t0)).toBe(nil)
		-- Both Untrack and destroying the Instance must clear its history.
		Guards.Untrack(model)
		expect(Guards.PositionAt(limb, t0)).toBe(nil)
		local npc = part(Vector3.new(5, 0, 0))
		Guards.Track(npc)
		Guards.Sample(t0 + DT)
		expect(near(Guards.PositionAt(npc, t0 + DT), Vector3.new(5, 0, 0))).toBe(true)
		npc:Destroy()
		TestHost.FlushDeferred()
		expect(Guards.PositionAt(npc, t0 + DT)).toBe(nil)
	end)

	it("Teleported restarts a player's character history and a tracked NPC's", function()
		local t0 = stretch()
		local model = scratch("Model", Workspace)
		local root = part(Vector3.zero)
		root.Parent = model
		model.PrimaryPart = root
		local player = fakePlayer({ Character = model })
		local npc = part(Vector3.zero)
		Guards.Track(model)
		Guards.Track(npc)
		drive(root, straight(t0, 16), t0, t0 + 0.5)
		npc.Position = Vector3.new(0, 0, 50)
		Guards.Sample(t0 + 0.5)
		expect(near(Guards.PositionAt(model, t0 + 0.25), Vector3.new(4, 3, 0))).toBe(true)
		-- The server reports both teleports so interpolation cannot create a path
		-- through either jump.
		root.Position = Vector3.new(1000, 0, 0)
		npc.Position = Vector3.new(0, 0, 1000)
		Guards.Teleported(player)
		Guards.Teleported(npc, Vector3.new(0, 0, 1000))
		expect(Guards.PositionAt(model, t0 + 0.25)).toBe(nil)
		expect(Guards.PositionAt(npc, t0 + 0.5)).toBe(nil)
		Guards.Sample(t0 + 0.6)
		expect(near(Guards.PositionAt(model, t0 + 0.6), Vector3.new(1000, 0, 0))).toBe(true)
		expect(Guards.PositionAt(model, t0 + 0.55)).toBe(nil)
		-- A hit on the path before the teleport must fail.
		local guard = hitAt()
		local shooter = fakePlayer({ Ping = 0.1 })
		expect(guard(shooter, shot(model, Vector3.new(8, 0, 0), t0 + 0.55), context(t0 + 0.6, 0))).toBe(false)
		expect(guard(shooter, shot(model, Vector3.new(1000, 0, 0), t0 + 0.58), context(t0 + 0.6, 0))).toBe(true)
	end)

	itLune("Teleported given a player's character, or a part of it, resets the player: MaxSpeed and history", function()
		TestHost.Pause()
		local player = TestHost.AddPlayer({ UserId = 6566, Ping = 0.1 })
		local body = scratch("Model", Workspace)
		local root = part(Vector3.zero)
		root.Name = "HumanoidRootPart"
		root.Parent = body
		body.PrimaryPart = root
		player.Character = body
		local dash = Guards.MaxSpeed(S.identity, 50)
		local t0 = Workspace:GetServerTimeNow()
		Guards.Track(body)
		Guards.Sample(t0)
		expect(dash(player, Vector3.new(10, 0, 0))).toBe(true)
		for _, moved in { body, root } do
			-- The server reports the move using the character or its root. The player's
			-- history must still reset.
			local lobby = root.Position + Vector3.new(0, 0, 1000)
			root.Position = lobby
			Guards.Teleported(moved)
			expect(Guards.PositionAt(player, t0)).toBe(nil)
			TestHost.Advance(0.05)
			-- The client sends this claim before it sees the move.
			expect(dash(player, Vector3.new(12, 0, 0))).toBe(false)
			expect(dash(player, lobby + Vector3.new(2, 0, 0))).toBe(true)
			t0 = Workspace:GetServerTimeNow()
			Guards.Sample(t0)
		end
		TestHost.RemovePlayer(player)
		TestHost.FlushDeferred()
	end)

	itLune("follows characters: CharacterAdded tracks the new one, CharacterRemoving drops the old", function()
		-- Load a fresh package with a stand-in Players service so the spec can fire
		-- character events.
		local function signal()
			local handlers = {}
			return {
				Connect = function(_, handler)
					table.insert(handlers, handler)
					return {
						Disconnect = function()
							table.remove(handlers, table.find(handlers, handler))
						end,
					}
				end,
				Fire = function(_, ...)
					for _, handler in table.clone(handlers) do
						handler(...)
					end
				end,
			}
		end
		local function body(position: Vector3): Model
			local model = scratch("Model", Workspace)
			local root = part(position)
			root.Parent = model
			model.PrimaryPart = root
			return model
		end
		local first = body(Vector3.new(1, 0, 0))
		local player = { Character = first, CharacterAdded = signal(), CharacterRemoving = signal() }
		local players = {
			PlayerAdded = signal(),
			PlayerRemoving = signal(),
			GetPlayers = function()
				return { player }
			end,
			GetPlayerFromCharacter = function()
				return nil
			end,
		}
		local realGame = game
		local fresh = TestHost.Raw.NewRequireScope({
			game = {
				GetService = function(_, name)
					return if name == "Players" then players else realGame:GetService(name)
				end,
			},
		})
		local Fresh = fresh(ReplicatedStorage.Packages.SignetGuards)
		local t0 = stretch()
		-- The first sample must include the current character.
		Fresh.Sample(t0)
		expect(near(Fresh.PositionAt(first, t0), Vector3.new(1, 0, 0))).toBe(true)
		-- A respawn removes the first character before adding the next. Keep the first
		-- alive to check removal alone.
		local second = body(Vector3.new(2, 0, 0))
		player.CharacterRemoving:Fire(first)
		player.Character = second
		player.CharacterAdded:Fire(second)
		Fresh.Sample(t0 + DT)
		expect(Fresh.PositionAt(first, t0)).toBe(nil)
		expect(near(Fresh.PositionAt(second, t0 + DT), Vector3.new(2, 0, 0))).toBe(true)
		-- Tracking must include players who join after sampling starts.
		local joiner = { Character = nil, CharacterAdded = signal(), CharacterRemoving = signal() }
		players.PlayerAdded:Fire(joiner)
		local third = body(Vector3.new(3, 0, 0))
		joiner.Character = third
		joiner.CharacterAdded:Fire(third)
		Fresh.Sample(t0 + 2 * DT)
		expect(near(Fresh.PositionAt(third, t0 + 2 * DT), Vector3.new(3, 0, 0))).toBe(true)
		joiner.CharacterRemoving:Fire(third)
		expect(Fresh.PositionAt(third, t0 + 2 * DT)).toBe(nil)
	end)

	itLune("records on the Heartbeat once a history call starts it, players' characters included", function()
		TestHost.Pause()
		local player = TestHost.AddPlayer({ UserId = 6565 })
		local body = scratch("Model", Workspace)
		local root = part(Vector3.zero)
		root.Parent = body
		body.PrimaryPart = root
		player.Character = body
		local npc = part(Vector3.new(0, 0, 4))
		local fresh = TestHost.Raw.NewRequireScope()
		local Fresh = fresh(ReplicatedStorage.Packages.SignetGuards)
		TestHost.Step(2)
		expect(Fresh.PositionAt(player, Workspace:GetServerTimeNow())).toBe(nil)
		Fresh.Track(npc)
		TestHost.Step(1)
		local before = Workspace:GetServerTimeNow()
		root.Position = Vector3.new(8, 0, 0)
		npc.Position = Vector3.new(0, 0, 12)
		TestHost.Step(1)
		local after = Workspace:GetServerTimeNow()
		expect(near(Fresh.PositionAt(player, after), Vector3.new(8, 0, 0))).toBe(true)
		expect(near(Fresh.PositionAt(player, (before + after) / 2), Vector3.new(4, 0, 0))).toBe(true)
		expect(near(Fresh.PositionAt(npc, after), Vector3.new(0, 0, 12))).toBe(true)
		npc:Destroy()
		TestHost.FlushDeferred()
		expect(Fresh.PositionAt(npc, after)).toBe(nil)
		TestHost.RemovePlayer(player)
		TestHost.FlushDeferred()
	end)

	it("raises argument errors on the caller's line", function()
		for _, case in
			{
				{
					function()
						Guards.Track("x" :: any)
					end,
					"SignetGuards.Track: instance must be a Model or a BasePart, got string",
				},
				{
					function()
						Guards.Track(scratch("Folder") :: any)
					end,
					"SignetGuards.Track: instance must be a Model or a BasePart, got Folder",
				},
				{
					function()
						Guards.Untrack(nil :: any)
					end,
					"SignetGuards.Untrack: instance must be a Model or a BasePart, got nil",
				},
				{
					function()
						Guards.Sample(0 / 0)
					end,
					"SignetGuards.Sample: time must be a finite number, got nan",
				},
				{
					function()
						Guards.PositionAt(Vector3.zero :: any, 1)
					end,
					"SignetGuards.PositionAt: target must be an Instance, got Vector3",
				},
				{
					function()
						Guards.PositionAt(scratch("Part"), math.huge)
					end,
					"SignetGuards.PositionAt: time must be a finite number, got inf",
				},
				{
					function()
						Guards.HitAt(5 :: any, pointOf, stampOf)
					end,
					"SignetGuards.HitAt: getTarget must be a function, got number",
				},
				{
					function()
						Guards.HitAt(targetOf, pointOf, nil :: any)
					end,
					"SignetGuards.HitAt: getStamp must be a function, got nil",
				},
				{
					function()
						hitAt({ radius = 2 } :: any)
					end,
					"unknown option radius (options: Radius, Slack, Interp, Band)",
				},
				{
					function()
						hitAt({ Interp = -0.1 })
					end,
					"SignetGuards.HitAt: Interp must be a finite number >= 0, got -0.1",
				},
				{
					function()
						hitAt({ Band = 0 / 0 })
					end,
					"SignetGuards.HitAt: Band must be a finite number >= 0",
				},
				{
					function()
						hitAt({ Interp = 0.6, Band = 0.5 })
					end,
					"SignetGuards.HitAt: Interp",
				},
				{
					-- Interp is 0.2 s by default.
					function()
						hitAt({ Band = 0.9 })
					end,
					"SignetGuards.HitAt: Interp",
				},
			}
		do
			local err = raised(case[1])
			expect(contains(err, case[2])).toBe(true)
			expect(contains(err, "Specs.Guards.HitAt.spec")).toBe(true)
		end
	end)
end)

describe("SignetGuards.HitAt", function()
	it("passes an honest shot where the shooter saw the target, not where it is now", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		local path = straight(t0, 32)
		local shooter = fakePlayer({ Ping = 0.2 })
		local fired = t0 + 1
		-- The shooter sees the target after half the round trip downstream and 120 ms
		-- of interpolation.
		local seen = path(fired - 0.1 - 0.12)
		local now = fired + 0.1 + DT
		drive(target, path, t0, now)
		local guard = hitAt()
		expect(guard(shooter, shot(target, seen, fired), context(now, 0))).toBe(true)
		-- At 32 studs/s the target moves about 10.9 studs in 0.34 s.
		expect(length(target.Position - seen) > 10).toBe(true)
		expect(guard(shooter, shot(target, seen + Vector3.new(0, 0, REACH + 0.05), fired), context(now, 0))).toBe(false)
		expect(guard(shooter, shot(target, seen + Vector3.new(0, 0, REACH - 0.05), fired), context(now, 0))).toBe(true)
		-- Radius and Slack together set the reach.
		local tight = hitAt({ Radius = 1, Slack = 0 })
		expect(tight(shooter, shot(target, seen + Vector3.new(0, 0, 1.5), fired), context(now, 0))).toBe(false)
		expect(tight(shooter, shot(target, seen + Vector3.new(0, 0, 0.9), fired), context(now, 0))).toBe(true)
	end)

	it("bounds the stamp: at most ping + Band old, at most 0.05 s ahead", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, function()
			return Vector3.new(0, 3, 0)
		end, t0, t0 + 1.4)
		local now = t0 + 1.4
		local guard = hitAt()
		local here = Vector3.new(0, 3, 0)
		local rtt = 0.15
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, here, now - (rtt + BAND) + 0.002), context(now, 0))).toBe(
			true
		)
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, here, now - (rtt + BAND) - 0.002), context(now, 0))).toBe(
			false
		)
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, here, now + 0.049), context(now, 0))).toBe(true)
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, here, now + 0.051), context(now, 0))).toBe(false)
		-- A larger Band widens the window. Even a ping above 1 s counts as only 1 s.
		local wide = hitAt({ Band = 0.5 })
		expect(wide(fakePlayer({ Ping = rtt }), shot(target, here, now - (rtt + 0.45)), context(now, 0))).toBe(true)
		expect(guard(fakePlayer({ Ping = 5 }), shot(target, here, now - 1.05), context(now, 0))).toBe(true)
		expect(guard(fakePlayer({ Ping = 5 }), shot(target, here, now - 1.15), context(now, 0))).toBe(false)
	end)

	it("never rewinds past now - (ping + Interp + Band): an older position refuses whatever the stamp", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		-- The target waits at the door for 1 s and then moves away at 100 studs/s.
		local function path(time: number): Vector3
			local away = time - (t0 + 1)
			return Vector3.new(if away > 0 then 100 * away else 0, 3, 0)
		end
		local rtt = 0.1
		-- The target leaves the door 0.05 s before the earliest allowed rewind.
		local now = t0 + 1 + rtt + INTERP + BAND + 0.05
		drive(target, path, t0, now)
		local guard = hitAt()
		local door = Vector3.new(0, 3, 0)
		for _, stamp in { now, now - 0.05, now - 0.1, now - 0.18, now - (rtt + BAND) } do
			expect(guard(fakePlayer({ Ping = rtt }), shot(target, door, stamp), context(now, 0))).toBe(false)
		end
		-- At the earliest allowed time the target has moved for 0.05 s and is 5 studs
		-- from the door.
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, Vector3.new(5, 3, 0), now - 0.1), context(now, 0))).toBe(
			true
		)
		-- The search stops 0.05 s after the stamp. An old stamp cannot justify a hit at
		-- the current position.
		local current = path(now)
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, current, now - 0.15), context(now, 0))).toBe(false)
		expect(guard(fakePlayer({ Ping = rtt }), shot(target, current, now), context(now, 0))).toBe(true)
	end)

	it("keeps a player's ping band through a dip: the band is the larger of the ping and its average", function()
		local t0 = stretch()
		local here = Vector3.new(0, 3, 0)
		local target = part(here)
		Guards.Track(target)
		Guards.Sample(t0 + 0.5)
		local guard = hitAt()
		local player = fakePlayer({ Ping = 0.3 })
		local function claim(now: number, lag: number): boolean
			Guards.Sample(now)
			return (guard(player, shot(target, here, now - lag), context(now, 0)))
		end
		for i = 0, 10 do
			expect(claim(t0 + 1 + i * 0.1, 0.15)).toBe(true) -- a steady 300 ms round trip
		end
		player.Ping = 0.05
		-- The average still allows 0.3 s + Band.
		expect(claim(t0 + 2.2, 0.35)).toBe(true)
		for i = 1, 9 do
			expect(claim(t0 + 2.2 + i, 0.05)).toBe(true) -- 9 s at a 50 ms round trip
		end
		expect(claim(t0 + 11.3, 0.35)).toBe(false)
		expect(claim(t0 + 11.4, 0.14)).toBe(true)
	end)

	it("widens a player's ping band at once when the ping rises: never below the current ping", function()
		local t0 = stretch()
		local here = Vector3.new(0, 3, 0)
		local target = part(here)
		Guards.Track(target)
		Guards.Sample(t0 + 0.5)
		local guard = hitAt()
		local player = fakePlayer({ Ping = 0.05 })
		local function claim(now: number, lag: number): boolean
			Guards.Sample(now)
			return (guard(player, shot(target, here, now - lag), context(now, 0)))
		end
		for i = 0, 20 do
			expect(claim(t0 + 1 + i * 0.1, 0.05)).toBe(true) -- a steady 50 ms round trip for 2 s
		end
		-- The stamp is older than 0.05 s + Band.
		expect(claim(t0 + 3.1, 0.2)).toBe(false)
		-- The engine reports a rise before the average has time to catch up.
		player.Ping = 0.4
		-- The new ping allows 0.4 s + Band immediately.
		expect(claim(t0 + 3.2, 0.45)).toBe(true)
		expect(claim(t0 + 3.3, 0.7)).toBe(false)
	end)

	it("refuses unreadable input: untracked target, bad point or stamp, a getter that raises", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		Guards.Sample(t0)
		local warnings = captureWarnings()
		local guard = hitAt()
		local player = fakePlayer()
		local ctx = context(t0, 0)
		local stranger = part(Vector3.zero)
		for _, data in
			{
				shot(stranger, Vector3.zero, t0),
				shot(target, Vector3.new(0 / 0, 0, 0), t0),
				shot(target, nil :: any, t0),
				shot(target, Vector3.zero, 0 / 0),
				shot(target, Vector3.zero, "now" :: any),
				shot("target" :: any, Vector3.zero, t0),
			}
		do
			expect(guard(player, data, ctx)).toBe(false)
			expect(Guards.Not(guard)(player, data, ctx)).toBe(false)
		end
		expect(guard(player, shot(target, Vector3.zero, t0), context(0 / 0, 0))).toBe(false)
		local raising = Guards.HitAt(targetOf, function()
			error("no point")
		end, stampOf)
		expect(raising(player, shot(target, Vector3.zero, t0), ctx)).toBe(false)
		expect(raising(player, shot(target, Vector3.zero, t0), ctx)).toBe(false)
		expect(count(warnings, "SignetGuards.HitAt: getPoint raised")).toBe(1)
		expect(Guards.Not(guard)(player, shot(target, Vector3.new(50, 0, 0), t0), ctx)).toBe(true)
		expect(count(warnings, "is neither a character nor tracked")).toBe(if RunService:IsStudio() then 1 else 0)
	end)

	itLune("names in Studio what a shot hit that is not tracked, once per guard", function()
		TestHost.Raw.SetStudio(true)
		local warnings = captureWarnings()
		local wall, victim = part(Vector3.zero), fakePlayer({ Character = S.character(Vector3.zero) })
		wall.Name = "Wall"
		for i, target in { wall, victim } :: { any } do
			local guard = hitAt()
			for _ = 1, 2 do
				expect(guard(fakePlayer(), shot(target, Vector3.zero, 1), context(1, 0))).toBe(false)
			end
			expect(#warnings).toBe(i)
			expect(warnings[i]).toContain(`{target.Name} is neither a character nor tracked; the event is refused.`)
		end
	end)

	it("accepts a stamp a little ahead of the server without Interp as well", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, function()
			return Vector3.zero
		end, t0, t0 + 0.5)
		local now, shooter = t0 + 0.5, fakePlayer({ Ping = 0.02 })
		local claim = shot(target, Vector3.zero, now + 0.04)
		expect(hitAt({ Interp = 0 })(shooter, claim, context(now, 0))).toBe(true)
	end)

	it("passes every honest shot of the delay model and refuses every point beyond its reach (Monte Carlo)", function()
		local random = Random.new(6565)
		local cases = {
			{ Name = "strafing at 16 studs/s", Speed = 16, Turn = 0.4 },
			{ Name = "sprinting at 32 studs/s", Speed = 32, Turn = 0.6 },
			{ Name = "a vehicle at 100 studs/s", Speed = 100, Turn = 2 },
		}
		local honest, refused, probes, wrong = 0, 0, 0, 0
		for _, case in cases do
			for _, rtt in { 0.05, 0.15, 0.3 } do
				local t0 = stretch()
				-- A new heading every Turn seconds gives a zigzag path.
				local corners = { Vector3.new(0, 3, 0) }
				local headings = {}
				for i = 1, 40 do
					local angle = random:NextNumber(0, 2 * math.pi)
					headings[i] = Vector3.new(math.cos(angle), 0, math.sin(angle)) * case.Speed
					corners[i + 1] = corners[i] + headings[i] * case.Turn
				end
				local function path(time: number): Vector3
					local elapsed = math.max(0, time - t0)
					local leg = math.min(math.floor(elapsed / case.Turn) + 1, 40)
					return corners[leg] + headings[leg] * (elapsed - (leg - 1) * case.Turn)
				end
				local target = part(path(t0))
				Guards.Track(target)
				local guard = hitAt()
				local player = fakePlayer({ Ping = rtt })
				local frame = 0
				-- Starting at 1.5 s, fire every 0.1 s and judge each shot on the server
				-- frame after arrival.
				local queue = {}
				for i = 0, 40 do
					local fired = t0 + 1.5 + i * 0.1
					local down = rtt / 2 + random:NextNumber(0, 0.025)
					local up = rtt / 2 + random:NextNumber(0, 0.025)
					local seen = fired - down - random:NextNumber(0.05, 0.15) - random:NextNumber(0, DT)
					local offset = random:NextUnitVector() * (2.5 * random:NextNumber() ^ (1 / 3))
					local stamp = fired - random:NextNumber(0, DT) + random:NextNumber(-0.01, 0.01)
					local arrives = fired + random:NextNumber(0, DT) + up
					table.insert(
						queue,
						{ At = math.ceil((arrives - t0) / DT) * DT + t0, Point = path(seen) + offset, Stamp = stamp }
					)
				end
				table.sort(queue, function(a, b)
					return a.At < b.At
				end)
				local next = 1
				while next <= #queue do
					local now = t0 + frame * DT
					target.Position = path(now)
					Guards.Sample(now)
					while next <= #queue and queue[next].At <= now + 1e-9 do
						local entry = queue[next]
						honest += 1
						if not guard(player, shot(target, entry.Point, entry.Stamp), context(now, 0)) then
							refused += 1
						end
						-- Probe around the target. A hit should pass exactly when it
						-- falls within reach of the part of the path
						-- the server can rewind to.
						local from = math.max(entry.Stamp - (rtt + INTERP), now - (rtt + INTERP + BAND))
						local to = math.min(entry.Stamp + 0.05, now)
						for _ = 1, 6 do
							local probe = path(now) + random:NextUnitVector() * random:NextNumber(0, 40)
							local closest = math.huge
							local time = from
							while time < to + DT / 8 do -- the last step ends at `to`
								local sample = Guards.PositionAt(target, math.min(time, to))
								if sample then
									closest = math.min(closest, length(sample - probe))
								end
								time += DT / 8
							end
							local accepted = guard(player, shot(target, probe, entry.Stamp), context(now, 0))
							probes += 1
							-- Allow for the distance between the probe's own time steps
							-- along the path.
							local margin = case.Speed * DT / 16 + 1e-3
							if
								(accepted and closest > REACH + margin) or (not accepted and closest < REACH - margin)
							then
								wrong += 1
							end
						end
						next += 1
					end
					frame += 1
				end
			end
		end
		expect(honest).toBe(3 * 3 * 41)
		expect(refused).toBe(0)
		expect(probes).toBe(honest * 6)
		expect(wrong).toBe(0)
	end)

	it("allocates nothing per call", function()
		local t0 = stretch()
		local target = part(Vector3.zero)
		Guards.Track(target)
		drive(target, straight(t0, 16), t0, t0 + 1)
		local guard = hitAt()
		local player = fakePlayer({ Ping = 0.1 })
		local data = shot(target, Vector3.new(8, 3, 0), t0 + 0.95)
		local ctx = context(t0 + 1, 0)
		expect(guard(player, data, ctx)).toBe(true)
		local before = collectgarbage("count")
		for _ = 1, 2000 do
			guard(player, data, ctx)
		end
		expect((collectgarbage("count") - before) * 1024 / 2000 < 4).toBe(true)
	end)

	it("works on a tuple face with its own clock and through Guards.For", function()
		local now = Workspace:GetServerTimeNow()
		local target = part(Vector3.new(0, 3, 0))
		Guards.Track(target)
		Guards.Sample(now - 0.5)
		Guards.Sample(now)
		local tuple = Guards.HitAt(function(_, victim)
			return victim
		end, function(_, _victim, at)
			return at
		end, function(_, _victim, _at, stamp)
			return stamp
		end)
		local player = fakePlayer()
		expect(tuple(player, target, Vector3.new(0, 3, 1), now - 0.02)).toBe(true)
		expect(tuple(player, target, Vector3.new(0, 3, 9), now - 0.02)).toBe(false)
		local kit = Guards.For({ Guard = function() end } :: any)
		expect(kit.HitAt).toBe(Guards.HitAt)
	end)
end)
