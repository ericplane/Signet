--!nonstrict
-- Each received frame starts with a fresh allowance in the client's reader.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("IntegrationClientReader", {
	Obj = Net.ToClient(t.Struct({ n = t.U8, part = t.AnyInstance })),
	Blob = Net.ToClient(t.Unknown(30000)),
	Three = Net.ToClientArgs(function(_a: number, _b: number, _c: number) end)(t.U8, t.U16, t.U8),
	Four = Net.ToClientArgs(function(_a: number, _b: number, _c: number, _d: number) end)(t.U8, t.U16, t.U8, t.U16),
	UpThree = Net.ToServerArgs(function(_a: number, _b: number, _c: number) end)(t.U8, t.U16, t.U8),
	UpFour = Net.ToServerArgs(function(_a: number, _b: number, _c: number, _d: number) end)(t.U8, t.U16, t.U8, t.U16),
})

describe("client frame reader", function()
	it("reads each frame's refs from its own first ref", function()
		local sim = track.Loopback(Bundle)
		local client = sim.As(sim.Players[1])
		local workspace, players = game:GetService("Workspace"), game:GetService("Players")
		local got = {}
		client.Obj.On(function(v)
			table.insert(got, { v.n, v.part })
		end)
		sim.Step(3)
		sim.Server.Obj.FireAll({ n = 1, part = workspace })
		sim.Step(2)
		sim.Server.Obj.FireAll({ n = 2, part = players })
		sim.Step(2)
		expect(got).toEqual({ { 1, workspace }, { 2, players } })
	end)

	it("counts every received frame's bytes on its lane", function()
		local sim = track.Loopback(Bundle)
		local player = sim.Players[1]
		local rt = Harness.Client(sim, player)
		sim.Step(3)
		local frames = Harness.CaptureS2C(sim, player, "R")
		local before = rt.Stats.Lanes.R.BytesIn
		for n = 1, 3 do
			sim.Server.Obj.FireAll({ n = n, part = game:GetService("Workspace") })
			sim.Step(2)
		end
		local sent = 0
		for _, f in frames do
			sent += buffer.len(f)
		end
		expect(#frames >= 3).toBe(true)
		expect(rt.Stats.Lanes.R.BytesIn - before).toBe(sent)
	end)

	it("takes its generic ceiling from the Welcome's MaxRelFrame", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Config = { Server = { Limits = { MaxRelFrame = 1024 } } } })
		local client = sim.As(sim.Players[1])
		local got = {}
		client.Blob.On(function(v)
			table.insert(got, #v)
		end)
		sim.Step(3)
		sim.Server.Blob.FireAll(string.rep("a", 12000))
		sim.Step(2)
		sim.Server.Blob.FireAll(string.rep("b", 20000))
		sim.Step(2)
		expect(got).toEqual({ 12000 }) -- per-frame limit of max(4096, 16 x 1024)
	end)

	it("refuses a frame over the Welcome's generic ceiling from a server that sends one", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Config = { Server = { Limits = { MaxRelFrame = 1024 } } } })
		local client = sim.As(sim.Players[1])
		local got = {}
		client.Blob.On(function(v)
			table.insert(got, #v)
		end)
		sim.Step(3)
		-- Lift the server's ceiling so only the client enforces the
		-- limit from the Welcome.
		local ceiling = Stream.FrameCeiling
		Stream.FrameCeiling = function(rt)
			return if rt.Realm == "Server" then 1e6 else ceiling(rt)
		end
		local ok, problem = pcall(function()
			sim.Server.Blob.FireAll(string.rep("a", 12000))
			sim.Step(2)
			sim.Server.Blob.FireAll(string.rep("b", 20000))
			sim.Step(2)
		end)
		Stream.FrameCeiling = ceiling
		expect(problem).toBeNil()
		expect(ok).toBe(true)
		-- The Welcome sets max(4096, 16 x 1024) in place of the default 16 x 16384.
		expect(got).toEqual({ 12000 })
	end)

	it("hands three and four arguments to handlers in order, on both sides", function()
		local sim = track.Loopback(Bundle)
		local player = sim.Players[1]
		local client = sim.As(player)
		local got = {}
		client.Three.On(function(...)
			table.insert(got, { "c3", ... })
		end)
		client.Four.On(function(...)
			table.insert(got, { "c4", ... })
		end)
		sim.Server.UpThree.On(function(p, ...)
			table.insert(got, { "s3", p == player, ... })
		end)
		sim.Server.UpFour.On(function(p, ...)
			table.insert(got, { "s4", p == player, ... })
		end)
		sim.Step(3)
		for i = 1, 2 do
			sim.Server.Three.FireAll(i, 300 + i, 7)
			sim.Server.Four.FireAll(i, 400 + i, 8, 500 + i)
			client.UpThree.Fire(i, 600 + i, 9)
			client.UpFour.Fire(i, 700 + i, 10, 800 + i)
		end
		sim.Step(3)
		local by = {}
		for _, row in got do
			by[row[1]] = by[row[1]] or {}
			table.insert(by[row[1]], row)
		end
		expect(by).toEqual({
			c3 = { { "c3", 1, 301, 7 }, { "c3", 2, 302, 7 } },
			c4 = { { "c4", 1, 401, 8, 501 }, { "c4", 2, 402, 8, 502 } },
			s3 = { { "s3", true, 1, 601, 9 }, { "s3", true, 2, 602, 9 } },
			s4 = { { "s4", true, 1, 701, 10, 801 }, { "s4", true, 2, 702, 10, 802 } },
		})
	end)
end)
