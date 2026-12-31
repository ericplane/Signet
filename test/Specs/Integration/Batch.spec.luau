--!nonstrict
-- Same-member records share a BATCH header only when folding saves bytes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local Const = Harness.Const
local t = Net.T

local DEFINE = "IntegrationBatch"
local LOOSE = { PerSecond = 600, Burst = 1200 }
local Bundle = Net.Define(DEFINE, {
	Tap = Net.ToServer(t.U8, { RateLimit = LOOSE }),
	Note = Net.ToServer(t.U16, { RateLimit = LOOSE }),
	Grab = Net.ToServer(t.U8, { RateLimit = { PerSecond = 2, Burst = 2 } }),
	Bait = Net.ToServer(t.U8, { RateLimit = LOOSE }),
	Aim = Net.ToServer(t.Vector3(), { RateLimit = LOOSE }),
	Pick = Net.ToServer(t.U8, { RateLimit = LOOSE }),
	Lean = Net.ToServer(t.F32, { RateLimit = LOOSE }),
	Word = Net.ToServer(t.String(8), { RateLimit = LOOSE }),
	Spot = Net.ToServer(t.Instance.BasePart, { RateLimit = LOOSE }),
	Big = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload" }),
	Echo = Net.Call(t.U8, t.U8, { RateLimit = LOOSE, InFlight = 16 }),
	Down = Net.ToClient(t.U8),
	Wide = Net.ToClient(t.U8, { Broadcast = "Always" }),
})
local record = Internal.BundleRecord(Bundle)

-- A hot block cannot hold 100 client-to-server members, so this define
-- needs two-byte ids.
local manyDefs = {}
for i = 1, 100 do
	manyDefs[string.format("M%03d", i)] = Net.ToServer(t.U8, { RateLimit = LOOSE })
end
local Many = Net.Define("IntegrationBatchMany", manyDefs)

local arena = Instance.new("Folder")
arena.Name = "IntegrationBatchArena"
arena.Parent = workspace
local parts = {}
for i = 1, 6 do
	local part = Instance.new("Part")
	part.Name = "P" .. i
	part.Parent = arena
	parts[i] = part
end

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- A signed R frame has a seq8 before the payload and a tag after it. Server frames are
-- unsigned by default.
local function payload(sim, frame: buffer, s2c: boolean?): buffer
	local profile = Harness.Server(sim).Profile
	if profile.Mode == Const.Mode.Off or (s2c and profile.PlainS2C) then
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

-- Return the salted bytes the client writes for this member's wire id.
local function idBytes(sim, player, path: string, bundleRecord: any?): { number }
	local client = Harness.Client(sim, player)
	local member = (bundleRecord or record).ByPath[path]
	-- If the client never heard of this define, only the server has its id.
	local global = Runtime.Member(client, member).GlobalC2S or Runtime.Member(Harness.Server(sim), member).GlobalC2S
	local wire = Ids.Encode(client.Client.IdsC2S, global)
	if wire < 128 then
		return { wire }
	end
	return { wire % 128 + 128, wire // 128 }
end

describe("BATCH on the wire", function()
	for _, mode in Harness.Modes do
		it(
			`folds 20 client fires of one member into one record, in order: a RUN, a BATCH behind another (Mode {mode})`,
			function()
				local sim = track.Loopback(Bundle, { Mode = mode })
				local alice = sim.Players[1]
				local got = {}
				sim.Server.Tap.On(function(_, v)
					table.insert(got, v)
				end)
				local up = Harness.CaptureC2S(sim, alice, "R")
				for i = 1, 20 do
					sim.As(alice).Tap.Fire(i)
				end
				sim.Step(2)
				local expected = {}
				for i = 1, 20 do
					expected[i] = i
				end
				expect(got).toEqual(expected)
				local body = payload(sim, up[#up])
				local id = idBytes(sim, alice, "Tap")
				expect(#id).toBe(1)
				expect(hex(body, 0, 4)).toBe(string.format("00 13 %02x 01", id[1]))
				-- Each body takes one byte. Folding removes 19 ids and
				-- adds two header bytes.
				expect(buffer.len(body)).toBe(3 + 20)
				sim.As(alice).Note.Fire(9)
				for i = 1, 20 do
					sim.As(alice).Tap.Fire(i)
				end
				sim.Step(2)
				table.move(expected, 1, 20, 21, expected)
				expect(got).toEqual(expected)
				body = payload(sim, up[#up])
				local at = #idBytes(sim, alice, "Note") + 2
				expect(hex(body, at, 5)).toBe(string.format("00 0e %02x 14 01", id[1]))
				expect(buffer.len(body)).toBe(at + 4 + 20)
				expect(#sim.Violations(alice)).toBe(0)
			end
		)

		it(`folds 20 server fires to one player, and FireAll keeps the B grammar (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local got, wide = {}, {}
			sim.As(alice).Down.On(function(v)
				table.insert(got, v)
			end)
			sim.As(alice).Wide.On(function(v)
				table.insert(wide, v)
			end)
			local down = Harness.CaptureS2C(sim, alice, "R")
			local b = Harness.CaptureS2C(sim, alice, "B")
			for i = 1, 20 do
				sim.Server.Down.Fire(alice, i)
				sim.Server.Wide.FireAll(i)
			end
			sim.Step(2)
			expect(#got).toBe(20)
			expect(got[1]).toBe(1)
			expect(got[20]).toBe(20)
			expect(wide).toEqual(got)
			local body = payload(sim, down[#down], true)
			expect(hex(body, 0, 2)).toBe("00 0e")
			expect(buffer.readu8(body, 3)).toBe(20)
			local prefix = if mode == "Off" then 0 elseif Harness.Server(sim).Profile.PlainS2C then 2 else 3
			-- The B lane never folds these records, so the first byte is a member id.
			expect(buffer.readu8(b[#b], prefix) ~= 0).toBe(true)
		end)
	end

	it("folds 2-byte ids from the third record, and keeps runs apart around other records", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { Many } })
		local alice = sim.Players[1]
		local manyRecord = Internal.BundleRecord(Many)
		local order = {}
		sim.ServerOf(Many).M100.On(function(_, v)
			table.insert(order, "M" .. v)
		end)
		sim.Server.Tap.On(function(_, v)
			table.insert(order, "T" .. v)
		end)
		local up = Harness.CaptureC2S(sim, alice, "R")
		local wide = sim.AsOf(Many, alice).M100
		local tap = sim.As(alice).Tap
		wide.Fire(1)
		wide.Fire(2)
		wide.Fire(3)
		tap.Fire(1)
		for i = 2, 6 do
			tap.Fire(i)
		end
		wide.Fire(4)
		wide.Fire(5)
		sim.Step(2)
		expect(order).toEqual({ "M1", "M2", "M3", "T1", "T2", "T3", "T4", "T5", "T6", "M4", "M5" })
		local id = idBytes(sim, alice, "M100", manyRecord)
		expect(#id).toBe(2)
		local tapId = idBytes(sim, alice, "Tap")[1]
		local body = payload(sim, up[#up])
		local expected = string.format("00 0e %02x %02x 03 01 02 03 ", id[1], id[2])
			.. string.format("00 0e %02x 06 01 02 03 04 05 06 ", tapId)
			.. string.format("%02x %02x 04 %02x %02x 05", id[1], id[2], id[1], id[2])
		expect(hex(body, 0, buffer.len(body))).toBe(expected)
	end)

	it("carries Instance refs, a fragmented record between two runs, and call requests", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local order = {}
		sim.Server.Spot.On(function(_, part)
			table.insert(order, part.Name)
		end)
		sim.Server.Tap.On(function(_, v)
			table.insert(order, "T" .. v)
		end)
		sim.Server.Big.On(function(_, b)
			table.insert(order, "Big" .. buffer.len(b))
		end)
		sim.Server.Echo.Handle(function(_, v)
			return v + 1
		end)
		local up = Harness.CaptureC2S(sim, alice, "R")
		local client = sim.As(alice)
		for i = 1, 6 do
			client.Spot.Fire(parts[i])
		end
		for i = 1, 5 do
			client.Tap.Fire(i)
		end
		client.Big.Fire(Harness.Filled(30000, 2))
		for i = 6, 10 do
			client.Tap.Fire(i)
		end
		local answers = {}
		for i = 1, 6 do
			sim.Spawn(function()
				answers[i] = client.Echo.Invoke(i)
			end)
		end
		sim.Run(1)
		expect(order).toEqual({
			"P1",
			"P2",
			"P3",
			"P4",
			"P5",
			"P6",
			"T1",
			"T2",
			"T3",
			"T4",
			"T5",
			"Big30000",
			"T6",
			"T7",
			"T8",
			"T9",
			"T10",
		})
		expect(answers).toEqual({ 2, 3, 4, 5, 6, 7 })
		expect(#up).toBe(2)
		local spot, tap = idBytes(sim, alice, "Spot")[1], idBytes(sim, alice, "Tap")[1]
		local echo = idBytes(sim, alice, "Echo")[1]
		local first = payload(sim, up[1])
		expect(hex(first, 0, 4)).toBe(string.format("00 0e %02x 06", spot))
		local spotBodies = 6 * Const.Wire.BindTagBytes
		expect(hex(first, 4 + spotBodies, 12)).toBe(string.format("00 0e %02x 05 01 02 03 04 05 00 04 01", tap))
		local last = payload(sim, up[2])
		local tail = hex(last, buffer.len(last) - 25, 13)
		expect(tail).toBe(string.format("00 0e %02x 05 06 07 08 09 0a 00 0e %02x 06", tap, echo))
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

-- Encode the same records individually and as same-member runs.
local function inject(sim, player, records: { { any } }, folded: boolean, of: any?)
	local client = Harness.Client(sim, player)
	local bytes = {}
	local i = 1
	while i <= #records do
		local path = records[i][1]
		local j = i
		while folded and j < #records and records[j + 1][1] == path and j - i + 1 < 255 do
			j += 1
		end
		local id = idBytes(sim, player, path, of)
		if j > i then
			table.insert(bytes, 0)
			table.insert(bytes, Const.Ctrl.Batch)
			table.move(id, 1, #id, #bytes + 1, bytes)
			table.insert(bytes, j - i + 1)
		end
		for k = i, j do
			if j == i then
				table.move(id, 1, #id, #bytes + 1, bytes)
			end
			local member = (of or record).ByPath[path]
			local body, len = Forge.Encode(Net, member.Schema, false, "C2S", records[k][2])
			for c = 0, len - 1 do
				table.insert(bytes, buffer.readu8(body, c))
			end
		end
		i = j + 1
	end
	local b = buffer.create(#bytes)
	for k, v in bytes do
		buffer.writeu8(b, k - 1, v)
	end
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	sim.Inject(player, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, b, 0, #bytes))
	Harness.Frames(sim, 1)
end

-- Compare deliveries, member counters, violations and security counters for the same
-- frames in both forms.
local function outcome(mode: string, frames: { { { any } } }, folded: boolean)
	local sim = track.Loopback(Bundle, { Mode = mode, Seed = 41, Config = { Server = { Policy = "Report" } } })
	local alice = sim.Players[1]
	sim.ServerNet.Server.MarkDecoy(`{DEFINE}.Bait`)
	Harness.StepUntil(sim, function()
		return Harness.Ready(sim, alice)
	end, 600, "alice Ready")
	local delivered = {}
	for _, path in { "Tap", "Note", "Grab", "Aim", "Lean", "Word" } do
		sim.Server[path].On(function(_, v)
			table.insert(delivered, { path, if typeof(v) == "Vector3" then v.X else v })
		end)
	end
	sim.Server.Pick.Guard(function(_, v)
		return v % 2 == 0
	end)
	sim.Server.Pick.On(function(_, v)
		table.insert(delivered, { "Pick", v })
	end)
	for _, frame in frames do
		inject(sim, alice, frame, folded)
	end
	sim.Step(2)
	local stats = sim.Stats()
	local members = {}
	for name, entry in stats.Definitions do
		if string.find(name, DEFINE, 1, true) == 1 then
			members[name] = { Received = entry.Received, Dropped = entry.Dropped, BytesIn = entry.BytesIn }
		end
	end
	local violations = {}
	for _, v in sim.Violations(alice) do
		table.insert(violations, { v.Kind, v.Event, v.Severity })
	end
	local security = table.clone(stats.Security)
	-- The client seals these frames with its own keys. Only the record layout varies.
	security.MacFailures = nil
	local ps = Harness.PlayerState(sim, alice)
	return {
		Delivered = delivered,
		Budgets = { Events = Buckets(ps).Events.Tokens, Heap = Buckets(ps).Heap.Tokens },
		Members = members,
		Violations = violations,
		Strikes = sim.ServerNet.Server.StatsFor(alice).Strikes,
		Security = security,
	}
end

describe("Bytes of a BATCH element", function()
	it("is its lone record's id + body on every element, as its sender counted it, in both directions", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Defines = { Many } })
		local alice = sim.Players[1]
		local function meter(net, hook: string)
			local seen = {}
			net.Use({
				Name = "BatchBytes" .. hook,
				[hook] = function(ctx)
					table.insert(seen, ctx.Bytes)
					return true
				end,
			})
			return seen
		end
		local upIn, upOut = meter(sim.ServerNet, "Inbound"), meter(sim.ClientNet(alice), "Outbound")
		local downOut, downIn = meter(sim.ServerNet, "Outbound"), meter(sim.ClientNet(alice), "Inbound")
		local up = Harness.CaptureC2S(sim, alice, "R")
		for i = 1, 20 do
			sim.As(alice).Tap.Fire(i)
			sim.Server.Down.Fire(alice, i)
		end
		for i = 1, 4 do
			sim.AsOf(Many, alice).M100.Fire(i)
		end
		sim.Step(3)
		expect(hex(payload(sim, up[#up]), 0, 2)).toBe("00 0e")
		local expected = table.create(20, 2)
		table.move({ 3, 3, 3, 3 }, 1, 4, 21, expected)
		expect(upIn).toEqual(expected)
		expect(upOut).toEqual(expected)
		expect(downIn).toEqual(table.create(20, 2))
		expect(downOut).toEqual(downIn)
		local server = sim.Stats().Definitions
		local client = Runtime.Stats(Harness.Client(sim, alice)).Definitions
		expect(server[`{DEFINE}.Tap`].BytesIn).toBe(40)
		expect(server[`{DEFINE}.Tap`].BytesIn).toBe(client[`{DEFINE}.Tap`].BytesOut)
		expect(server["IntegrationBatchMany.M100"].BytesIn).toBe(client["IntegrationBatchMany.M100"].BytesOut)
		expect(client[`{DEFINE}.Down`].BytesIn).toBe(server[`{DEFINE}.Down`].BytesOut)
	end)
end)

describe("the server judges every BATCH element as its lone record", function()
	local function many(path: string, n: number, value: (i: number) -> any): { { any } }
		local out = {}
		for i = 1, n do
			table.insert(out, { path, value(i) })
		end
		return out
	end
	local function same(i: number): number
		return i % 256
	end

	for _, mode in Harness.Modes do
		it(`rate limits, decoys, guards, value failures and the event cap (Mode {mode})`, function()
			local nan = 0 / 0
			local frames = {
				-- A burst of two plus two tokens in one second admits four and drops
				-- eight for Rate.
				many("Grab", 12, same),
				many("Pick", 8, same),
				many("Aim", 6, function(i)
					return if i == 3 then Vector3.new(nan, 0, 0) else Vector3.new(i, 0, 0)
				end),
				-- Non-finite values at the start, middle and end leave six deliveries.
				many("Lean", 9, function(i)
					return if i == 1 or i == 5 or i == 9 then nan else i
				end),
				-- One string is invalid UTF-8. Its heap charge must match the charge
				-- for a separate record.
				many("Word", 7, function(i)
					return if i == 4 then "\255\255" else "w" .. i
				end),
				-- Exceeding 256 events raises TooManyEvents and stops the entire frame.
				many("Tap", 300, same),
				many("Note", 9, function(i)
					return i * 1000
				end),
				-- The first decoy triggers quarantine. All six count as strikes and
				-- none reaches a listener.
				many("Bait", 6, same),
			}
			local plain = outcome(mode, frames, false)
			local folded = outcome(mode, frames, true)
			expect(folded).toEqual(plain)
			local counts = {}
			for _, d in plain.Delivered do
				counts[d[1]] = (counts[d[1]] or 0) + 1
			end
			expect(counts).toEqual({ Grab = 4, Pick = 4, Aim = 5, Note = 9, Lean = 6, Word = 6 })
			expect(plain.Members[`{DEFINE}.Grab`].Dropped.Rate).toBe(8)
			expect(plain.Strikes.Decoy).toBe(6)
			expect(plain.Strikes.NonFinite).toBe(4)
			expect(plain.Strikes.String).toBe(1)
			expect(plain.Strikes.TooManyEvents).toBe(1)
			expect(plain.Security.Decoys).toBe(6)
			-- The shield checks each element. Together the Grab refusals give one
			-- RateBypass signal.
			expect(plain.Security.Signals).toEqual({ RateBypass = 1, SeqGap = 0, HandlerCpu = 0 })
		end)
	end

	-- A strike handler can change the define during parsing. The next element
	-- must see that change.
	local function struck(name: string, granted: boolean, heard: boolean, act: (...any) -> (), shape: { any }?)
		local schema, bad, tokens, firstCost = t.Vector3(), 2, 15, 1
		if shape ~= nil then
			schema, bad, tokens, firstCost = shape[1], shape[2], shape[3] or 15, shape[4] or 1
		end
		local function outcomeOf(folded: boolean)
			local full = name .. (if folded then "Folded" else "Plain")
			local function define(cost: number)
				local options = { Cost = cost, RateLimit = LOOSE }
				local audience = if granted then "Granted" else "Everyone"
				return Net.Define(full, { Aim = Net.ToServer(schema, options) }, { Audience = audience })
			end
			local bundle = define(firstCost)
			local bundleRecord = Internal.BundleRecord(bundle)
			local config = { Server = { Policy = "Report" } }
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 41, Defines = { bundle }, Config = config })
			local alice, server = sim.Players[1], sim.ServerNet.Server
			if granted then
				server.Grant(alice, full)
			end
			Harness.StepUntil(sim, function()
				return Harness.Client(sim, alice).DefinesByName[full].Acked
			end, 120, "alice acks the define")
			sim.Step(3)
			local got = {}
			if heard then
				Internal.Faces.Build(Harness.Server(sim), bundleRecord, "Server").Aim.On(function(_, v)
					table.insert(got, if typeof(v) == "Vector3" then v.X else v)
				end)
			end
			server.OnViolation(function(player)
				act(sim, player, full, define)
			end)
			local ps = Harness.PlayerState(sim, alice)
			-- Freeze refills so the final balances show every charge,
			-- including refused records.
			Buckets(ps).Events.Tokens, Buckets(ps).Events.Last = tokens, Harness.Server(sim).Clock.Now() + 100
			ps.Uncharged, ps.UnchargedAt = 0, math.huge
			local records = many("Aim", 6, function(i)
				local x = if i == bad then 0 / 0 else i
				return if schema == t.F32 then x else Vector3.new(x, 0, 0)
			end)
			inject(sim, alice, records, folded, bundleRecord)
			-- Join duration affects which frame carries the client's reply to a reload.
			sim.Step(8)
			return { Delivered = got, Tokens = Buckets(ps).Events.Tokens, Strikes = server.StatsFor(alice).Strikes }
		end
		local plain = outcomeOf(false)
		expect(outcomeOf(true)).toEqual(plain)
		return plain
	end

	it("a define a strike's handler revokes, reloads or baits mid-run is judged so from the next element", function()
		local revoked = struck("IntegrationBatchRevoked", true, true, function(sim, player, full)
			sim.ServerNet.Server.Revoke(player, full)
		end)
		-- The first record waits for the frame to finish, so revocation withdraws it
		-- too. Later records drop silently.
		expect(revoked.Delivered).toEqual({})
		local reloaded = struck("IntegrationBatchReloaded", false, true, function(sim, _, _, define)
			Runtime.Register(Harness.Server(sim), Internal.BundleRecord(define(10)))
		end)
		-- Refused records still count against the balance.
		expect({ reloaded.Delivered, reloaded.Tokens }).toEqual({ { 1, 3 }, -27 })
		local baited = struck("IntegrationBatchBaited", false, false, function(sim, _, full)
			sim.ServerNet.Server.MarkDecoy(full .. ".Aim")
		end)
		expect(baited.Strikes.Decoy).toBe(4)
	end)

	-- A run stops at the first element that needs individual handling.
	local function revoke(sim, player, full)
		sim.ServerNet.Server.Revoke(player, full)
	end
	local function reload(sim, _, _, define)
		Runtime.Register(Harness.Server(sim), Internal.BundleRecord(define(10)))
	end
	local function bait(sim, _, full)
		sim.ServerNet.Server.MarkDecoy(full .. ".Aim")
	end

	it("judges a run of a built-in leaf as its Vector3 twin, the record that strikes second", function()
		local revoked = struck("IntegrationBatchLeafRevoked", true, true, revoke, { t.F32, 2 })
		expect(revoked.Delivered).toEqual({})
		local reloaded = struck("IntegrationBatchLeafReloaded", false, true, reload, { t.F32, 2 })
		-- Refused records still count against the balance.
		expect({ reloaded.Delivered, reloaded.Tokens }).toEqual({ { 1, 3 }, -27 })
		local baited = struck("IntegrationBatchLeafBaited", false, false, bait, { t.F32, 2 })
		expect(baited.Strikes.Decoy).toBe(4)
	end)

	for _, bad in { 1, 4, 6 } do
		it(`judges it so wherever the record that strikes sits (the {bad}. of six)`, function()
			local revoked = struck(`IntegrationBatchLeafRevoked{bad}`, true, true, revoke, { t.F32, bad })
			expect(revoked.Delivered).toEqual({})
			local before = {}
			for i = 1, bad - 1 do
				before[i] = i
			end
			local reloaded = struck(`IntegrationBatchLeafReloaded{bad}`, false, true, reload, { t.F32, bad })
			-- Each record costs one token through the strike and ten thereafter. Once
			-- tokens run out, the rest count as debt.
			local left = 15 - bad
			local after = table.clone(before)
			for i = bad + 1, 6 do
				if left >= 10 then
					table.insert(after, i)
				end
				left -= 10
			end
			if left > 0 then
				-- The new connection after a reload also pays for
				-- CONFIRM and DEFINE_ACK.
				left -= 2
			end
			expect({ reloaded.Delivered, reloaded.Tokens }).toEqual({ after, left })
			local baited = struck(`IntegrationBatchLeafBaited{bad}`, false, false, bait, { t.F32, bad })
			expect(baited.Strikes.Decoy or 0).toBe(6 - bad)
		end)
	end

	it("stops such a run at the global bucket's last token, whatever a record costs", function()
		local function quiet() end
		local four = struck("IntegrationBatchLeafFour", false, true, quiet, { t.F32, 0, 4 })
		-- The balance includes the cost of each refusal.
		expect({ four.Delivered, four.Tokens }).toEqual({ { 1, 2, 3, 4 }, -2 })
		local costly = struck("IntegrationBatchLeafCostly", false, true, quiet, { t.F32, 0, 10, 3 })
		expect({ costly.Delivered, costly.Tokens }).toEqual({ { 1, 2, 3 }, -8 })
		local all = struck("IntegrationBatchLeafAll", false, true, quiet, { t.F32, 0, 6 })
		expect({ all.Delivered, all.Tokens }).toEqual({ { 1, 2, 3, 4, 5, 6 }, 0 })
		-- The bucket keeps fractional tokens, so the balance must stay unrounded.
		local part = struck("IntegrationBatchLeafPart", false, true, quiet, { t.F32, 0, 4.75 })
		expect({ part.Delivered, part.Tokens }).toEqual({ { 1, 2, 3, 4 }, -1.25 })
		local dear = struck("IntegrationBatchLeafParts", false, true, quiet, { t.F32, 0, 8.5, 2.5 })
		expect({ dear.Delivered, dear.Tokens }).toEqual({ { 1, 2, 3 }, -6.5 })
	end)

	-- A codec without a built-in mode can run game code. Only modes the compiler
	-- assigns to built-in leaves can use the combined loop.
	it("decodes and stages a run in one loop only for a codec of built-in leaves", function()
		local Dispatch = require(Signet.Sched.Dispatch)
		local real = Dispatch.StageRun
		local runs = 0
		Dispatch.StageRun = function(...)
			runs += 1
			return real(...)
		end
		local codec = record.ByPath.Tap.Payload.C2S
		local compiled = rawget(codec, "_EncodeMode")
		local function folded(mode: any): { any }
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 41 })
			local alice = sim.Players[1]
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "alice Ready")
			local got = {}
			sim.Server.Tap.On(function(_, v)
				table.insert(got, v)
			end)
			rawset(codec, "_EncodeMode", mode)
			runs = 0
			inject(sim, alice, many("Tap", 6, same), true)
			sim.Step(2)
			return { runs, got }
		end
		local ok, err = pcall(function()
			expect(compiled).toBe("Numeric")
			for _, mode in { "Numeric", "Plain", "Struct" } do
				expect({ mode, folded(mode) }).toEqual({ mode, { 1, { 1, 2, 3, 4, 5, 6 } } })
			end
			expect(folded(nil)).toEqual({ 0, { 1, 2, 3, 4, 5, 6 } })
		end)
		rawset(codec, "_EncodeMode", compiled)
		Dispatch.StageRun = real
		if not ok then
			error(err, 0)
		end
	end)

	-- Compare ungranted, revoked and pending grants with the same six records.
	local function barred(name: string, prepare: (sim: any, player: any, full: string, of: any) -> ())
		local function outcomeOf(folded: boolean)
			local full = name .. (if folded then "Folded" else "Plain")
			local defs = { Aim = Net.ToServer(t.F32, { RateLimit = LOOSE }) }
			local bundle = Net.Define(full, defs, { Audience = "Granted" })
			local bundleRecord = Internal.BundleRecord(bundle)
			local config = { Server = { Policy = "Report" } }
			local sim = track.Loopback(Bundle, { Mode = "Integrity", Seed = 41, Defines = { bundle }, Config = config })
			local alice, server = sim.Players[1], sim.ServerNet.Server
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice)
			end, 600, "alice Ready")
			local got = {}
			Internal.Faces.Build(Harness.Server(sim), bundleRecord, "Server").Aim.On(function(_, v)
				table.insert(got, v)
			end)
			prepare(sim, alice, full, bundleRecord)
			local session = Harness.Server(sim).Sessions[alice]
			local ds = Runtime.Member(Harness.Server(sim), bundleRecord.ByPath.Aim).Define
			local slot = session.SlotOf[ds]
			local state = { slot ~= nil, slot ~= nil and session.Acks[slot] == 0, session.RevokedAt[ds] ~= nil }
			inject(sim, alice, many("Aim", 6, same), folded, bundleRecord)
			sim.Step(2)
			return { Delivered = got, State = state, Strikes = server.StatsFor(alice).Strikes }
		end
		local plain = outcomeOf(false)
		expect(outcomeOf(true)).toEqual(plain)
		expect(plain.Delivered).toEqual({})
		return plain
	end
	local function acked(sim, player, full)
		sim.ServerNet.Server.Grant(player, full)
		Harness.StepUntil(sim, function()
			return Harness.Client(sim, player).DefinesByName[full].Acked
		end, 120, "alice acks the define")
		sim.Step(3)
	end

	it("takes no run of a define that is not granted, not yet acknowledged or revoked", function()
		-- State records whether a slot exists, whether the client acknowledged it and
		-- whether the server revoked it when the frame arrives.
		local never = barred("IntegrationBatchNever", function() end)
		expect({ never.State, never.Strikes.UnknownId }).toEqual({ { false, false, false }, 1 })
		-- Install the pending grant by hand to test the interval before its
		-- acknowledgement.
		local pending = barred("IntegrationBatchPending", function(sim, player, full, of)
			acked(sim, player, full)
			local session = Harness.Server(sim).Sessions[player]
			session.Acks[session.SlotOf[Runtime.Member(Harness.Server(sim), of.ByPath.Aim).Define]] = nil
		end)
		expect({ pending.State, pending.Strikes.UnknownId }).toEqual({ { true, false, false }, 1 })
		-- A recent revoke can catch records in flight. They must drop without a strike.
		local grace = barred("IntegrationBatchGrace", function(sim, player, full)
			acked(sim, player, full)
			sim.ServerNet.Server.Revoke(player, full)
		end)
		expect({ grace.State, next(grace.Strikes) }).toEqual({ { false, false, true } })
	end)
end)

describe("V-lane broadcast BATCH", function()
	local VB = Net.Define("IntegrationBatchV", {
		Crowd = Net.ToClient(
			t.Struct({ id = t.U16, seq = t.U16, x = t.F32 }),
			{ Delivery = "Latest", LatestKey = "id" }
		),
		Refs = Net.ToClient(
			t.Struct({ id = t.U8, part = t.Instance.BasePart }),
			{ Delivery = "Latest", LatestKey = "id" }
		),
		Ping = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	}, { Audience = "Everyone" })

	local function vPayload(sim, frame: buffer): buffer
		local profile = Harness.Server(sim).Profile
		local head = if profile.Mode == Const.Mode.Off then 2 else 3
		local tail = if profile.Mode == Const.Mode.Off or profile.PlainS2C then 0 else profile.TagBytes
		local len = buffer.len(frame) - head - tail
		local out = buffer.create(len)
		buffer.copy(out, 0, frame, head, len)
		return out
	end

	for _, mode in Harness.Modes do
		it(`folds Latest FireAll crowd and Instance-ref runs on V with matching byte counts (Mode {mode})`, function()
			local sim = track.Loopback(VB, { Mode = mode })
			local alice = sim.Players[1]
			local gotCrowd, gotRefs, gotPing = {}, {}, {}
			sim.As(alice).Crowd.On(function(v)
				table.insert(gotCrowd, v.id)
			end)
			sim.As(alice).Refs.On(function(v)
				table.insert(gotRefs, v.part.Name)
			end)
			sim.As(alice).Ping.On(function(v)
				table.insert(gotPing, v)
			end)
			local vFrames = Harness.CaptureS2C(sim, alice, "V")
			for i = 1, 20 do
				sim.Server.Crowd.FireAll({ id = i, seq = i, x = i * 0.5 })
			end
			for i = 1, 5 do
				sim.Server.Refs.FireAll({ id = i, part = parts[i] })
			end
			for i = 1, 9 do
				sim.Server.Ping.FireAll(i)
			end
			sim.Step(2)
			expect(#gotCrowd).toBe(20)
			expect(gotCrowd[1]).toBe(1)
			expect(gotCrowd[20]).toBe(20)
			expect(gotRefs).toEqual({ "P1", "P2", "P3", "P4", "P5" })
			expect(gotPing).toEqual({ 1, 2, 3, 4, 5, 6, 7, 8, 9 })
			expect(#vFrames).toBe(1)
			-- The broadcast BATCH starts with bRecord(0), then lenRefs, control byte
			-- 0x0e, member id and count 20.
			local pay = vPayload(sim, vFrames[1])
			expect(buffer.readu8(pay, 0)).toBe(0)
			-- Twenty 8-byte bodies plus one byte each for control, id and count give
			-- 163 bytes. Doubling for lenRefs gives 326, encoded as 0xc6 0x02.
			expect(hex(pay, 0, 4)).toBe("00 c6 02 0e")
			expect(buffer.readu8(pay, 5)).toBe(20)
			local serverStats = sim.Stats().Definitions
			local clientStats = Runtime.Stats(Harness.Client(sim, alice)).Definitions
			expect(clientStats["IntegrationBatchV.Crowd"].BytesIn).toBe(serverStats["IntegrationBatchV.Crowd"].BytesOut)
			expect(clientStats["IntegrationBatchV.Crowd"].Received).toBe(20)
			expect(clientStats["IntegrationBatchV.Refs"].Received).toBe(5)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end
end)
