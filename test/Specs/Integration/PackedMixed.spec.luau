--!nonstrict
-- Send each of 600 generated frames twice. One client keeps the first record as a run
-- of one body in Schema/Faces. The other writes it back immediately. Compare frames,
-- pending records, mirrors and flush credit with tight budgets, long IDs, mixed
-- members, Unordered sends, acknowledgements and phase requests.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Signet = ReplicatedStorage.Packages.Signet
local Stream = require(Signet.Sched.Stream)
local Flush = require(Signet.Sched.Flush)
local Phase = require(Signet.Sched.Phase)
local Tab = require(Signet.Sched.Tab)
local Wake = require(Signet.Sched.Wake)
local Records = require(Signet.Wire.Records)
local t = Net.T
local Slot = Harness.Slot

local track = Harness.Tracker()
afterEach(track.Cleanup)

local raised = { PerSecond = 65535, Burst = 65535 }
local defs = {
	Small = Net.ToServer(t.U8, { RateLimit = raised }),
	Pair = Net.ToServer(t.Struct({ x = t.F32, y = t.U16 }), { RateLimit = raised }),
	Loose = Net.ToServer(t.U16, { Delivery = "Unordered", RateLimit = raised }),
}
for i = 1, 150 do -- last members need two-byte IDs
	defs[string.format("W%03d", i)] = Net.ToServer(t.F32, { RateLimit = raised })
end
local Bundle = Net.Define("IntegrationPackedMixed", defs)

local function begin()
	local sim = track.Loopback(Bundle, {
		Mode = "Off",
		Seed = 47,
		Config = { Server = { ClientFlush = "Timer", Limits = { EventsBurst = 65535, EventsPerSecond = 65535 } } },
	})
	local rt, face, frames = Harness.Client(sim, sim.Players[1]), sim.As(sim.Players[1]), {}
	rt.Transport.FireServer = function(lane, b)
		table.insert(frames, lane .. buffer.tostring(b))
	end
	face.Small.Fire(0)
	face.Pair.Fire({ x = 0, y = 0 })
	face.W150.Fire(0)
	Flush.Heartbeat(rt, 1 / 30)
	table.clear(frames)
	return { Rt = rt, Face = face, Frames = frames }
end

local function play(world, writeBack: boolean, draw)
	local rt, face = world.Rt, world.Face
	local cs = rt.Client
	local mirror, now = cs.Mirror, rt.Clock.Now()
	Tab.Close(rt) -- an open tab holds the balances
	cs.Limits.EventsPerFrame = draw.PerFrame
	mirror.RBytes.Tokens, mirror.RBytes.Last = draw.Bytes, now
	mirror.Heap.Tokens, mirror.Heap.Last = draw.Heap, now
	mirror.RFrames.Tokens = 1
	mirror.Events.Tokens = mirror.Events.Cap
	local function send(which: number, v: number)
		if which == 0 then
			face.Small.Fire(v % 256)
		elseif which == 1 then
			face.Pair.Fire({ x = v, y = v })
		elseif which == 2 then
			face.W150.Fire(v)
		else
			face.Loose.Fire(v)
		end
		if writeBack and cs.Rel._PackMs ~= nil and cs.Rel.Count == 1 then
			Stream.Materialize(cs.Rel)
		end
	end
	for i = 1, draw.Count do
		send(draw.Member, i)
	end
	if draw.Last < 4 then
		send(draw.Last, 99)
	end
	if draw.Ack then
		Records.WriteDefineAck(cs.Ctrl, { { Slot = 1, Status = 0 } })
		Wake.MarkDirty(rt)
	end
	cs.Phase, rt.Tab[Slot.DT] = nil, false
	if draw.Ask then
		cs.Phase = Phase.New(rt.Tab)
		cs.Phase[Slot.ASKDUE] = true
	end
	Flush.Heartbeat(rt, draw.Delta)
	Tab.Close(rt)
	local bytes, count = Stream.Pending(cs.Rel)
	return { bytes, count, mirror.RBytes.Tokens, mirror.Heap.Tokens, #world.Frames, rt.Tab[Slot.CREDIT] }
end

it("a first record kept as a run of one leaves in the frames a plain record leaves in", function()
	local packed, plain, seed, runs = begin(), begin(), 113, 0
	local function below(n: number): number
		seed = seed * 16807 % 2147483647
		return seed % n
	end
	for i = 1, 600 do
		local draw = {
			PerFrame = 1 + below(256),
			Bytes = if below(3) == 0 then below(16) else below(4096),
			Heap = if below(3) == 0 then below(128) else 65536,
			Member = below(3),
			Count = if below(6) == 0 then below(260) else below(4),
			Last = below(12),
			Ack = below(7) == 0,
			Ask = below(6) == 0,
			Delta = 1 / (if below(3) == 0 then 240 else 60),
		}
		local left, right = play(packed, false, draw), play(plain, true, draw)
		expect({ i, left }).toEqual({ i, right })
		for k, frame in packed.Frames do
			expect(frame).toEqualBytes(plain.Frames[k])
		end
		runs += #packed.Frames
		table.clear(packed.Frames)
		table.clear(plain.Frames)
	end
	expect(runs > 200).toBe(true)
end)
