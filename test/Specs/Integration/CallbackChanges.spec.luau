--!nonstrict
-- A callback can change the work in progress. Compare send order, updates and the bytes
-- visible to codecs with the recorded results.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
local action
local function wrap(v)
	if action then
		local current = action
		action = nil
		current()
	end
	return v
end
local wrapped = t.Wrap(t.U8, wrap, function(v)
	return v
end)
local entry = t.Struct({ name = t.String(8), points = t.U8 })
local offsets = {}
local tagged = t.Custom({
	Id = "Review191Tagged",
	MinSize = 2,
	MaxSize = 2,
	Write = function(b, at, v)
		table.insert(offsets, at)
		buffer.writeu8(b, at, v)
		buffer.writeu8(b, at + 1, at % 256)
		return 2
	end,
	Read = function(b, at)
		return buffer.readu8(b, at), 2
	end,
})
local bundle = Net.Define("Review191", {
	Notice = Net.ToClient(wrapped, { Delivery = "Unreliable" }),
	Small = Net.ToClient(wrapped, { Broadcast = "Auto" }),
	Map = Net.Value(t.Map(t.U8, entry, 64), { Delta = true, OnInvalid = "Error" }),
	Tagged = Net.ToClient(tagged, { Delivery = "Unreliable", Hot = true }),
	Big = Net.ToClient(t.Buffer(49152), { Broadcast = "Never" }),
})
local paths = Harness.Internal.BundleRecord(bundle).ByPath
local expect, it = Jest.expect, Jest.it
Jest.afterEach(function()
	action = nil
	track.Cleanup()
end)

it("invokes outbound middleware installed by the current unreliable payload converter", function()
	local sim = track.Loopback(bundle, { Mode = "Integrity" })
	local calls, got = 0, {}
	sim.As(sim.Players[1]).Notice.On(function(v)
		table.insert(got, v)
	end)
	sim.Server.Notice.FireAll(1)
	sim.Step(3)
	action = function()
		sim.ServerNet.Use({
			Name = "Review191Notice",
			Outbound = function()
				calls += 1
				return false
			end,
		})
	end
	sim.Server.Notice.FireAll(2)
	sim.Step(3)
	local ms = Harness.Internal.Runtime.Member(Harness.Server(sim), paths.Notice)
	expect({ calls, got, ms.Stats.Sent, ms.Stats._ByReason.UseVeto or 0 }).toEqual({ 1, { 1 }, 1, 1 })
end)

it("sends an Auto record to the remaining player after the first player leaves in its converter", function()
	local sim = track.Loopback(bundle, { Players = 2, Mode = "Integrity" })
	local rt = Harness.Server(sim)
	local first = next(rt.Sessions)
	local other = if sim.Players[1] == first then sim.Players[2] else sim.Players[1]
	local got = {}
	sim.As(other).Small.On(function(v)
		table.insert(got, v)
	end)
	sim.Server.Small.FireAll(1)
	sim.Step(3)
	expect(Harness.Internal.Runtime.Member(rt, paths.Small).FastAll).never.toBeNil()
	action = function()
		sim.RemovePlayer(first)
	end
	sim.Server.Small.FireAll(2)
	sim.Step(3)
	expect(got).toEqual({ 1, 2 })
end)

it("completes a Set across two synchronous nested Patches of the same line", function()
	local sim = track.Loopback(bundle, { Mode = "Off" })
	local map = sim.Server.Map
	local orig = {}
	for i = 1, 16 do
		orig[i] = { name = "old", points = i }
	end
	map.Set(orig)
	sim.Step(3)
	local fresh = { name = "outer", points = 20 }
	local once = true
	local value = setmetatable({}, {
		__index = function(_, k)
			if once then
				once = false
				map.Patch({ [3] = orig[3] })
				map.Patch({ [1] = { name = "inner", points = 30 } })
			end
			return fresh[k]
		end,
	})
	local outer = table.clone(orig)
	outer[2] = value
	local ok, problem = pcall(map.Set, outer)
	sim.Step(3)
	local got = sim.As(sim.Players[1]).Map.Get()
	expect({ ok, if ok then "" else tostring(problem), got[1].name, got[2].name }).toEqual({ true, "", "old", "outer" })
end)

it("preserves the write offsets supplied to a custom unreliable broadcast codec", function()
	local sim = track.Loopback(bundle, { Mode = "Off" })
	table.clear(offsets)
	sim.Server.Tagged.FireAll(11)
	sim.Server.Tagged.FireAll(22)
	local s = Harness.Server(sim).Sched.VStream
	local bytes = {}
	for k = 1, s.Count do
		table.insert(bytes, buffer.readu8(s.Buf, s.Ends[k] - 1))
	end
	expect({ offsets, bytes }).toEqual({ { 1, 1 }, { 1, 1 } })
end)

it("gives a list's first player the shared extra-frame budget before backlog shedding", function()
	local sim = track.Loopback(bundle, {
		Players = 5,
		Mode = "Off",
		Config = {
			Server = {
				OutboundBurst = 1048576,
				OutboundBytesPerSecond = 1048576,
				BacklogSoft = 65536,
				BacklogHard = 102400,
			},
		},
	})
	sim.Step(4)
	local rt = Harness.Server(sim)
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local heard = { [p] = 0, [q] = 0 }
	for _, peer in { p, q } do
		sim.As(peer).Big.On(function()
			heard[peer] += 1
		end)
	end
	local b = buffer.create(49152)
	for _ = 1, 8 do
		sim.Server.Big.FireList({ q, p }, b)
	end
	sim.Step(10)
	expect({ heard[p], heard[q] }).toEqual({ 5, 8 })
end)

it("preserves the ordering of an existing Latest key when its member is hot-reloaded", function()
	local unit = t.Struct({ id = t.U8, x = t.U8 })
	local function define(prio)
		return Net.Define("Review191Latest", {
			A = Net.ToClient(unit, { Delivery = "Latest", LatestKey = "id", Priority = prio }),
			B = Net.ToClient(unit, { Delivery = "Latest", LatestKey = "id", Priority = "Normal" }),
		})
	end
	local sim = track.Loopback(define("Low"), { Mode = "Integrity", Manual = true })
	local first = sim.Players[1]
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, first)
	end, 600, "first client's handshake")
	sim.Step(2)
	local initial = { { id = 2, x = 1 }, { id = 1, x = 1 } }
	sim.Server.A.FireAllEach(initial)
	sim.Server.B.FireAllEach(initial)
	sim.Step(3)
	local nextRecord = Harness.Internal.BundleRecord(define("High"))
	local rt = Harness.Server(sim)
	Harness.Internal.Runtime.Register(rt, nextRecord)
	local peer = sim.AddPlayer({ LoadDelay = 0.1 })
	local client = Harness.Client(sim, peer)
	Harness.Internal.Runtime.Register(client, nextRecord)
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, peer)
	end, 600, "new client's handshake")
	sim.Step(2)
	local serverFaces = Harness.Internal.Faces.Build(rt, nextRecord, "Server")
	local clientFaces = Harness.Internal.Faces.Build(client, nextRecord, "Client")
	local order = {}
	clientFaces.A.On(function(v)
		if v.id == 1 then
			table.insert(order, "A")
		end
	end)
	clientFaces.B.On(function(v)
		if v.id == 1 then
			table.insert(order, "B")
		end
	end)
	local update = { { id = 2, x = 2 }, { id = 1, x = 2 } }
	serverFaces.A.FireAllEach(update)
	serverFaces.B.FireAllEach(update)
	sim.Step(3)
	expect(order).toEqual({ "B", "A" })
end)

it("leaves the same encoded prefix in the destination after refusing the Y half of a UDim2", function()
	local H = require(script.Parent.Parent.Codec.CodecHelper)
	local codec = H.Codec(t.UDim2)
	local state = H.Writer.NewStream(16)
	local _, at, status = codec.Encode(state, state.Buf, 0, UDim2.new(0.5, 5, 0 / 0, 0))
	expect({ at, status, buffer.readf32(state.Buf, 0), buffer.readi32(state.Buf, 4) }).toEqual({
		0,
		H.Status.EncodeFail,
		0.5,
		5,
	})
end)

it("accepts a reference as the first operation on an empty codec stream", function()
	local H = require(script.Parent.Parent.Codec.CodecHelper)
	local codec = H.Codec(t.Instance.Folder)
	local state = H.Writer.NewStream(0)
	local folder = Instance.new("Folder")
	local _, at, status = codec.Encode(state, state.Buf, 0, folder)
	expect({ at, state.RefN, state.Refs[1] == folder, status == nil }).toEqual({ 0, 1, true, true })
end)

it("flushes a scoped Latest record when reading its routing key ran another flush", function()
	local scoped = Net.Define("Review191Scoped", {
		E = Net.ToClient(t.Struct({ id = t.U8, x = t.U8 }), { Delivery = "Latest", LatestKey = "id" }),
	})
	local sim = track.Loopback(scoped, { Mode = "Off", Players = 3 })
	sim.Step(4)
	local peer = sim.Players[1]
	local frames = Harness.CaptureS2C(sim, peer, "U")
	local heard = {}
	sim.As(peer).E.On(function(v)
		table.insert(heard, v.x)
	end)
	local reads = 0
	local v = setmetatable({ x = 9 }, {
		__index = function(_, k)
			if k == "id" then
				reads += 1
				if reads == 2 then
					sim.ServerNet.Flush()
				end
				return 1
			end
			return nil
		end,
	})
	sim.Server.E.FireList({ peer }, v)
	sim.ServerNet.Flush()
	local firstFrames = #frames
	sim.Server.E.FireList({ peer }, { id = 1, x = 10 })
	sim.ServerNet.Flush()
	sim.Step(3)
	expect({ reads, firstFrames, heard }).toEqual({ 2, 1, { 9, 10 } })
end)
