--!nonstrict
-- A t.Custom Read failure in Net.Decode happens outside the gate and must leave the
-- reason for the next refused frame unchanged.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Frame = require(ReplicatedStorage.Packages.Signet.Security.Frame)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local function custom(id: string, read: (b: buffer, at: number, n: number) -> (any, number))
	return t.Custom({
		Id = id,
		MinSize = 1,
		MaxSize = 1,
		Write = function(b, at, v)
			buffer.writeu8(b, at, v)
			return 1
		end,
		Read = read,
	})
end

local Throwing = custom("ReadFailureLeakThrow", function()
	error("corrupt-datastore-blob", 0)
end)
local Yielding = custom("ReadFailureLeakYield", function()
	coroutine.yield()
	return 1, 1
end)

local Bundle = Net.Define("IntegrationReadFailureLeak", { Ping = Net.ToServer(t.U8) })

local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
end)

-- Check which strike the server assigns to an unknown record ID after Net.Decode fails.
local function strikeAfter(codec: any)
	local sim = track.Loopback(Bundle, { Seed = 7 })
	local alice = sim.Players[1]
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 600, "alice Ready")
	local logs = Harness.Logs()
	local decoded = Net.Decode(codec, Net.Encode(codec, 1))
	local client = Harness.Client(sim, alice)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	local body = buffer.create(1)
	buffer.writeu8(body, 0, 0x7F)
	sim.Inject(alice, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, body, 0, 1))
	Harness.Frames(sim, 1)
	logs.Stop()
	return {
		Decoded = decoded.Ok,
		Violations = sim.Violations(alice),
		Score = sim.ServerNet.Server.Score(alice),
		ReadLogs = #logs.Find("LISTENER_ERROR"),
	}
end

describe("a failed Net.Decode and the receive gate", function()
	it("keeps a throwing Read's error out of the next player's violation", function()
		local seen = strikeAfter(Throwing)
		expect(seen.Decoded).toBe(false)
		expect(#seen.Violations).toBe(1)
		expect(seen.Violations[1].Reason).toBeNil()
		expect(seen.Score).toBeGreaterThan(0)
	end)

	it("still strikes the next refused frame after a yielding Read", function()
		local seen = strikeAfter(Yielding)
		expect(seen.Decoded).toBe(false)
		expect(seen.ReadLogs).toBe(0)
		expect(#seen.Violations).toBe(1)
		expect(seen.Score).toBeGreaterThan(0)
	end)
end)
