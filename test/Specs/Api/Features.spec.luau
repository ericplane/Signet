--!nonstrict
-- A fake runtime drives the checks for Stats, Use, Groups, Near and Time.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Stats = require(Signet.Features.Stats)
local Use = require(Signet.Features.Use)
local Groups = require(Signet.Features.Groups)
local Near = require(Signet.Features.Near)
local Api = require(Signet.Api)
local Log = require(Signet.Features.Log)
local Options = require(Signet.Schema.Options)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local function messageOf(fn)
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

beforeEach(function()
	Log.Reset()
	TestHost.SetEcho(false)
end)

afterEach(function()
	Log.Reset()
	TestHost.SetEcho(true)
end)

describe("Features/Stats", function()
	it("pre-populates every security key, split per lane and class", function()
		local rt = Fakes.Runtime()
		local security = rt.Stats.Security
		expect(security.FramesIn).toBe(0)
		expect(security.Quarantines).toBe(0)
		expect(security.DecoyKeys).toBe(0)
		for _, lane in Const.Lanes do
			expect(security[`GateDrops.{lane}`]).toBe(0)
			expect(security[`MacFailures.{lane}`]).toBe(0)
			expect(rt.Stats.Lanes[lane].FramesIn).toBe(0)
		end
		for _, class in { "Structural", "Budget", "Value", "Race", "Policy" } do
			expect(security[`DecodeFailures.{class}`]).toBe(0)
		end
		expect(security.GateDrops).toBeNil()
	end)

	it("builds member stats with every drop and rpc field", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		for _, field in Const.DroppedFields do
			expect(ms.Stats.Dropped[field]).toBe(0)
		end
		for _, field in Const.RpcFields do
			expect(ms.Stats.Rpc[field]).toBe(0)
		end
		expect(rt.Stats.Members["Fake.Hit"]).toBe(ms.Stats)
	end)

	it("counts drops by field and keeps a 32-record Why ring without the Player", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local player = Fakes.Player(7)
		rt.FrameNow = 3
		Stats.Drop(rt, ms, Const.Drop.RateLocal, player)
		Stats.Drop(rt, ms, Const.Drop.Rate)
		expect(ms.Stats.Dropped.Rate).toBe(2)
		local byReason = Stats.Snapshot(rt).Definitions["Fake.Hit"].DroppedByReason
		expect(byReason).toEqual({ [Const.Drop.RateLocal] = 1, [Const.Drop.Rate] = 1 })
		byReason[Const.Drop.Rate] = 99
		expect(Stats.Snapshot(rt).Definitions["Fake.Hit"].DroppedByReason[Const.Drop.Rate]).toBe(1)
		expect(ms.Stats.Why[1].Reason).toBe("RateLocal")
		expect(ms.Stats.Why[1].UserId).toBe(7)
		expect(ms.Stats.Why[1].At).toBe(3)
		expect(ms.Stats.Why[1].Player).toBeNil()
		for _ = 1, 40 do
			Stats.Drop(rt, ms, Const.Drop.Guard)
		end
		expect(#ms.Stats.Why).toBe(32)
		expect(ms.Stats.Dropped.Guard).toBe(40)
		Stats.Drop(rt, nil, Const.Drop.Quarantined)
	end)

	it("snapshots nested security counters, definitions and percentiles", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		ms.Stats.Sent = 4
		Stats.Count(rt, "GateDrops.R")
		Stats.Count(rt, "GateDrops.R", 2)
		Stats.Count(rt, "Replays")
		for value = 1, 100 do
			Stats.Sample(rt, "FlushMs", value)
		end
		local snapshot = Stats.Snapshot(rt)
		expect(snapshot.Realm).toBe("Server")
		expect(snapshot.Security.GateDrops.R).toBe(3)
		expect(snapshot.Security.GateDrops.U).toBe(0)
		expect(snapshot.Security.Replays).toBe(1)
		expect(snapshot.Security.DecodeFailures.Race).toBe(0)
		expect(snapshot.Definitions["Fake.Hit"].Sent).toBe(4)
		expect(snapshot.Definitions["Fake.Hit"].Dropped.Rate).toBe(0)
		expect(snapshot.Definitions["Fake.Hit"].DroppedByReason).toEqual({})
		expect(snapshot.Frames.FlushP50).toBe(50)
		expect(snapshot.Frames.FlushP99).toBe(99)
		expect(snapshot.Frames.DecodeP50).toBe(0)
		-- Changing a nested counter in the snapshot must leave the live counter alone.
		snapshot.Definitions["Fake.Hit"].Dropped.Rate = 99
		expect(ms.Stats.Dropped.Rate).toBe(0)
	end)

	it("builds PlayerStats from PlayerState and ServerSession fields", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local player = Fakes.Player(1)
		local hold = Fakes.Stream()
		hold.Count, hold.Head = 3, 2
		rt.PlayerStates[player] = {
			ScoreHigh = 8,
			ScoreLow = 2,
			Strikes = { Range = 1 },
			Quarantined = false,
			Memory = 100,
			RpcInFlight = 1,
			Zombies = 0,
			SuspendedListeners = 0,
			Rekeys = 1,
			InboundLost = 0,
			StartupDropped = 2,
			Drops = { [ms.FullName] = { "Rate", 5, 0, "StartupOverflow", 2, 0 } },
			PreListenerCount = 4,
			IterCount = 5,
			Inbound = { Count = 6 },
			Holds = { [{}] = { Records = hold } },
			BytesIn = 2000,
			BytesOut = 4000,
			MeterAt = 0,
			MeterIn = 0,
			MeterOut = 0,
		}
		local rel = Fakes.Stream()
		rel.Count, rel.Head = 10, 4
		rt.Sessions[player] = {
			DrainComplete = false,
			Rel = rel,
			BacklogBytes = 512,
			State = "Connecting",
			_Hellos = 2,
			_Refused = "Cooldown",
		}
		rt._Clock.Now = 2
		local stats = Stats.PlayerSnapshot(rt, player)
		expect(stats.Score).toBe(10)
		expect(stats.Strikes.Range).toBe(1)
		expect(stats.Queues.Startup).toBe(7)
		expect(stats.Queues.Hold).toBe(2)
		expect(stats.Queues.PreListener).toBe(4)
		expect(stats.Queues.Iter).toBe(5)
		expect(stats.Queues.InboundBacklog).toBe(6)
		expect(stats.Queues.BacklogBytes).toBe(512)
		expect(stats.BytesInPerSecond).toBe(1000)
		expect(stats.BytesOutPerSecond).toBe(2000)
		expect(stats.StartupDroppedByDefinition["Fake.Hit"]).toBe(2)
		expect({ stats.Session, stats.Hellos, stats.LastRefusal }).toEqual({ "Joining", 2, "Cooldown" })
		-- The meter starts a new window, so the next read measures from t = 2.
		expect(rt.PlayerStates[player].MeterAt).toBe(2)
		local again = Stats.PlayerSnapshot(rt, player)
		expect(again.BytesInPerSecond).toBe(1000)
		expect(again.BytesOutPerSecond).toBe(2000)
		rt.PlayerStates[player].BytesIn = 2600
		rt._Clock.Now = 3.5
		expect(Stats.PlayerSnapshot(rt, player).BytesInPerSecond).toBe(400)
	end)

	it("reports zeros for a player without state", function()
		local stats = Stats.PlayerSnapshot(Fakes.Runtime(), Fakes.Player(9))
		expect(stats.Score).toBe(0)
		expect(stats.Quarantined).toBe(false)
		expect(stats.Queues.Startup).toBe(0)
	end)
end)

describe("Features/Use", function()
	it("costs one field read when nothing is registered", function()
		local rt = Fakes.Runtime()
		expect(Use.Active(rt)).toBe(false)
		Use.Add(rt, { Name = "A", Inbound = function() end })
		expect(Use.Active(rt)).toBe(true)
	end)

	it("returns a connection that removes its own registration only", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local player = Fakes.Player(1)
		local calls = {}
		local function hook(name)
			return function()
				table.insert(calls, name)
				return true
			end
		end
		local first = Use.Add(rt, { Name = "A", Inbound = hook("A1") })
		local other = Use.Add(rt, { Name = "B", Outbound = hook("B") })
		expect((rt :: any)._UseOutbound).toBe(true)
		local second = Use.Add(rt, { Name = "A", Inbound = hook("A2") })
		first:Disconnect()
		Use.Inbound(rt, ms, player, 1, { 1 }, 1, 1)
		expect(calls).toEqual({ "A2" })
		other:Disconnect()
		expect({ Use.Active(rt), (rt :: any)._UseOutbound }).toEqual({ true, false })
		second:Disconnect()
		expect(Use.Active(rt)).toBe(false)
		expect(Use.Inbound(rt, ms, player, 1, { 1 }, 1, 1)).toBe(true)
		expect(calls).toEqual({ "A2" })
	end)

	it("vetoes on exactly false and passes the reused context", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local seen = {}
		Use.Add(rt, {
			Name = "Spy",
			Inbound = function(context, data)
				table.insert(seen, { context.Event, context.Direction, context.Bytes, data })
				return nil
			end,
		})
		Use.Add(rt, {
			Name = "Veto",
			Inbound = function(_, data)
				return data ~= "bad"
			end,
		})
		local player = Fakes.Player(1)
		expect(Use.Inbound(rt, ms, player, 12, { "good" }, 1, 1)).toBe(true)
		expect(Use.Inbound(rt, ms, player, 3, { "bad" }, 1, 1)).toBe(false)
		expect(seen[1][1]).toBe("Fake.Hit")
		expect(seen[1][2]).toBe("In")
		expect(seen[1][3]).toBe(12)
		expect(seen[2][4]).toBe("bad")
		expect(Use.Outbound(rt, ms, nil, 1, "x")).toBe(true)
	end)

	it("spreads tuple payloads after the context", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Move" })
		local args
		Use.Add(rt, {
			Name = "Tuple",
			Outbound = function(_, ...)
				args = { ... }
			end,
		})
		Use.Outbound(rt, ms, nil, 9, 1, 2, 3)
		expect(args).toEqual({ 1, 2, 3 })
	end)

	it("treats an erroring hook as no veto and logs LISTENER_ERROR", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record)
		end)
		Use.Add(rt, {
			Name = "Broken",
			Inbound = function()
				error("nope")
			end,
		})
		expect(Use.Inbound(rt, ms, nil, 1, { 1 }, 1, 1)).toBe(true)
		expect(logs[1].Code).toBe("LISTENER_ERROR")
		expect(logs[1].Message).toContain("Net.Use middleware 'Broken' failed on Fake.Hit")
	end)

	it("reports thrown objects without invoking their tostring metamethod", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		local calls = 0
		local thrown = setmetatable({}, {
			__tostring = function()
				calls += 1
				return "user side effect"
			end,
		})
		Use.Add(rt, {
			Name = "ObjectError",
			Inbound = function()
				error(thrown)
			end,
			Outbound = function()
				error(thrown)
			end,
		})
		expect(Use.Inbound(rt, ms, nil, 1, { 1 }, 1, 1)).toBe(true)
		expect(Use.Outbound(rt, ms, nil, 1, 1)).toBe(true)
		expect(calls).toBe(0)
	end)

	it("replaces a middleware registered under the same name", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Hit" })
		Use.Add(rt, {
			Name = "Rule",
			Inbound = function()
				return false
			end,
		})
		Use.Add(rt, {
			Name = "Rule",
			Inbound = function()
				return true
			end,
		})
		expect(Use.Inbound(rt, ms, nil, 1, { 1 }, 1, 1)).toBe(true)
		expect(#rt.Use.Hooks).toBe(1)
	end)

	it("gives a nested run its own context", function()
		local rt = Fakes.Runtime()
		local _, outer = Fakes.Member(rt, { Path = "Outer" })
		local _, inner = Fakes.Member(rt, { Path = "Inner" })
		local events = {}
		Use.Add(rt, {
			Name = "Nest",
			Outbound = function(context)
				if context.Event == "Fake.Outer" then
					Use.Outbound(rt, inner, nil, 1, 0)
				end
				table.insert(events, context.Event)
			end,
		})
		Use.Outbound(rt, outer, nil, 1, 0)
		expect(events).toEqual({ "Fake.Inner", "Fake.Outer" })
	end)

	it("validates middleware tables", function()
		local rt = Fakes.Runtime()
		expect(messageOf(function()
			Use.Add(rt, { name = "x", Inbound = function() end })
		end)).toContain("unknown middleware key 'name' (did you mean 'Name'?")
		expect(messageOf(function()
			Use.Add(rt, { Name = "x" })
		end)).toContain("has neither Inbound nor Outbound")
		expect(messageOf(function()
			Use.Add(rt, { Name = "x", Inbound = 5 })
		end)).toContain("x.Inbound must be a function")
		expect(messageOf(function()
			Use.Add(rt, "nope")
		end)).toContain("Net.Use expects { Name, Inbound?, Outbound? }")
	end)
end)

describe("Features/Groups", function()
	local rt, alice, bob
	beforeEach(function()
		alice, bob = Fakes.Player(1), Fakes.Player(2)
		rt = Fakes.Runtime({ Players = { alice, bob } })
	end)

	it("returns the same group for the same name", function()
		local lobby = Groups.Get(rt, "Lobby")
		expect(Groups.Get(rt, "Lobby")).toBe(lobby)
		expect(lobby.Name).toBe("Lobby")
		expect(Groups.IsGroup(lobby)).toBe(true)
		expect(Groups.IsGroup({})).toBe(false)
	end)

	it("a callback that raises is reported and the others still run", function()
		local lobby = Groups.Get(rt, "Lobby")
		local ran, lines = {}, {}
		local listen = Log.OnLog(function(entry)
			table.insert(lines, entry.Message)
		end)
		Groups.OnChanged(lobby, function()
			error("changed", 0)
		end)
		Groups.OnChanged(lobby, function(_, added)
			table.insert(ran, `changed {added}`)
		end)
		lobby:OnAdded(function()
			error("added", 0)
		end)
		lobby:OnAdded(function()
			table.insert(ran, "added")
		end)
		lobby:Remove(alice) -- alice is already absent
		expect(ran).toEqual({})
		lobby:Add(alice)
		listen:Disconnect()
		table.sort(ran)
		expect(ran).toEqual({ "added", "changed true" })
		expect(lines[1]).toBe("Signet: group 'Lobby' change listener failed: changed")
		expect(lobby:Count()).toBe(1)
	end)

	it("every method called with '.' names the right call", function()
		local lobby = Groups.Get(rt, "Lobby")
		for _, method in { "Add", "Remove", "Has", "Players", "Count", "OnAdded", "OnRemoved", "Clear", "Destroy" } do
			local ok, err = pcall((lobby :: any)[method], alice)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain(`Signet: Group.{method}: call it with ':' (group:{method}(`)
		end
	end)

	it("shows only Name and the Types.Group methods; every other field is private", function()
		local lobby = Groups.Get(rt, "Lobby")
		lobby:Add(alice)
		lobby:Players()
		local public = {}
		for key in lobby do
			if string.sub(key, 1, 1) ~= "_" then
				table.insert(public, key)
			end
		end
		expect(public).toEqual({ "Name" })
		expect(lobby.Runtime).toBeNil()
		for _, method in { "Add", "Remove", "Has", "Players", "Count", "OnAdded", "OnRemoved", "Clear", "Destroy" } do
			expect(type(lobby[method])).toBe("function")
		end
	end)

	it("adds, removes and lists members with colon methods", function()
		local lobby = Groups.Get(rt, "Lobby")
		lobby:Add(alice)
		lobby:Add(alice)
		lobby:Add(bob)
		expect(lobby:Has(alice)).toBe(true)
		expect(#lobby:Players()).toBe(2)
		lobby:Remove(alice)
		expect(lobby:Has(alice)).toBe(false)
		expect(lobby:Players()).toEqual({ bob })
		lobby:Clear()
		expect(#lobby:Players()).toBe(0)
	end)

	it("counts its members and calls OnAdded and OnRemoved, a player leaving the game included", function()
		local lobby = Groups.Get(rt, "Lobby")
		local log = {}
		local added = lobby:OnAdded(function(player)
			table.insert(log, `+{player.UserId}`)
		end)
		lobby:OnRemoved(function(player)
			table.insert(log, `-{player.UserId}:{lobby:Count()}`)
		end)
		lobby:Add(alice)
		lobby:Add(alice)
		lobby:Add(bob)
		expect(lobby:Count()).toBe(2)
		lobby:Remove(alice)
		Groups.PlayerRemoving(rt, bob)
		expect(lobby:Count()).toBe(0)
		added:Disconnect()
		lobby:Add(alice)
		lobby:Destroy()
		expect(log).toEqual({ "+1", "+2", "-1:1", "-2:0", "-1:0" })
		expect(messageOf(function()
			Groups.Get(rt, "Other"):OnAdded(5)
		end)).toContain("Other:OnAdded expects a function, got number 5")
	end)

	it("ignores players who left and rejects non-players", function()
		local lobby = Groups.Get(rt, "Lobby")
		local ghost = Fakes.Player(3)
		ghost.Parent = nil
		lobby:Add(ghost)
		expect(lobby:Has(ghost)).toBe(false)
		expect(messageOf(function()
			lobby:Add("bob")
		end)).toContain('Lobby:Add expects a Player, got "bob"')
	end)

	it("catches dot calls", function()
		local lobby = Groups.Get(rt, "Lobby")
		expect(messageOf(function()
			lobby.Add(alice)
		end)).toContain("Group.Add: call it with ':'")
	end)

	it("indexes players' groups and notifies listeners", function()
		local lobby = Groups.Get(rt, "Lobby")
		local red = Groups.Get(rt, "Red")
		local changes = {}
		local disconnect = Groups.OnChanged(lobby, function(player, added)
			table.insert(changes, { player.UserId, added })
		end)
		lobby:Add(alice)
		red:Add(alice)
		expect(#Groups.Of(rt, alice)).toBe(2)
		expect(#Groups.Of(rt, bob)).toBe(0)
		lobby:Remove(alice)
		disconnect()
		lobby:Add(alice)
		expect(changes).toEqual({ { 1, true }, { 1, false } })
	end)

	it("removes a leaving player from every group", function()
		local lobby = Groups.Get(rt, "Lobby")
		local red = Groups.Get(rt, "Red")
		lobby:Add(alice)
		red:Add(alice)
		Groups.PlayerRemoving(rt, alice)
		expect(lobby:Has(alice)).toBe(false)
		expect(red:Has(alice)).toBe(false)
		expect(rt.Groups.Of[alice]).toBeNil()
	end)

	it("throws on a destroyed group and hands out a fresh one by name", function()
		local lobby = Groups.Get(rt, "Lobby")
		lobby:Add(alice)
		lobby:Destroy()
		lobby:Destroy()
		expect(messageOf(function()
			lobby:Add(bob)
		end)).toContain("Signet: group 'Lobby' was destroyed")
		expect(Groups.Members(lobby)).toEqual({})
		expect(rt.Groups.Of[alice]).toBeNil()
		expect(Groups.Get(rt, "Lobby")).never.toBe(lobby)
	end)

	it("validates the name", function()
		expect(messageOf(function()
			Groups.Get(rt, "")
		end)).toContain('Net.Group expects a non-empty name, got ""')
		expect(messageOf(function()
			Groups.Get(rt, nil)
		end)).toBe("Signet: Net.Group expects a non-empty name, got nil")
		expect(messageOf(function()
			Groups.Get(rt, 5)
		end)).toBe("Signet: Net.Group expects a non-empty name, got number 5")
	end)
end)

describe("Features/Near and realm clock helpers", function()
	it("filters by squared distance with one position lookup per player per frame", function()
		local alice, bob, carl = Fakes.Player(1), Fakes.Player(2), Fakes.Player(3)
		alice.Position = Vector3.new(1, 0, 0)
		bob.Position = Vector3.new(10, 0, 0)
		local rt = Fakes.Runtime({ Players = { alice, bob, carl } })
		local lookups = 0
		local root = rt.Host.RootPosition
		rt.Host.RootPosition = function(player)
			lookups += 1
			return root(player)
		end
		local near = Near.Predicate(rt, Vector3.new(0, 0, 0), 5)
		expect(near(alice)).toBe(true)
		expect(near(bob)).toBe(false)
		expect(near(carl)).toBe(false)
		expect(Near.Predicate(rt, Vector3.new(10, 0, 0), 1)(bob)).toBe(true)
		expect(lookups).toBe(3)
		expect(Near.Predicate(rt, Vector3.new(0, 0, 0), 5, alice)(alice)).toBe(false)
		rt.Frame += 1
		near(alice)
		expect(lookups).toBe(4)
	end)

	it("prefers Config.Server.PlayerPosition and survives it throwing", function()
		local alice = Fakes.Player(1)
		local rt = Fakes.Runtime({ Players = { alice } })
		rt.Config = Options.Config({
			Server = {
				PlayerPosition = function(player)
					if player.UserId == 1 then
						error("no character")
					end
					return Vector3.new(0, 0, 0)
				end,
			},
		})
		expect(Near.Predicate(rt, Vector3.new(0, 0, 0), 100)(alice)).toBe(false)
		Near.PlayerRemoving(rt, alice)
		expect(rt.Near.Positions[alice]).toBeNil()
	end)

	it("reads the clock and ping seams", function()
		local rt = Fakes.Runtime()
		expect(Api.Realm.Now(rt)).toBe(1000)
		local player = Fakes.Player(1)
		player.Ping = 0.25
		expect(Api.Realm.Ping(rt, player)).toBe(0.25)
		expect(Api.Realm.Ping(rt, nil)).toBe(0)
		local client = Fakes.Runtime({ Realm = "Client" })
		expect(Api.Realm.Ping(client, player)).toBe(0.05)
	end)
end)
