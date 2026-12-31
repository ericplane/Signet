--!nonstrict
-- A stall or a slow PC must leave honest players free of strikes. Check delivery within
-- the connection timeout and the reference limit of one datagram.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Game = Net.Define("HonestPlayer", {
	Move = Net.ToServer(t.U32, { RateLimit = "Input" }),
	Swing = Net.ToServer(t.U32, { RateLimit = "Action" }),
	Aim = Net.ToServer(t.U32, { Delivery = "Unreliable" }),
})

local LOOSE = { PerSecond = 300, Burst = 600 }
local Crowd = Net.Define("HonestPlayerCrowd", {
	Hit = Net.ToServer(t.Instance.BasePart, { Delivery = "Unreliable", RateLimit = LOOSE }),
	Near = Net.ToServer({ id = t.U8, who = t.Instance.BasePart }, {
		Delivery = "Latest",
		LatestKey = "id",
		RateLimit = LOOSE,
	}),
})

local function start()
	local sim = track.Loopback(Game, { Mode = "Integrity", Players = 1, Manual = true, Seed = 3 })
	local alice = sim.Players[1]
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 600, "Ready")
	Harness.Frames(sim, 720)
	local heard = { Move = 0, Swing = 0, Aim = 0 }
	for name in heard do
		sim.Server[name].On(function()
			heard[name] += 1
		end)
	end
	return sim, alice, heard
end

local function hold(sim, player): () -> number
	local transport = Harness.Client(sim, player).Transport
	local fire, held = transport.FireServer, {}
	transport.FireServer = function(...)
		table.insert(held, table.pack(...))
	end
	return function()
		transport.FireServer = fire
		local n = #held
		for _, args in held do
			fire(table.unpack(args, 1, args.n))
		end
		return n
	end
end

describe("an honest player", function()
	for _, seconds in { 8, 12, 16, 20, 30 } do
		it(`whose connection stands still for {seconds} s while they play`, function()
			local sim, alice, heard = start()
			local sent = { Move = 0, Swing = 0 }
			local function play(frames: number)
				for frame = 1, frames do
					-- Send movement input 30 times a second.
					if frame % 2 == 0 then
						sent.Move += 1
						sim.As(alice).Move.Fire(frame)
					end
					-- Swing twice a second.
					if frame % 30 == 0 then
						sent.Swing += 1
						sim.As(alice).Swing.Fire(frame)
					end
					Harness.Frames(sim, 1)
				end
			end
			play(120)
			local release = hold(sim, alice)
			play(seconds * 60)
			expect(release() >= 29 * seconds).toBe(true) -- release all held frames at once
			play(600)
			sim.Step(30)
			expect(sim.ServerNet.Server.Score(alice)).toBe(0)
			-- Roblox drops a silent client after about 20 seconds. Check full delivery
			-- up to that point.
			if seconds <= 20 then
				expect(heard.Move).toBe(sent.Move)
				expect(heard.Swing).toBe(sent.Swing)
				expect(sim.Violations(alice)).toEqual({})
			end
		end)
	end

	for _, fps in { 30, 10, 4 } do
		it(`on a PC that runs {fps} frames a second`, function()
			local sim, alice, heard = start()
			Harness.ClientFps(sim, alice, fps)
			local sent = { Move = 0, Swing = 0, Aim = 0 }
			local every = 60 // fps
			for frame = 1, 600 do
				if frame % every == 0 then
					-- Each client frame sends a movement, an aim and any clicks since
					-- the last frame.
					sent.Move += 1
					sim.As(alice).Move.Fire(frame)
					sent.Aim += 1
					sim.As(alice).Aim.Fire(frame)
					if frame % 60 < every then
						for _ = 1, 3 do
							sent.Swing += 1
							sim.As(alice).Swing.Fire(frame)
						end
					end
				end
				Harness.Frames(sim, 1)
			end
			sim.Step(60)
			expect(heard.Move).toBe(sent.Move)
			expect(heard.Swing).toBe(sent.Swing)
			expect(sim.Violations(alice)).toEqual({})
		end)
	end

	it("who tells of 100 Instances in one frame, by datagrams", function()
		for _, mode in Harness.Modes do
			local sim = track.Loopback(Crowd, { Mode = mode, Players = 1 })
			local alice = sim.Players[1]
			local parts, hits, near = {}, 0, {}
			local arena = Instance.new("Folder")
			arena.Parent = game:GetService("Workspace")
			for i = 1, 100 do
				parts[i] = Instance.new("Part")
				parts[i].Parent = arena
			end
			sim.Server.Hit.On(function()
				hits += 1
			end)
			sim.Server.Near.On(function(_, v)
				near[v.id] = v.who
			end)
			for _, part in parts do
				sim.As(alice).Hit.Fire(part)
			end
			sim.Step(5)
			-- Only 64 references fit in one datagram. The remaining hits have no room.
			expect(hits).toBe(64)
			for id, part in parts do
				sim.As(alice).Near.Fire({ id = id, who = part })
			end
			sim.Step(5)
			expect(near).toEqual(parts)
			expect(sim.Violations(alice)).toEqual({})
			arena:Destroy()
		end
	end)
end)
