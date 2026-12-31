--!nonstrict
-- On a live server Net.Debug.Why reports drops and the current state of one player.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
	TestHost.SetEcho(true)
end)

local NAME = "IntegrationLiveWhy"
local onWrite: (() -> ())? = nil
local Shop = Net.Define(NAME, {
	Loop = Net.ToClient(t.Wrap(t.U8, function(value: number): number
		if onWrite ~= nil then
			onWrite()
		end
		return value
	end, function(value: number): number
		return value
	end)),
	Buy = Net.ToServer({ item = t.U8 }, { RateLimit = { PerSecond = 5, Burst = 5 } }),
	Price = Net.ToClient(t.Int(0, 100)),
	Gold = Net.Value(t.Int(0, 1000)),
	Stock = Net.Value(t.Map(t.U8, t.Int(0, 9), 16), { Delta = true }),
	Ask = Net.Call(t.U8, t.U8),
	Trap = Net.ToServer(t.U8),
	Aim = Net.ToServer(t.U8, { Delivery = "Latest" }),
	Spot = Net.ToClient(t.U8, { Delivery = "Latest" }),
})
local Vip = Net.Define(
	NAME .. "Vip",
	{ Sale = Net.ToClient(t.U8), Enter = Net.ToServer(t.U8) },
	{ Audience = "Granted" }
)
local Extra = Net.Define(NAME .. "Extra", {
	Tip = Net.ToClient(t.U8),
	Now = Net.ToClient(t.U8, { QueueBeforeReady = false }),
	Shot = Net.ToClient(t.U8, { Delivery = "Unordered" }),
	Aim = Net.ToClient(t.U8, { Delivery = "Latest" }),
	Rank = Net.Value(t.U8),
	Ask = Net.ToServer(t.U8),
})

-- A published server drops invalid values without printing automatically.
local function live(options)
	options.Defines = options.Defines or { Vip }
	local sim = track.Loopback(Shop, options)
	Harness.Server(sim).Studio = false
	TestHost.SetEcho(false)
	return sim, sim.ServerNet.Debug.Why
end

local function lines(text: string): { string }
	return string.split(text, "\n")
end

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

describe("Net.Debug.Why for one player", function()
	it("counts what this player lost since they joined, however much the others lose", function()
		local sim, why = live({ Players = 2, Mode = "Integrity" })
		local alice, bob = sim.Players[1], sim.Players[2]
		local got = 0
		sim.Server.Buy.On(function()
			got += 1
		end)
		sim.Server.Buy.Guard(function(_, buy)
			return buy.item ~= 13
		end)
		sim.As(alice).Buy.Fire({ item = 13 })
		sim.Step(2)
		sim.Run(8)
		for _ = 1, 40 do
			sim.As(bob).Buy.Fire({ item = 13 })
			sim.Run(0.3)
		end
		expect(got).toBe(0)
		local text = why(NAME .. ".Buy", alice)
		expect(lines(text)[1]).toBe(`Signet: {NAME}.Buy: dropped for {alice.Name} ({alice.UserId}) since they joined`)
		expect(lines(text)[2]).toContain("  Guard x1, last 20.")
		expect(lines(text)[2]).toContain("a Guard returned false")
		expect(#lines(text)).toBe(2)
		expect(why(NAME .. ".Buy", bob)).toContain("  Guard x40, last ")
		-- Bob's drops fill all 32 places in the shared history.
		local all = why(NAME .. ".Buy")
		expect(lines(all)[1]).toBe(`Signet: {NAME}.Buy: the last 32 drops`)
		expect(all).toContain(`Guard x32 (players {bob.UserId})`)
	end)

	it("reports a call that a Guard refused", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Ask.Handle(function(_, n)
			return n
		end)
		sim.Server.Ask.Guard(function(_, n)
			if n == 14 then
				return false, "the shop is closed"
			end
			return n ~= 13
		end)
		local function ask(n: number)
			return sim.Await(function()
				return sim.As(alice).Ask.Try(n)
			end)
		end
		expect(ask(1).Ok).toBe(true)
		expect(ask(13).Error).toBe("Rejected")
		local text = lines(why(NAME .. ".Ask", alice))
		expect(text[2]).toContain("  Guard x1, last 0.")
		expect(text[2]).toContain("a Guard returned false: check the guard's rule")
		expect(#text).toBe(2)
		expect(ask(14).Error).toBe("Rejected")
		expect(lines(why(NAME .. ".Ask", alice))[2]).toContain("the shop is closed")
	end)

	it("shows the newest text a Guard gave, for one player and for everyone", function()
		local sim, why = live({ Players = 2, Mode = "Integrity" })
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.Server.Buy.Guard(function(_, buy)
			if buy.item == 0 then
				return false
			end
			return false, `no item {buy.item}`
		end)
		local function buy(player, item: number)
			sim.Forge(player, "Buy", { item = item })
			sim.Run(1)
		end
		local function shown(player)
			return string.match(lines(why(NAME .. ".Buy", player))[2], "^  Guard x%d+.* s ago: (.*)$")
		end
		local hint = "a Guard returned false: check the guard's rule"
		buy(alice, 1)
		buy(alice, 2)
		buy(bob, 7)
		expect({ shown(alice), shown(bob), shown() }).toEqual({ "no item 2", "no item 7", "no item 7" })
		buy(alice, 0)
		expect(shown(alice)).toContain(hint)
		expect(shown()).toContain(hint)
		expect(shown(bob)).toBe("no item 7")
		-- The event keeps its last 32 drops. Bob's text has left with his drop.
		for _ = 1, 32 do
			buy(alice, 3)
		end
		expect(shown(alice)).toBe("no item 3")
		expect(shown(bob)).toContain(hint)
		-- Each new drop takes the place of an old one, which must leave no text behind.
		buy(alice, 0)
		expect(shown(alice)).toContain(hint)
	end)

	it("lists several reasons, the newest first", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Buy.On(function()
			got += 1
		end)
		local block = true
		sim.Server.Buy.Guard(function()
			return not block
		end)
		sim.As(alice).Buy.Fire({ item = 1 })
		sim.Run(2)
		sim._MockNet.C2SRate, sim._MockNet.C2SBurst = 1e6, 1e6
		block = false
		-- These sends exceed the event's rate limit.
		for _ = 1, 40 do
			sim.Forge(alice, "Buy", { item = 2 })
		end
		sim.Run(1)
		expect(got > 0 and got < 40).toBe(true)
		local text = why(NAME .. ".Buy", alice)
		expect(lines(text)[2]).toContain(`  Rate x{40 - got}, last `)
		expect(lines(text)[2]).toContain("faster than its RateLimit (5/s, burst 5)")
		expect(lines(text)[3]).toContain("  Guard x1, last ")
		block = true
		sim.Run(1)
		sim.As(alice).Buy.Fire({ item = 1 })
		sim.Run(1)
		text = why(NAME .. ".Buy", alice)
		expect(lines(text)[2]).toContain("  Guard x2, last ")
		expect(lines(text)[3]).toContain(`  Rate x{40 - got}, last `)
	end)

	it("names the player of a bad value sent to one, and says when it was sent to several", function()
		local sim, why = live({ Players = 2, Mode = "Integrity" })
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.Server.Price.Fire(alice, 101)
		sim.Server.Price.FireList({ alice, bob }, 102)
		sim.Server.Gold.SetFor(alice, 1001)
		sim.Server.Stock.SetFor(alice, { [1] = 1 })
		sim.Server.Stock.PatchFor(alice, { [2] = 10 })
		sim.Step()
		for _, member in { "Price", "Gold", "Stock" } do
			local text = why(`{NAME}.{member}`, alice)
			expect(text).toContain("\n  Invalid x1, last 0.")
		end
		expect(why(`{NAME}.Price`, alice)).toContain("  Invalid x1 (not one player's: a send to several, say), last 0.")
		local other = why(`{NAME}.Price`, bob)
		expect(other).toContain(`Signet: {NAME}.Price: the server dropped nothing for {bob.Name} ({bob.UserId})`)
		expect(other).toContain("  Invalid x1 (not one player's: a send to several, say), last 0.")
		expect(#lines(why(`{NAME}.Gold`, bob))).toBe(1)
		expect(#lines(why(`{NAME}.Stock`, bob))).toBe(1)
	end)

	it("names the player of a send on the fast path, of one nested too deep and of a patch that throws", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Price.Fire(alice, 1)
		local price = Harness.Internal.BundleRecord(Shop).ByPath.Price
		expect(Harness.Internal.Runtime.Member(Harness.Server(sim), price).Fast).never.toBeNil()
		sim.Server.Price.Fire(alice, 101)
		sim.Server.Price.Fire(alice, 102)
		expect(why(`{NAME}.Price`, alice)).toContain("\n  Invalid x2, last 0.0 s ago")
		onWrite = function()
			sim.Server.Loop.Fire(alice, 1)
		end
		sim.Server.Loop.Fire(alice, 1)
		onWrite = nil
		expect(why(`{NAME}.Loop`, alice)).toContain("\n  Invalid x1, last 0.0 s ago")
		sim.Server.Stock.SetFor(alice, { [1] = 1 })
		local thrower = setmetatable({}, {
			__iter = function()
				error("no list today")
			end,
		})
		sim.Server.Stock.PatchFor(alice, thrower)
		expect(why(`{NAME}.Stock`, alice)).toContain("\n  Invalid x1, last 0.0 s ago")
	end)

	-- Register a define on the server that none of the simulated clients requires.
	local function announce(sim, bundle: any): any
		local record = Harness.Internal.BundleRecord(bundle or Extra)
		Harness.Internal.Runtime.Register(Harness.Server(sim), record)
		sim.Step(2)
		return Harness.Internal.Faces.Build(Harness.Server(sim), record, "Server")
	end

	it("counts every player a FireAll was dropped for, and nobody who is still loading", function()
		local sim, why = live({ Players = 2, Mode = "Integrity", Manual = true })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = Harness.Server(sim)
		local extra = announce(sim)
		sim.Run(31)
		local carol = sim.AddPlayer({ LoadDelay = 5 })
		local member = NAME .. "Extra.Now"
		-- The second send takes the fast path.
		for i = 1, 2 do
			extra.Now.FireAll(i)
			expect(server.Sessions[carol].State).toBe("Connecting")
			expect(sim.Stats().Definitions[member].DroppedByReason).toEqual({ NotRequired = i })
			for _, player in { alice, bob } do
				expect(why(member, player)).toContain(`\n  NotRequired x{i}, last 0.0 s ago`)
			end
			expect(why(member, carol)).toContain(`Signet: {member}: the server dropped nothing for {carol.Name}`)
		end
		sim.RemovePlayer(alice)
		sim.RemovePlayer(bob)
		extra.Now.FireAll(3)
		expect(sim.Stats().Definitions[member].DroppedByReason).toEqual({ NotRequired = 2 })
		expect(server.Sessions[carol].State).toBe("Connecting")
	end)

	it("keeps what they lost when a reload in Studio makes the event one of another kind", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		for i, kind in { Net.ToClient, Net.Duplex } do
			announce(sim, Net.Define(NAME .. "Reload", { Tip = kind(t.U8) })).Tip.Fire(sim.Players[1], 300)
			expect(why(NAME .. "Reload.Tip", sim.Players[1])).toContain(`\n  Invalid x{i}, last 0.0 s ago`)
		end
	end)

	it("takes a bad value sent to everybody for nobody's own, also on the short way", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local host = Harness.Server(sim).Host
		local userId = host.UserId
		host.UserId = function(player)
			assert(host.IsPlayer(player), "a player was expected")
			return userId(player)
		end
		sim.Server.Price.FireAll(1)
		for i = 1, 2 do
			sim.Server.Price.FireAll(101)
			expect(why(NAME .. ".Price", sim.Players[1])).toContain(
				`  Invalid x{i} (not one player's: a send to several, say)`
			)
		end
	end)

	it("asks for nobody's user id when a client sends a bad value, also on the short way", function()
		local sim = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		local client, buy = Harness.Client(sim, alice), sim.As(alice).Buy
		client.Studio = false
		client.Host.UserId = function()
			error("no player was named")
		end
		buy.Fire({ item = 1 })
		expect(Harness.Internal.Runtime.Member(client, Harness.Internal.BundleRecord(Shop).ByPath.Buy).Fast).never.toBeNil()
		buy.Fire({ item = 300 })
		expect(sim.ClientNet(alice).Debug.Why(NAME .. ".Buy")).toContain("\n  Invalid x1, last 0.0 s ago")
	end)

	it("counts every recipient of a list whose copy was dropped, and the send once", function()
		local sim, why = live({ Players = 3, Mode = "Integrity" })
		local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
		for _, player in { alice, bob, carol } do
			sim.ServerNet.Server.Grant(player, NAME .. "Vip")
		end
		sim.Step(3)
		sim.ServerNet.Server.Revoke(alice, NAME .. "Vip")
		sim.ServerNet.Server.Revoke(carol, NAME .. "Vip")
		sim.ServerOf(Vip).Sale.FireList({ alice, bob, carol }, 1)
		sim.ServerOf(Vip).Sale.FireExcept(bob, 2)
		sim.Step()
		local member = NAME .. "Vip.Sale"
		local dropped = sim.Stats().Definitions[member].DroppedByReason
		expect(dropped).toEqual({ NotGranted = 2 })
		for _, player in { alice, carol } do
			expect(why(member, player)).toContain("  NotGranted x2, last 0.")
		end
		expect(has(why(member, bob), "NotGranted")).toBe(false)
		-- Across all players each send counts once and the report keeps
		-- one affected player.
		expect(lines(why(member))[1]).toBe(`Signet: {member}: the last 2 drops`)
		expect(why(member)).toContain("\n  NotGranted x2 (players ")
	end)

	it("counts what was fired to a joining player who has no grant once they are here", function()
		local sim, why = live({ Players = 0, Mode = "Integrity", Defines = { Vip }, Manual = true })
		local alice = sim.AddPlayer({ LoadDelay = 0.3 })
		sim.Step()
		sim.ServerOf(Vip).Sale.Fire(alice, 1)
		sim.ServerOf(Vip).Sale.FireAll(2) -- outside the audience
		sim.Run(1)
		local member = NAME .. "Vip.Sale"
		expect(sim.Stats().Definitions[member].DroppedByReason).toEqual({ NotGranted = 1 })
		expect(why(member, alice)).toContain("  NotGranted x1, last ")
	end)

	it("says where a player stands who gets nothing and loses nothing", function()
		local sim, why = live({ Players = 1, Mode = "Integrity", Defines = { Vip } })
		local alice = sim.Players[1]
		local member = NAME .. "Vip.Sale"
		-- A player outside the audience is skipped without counting a drop.
		sim.ServerOf(Vip).Sale.FireAll(1)
		sim.Step()
		expect(lines(why(member, alice))).toEqual({
			`Signet: {member}: the server dropped nothing for {alice.Name} ({alice.UserId}); what their client drops is recorded there`,
			`  {NAME}Vip is not granted to them now (Net.Server.Grant): nothing of it goes to or comes from them`,
		})
		sim.ServerNet.Server.Grant(alice, NAME .. "Vip")
		sim.Step(3)
		expect(#lines(why(member, alice))).toBe(1)
		expect(why(NAME .. ".Buy", alice)).toContain(
			"\n  nothing on this server takes it yet: it waits for On, Once, Wait or Net.Iter"
		)
		expect(why(NAME .. ".Ask")).toContain("\n  nothing on this server takes it yet: it waits for Handle")
		sim.Server.Buy.On(function() end)
		expect(#lines(why(NAME .. ".Buy", alice))).toBe(1)
		sim.ServerNet.Server.Flag(alice, "test", "Critical")
		sim.Step()
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(true)
		expect(why(NAME .. ".Buy", alice)).toContain("\n  they are quarantined, so what they send is ignored")
	end)

	it("counts whatever takes an event, and asks for nothing where nothing is needed", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		local function waits(member: string): boolean
			return has(why(`{NAME}.{member}`), "nothing on this server takes it yet")
		end
		expect({ waits("Buy"), waits("Ask"), waits("Trap") }).toEqual({ true, true, true })
		task.spawn(function()
			sim.Server.Buy.Wait()
		end)
		expect(waits("Buy")).toBe(false)
		sim.As(alice).Buy.Fire({ item = 1 })
		sim.Step(2)
		-- New records wait for the next Wait.
		expect(waits("Buy")).toBe(true)
		Net.Iter(sim.Server.Buy)
		expect(#lines(why(NAME .. ".Buy"))).toBe(1)
		sim.Server.Ask.Handle(function(_, value)
			return value
		end)
		expect(waits("Ask")).toBe(false)
		-- A decoy has no intended callers.
		sim.ServerNet.Server.MarkDecoy(NAME .. ".Trap")
		expect(waits("Trap")).toBe(false)
		local whyClient = sim.ClientNet(alice).Debug.Why
		expect(whyClient(NAME .. ".Price")).toContain(
			"\n  nothing on this client takes it yet: it waits for On, Once, Wait or Net.Iter"
		)
		expect(whyClient(NAME .. ".Gold")).toBe(`Signet: {NAME}.Gold: no drops recorded`)
	end)

	it("tells an unfinished handshake and a client that has not required the define", function()
		local sim, why = live({ Players = 1, Mode = "Integrity", Manual = true })
		local alice = sim.Players[1]
		expect(why(NAME .. ".Price", alice)).toContain(
			'\n  their handshake is not complete ("Joining"): what is sent to them waits for it'
		)
		for member, effect in
			{
				Spot = '("Joining"): this event does not wait for it and is dropped',
				Gold = '("Joining"): they get the value after it',
				Buy = '("Joining")',
			}
		do
			expect(lines(why(`{NAME}.{member}`, alice))[2]).toBe("  their handshake is not complete " .. effect)
		end
		Harness.Session(sim, alice)._Refused = "Version"
		expect(why(NAME .. ".Price", alice)).toContain('("Joining", their last Hello was refused (Version)): what is ')
		sim.Run(2)
		expect(#lines(why(NAME .. ".Price", alice))).toBe(1)
		local extra = announce(sim)
		for member, effect in
			{
				Tip = ": what is sent to them waits up to 30 s for that",
				Shot = ": what is sent to them waits up to 30 s for that",
				Aim = ": this event does not wait for that and is dropped",
				Rank = ": they get the value after that",
				Ask = "",
			}
		do
			expect(lines(why(`{NAME}Extra.{member}`, alice))[2]).toBe(
				`  their client has not required {NAME}Extra yet{effect}`
			)
		end
		for member, lost in { Shot = {}, Aim = { PreHandshake = 1 } } do
			extra[member].Fire(alice, 1)
			expect(sim.Stats().Definitions[`{NAME}Extra.{member}`].DroppedByReason).toEqual(lost)
		end
		sim.Run(31)
		extra.Tip.Fire(alice, 1)
		local late = lines(why(NAME .. "Extra.Tip", alice))
		expect(late[2]).toContain("  NotRequired x1, last 0.0 s ago")
		expect(late[3]).toBe(
			`  their client did not require {NAME}Extra within 30 s: nothing of it goes to them until it does`
		)
	end)

	it("tells another version of a define from a missing one, and nothing while what waited goes out", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice, server = sim.Players[1], Harness.Server(sim)
		local ds = Harness.Internal.Runtime.Member(server, Harness.Internal.BundleRecord(Shop).ByPath.Price).Define
		local session = Harness.Session(sim, alice)
		Harness.PlayerState(sim, alice).Holds[ds] = { Records = nil }
		expect(#lines(why(NAME .. ".Price", alice))).toBe(1)
		Harness.PlayerState(sim, alice).Holds[ds] = nil
		session.Acks[session.SlotOf[ds]], session.NotRequired[ds] = 1, true
		expect(lines(why(NAME .. ".Price", alice))[2]).toBe(
			`  their client runs another version of {NAME}: see the SCHEMA_MISMATCH log`
		)
	end)

	it("does not say that an event waits which does not, and leaves the byte rates of StatsFor alone", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Run(1.2)
		local ps = Harness.PlayerState(sim, alice)
		local meter = ps.MeterAt
		sim.As(alice).Aim.Fire(1)
		sim.Step(2)
		local text = lines(why(NAME .. ".Aim", alice))
		expect(text[2]).toContain("  PreListener x1, last 0.")
		expect(text[2]).toContain("could not wait for one")
		expect(text[3]).toBe(
			"  nothing on this server takes it, so it is lost: connect it with On, Once, Wait or Net.Iter"
		)
		sim.Server.Buy.On(function() end):Disconnect()
		expect(lines(why(NAME .. ".Buy", alice))[2]).toBe(
			"  nothing on this server takes it, so it is lost: connect it with On, Once, Wait or Net.Iter"
		)
		expect(ps.MeterAt).toBe(meter)
	end)

	it("forgets a player who left", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		sim.Server.Price.Fire(alice, 101)
		sim.Step()
		sim.RemovePlayer(alice)
		sim.Step()
		expect(why(NAME .. ".Price", alice)).toBe(
			`Signet: {NAME}.Price: {alice.Name} ({alice.UserId}) is not in this server`
		)
	end)

	it("refuses a player on a client and anything else that is not a Player", function()
		local sim, why = live({ Players = 1, Mode = "Integrity" })
		local alice = sim.Players[1]
		expect(function()
			sim.ClientNet(alice).Debug.Why(NAME .. ".Buy", alice)
		end).toThrow("Signet: Net.Debug.Why: a client knows only what it dropped itself: leave the player out")
		expect(function()
			why(NAME .. ".Buy", "alice")
		end).toThrow("Signet: Net.Debug.Why expects a Player, got string alice")
		expect(sim.ClientNet(alice).Debug.Why(NAME .. ".Buy")).toBe(`Signet: {NAME}.Buy: no drops recorded`)
	end)
end)
