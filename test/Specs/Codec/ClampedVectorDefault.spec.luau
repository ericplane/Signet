--!nonstrict
-- Clamped vector and CFrame zero defaults must lie inside their bounds so
-- server and client agree.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Zero = require(Signet.Codec.Zero)
local H = require(script.Parent.CodecHelper)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("ClampedVectorDefault", {
	Pos = Net.Value(t.Vector3(t.Clamp(t.Float(10, 20)))),
	OptPos = Net.Value(t.Vector3(t.Float(10, 20, nil, { Clamp = true }))),
})

describe("zero defaults for clamped vectors and CFrames", function()
	it("round-trips Zero.Of when zero lies outside the clamped range or off its grid", function()
		for _, schema in
			{
				t.Vector3(t.Float(10, 20, nil, { Clamp = true })),
				t.Vector3(t.Clamp(t.Float(10, 20))),
				t.Vector2(t.Float(10, 20, nil, { Clamp = true })),
				t.Vector2(t.Clamp(t.Float(10, 20))),
				t.CFrame({ Position = t.Float(10, 20, nil, { Clamp = true }) }),
				t.CFrame({ Position = t.Clamp(t.Float(10, 20)) }),
				t.Vector3(t.Float(-1, 1, 0.3, { Clamp = true })),
			}
		do
			local ok, start = Zero.Of(schema)
			expect(ok).toBe(true)
			expect((H.RoundTrip(H.Codec(schema, "S2C"), start))).toEqual(start)
		end
	end)

	it("agrees between server and client on initial Net.Value without firing a spurious Observe", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local alice = sim.Players[1]
		local seen = {}
		sim.As(alice).Pos.Observe(function(v)
			table.insert(seen, v)
		end)
		sim.Step(3)
		expect(sim.Server.Pos.Get()).toEqual(Vector3.new(10, 10, 10))
		expect(sim.As(alice).Pos.Get()).toEqual(Vector3.new(10, 10, 10))
		expect(sim.Server.OptPos.Get()).toEqual(Vector3.new(10, 10, 10))
		expect(sim.As(alice).OptPos.Get()).toEqual(Vector3.new(10, 10, 10))
		expect(#seen).toBe(1)
	end)
end)
