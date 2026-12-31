--!nonstrict
-- A run of fixed-size client records leaves as a RUN. The writer groups bytes into
-- planes when that helps the engine's zstd compression.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Planes = require(Signet.Wire.Planes)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local Const = Harness.Const
local t = Net.T

local DEFINE = "IntegrationPlanes"
local LOOSE = { PerSecond = 600, Burst = 1200 }
local Bundle = Net.Define(DEFINE, {
	Tap = Net.ToServer(t.U8, { RateLimit = LOOSE }),
	Lean = Net.ToServer(t.F32, { RateLimit = LOOSE }),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Pair = Net.ToServerArgs(function(code: number, value: number) end, { RateLimit = LOOSE })(t.U8, t.F32),
	Aim = Net.ToServer(t.Vector3(), { RateLimit = LOOSE }),
	Spot = Net.ToServer(t.Struct({ x = t.F32, y = t.F32, z = t.F32 }), { RateLimit = LOOSE }),
	Body = Net.ToServer(t.Struct({ Pos = t.Vector3(), Hp = t.U8 }), { RateLimit = LOOSE }),
	Grab = Net.ToServer(t.U16, { RateLimit = { PerSecond = 2, Burst = 2 } }),
	Bait = Net.ToServer(t.U16, { RateLimit = LOOSE }),
	Word = Net.ToServer(t.String(8), { RateLimit = LOOSE }),
	Race = Net.ToServer(t.U16, { Delivery = "Unordered", RateLimit = LOOSE }),
	Part = Net.ToServer(t.Instance.BasePart, { RateLimit = LOOSE }),
	Poke = Net.ToServer(t.None, { RateLimit = LOOSE }),
	Any = Net.ToServer(t.Unknown(), { RateLimit = LOOSE, AllowUnknown = true }),
	Echo = Net.Call(t.U32, t.U32, { RateLimit = LOOSE, InFlight = 16 }),
	State = Net.Value(t.U8),
	Change = Net.Value(t.Struct({ a = t.U8, b = t.U8 }), { Delta = true, Default = { a = 0, b = 0 } }),
})
local record = Internal.BundleRecord(Bundle)
-- A hot block cannot hold 100 members, so these IDs take two bytes.
local manyDefs = {}
for i = 1, 100 do
	manyDefs[string.format("M%03d", i)] = Net.ToServer(t.U16, { RateLimit = LOOSE })
end
local Many = Net.Define(DEFINE .. "Many", manyDefs)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function payload(sim, frame: buffer): buffer
	local profile = Harness.Server(sim).Profile
	if profile.Mode == Const.Mode.Off then
		return frame
	end
	local out = buffer.create(buffer.len(frame) - 1 - profile.TagBytes)
	buffer.copy(out, 0, frame, 1, buffer.len(out))
	return out
end

local function hex(b: buffer, from: number, len: number): string
	local out = {}
	for i = from, from + len - 1 do
		table.insert(out, string.format("%02x", buffer.readu8(b, i)))
	end
	return table.concat(out, " ")
end

local function idBytes(sim, player, path: string): { number }
	local client = Harness.Client(sim, player)
	local global = Runtime.Member(client, record.ByPath[path]).GlobalC2S
	local wire = Ids.Encode(client.Client.IdsC2S, global)
	if wire < 128 then
		return { wire }
	end
	return { wire % 128 + 128, wire // 128 }
end

-- Each entry gives the path, values and kind in one R frame. Kind 14 is a BATCH and nil
-- means separate records. A RUN has kind 19 and must come last.
local function inject(sim, player, runs: { { any } }, cut: number?)
	local client = Harness.Client(sim, player)
	local bytes = {}
	for _, run in runs do
		local path, values, kind = run[1], run[2], run[3]
		local schema = run[4] or record.ByPath[path].Schema or record.ByPath[path].Args
		local id = idBytes(sim, player, path)
		local bodies = {}
		for k, v in values do
			local body, len
			if type(v) == "table" and v.n ~= nil then
				body, len = Forge.Encode(Net, schema, true, "C2S", table.unpack(v, 1, v.n))
			else
				body, len = Forge.Encode(Net, schema, false, "C2S", v)
			end
			bodies[k] = { body, len }
		end
		if kind ~= nil then
			table.insert(bytes, 0)
			table.insert(bytes, kind)
			table.move(id, 1, #id, #bytes + 1, bytes)
			if kind == Const.Ctrl.Batch then
				table.insert(bytes, #values)
			end
		end
		local size = bodies[1][2]
		if kind == Const.Ctrl.Run and size > 1 and #values >= 8 and #values * size >= 64 then
			for j = 0, size - 1 do
				for k = 1, #values do
					table.insert(bytes, buffer.readu8(bodies[k][1], j))
				end
			end
		else
			for _, body in bodies do
				if kind == nil then
					table.move(id, 1, #id, #bytes + 1, bytes)
				end
				for c = 0, body[2] - 1 do
					table.insert(bytes, buffer.readu8(body[1], c))
				end
			end
		end
	end
	local n = #bytes - (cut or 0)
	local b = buffer.create(n)
	for k = 1, n do
		buffer.writeu8(b, k - 1, bytes[k])
	end
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	sim.Inject(player, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, b, 0, n))
	Harness.Frames(sim, 1)
end

local function range(n: number, value: (i: number) -> any): { any }
	local out = {}
	for i = 1, n do
		out[i] = value(i)
	end
	return out
end

describe("Wire/Planes", function()
	it("puts byte j of body i at j * count + i, and back, and touches nothing beside them", function()
		for size = 1, 21 do
			for _, count in { 1, 2, 3, 4, 5, 7, 8, 13, 20, 255 } do
				local len = size * count
				local b = buffer.create(len + 9)
				for i = 0, len + 8 do
					buffer.writeu8(b, i, (i * 197 + 31) % 253)
				end
				local before = buffer.tostring(b)
				Planes.Split(b, 5, count, size)
				local want = {}
				for j = 0, size - 1 do
					for i = 0, count - 1 do
						table.insert(want, string.sub(before, 6 + i * size + j, 6 + i * size + j))
					end
				end
				want = string.sub(before, 1, 5) .. table.concat(want) .. string.sub(before, len + 6)
				expect({ size, count, buffer.tostring(b) == want }).toEqual({ size, count, true })
				Planes.Join(b, 5, count, size)
				expect({ size, count, buffer.tostring(b) == before }).toEqual({ size, count, true })
			end
		end
	end)
end)

describe("a RUN on the wire", function()
	for _, mode in Harness.Modes do
		it(`sends 30 client fires of a 5-byte member as byte planes, in order (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got = {}
			sim.Server.Pair.On(function(_, code, value)
				table.insert(got, { code, value })
			end)
			local up = Harness.CaptureC2S(sim, alice, "R")
			local sent = {}
			for i = 1, 30 do
				local value = (i * 37.25) % 997 - 500
				sent[i] = { 13, value }
				sim.As(alice).Pair.Fire(13, value)
			end
			sim.Step(2)
			expect(got).toEqual(sent)
			local body = payload(sim, up[#up])
			local id = idBytes(sim, alice, "Pair")
			expect(hex(body, 0, 3)).toBe(string.format("00 13 %02x", id[1]))
			expect(buffer.len(body)).toBe(3 + 30 * 5)
			-- The first plane holds 30 codes. The F32 planes follow in order from the
			-- least significant byte.
			expect(hex(body, 3, 30)).toBe(string.rep("0d ", 29) .. "0d")
			local first = buffer.create(4)
			buffer.writef32(first, 0, sent[1][2])
			for j = 0, 3 do
				expect(buffer.readu8(body, 3 + 30 * (j + 1))).toBe(buffer.readu8(first, j))
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(`reads runs that waited in the backlog, one with a Vector3 field too (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Players = 1, Mode = mode, Seed = 15 })
			local alice = sim.Players[1]
			local values = {
				Body = function(i)
					return { Pos = Vector3.new(2 * i, i + 0.25, -i), Hp = i }
				end,
				Pair = function(i)
					return i, i + 0.125
				end,
			}
			local rt, ps = Harness.Server(sim), Harness.PlayerState(sim, alice)
			for name, value in values do
				local heard, tapped = {}, {}
				sim.Server[name].On(function(_, ...)
					table.insert(heard, { ... })
				end)
				sim.Step(60)
				local up = Harness.CaptureC2S(sim, alice, "R")
				local tap = rt.Debug.Tap
				rt.Debug.Tap = function(direction, _, ms, _, _, ...)
					if direction == "In" and ms.Record.Path == name then
						table.insert(tapped, { ... })
					end
				end
				Buckets(ps).CpuUntil = rt.Clock.Now() + 0.25
				local want = {}
				for i = 1, 16 do
					sim.As(alice)[name].Fire(value(i))
					want[i] = { value(i) }
				end
				Harness.Frames(sim, 6)
				expect({ #heard, ps.Inbound.Count > 0 }).toEqual({ 0, true })
				local frame = payload(sim, up[1])
				expect({ buffer.readu8(frame, 0), buffer.readu8(frame, 1) }).toEqual({ 0, 19 })
				Harness.Frames(sim, 30)
				rt.Debug.Tap = tap
				expect(heard).toEqual(want)
				expect(tapped).toEqual(want)
			end
			expect(sim.Violations(alice)).toEqual({})
		end)

		it(`sends a frame's 256 events as one (Mode {mode})`, function()
			local wide = { EventsPerSecond = 3000, EventsBurst = 4000 }
			for _, n in { 255, 256 } do
				local sim = track.Loopback(Bundle, { Mode = mode, Config = { Server = { Limits = wide } } })
				local alice = sim.Players[1]
				local got, sent = {}, {}
				sim.Server.Pair.On(function(_, code, value)
					table.insert(got, { code, value })
				end)
				local up = Harness.CaptureC2S(sim, alice, "R")
				for i = 1, n do
					sent[i] = { i % 7, i / 4 }
					sim.As(alice).Pair.Fire(i % 7, i / 4)
				end
				sim.Step(3)
				expect(got).toEqual(sent)
				local body, id = payload(sim, up[#up]), #idBytes(sim, alice, "Pair")
				expect(buffer.readu8(body, 1)).toBe(Const.Ctrl.Run)
				expect(buffer.len(body)).toBe(2 + id + n * 5)
				expect(#sim.Violations(alice)).toBe(0)
			end
		end)

		it(`leaves the bodies as they are below 8 of them, 2 B each or PlanesMin together (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local up = Harness.CaptureC2S(sim, alice, "R")
			local C = sim.As(alice)
			-- Each case gives the member, a function for the ith body's bytes, the
			-- count and whether to expect planes.
			local function u8(i)
				return string.char(i)
			end
			local function u16(i)
				return string.pack("<I2", 300 * i)
			end
			local function vec(i)
				return string.pack("<fff", i, -i, 0.5)
			end
			for _, case in
				{
					{ "Tap", u8, 100, false },
					{ "Bait", u16, 31, false },
					{ "Bait", u16, 32, true },
					{ "Spot", vec, 7, false },
					{ "Spot", vec, 8, true },
				}
			do
				local name, body, n, planes = case[1], case[2], case[3], case[4]
				local got, conn = {}, nil
				conn = sim.Server[name].On(function(_, v)
					table.insert(got, if type(v) == "table" then v.x else v)
				end)
				local want, sent = {}, {}
				for i = 1, n do
					want[i] = body(i)
					sent[i] = if name == "Bait" then 300 * i else i
					C[name].Fire(if name == "Spot" then { x = i, y = -i, z = 0.5 } else sent[i])
				end
				sim.Step(2)
				conn:Disconnect()
				expect(got).toEqual(sent)
				local id = idBytes(sim, alice, name)
				local out = table.concat(want)
				if planes then
					local size, columns = #want[1], {}
					for j = 1, size do
						for i = 1, n do
							table.insert(columns, string.sub(want[i], j, j))
						end
					end
					out = table.concat(columns)
				end
				local frame = buffer.tostring(payload(sim, up[#up]))
				-- An ask can precede the RUN, so compare only the end of the frame.
				frame = string.sub(frame, #frame - #out - #id - 1)
				expect({ name, n, frame == "\0\19" .. string.char(table.unpack(id)) .. out }).toEqual({ name, n, true })
			end
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end

	it("writes ids instead where a RUN would be no shorter, for ids of one and of two bytes", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { Many } })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local many = Internal.BundleRecord(Many)
		local wide
		for i = 1, 100 do
			local name = string.format("M%03d", i)
			if Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, many.ByPath[name]).GlobalC2S) >= 128 then
				wide = name
				break
			end
		end
		expect(wide).never.toBeNil()
		local up = Harness.CaptureC2S(sim, alice, "R")
		local C, W = sim.As(alice), sim.AsOf(Many, alice)
		local got = {}
		sim.Server.Bait.On(function(_, v)
			table.insert(got, v)
		end)
		sim.ServerOf(Many)[wide].On(function(_, v)
			table.insert(got, v)
		end)
		for _, case in
			{
				{ C.Bait, 1, 3, 3 * 3 },
				{ C.Bait, 1, 4, 3 + 4 * 2 },
				{ W[wide], 2, 2, 2 * 4 },
				{ W[wide], 2, 3, 4 + 3 * 2 },
			}
		do
			table.clear(got)
			for i = 1, case[3] do
				case[1].Fire(i)
			end
			sim.Step(2)
			expect(got).toEqual(table.move({ 1, 2, 3, 4 }, 1, case[3], 1, {}))
			local body = payload(sim, up[#up])
			expect({ case[2], case[3], buffer.len(body) }).toEqual({ case[2], case[3], case[4] })
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("the server reads a RUN as its BATCH", function()
	local function outcome(mode: string, frames: { { { any } } }, asRun: boolean)
		local sim = track.Loopback(Bundle, { Mode = mode, Seed = 41, Config = { Server = { Policy = "Report" } } })
		local alice = sim.Players[1]
		sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Bait`)
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice)
		end, 600, "alice Ready")
		local delivered = {}
		for _, path in { "Tap", "Lean", "Aim", "Grab" } do
			sim.Server[path].On(function(_, v)
				table.insert(delivered, { path, if typeof(v) == "Vector3" then v.X else v })
			end)
		end
		sim.Server.Pair.On(function(_, a, b)
			table.insert(delivered, { "Pair", a, b })
		end)
		for _, frame in frames do
			local runs = {}
			for k, run in frame do
				table.insert(
					runs,
					{ run[1], run[2], if asRun and k == #frame then Const.Ctrl.Run else Const.Ctrl.Batch }
				)
			end
			inject(sim, alice, runs)
		end
		sim.Step(2)
		local members = {}
		for name, entry in sim.Stats().Definitions do
			if string.find(name, DEFINE, 1, true) == 1 then
				members[name] = { Received = entry.Received, Dropped = entry.Dropped, BytesIn = entry.BytesIn }
			end
		end
		local violations = {}
		for _, v in sim.Violations(alice) do
			table.insert(violations, { v.Kind, v.Event, v.Severity })
		end
		return {
			Delivered = delivered,
			Members = members,
			Violations = violations,
			Strikes = sim.ServerNet.Server.StatsFor(alice).Strikes,
		}
	end

	for _, mode in Harness.Modes do
		it(`with the same deliveries, drops, strikes and bytes (Mode {mode})`, function()
			local nan = 0 / 0
			local frames = {
				{
					{ "Lean", range(20, function(i)
						return if i == 7 then nan else i * 1.5
					end) },
					{ "Grab", range(12, function(i)
						return i * 300
					end) },
				},
				{
					{
						"Aim",
						range(9, function(i)
							return Vector3.new(i, -i, if i == 4 then nan else 0.5)
						end),
					},
				},
				{ { "Tap", range(70, function(i)
					return i
				end) } },
				{
					{
						"Pair",
						range(16, function(i)
							-- Forge takes the argument list for a tuple member.
							return table.pack(2, i / 3)
						end),
					},
				},
				{ { "Bait", range(10, function(i)
					return i
				end) } },
				{ { "Bait", range(3, function(i)
					return i
				end) } },
			}
			local batch = outcome(mode, frames, false)
			expect(outcome(mode, frames, true)).toEqual(batch)
			local counts = {}
			for _, d in batch.Delivered do
				counts[d[1]] = (counts[d[1]] or 0) + 1
			end
			expect(counts).toEqual({ Lean = 19, Grab = 4, Aim = 8, Tap = 70, Pair = 16 })
		end)
	end

	it("refuses a member that is not of a fixed size, a call, a cut or a lone body, and events over the cap", function()
		for _, case in
			{
				{ "Word", { "abc", "de", "fghij", "k", "lm", "no", "pq", "rs" } },
				{ "Echo", range(16, function(i)
					return i
				end), nil, t.U32 },
				{ "Lean", range(20, function(i)
					return i
				end), 3 },
				{ "Lean", { 1 } },
				{ "Lean", { 1 }, 4 },
				-- Each of the 10 bodies is a single byte with value 1.
				{ "Race", table.create(10, 1), nil, t.U8 },
				{ "Part", table.create(10, 1), nil, t.U8 },
				{ "Poke", table.create(10, 1), nil, t.U8 },
				{ "Any", table.create(10, 1), nil, t.U8 },
				{ "Lean", range(257, function(i)
					return i
				end), nil, nil, "TooManyEvents" },
			}
		do
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { Policy = "Report" } } })
			local alice = sim.Players[1]
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "alice Ready")
			local got = 0
			for _, name in { "Lean", "Word", "Race", "Part", "Poke", "Any" } do
				sim.Server[name].On(function()
					got += 1
				end)
			end
			inject(sim, alice, { { case[1], case[2], Const.Ctrl.Run, case[4] } }, case[3])
			sim.Step(2)
			expect(got).toBe(0)
			local kinds = {}
			for _, v in sim.Violations(alice) do
				table.insert(kinds, v.Kind)
			end
			expect(kinds).toEqual({ case[5] or "Malformed" })
		end
	end)

	it(
		"carries Reliable events only: a value's or an Unordered one's bodies are malformed, whatever their size",
		function()
			local codes = Const.Status
			for name, want in
				{
					Tap = codes.Ok,
					Race = codes.Malformed,
					Echo = codes.Malformed,
					State = codes.Malformed,
					Change = codes.Malformed,
				}
			do
				for _, direction in { "C2S", "S2C" } do
					local codec = record.ByPath[name].Payload[direction]
					if codec ~= nil then
						local size = codec.Size.Fixed
						expect({ name, size ~= nil }).toEqual({ name, true })
						local b = buffer.create(2 * size)
						expect({ name, Planes.Restore(record.ByPath[name], direction, b, 0, 2 * size) }).toEqual({
							name,
							want,
							if want == codes.Ok then 2 else 0,
						})
					end
				end
			end
		end
	)
end)
