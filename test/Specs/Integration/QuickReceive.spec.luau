--!nonstrict
-- Gate.OnR and OnU can read a plain frame and call its listeners in one function on a
-- live server. Replay each script with and without that path and compare deliveries,
-- logs and server counts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AIR = require(ReplicatedStorage.Packages.Signet.Sched.Stream).Air
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Records = require(Signet.Wire.Records)
local Dispatch = require(Signet.Sched.Dispatch)
local Armed = require(Signet.Sched.Armed)
local Bank = require(Signet.Gate.Bank)
local Hook = require(Signet.Debug.Hook)
local Server = require(Signet.Session.Server)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Const, Runtime = Harness.Const, Harness.Internal.Runtime
local CTRL = Const.Ctrl
local t = Net.T

local Bundle = Net.Define("QuickReceive", {
	A = Net.ToServer(t.U8),
	B = Net.ToServer(t.Struct({ n = t.U8, s = t.String(20) })),
	C = Net.ToServerArgs(function(_a: number, _b: number, _c: number) end)(t.U8, t.U8, t.U8),
	D = Net.ToServer(t.None),
	Four = Net.ToServerArgs(function(_a: number, _b: number, _c: number, _d: number) end)(t.U8, t.U8, t.U8, t.U8),
	Slow = Net.ToServer(t.U8, { RateLimit = { PerSecond = 2, Burst = 3 } }),
	Dear = Net.ToServer(t.U8, { Cost = 5 }),
	Ranged = Net.ToServer(t.Struct({ a = t.Int(0, 10), b = t.U16 })),
	Metered = Net.ToServer(t.U8, { HandlerCpu = { PerSecond = 0.01, Burst = 0.02 } }),
	Ask = Net.Call(t.U8, t.U8),
	Once = Net.Call(t.U8, t.U8, { Idempotent = true }),
	Big = Net.ToServer(t.Buffer(900)),
	Unmet = Net.ToServer(t.U8),
})
local Extra = Net.Define("QuickReceiveExtra", { E = Net.ToServer(t.U8) }, { Audience = "Granted" })
local reads = 0 -- calls to the game's custom Read
local wide: { [string]: any } = {
	Loose = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
	Rare = Net.ToServer(t.U8, { Delivery = "Unreliable", RateLimit = { PerSecond = 2, Burst = 3 } }),
	Aim = Net.ToServer(t.Struct({ id = t.U8, a = t.Int(0, 10) }), { Delivery = "Unreliable" }),
	Place = Net.ToServer(t.Struct({ id = t.U8, a = t.Int(0, 10) }), { Delivery = "Latest", LatestKey = "id" }),
	Newest = Net.ToServer(t.U8, { Delivery = "Latest" }),
	Flags = Net.ToServer(t.Map(t.Bool, t.U8, 2), { Delivery = "Latest" }),
	Twin = Net.ToServer(t.U8, { Delivery = "Unordered" }),
	Who = Net.ToServer(t.Struct({ who = t.Instance.Player, n = t.U8 })),
	WhoU = Net.ToServer(t.Instance.Player, { Delivery = "Unreliable" }),
	When = Net.ToServer(t.Timestamp),
	List = Net.ToServer(t.Array(t.Int(0, 10), 40)),
	Bait = Net.ToServer(t.U8),
	Unheard = Net.ToServer(t.String(20)),
	Own = Net.ToServer(
		t.Custom({
			Id = "QuickReceive",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, c, v)
				buffer.writeu8(b, c, v)
				return 1
			end,
			Read = function(b, c)
				reads += 1
				local v = buffer.readu8(b, c)
				if v == 199 then
					coroutine.yield()
				elseif v > 200 then
					error("not this one", 0)
				end
				return v, 1
			end,
		}),
		{ AllowCustom = true }
	),
	Costly = Net.Call(t.U8, t.U8, { HandlerCpu = { PerSecond = 0.01, Burst = 0.02 } }),
	Scarce = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 1, Burst = 2 } }),
	Choice = Net.Call(t.Int(0, 10), t.U8),
}
for k = 1, 130 do -- include two-byte IDs
	wide[`N{k}`] = Net.ToServer(t.U8)
end
for k = 1, 20 do
	wide[`Nil{k}`] = Net.ToServer(t.None)
end
local Wide = Net.Define("QuickReceiveWide", wide)
local record = Harness.Internal.BundleRecord(Bundle)
local wideRecord, extraRecord = Harness.Internal.BundleRecord(Wide), Harness.Internal.BundleRecord(Extra)

local track = Harness.Tracker()
local restore: { () -> () } = {}
afterEach(function()
	for _, fn in restore do
		fn()
	end
	table.clear(restore)
	track.Cleanup()
end)

local function var(v: number): string
	return if v < 128 then string.char(v) else string.char(v % 128 + 128, v // 128)
end

-- Encode one member's bodies as a BATCH or as a RUN with byte planes.
local function repeated(id: string, kind: number, bodies: { string }): string
	local out, size, count = table.concat(bodies), #bodies[1], #bodies
	if kind == CTRL.Run and size > 1 and count >= 8 and #out >= 64 then
		local cells = {}
		for j = 1, size do
			for k = 1, count do
				table.insert(cells, string.sub(bodies[k], j, j))
			end
		end
		out = table.concat(cells)
	end
	return string.char(0, kind) .. id .. (if kind == CTRL.Batch then string.char(count) else "") .. out
end

type World = { [string]: any }

-- The tag argument supplies the corresponding fields of Config.Profile.
local function world(quick: boolean, mode: string?, game: boolean?, tag: any): World
	local sim = track.Loopback(Bundle, {
		Players = 2,
		Seed = 11,
		Mode = mode or "Integrity",
		Defines = if game then { Extra, Wide } else { Extra },
		Config = {
			Profile = tag,
			Server = if game then { Policy = "Report", Limits = { EventsPerFrame = 24 } } else nil,
		},
	})
	local srt, player = Harness.Server(sim), sim.Players[1]
	local client = Harness.Client(sim, player)
	srt.Studio = false
	local w: World =
		{ Sim = sim, Rt = srt, Player = player, S = sim.Server, C = sim.As(player), Log = {}, Runs = 0, Parses = 0 }
	function w.Note(...)
		table.insert(w.Log, table.concat({ ... }, " "))
	end
	-- The simulator's wait cannot resume a live server's listener thread.
	function w.Wait()
		local co = coroutine.running()
		srt.Scheduler.Delay(0.2, function()
			assert(coroutine.resume(co))
		end)
		coroutine.yield()
	end
	-- Build each record from a path and a value or argument list, then seal the frame
	-- with the client's keys.
	function w.Id(path: string): string
		local member = record.ByPath[path] or wideRecord.ByPath[path] or extraRecord.ByPath[path]
		return var(Ids.Encode(client.Client.IdsC2S, Runtime.Member(client, member).GlobalC2S))
	end
	function w.Body(path: string, ...): string
		local member = record.ByPath[path] or wideRecord.ByPath[path]
		local body, len = Forge.Encode(Net, member.Schema or member.Args, member.Schema == nil, "C2S", ...)
		return buffer.readstring(body, 0, len)
	end
	function w.Raw(payload: string, spoil: boolean?, poly: boolean?, most: number?, at: boolean?)
		local b = buffer.fromstring(payload)
		local p = client.Profile
		local profile = { Mode = p.Mode, TagBytes = p.TagBytes, Blake3 = not poly and p.Blake3 }
		local frame = Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, b, 0, buffer.len(b))
		if spoil then
			client.Client.TxR.Seq -= 1
			local final = buffer.len(frame) - 1
			buffer.writeu8(frame, final, bit32.bxor(buffer.readu8(frame, final), 1))
		end
		if most ~= nil and most < buffer.len(frame) then -- keep only the prefix
			client.Client.TxR.Seq -= 1
			frame = buffer.fromstring(buffer.readstring(frame, 0, most))
		end
		sim.Inject(player, "R", frame)
		if not at then
			Harness.Frames(sim, 1)
		end
	end
	-- Seal a client datagram and leave delivery to the caller when at is true.
	function w.Gram(payload: string, spoil: boolean?, at: boolean?): buffer
		local p, b = client.Profile, buffer.fromstring(payload)
		local profile = { Mode = p.Mode, TagBytes = p.TagBytes, Blake3 = p.Blake3 }
		local frame = Frame.Seal(client.Crypto, client.Client.TxU, profile, true, 0, 0, b, 0, buffer.len(b))
		if spoil then
			local final = buffer.len(frame) - 1
			buffer.writeu8(frame, final, bit32.bxor(buffer.readu8(frame, final), 1))
		end
		if not at then
			sim.Inject(player, "U", frame)
		end
		return frame
	end
	function w.Send(...: { any })
		local out = {}
		for _, one in { ... } do
			table.insert(out, w.Id(one[1]) .. w.Body(table.unpack(one)))
		end
		w.Raw(table.concat(out))
	end
	for _, path in { "A", "Slow", "Dear", "Metered" } do
		w.S[path].On(function(p, v)
			w.Note(path, p.Name, v)
			if w.Act ~= nil then
				w.Act(path)
			end
		end)
	end
	w.S.B.On(function(_, v)
		w.Note("B", v.n, v.s)
	end)
	w.S.C.On(function(_, a, b, c)
		w.Note("C", a, b, c)
	end)
	w.S.Big.On(function(_, v)
		w.Note("Big", buffer.len(v))
	end)
	w.S.D.On(function(...)
		w.Note("D", select("#", ...))
	end)
	w.S.Four.On(function(_, a, b, c, d)
		w.Note("Four", a, b, c, d)
	end)
	w.S.Ranged.On(function(_, v)
		w.Note("Ranged", v.a, v.b)
	end)
	sim.Step(30)
	if not quick then
		-- Configuration can enable Quick again, so block later writes too.
		srt.Gate.Quick = nil
		setmetatable(srt.Gate, {
			__newindex = function(g, k, v)
				if k ~= "Quick" then
					rawset(g, k, v)
				end
			end,
		})
	end
	-- Discard any direct paths and Studio settings cached during setup.
	Armed.Bump(srt)
	local b, r = { n = 0, s = "" }, { a = 0, b = 0 }
	w.Send({ "A", 0 }, { "B", b }, { "C", 0, 0, 0 }, { "D" }, { "Slow", 0 }, { "Dear", 0 }, { "Four", 0, 0, 0, 0 })
	w.Send({ "Ranged", r }, { "Metered", 0 })
	sim.Step(60)
	table.clear(w.Log)
	local logs = Harness.Logs()
	local parse, run = Records.Parse, Dispatch.Run
	Records.Parse = function(rt, ...)
		w.Parses += if rt == srt then 1 else 0
		return parse(rt, ...)
	end
	Dispatch.Run = function(rt, owner, at, rest)
		w.Runs += if rt == srt and not rest then 1 else 0
		return run(rt, owner, at, rest)
	end
	table.insert(restore, function()
		logs.Stop()
		Records.Parse, Dispatch.Run = parse, run
	end)
	function w.End(): { string }
		sim.Step(20)
		table.remove(restore)()
		for _, l in logs.Records do
			w.Note(
				"log",
				l.Code,
				l.Level,
				(string.gsub(string.match(l.Message, "[^\n]*") :: string, "runtime error: ", ""))
			)
		end
		local list = {}
		local function flat(name, from)
			for k, v in from do
				if type(v) == "number" and v ~= 0 then
					table.insert(list, `{name}.{k}={v}`)
				end
			end
		end
		for _, ds in
			{ srt.DefinesByName.QuickReceive, srt.DefinesByName.QuickReceiveExtra, srt.DefinesByName.QuickReceiveWide }
		do
			for _, ms in ds.Members do
				flat(ms.FullName, ms.Stats)
			end
		end
		flat("Security", srt.Stats.Security)
		flat("Lane", srt.Stats.Lanes.R)
		flat("LaneU", srt.Stats.Lanes.U)
		local ps = srt.PlayerStates[player]
		if ps ~= nil then
			flat("Strikes", ps.Strikes)
			for _, name in { "RFrames", "RBytes", "UFrames", "UBytes", "Heap", "Events" } do
				local now = Buckets(ps)[name]()
				table.insert(
					list,
					string.format("%s=%.4f %.4f %.4f at %.4f", name, now.Tokens, now.Spilled, now.Credit, now.Last)
				)
			end
			table.insert(list, `slots {ps.SuspendedListeners} {ps.RpcInFlight}`)
			table.insert(list, `bytes {ps.BytesIn}`)
			local rx = srt.Sessions[player] and srt.Sessions[player].RxR
			table.insert(list, `phase {rx and rx.PhaseAt}`)
		end
		table.sort(list)
		return table.move(list, 1, #list, #w.Log + 1, w.Log)
	end
	return w
end

-- Compare both runs and return the world that allows direct reads.
local function both(script: (World) -> (), mode: string?, game: boolean?, tag: any): World
	local w, other
	w = world(true, mode, game, tag)
	script(w)
	local log = w.End()
	other = world(false, mode, game, tag)
	script(other)
	expect(other.Rt.Gate.Quick).toBeNil()
	local theirs = other.End()
	for i, line in log do
		-- One mismatch can cause thousands more, so report only the first.
		if line ~= theirs[i] then
			expect(table.concat(log, "\n", math.max(1, i - 1), i)).toBe(
				table.concat(theirs, "\n", math.max(1, i - 1), math.min(i, #theirs))
			)
		end
	end
	expect(#log).toBe(#theirs)
	w.General = other
	return w
end

local function heard(w: World, n: number): { string }
	return table.move(w.Log, 1, n, 1, {})
end

describe("a frame that everything admits", function()
	it("does not retry the reliable fast check after a good datagram alone", function()
		local w = world(true, "Integrity", true)
		local linked = require(Signet.Core.CryptoLink).Frame
		local check, rx = linked.Next, w.Rt.Sessions[w.Player].RxR
		local tries = 0
		linked.Next = function(k, r, ...)
			tries += if r == rx then 1 else 0
			return check(k, r, ...)
		end
		table.insert(restore, 1, function()
			linked.Next = check
		end)
		local body = w.Id("A") .. "\5"
		w.Raw(body, true)
		expect(tries).toBe(1)
		w.Gram(w.Id("Loose") .. "\1")
		w.Raw(body, true)
		w.End()
		expect(tries).toBe(1)
	end)

	it("does not lend an outer frame's refs to R after receiving a datagram", function()
		local done = both(function(w)
			local gate = require(Signet.Gate.Gate)
			w.Sim.ServerOf(Wide).Who.On(function(_, v)
				w.Note("heard", v.n)
			end)
			local body = w.Id("Who") .. w.Body("Who", { who = w.Player, n = 7 })
			gate.OnR(w.Rt, w.Player, buffer.fromstring(body), w.Player)
			gate.OnU(w.Rt, w.Player, w.Gram(w.Id("Loose") .. "\1", false, true))
			local called = false
			w.Rt.Signals.Violation:Connect(function()
				if not called then
					called = true
					w.Note("inside")
					gate.OnR(w.Rt, w.Player, buffer.fromstring(body))
				end
			end)
			gate.OnR(w.Rt, w.Player, buffer.fromstring(w.Id("A")), w.Player)
		end, "Off", true)
		expect(table.find(done.Log, "inside")).never.toBeNil()
	end)

	it("does not lend the rejected frame's refs to a datagram received from a violation listener", function()
		local done = both(function(w)
			local gate = require(Signet.Gate.Gate)
			w.Sim.ServerOf(Wide).WhoU.On(function(_, who)
				w.Note("received", who.Name)
			end)
			local body = w.Id("WhoU") .. w.Body("WhoU", w.Player)
			gate.OnU(w.Rt, w.Player, w.Gram(body, false, true), w.Player)
			local frame = w.Gram(body, false, true)
			local called = false
			w.Rt.Signals.Violation:Connect(function()
				if not called then
					called = true
					w.Note("inside")
					gate.OnU(w.Rt, w.Player, frame)
				end
			end)
			gate.OnR(w.Rt, w.Player, buffer.fromstring(w.Id("A")), w.Player)
		end, "Off", true)
		expect(table.find(done.Log, "inside")).never.toBeNil()
	end)

	it("refills the event bucket on an empty datagram after an idle step", function()
		both(function(w)
			w.Gram(w.Id("Loose") .. "\1")
			w.Sim.Step(3)
			w.Gram("")
			w.Sim.Step(1)
			local events = Buckets(w.Rt.PlayerStates[w.Player]).Events()
			w.Note("empty", events.Tokens, events.Last, events.Spilled)
		end, "Off", true)
	end)

	it("only decodes a refused datagram record once", function()
		both(function(w)
			local codec = wideRecord.ByPath.Aim.Payload.C2S
			local decode = codec.Decode
			local decodes = 0
			codec.Decode = function(...)
				decodes += 1
				return decode(...)
			end
			table.insert(restore, 1, function()
				codec.Decode = decode
			end)
			local id = w.Id("Aim")
			w.Gram(id .. "\1\1")
			w.Gram(id .. "\255\255")
			w.Gram(id .. "\1")
			w.Sim.Step(3)
			w.Note("decoded", decodes)
		end, "Off", true)
	end)

	it("checks a duplicate once and opens a damaged datagram only once", function()
		both(function(w)
			local linked = require(Signet.Core.CryptoLink).Frame
			local check, open = linked.Check, linked.Open
			local rx = w.Rt.Sessions[w.Player].RxU
			local checks, opens = 0, 0
			linked.Check = function(r, ...)
				checks += if r == rx then 1 else 0
				return check(r, ...)
			end
			linked.Open = function(k, r, ...)
				opens += if r == rx then 1 else 0
				return open(k, r, ...)
			end
			table.insert(restore, 1, function()
				linked.Check, linked.Open = check, open
			end)
			local body = w.Id("Loose") .. "\7"
			local first = w.Gram(body)
			w.Sim.Inject(w.Player, "U", first)
			w.Gram(body)
			w.Gram(body, true)
			w.Sim.Step(3)
			w.Note("checked", checks, "opened", opens)
		end, "Integrity", true)
	end)

	for _, mode in Harness.Modes do
		it(`goes from the remote to its listeners without the parser or a runner (Mode {mode})`, function()
			local done = both(function(w)
				w.Send({ "A", 1 }, { "B", { n = 2, s = "hello" } }, { "C", 3, 4, 5 }, { "D" })
				w.Send({ "Slow", 6 }, { "Dear", 7 }, { "Slow", 8 })
				w.Calls = { w.Runs, w.Parses }
				w.Raw("") -- empty client frame
				-- More than three arguments require the runner.
				w.Send({ "Four", 1, 2, 3, 4 })
			end, mode)
			local name = done.Player.Name
			expect(heard(done, 8)).toEqual({
				`A {name} 1`,
				"B 2 hello",
				"C 3 4 5",
				"D 1",
				`Slow {name} 6`,
				`Dear {name} 7`,
				`Slow {name} 8`,
				"Four 1 2 3 4",
			})
			expect(done.Calls).toEqual({ 0, 0 })
		end)
	end

	it("reads calls, and its handler answers, raises or waits as ever", function()
		local done = both(function(w)
			w.S.Ask.Handle(function(_, v)
				if v == 1 then
					error("no", 0)
				elseif v == 2 then
					w.Wait()
				end
				w.Note("handled", v)
				return v + 1
			end)
			for v = 0, 3 do
				w.Sim.Spawn(function()
					local res = w.C.Ask.Try(v)
					w.Note("answer", v, tostring(res.Ok), tostring(res.Value), tostring(res.Status))
				end)
				w.Sim.Step(3)
			end
			w.Sim.Step(30)
		end)
		expect(table.find(done.Log, "handled 2")).never.toBeNil()
		expect(done.Rt.PlayerStates[done.Player].SuspendedListeners).toBe(0)
	end)

	for _, mode in Harness.Modes do
		it(`goes that way as a datagram too, once one was accepted (Mode {mode})`, function()
			local done = both(function(w)
				local W = w.Sim.ServerOf(Wide)
				for _, name in { "Loose", "Newest" } do
					W[name].On(function(p, v)
						w.Note(name, p.Name, v)
					end)
				end
				for _, name in { "Aim", "Place" } do
					W[name].On(function(_, v)
						w.Note(name, v.id, v.a)
					end)
				end
				local function id(path, body)
					return w.Id(path) .. body
				end
				w.Gram(id("Loose", "\1") .. id("Aim", "\1\1") .. id("Place", "\1\1") .. id("Newest", "\1"))
				w.Parses, w.Runs = 0, 0
				w.Gram(id("Loose", "\2") .. id("Aim", "\4\3"))
				local late = w.Gram(id("Place", "\5\1") .. id("Newest", "\6") .. id("Loose", "\7"), false, true)
				w.Gram(id("Place", "\8\1") .. id("Place", "\9\2"))
				w.Sim.Inject(w.Player, "U", late) -- key 1 has a newer value
				w.Sim.Inject(w.Player, "U", late) -- replay
				w.Calls = { w.Parses, w.Runs }
			end, mode, true)
			local name = done.Player.Name
			expect(table.move(done.Log, 5, 10, 1, {})).toEqual({
				`Loose {name} 2`,
				"Aim 3 4",
				"Place 1 8",
				"Place 2 9",
				`Newest {name} 6`,
				`Loose {name} 7`,
			})
			expect(done.Calls).toEqual({ 0, 0 })
		end)
	end

	it("gives an event from before a first subscription to its listener under its own sender", function()
		for _, gram in { false, true } do
			local done = both(function(w)
				local W = w.Sim.ServerOf(Wide)
				W.Loose.On(function(_, v)
					w.Note("Loose", v)
					if w.Act then
						w.Act()
					end
				end)
				local unmet = Runtime.Member(w.Rt, record.ByPath.Unmet)
				local id = w.Id(if gram then "Loose" else "A")
				local send = if gram then w.Gram else w.Raw
				send(id .. "\1")
				Runtime.Emit(w.Rt, unmet, w.Sim.Players[2], 50)
				Runtime.Emit(w.Rt, unmet, w.Player, 51)
				function w.Act()
					w.Act = nil
					w.S.Unmet.On(function(p, v)
						w.Note("Unmet", p.Name, v)
					end)
				end
				send(id .. "\2" .. id .. "\3" .. id .. "\4" .. id .. "\5")
			end, nil, true)
			expect(table.find(done.Log, `Unmet {done.Sim.Players[2].Name} 50`)).never.toBeNil()
			expect(table.find(done.Log, `Unmet {done.Player.Name} 51`)).never.toBeNil()
		end
	end)

	it("may have an id of two bytes", function()
		local w = world(true, nil, true)
		local path
		for k = 1, 130 do
			if #w.Id(`N{k}`) == 2 then
				path = `N{k}`
			end
		end
		w.Sim.ServerOf(Wide)[path].On(function(_, v)
			w.Note("two", v)
		end)
		for v = 1, 3 do
			w.Parses = 0
			w.Raw(w.Id(path) .. string.char(v))
		end
		expect(w.Parses).toBe(0)
		w.End()
		expect(heard(w, 3)).toEqual({ "two 1", "two 2", "two 3" })
	end)

	it("may meet a decoder that raises, which is the parser's to report", function()
		for _, path in { "List", "Unheard" } do
			local codec: any = (wideRecord.ByPath[path].Payload :: any).C2S
			local decode = codec.Decode
			if path == "List" then
				-- Leaf codecs check their own bounds before decoding. Use a codec
				-- without a specialised encode mode here.
				expect(codec._EncodeMode).toBeNil()
			end
			codec.Decode = function(r, c, ...)
				if buffer.readu8(r.Buf, c) == 13 then
					error("a decoder's mistake", 0)
				end
				return decode(r, c, ...)
			end
			table.insert(restore, function()
				codec.Decode = decode
			end)
		end
		local done = both(function(w)
			w.Sim.ServerOf(Wide).List.On(function(_, v)
				w.Note("List", #v)
			end)
			for _, n in { 1, 2, 13, 3 } do
				w.Raw(w.Id("A") .. "\1" .. w.Id("List") .. string.char(n) .. string.rep("\1", n))
			end
			-- A decoy record is read past without keeping its value.
			w.Sim.ServerNet.Server.MarkDecoy("QuickReceiveWide.Unheard")
			w.Raw(w.Id("A") .. "\2")
			w.Raw(w.Id("Unheard") .. "\13")
			w.Raw(w.Id("A") .. "\3")
		end, nil, true)
		expect(table.find(done.Log, "List 3")).never.toBeNil()
		expect(table.find(done.Log, `A {done.Player.Name} 3`)).never.toBeNil()
	end)

	it("stops at a member's rate and its own cost, record by record", function()
		both(function(w)
			w.Send({ "Slow", 1 }, { "Slow", 2 }, { "A", 3 }, { "Slow", 4 }, { "Slow", 5 }, { "A", 6 })
			w.Send({ "Slow", 6 }, { "Slow", 7 }, { "Slow", 8 }, { "Slow", 9 }, { "A", 0 })
			Buckets(w.Rt.PlayerStates[w.Player]).Events.Tokens = 7
			w.Send({ "A", 7 }, { "Dear", 8 }, { "Dear", 9 }, { "A", 10 })
			w.Send({ "Slow", 1 }, { "Slow", 2 }, { "Slow", 3 }, { "Slow", 4 }, { "Slow", 5 })
			-- The member's own limit refuses this send before it can charge the shared
			-- budget.
			w.Send({ "Slow", 6 })
		end)
	end)
end)

-- Grant E explicitly and give it just the supplied listener.
local function extra(w: World, listener: (number) -> ())
	w.Sim.ServerNet.Server.Grant(w.Player, "QuickReceiveExtra")
	w.Sim.Step(10)
	w.Conn = w.Sim.ServerOf(Extra).E.On(function(_, v)
		if v ~= 0 then
			w.Note("E", v)
			listener(v)
		end
	end)
	w.E = w.Sim.AsOf(Extra, w.Player).E
	-- The first frame creates the bucket so OnR can use it from the second frame on.
	for _ = 1, 2 do
		w.E.Fire(0)
		w.Sim.Step(3)
	end
end

describe("a listener that OnR calls itself", function()
	it("may raise or wait: the rest of the frame and later ones go on, and its slot is given back", function()
		local done = both(function(w)
			extra(w, function(v)
				if v == 1 then
					error("the game's own", 0)
				elseif v == 3 then
					w.Wait()
					w.Note("E went on")
				end
			end)
			for v = 1, 5 do
				w.E.Fire(v)
				w.E.Fire(v * 10)
				w.C.A.Fire(v)
				w.Sim.Step(3)
				w.Note("slots", w.Rt.PlayerStates[w.Player].SuspendedListeners)
			end
		end)
		expect(table.find(done.Log, "E went on")).never.toBeNil()
		expect(table.find(done.Log, "slots 1")).never.toBeNil()
		expect(done.Rt.PlayerStates[done.Player].SuspendedListeners).toBe(0)
	end)

	it("may wait or raise in a datagram, which is no point of the phase", function()
		local done = both(function(w)
			local what = ""
			w.Sim.ServerOf(Wide).Loose.On(function(_, v)
				w.Note("Loose", v)
				if what == "wait" then
					w.Wait()
					w.Note("waited")
				elseif what == "raise" then
					error("a listener's mistake", 0)
				end
			end)
			local id = w.Id("Loose")
			w.Gram(id .. "\1")
			what = "raise"
			w.Gram(id .. "\2" .. id .. "\3")
			w.Gram("")
			what = "wait"
			w.Gram(id .. "\4" .. id .. "\5")
		end, nil, true)
		expect(table.find(done.Log, "waited")).never.toBeNil()
	end)

	it("may change what the rest of the frame meets", function()
		both(function(w)
			local step = 0
			extra(w, function(v)
				step += 1
				if step == 1 then
					w.Guard = w.Sim.ServerOf(Extra).E.Guard(function(_, x)
						return x ~= 2
					end)
				elseif v == 5 then
					w.Guard:Disconnect()
					w.Sim.ServerOf(Extra).E.Once(function(_, x)
						w.Note("once", x)
					end)
				elseif v == 7 then
					w.Conn:Disconnect()
				end
			end)
			for v = 1, 9, 3 do
				for k = v, v + 2 do
					w.E.Fire(k)
				end
				w.Sim.Step(3)
			end
			w.Sim.ServerOf(Extra).E.Once(function(_, x) -- only listener
				w.Note("last", x)
			end)
			for k = 10, 12 do
				w.E.Fire(k)
			end
		end)
	end)

	it("may take the grant, or the player, away", function()
		for _, kick in { false, true } do
			both(function(w)
				extra(w, function(v)
					if v == 2 and kick then
						w.Sim.RemovePlayer(w.Player)
					elseif v == 2 then
						w.Sim.ServerNet.Server.Revoke(w.Player, "QuickReceiveExtra")
					end
				end)
				w.E.Fire(1)
				w.Sim.Step(3)
				w.E.Fire(2)
				w.E.Fire(3)
				w.C.A.Fire(4)
				w.Sim.Step(3)
			end)
		end
	end)

	it("may read the statistics, change the configuration, or be no Luau function", function()
		local done = both(function(w)
			local net = w.Sim.ServerNet
			extra(w, function(v)
				local all, own = net.Stats(), net.Server.StatsFor(w.Player)
				w.Note("stats", all.Definitions["QuickReceiveExtra.E"].Received, own.BytesInPerSecond, own.Score)
				if v == 2 then
					net.Configure({ Server = { Limits = { EventsPerFrame = 2 } } })
				elseif v == 5 then
					net.Configure({ Server = { Limits = { EventsPerFrame = 64 } } })
				end
			end)
			w.S.Unmet.On(coroutine.yield)
			w.Send({ "Unmet", 1 })
			w.Send({ "Unmet", 1 }, { "A", 2 })
			for v = 1, 9 do
				w.E.Fire(v)
				if v % 3 == 0 then
					w.Sim.Step(3)
				end
			end
		end)
		-- The count includes this record but excludes the two behind it.
		expect(string.match(done.Log[(table.find(done.Log, "E 1") :: number) + 1], "^stats %d+")).toBe("stats 3")
	end)

	it("may be there once, and may make frames of its own arrive", function()
		local done = both(function(w)
			local conn
			local depth = 0
			conn = w.S.Ask.Handle(function(_, v)
				return v
			end)
			extra(w, function(v)
				depth += 1
				w.Note("depth", depth)
				local state = w.Rt.Sched.Dispatch
				w.Note("owner", tostring(state.Owner == w.Player), string.format("%.5f", state.OwnerTime or 0))
				if v == 1 then
					w.Send({ "A", 41 }, { "A", 42 })
				end
				depth -= 1
			end)
			w.E.Fire(1)
			w.E.Fire(2)
			w.Sim.Step(3)
			expect(conn).never.toBeNil()
		end)
		expect(table.find(done.Log, `A {done.Player.Name} 42`)).never.toBeNil()
	end)
end)

describe("what a listener that OnR calls lets in", function()
	it("is a runner's: another player's event, and calls with a key, over their rate or out of range", function()
		local done = both(function(w)
			local W, other = w.Sim.ServerOf(Wide), w.Sim.Players[2]
			w.Other = other.Name
			w.S.Once.Handle(function(_, v, ctx)
				w.Note("Once", v, ctx.Key)
				return v
			end)
			for _, name in { "Scarce", "Choice" } do
				W[name].Handle(function(_, v)
					w.Note(name, v)
					return v
				end)
			end
			extra(w, function(v)
				if v == 1 then
					Runtime.Emit(w.Rt, Runtime.Member(w.Rt, record.ByPath.A), other, 99)
				else
					local scarce = {}
					for k = 1, 8 do
						scarce[k] = w.Id("Scarce") .. string.char(10 + k, k)
					end
					w.Raw(w.Id("Once") .. "\1\2k1\5", false, false, nil, true)
					w.Raw(w.Id("Choice") .. "\5\9" .. w.Id("Choice") .. "\6\11", false, false, nil, true)
					w.Raw(table.concat(scarce), false, false, nil, true)
				end
			end)
			for v = 1, 2 do
				w.E.Fire(v)
				w.Sim.Step(3)
			end
			w.Raw(w.Id("Once") .. "\7\2k1\5") -- known key returns the stored reply
		end, nil, true)
		expect(heard(done, 6)).toEqual({ "E 1", `A {done.Other} 99`, "E 2", "Once 5 k1", "Choice 9", "Scarce 1" })
		expect(table.find(done.Log, "Scarce 8")).toBeNil()
	end)
end)

-- The bank decides whether OnR can read the player's next frame directly.
local function open(w: World): boolean
	return (w.Rt.PlayerStates[w.Player] :: any)[Bank.Slots.OPEN] ~= false
end

local function set(w: World, name: string, tokens: number, rate: number)
	local ps = w.Rt.PlayerStates[w.Player]
	local b = Buckets(ps)[name]()
	b.Tokens, b.Rate, b.Last, b.Credit = tokens, rate, w.Rt.Clock.Now(), 0
	ps.LastRAt = b.Last -- no gap credit before the next frame
	Buckets(ps)[name] = b
end

describe("a frame that has to wait for another", function()
	-- In Mode Off no sequence number reveals a change in arrival order.
	for _, mode in { "Off", "Integrity" } do
		it(`stays behind the one that found too few tokens (Mode {mode})`, function()
			local done = both(function(w)
				w.Send({ "A", 1 })
				set(w, "RBytes", 100, 60)
				w.Send({ "Big", buffer.create(300) })
				w.Send({ "A", 2 })
				w.Send({ "A", 3 })
				w.Sim.Step(300)
			end, mode)
			expect(heard(done, 4)).toEqual({
				`A {done.Player.Name} 1`,
				"Big 300",
				`A {done.Player.Name} 2`,
				`A {done.Player.Name} 3`,
			})
		end)
	end

	it("is counted after one that was lost, which the backlog had no room for", function()
		local done = both(function(w)
			w.Send({ "A", 1 })
			local ps, config = w.Rt.PlayerStates[w.Player], w.Rt.Config
			set(w, "RBytes", 0, 6000)
			w.Rt.Config = table.clone(config)
			w.Rt.Config.Server = table.clone(config.Server)
			w.Rt.Config.Server.MemoryCeiling = 0
			w.Raw(w.Id("A") .. "\2", false, false, nil, true)
			w.Note("lost", ps.InboundLost, w.Rt.Sessions[w.Player].RSkipped, tostring(open(w)))
			w.Rt.Config = config
			set(w, "RBytes", 400, 6000)
			-- The client sends before it hears about the new handshake.
			w.Send({ "A", 3 })
		end)
		expect(heard(done, 3)).toEqual({ `A {done.Player.Name} 1`, "lost 1 1 false", `A {done.Player.Name} 3` })
	end)

	it("stays behind one that came while a listener ran", function()
		local done = both(function(w)
			extra(w, function()
				set(w, "RBytes", 100, 60)
				w.Raw(w.Id("Big") .. w.Body("Big", buffer.create(300)), false, false, nil, true)
			end)
			-- The next frame takes the general path and can enable direct reads.
			Armed.Bump(w.Rt)
			w.E.Fire(1)
			w.Sim.Step(3)
			w.Note("open", tostring(open(w) and w.Rt.PlayerStates[w.Player].Inbound.Count > 0))
			w.Send({ "A", 2 })
			w.Sim.Step(300)
		end)
		expect(heard(done, 4)).toEqual({ "E 1", "open false", "Big 300", `A {done.Player.Name} 2` })
	end)

	it("is counted after one that was lost while a listener ran", function()
		local done = both(function(w)
			local waiting = w.Rt.PlayerStates[w.Player].Inbound
			extra(w, function()
				set(w, "RBytes", 0, 6000)
				waiting.Bytes = math.huge -- queue has no room
				w.Raw(w.Id("A") .. "\2", false, false, nil, true)
				waiting.Bytes = 0
				set(w, "RBytes", 400, 6000)
			end)
			Armed.Bump(w.Rt)
			w.Raw(w.Id("E") .. "\1", false, false, nil, true)
			w.Note("lost", w.Rt.Sessions[w.Player].RSkipped, tostring(open(w)))
			w.Send({ "A", 3 })
		end)
		expect(heard(done, 3)).toEqual({ "E 1", "lost 1 false", `A {done.Player.Name} 3` })
	end)

	it("goes by the configuration that a listener of the frame before has made", function()
		local done = both(function(w)
			local net = w.Sim.ServerNet
			w.Sim.ServerOf(Wide).When.On(function(_, v)
				w.Note("When", string.format("%.2f", w.Rt.ServerTimeNow - v))
			end)
			extra(w, function(v)
				net.Configure({ Server = if v == 1 then { MaxRewind = 0.05 } else { ShieldCpu = 1e-9 } })
			end)
			for v = 1, 2 do
				Armed.Bump(w.Rt)
				w.Raw(w.Id("E") .. string.char(v), false, false, nil, true)
				w.Raw(w.Id("When") .. w.Body("When", w.Rt.ServerTimeNow - 0.5), false, false, nil, true)
				w.Note("held", w.Rt.PlayerStates[w.Player].Inbound.Count)
			end
		end, nil, true)
		expect(heard(done, 5)).toEqual({ "E 1", "When 0.05", "held 0", "E 2", "held 1" })
	end)

	it("waits out the debt of the frame that would have opened the quick way", function()
		local done = both(function(w)
			Armed.Bump(w.Rt)
			set(w, "Cpu", -0.01, 0.1)
			w.Send({ "A", 1 })
			w.Send({ "A", 2 })
			w.Note("held", w.Rt.PlayerStates[w.Player].Inbound.Count)
			w.Sim.Step(60)
		end)
		expect(heard(done, 3)).toEqual({ `A {done.Player.Name} 1`, "held 1", `A {done.Player.Name} 2` })
	end)

	it("has the credit of a gap", function()
		both(function(w)
			for _, frames in { 1, 40, 200, 2 } do
				w.Send({ "A", 1 }, { "Slow", 1 })
				w.Sim.Step(frames)
			end
			w.Send({ "A", 2 }, { "Slow", 2 }, { "Slow", 3 })
		end)
	end)
end)

describe("a hook or a tap", function()
	-- Install the hook or tap just before a direct read or from a listener partway
	-- through it.
	for _, how in { "before", "mid-frame" } do
		it(`meets every record from its first on ({how})`, function()
			for _, what in { "hook", "tap" } do
				local done = both(function(w)
					local function add()
						if what == "hook" then
							w.Sim.ServerNet.Use({
								Name = "QuickReceive",
								Inbound = function(context, data)
									w.Note("hook", context.Event, tostring(data))
									return data ~= 3
								end,
							})
						else
							w.Untap = Hook.Subscribe(w.Rt, function(direction, _, ms)
								if direction == "In" and ms ~= nil then
									w.Note("tap", ms.FullName)
								end
							end)
						end
					end
					extra(w, function(v)
						if v == 1 and how == "mid-frame" then
							add()
						end
					end)
					w.Send({ "A", 1 })
					if how == "before" then
						add()
					end
					for v = 1, 3 do
						w.E.Fire(v)
					end
					w.Sim.Step(3)
					w.Send({ "A", 4 }, { "A", 3 })
					if w.Untap then
						w.Untap()
						w.Send({ "A", 5 })
					end
				end)
				local first = table.find(
					done.Log,
					if what == "hook" then "hook QuickReceiveExtra.E 2" else "tap QuickReceiveExtra.E"
				)
				expect(first).never.toBeNil()
			end
		end)
	end
end)

describe("what ends a session's use", function()
	it("closes the quick way: a revoke, with the frame that was on its way", function()
		local done = both(function(w)
			extra(w, function() end)
			w.E.Fire(1)
			w.Sim.Step(3)
			w.Note("open", tostring(open(w) or not w.Rt.Gate.Quick))
			w.E.Fire(2)
			w.Sim.ServerNet.Server.Revoke(w.Player, "QuickReceiveExtra")
			expect(open(w)).toBe(false)
			w.Sim.Step(10)
			w.Send({ "A", 3 })
		end)
		expect(heard(done, 3)).toEqual({ "E 1", "open true", `A {done.Player.Name} 3` })
	end)

	it("closes the quick way: a new grant is read once its client has acknowledged it", function()
		local done = both(function(w)
			extra(w, function() end)
			w.Sim.ServerNet.Server.Revoke(w.Player, "QuickReceiveExtra")
			w.Sim.Step(10)
			w.Sim.ServerNet.Server.Grant(w.Player, "QuickReceiveExtra")
			w.Raw(w.Id("A") .. "\1", false, false, nil, true)
			w.Raw(w.Id("E") .. "\2", false, false, nil, true)
			w.Sim.Step(10)
			w.Raw(w.Id("E") .. "\3")
		end)
		expect(heard(done, 2)).toEqual({ `A {done.Player.Name} 1`, "E 3" })
	end)

	for what, act in
		{
			["a session made anew after a reload"] = function(w)
				Server.Redefined(w.Rt, w.Rt.Sessions[w.Player], w.Rt.DefinesByName.QuickReceive)
			end,
			["the client's new Hello"] = function(w)
				local session = w.Rt.Sessions[w.Player]
				Server.Rehello(w.Rt, session, Const.Rehello.Unquarantine)
				for _ = 1, 200 do
					if session.State ~= "Est" then
						break
					end
					Harness.Frames(w.Sim, 1)
				end
				expect(session.State).never.toBe("Est")
			end,
			["an acknowledgement"] = function(w)
				local session, acks = w.Rt.Sessions[w.Player], nil
				w.Sim.ServerNet.Server.Grant(w.Player, "QuickReceiveExtra")
				acks = #session.Acks
				for _ = 1, 200 do
					if #session.Acks ~= acks then
						break
					end
					Harness.Frames(w.Sim, 1)
				end
				expect(#session.Acks).toBe(acks + 1)
			end,
			["the end of the session"] = function(w)
				Server.Close(w.Rt, w.Player)
			end,
		} :: { [string]: (World) -> () }
	do
		it(`closes the quick way: {what}`, function()
			local w = world(true)
			w.Send({ "A", 1 })
			expect(open(w)).toBe(true)
			act(w)
			expect(open(w)).toBe(false)
			w.End()
		end)
	end
end)

describe("a frame that something refuses", function()
	it("is refused as ever, and the next good one is read", function()
		local done = both(function(w)
			local id = w.Id("Ranged")
			w.Send({ "Ranged", { a = 3, b = 4 } })
			w.Raw(w.Id("A") .. "\1", true) -- wrong tag
			w.Send({ "A", 2 })
			w.Raw(w.Id("A") .. "\3" .. id .. "\xFF\xFF\xFF") -- second record out of range
			w.Send({ "A", 4 })
			w.Raw(w.Id("A") .. "\5" .. w.Id("B") .. "\6\9" .. "ab") -- truncated body
			w.Raw("\127\127\1")
			w.Raw(w.Id("Ask")) -- missing call number and argument
			w.Raw(w.Id("Ask") .. "\xFF\xFF\1")
			w.Send({ "A", 7 })
		end)
		expect(table.find(done.Log, `A {done.Player.Name} 2`)).never.toBeNil()
	end)

	it("is refused when it is shorter than its sequence number and tag", function()
		for _, mode in { "Off", "Integrity" } do
			-- Strikes accumulate, so each length needs its own game.
			for _, most in { 0, 1, 3, 4, 5 } do
				local done = both(function(w)
					w.Send({ "A", 1 })
					w.Raw(w.Id("A") .. "\1", false, false, most)
					w.Send({ "A", 9 })
				end, mode)
				local name = `A {done.Player.Name} 9`
				expect(
					`{mode} {most}: {if table.find(done.Log, name) then name else table.concat(heard(done, 6), " | ")}`
				).toBe(`{mode} {most}: {name}`)
			end
		end
	end)

	-- Skip DecodeMs sampling so later frames of a known member can take the direct
	-- path.
	local function known(w: World, path: string, ...)
		w.Send({ path, ... }) -- creates the member's rate bucket
		w.Rt.Gate.DecodeLeft = 100
		w.Runs, w.Parses = 0, 0
	end

	for _, tag in { "Off", "Poly1305 4", "Hybrid 4", "Hybrid 8", "Blake3 4", "Blake3 8" } do
		it(`carries the tag its length asks for ({tag})`, function()
			local mac, bytes = string.match(tag, "(%w+) (%d)")
			local done = both(
				function(w)
					known(w, "Big", buffer.create(1))
					for _, size in { 1, 480, 500, 506, 507, 508, 509, 510, 511, 512, 513, 530, 900 } do
						w.Send({ "Big", buffer.create(size) })
					end
					w.Calls = { w.Runs, w.Parses }
				end,
				if mac then "Integrity" else "Off",
				false,
				if mac then { Mac = mac, TagBytes = tonumber(bytes) } else nil
			)
			expect(done.Calls).toEqual({ 0, 0 })
			expect(done.Log[14]).toBe("Big 900")
		end)
	end

	it("costs its sender the time its tag takes, on a CPU clock of its own too", function()
		local took = {}
		both(function(w)
			known(w, "Big", buffer.create(1))
			local g, clock, crypto = w.Rt.Gate, w.Rt.Clock, w.Rt.Crypto
			local cpu, hash, reading = clock.Cpu, crypto.Blake3, 1
			clock.Cpu = function()
				return reading
			end
			crypto.Blake3 = function(b)
				reading += 1e-5
				return hash(b)
			end
			local before = if g.Shield.Beat == w.Rt.Heartbeats then g.Shield.Used else 0
			w.Raw(w.Id("Big") .. w.Body("Big", buffer.create(600)), false, false, nil, true)
			table.insert(took, math.round((g.Shield.Used - before) * 1e6))
			clock.Cpu, crypto.Blake3 = cpu, hash
		end)
		expect(took).toEqual({ 20, 20 })
	end)

	it("is as long as a client's frame may be, and one byte longer", function()
		local done = both(function(w)
			known(w, "Big", buffer.create(1))
			local function filled(total: number): string
				local out = {}
				while total > 0 do
					local size = math.min(800, total - 3) -- one ID byte and two length bytes
					table.insert(out, w.Id("Big") .. w.Body("Big", buffer.create(size)))
					total -= size + 3
				end
				return table.concat(out)
			end
			local most = Const.Wire.MaxRelFrame - 5 -- reserve the sequence number and tag
			w.Raw(filled(most))
			w.Calls = { w.Runs, w.Parses }
			w.Raw(filled(most + 1))
		end)
		expect(done.Calls).toEqual({ 0, 0 })
		expect(table.find(done.Log, "Strikes.Oversize=1")).never.toBeNil()
	end)

	for _, mac in { "Blake3", "Hybrid", "Poly1305" } do
		for _, bytes in { 4, 8 } do
			it(`or a wrong one, of any length (Mac {mac}, {bytes} bytes)`, function()
				for _, size in { 1, 600 } do
					local done = both(function(w)
						local fresh = w.Id("Big") .. w.Body("Big", buffer.create(size))
						known(w, "Big", buffer.create(size))
						w.Raw(fresh)
						w.Calls = { w.Runs, w.Parses }
						w.Raw(fresh, true) -- alter the final byte
						w.Raw(fresh)
						w.Raw(fresh, false, true) -- force Poly1305 regardless of profile
						w.Raw(fresh)
					end, nil, false, { Mac = mac, TagBytes = bytes })
					expect(done.Calls).toEqual({ 0, 0 })
					local poly = mac == "Poly1305" or mac == "Hybrid" and size == 1
					local read = 0
					for _, line in done.Log do
						read += if line == `Big {size}` then 1 else 0
					end
					expect({ size, read }).toEqual({ size, if poly then 5 else 4 })
					local wrong = `Security.MacFailures.R={if poly then 1 else 2}`
					expect(table.find(done.Log, wrong) and wrong).toBe(wrong)
				end
			end)
		end
	end

	it("reads a run, and gives one that does not decode to the parser as it came", function()
		both(function(w)
			local function run(kind: number, path: string, count: number, body: (number) -> string, tail: string?)
				local bodies = {}
				for k = 1, count do
					bodies[k] = body(k)
				end
				w.Raw(repeated(w.Id(path), kind, bodies) .. (tail or ""))
			end
			local function good(k: number): string
				return w.Body("Ranged", { a = k % 11, b = k * 300 })
			end
			local function bad(k: number): string
				return if k == 17 then string.rep("\xFF", #good(1)) else good(k)
			end
			for _, kind in { CTRL.Run, CTRL.Batch } do
				run(kind, "Ranged", 24, good)
				run(kind, "Ranged", 24, bad)
				run(kind, "Ranged", 3, good)
				run(kind, "Ranged", 1, good)
				run(kind, "A", 20, string.char)
			end
			run(CTRL.Run, "Ranged", 24, good, "\1") -- partial final body
			run(CTRL.Batch, "Ranged", 0 + 2, good, w.Id("A") .. "\9")
		end)
	end)

	-- Integrity salts IDs, so half a two-byte ID rarely matches another ID.
	for _, mode in { "Off", "Integrity" } do
		it(`leaves a run of nothing, a key and a codec of the game's to the parser (Mode {mode})`, function()
			local done = both(function(w)
				w.Sim.ServerOf(Wide).Own.On(function(_, v)
					w.Note("Own", v)
				end)
				w.S.Once.Handle(function(_, v)
					w.Note("Once", v)
					return v
				end)
				for k = 1, 20 do
					w.Raw(w.Id(`Nil{k}`))
					w.Raw(string.char(0, CTRL.Run) .. w.Id(`Nil{k}`))
					w.Raw(w.Id("A") .. "\1" .. string.sub(w.Id(`Nil{k}`), 1, 1)) -- half an ID
					-- Encode the ID in one more byte than it needs.
					w.Raw(w.Id("A") .. "\1" .. string.char(string.byte(w.Id("D")) + 128, 0))
				end
				-- Sampling sends one frame in 16 through the general path. Repeat each
				-- case twice so it can also take the direct path.
				for k = 1, 6 do
					w.Raw(w.Id("Once") .. string.char(k, 1, 96 + k // 2, k))
					local before = reads
					w.Raw(w.Id("Own") .. string.char(if k == 4 or k == 5 then 199 else k))
					w.Note("reads", reads - before)
					w.Raw(w.Id("Bait") .. "\1")
				end
				w.Sim.ServerNet.Server.MarkDecoy("QuickReceiveWide.Bait")
				for _ = 1, 3 do
					w.Raw(w.Id("A") .. "\2") -- a strike cannot enable direct reads
					w.Raw(w.Id("Bait") .. "\2")
				end
			end, mode, true)
			local from = table.find(done.Log, "Once 1") :: number
			expect(table.move(done.Log, from, from + 5, 1, {})).toEqual({
				"Once 1",
				"Own 1",
				"reads 1",
				"Once 2",
				"Own 2",
				"reads 1",
			})
		end)
	end
end)

-- Mix valid and damaged records near the limits and compare the server state after each
-- random frame.
local function hex(c: string): string
	return string.format("%02x", string.byte(c))
end

-- With grams set, most frames are datagrams.
local function game(w: World, seed: number, frames: number, long: boolean?, grams: boolean?)
	local random = Random.new(seed)
	local function roll(n: number): number
		return random:NextInteger(1, n)
	end
	local srt, dispatch = w.Rt, w.Rt.Sched.Dispatch
	local W, X = w.Sim.ServerOf(Wide), w.Sim.ServerOf(Extra)
	local function answer(name)
		return function(_, v)
			w.Note(name, v)
			return (v + 1) % 256
		end
	end
	w.S.Ask.Handle(answer("Ask"))
	w.S.Once.Handle(answer("Once"))
	W.Costly.Handle(answer("Costly"))
	W.Scarce.Handle(answer("Scarce"))
	W.Choice.Handle(answer("Choice"))
	for _, name in { "Loose", "When", "Own", "Newest", "Rare", "Twin" } do
		W[name].On(function(p, v)
			w.Note(name, p.Name, tostring(v))
			if w.Act and name ~= "When" and name ~= "Own" then
				w.Act(name)
			end
		end)
	end
	for _, name in { "Aim", "Place" } do
		W[name].On(function(_, v)
			w.Note(name, v.id, v.a)
		end)
	end
	W.Flags.On(function(_, v)
		w.Note("Flags", tostring(v[true]), tostring(v[false]))
	end)
	W.List.On(function(_, v)
		w.Note("List", table.concat(v, ","))
	end)
	W.Who.On(function(_, v)
		w.Note("Who", v.n)
	end)
	-- The last ten members have no listener, so their records must wait.
	for k = 1, 120 do
		W[`N{k}`].On(function(_, v)
			w.Note("N", k, v)
		end)
	end
	X.E.On(function(_, v)
		w.Note("E", v)
	end)
	w.Sim.Step(5)
	-- This record is valid only on the datagram lane.
	w.Sim.AsOf(Wide, w.Player).Loose.Fire(1)
	w.Raw(w.Id("Bait") .. "\1") -- before marking the decoy
	w.Sim.Step(5)
	w.Sim.ServerNet.Server.MarkDecoy("QuickReceiveWide.Bait")
	reads = 0
	local met = 120
	local corr, one, inside = 20, nil :: any, false
	-- A listener may admit another frame or fail during a read. Once it waits it no
	-- longer qualifies for direct dispatch.
	function w.Act(path: string)
		if inside or roll(12) ~= 1 then
			return
		end
		local what = roll(if path == "Dear" or path == "Rare" then 9 else 8)
		w.Note("inside", what)
		if what == 7 then
			error("a listener's mistake", 0)
		elseif what == 9 then
			w.Wait()
			w.Note("waited")
			return
		end
		inside = true
		if what == 1 and grams then
			w.Gram(one())
		elseif what <= 2 then
			w.Raw(one(), false, false, nil, true)
		elseif what == 3 then
			Runtime.Emit(srt, Runtime.Member(srt, record.ByPath.Slow), w.Sim.Players[2], roll(99))
		-- Records awaiting the first listener must precede the rest of the frame.
		elseif what == 8 and met < 130 then
			met += 1
			local k = met
			Runtime.Emit(srt, Runtime.Member(srt, wideRecord.ByPath[`N{k}`]), w.Sim.Players[2], roll(99))
			W[`N{k}`].On(function(p, v)
				w.Note("N", k, p.Name, v)
			end)
		elseif what == 4 then
			w.Sim.ServerNet.Configure({ Server = { MaxRewind = roll(8) / 4 } })
		elseif what == 5 then
			w.Sim.ServerNet.Server[if roll(2) == 1 then "Grant" else "Revoke"](w.Player, "QuickReceiveExtra")
		else
			Armed.Bump(srt)
		end
		inside = false
	end
	local function byte(): string
		return string.char(roll(12) - 1)
	end
	local BODY: { [string]: () -> string } = {
		A = byte,
		Slow = byte,
		Dear = byte,
		Metered = byte,
		Loose = byte,
		Bait = byte,
		Own = function()
			return string.char(if roll(4) == 1 then 250 else roll(200))
		end,
		C = function()
			return byte() .. byte() .. byte()
		end,
		D = function()
			return ""
		end,
		Four = function()
			return byte() .. byte() .. byte() .. byte()
		end,
		B = function()
			local n = roll(20)
			return byte() .. string.char(n) .. string.rep("s", n)
		end,
		Ranged = function()
			return w.Body("Ranged", { a = roll(11) - 1, b = roll(60000) })
		end,
		List = function()
			local n = roll(40)
			local list = { string.char(n) }
			for k = 1, n do
				-- Of 200 possible rolls, 16 give a remainder of 11, outside the range 0
				-- to 10.
				list[k + 1] = string.char(roll(200) % 12)
			end
			return table.concat(list)
		end,
		When = function()
			return string.pack("<d", srt.ServerTimeNow - roll(3))
		end,
		Who = byte,
		Unheard = function()
			local n = roll(20)
			return string.char(n) .. string.rep("u", n)
		end,
		Ask = function()
			corr += roll(3)
			return var(corr % 400) .. byte()
		end,
		Costly = function()
			corr += 1
			return var(corr % 400) .. byte()
		end,
		Scarce = function()
			corr += 1
			return var(corr % 400) .. byte()
		end,
		Choice = function()
			corr += 1
			return var(corr % 400) .. byte()
		end,
		Once = function()
			corr += 1
			return var(corr % 400) .. "\1" .. string.char(96 + roll(4)) .. byte()
		end,
	}
	local function keyed(): string
		return string.char(roll(12) - 1, roll(3)) -- 1 of 12 values exceeds 10
	end
	local GRAMS: { [string]: () -> string } = {
		Loose = byte,
		Rare = byte,
		Newest = byte,
		Aim = keyed,
		Place = keyed,
		Flags = function()
			return w.Body("Flags", { [true] = roll(9), [false] = if roll(2) == 1 then 1 else nil })
		end,
	}
	local names, light = {}, {}
	for name in GRAMS do
		table.insert(light, name)
	end
	table.sort(light)
	for name in BODY do
		table.insert(names, name)
	end
	table.sort(names)
	local PARSED: { [any]: boolean } = { Loose = true, Bait = true, Own = true, When = true, Who = true, Once = true }
	local gram = false
	function one(): string
		if gram and roll(12) ~= 1 then
			local name = light[roll(#light)]
			local body = GRAMS[name]
			return if roll(8) == 1 then repeated(w.Id(name), CTRL.Batch, { body(), body() }) else w.Id(name) .. body()
		end
		local name = names[roll(#names + 6)]
		local path = name or `N{10 * roll(13)}`
		if PARSED[name] and roll(8) ~= 1 then
			name, path = "A", "A"
		end
		local body, form = BODY[name or "A"], roll(6)
		if form > 2 then
			return w.Id(path) .. body()
		end
		local bodies = {}
		for k = 1, if roll(3) == 1 then roll(30) else roll(4) do
			bodies[k] = body()
		end
		return repeated(w.Id(path), if form == 1 then CTRL.Run else CTRL.Batch, bodies)
	end
	local function whole(b): string
		return string.format("%.4f/%.4f/%.4f at %.4f", b.Tokens, b.Spilled, b.Credit, b.Last)
	end
	local function kept(): string
		local ps = srt.PlayerStates[w.Player]
		local list = { "kept" }
		for _, name in { "RFrames", "RBytes", "UFrames", "UBytes", "Heap", "Events" } do
			table.insert(list, whole(Buckets(ps)[name]()))
		end
		local own = {}
		for ms, b in ps.PerMember do
			table.insert(own, `{ms.FullName}={whole(b)}`)
		end
		table.sort(own)
		for _, name in if grams then light else {} do
			local ms = Runtime.Member(srt, wideRecord.ByPath[name])
			for lane, last in (ms.LatestRx or {})[w.Player] or {} do
				for key, seq in last do
					if type(seq) == "number" then
						table.insert(
							own,
							`{name} {lane} {if type(key) == "table" then key[1] else tostring(key)}:{seq}`
						)
					end
				end
			end
		end
		table.sort(own)
		local rx = srt.Sessions[w.Player].RxU
		local metered = 0
		for _ in ps.CpuMember or {} do
			metered += 1
		end
		for _, v in
			{
				table.concat(own, " "),
				`memory {ps.Memory} waiting {ps.PreListenerCount} {ps.Inbound.Count} uncharged {ps.Uncharged}`,
				`calls {ps.RpcInFlight} bytes {ps.BytesIn} at {ps.LastRAt}`,
				`gate {srt.Gate.WatchdogLeft} {srt.Gate.DecodeLeft} {srt.Gate.PhaseStamp} {buffer.len(
					srt.Gate.Reader.Buf
				)}`,
				`staged {tostring(next(dispatch.Staged))} {dispatch.Count} {dispatch.Cursor} {tostring(dispatch.Active)}`,
				`metered {metered} own {reads}`,
				`highest {rx.Highest} ring {table.concat(rx.Ring, ",")}`,
				`calm {srt.Sched.Air[AIR.CALMAT]} read {srt.Stats.Security.FramesIn} last {srt.Sessions[w.Player].RxR.Last}`,
			}
		do
			table.insert(list, v)
		end
		return table.concat(list, " ")
	end
	local function heap(cap: number)
		local b = Buckets(srt.PlayerStates[w.Player]).Heap()
		b.Cap, b.Tokens = cap, cap
		Buckets(srt.PlayerStates[w.Player]).Heap = b
	end
	local held: { buffer } = {}
	for k = 1, frames do
		gram = grams == true and roll(5) ~= 1
		local what = roll(24)
		if what == 1 then
			set(w, "Events", roll(12), 30)
		elseif what == 2 then
			-- A list retains more than 60 bytes, so the excess counts as debt.
			heap(60)
		elseif what == 3 then
			Armed.Bump(srt)
		elseif what == 4 then
			w.Sim.ServerNet.Server[if roll(2) == 1 then "Grant" else "Revoke"](w.Player, "QuickReceiveExtra")
		elseif what == 5 then
			w.Sim.Step(roll(60))
		elseif what < 10 then
			set(w, "Events", 500, 600)
			heap(4194304)
		end
		local list = {}
		for i = 1, if roll(8) == 1 then 12 else roll(3) do
			list[i] = one()
		end
		-- Include lengths near and beyond the point where Hybrid switches tags.
		if long and roll(3) == 1 then
			list[roll(#list)] = w.Id("Big") .. w.Body("Big", buffer.create(440 + roll(100)))
		end
		local frame = table.concat(list)
		local harm = roll(16)
		if harm == 1 then
			frame = string.sub(frame, 1, #frame - roll(math.min(#frame, 3)))
		elseif harm == 2 then
			frame ..= byte()
		elseif harm == 3 then
			local at = roll(#frame)
			frame = string.sub(frame, 1, at - 1) .. string.char(roll(256) - 1) .. string.sub(frame, at + 1)
		end
		w.Note("frame", k, what, harm, (string.gsub(frame, ".", hex)))
		if gram then
			local fate = roll(12)
			-- Too many damaged tags end the session.
			local spoil = fate == 1 and k % 40 == 0
			local sealed = w.Gram(frame, spoil, fate <= 3)
			if spoil or fate == 4 then -- damaged frame or second delivery
				w.Sim.Inject(w.Player, "U", sealed)
			elseif fate <= 3 then
				table.insert(held, sealed)
			elseif fate == 5 and #held > 0 then
				w.Note("late")
				w.Sim.Inject(w.Player, "U", table.remove(held, roll(#held)))
			elseif fate == 6 then
				w.Sim.AsOf(Wide, w.Player).Twin.Fire(roll(99))
			elseif fate == 7 then -- short header
				w.Sim.Inject(w.Player, "U", buffer.create(roll(8) - 1))
			elseif fate == 8 then
				set(w, "UFrames", roll(3) - 1, 60)
			elseif fate == 9 then
				set(w, "UFrames", 100, 60)
			end
			if roll(3) ~= 1 then
				Harness.Frames(w.Sim, 1)
			end
		else
			w.Raw(frame)
		end
		w.Note(kept())
	end
end

-- Each case gives the mode, first and last seeds and optional tag. Cases with a tag
-- include lengths near the Hybrid switch.
local GAMES: { { any } } =
	{ { "Off", 1, 5 }, { "Integrity", 1, 5 }, { "Integrity", 6, 8, "Hybrid" }, { "Integrity", 9, 11, "Blake3" } }

describe("random frames", function()
	for _, case in GAMES do
		local mode, from, to, mac = table.unpack(case)
		local name = if mac then `{mode}, Mac {mac}` else mode
		it(`leave the server as the parser and the runner would (Mode {name})`, function()
			local frames, parses, runs = 0, 0, 0
			for seed = from, to do
				local done = both(function(w)
					game(w, seed, 250, mac ~= nil)
					w.Calls = { w.Parses, w.Runs }
					for ms in w.Rt._FastEpoch do -- one entry per member across senders
						assert(w.Rt.Members[ms.Record] == ms, "an entry of something else")
					end
				end, mode, true, if mac then { Mac = mac } else nil)
				frames += 250
				parses += done.Calls[1]
				runs += done.Calls[2]
			end
			-- The remaining frames bypass the parser or runner.
			expect({ parses < 0.6 * frames, runs < 0.3 * frames }).toEqual({ true, true })
		end)
	end

	for _, mode in Harness.Modes do
		it(`leave it so as datagrams (Mode {mode})`, function()
			local parses, runs, quickParses, quickRuns = 0, 0, 0, 0
			for seed = 21, 26 do
				local done = both(function(w)
					game(w, seed, 250, false, true)
					w.Calls = { w.Parses, w.Runs }
				end, mode, true)
				parses += done.General.Calls[1]
				runs += done.General.Calls[2]
				quickParses += done.Calls[1]
				quickRuns += done.Calls[2]
			end
			-- Damaged tags can end a session early, so judge the six games together.
			expect({ parses > 600, quickParses < 0.9 * parses, quickRuns < 0.8 * runs }).toEqual({ true, true, true })
		end)
	end
end)
