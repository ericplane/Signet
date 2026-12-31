--!nonstrict
-- A fake codec lets the spec check value precedence, coalescing, installation, engine
-- reads and OnInvalid.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Values = require(Signet.Features.Values)
local Groups = require(Signet.Features.Groups)
local Writer = require(Signet.Codec.Writer)
local Log = require(Signet.Features.Log)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local function decode(record)
	expect(record.N).toBe(8)
	return buffer.readf64(record.Buf, 0)
end

local function pending(rt, player)
	local n, out = Values.Collect(rt, player)
	local names = {}
	for i = 1, n do
		names[i] = out[i].FullName
	end
	return names
end

local rt, alice, bob, ds
local function newValue(path, fields)
	local spec = { Path = path, Kind = "Value", Codec = Fakes.NumberCodec(100), Default = 0, DefineState = ds }
	for key, item in fields or {} do
		spec[key] = item
	end
	local _, ms = Fakes.Member(rt, spec)
	Values.Register(rt, ms)
	return ms
end

beforeEach(function()
	Log.Reset()
	TestHost.SetEcho(false)
	Fakes.Patch(Writer, "NewStream", function(cap)
		return Fakes.Stream(cap)
	end)
	alice, bob = Fakes.Player(1), Fakes.Player(2)
	rt = Fakes.Runtime({ Players = { alice, bob } })
	ds = { Mismatch = false }
end)

afterEach(function()
	Fakes.RestoreAll()
	Log.Reset()
	TestHost.SetEcho(true)
end)

describe("server values", function()
	it("registers distinct values without a name scan and replaces or drops an old value by identity", function()
		local first = newValue("First")
		local name, inspected = first.FullName, 0
		first.FullName = nil
		setmetatable(first, {
			__index = function(_, key)
				if key == "FullName" then
					inspected += 1
					return name
				end
				return nil
			end,
		})
		local second = newValue("Second")
		setmetatable(first, nil)
		first.FullName = name
		local secondFirst = newValue("First")
		Values.MarkPlayer(rt, alice)
		expect(pending(rt, alice)).toEqual({ "Fake.Second", "Fake.First" })
		Values.DropMember(rt, first)
		expect(pending(rt, alice)).toEqual({ "Fake.Second", "Fake.First" })
		Values.DropMember(rt, secondFirst)
		expect(pending(rt, alice)).toEqual({ "Fake.Second" })
		Values.Sent(rt, second, alice)
		newValue("First")
		Values.MarkPlayer(rt, alice)
		expect(pending(rt, alice)).toEqual({ "Fake.Second", "Fake.First" })
		expect(inspected).toBe(0)
	end)

	it("gives a player's pending values in registration order, however many there are", function()
		local all, names = {}, {}
		for i = 1, 20 do
			all[i] = newValue(`V{i}`)
			names[i] = `Fake.V{i}`
		end
		Values.MarkPlayer(rt, alice)
		expect(pending(rt, alice)).toEqual(names)
		for _, ms in all do
			Values.Sent(rt, ms, alice)
		end
		expect(pending(rt, alice)).toEqual({})
		for _, i in { 19, 3, 11, 7, 2 } do
			Values.Set(rt, all[i], i)
		end
		expect(pending(rt, alice)).toEqual({ "Fake.V2", "Fake.V3", "Fake.V7", "Fake.V11", "Fake.V19" })
	end)

	it("starts at the default and encodes it at Register", function()
		local lives = newValue("Lives", { Default = 3 })
		expect(Values.Get(rt, lives)).toBe(3)
		expect(Values.GetFor(rt, lives, alice)).toBe(3)
		expect(decode(Values.Encoded(rt, lives, alice))).toBe(3)
		expect(Values.AnyDirty(rt)).toBe(false)
	end)

	it("sends nothing to a player before MarkPlayer installs the values", function()
		local lives = newValue("Lives")
		Values.Set(rt, lives, 5)
		expect(Values.AnyDirty(rt)).toBe(false)
		Values.MarkPlayer(rt, alice)
		expect(Values.AnyDirty(rt)).toBe(true)
		expect(pending(rt, alice)).toEqual({ "Fake.Lives" })
		expect(pending(rt, bob)).toEqual({})
		expect(decode(Values.Encoded(rt, lives, alice))).toBe(5)
		Values.Sent(rt, lives, alice)
		expect(Values.AnyDirty(rt)).toBe(false)
	end)

	it("clearing an override nobody set sends nothing", function()
		local lives = newValue("Lives")
		local team = Groups.Get(rt, "Team")
		team:Add(alice)
		Values.MarkPlayer(rt, alice)
		Values.Sent(rt, lives, alice)
		Values.ClearFor(rt, lives, alice)
		Values.ClearForGroup(rt, lives, team)
		expect(Values.AnyDirty(rt)).toBe(false)
	end)

	it("coalesces a burst of Sets into one pending record per player", function()
		local lives = newValue("Lives")
		Values.MarkPlayer(rt, alice)
		Values.MarkPlayer(rt, bob)
		Values.Sent(rt, lives, alice)
		Values.Sent(rt, lives, bob)
		for n = 1, 10 do
			Values.Set(rt, lives, n)
		end
		expect(pending(rt, alice)).toEqual({ "Fake.Lives" })
		expect(rt.Values.PendingN).toBe(2)
		expect(decode(Values.Encoded(rt, lives, bob))).toBe(10)
		expect(lives.Stats.Sent).toBe(10)
	end)

	it("reuses a player's emptied pending set (no table per player per frame)", function()
		local lives = newValue("Lives")
		Values.MarkPlayer(rt, alice)
		local set = rt.Values.Pending[alice]
		expect(set).never.toBeNil()
		for n = 1, 3 do
			Values.Sent(rt, lives, alice)
			expect(rt.Values.Pending[alice]).toBe(set)
			expect(pending(rt, alice)).toEqual({})
			expect(Values.AnyDirty(rt)).toBe(false)
			Values.Set(rt, lives, n)
			expect(rt.Values.Pending[alice]).toBe(set)
			expect(pending(rt, alice)).toEqual({ "Fake.Lives" })
		end
		Values.PlayerRemoving(rt, alice)
		expect(rt.Values.Pending[alice]).toBeNil()
	end)

	it("applies player > group (most recent) > everyone precedence", function()
		local lives = newValue("Lives")
		local red = Groups.Get(rt, "Red")
		local blue = Groups.Get(rt, "Blue")
		red:Add(alice)
		blue:Add(alice)
		Values.Set(rt, lives, 1)
		expect(Values.SetForGroup(rt, lives, red, 2)).toBeNil()
		expect(Values.GetFor(rt, lives, alice)).toBe(2)
		Values.SetForGroup(rt, lives, blue, 3)
		expect(Values.GetFor(rt, lives, alice)).toBe(3)
		Values.SetFor(rt, lives, alice, 4)
		expect(Values.GetFor(rt, lives, alice)).toBe(4)
		expect(decode(Values.Encoded(rt, lives, alice))).toBe(4)
		Values.ClearFor(rt, lives, alice)
		expect(Values.GetFor(rt, lives, alice)).toBe(3)
		Values.ClearForGroup(rt, lives, blue)
		expect(Values.GetFor(rt, lives, alice)).toBe(2)
		expect(Values.GetFor(rt, lives, bob)).toBe(1)
		expect(Values.Get(rt, lives)).toBe(1)
	end)

	it("does not resend the everyone value to players with an override", function()
		local lives = newValue("Lives")
		Values.MarkPlayer(rt, alice)
		Values.MarkPlayer(rt, bob)
		Values.SetFor(rt, lives, alice, 9)
		Values.Sent(rt, lives, alice)
		Values.Sent(rt, lives, bob)
		Values.Set(rt, lives, 7)
		expect(pending(rt, alice)).toEqual({})
		expect(pending(rt, bob)).toEqual({ "Fake.Lives" })
	end)

	it("follows group membership changes for installed players", function()
		local lives = newValue("Lives")
		local red = Groups.Get(rt, "Red")
		Values.MarkPlayer(rt, alice)
		Values.Sent(rt, lives, alice)
		Values.SetForGroup(rt, lives, red, 6)
		expect(pending(rt, alice)).toEqual({})
		red:Add(alice)
		expect(pending(rt, alice)).toEqual({ "Fake.Lives" })
		expect(decode(Values.Encoded(rt, lives, alice))).toBe(6)
		Values.Sent(rt, lives, alice)
		red:Remove(alice)
		expect(pending(rt, alice)).toEqual({ "Fake.Lives" })
		expect(decode(Values.Encoded(rt, lives, alice))).toBe(0)
		Values.Sent(rt, lives, alice)
		red:Add(alice)
		red:Destroy()
		expect(Values.GetFor(rt, lives, alice)).toBe(0)
		Values.SetForGroup(rt, lives, Groups.Get(rt, "Other"), 1)
		expect(lives.Value.PerGroup[red]).toBeNil()
	end)

	it("an everyone Set leaves players under a group value clean when no player has one", function()
		local lives = newValue("Lives")
		local red = Groups.Get(rt, "Red")
		Values.MarkPlayer(rt, alice)
		Values.MarkPlayer(rt, bob)
		red:Add(alice)
		Values.SetForGroup(rt, lives, red, 6)
		Values.Sent(rt, lives, alice)
		Values.Sent(rt, lives, bob)
		Values.Set(rt, lives, 3)
		expect(pending(rt, alice)).toEqual({})
		expect(pending(rt, bob)).toEqual({ "Fake.Lives" })
		expect(decode(Values.Encoded(rt, lives, bob))).toBe(3)
	end)

	it("installs one define's values on its first DEFINE_ACK only", function()
		local other = { Mismatch = false }
		local lives = newValue("Lives")
		local round = newValue("Round", { DefineState = other })
		Values.MarkPlayer(rt, alice, other)
		expect(pending(rt, alice)).toEqual({ "Fake.Round" })
		Values.Set(rt, lives, 2)
		expect(pending(rt, alice)).toEqual({ "Fake.Round" })
		expect(round).never.toBeNil()
	end)

	it("collects a full snapshot in order with bounded comparisons", function()
		local want, inspected = {}, 0
		for i = 1, 64 do
			local ms = newValue("Sorted" .. i)
			want[i] = ms.FullName
			local index = ms.Value._Index
			ms.Value._Index = nil
			setmetatable(ms.Value, {
				__index = function(_, k)
					if k == "_Index" then
						inspected += 1
						return index
					end
					return nil
				end,
			})
		end
		Values.MarkPlayer(rt, alice)
		inspected = 0
		expect(pending(rt, alice)).toEqual(want)
		expect(inspected < 64).toBe(true)
	end)

	it("installs the values of a small define without visiting unrelated values", function()
		local other = { Mismatch = false }
		local lives = newValue("Lives")
		local round = newValue("Round", { DefineState = other })
		other.Members = { round }
		local scanned = 0
		rt.Values.Members[1] = setmetatable({}, {
			__index = function(_, key)
				scanned += 1
				return lives[key]
			end,
		})
		Values.MarkPlayer(rt, alice, other)
		rt.Values.Members[1] = lives
		expect(pending(rt, alice)).toEqual({ "Fake.Round" })
		expect(scanned).toBe(0)
	end)

	it("lists pending values in registration order", function()
		local b = newValue("B")
		local a = newValue("A")
		Values.MarkPlayer(rt, alice)
		expect(pending(rt, alice)).toEqual({ "Fake.B", "Fake.A" })
		expect(a).never.toBeNil()
		expect(b).never.toBeNil()
	end)

	it("returns the explained error under OnInvalid Error and keeps the old value", function()
		local lives = newValue("Lives", { OnInvalid = "Error" })
		Values.Set(rt, lives, 5)
		expect(Values.Set(rt, lives, 500)).toBe(
			"Signet: Fake.Lives.Set: data: expected integer 0..100 (t.Int), got 500"
		)
		expect(Values.Get(rt, lives)).toBe(5)
		expect(decode(Values.Encoded(rt, lives, alice))).toBe(5)
		expect(Values.SetFor(rt, lives, alice, nil)).toContain("Signet: Fake.Lives.SetFor: ")
	end)

	it("drops, counts and logs once per second under OnInvalid Drop", function()
		rt.Studio = false
		local lives = newValue("Lives")
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record)
		end)
		expect(Values.Set(rt, lives, -1)).toBeNil()
		expect(Values.Set(rt, lives, -2)).toBeNil()
		expect(lives.Stats.Dropped.Invalid).toBe(2)
		expect(#logs).toBe(1)
		expect(logs[1].Code).toBe("SEND_INVALID")
		expect(logs[1].Message).toBe("Signet: Fake.Lives.Set: data: expected integer 0..100 (t.Int)")
		expect(Values.Get(rt, lives)).toBe(0)
	end)

	it("rejects groups of another runtime or destroyed groups", function()
		local lives = newValue("Lives")
		local foreign = Groups.Get(Fakes.Runtime(), "Red")
		expect(Values.SetForGroup(rt, lives, foreign, 1)).toContain("expected a Net.Group of this runtime")
		local red = Groups.Get(rt, "Red")
		red:Destroy()
		expect(Values.SetForGroup(rt, lives, red, 1)).toBe("Signet: group 'Red' was destroyed")
	end)

	it("keeps a SetFor for a player who already left for reading only", function()
		local lives = newValue("Lives")
		alice.Parent = nil
		expect(Values.SetFor(rt, lives, alice, 5)).toBeNil()
		expect(lives.Value.PerPlayer[alice]).toEqual({ Value = 5, Until = rt.Clock.Now() + 30 })
		expect(pending(rt, alice)).toEqual({})
		expect(rt.Values.PendingN).toBe(0)
		expect(Values.AnyDirty(rt)).toBe(false)
	end)

	it("removes every key of a leaving player", function()
		local lives = newValue("Lives")
		Values.MarkPlayer(rt, alice)
		Values.SetFor(rt, lives, alice, 5)
		Values.PlayerRemoving(rt, alice)
		-- The game's PlayerRemoving handler can still read the value.
		-- Integration/LeaveSave covers that read.
		expect(lives.Value.PerPlayer[alice]).toEqual({ Value = 5, Until = rt.Clock.Now() + 30 })
		expect(pending(rt, alice)).toEqual({})
		expect(lives.Value._Known[alice]).toBeNil()
		expect(rt.Values.Pending[alice]).toBeNil()
		expect(rt.Values.PendingN).toBe(0)
		expect(Values.AnyDirty(rt)).toBe(false)
	end)

	it("taps outbound values", function()
		local lives = newValue("Lives")
		local tapped
		rt.Debug.Tap = function(dir, player, ms, lane, bytes, data)
			tapped = { dir, player, ms, lane, bytes, data }
		end
		Values.SetFor(rt, lives, alice, 8)
		expect(tapped).toEqual({ "Out", alice, lives, "R", 8, 8 })
	end)
end)

describe("client values", function()
	local client, ms
	beforeEach(function()
		client = Fakes.Runtime({ Realm = "Client" })
		local _, member = Fakes.Member(client, { Path = "Round", Kind = "Value", Default = 0 })
		ms = member
		Values.Register(client, ms)
	end)

	it("observes now and then on every change, with the value it replaced", function()
		local seen = {}
		local connection = Values.Observe(client, ms, function(value, previous)
			table.insert(seen, { value, previous })
		end)
		Values.Apply(client, ms, 1)
		-- Resending the same scalar during a resync must leave observers quiet.
		Values.Apply(client, ms, 1)
		Values.Apply(client, ms, 2)
		connection:Disconnect()
		Values.Apply(client, ms, 3)
		expect(seen).toEqual({ { 0 }, { 1, 0 }, { 2, 1 } })
		expect(Values.Get(client, ms)).toBe(3)
	end)

	it("isolates a failing observer", function()
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record)
		end)
		local fine = 0
		Values.Observe(client, ms, function(value)
			if value == 1 then
				error("observer bug")
			end
		end)
		Values.Observe(client, ms, function()
			fine += 1
		end)
		Values.Apply(client, ms, 1)
		expect(fine).toBe(2)
		expect(logs[1].Code).toBe("LISTENER_ERROR")
	end)
end)
