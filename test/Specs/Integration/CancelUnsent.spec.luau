--!nonstrict
-- Cancellation skips an unsent request and sends a cancel for one already on its way.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("CancelUnsent", {
	Down = Net.ToClient(t.U8),
	Open = Net.ToClient(t.U8),
	Up = Net.ToServer(t.U8),
	Read = Net.Call(t.U8, t.U8),
	Write = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Ask = Net.CallClient(t.U8, t.U8),
	Gold = Net.Value(t.U16),
})

for _, mode in Harness.Modes do
	describe("Cancel before send (Mode " .. mode .. ")", function()
		local function loop()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local p = sim.Players[1]
			return sim, p, sim.As(p)
		end

		it("a same-turn cancel reaches the handler or skips the unsent call", function()
			local sim, _, c = loop()
			local token, ctx, parked, result = Net.CancelToken()
			sim.Server.Read.Handle(function(_, v, context)
				ctx, parked = context, coroutine.running()
				coroutine.yield()
				return v
			end)
			sim.Spawn(function()
				result = c.Read.Try(1, { Cancel = token })
			end)
			token:Cancel()
			sim.Step(6)
			expect(result.Error).toBe("Cancelled")
			if parked then
				coroutine.resume(parked)
				expect(ctx.Cancelled).toBe(true)
			end
		end)
	end)
end

local PairBundle = Net.Define("CancelUnsentPair", {
	Read = Net.Call(t.U8, t.U8),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Blob = Net.ToServer(t.Buffer(8192)),
	Up = Net.ToServer(t.U8),
})

describe("Cancel before send, other calls queued", function()
	it("cancelling an unsent call leaves adjacent requests intact", function()
		local sim = track.Loopback(PairBundle, { Mode = "Integrity" })
		local p = sim.Players[1]
		local c = sim.As(p)
		local token, seen, replies = Net.CancelToken(), {}, {}
		sim.Server.Read.Handle(function(_, v)
			table.insert(seen, v)
			return v
		end)
		for i = 1, 3 do
			sim.Spawn(function()
				local r = c.Read.Try(i, if i == 2 then { Cancel = token } else nil)
				replies[i] = r.Error or r.Value
			end)
		end
		token:Cancel()
		sim.Step(6)
		expect(replies).toEqual({ 1, "Cancelled", 3 })
		expect(seen).toEqual({ 1, 3 })
	end)
end)
