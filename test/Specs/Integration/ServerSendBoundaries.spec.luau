--!nonstrict
-- Frame boundaries affect short value comparisons, runs beside values, broadcast
-- lengths and how much a single frame costs.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local MockNet = require(RS.DevPackages.SignetTest.MockNet)
local Ids = require(RS.Packages.Signet.Wire.Ids)
local Harness = require(script.Parent.Harness)
local it, expect = Jest.it, Jest.expect
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
Jest.afterEach(track.Cleanup)

local Bundle = Net.Define("ServerSendBoundaries", {
	Blob = Net.Value(t.Buffer(16)),
	Score = Net.Value(t.U16, { Default = 0 }),
	Delta = Net.Value(t.Map(t.U8, t.U16, 8), { Delta = true }),
	Ping = Net.ToClient(t.U16, { Hot = true }),
	Spot = Net.ToClient(t.Instance.Folder),
	Bits = Net.ToClient(t.Array(t.Bool, 70000), { Broadcast = "Always" }),
	Bytes = Net.ToClient(t.Buffer(9000), { Broadcast = "Always" }),
	Num = Net.ToClient(t.F32, { Broadcast = "Always" }),
})

local workspaceFolder = Instance.new("Folder")
workspaceFolder.Name = "ServerSendBoundaries"
workspaceFolder.Parent = workspace

-- One-byte IDs cannot cover all these members.
local manyDefs = {}
for i = 1, 100 do
	manyDefs["V" .. i] = Net.Value(t.U16, { Default = 0 })
end
local Many = Net.Define("ServerSendBoundariesMany", manyDefs)

it("compares every byte of short records and suppresses repeats from distinct buffers", function()
	local sim = track.Loopback(Bundle, { Mode = "Off" })
	local record = Harness.Internal.BundleRecord(Bundle)
	local ms = Harness.Internal.Runtime.Member(Harness.Server(sim), record.ByPath.Blob)
	local sent = ms.Stats.Sent
	local blob = sim.Server.Blob
	for n = 1, 9 do
		blob.Set(buffer.create(n))
		sent += 1
		for i = 0, n - 1 do
			local bytes = buffer.create(n)
			buffer.fill(bytes, 0, 0xFF, i + 1)
			blob.Set(bytes)
			sent += 1
			expect(ms.Stats.Sent).toBe(sent)
			blob.Set(buffer.fromstring(buffer.tostring(bytes)))
			expect(ms.Stats.Sent).toBe(sent)
		end
	end
end)

it("writes a frame of values whose ids take two bytes", function()
	local sim = track.Loopback(Bundle, { Mode = "Off", Defines = { Many } })
	local p = sim.Players[1]
	local server, client = sim.ServerOf(Many), sim.AsOf(Many, p)
	local frames = Harness.CaptureS2C(sim, p, "R")
	local srt, record, wide = Harness.Server(sim), Harness.Internal.BundleRecord(Many), 0
	for i = 1, 100 do
		local ms = Harness.Internal.Runtime.Member(srt, record.ByPath["V" .. i])
		wide += if Ids.Encode(srt.Sessions[p].IdsS2C, ms.GlobalS2C) < 0x80 then 0 else 1
		server["V" .. i].SetFor(p, 1000 + i)
	end
	expect(wide > 5).toBe(true)
	srt.Sched.Pay.Hwm = 0
	sim.Step(2)
	expect(#frames).toBe(1)
	expect(srt.Sched.Pay.Hwm).toBe(buffer.len(frames[1])) -- high-water mark for Stream.Shrink
	expect(buffer.len(frames[1])).toBe(100 * 3 + wide)
	for i = 1, 100 do
		expect(client["V" .. i].Get()).toBe(1000 + i)
	end
end)

-- Bools are encoded without a protected call, bytes with one.
for _, name in { "Bytes", "Bits" } do
	it(`gives each broadcast the shortest length field, whatever the one before it took ({name})`, function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local srt = Harness.Server(sim)
		local stats = Harness.Internal.Runtime.Member(srt, Harness.Internal.BundleRecord(Bundle).ByPath[name]).Stats
		local got = {}
		sim.As(sim.Players[1])[name].On(function(v)
			table.insert(got, if name == "Bits" then #v else buffer.len(v))
		end)
		local fired, real = {}, srt.Transport.FireAllClients
		srt.Transport.FireAllClients = function(lane, frame, ...)
			table.insert(fired, buffer.len(frame))
			return real(lane, frame, ...)
		end
		local prefix = nil
		-- The body length takes one byte below 64, two below 8192 and three at 8192.
		for _, bodies in { { 10, 10, 10 }, { 100, 10, 100 }, { 63, 64, 63 }, { 64, 8191, 64 }, { 64, 8192, 63 } } do
			table.clear(got)
			table.clear(fired)
			local lens, size, plain, out = {}, 0, 0, stats.BytesOut
			for i, body in bodies do
				if name == "Bits" then
					lens[i] = 8 * (body - (if body < 17 then 1 elseif body < 2050 then 2 else 3))
					sim.Server.Bits.FireAll(table.create(lens[i], true))
				else
					lens[i] = body - (if body < 129 then 1 else 2)
					sim.Server.Bytes.FireAll(buffer.create(lens[i]))
				end
				size += 1 + (if body < 64 then 1 elseif body < 8192 then 2 else 3) + body
				plain += 1 + body -- counters exclude the length field
				expect({ bodies, i, stats.BytesOut - out }).toEqual({ bodies, i, plain })
			end
			sim.Step(2)
			expect(got).toEqual(lens)
			expect(#fired).toBe(1)
			prefix = prefix or fired[1] - size
			expect({ bodies, fired[1] - size }).toEqual({ bodies, prefix })
		end
	end)
end

it("writes a broadcast that begins in the last bytes of its buffer", function()
	local sim = track.Loopback(Bundle, { Mode = "Off" })
	local client, S = sim.As(sim.Players[1]), Harness.Server(sim).Sched
	local got = {}
	client.Bytes.On(function(b)
		table.insert(got, buffer.len(b))
	end)
	client.Bits.On(function(bits)
		table.insert(got, #bits)
	end)
	client.Num.On(function(n)
		table.insert(got, n)
	end)
	local starts = {}
	for left = 0, 6 do
		table.clear(got)
		local sent = {}
		local function bytes(n: number)
			sim.Server.Bytes.FireAll(buffer.create(n))
			-- The first record of a frame starts outside the stream.
			require(RS.Packages.Signet.Sched.Stream).ShutB(S)
			table.insert(sent, n)
		end
		bytes(300)
		while S.BStream.Cap - S.BStream.N > 8000 do
			bytes(4000)
		end
		-- Reserve 17 bytes for a one-byte ID, two bytes of length, two for the byte
		-- count and two 6-byte numbers. This leaves exactly `left` bytes after the
		-- second number.
		bytes(S.BStream.Cap - S.BStream.N - left - 17)
		sim.Server.Num.FireAll(0.5)
		sim.Server.Num.FireAll(1.5)
		table.insert(starts, S.BStream.Cap - S.BStream.N)
		sim.Server.Bits.FireAll({ true, false, true })
		sim.Server.Bits.FireAll({ true })
		table.move({ 0.5, 1.5, 3, 1 }, 1, 4, #sent + 1, sent)
		sim.Step(3)
		expect({ left, got }).toEqual({ left, sent })
	end
	expect(starts).toEqual({ 0, 1, 2, 3, 4, 5, 6 })
end)

it("takes what a lone frame costs over the player's budget from the reserve", function()
	local sim = track.Loopback(Bundle, { Mode = "Off" })
	local p = sim.Players[1]
	local srt = Harness.Server(sim)
	local session = srt.Sessions[p]
	local main, reserve = session.Bucket, session.Reserve
	-- Disable refill to measure what a single event takes from the main bucket and
	-- reserve at a given starting balance.
	local function spent(tokens: number, name: string): (number, number)
		main.Tokens, reserve.Tokens = tokens, 100
		main.Last, reserve.Last = srt.Clock.Now() + 5, srt.Clock.Now() + 5
		sim.Server[name].Fire(p, if name == "Spot" then workspaceFolder else 7)
		MockNet.Step(sim._MockNet)
		return tokens - main.Tokens, 100 - reserve.Tokens
	end
	local ping = spent(1000, "Ping")
	expect(ping > 3).toBe(true) -- 3 frame bytes plus call overhead
	-- A reference costs more than its encoded bytes.
	expect(spent(1000, "Spot") > ping).toBe(true)
	for _, name in { "Ping", "Spot" } do
		local cost = spent(1000, name)
		for short = 0, cost do
			expect({ name, short, spent(cost - short, name) }).toEqual({ name, short, cost - short, short })
		end
	end
end)

for _, mode in { "Off", "Unsigned", "Signed" } do
	local function world()
		local options = if mode == "Off" then { Mode = "Off" } else {}
		return track.Loopback(Bundle, if mode == "Signed" then Harness.SignedS2C(options) else options)
	end

	it(`installs values before a folded run of events in the same ${mode} frame`, function()
		local sim = world()
		local p = sim.Players[1]
		local client = sim.As(p)
		local seen, wanted = {}, {}
		client.Ping.On(function(n)
			table.insert(seen, { n, client.Score.Get(), client.Delta.Get()[1], buffer.tostring(client.Blob.Get()) })
		end)
		sim.Step(3)
		local frames = Harness.CaptureS2C(sim, p, "R")
		for round = 1, 3 do
			local name = string.rep("x", round)
			sim.Server.Score.SetFor(p, round)
			sim.Server.Delta.PatchFor(p, { [1] = round + 30 })
			sim.Server.Blob.Set(buffer.fromstring(name))
			for n = 1, 8 do
				sim.Server.Ping.Fire(p, n)
				table.insert(wanted, { n, round, round + 30, name })
			end
			sim.Step(3)
			expect(#frames).toBe(round)
			expect(seen).toEqual(wanted)
		end
	end)

	it(`preserves the next record across one- and two-byte broadcast lengths in ${mode}`, function()
		local sim = world()
		local seen, wanted = {}, {}
		sim.As(sim.Players[1]).Bits.On(function(bits)
			table.insert(seen, { #bits, bits[1], bits[#bits] })
		end)
		for _, n in { 8, 8, 488, 489, 489, 1000, 8, 8 } do
			local bits = table.create(n, true)
			bits[1] = false
			sim.Server.Bits.FireAll(bits)
			table.insert(wanted, { n, false, true })
		end
		sim.Step(3)
		expect(seen).toEqual(wanted)
	end)
end
