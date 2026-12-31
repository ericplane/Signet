--!nonstrict
-- Inbound hooks report the sizes of records they see. Definition counters also include
-- bytes that never reach a hook.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("InboundBytes", {
	Gold = Net.Value(t.U16, { Default = 0 }),
	Read = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
	Write = Net.Call(t.U8, t.U32, { Idempotent = true }),
	Blob = Net.Call(t.U8, t.Buffer(1000), { Idempotent = true }),
	Ask = Net.CallClient(t.U8, t.Buffer(1000)),
	Move = Net.ToClient({ id = t.U8, n = t.U8 }, { Delivery = "Latest", LatestKey = "id" }),
	Pulse = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Up = Net.ToServer(t.U8),
})

describe("Inbound hook bytes", function()
	it("reports the bytes of a request to an inbound hook", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local c = sim.As(sim.Players[1])
		local bytes
		sim.ServerNet.Use({
			Name = "count",
			Inbound = function(ctx)
				bytes = ctx.Bytes
			end,
		})
		sim.Server.Read.Handle(function(_, v)
			return v
		end)
		expect(sim.Await(function()
			return c.Read.Invoke(3)
		end)).toBe(3)
		local received = sim.Stats().Definitions["InboundBytes.Read"].BytesIn
		expect(received > 0).toBe(true)
		expect(bytes).toBe(received)
	end)

	it("shows hooks events and received requests, and no values, sent calls or answers", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local c, seen = sim.As(p), {}
		for side, net in { server = sim.ServerNet, client = sim.ClientNet(p) } do
			local function note(ctx)
				seen[`{side} {ctx.Direction} {ctx.Event}`] = true
			end
			net.Use({ Name = "note", Inbound = note, Outbound = note })
		end
		sim.Server.Up.On(function() end)
		c.Pulse.On(function() end)
		c.Gold.Observe(function() end)
		sim.Server.Read.Handle(function(_, v)
			return v
		end)
		c.Ask.Handle(function()
			return buffer.create(10)
		end)
		c.Up.Fire(1)
		sim.Server.Pulse.Fire(p, 2)
		sim.Server.Gold.Set(3)
		expect(sim.Await(function()
			return c.Read.Invoke(4)
		end)).toBe(4)
		expect(sim.Await(function()
			return sim.Server.Ask.Try(p, 5).Ok
		end)).toBe(true)
		expect(c.Gold.Get()).toBe(3)
		expect(seen).toEqual({
			["client Out InboundBytes.Up"] = true,
			["server In InboundBytes.Up"] = true,
			["server Out InboundBytes.Pulse"] = true,
			["client In InboundBytes.Pulse"] = true,
			["server In InboundBytes.Read"] = true,
			["client In InboundBytes.Ask"] = true,
		})
	end)
end)

describe("An answer's bytes", function()
	it("count in its definition on both sides, a stored answer again, and in neither side's records", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local c, peer, runs = sim.As(p), sim.ClientNet(p), 0
		local function counted(name)
			local at, there = sim.Stats().Definitions[name], peer.Stats().Definitions[name]
			return {
				at.BytesOut,
				at.BytesIn,
				at.Sent,
				at.Received,
				there.BytesOut,
				there.BytesIn,
				there.Sent,
				there.Received,
			}
		end
		sim.Server.Blob.Handle(function()
			runs += 1
			return buffer.create(500)
		end)
		for _ = 1, 2 do
			sim.Await(function()
				return c.Blob.Invoke(3, { Key = "same" })
			end)
		end
		expect(runs).toBe(1)
		local blob = counted("InboundBytes.Blob")
		-- Each of two records carries a two-byte length and 500 bytes of data.
		expect(blob).toEqual({ 2 * 502, blob[2], 0, 2, blob[2], 2 * 502, 2, 0 })
		c.Ask.Handle(function()
			return buffer.create(300)
		end)
		sim.Await(function()
			return sim.Server.Ask.Try(p, 5)
		end)
		local ask = counted("InboundBytes.Ask")
		expect(ask).toEqual({ ask[1], 302, 1, 0, 302, ask[1], 0, 1 })
	end)

	it("count for an error's text too, and are nothing for a refusal", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local p = sim.Players[1]
		local c, peer = sim.As(p), sim.ClientNet(p)
		sim.Server.Read.Handle(function()
			error("no")
		end)
		expect(sim.Await(function()
			return c.Read.Try(3).Error
		end)).toBe("HandlerError")
		local at = sim.Stats().Definitions["InboundBytes.Read"].BytesOut
		expect(at).toBeGreaterThan(0)
		expect(peer.Stats().Definitions["InboundBytes.Read"].BytesIn).toBe(at)
		sim.Server.Write.Guard(function()
			return false
		end)
		sim.Server.Write.Handle(function()
			return 1
		end)
		expect(sim.Await(function()
			return c.Write.Try(3, { Key = "k" }).Error
		end)).toBe("Rejected")
		expect(sim.Stats().Definitions["InboundBytes.Write"].BytesOut).toBe(0)
		expect(peer.Stats().Definitions["InboundBytes.Write"].BytesIn).toBe(0)
	end)
end)
