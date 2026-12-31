--!nonstrict
-- The real receive path must keep players and sessions separate.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net

local t = Net.T

local Bundle = Net.Define("CapturedFrames", {
	Ping = Net.ToServer(t.U8),
	Blip = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function kinds(list)
	local out = {}
	for _, v in list do
		table.insert(out, v.Kind)
	end
	return out
end

local function listen(sim)
	local got = {}
	sim.Server.Ping.On(function(player, v)
		table.insert(got, `{player.Name}:R{v}`)
	end)
	sim.Server.Blip.On(function(player, v)
		table.insert(got, `{player.Name}:U{v}`)
	end)
	return got
end

for _, mode in Harness.SignedModes do
	describe(`one player's sealed frames sent as another player (Mode {mode})`, function()
		for _, lane in { "R", "U" } do
			it(`{lane}: Alice's frame sent by Bob is refused, strikes Bob only, costs Alice nothing`, function()
				local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
				local alice, bob = sim.Players[1], sim.Players[2]
				local got = listen(sim)
				local frames = Harness.CaptureC2S(sim, alice, lane)
				if lane == "R" then
					sim.As(alice).Ping.Fire(1)
				else
					sim.As(alice).Blip.Fire(1)
				end
				sim.Step()
				expect(#got).toBe(1)
				local stolen = frames[#frames]
				expect(stolen).never.toBeNil()
				-- Bob submits a copy of Alice's frame as his own, as two cooperating
				-- clients could do.
				sim.Inject(bob, lane, stolen)
				sim.Step()
				expect(#got).toBe(1)
				expect(#sim.Violations(bob) >= 1).toBe(true)
				expect(sim.ServerNet.Server.Score(bob) > 0).toBe(true)
				expect(#sim.Violations(alice)).toBe(0)
				expect(sim.ServerNet.Server.Score(alice)).toBe(0)
				-- Both sessions must still accept their own frames.
				if lane == "R" then
					sim.As(bob).Ping.Fire(2)
					sim.As(alice).Ping.Fire(3)
				else
					sim.As(bob).Blip.Fire(2)
					sim.As(alice).Blip.Fire(3)
				end
				sim.Step()
				expect(#got).toBe(3)
				expect(#sim.Violations(alice)).toBe(0)
			end)
		end
	end)

	describe(`captured datagrams (Mode {mode})`, function()
		it("a datagram sent again is never dispatched twice, at once or after later traffic", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = listen(sim)
			local frames = Harness.CaptureC2S(sim, alice, "U")
			sim.As(alice).Blip.Fire(1)
			sim.Step()
			expect(#got).toBe(1)
			local first = frames[#frames]
			sim.Inject(alice, "U", first)
			sim.Step()
			expect(#got).toBe(1)
			-- Another 100 datagrams put the first one well outside the replay window.
			-- It must still be refused.
			for i = 1, 100 do
				sim.As(alice).Blip.Fire(i % 200)
				sim.Step()
			end
			local after = #got
			sim.Inject(alice, "U", first)
			sim.Step()
			expect(#got).toBe(after)
			-- Networks can delay or duplicate datagrams. Gate.OnU must drop them
			-- without a strike.
			expect(#sim.Violations(alice)).toBe(0)
			expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		end)

		it("reliable frames delivered out of order are not dispatched out of order or twice", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = listen(sim)
			-- Hold Alice's next two reliable frames so the second can arrive first.
			local transport = sim._ClientRuntime(alice).Transport
			local fire = transport.FireServer
			local held = {}
			transport.FireServer = function(l, frame, ...)
				if l == "R" and typeof(frame) == "buffer" then
					local copy = buffer.create(buffer.len(frame))
					buffer.copy(copy, 0, frame)
					table.insert(held, copy)
					return
				end
				return fire(l, frame, ...)
			end
			sim.As(alice).Ping.Fire(1)
			sim.Step()
			sim.As(alice).Ping.Fire(2)
			sim.Step()
			transport.FireServer = fire
			expect(#held).toBe(2)
			sim.Inject(alice, "R", held[2])
			sim.Step()
			sim.Inject(alice, "R", held[1])
			sim.Step()
			sim.Inject(alice, "R", held[2])
			sim.Step()
			-- The second frame runs and leaves a gap. The first then comes too late for
			-- its number and is refused.
			expect(got).toEqual({ "Player1:R2" })
			expect(kinds(sim.Violations(alice))).toEqual({ "SeqGap", "Replay" })
		end)
	end)
end
