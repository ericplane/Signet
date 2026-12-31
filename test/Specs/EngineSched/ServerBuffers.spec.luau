--!nonstrict
-- Check when the server can reuse a frame buffer and when the transport needs an
-- independent copy.
local RS = game:GetService("ReplicatedStorage")
local AIR = require(RS.Packages.Signet.Sched.Stream).Air
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Mock = require(RS.DevPackages.SignetTest.MockNet)
local Net = require(RS.Packages.Signet)
local describe, it, expect = Jest.describe, Jest.it, Jest.expect
local t = Net.T
local bundle = Net.Define("ServerBufferCheck", {
	Snapshot = Net.ToClient(t.Buffer(4096)),
	Part = Net.ToClient(t.AnyInstance, { Broadcast = "Always" }),
}, { Audience = "Everyone" })

local function make(mode, signing, tag, mac)
	local sim = Test.Loopback(bundle, {
		Mode = mode,
		Players = 1,
		Seed = 7,
		Config = {
			Server = { OutboundBytesPerSecond = 8388608, OutboundBurst = 16777216 },
			Profile = { ServerToClient = signing, TagBytes = tag, Mac = mac },
		},
		Conditions = { Latency = 0.08 },
	})
	sim.Step(20)
	return sim, sim._ServerRuntime, sim.Players[1]
end

local function payload(i, n)
	local b = buffer.create(n or 2112)
	buffer.fill(b, 0, i)
	return b
end

local function copy(b)
	local out = buffer.create(buffer.len(b))
	buffer.copy(out, 0, b)
	return out
end

-- The simulator copies frames on send just as the engine does. Inspect the buffers at
-- handover to see which ones the server reuses.
local function watch(rt)
	local transport = rt.Transport
	local fire, all = transport.FireClient, transport.FireAllClients
	local seen = { R = {}, B = {}, FailB = false, Busy = false }
	transport.Spares = {}
	transport.FireClient = function(lane, player, b, ...)
		if lane == "R" then
			table.insert(seen.R, b)
			seen.Busy = seen.Busy or transport.Spares.R == b
		end
		fire(lane, player, copy(b), ...)
	end
	transport.FireAllClients = function(lane, b, ...)
		if lane == "B" then
			seen.Busy = seen.Busy or transport.Spares.B == b
			table.insert(seen.B, b)
			if seen.FailB then
				seen.FailB = false
				error("one unsent broadcast")
			end
		end
		all(lane, copy(b), ...)
	end
	return seen
end

describe("Server buffer ownership", function()
	for _, config in
		{
			{ "Off", "Unsigned" },
			{ "Integrity", "Unsigned" },
			{ "Integrity", "Signed" },
			{ "Integrity", "Signed", 8, "Blake3" },
			{ "Integrity", "Signed", 8, "Poly1305" },
		}
	do
		local mode, signing, tag, mac = table.unpack(config)
		it(
			`reuses by lane and exact size after return, even with delivery delayed ({mode} {signing} {mac or "Hybrid"})`,
			function()
				local sim, rt, player = make(mode, signing, tag, mac)
				local seen = watch(rt)
				local got = {}
				sim.As(player).Snapshot.On(function(b)
					table.insert(got, buffer.readu8(b, 0))
				end)
				for i = 1, 4 do
					sim.Server.Snapshot.FireAll(payload(i, if i <= 2 then 2300 else 2100))
					Mock.Step(sim._MockNet)
				end
				for i = 5, 6 do
					sim.Server.Snapshot.Fire(player, payload(i))
					Mock.Step(sim._MockNet)
				end
				sim.Step(30)
				expect(got).toEqual({ 1, 2, 3, 4, 5, 6 })
				expect(seen.Busy).toBe(false)
				expect(#seen.B).toBe(4)
				expect(#seen.R).toBe(2)
				expect(seen.B[1] == seen.B[2]).toBe(true)
				expect(seen.B[2] == seen.B[3]).toBe(false)
				expect(seen.B[3] == seen.B[4]).toBe(true)
				expect(seen.R[1] == seen.R[2]).toBe(true)
				sim.Destroy()
			end
		)

		it(
			`preserves a failed B frame before an equal-length successor ({mode} {signing} {mac or "Hybrid"})`,
			function()
				local sim, rt, player = make(mode, signing, tag, mac)
				local seen = watch(rt)
				local got = {}
				sim.As(player).Snapshot.On(function(b)
					table.insert(got, buffer.readu8(b, 0))
				end)
				for i = 1, 4 do
					seen.FailB = i == 2
					-- A resting server would flush twice in this step.
					rt.Sched.Air[AIR.RESTING] = false
					sim.Server.Snapshot.FireAll(payload(i))
					Mock.Step(sim._MockNet)
					if i == 2 then
						expect(rt.Sched.BFrames[1] == seen.B[2]).toBe(true)
						expect(rt.Transport.Spares.B).toBe(nil)
					end
				end
				sim.Step(30)
				expect(got).toEqual({ 1, 2, 3, 4 })
				expect(seen.B[2] == seen.B[3]).toBe(true)
				expect(seen.B[3] == seen.B[4]).toBe(false)
				expect(seen.B[4] == seen.B[5]).toBe(true)
				sim.Destroy()
			end
		)
	end

	it("leaves a transport that keeps its frames independent ones", function()
		local sim, rt, player = make("Integrity", "Unsigned")
		local got = {}
		rt.Transport.Spares = nil
		local seen, all = {}, rt.Transport.FireAllClients
		rt.Transport.FireAllClients = function(lane, b, ...)
			if lane == "B" then
				seen[b] = true
			end
			all(lane, b, ...)
		end
		sim.As(player).Snapshot.On(function(b)
			table.insert(got, buffer.readu8(b, 0))
		end)
		for i = 1, 5 do
			sim.Server.Snapshot.FireAll(payload(i))
			Mock.Step(sim._MockNet)
		end
		sim.Step(30)
		expect(got).toEqual({ 1, 2, 3, 4, 5 })
		local distinct = 0
		for _ in seen do
			distinct += 1
		end
		expect(distinct >= 5).toBe(true)
		sim.Destroy()
	end)

	it("makes each small frame anew, and keeps refs with their own B calls", function()
		local sim, rt, player = make("Integrity", "Unsigned")
		local seen = watch(rt)
		local got = {}
		sim.As(player).Part.On(function(v)
			table.insert(got, v)
		end)
		sim.Server.Part.FireAll(workspace)
		Mock.Step(sim._MockNet)
		sim.Server.Part.FireAll(RS)
		Mock.Step(sim._MockNet)
		sim.Step(30)
		expect(got[1] == workspace and got[2] == RS).toBe(true)
		expect(#seen.B).toBe(2)
		expect(seen.B[1] == seen.B[2]).toBe(false)
		-- A small frame between two large ones must leave the large buffer available
		-- for reuse.
		for _, size in { 2100, 40, 2100 } do
			sim.Server.Snapshot.FireAll(payload(1, size))
			Mock.Step(sim._MockNet)
		end
		expect(#seen.B).toBe(5)
		expect(seen.B[3] == seen.B[5]).toBe(true)
		sim.Destroy()
	end)
end)
