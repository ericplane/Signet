--!nonstrict
-- In Mode Off a client that needs keyframes asks once and returns to a calm frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local SessionClient = require(Signet.Session.Client)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("OffResync", {
	Ping = Net.ToServer(t.U8),
	State = Net.Value({ a = t.U16, b = t.U16 }, { Delta = true, Default = { a = 1, b = 2 } }),
})

describe("Mode Off client RESYNC and calm frame recovery", function()
	it("can send RESYNC in Mode Off when WantKeyframes is requested and returns to calm frame", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice = sim.Players[1]
		local clientRt = Harness.Client(sim, alice)

		-- An ordinary client event makes the session active.
		sim.As(alice).Ping.Fire(1)
		sim.Step(3)

		-- Request keyframes as the client would after refusing a delta.
		SessionClient.WantKeyframes(clientRt)
		SessionClient.Keyframes(clientRt)
		sim.Run(3)

		expect(clientRt.Stats.Security["Resync.Sent"] >= 1).toBe(true)
		expect((clientRt.Client :: any)._P.WantKeyframes).toBe(false)
		-- A future calm frame shows that the request no longer keeps the client busy.
		expect(clientRt.Tab[Harness.Slot.CALMFRAME] > clientRt.Frame).toBe(true)
	end)
end)
