--!nonstrict
-- A client keeps sending through a stall lasting several seconds. The server must also
-- accept events new to that player and catch up promptly.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Game = Net.Define("LongStallGame", {
	Move = Net.ToServer(t.U32, { RateLimit = { PerSecond = 60, Burst = 120 } }),
	Race = Net.ToServer(t.U32, { Delivery = "Unordered", RateLimit = { PerSecond = 600, Burst = 1200 } }),
	Blob = Net.ToServer(t.Buffer(4000), { RateLimit = { PerSecond = 60, Burst = 120 } }),
})

local function start()
	local sim = track.Loopback(Game, {
		Mode = "Integrity",
		Players = 1,
		Manual = true,
		Seed = 3,
	})
	local alice = sim.Players[1]
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 600, "Ready")
	Harness.Frames(sim, 120)
	return sim, alice
end

-- Hold the client's sends. Each call to the returned function releases the next count
-- frames in order.
local function hold(sim, player): (number?) -> ()
	local transport = Harness.Client(sim, player).Transport
	local fire, held = transport.FireServer, {}
	transport.FireServer = function(...)
		table.insert(held, table.pack(...))
	end
	return function(count)
		if count == nil or count >= #held then
			transport.FireServer = fire
			count = #held
		end
		for _ = 1, count do
			local args = table.remove(held, 1)
			fire(table.unpack(args, 1, args.n))
		end
	end
end

-- On each sending frame the client fires Move and an optional Blob of the chosen byte
-- size. The second result tracks delivery counts and the longest delay in frames.
local function playing(sim, alice, bytes: number)
	local frame, at = 0, {}
	local seen = { Sent = 0, Heard = 0, Late = 0 }
	sim.Server.Move.On(function(_, i)
		seen.Heard += 1
		seen.Late = math.max(seen.Late, frame - at[i])
	end)
	return function(frames: number)
		for _ = 1, frames do
			frame += 1
			at[frame] = frame
			-- Skipping every tenth frame keeps the rate at a sustainable
			-- 54 sends per second.
			if frame % 10 ~= 0 then
				seen.Sent += 1
				sim.As(alice).Move.Fire(frame)
				if bytes > 0 then
					sim.As(alice).Blob.Fire(buffer.create(bytes))
				end
			end
			Harness.Frames(sim, 1)
		end
	end,
		seen
end

describe("a stall of several seconds", function()
	for _, bytes in { 0, 400 } do
		it(`of the connection: on time again two seconds after eight, with {bytes} bytes a frame besides`, function()
			local sim, alice = start()
			local play, seen = playing(sim, alice, bytes)
			play(60)
			local release = hold(sim, alice)
			play(480)
			release()
			play(120)
			seen.Late = 0
			play(120)
			expect(seen.Late <= 6).toBe(true)
			expect(seen.Heard).toBe(seen.Sent)
			expect(sim.Violations(alice)).toEqual({})
		end)
	end

	it("of the server: on time again two seconds after eight", function()
		local sim, alice = start()
		local play, seen = playing(sim, alice, 0)
		play(60)
		sim.Stall(480)
		play(480)
		play(120)
		seen.Late = 0
		play(120)
		expect(seen.Late <= 6).toBe(true)
		expect(seen.Heard).toBe(seen.Sent)
		expect(sim.Violations(alice)).toEqual({})
	end)

	for _, at in { 30, 240, 440 } do
		it(`of the connection, with a server hitch {at} frames into it: nothing refused, on time again`, function()
			local sim, alice = start()
			local play, seen = playing(sim, alice, 0)
			-- Wait for credit from the handshake gap to expire.
			play(720)
			local release = hold(sim, alice)
			play(at)
			sim.Stall(20)
			play(480 - at)
			release()
			play(120)
			seen.Late = 0
			play(120)
			expect(seen.Late <= 6).toBe(true)
			expect(seen.Heard).toBe(seen.Sent)
			expect(sim.Violations(alice)).toEqual({})
		end)
	end

	it("nothing is refused though it takes as long again to come through, of an event never fired before", function()
		local sim, alice = start()
		local heard, sent = 0, 0
		sim.Server.Race.On(function()
			heard += 1
		end)
		local release = hold(sim, alice)
		for frame = 1, 660 do
			-- Nine per frame gives 540 per second, the client's own bucket refill.
			for i = 1, 9 do
				sim.As(alice).Race.Fire(i)
				sent += 1
			end
			Harness.Frames(sim, 1)
			if frame > 300 then
				-- Release twice as many frames as the client sends per frame.
				release(4)
			end
		end
		Harness.Frames(sim, 60)
		expect(heard).toBe(sent)
	end)
end)
