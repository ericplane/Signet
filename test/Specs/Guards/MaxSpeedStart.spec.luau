--!nonstrict
-- MaxSpeed judges a claim from the last accepted one while claims keep coming, and from
-- the position the server knows after a pause, a join, a respawn or a teleport.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, character, context, identity = S.fakePlayer, S.character, S.context, S.identity

local function at(x: number): Vector3
	return Vector3.new(x, 0, 0)
end
local function rootOf(player): BasePart
	return player.Character:FindFirstChild("HumanoidRootPart")
end

describe("SignetGuards.MaxSpeed after a pause", function()
	it("judges from the known position: a rest buys no distance", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local dash = Guards.MaxSpeed(identity, 60)
		expect(dash(player, at(10), context(1000, 0))).toBe(true)
		-- The root still stands at 0, so 60 x 1 s + 2 studs are allowed from there.
		expect(dash(player, at(3000), context(1060, 0))).toBe(false)
		expect(dash(player, at(62.5), context(1060, 0))).toBe(false)
		expect(dash(player, at(61.5), context(1060, 0))).toBe(true)
	end)

	it("follows the player to where the server has them by then", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local dash = Guards.MaxSpeed(identity, 60)
		expect(dash(player, at(10), context(1000, 0))).toBe(true)
		rootOf(player).Position = at(500)
		expect(dash(player, at(10), context(1030, 0))).toBe(false)
		expect(dash(player, at(550), context(1030, 0))).toBe(true)
	end)

	it("begins a pause after more than MaxPause, 1 s by default", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local dash = Guards.MaxSpeed(identity, 60)
		expect(dash(player, at(50), context(10, 0))).toBe(true)
		-- After 1 s the claim at 50 still counts and allows 62 studs more.
		expect(dash(player, at(111), context(11, 0))).toBe(true)
		expect(dash(player, at(170), context(12.1, 0))).toBe(false)
		expect(dash(player, at(60), context(12.1, 0))).toBe(true)
	end)

	it("takes MaxPause as an option", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local drive = Guards.MaxSpeed(identity, 60, { MaxPause = 5 })
		expect(drive(player, at(50), context(10, 0))).toBe(true)
		-- 4 s at 60 studs/s from the claim at 50, plus the 2 studs of Slack.
		expect(drive(player, at(292.5), context(14, 0))).toBe(false)
		expect(drive(player, at(291.5), context(14, 0))).toBe(true)
	end)

	it("lets a player whom the server moved unannounced go on after the pause", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		expect(move(player, at(5), context(10, 0))).toBe(true)
		rootOf(player).Position = at(2000)
		expect(move(player, at(2003), context(10.5, 0))).toBe(false)
		expect(move(player, at(2003), context(11.1, 0))).toBe(true)
	end)

	it("takes a clock that starts again for a pause, then counts on that clock", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 10)
		expect(move(player, at(12), context(1000, 0))).toBe(true)
		rootOf(player).Position = at(100)
		expect(move(player, at(105), context(5, 0))).toBe(true)
		expect(move(player, at(114), context(5.9, 0))).toBe(true)
		expect(move(player, at(123), context(6.8, 0))).toBe(true)
		expect(move(player, at(135), context(7.7, 0))).toBe(false)
	end)

	it("falls back to the last claim, with MaxPause seconds of movement, when no position is known", function()
		local seat: Vector3? = Vector3.zero
		local player = fakePlayer()
		local drive = Guards.MaxSpeed(identity, 10, {
			From = function()
				return seat
			end,
		})
		expect(drive(player, at(5), context(10, 0))).toBe(true)
		seat = nil
		-- An hour buys 10 studs/s x 1 s plus the 2 studs of Slack.
		expect(drive(player, at(17.5), context(3610, 0))).toBe(false)
		expect(drive(player, at(16.5), context(3610, 0))).toBe(true)
	end)
end)

describe("SignetGuards.MaxSpeed without a claim to start from", function()
	it("allows studsPerSecond x 1 s + Slack from the known position after a join", function()
		local player = fakePlayer({ Character = character(at(100)) })
		local move = Guards.MaxSpeed(identity, 20, { Slack = 5 })
		expect(move(player, at(125.5), context(1, 0))).toBe(false)
		expect(move(player, at(124.5), context(1, 0))).toBe(true)
	end)

	it("refuses as unreadable while no position is known, and starts once there is one", function()
		local car: BasePart? = nil
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local drive = Guards.MaxSpeed(identity, 120, {
			From = function()
				return car
			end,
		})
		expect(drive(player, Vector3.zero, context(1, 0))).toBe(false)
		expect(Guards.Not(drive)(player, Vector3.zero, context(1, 0))).toBe(false)
		car = S.part(at(500))
		expect(drive(player, at(505), context(1.05, 0))).toBe(true)
	end)

	it("stores nothing for a refused claim, not even the start", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		expect(move(player, at(300), context(1, 0))).toBe(false)
		rootOf(player).Position = at(300)
		expect(move(player, at(305), context(1.1, 0))).toBe(true)
	end)

	it("starts again from the new character after a respawn, within MaxPause too", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		expect(move(player, at(5), context(1, 0))).toBe(true)
		player.Character = character(at(1000))
		expect(move(player, at(6), context(1.1, 0))).toBe(false)
		expect(move(player, at(1005), context(1.1, 0))).toBe(true)
	end)
end)

describe("SignetGuards.MaxSpeed with a limit that falls", function()
	it("keeps of what a higher limit left over at most a second at the new one", function()
		for _, case in { { math.huge, 0.1, 10, 15 }, { 80, 0.25, 8, 12 } } do
			local limit, ping, after, most = table.unpack(case)
			local player = fakePlayer({ Character = character(Vector3.zero), Ping = ping })
			local move = Guards.MaxSpeed(identity, function()
				return limit
			end, { Slack = 0 })
			expect(move(player, at(0), context(10, 0))).toBe(true)
			limit = after
			-- Half a second of movement comes on top.
			expect(move(player, at(most + 0.5), context(10.5, 0))).toBe(false)
			expect(move(player, at(most - 0.5), context(10.5, 0))).toBe(true)
		end
	end)
end)

describe("SignetGuards.MaxSpeed and Teleported", function()
	it("forgets the old claim, so the next one is judged from the known position", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		local now = workspace:GetServerTimeNow()
		expect(move(player, at(5), context(now, 0))).toBe(true)
		rootOf(player).Position = at(1000)
		Guards.Teleported(player)
		expect(move(player, at(6), context(now + 0.1, 0))).toBe(false)
		expect(move(player, at(1021), context(now + 0.1, 0))).toBe(true)
	end)

	it("starts from the given position while the character is still on its way", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		local now = workspace:GetServerTimeNow()
		expect(move(player, at(5), context(now, 0))).toBe(true)
		Guards.Teleported(player, at(1000))
		expect(move(player, at(6), context(now + 0.1, 0))).toBe(false)
		expect(move(player, at(1005), context(now + 0.1, 0))).toBe(true)
	end)

	it("needs no clock in common with the events: the next claim counts whatever its time", function()
		for _, time in { 3, 1e10 } do
			local player = fakePlayer({ Character = character(Vector3.zero) })
			local move = Guards.MaxSpeed(identity, 20)
			expect(move(player, at(5), context(time, 0))).toBe(true)
			rootOf(player).Position = at(1000)
			Guards.Teleported(player, at(1000))
			expect(move(player, at(6), context(time + 0.1, 0))).toBe(false)
			expect(move(player, at(1005), context(time + 0.1, 0))).toBe(true)
		end
	end)

	it("allows a second of movement from the given position, or the time since if that is longer", function()
		TestHost.Pause()
		local now = workspace:GetServerTimeNow()
		for _, case in { { 0.5, 10 }, { 4, 40 } } do
			local since, most = case[1], case[2]
			local player = fakePlayer({ Character = character(Vector3.zero) })
			local move = Guards.MaxSpeed(identity, 10, { Slack = 0, MaxPause = 5 })
			Guards.Teleported(player, at(100))
			expect(move(player, at(100.5 + most), context(now + since, 0))).toBe(false)
			expect(move(player, at(99.5 + most), context(now + since, 0))).toBe(true)
		end
	end)

	it("allows MaxPause seconds from it when no position is known by then", function()
		local player = fakePlayer()
		local move = Guards.MaxSpeed(identity, 10, { Slack = 0 })
		Guards.Teleported(player, at(100))
		local later = context(workspace:GetServerTimeNow() + 3600, 0)
		expect(move(player, at(110.5), later)).toBe(false)
		expect(move(player, at(109.5), later)).toBe(true)
	end)

	it("reaches a guard that has not seen the player yet", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		Guards.Teleported(player, at(1000))
		expect(move(player, at(1005))).toBe(true)
	end)

	it("works on the server's own clock", function()
		TestHost.Pause()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local move = Guards.MaxSpeed(identity, 20)
		expect(move(player, at(5))).toBe(true)
		TestHost.Advance(1.5)
		expect(move(player, at(40))).toBe(false)
		expect(move(player, at(21))).toBe(true)
	end)
end)
