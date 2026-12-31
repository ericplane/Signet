--!nonstrict
-- A flush from inside a transport send charges and routes as the outer flush would.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local B = Net.Define("NestedFlush", {
	V = Net.Value(t.U8),
	R = Net.ToClient(t.U8, { Hot = true }),
	U = Net.ToClient(t.U8, { Delivery = "Latest" }),
	Crowd = Net.ToClient(t.U32, { Delivery = "Latest" }),
	Chunk = Net.ToClient(t.Buffer(800), { Delivery = "Unreliable" }),
})
it("charges one dirty value's frame from the balances SetBudget settles during the send", function()
	local sim = track.Loopback(B, { Mode = "Off", Config = { Server = { OutboundBurst = 30 } } })
	sim.Step(4)
	local p, rt = sim.Players[1], H.Server(sim)
	local s = H.Session(sim, p)
	sim.Server.R.Fire(p, 1)
	sim.ServerNet.Flush()
	sim.Server.R.Fire(p, 2)
	sim.ServerNet.Flush()
	local before = s.Bucket.Tokens
	local fire = rt.Transport.FireClient
	local after, length
	rt.Transport.FireClient = function(lane, who, frame, ...)
		rt.Transport.FireClient = fire
		local now = rt.Clock.Now
		local floor = rt.FrameNow + 0.001
		rt.Clock.Now = function()
			return math.max(now(), floor)
		end
		sim.ServerNet.Server.SetBudget(p, 4096)
		after, length = s.Bucket.Tokens, buffer.len(frame)
		return fire(lane, who, frame, ...)
	end
	sim.Server.V.Set(9)
	sim.ServerNet.Flush()
	local main, reserve = s.Bucket.Tokens, s.Reserve.Tokens
	local frames = H.CaptureS2C(sim, p, "V")
	sim.Server.Crowd.FireAll(13)
	sim.ServerNet.Flush()
	expect({ before, after, length, main, reserve, #frames }).toEqual({ 2, 30, 2, 16, 16384, 0 })
end)

-- The scheduler removes each frame from UFrames before calling FireClient. Otherwise a
-- nested flush could send the same frame to another player.
for _, kind in { "sole", "soleThenReliable", "idle" } do
	it("sends P's U to P alone when a send callback flushes, " .. kind, function()
		local sim = track.Loopback(B, { Mode = "Off", Players = 2 })
		sim.Step(4)
		local rt = H.Server(sim)
		local p = next(rt.Sessions)
		local q = next(rt.Sessions, p)
		local gotQ = {}
		sim.As(q).U.On(function(v)
			table.insert(gotQ, v)
		end)
		local transport = rt.Transport
		local sent, inside = {}, false
		local fire = transport.FireClient
		local before = sim.ServerNet.Stats().Lanes.U.FramesOut
		transport.FireClient = function(lane, who, frame, ...)
			table.insert(sent, lane .. (if who == p then "P" else "Q"))
			if lane == "U" and not inside then
				inside = true
				sim.Server.V.SetFor(if kind == "idle" then q else p, 7)
				if kind == "soleThenReliable" then
					sim.Server.V.SetFor(q, 8)
				end
				if kind ~= "sole" then
					sim.Server.R.Fire(q, 9)
				end
				sim.ServerNet.Flush()
				inside = false
			end
			return fire(lane, who, frame, ...)
		end
		sim.Server.U.Fire(p, 43)
		sim.ServerNet.Flush()
		transport.FireClient = fire
		local n = sim.ServerNet.Stats().Lanes.U.FramesOut - before
		sim.Step(3)
		local toP, toQ, rToQ = 0, 0, 0
		for _, entry in sent do
			if entry == "UP" then
				toP += 1
			elseif entry == "UQ" then
				toQ += 1
			elseif entry == "RQ" then
				rToQ += 1
			end
		end
		expect({ sent[1], toP, n, toQ, rToQ, gotQ }).toEqual({
			"UP",
			1,
			1,
			0,
			if kind == "sole" then 0 else 1,
			{},
		})
	end)
end

it("sends each of P's datagram frames once when the first one's send flushes", function()
	local sim = track.Loopback(B, { Mode = "Off", Players = 2 })
	sim.Step(4)
	local rt = H.Server(sim)
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local transport, sent = rt.Transport, {}
	local fire = transport.FireClient
	transport.FireClient = function(lane, who, frame, ...)
		if lane == "U" then
			table.insert(sent, if who == p then "P" else "Q")
			if #sent == 1 then
				sim.Server.V.SetFor(q, 8)
				sim.Server.R.Fire(q, 9)
				sim.ServerNet.Flush()
			end
		end
		return fire(lane, who, frame, ...)
	end
	for _ = 1, 3 do
		sim.Server.Chunk.Fire(p, buffer.create(800))
	end
	sim.ServerNet.Flush()
	transport.FireClient = fire
	expect(sent).toEqual({ "P", "P", "P" })
end)
