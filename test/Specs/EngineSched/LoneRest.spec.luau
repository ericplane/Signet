--!nonstrict
-- When a timer flush sends the only record, the client can rest immediately. The next
-- Heartbeat should skip the engine clock read and still match a client that runs its
-- Beat.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Net = require(ReplicatedStorage.Packages.Signet)

local Harness = require(script.Parent.Parent.Integration.Harness)
local Client = require(ReplicatedStorage.Packages.Signet.Session.Client)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T
local Slot = Harness.Slot

local Bundle = Net.Define("LoneRest", {
	Press = Net.ToServer(t.U16),
	Move = Net.ToServerArgs(function(_code: number, _value: number) end, { Hot = true })(t.U8, t.F32),
	Note = Net.ToClient(t.U16),
}, { Audience = "Everyone" })

local function newSim(mode: string, fps: number)
	local sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 5, Mode = mode })
	local player = sim.Players[1]
	Harness.ClientFps(sim, player, fps)
	sim._MockNet.SubFrame = true
	local log = {}
	local srt = sim._ServerRuntime
	sim.Server.Press.On(function(_, value)
		table.insert(log, `Press {value} at {srt.Frame}`)
	end)
	sim.Server.Move.On(function(_, code, value)
		table.insert(log, `Move {code} {value} at {srt.Frame}`)
	end)
	for _ = 1, 60 do
		MockNet.Step(sim._MockNet)
	end
	return { Sim = sim, Client = sim.As(player), Rt = sim._ClientRuntime(player), Log = log, Player = player }
end

for _, mode in { "Integrity", "Off" } do
	it(`ends a wait for a cutoff with the timer's flush, once the samples are stale ({mode})`, function()
		local s = newSim(mode, 240)
		-- The first PHASE creates the client's phase state.
		Client.OnPhase(s.Rt, 0, 0, 0)
		local phase = s.Rt.Client.Phase
		-- Simulate samples going stale while a record waits.
		phase[Slot.ANSWERED], phase[Slot.WAITING] = -math.huge, phase[Slot.LASTTARGET] + 1
		Harness.Late(s.Rt)
		s.Client.Press.Fire(1)
		Harness.ClientBeat(s.Rt, 1 / 240)
		-- The timer must take the waiting record.
		expect(s.Rt.Client.Rel.Count).toBe(0)
		expect(phase[Slot.WAITING]).toBe(0)
	end)

	for _, fps in { 240, 60 } do
		describe(`A lone send's flush, {mode}, {fps} FPS`, function()
			it("rests at once: the next Heartbeat reads no engine time", function()
				local s = newSim(mode, fps)
				local crt = s.Rt
				-- Count engine reads on the two Heartbeats following the lone send.
				local reads, sentAt, clock = 0, math.huge, crt.Clock.ServerTime
				crt.Clock.ServerTime = function()
					if crt.Frame > sentAt and crt.Frame <= sentAt + 2 then
						reads += 1
					end
					return clock()
				end
				local transport = crt.Transport
				crt.Transport = setmetatable({
					FireServer = function(lane, ...)
						if lane == "R" then
							sentAt = crt.Frame
						end
						return transport.FireServer(lane, ...)
					end,
				}, { __index = transport })
				for n = 1, 6 do
					for _ = 1, 8 do
						MockNet.Step(s.Sim._MockNet)
					end
					-- The safety check also reads the clock once a second. Handshake
					-- jobs use CPU time, so the exact Heartbeat varies. Keep that check
					-- outside the measurement.
					while crt.Tab[Slot.CALMAT] - crt.FrameNow < 12 / fps do
						MockNet.Step(s.Sim._MockNet)
					end
					sentAt = math.huge
					if n % 2 == 0 then
						s.Client.Press.Fire(n)
					else
						s.Client.Move.Fire(n, n + 0.5)
					end
					local guard = 0
					while crt.Frame <= sentAt + 2 do
						MockNet.Step(s.Sim._MockNet)
						guard += 1
						expect(guard < 20).toBe(true)
					end
					expect(reads).toBe(0)
					reads = 0
				end
				s.Sim.Step()
				expect(#s.Log).toBe(6)
				expect(MockNet.TakeErrors(s.Sim._MockNet)).toEqual({})
			end)
		end)
	end
end
