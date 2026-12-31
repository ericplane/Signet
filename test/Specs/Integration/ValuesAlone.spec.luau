--!nonstrict
-- When values fill a frame on their own, the direct and general paths must agree on
-- deliveries, pending work, charges and retained records.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local Values = require(ReplicatedStorage.Packages.Signet.Features.Values)
local Records = require(ReplicatedStorage.Packages.Signet.Wire.Records)
local t = Net.T

local Slot = t.Struct({ kind = t.U16, count = t.U8 })
local Row = t.Struct({ a = t.U32, b = t.U32, c = t.String(64) })
local fields = {
	N = Net.Value(t.U32),
	Text = Net.Value(t.String(40000)),
	Many1 = Net.Value(t.Array(t.Unknown(32), 1000)),
	Many2 = Net.Value(t.Array(t.Unknown(32), 1000)),
	Part = Net.Value(t.Optional(t.AnyInstance)),
	Any = Net.Value(t.Unknown(64)),
	Hud = Net.Value({ hp = t.U8, name = t.String(12) }, { Delta = true }),
	Inv = Net.Value(t.Map(t.U8, Slot, 64), { Delta = true }),
	Score = Net.Value(t.Map(t.U8, t.U16, 64), { Delta = true }),
	Hit = Net.ToClient(t.U16),
	Move = Net.ToClient(t.U16, { Delivery = "Latest" }),
	Spark = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Pack = Net.ToClient(t.Buffer(3000), { Priority = "Bulk" }),
}
for i = 1, 24 do
	fields[`V{i}`] = Net.Value(t.U8)
end
local Bundle = Net.Define("ValuesAlone", fields)
local Record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function member(sim, path: string)
	return Runtime.Member(Harness.Server(sim), Record.ByPath[path])
end

local function hex(frame: buffer): string
	return (string.gsub(buffer.tostring(frame), ".", function(c)
		return string.format("%02x", string.byte(c))
	end))
end

-- Force every value through the general writer for comparison.
local function assembled(run)
	local direct = Values.Direct
	Values.Direct = function()
		return false
	end
	local ok, err = pcall(run)
	Values.Direct = direct
	assert(ok, err)
end

-- Record what one random game sends, counts and charges.
local function game_(seed: number, mode: string, slow: boolean)
	local x = seed
	local function rnd(n: number): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x // 65536 % n + 1
	end
	local sim = track.Loopback(Bundle, {
		Mode = mode,
		Players = 3,
		Seed = seed,
		Config = if slow then { Server = { OutboundBytesPerSecond = 6000, OutboundBurst = 3000 } } else nil,
	})
	sim.Step(4)
	local rt, S = Harness.Server(sim), sim.Server
	-- Player order is unspecified, so keep a separate list for each player.
	local out, sent = {}, { {}, {}, {} }
	local fire = rt.Transport.FireClient
	rt.Transport.FireClient = function(lane, player, frame, ...)
		table.insert(sent[table.find(sim.Players, player)], `{lane} {select("#", ...)} {hex(frame)}`)
		return fire(lane, player, frame, ...)
	end
	local group = sim.ServerNet.Group("Reds")
	for _ = 1, 60 do
		for _ = 1, rnd(3) do
			local p = sim.Players[rnd(3)]
			local k = rnd(12)
			if k <= 3 then
				for _ = 1, rnd(16) do
					S[`V{rnd(24)}`].Set(rnd(4))
				end
			elseif k == 4 then
				S[`V{rnd(3)}`].SetFor(p, rnd(9))
			elseif k == 5 then
				S[`V{rnd(3)}`].ClearFor(p)
			elseif k == 6 then
				local r = rnd(8)
				S.Text.Set(string.rep("x", if r == 1 then 30000 elseif r == 2 then 3000 else rnd(300)))
			elseif k == 7 then
				S.Part.Set(if rnd(2) == 1 then workspace else nil)
				S.Any.Set(rnd(3))
			elseif k == 8 then
				S.Hud.Set({ hp = rnd(3), name = "n" .. rnd(3) })
			elseif k == 9 then
				S.Inv.Patch({ [rnd(20)] = { kind = rnd(500), count = 1 } }, { rnd(20) })
			elseif k == 10 then
				if group:Has(p) then
					group:Remove(p)
				else
					group:Add(p)
				end
				S[`V{rnd(3)}`].SetForGroup(group, rnd(9))
			elseif k == 11 and rnd(2) == 1 then
				-- The client has no call numbered 5, so this adds only a control
				-- record.
				Records.WriteRpcCancel(rt.Sessions[p].Ctrl, 5)
				S.N.SetFor(p, rnd(9))
			elseif k == 11 then
				S.Hit.Fire(p, rnd(99))
			elseif rnd(3) == 1 then
				S.Move.Fire(p, rnd(99))
			elseif rnd(2) == 1 then
				S.Spark.Fire(p, rnd(99))
			else
				S.Pack.Fire(p, buffer.create(rnd(3000)))
			end
		end
		sim.Run(1 / 60)
		for i, p in sim.Players do
			local bucket = rt.Sessions[p].Bucket
			table.insert(sent[i], `{bucket.Tokens} {rt.PlayerStates[p].BytesOut}`)
		end
	end
	sim.Run(6)
	for i, p in sim.Players do
		for path, ms in Record.ByPath do
			if Runtime.Member(rt, ms).Value ~= nil then
				expect({ path, sim.As(p)[path].Get() }).toEqual({ path, S[path].GetFor(p) })
			end
		end
		expect(#sim.Violations(p)).toBe(0)
		table.insert(out, `{i} {rt.PlayerStates[p].BytesOut}`)
	end
	local stats = sim.ServerNet.Stats()
	for lane, counts in stats.Lanes do
		out[`lane {lane}`] = { counts.FramesOut, counts.BytesOut }
	end
	for path, counts in stats.Definitions do
		out[path] = counts.BytesOut
	end
	out.Sent = sent
	return out
end

describe("values that are a player's whole frame", function()
	for _, mode in { "Integrity", "Off" } do
		for _, slow in { false, true } do
			it(
				`sends, counts and charges what the general way does ({mode}{if slow then ", a slow player" else ""})`,
				function()
					for seed = 1, 4 do
						local short = game_(seed, mode, slow)
						local general
						assembled(function()
							general = game_(seed, mode, slow)
						end)
						expect(short).toEqual(general)
					end
				end
			)
		end
	end
end)

describe("a value that cannot be the whole frame", function()
	it("two whose t.Unknown data one frame may not carry together leave in two", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		sim.Step(3)
		local many = {}
		for i = 1, 700 do
			-- Each 9-byte entry costs 224 of the frame's 262,144 generic allowance.
			many[i] = { {}, {} }
		end
		local frames = Harness.CaptureS2C(sim, sim.Players[1], "R")
		sim.Server.Many1.Set(many)
		sim.Server.Many2.Set(many)
		sim.Step(4)
		expect(#frames).toBe(2)
		local c = sim.As(sim.Players[1])
		expect({ #c.Many1.Get(), #c.Many2.Get() }).toEqual({ 700, 700 })
	end)

	it("one of a define the client does not have is not sent", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local rt = Harness.Server(sim)
		sim.Step(3)
		local record = Harness.Internal.BundleRecord(Net.Define("ValuesAloneLate", { Level = Net.Value(t.U8) }))
		Runtime.Register(rt, record)
		local player = sim.AddPlayer()
		sim.Step(4)
		local frames = Harness.CaptureS2C(sim, player, "R")
		local level = Harness.Internal.Faces.Build(rt, record, "Server").Level
		level.Set(7)
		sim.Step(2)
		expect({ #frames, rt.Values.PendingN }).toEqual({ 0, 0 })
		local client = Harness.Client(sim, player)
		Runtime.Register(client, record)
		sim.Step(4)
		expect(Harness.Internal.Faces.Build(client, record, "Client").Level.Get()).toBe(7)
	end)
end)

describe("after a frame of values alone", function()
	it("the next flush may follow at once", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		sim.Step(3)
		local frames = Harness.CaptureS2C(sim, sim.Players[1], "R")
		for i = 1, 3 do
			sim.Server.N.Set(i)
			sim.ServerNet.Flush()
			expect(#frames).toBe(i)
		end
	end)

	it("a value the client already holds sends nothing", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local alice, hud = sim.Players[1], sim.Server.Hud
		hud.Set({ hp = 1, name = "a" })
		sim.Step(3)
		local frames = Harness.CaptureS2C(sim, alice, "R")
		hud.SetFor(alice, { hp = 2, name = "b" })
		hud.ClearFor(alice)
		sim.Step(3)
		expect({ #frames, Harness.Server(sim).Values.PendingN }).toEqual({ 0, 0 })
		hud.Set({ hp = 3, name = "a" })
		sim.Step(3)
		expect({ #frames, sim.As(alice).Hud.Get().hp }).toEqual({ 1, 3 })
	end)
end)

describe("what waits for a player", function()
	it("is listed in the order of registration, and a list handed out never changes", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 4 })
		sim.Step(3)
		local rt, x = Harness.Server(sim), 7
		local function rnd(n: number): number
			x = (x * 1103515245 + 12345) % 2147483648
			return x // 65536 % n + 1
		end
		local kept = {}
		for round = 1, 80 do
			if round % 3 == 0 then
				sim.Server[`V{rnd(24)}`].Set(round % 200)
			end
			for _ = 1, rnd(if round % 10 == 0 then 60 else 6) do
				sim.Server[`V{rnd(if round % 2 == 0 then 4 else 24)}`].SetFor(sim.Players[rnd(4)], rnd(250))
			end
			for _, p in sim.Players do
				local n, list = Values.Collect(rt, p)
				local expected = {}
				for _, ms in rt.Values.Members do
					if (rt.Values.Pending[p] or {})[ms] then
						table.insert(expected, ms.FullName)
					end
				end
				local names = {}
				for i, ms in list do
					names[i] = ms.FullName
				end
				expect({ n, names }).toEqual({ #expected, expected })
				table.insert(kept, { list, table.clone(list) })
			end
			if round % 4 == 0 then
				sim.Run(1 / 60)
			end
		end
		for _, pair in kept do
			assert(#pair[1] == #pair[2], "a list grew or shrank")
			for i, ms in pair[2] do
				assert(pair[1][i] == ms, "a list was written again")
			end
		end
	end)

	it("a second Set in a frame reaches whoever came to see everyone's value since the first", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 4 })
		local S, ps = sim.Server, sim.Players
		local group = sim.ServerNet.Group("Reds")
		group:Add(ps[2])
		group:Add(ps[3])
		S.N.SetFor(ps[1], 50)
		S.N.SetForGroup(group, 60)
		sim.Step(3)
		local function seen()
			sim.Step(2)
			local out = {}
			for i, p in ps do
				out[i] = sim.As(p).N.Get()
			end
			return out
		end
		S.N.Set(1)
		S.N.ClearFor(ps[1])
		S.N.Set(2)
		expect(seen()).toEqual({ 2, 60, 60, 2 })
		S.N.Set(3)
		group:Remove(ps[2])
		S.N.Set(4)
		expect(seen()).toEqual({ 4, 4, 60, 4 })
		S.N.Set(5)
		group:Destroy()
		S.N.Set(6)
		expect(seen()).toEqual({ 6, 6, 6, 6 })
		local blues = sim.ServerNet.Group("Blues")
		blues:Add(ps[1])
		blues:Add(ps[2])
		S.N.SetForGroup(blues, 70)
		expect(seen()).toEqual({ 70, 70, 6, 6 })
		local at = 80
		blues:OnRemoved(function()
			at += 1
			-- The first removal callback runs while the other player still belongs to
			-- the group.
			S.N.Set(at)
		end)
		S.N.Set(80)
		blues:Destroy()
		expect(seen()).toEqual({ 82, 82, 82, 82 })
		S.N.Set(7)
		local late = sim.AddPlayer()
		S.N.Set(8)
		Harness.Ready(sim, late)
		expect(seen()).toEqual({ 8, 8, 8, 8, 8 })
	end)

	it("a Set reaches the players whose last one has left, while it still waits for another", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
		local rt, S = Harness.Server(sim), sim.Server
		local quick, slow = sim.Players[1], sim.Players[2]
		sim.Step(3)
		local session = rt.Sessions[slow]
		session.Bucket.Tokens, session.Reserve.Tokens = -200000, -200000
		S.Text.Set(string.rep("a", 3000))
		sim.Run(1 / 60)
		local ms = member(sim, "Text")
		local function waits(p)
			local set = rt.Values.Pending[p]
			return set ~= nil and set[ms] == true
		end
		expect({ waits(quick), waits(slow) }).toEqual({ false, true })
		S.Text.Set("b")
		expect({ waits(quick), waits(slow) }).toEqual({ true, true })
		session.Bucket.Tokens, session.Reserve.Tokens = 60000, 8000
		sim.Run(2)
		expect({ sim.As(quick).Text.Get(), sim.As(slow).Text.Get() }).toEqual({ "b", "b" })
	end)
end)

describe("the record the server keeps of a value", function()
	it("keeps its buffer while the value fits, and gives a large one back", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local S = sim.Server
		local vs = member(sim, "Text").Value
		S.Text.Set(string.rep("a", 1000))
		local first = vs.EveryoneEnc.Buf
		S.Text.Set(string.rep("b", 900))
		expect(vs.EveryoneEnc.Buf).toBe(first)
		S.Text.Set("c")
		expect(buffer.len(vs.EveryoneEnc.Buf) < 16).toBe(true)
		S.Text.Set(string.rep("d", 1100))
		local n = vs.EveryoneEnc.N
		expect(buffer.len(vs.EveryoneEnc.Buf) >= n and buffer.len(vs.EveryoneEnc.Buf) <= n + n // 4).toBe(true)
		sim.Step(2)
		expect(sim.As(sim.Players[1]).Text.Get()).toBe(string.rep("d", 1100))
	end)

	it("holds no Instance and no generic charge of a value that is gone", function()
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		local S, alice = sim.Server, sim.Players[1]
		S.Part.Set(workspace)
		S.Any.Set({ 1, 2, 3 })
		sim.Step(2)
		expect(sim.As(alice).Part.Get()).toBe(workspace)
		local part, any = member(sim, "Part").Value.EveryoneEnc, member(sim, "Any").Value.EveryoneEnc
		expect({ part.RefN, part.Refs[1], any.Gen > 0 }).toEqual({ 1, workspace, true })
		S.Part.Set(nil)
		S.Any.Set(nil)
		expect({ part.RefN == nil, part.Refs == nil, any.Gen or 0 }).toEqual({ true, true, 0 })
		local scratch = Harness.Server(sim).Values.Scratch
		expect(next(scratch.Refs)).toBeNil()
		sim.Step(2)
		expect({ sim.As(alice).Part.Get() == nil, sim.As(alice).Any.Get() == nil }).toEqual({ true, true })
	end)
end)

describe("a player whose budget is used up", function()
	-- Player p has no budget left. Queue p's string before the shared map to check that
	-- the other player still gets the map.
	local function other(short: boolean): any
		local bundle = Net.Define("ValuesStalled", {
			Name = Net.Value(t.String(4096)),
			Rows = Net.Value(t.Map(t.U8, Row, 64), { Delta = true }),
		})
		local sim = track.Loopback(bundle, { Players = 2, Mode = "Off" })
		local rt, S = Harness.Server(sim), sim.Server
		local p = next(rt.Sessions)
		local q = next(rt.Sessions, p)
		local before, after = {}, {}
		for i = 1, 32 do
			before[i] = { a = 999999, b = 888888, c = string.rep("abc", 15) }
			after[i] = { a = 0, b = 0, c = "" }
		end
		S.Rows.Set(before)
		S.Rows.SetFor(p, {})
		sim.Step(4)
		local frames = Harness.CaptureS2C(sim, q, "R")
		local keys
		sim.As(q).Rows.Observe(function(_, _, changed)
			keys = changed
		end)
		rt.Sessions[p].Bucket.Tokens, rt.Sessions[p].Reserve.Tokens = -2000000, -2000000
		S.Name.SetFor(p, string.rep("x", 700))
		S.Rows.ClearFor(p)
		S.Rows.Set(after)
		if short then
			sim.ServerNet.Flush()
		else
			assembled(sim.ServerNet.Flush)
		end
		sim.Run(0.1)
		expect(sim.As(q).Rows.Get()[12].a).toBe(0)
		return { #frames, buffer.len(frames[1]), #(keys or {}) }
	end

	it("changes nothing in what the next player gets", function()
		local general = other(false)
		expect(general[3]).toBe(32) -- delta tells q which rows changed
		expect(other(true)).toEqual(general)
	end)
end)

describe("a Flush from inside a frame's seal", function()
	it("waits: no value is lost or overtaken", function()
		local sim = track.Loopback(Bundle, Harness.SignedS2C({ Players = 1, Mode = "Integrity" }))
		sim.Step(4)
		local rt, S, client = Harness.Server(sim), sim.Server, sim.As(sim.Players[1])
		local seen = {}
		client.N.Observe(function(n)
			table.insert(seen, n)
		end)
		local crypto = rt.Crypto
		local hash = crypto.Blake3
		crypto.Blake3 = function(input)
			crypto.Blake3 = hash
			S.N.Set(2)
			sim.ServerNet.Flush()
			return hash(input)
		end
		S.N.Set(1)
		S.Text.Set(string.rep("x", 2048))
		sim.ServerNet.Flush()
		expect(crypto.Blake3).toBe(hash)
		sim.ServerNet.Flush()
		sim.Step(4)
		expect(seen).toEqual({ 0, 1, 2 })
		expect(#client.Text.Get()).toBe(2048)
	end)
end)
