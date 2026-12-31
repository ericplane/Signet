--!nonstrict
-- A server-issued ticket binds its token to one player and scope.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local t = Net.T
local Signet = ReplicatedStorage.Packages.Signet
local Tickets = require(Signet.Security.Tickets)
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Const = Harness.Const

local DEFINE = "IntegrationTickets"
local Bundle = Net.Define(DEFINE, {
	Offers = Net.ToClient(t.Array(t.Struct({ Item = t.U8, Ticket = t.Ticket("Offer") }), 8)),
	Buy = Net.ToServer(t.Struct({ Ticket = t.Ticket("Offer"), Qty = t.U8 })),
	Trade = Net.ToServer(t.Ticket("Trade")),
	Pair = Net.ToServer(t.Array(t.Ticket("Offer"), 4)),
	Maybe = Net.ToServer(t.Optional(t.Ticket("Offer"))),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Claim = Net.ToServerArgs(function(slot: number, ticket: any) end)(t.U8, t.Ticket("Offer")),
	Echo = Net.Duplex(t.Struct({ Ticket = t.Ticket("Offer"), N = t.U8 })),
	Purchase = Net.Call(t.Ticket("Offer"), t.Bool),
	Redo = Net.Call(t.Ticket("Offer"), t.U8, { Idempotent = true }),
	Pick = Net.CallClient(t.U8, t.Ticket("Offer")),
	Fast = Net.ToServer(t.Ticket("Offer"), { Delivery = "Unreliable" }),
	Few = Net.Call(t.Ticket("Offer"), t.Bool, { InFlight = 1 }),
	Later = Net.Call(t.Ticket("Offer"), t.Bool),
	Order = Net.Call(t.Ticket("Offer"), t.Bool, { InFlight = 8 }),
	Slow = Net.ToServer(t.Ticket("Offer")),
	Unheard = Net.ToServer(t.Ticket("Offer")),
})
local bundleRecord = Internal.BundleRecord(Bundle)
-- A single record can carry more tickets than the server will check tags for.
local Bulk = Net.Define(`{DEFINE}Bulk`, { Many = Net.ToServer(t.Array(t.Ticket("Offer"), 8)) })

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function ofKind(list, kind)
	local out = {}
	for _, v in list do
		if v.Kind == kind then
			table.insert(out, v)
		end
	end
	return out
end

local function raised(fn): string
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

local function security(sim)
	return sim.Stats().Security.Tickets
end

local function dropped(sim, path)
	return sim.Stats().Definitions[`{DEFINE}.{path}`].Dropped.Ticket
end

local function whyReasons(sim, path)
	local server = Harness.Server(sim)
	for _, ms in server.Members do
		if ms.FullName == `{DEFINE}.{path}` then
			local out = {}
			for _, record in ms.Stats.Why do
				table.insert(out, record.Reason)
			end
			return out
		end
	end
	return {}
end

local function writeVar(b: buffer, c: number, v: number): number
	while v >= 128 do
		buffer.writeu8(b, c, v % 128 + 128)
		v //= 128
		c += 1
	end
	buffer.writeu8(b, c, v)
	return c + 1
end

-- Return the salted ID bytes that start this client's record for the member.
local function wireId(sim, player, path): string
	local client = Harness.Client(sim, player)
	local id = Ids.Encode(client.Client.IdsC2S, Internal.Runtime.Member(client, bundleRecord.ByPath[path]).GlobalC2S)
	local b = buffer.create(8)
	return buffer.readstring(b, 0, writeVar(b, 0, id))
end

-- Seal the bytes as a single FRAG record in an R frame using the client's current
-- session.
local function injectChunk(sim, player, flags: number, total: number?, bytes: string)
	local b = buffer.create(16 + #bytes)
	buffer.writeu8(b, 0, 0)
	buffer.writeu8(b, 1, Const.Ctrl.Frag)
	buffer.writeu8(b, 2, flags)
	local c = 3
	if total ~= nil then
		c = writeVar(b, c, total)
	end
	c = writeVar(b, c, #bytes)
	buffer.writestring(b, c, bytes)
	c += #bytes
	local client = Harness.Client(sim, player)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	sim.Inject(player, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, b, 0, c))
end

local function received(sim, path)
	local got = {}
	sim.Server[path].On(function(player, value)
		table.insert(got, { Player = player, Value = value })
	end)
	return got
end

describe("t.Ticket schema", function()
	it("is an 8-byte field with a scope in its hash, and only server-issued values are typed for it", function()
		local a, b = t.Ticket("Offer"), t.Ticket("Offer")
		expect(a).toBe(b)
		expect(t.Ticket("Trade")).never.toBe(a)
		local codec = Internal.Compile.Payload(a, { Direction = "C2S", Path = "x" })
		expect(codec.Size.MinSize).toBe(8)
		expect(codec.Size.MaxSize).toBe(8)
		expect(codec.Explain("short")).toMatch("a ticket from Net.Server.Issue")
		expect(codec.Explain("12345678")).toBe(nil)
		expect(raised(function()
			t.Ticket("")
		end)).toMatch("t.Ticket expects a scope name of 1..64 bytes, got 0 bytes")
		expect(raised(function()
			t.Ticket(5 :: any)
		end)).toMatch("got number")
	end)

	it("changes the define hash with its scope", function()
		local one = Net.Define("IntegrationTicketsHashA", { X = Net.ToServer(t.Ticket("One")) })
		local two = Net.Define("IntegrationTicketsHashB", { X = Net.ToServer(t.Ticket("Two")) })
		local again = Net.Define("IntegrationTicketsHashC", { X = Net.ToServer(t.Ticket("One")) })
		local h1 = Internal.BundleRecord(one).Members[1].Payload.C2S
		local h2 = Internal.BundleRecord(two).Members[1].Payload.C2S
		local h3 = Internal.BundleRecord(again).Members[1].Payload.C2S
		local d1 = table.pack(Internal.Canon.NodeDigest(h1.Node))
		local d2 = table.pack(Internal.Canon.NodeDigest(h2.Node))
		local d3 = table.pack(Internal.Canon.NodeDigest(h3.Node))
		expect(d1[1] == d2[1] and d1[2] == d2[2]).toBe(false)
		expect(d1[1]).toBe(d3[1])
		expect(d1[2]).toBe(d3[2])
	end)
end)

describe("Net.Server.Issue", function()
	it("issues random 8-byte tokens, refuses undeclared scopes and bad options, and is server-only", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local seen = {}
		for _ = 1, 64 do
			local ticket = Server.Issue(alice, "Offer")
			expect(type(ticket)).toBe("string")
			expect(#ticket).toBe(8)
			expect(seen[ticket]).toBe(nil)
			seen[ticket] = true
		end
		expect(security(sim).Issued).toBe(64)
		expect(raised(function()
			Server.Issue(alice, "Ofer")
		end)).toMatch('no define declares t.Ticket%("Ofer"%) %(did you mean "Offer"%?%)')
		expect(raised(function()
			Server.Issue(alice, "Offer", nil, { Expire = 5 })
		end)).toMatch("unknown option \"Expire\" %(did you mean 'Expires'%? valid: Expires, Uses%)")
		expect(raised(function()
			Server.Issue(alice, "Offer", nil, { Expires = 0 })
		end)).toMatch("Expires must be a number of seconds > 0")
		expect(raised(function()
			Server.Issue(alice, "Offer", nil, { Uses = 1.5 })
		end)).toMatch("Uses must be a whole number >= 1 or math.huge")
		expect(raised(function()
			Server.Issue("alice", "Offer")
		end)).toMatch("Net.Server.Issue expects a Player")
		expect(raised(function()
			sim.ClientNet(alice).Server.Issue(alice, "Offer")
		end)).toMatch("Net.Server.Issue is server%-only")
		expect(raised(function()
			Server.Void(5)
		end)).toMatch("Net.Server.Void expects a ticket from Net.Server.Issue")
	end)
end)

describe("redemption", function()
	it("redeems a struct-field ticket once, before the handler, and binds its server-side data", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local offer = { Item = 7, Price = 100 }
		local ticket = Server.Issue(alice, "Offer", offer)
		expect(Server.TicketData(ticket)).toBe(nil)
		local data = {}
		sim.Server.Buy.On(function(_player, value)
			table.insert(data, Server.TicketData(value.Ticket))
		end)
		-- The client returns the ticket unchanged from the server's ToClient payload.
		local offers
		sim.As(alice).Offers.On(function(list)
			offers = list
		end)
		sim.Server.Offers.Fire(alice, { { Item = 7, Ticket = ticket } })
		sim.Step()
		expect(offers[1].Ticket).toBe(ticket)
		sim.As(alice).Buy.Fire({ Ticket = offers[1].Ticket, Qty = 1 })
		sim.Step()
		expect(data).toEqual({ offer })
		expect(security(sim).Redeemed).toBe(1)
		sim.As(alice).Buy.Fire({ Ticket = ticket, Qty = 2 })
		sim.Step()
		expect(#data).toBe(1)
		local reports = ofKind(sim.Violations(alice), "TicketReused")
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("Info")
		expect(reports[1].Event).toBe(`{DEFINE}.Buy`)
		expect(Server.Score(alice)).toBe(0)
		expect(Server.StatsFor(alice).Strikes.TicketReused).toBe(nil)
		expect(security(sim).Reused).toBe(1)
		expect(dropped(sim, "Buy")).toBe(1)
		expect(whyReasons(sim, "Buy")).toEqual({ "TicketReused" })
		expect(Server.TicketData(ticket)).toBe(offer) -- binding survives redemption
	end)

	it("strikes a forged token High, and Low another player's and a wrong-scope one, and drops each record", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local Server = sim.ServerNet.Server
		local logs = {}
		local conn = Net.OnLog(function(record)
			if record.Code == "TICKET_FOREIGN" then
				table.insert(logs, record.Message)
			end
		end)
		local got = received(sim, "Buy")
		local trades = received(sim, "Trade")
		local aliceTicket = Server.Issue(alice, "Offer")
		-- The server never issues these eight bytes.
		sim.As(bob).Buy.Fire({ Ticket = "\0\1\2\3\4\5\6\7", Qty = 1 })
		sim.Step()
		local reports = ofKind(sim.Violations(bob), "Ticket")
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("High")
		expect(reports[1].Event).toBe(`{DEFINE}.Buy`)
		expect(Server.Score(bob)).toBe(8)
		expect(#logs).toBe(0)
		-- The game could send Alice's ticket to Bob even though only Alice can redeem
		-- it.
		sim.Run(1.1)
		sim.As(bob).Buy.Fire({ Ticket = aliceTicket, Qty = 1 })
		sim.Step()
		expect(Server.Score(bob)).toBe(9)
		expect(#logs).toBe(1)
		expect(logs[1]).toBe(
			`Signet: {DEFINE}.Buy: a player sent a ticket issued to another player. Issue one ticket for each player, and Fire it to that player only (struck Ticket, Low)`
		)
		-- Alice owns the ticket but its Offer scope cannot authorise Trade.
		sim.As(alice).Trade.Fire(aliceTicket)
		sim.Step()
		expect(#ofKind(sim.Violations(alice), "Ticket")).toBe(1)
		expect(ofKind(sim.Violations(alice), "Ticket")[1].Severity).toBe("Low")
		expect(Server.Score(alice)).toBe(1)
		expect(#logs).toBe(2)
		expect(logs[2]).toBe(
			`Signet: {DEFINE}.Trade: a player sent a ticket issued for the scope "Offer", which this event does not take (struck Ticket, Low)`
		)
		expect(#got).toBe(0)
		expect(#trades).toBe(0)
		expect(security(sim).Invalid).toBe(3)
		expect(whyReasons(sim, "Buy")).toEqual({ "TicketInvalid", "TicketInvalid" })
		-- The earlier refusals must leave Alice's ticket usable in its own field.
		sim.As(alice).Buy.Fire({ Ticket = aliceTicket, Qty = 3 })
		sim.Step()
		expect(#got).toBe(1)
		expect(got[1].Player).toBe(alice)
		expect(got[1].Value.Qty).toBe(3)
		conn:Disconnect()
	end)

	it("drops an expired or voided ticket with no report, and honours Uses", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local got = received(sim, "Trade")
		local short = Server.Issue(alice, "Trade", nil, { Expires = 1 })
		sim.Run(1.5)
		sim.As(alice).Trade.Fire(short)
		sim.Step()
		expect(#got).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Expired).toBe(1)
		expect(whyReasons(sim, "Trade")).toEqual({ "TicketExpired" })
		-- Void succeeds only once. A late copy of a withdrawn ticket counts as stale.
		local withdrawn = Server.Issue(alice, "Trade")
		expect(Server.Void(withdrawn)).toBe(true)
		expect(Server.Void(withdrawn)).toBe(false)
		expect(Server.Void("unknown!")).toBe(false)
		sim.As(alice).Trade.Fire(withdrawn)
		sim.Step()
		expect(#got).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Expired).toBe(2)
		-- Two uses permit exactly two redemptions.
		local twice = Server.Issue(alice, "Trade", "pass", { Uses = 2 })
		for _ = 1, 3 do
			sim.As(alice).Trade.Fire(twice)
			sim.Step()
		end
		expect(#got).toBe(2)
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
		expect(Server.TicketData(twice)).toBe("pass")
		expect(Server.Score(alice)).toBe(0)
		expect(Server.Void(twice)).toBe(false)
	end)

	it("redeems every ticket of a record or none: arrays, duplicates and optionals", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local pairs_ = received(sim, "Pair")
		local maybes = received(sim, "Maybe")
		local a, b = Server.Issue(alice, "Offer"), Server.Issue(alice, "Offer")
		-- One forged ticket must invalidate the record without consuming either genuine
		-- ticket.
		sim.As(alice).Pair.Fire({ a, "XXXXXXXX", b })
		sim.Step()
		expect(#pairs_).toBe(0)
		expect(Server.Score(alice)).toBe(8)
		sim.Run(1.1)
		sim.As(alice).Pair.Fire({ a, a })
		sim.Step()
		expect(#pairs_).toBe(0)
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
		sim.As(alice).Pair.Fire({ a, b })
		sim.Step()
		expect(#pairs_).toBe(1)
		expect(security(sim).Redeemed).toBe(2)
		-- An absent optional field carries no ticket.
		sim.As(alice).Maybe.Fire(nil)
		sim.Step()
		expect(#maybes).toBe(1)
	end)

	it("works for args-style events, Duplex and unreliable events", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local claims = {}
		sim.Server.Claim.On(function(_player, slot, ticket)
			table.insert(claims, { slot, Server.TicketData(ticket) })
		end)
		local echoes = received(sim, "Echo")
		local fasts = received(sim, "Fast")
		local claim = Server.Issue(alice, "Offer", "claim")
		sim.As(alice).Claim.Fire(3, claim)
		sim.As(alice).Claim.Fire(4, claim)
		sim.Step()
		expect(claims).toEqual({ { 3, "claim" } })
		local echo = Server.Issue(alice, "Offer")
		sim.As(alice).Echo.Fire({ Ticket = echo, N = 9 })
		sim.Step()
		expect(#echoes).toBe(1)
		expect(echoes[1].Value.N).toBe(9)
		local fast = Server.Issue(alice, "Offer")
		sim.As(alice).Fast.Fire(fast)
		sim.Step()
		expect(#fasts).toBe(1)
	end)

	it("answers a call whose ticket does not redeem with Rejected, and runs the handler once", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local runs = 0
		sim.Server.Purchase.Handle(function(_player, ticket)
			runs += 1
			return Server.TicketData(ticket) == "sword"
		end)
		local ticket = Server.Issue(alice, "Offer", "sword")
		local first = sim.Await(function()
			return sim.As(alice).Purchase.Try(ticket)
		end)
		expect(first).toEqual({ Ok = true, Value = true })
		local again = sim.Await(function()
			return sim.As(alice).Purchase.Try(ticket)
		end)
		expect(again.Ok).toBe(false)
		expect(again.Error).toBe("Rejected")
		local forged = sim.Await(function()
			return sim.As(alice).Purchase.Try("YYYYYYYY")
		end)
		expect(forged.Error).toBe("Rejected")
		expect(runs).toBe(1)
		expect(#ofKind(sim.Violations(alice), "Ticket")).toBe(1)
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
	end)

	it("lets an idempotent retry of a redeemed call return its stored result", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local runs = 0
		sim.Server.Redo.Handle(function()
			runs += 1
			return 42
		end)
		local ticket = Server.Issue(alice, "Offer")
		local first = sim.Await(function()
			return sim.As(alice).Redo.Try(ticket, { Key = "order-1" })
		end)
		local retry = sim.Await(function()
			return sim.As(alice).Redo.Try(ticket, { Key = "order-1" })
		end)
		local other = sim.Await(function()
			return sim.As(alice).Redo.Try(ticket, { Key = "order-2" })
		end)
		-- A replay skips the handler, so even a fresh ticket in the replay must stay
		-- usable.
		local fresh = Server.Issue(alice, "Offer", "fresh")
		local replay = sim.Await(function()
			return sim.As(alice).Redo.Try(fresh, { Key = "order-1" })
		end)
		expect(Server.TicketData(fresh)).toBe(nil)
		expect(first).toEqual({ Ok = true, Value = 42 })
		expect(retry).toEqual({ Ok = true, Value = 42 })
		expect(other.Error).toBe("Rejected")
		expect(replay).toEqual({ Ok = true, Value = 42 })
		expect(runs).toBe(1)
		local spent = sim.Await(function()
			return sim.As(alice).Redo.Try(fresh, { Key = "order-3" })
		end)
		expect(spent).toEqual({ Ok = true, Value = 42 })
		expect(runs).toBe(2)
		expect(Server.TicketData(fresh)).toBe("fresh")
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
		expect(security(sim).Reused).toBe(1)
		expect(dropped(sim, "Redo")).toBe(1)
		expect(whyReasons(sim, "Redo")).toEqual({ "TicketReused" })
	end)

	it("redeems a ticket in a CallClient reply, and answers BadResponse when it does not redeem", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local held = Server.Issue(alice, "Offer", "picked")
		sim.As(alice).Pick.Handle(function()
			return held
		end)
		local first = sim.Await(function()
			return sim.Server.Pick.Try(alice, 1)
		end)
		expect(first.Ok).toBe(true)
		expect(Server.TicketData(first.Value)).toBe("picked")
		local second = sim.Await(function()
			return sim.Server.Pick.Try(alice, 2)
		end)
		expect(second.Ok).toBe(false)
		expect(second.Error).toBe("BadResponse")
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
	end)

	it(
		"judges a fragmented record's expiry at its last chunk, so a slow reassembly cannot outlive its ticket",
		function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local Server = sim.ServerNet.Server
			local got = received(sim, "Trade")
			local FIRST, LAST = Const.FragFlags.First, Const.FragFlags.Last
			local id = wireId(sim, alice, "Trade")
			-- Both chunks arrive within the ticket's lifetime.
			local quick = Server.Issue(alice, "Trade", nil, { Expires = 1 })
			injectChunk(sim, alice, FIRST, #id + 8, id)
			injectChunk(sim, alice, LAST, nil, quick)
			sim.Step()
			expect(#got).toBe(1)
			-- Start reassembly before the ticket exists and finish after it expires.
			injectChunk(sim, alice, FIRST, #id + 8, id)
			sim.Step()
			sim.Run(4)
			local late = Server.Issue(alice, "Trade", nil, { Expires = 1 })
			sim.Run(5)
			injectChunk(sim, alice, LAST, nil, late)
			sim.Step()
			expect(#got).toBe(1)
			expect(security(sim).Expired).toBe(1)
			expect(#sim.Violations(alice)).toBe(0)
		end
	)

	it("gives a call's tickets back when the server answers Busy without running the handler", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local parked
		local runs = {}
		sim.Server.Few.Handle(function(_player, ticket)
			table.insert(runs, Server.TicketData(ticket))
			if parked == nil then
				parked = coroutine.running()
				coroutine.yield()
			end
			return true
		end)
		local a, b = Server.Issue(alice, "Offer", "a"), Server.Issue(alice, "Offer", "b")
		local first = sim.ForgeCall(alice, "Few", nil, a)
		sim.Step()
		expect(runs).toEqual({ "a" })
		local busy = sim.ForgeCall(alice, "Few", nil, b)
		Harness.StepUntil(sim, busy.Settled, 60, "the Busy answer")
		expect(busy.Result()).toEqual({ Ok = false, Error = "Busy" })
		expect(Server.TicketData(b)).toBe(nil)
		coroutine.resume(parked)
		Harness.StepUntil(sim, first.Settled, 60, "the first call")
		local retry = sim.Await(function()
			return sim.As(alice).Few.Try(b)
		end)
		expect(retry).toEqual({ Ok = true, Value = true })
		expect(runs).toEqual({ "a", "b" })
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Redeemed).toBe(2)
		-- A call that ends with NoHandler must release its ticket too.
		local c = Server.Issue(alice, "Offer", "c")
		local missing
		sim.Spawn(function()
			missing = sim.As(alice).Later.Try(c)
		end)
		Harness.StepUntil(sim, function()
			return missing ~= nil
		end, 60 * 6, "NoHandler")
		expect(missing).toEqual({ Ok = false, Error = "NoHandler" })
		expect(Server.TicketData(c)).toBe(nil)
		sim.Server.Later.Handle(function(_player, ticket)
			return Server.TicketData(ticket) == "c"
		end)
		local later = sim.Await(function()
			return sim.As(alice).Later.Try(c)
		end)
		expect(later).toEqual({ Ok = true, Value = true })
	end)

	it("gives the tickets of an event or a call back when a hook or a Guard refuses it", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local closed: string? = nil
		local seen = {}
		sim.ServerNet.Use({
			Name = "IntegrationTicketsGate",
			Inbound = function()
				return closed ~= "hook"
			end,
		})
		local function guard(_player, value)
			local ticket = if type(value) == "table" then value.Ticket else value
			seen.Guard = Server.TicketData(ticket)
			return closed ~= "guard"
		end
		sim.Server.Buy.Guard(guard)
		sim.Server.Purchase.Guard(guard)
		sim.Server.Buy.On(function(_player, buy)
			seen.Event = Server.TicketData(buy.Ticket)
		end)
		sim.Server.Purchase.Handle(function(_player, ticket)
			seen.Call = Server.TicketData(ticket)
			return true
		end)
		local a, b = Server.Issue(alice, "Offer", "a"), Server.Issue(alice, "Offer", "b")
		local function try()
			sim.As(alice).Buy.Fire({ Ticket = a, Qty = 1 })
			return sim.Await(function()
				return sim.As(alice).Purchase.Try(b)
			end)
		end
		for _, by in { "hook", "guard" } do
			closed = by
			expect(try()).toEqual({ Ok = false, Error = "Rejected" })
			expect({ seen.Event, seen.Call }).toEqual({})
		end
		-- A Guard can ask what the ticket stands for.
		expect(seen.Guard).toBe("b")
		closed = nil
		expect(try()).toEqual({ Ok = true, Value = true })
		expect({ seen.Event, seen.Call }).toEqual({ "a", "b" })
		expect(security(sim).Reused).toBe(0)
		-- Used once, both are spent.
		expect(try()).toEqual({ Ok = false, Error = "Rejected" })
		expect(security(sim).Reused).toBe(2)
	end)

	it("judges a CallClient reply's expiry at its frame's arrival", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local held = Server.Issue(alice, "Offer", "picked")
		sim.As(alice).Pick.Handle(function()
			return held
		end)
		local seen = {}
		local original = Tickets.Redeem
		Tickets.Redeem = function(rt, player, ms, r, sentAt, ...)
			if r.TicketN > 0 then
				table.insert(seen, sentAt or false)
			end
			return original(rt, player, ms, r, sentAt, ...)
		end
		local ok, result = pcall(sim.Await, function()
			return sim.Server.Pick.Try(alice, 1)
		end)
		Tickets.Redeem = original
		assert(ok, result)
		expect(result.Ok).toBe(true)
		expect(#seen).toBe(1)
		expect(type(seen[1])).toBe("number")
	end)

	it("redeems the same way in Off mode", function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local Server = sim.ServerNet.Server
		local got = received(sim, "Trade")
		local ticket = Server.Issue(alice, "Trade")
		sim.As(bob).Trade.Fire(ticket)
		sim.As(alice).Trade.Fire(ticket)
		sim.As(alice).Trade.Fire(ticket)
		sim.Step()
		expect(#got).toBe(1)
		expect(got[1].Player).toBe(alice)
		expect(#ofKind(sim.Violations(bob), "Ticket")).toBe(1)
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
	end)
end)

describe("inside BATCH records", function()
	-- Read the first n bytes of the client's R payload as hex. In Integrity mode seq8
	-- precedes the payload and the tag follows it.
	local function head(sim, frame: buffer, n: number): string
		local from = if Harness.Server(sim).Profile.Mode == Const.Mode.Off then 0 else 1
		local out = {}
		for i = from, from + n - 1 do
			table.insert(out, string.format("%02x", buffer.readu8(frame, i)))
		end
		return table.concat(out, " ")
	end

	local function batchOf(sim, player, path: string, count: number): string
		local id = wireId(sim, player, path)
		expect(#id).toBe(1)
		return string.format("00 0e %02x %02x", string.byte(id), count)
	end

	for _, mode in Harness.Modes do
		it(`redeems every element of a BATCH as its lone record (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local Server = sim.ServerNet.Server
			local data = {}
			sim.Server.Trade.On(function(_player, ticket)
				table.insert(data, Server.TicketData(ticket))
			end)
			local a, b, c =
				Server.Issue(alice, "Trade", "a"), Server.Issue(alice, "Trade", "b"), Server.Issue(alice, "Trade", "c")
			local up = Harness.CaptureC2S(sim, alice, "R")
			local client = sim.As(alice)
			client.Trade.Fire(a)
			client.Trade.Fire("\0\1\2\3\4\5\6\7")
			client.Trade.Fire(b)
			client.Trade.Fire(a)
			client.Trade.Fire(c)
			sim.Step()
			expect(head(sim, up[#up], 4)).toBe(batchOf(sim, alice, "Trade", 5))
			expect(data).toEqual({ "a", "b", "c" })
			expect(#ofKind(sim.Violations(alice), "Ticket")).toBe(1)
			expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(1)
			expect(Server.Score(alice)).toBe(8)
			expect(security(sim).Redeemed).toBe(3)
			expect(security(sim).Invalid).toBe(1)
			expect(security(sim).Reused).toBe(1)
			expect(dropped(sim, "Trade")).toBe(2)
			expect(whyReasons(sim, "Trade")).toEqual({ "TicketInvalid", "TicketReused" })
		end)
	end

	it("redeems each lean call request of a BATCH per call, and answers the refused one Rejected", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local runs = 0
		sim.Server.Order.Handle(function(_player, ticket)
			runs += 1
			return Server.TicketData(ticket) ~= nil
		end)
		local tickets = {}
		for i = 1, 5 do
			tickets[i] = Server.Issue(alice, "Offer", i)
		end
		tickets[3] = "ZZZZZZZZ"
		local up = Harness.CaptureC2S(sim, alice, "R")
		local answers = {}
		for i = 1, 5 do
			sim.Spawn(function()
				answers[i] = sim.As(alice).Order.Try(tickets[i])
			end)
		end
		sim.Run(1)
		expect(head(sim, up[1], 4)).toBe(batchOf(sim, alice, "Order", 5))
		for i = 1, 5 do
			if i == 3 then
				expect(answers[i].Error).toBe("Rejected")
			else
				expect(answers[i]).toEqual({ Ok = true, Value = true })
			end
		end
		expect(runs).toBe(4)
		expect(#ofKind(sim.Violations(alice), "Ticket")).toBe(1)
		expect(security(sim).Redeemed).toBe(4)
	end)

	it("gives back every element's redemption when a later element breaks the BATCH frame", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local got = received(sim, "Trade")
		local a, b = Server.Issue(alice, "Trade", "a"), Server.Issue(alice, "Trade", "b")
		-- The header carries 0, BATCH (14), the ID and a count of 3. Only two bodies
		-- follow, so the missing third must invalidate the whole frame.
		local bytes = "\0" .. string.char(Const.Ctrl.Batch) .. wireId(sim, alice, "Trade") .. "\3" .. a .. b
		local body = buffer.fromstring(bytes)
		local client = Harness.Client(sim, alice)
		local profile =
			{ Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
		sim.Inject(alice, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, body, 0, #bytes))
		sim.Step()
		expect(#got).toBe(0)
		expect(Server.TicketData(a)).toBe(nil)
		expect(security(sim).Redeemed).toBe(0)
		expect(Server.Score(alice) > 0).toBe(true)
		sim.As(alice).Trade.Fire(a)
		sim.As(alice).Trade.Fire(b)
		sim.Step()
		expect(#got).toBe(2)
		expect(security(sim).Redeemed).toBe(2)
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(0)
	end)

	it("redeems the elements the rate admits and none of those it refuses, which stay good", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local got = received(sim, "Trade")
		local tickets = {}
		for i = 1, 5 do
			tickets[i] = Server.Issue(alice, "Trade", i)
		end
		-- Leave three event tokens and prevent refill while the server handles the
		-- frame.
		local events = Buckets(Harness.Server(sim).PlayerStates[alice]).Events
		local rate = events.Rate
		events.Tokens, events.Rate = 3, 0
		local opening = "\0" .. string.char(Const.Ctrl.Batch) .. wireId(sim, alice, "Trade") .. "\5"
		local bytes = opening .. table.concat(tickets)
		local client = Harness.Client(sim, alice)
		local profile =
			{ Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
		local body = buffer.fromstring(bytes)
		sim.Inject(alice, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, body, 0, #bytes))
		sim.Step()
		expect(#got).toBe(3)
		expect(security(sim).Redeemed).toBe(3)
		expect({ Server.TicketData(tickets[3]), Server.TicketData(tickets[4]) }).toEqual({ 3 })
		expect(sim.Stats().Definitions[`{DEFINE}.Trade`].Dropped.Rate).toBe(2)
		events.Tokens, events.Rate = 600, rate
		sim.As(alice).Trade.Fire(tickets[4])
		sim.As(alice).Trade.Fire(tickets[5])
		sim.Step()
		expect(#got).toBe(5)
		expect(security(sim).Redeemed).toBe(5)
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(0)
	end)
end)

describe("bounds and cleanup", function()
	it(
		"keeps at most 256 tickets per player: the oldest is forgotten, logged once, and stale (not forged) later",
		function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local Server = sim.ServerNet.Server
			local logs = {}
			local conn = Net.OnLog(function(record)
				if record.Code == "TICKET_CAP" then
					table.insert(logs, record.Message)
				end
			end)
			local got = received(sim, "Trade")
			local first = Server.Issue(alice, "Trade")
			for _ = 1, 257 do
				Server.Issue(alice, "Trade")
			end
			local last = Server.Issue(alice, "Trade")
			expect(#logs).toBe(1)
			expect(security(sim).Evicted).toBe(3)
			local store = Harness.Server(sim).Tickets.Players[alice]
			expect(store.Count).toBe(256)
			sim.As(alice).Trade.Fire(first)
			sim.Step()
			expect(#got).toBe(0)
			expect(#sim.Violations(alice)).toBe(0)
			expect(security(sim).Expired).toBe(1)
			sim.As(alice).Trade.Fire(last)
			sim.Step()
			expect(#got).toBe(1)
			conn:Disconnect()
		end
	)

	it("forgets long-dead tickets as new ones are issued", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		for _ = 1, 10 do
			Server.Issue(alice, "Trade", nil, { Expires = 1 })
		end
		sim.Run(61.5)
		Server.Issue(alice, "Trade")
		local st = Harness.Server(sim).Tickets
		expect(st.Players[alice].Count).toBe(1)
		local live = 0
		for _ in st.ByToken do
			live += 1
		end
		expect(live).toBe(1)
	end)

	it("never strikes a forgotten ticket, whoever's and whatever it was for, and still strikes a forged one", function()
		local sim = track.Loopback(Bundle, { Players = 2, Config = { Server = { Policy = "Report" } } })
		local alice, bob = sim.Players[1], sim.Players[2]
		local Server = sim.ServerNet.Server
		local got = received(sim, "Trade")
		local stale = Server.Issue(alice, "Trade", nil, { Expires = 1 })
		local bobs = Server.Issue(bob, "Trade", nil, { Expires = 1 })
		sim.Run(1.5)
		for _ = 1, 700 do
			Server.Issue(alice, "Trade", nil, { Expires = 1 })
			Server.Issue(bob, "Trade", nil, { Expires = 1 })
		end
		local store = Harness.Server(sim).Tickets.Players[alice]
		expect(store.Live[stale]).toBe(nil)
		sim.As(alice).Trade.Fire(stale)
		sim.Step()
		expect(#got).toBe(0)
		expect(#sim.Violations(alice)).toBe(0)
		expect(Server.Score(alice)).toBe(0)
		expect(security(sim).Expired).toBe(1)
		-- The game could give Alice Bob's ticket or one for another event. Once
		-- forgotten, either genuine ticket must still count as expired.
		sim.As(alice).Trade.Fire(bobs)
		sim.As(alice).Claim.Fire(1, stale)
		sim.Step()
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Expired).toBe(3)
		for i = 1, 8 do
			local other = string.char(bit32.bxor(string.byte(stale, i), 1))
			sim.As(alice).Trade.Fire(string.sub(stale, 1, i - 1) .. other .. string.sub(stale, i + 1))
			sim.Step()
			expect(Server.Score(alice)).toBe(8 * i)
		end
		expect(security(sim).Invalid).toBe(8)
		expect(#got).toBe(0)
	end)

	it("checks each forgotten ticket of a record: a stale one does not cover a forged one after it", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local got = received(sim, "Pair")
		local stale = {}
		for i = 1, 4 do
			stale[i] = Server.Issue(alice, "Offer", nil, { Expires = 1 })
		end
		sim.Run(1.5)
		for _ = 1, 300 do
			Server.Issue(alice, "Offer", nil, { Expires = 1 })
		end
		local store = Harness.Server(sim).Tickets.Players[alice]
		for i = 1, 4 do
			expect(store.Live[stale[i]]).toBe(nil)
		end
		sim.As(alice).Pair.Fire(stale) -- four stale tickets without a strike
		sim.Step()
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Expired).toBe(1)
		sim.As(alice).Pair.Fire({ stale[1], "ZZZZZZZZ" })
		sim.Step()
		expect(#ofKind(sim.Violations(alice), "Ticket")).toBe(1)
		expect(security(sim).Invalid).toBe(1)
		expect(#got).toBe(0)
	end)

	it("refuses a record of more forgotten tickets than its tag checks as stale, striking no one", function()
		local sim = track.Loopback(Bundle, { Defines = { Bulk } })
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local got = 0
		sim.ServerOf(Bulk).Many.On(function()
			got += 1
		end)
		local stale = {}
		for i = 1, 6 do
			stale[i] = Server.Issue(alice, "Offer", nil, { Expires = 1 })
		end
		sim.Run(1.5)
		for _ = 1, 300 do
			Server.Issue(alice, "Offer", nil, { Expires = 1 })
		end
		local many = sim.AsOf(Bulk, alice).Many
		-- Of six genuine forgotten tickets only the first four get tag checks.
		many.Fire(stale)
		sim.Step()
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Expired).toBe(1)
		-- The CPU limit stops checks after four genuine tickets. A forged fifth token
		-- still causes refusal but cannot earn a strike.
		many.Fire({ stale[1], stale[2], stale[3], stale[4], "ZZZZZZZZ" })
		sim.Step()
		expect(#sim.Violations(alice)).toBe(0)
		expect(security(sim).Expired).toBe(2)
		many.Fire({ stale[1], stale[2], "ZZZZZZZZ", stale[3], stale[4], stale[5] })
		sim.Step()
		expect(#ofKind(sim.Violations(alice), "Ticket")).toBe(1)
		expect(security(sim).Invalid).toBe(1)
		expect(got).toBe(0)
	end)

	it("forgets dead and used tickets before a live one when the store fills", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local logs = {}
		local conn = Net.OnLog(function(record)
			if record.Code == "TICKET_CAP" then
				table.insert(logs, record.Message)
			end
		end)
		local got = {}
		sim.Server.Trade.On(function(_player, ticket)
			table.insert(got, Server.TicketData(ticket))
		end)
		local long = Server.Issue(alice, "Trade", "daily", { Expires = 3600 })
		local used = Server.Issue(alice, "Trade", "used", { Expires = 3600 })
		sim.As(alice).Trade.Fire(used)
		sim.Step()
		for _ = 1, 254 do
			Server.Issue(alice, "Trade", nil, { Expires = 1 })
		end
		sim.Run(1.5)
		for _ = 1, 10 do
			Server.Issue(alice, "Trade", nil, { Expires = 1 })
		end
		local store = Harness.Server(sim).Tickets.Players[alice]
		expect(store.Count).toBe(11)
		expect(#logs).toBe(0)
		expect(security(sim).Evicted).toBe(0)
		sim.As(alice).Trade.Fire(long)
		sim.Step()
		expect(got).toEqual({ "used", "daily" })
		conn:Disconnect()
	end)

	it("frees a player's tickets when they leave, and never stores one issued after", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local Server = sim.ServerNet.Server
		local ticket = Server.Issue(alice, "Offer", "x")
		Server.Issue(bob, "Offer")
		local st = Harness.Server(sim).Tickets
		sim.RemovePlayer(alice)
		sim.Step()
		expect(st.Players[alice]).toBe(nil)
		expect(st.ByToken[ticket]).toBe(nil)
		local count = 0
		for _ in st.ByToken do
			count += 1
		end
		expect(count).toBe(1)
		local late = Server.Issue(alice, "Offer")
		expect(#late).toBe(8)
		expect(st.Players[alice]).toBe(nil)
		expect(Server.TicketData(ticket)).toBe(nil)
	end)

	it("gives a dropped frame's redemptions back", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local server = Harness.Server(sim)
		local ticket = Server.Issue(alice, "Offer", "kept")
		local ms
		for _, member in server.Members do
			if member.FullName == `{DEFINE}.Buy` then
				ms = member
			end
		end
		local r = { TicketN = 1, Tickets = { ticket }, TicketScopes = { "Offer" } }
		expect(Tickets.Redeem(server, alice, ms, r)).toBe(true)
		expect(r.TicketN).toBe(0)
		expect(Server.TicketData(ticket)).toBe("kept")
		-- Dropping the frame must restore the ticket use.
		Tickets.Settle(server, true)
		expect(Server.TicketData(ticket)).toBe(nil)
		expect(security(sim).Redeemed).toBe(0)
		local got = received(sim, "Buy")
		sim.As(alice).Buy.Fire({ Ticket = ticket, Qty = 1 })
		sim.Step()
		expect(#got).toBe(1)
		expect(server.Tickets.JournalN).toBe(0)
		-- When two records in a dropped frame use the same ticket, undo the newer
		-- redemption first.
		local twice = Server.Issue(alice, "Offer", "twice", { Uses = 2 })
		for _ = 1, 2 do
			expect(Tickets.Redeem(server, alice, ms, { TicketN = 1, Tickets = { twice }, TicketScopes = { "Offer" } })).toBe(
				true
			)
		end
		Tickets.Settle(server, true)
		expect(Server.TicketData(twice)).toBe(nil)
		for _ = 1, 3 do
			sim.As(alice).Buy.Fire({ Ticket = twice, Qty = 1 })
			sim.Step()
		end
		expect(#got).toBe(3)
		-- Accepting the frame commits its redemptions.
		local kept = Server.Issue(alice, "Offer", "kept")
		expect(Tickets.Redeem(server, alice, ms, { TicketN = 1, Tickets = { kept }, TicketScopes = { "Offer" } })).toBe(
			true
		)
		Tickets.Settle(server, false)
		expect(Server.TicketData(kept)).toBe("kept")
		expect(Tickets.Redeem(server, alice, ms, { TicketN = 1, Tickets = { kept }, TicketScopes = { "Offer" } })).toBe(
			false
		)
	end)

	it("judges expiry at the frame's arrival, not when a backlogged frame is parsed", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local server = Harness.Server(sim)
		local ms
		for _, member in server.Members do
			if member.FullName == `{DEFINE}.Trade` then
				ms = member
			end
		end
		local sentAt = server.Clock.Now()
		local early = Server.Issue(alice, "Trade", nil, { Expires = 1 })
		local late = Server.Issue(alice, "Trade", nil, { Expires = 1 })
		sim.Run(2)
		local function record(token)
			return { TicketN = 1, Tickets = { token }, TicketScopes = { "Trade" } }
		end
		expect(Tickets.Redeem(server, alice, ms, record(early), sentAt)).toBe(true)
		expect(Tickets.Redeem(server, alice, ms, record(late))).toBe(false)
		Tickets.Settle(server, false)
		expect(security(sim).Expired).toBe(1)
	end)

	it("costs a game without tickets nothing: no state, no module", function()
		local Plain = Net.Define("IntegrationTicketsPlain", { Ping = Net.ToServer(t.U8) })
		local sim = track.Loopback(Plain)
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		sim.As(sim.Players[1]).Ping.Fire(1)
		sim.Step()
		expect(pings).toBe(1)
		expect(Harness.Server(sim).Tickets).toBe(nil)
		expect(sim.Stats().Security.Tickets).toEqual({
			Issued = 0,
			Redeemed = 0,
			Invalid = 0,
			Reused = 0,
			Expired = 0,
			Evicted = 0,
		})
	end)
end)

describe("tickets the server itself drops or would broadcast", function()
	it("refuses to broadcast a member that carries t.Ticket; one player at a time still sends", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local Server = sim.ServerNet.Server
		local offers = { { Item = 1, Ticket = Server.Issue(alice, "Offer") } }
		for _, send in
			{
				function()
					sim.Server.Offers.FireAll(offers)
				end,
				function()
					sim.Server.Offers.FireList({ alice, bob }, offers)
				end,
				function()
					sim.Server.Offers.FireExcept(bob, offers)
				end,
				function()
					sim.Server.Offers.FireFilter(function()
						return true
					end, offers)
				end,
				function()
					sim.Server.Offers.FireGroup(sim.ServerNet.Group("Buyers"), offers)
				end,
				function()
					sim.Server.Echo.FireAll({ Ticket = offers[1].Ticket, N = 1 })
				end,
			}
		do
			expect(raised(send)).toMatch("carries t.Ticket, and a ticket redeems only for the player it was issued to")
		end
		local got = {}
		sim.As(alice).Offers.On(function(list)
			table.insert(got, list[1].Item)
		end)
		sim.Server.Offers.Fire(alice, offers)
		sim.Server.Offers.FireList({ alice }, offers)
		sim.Step(2)
		expect(got).toEqual({ 1, 1 })
	end)

	it("gives an event's tickets back when the suspended-listener cap drops it before any game code", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local ran = 0
		sim.Server.Slow.On(function(_player, ticket)
			ran += 1
			if Server.TicketData(ticket) ~= "sword" then
				Harness.Server(sim).Scheduler.Wait(10) -- first 64 occupy every suspended slot
			end
		end)
		for _ = 1, 64 do
			sim.As(alice).Slow.Fire(Server.Issue(alice, "Offer"))
		end
		sim.Step(2)
		expect(ran).toBe(64)
		local last = Server.Issue(alice, "Offer", "sword", { Expires = 120 })
		sim.As(alice).Slow.Fire(last)
		sim.Step(2)
		expect(ran).toBe(64)
		expect(sim.Stats().Definitions[`{DEFINE}.Slow`].Dropped.Suspended).toBe(1)
		expect(Server.TicketData(last)).toBe(nil)
		sim.Run(11)
		sim.As(alice).Slow.Fire(last)
		sim.Step(2)
		expect(ran).toBe(65)
		expect(Server.TicketData(last)).toBe("sword")
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(0)
	end)

	it("gives an event's tickets back when the pre-listener queue drops it", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local Server = sim.ServerNet.Server
		local fast = Server.Issue(alice, "Offer", "fast")
		sim.As(alice).Fast.Fire(fast)
		local queued = {}
		for i = 1, 65 do -- one beyond the 64-entry queue for a listener
			queued[i] = Server.Issue(alice, "Offer", i)
			sim.As(alice).Unheard.Fire(queued[i])
		end
		sim.Step(2)
		expect(Server.TicketData(fast)).toBe(nil)
		expect(Server.TicketData(queued[1])).toBe(1)
		expect(Server.TicketData(queued[65])).toBe(nil)
		expect(sim.Stats().Definitions[`{DEFINE}.Unheard`].Dropped.PreListener).toBe(1)
		local fasts = received(sim, "Fast")
		sim.As(alice).Fast.Fire(fast)
		sim.Step(2)
		expect(#fasts).toBe(1)
		expect(Server.TicketData(fast)).toBe("fast")
		expect(#ofKind(sim.Violations(alice), "TicketReused")).toBe(0)
	end)
end)
