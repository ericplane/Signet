--!nonstrict
-- Check when broadcast ids and keys change and how clients retire an epoch without
-- reusing its LIVE boundaries.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest, beforeEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest, JestGlobals.beforeEach

local Fakes = require(script.Parent.Fakes)
Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local GroupKey = require(Signet.Session.GroupKey)
local Server = require(Signet.Session.Server)
local Const = require(Signet.Core.Const)
local Defaults = require(Signet.Core.Defaults)

local rt

beforeEach(function()
	Fakes.Reset()
	rt = Fakes.Runtime("Server")
end)

describe("server epochs", function()
	it("creates epoch 1 on first use with fresh B and V sequence state", function()
		local keys = GroupKey.Current(rt)
		expect(keys.Epoch).toBe(1)
		expect(GroupKey.Tx(rt, "B").Seq).toBe(0)
		expect(GroupKey.Tx(rt, "B").LaneId).toBe(Const.LaneId.B)
		expect(GroupKey.Tx(rt, "V").LaneId).toBe(Const.LaneId.V)
		expect(GroupKey.BroadcastIds(rt)._Key).toBe(keys.Perm)
	end)

	it("never salts broadcast ids without SaltIds or in Mode Off", function()
		rt.Profile.SaltIds = false
		expect(GroupKey.BroadcastIds(rt).Identity).toBe(true)
	end)

	it("does nothing before the first broadcast", function()
		expect(GroupKey.MaybeRotate(rt, 10000)).toBe(false)
	end)

	it("rotates every RotateEvery seconds, restarting the sequences under a new permutation", function()
		local first = GroupKey.Current(rt)
		GroupKey.Tx(rt, "B").Seq = 40
		local now = rt.Clock.Now()
		expect(GroupKey.MaybeRotate(rt, now + 299)).toBe(false)
		expect(GroupKey.MaybeRotate(rt, now + 300)).toBe(true)
		local second = GroupKey.Current(rt)
		expect(second.Epoch).toBe(2)
		expect(second.G).never.toBe(first.G)
		expect(GroupKey.Tx(rt, "B").Seq).toBe(0)
	end)

	it(
		"a new Mode, SaltIds or TagBytes makes the next use start over at epoch 1; any other profile change keeps it",
		function()
			local function change(set: { [string]: any })
				local before = rt.Profile
				rt.Profile = table.clone(before)
				for name, value in set do
					rt.Profile[name] = value
				end
				GroupKey.ProfileChanged(rt, before)
			end
			change({ SaltIds = false }) -- before any ids are created
			expect(GroupKey.BroadcastIds(rt).Identity).toBe(true)
			local plainIds = GroupKey.Current(rt)
			GroupKey.Tx(rt, "B").Seq = 7
			GroupKey.Tx(rt, "V").Seq = 8
			change({ Mac = "Poly1305" })
			expect(GroupKey.Current(rt)).toBe(plainIds)
			expect(GroupKey.Tx(rt, "B").Seq).toBe(7)
			change({ SaltIds = true })
			expect((rt.GroupKey :: any).Ids).toBeNil() -- field read by Fanout.FireAll
			local salted = GroupKey.Current(rt)
			expect(salted).never.toBe(plainIds)
			expect(salted.Epoch).toBe(1)
			expect(GroupKey.Tx(rt, "B").Seq).toBe(0)
			expect(GroupKey.Tx(rt, "V").Seq).toBe(0)
			expect(GroupKey.BroadcastIds(rt)._Key).toBe(salted.Perm)
			GroupKey.Tx(rt, "B").Seq = 9
			-- A key supports only one tag size.
			change({ TagBytes = if rt.Profile.TagBytes == 8 then 4 else 8 })
			local resized = GroupKey.Current(rt)
			expect(resized).never.toBe(salted)
			expect(GroupKey.Tx(rt, "B").Seq).toBe(0)
			change({ Mode = Const.Mode.Off })
			expect(GroupKey.Current(rt)).never.toBe(resized)
			expect(GroupKey.BroadcastIds(rt).Identity).toBe(true)
		end
	)

	it("applies a manual rotation at most once per 5 s", function()
		GroupKey.Current(rt)
		local now = rt.Clock.Now()
		GroupKey.RequestRotation(rt)
		expect(GroupKey.MaybeRotate(rt, now + 1)).toBe(false)
		expect(GroupKey.MaybeRotate(rt, now + Defaults.Caps.ManualRotateMinSeconds)).toBe(true)
		GroupKey.RequestRotation(rt)
		expect(GroupKey.MaybeRotate(rt, now + Defaults.Caps.ManualRotateMinSeconds + 1)).toBe(false)
	end)

	it("cycles the epoch 1..127, never 0 (bit 7 of the B epoch byte is the single-record flag)", function()
		GroupKey.Current(rt)
		local now = rt.Clock.Now()
		local highest = 0
		for _i = 1, 127 do
			now += 300
			GroupKey.MaybeRotate(rt, now)
			highest = math.max(highest, GroupKey.Current(rt).Epoch)
		end
		expect(highest).toBe(127)
		expect(GroupKey.Current(rt).Epoch).toBe(1)
	end)

	it("queues REKEY only on sessions whose startup drain completed (the broadcast boundary)", function()
		local done = Fakes.Player(rt, 1)
		local draining = Fakes.Player(rt, 2)
		local quarantined = Fakes.Player(rt, 3)
		local a = Server.Ensure(rt, done)
		local b = Server.Ensure(rt, draining)
		local c = Server.Ensure(rt, quarantined)
		a.State, a.DrainComplete = "Est", true
		b.State, b.DrainComplete = "Est", false
		c.State, c.DrainComplete = "Quarantined", true
		GroupKey.Current(rt)
		GroupKey.MaybeRotate(rt, rt.Clock.Now() + 300)
		local rec = a.Ctrl._Records[1]
		expect(rec.Type).toBe("Rekey")
		expect(rec.Epoch).toBe(2)
		expect(rec.BStart).toBe(0)
		expect(rec.VStart).toBe(0)
		expect(rec.Key).toBe(GroupKey.Current(rt).G)
		-- The REKEY that finishes the drain will carry epoch 2.
		expect(#b.Ctrl._Records).toBe(0)
		-- Quarantined players still receive server traffic.
		expect(c.Ctrl._Records[1].Type).toBe("Rekey")
		expect(Fakes.Count("Flush.MarkDirty")).toBe(1)
	end)
end)

describe("client epochs", function()
	local client

	beforeEach(function()
		client = Fakes.Runtime("Client")
	end)

	it("installs an epoch with B starting at bStart and V marked seen up to vStart", function()
		GroupKey.Install(client, 7, Fakes.Key(900), 12, 30)
		local _, rxB = GroupKey.ForEpoch(client, 7, "B", client.Clock.Now())
		expect(rxB.Last).toBe(12)
		local _, rxV = GroupKey.ForEpoch(client, 7, "V", client.Clock.Now())
		expect(rxV.Highest).toBe(30)
		expect(rxV.Ring[30 % 64 + 1]).toBe(30)
		expect(rxV.Ring[(30 - 63) % 64 + 1]).toBe(nil)
		expect(GroupKey.CurrentEpoch(client)).toBe(7)
		expect(Fakes.Count("Datagram.ResetLatestRx")).toBe(2)
	end)

	it("retires the previous epoch: B at once (StaleEpoch), V after a 2 s grace", function()
		GroupKey.Install(client, 7, Fakes.Key(900), 0, 0)
		GroupKey.Install(client, 8, Fakes.Key(901), 0, 0)
		local now = client.Clock.Now()
		expect(select(2, GroupKey.ForEpoch(client, 7, "B", now))).toBe(nil)
		expect(client.Stats.Security.StaleEpoch).toBe(1)
		expect(select(2, GroupKey.ForEpoch(client, 7, "V", now + 1.9))).never.toBe(nil)
		expect(select(2, GroupKey.ForEpoch(client, 7, "V", now + 2.1))).toBe(nil)
		expect(select(2, GroupKey.ForEpoch(client, 8, "B", now))).never.toBe(nil)
	end)

	it("forgets epochs retired more than 2 s ago at the next install, and on Reset", function()
		GroupKey.Install(client, 1, Fakes.Key(1), 0, 0)
		GroupKey.Install(client, 2, Fakes.Key(2), 0, 0)
		Fakes.Advance(client, 3)
		GroupKey.Install(client, 3, Fakes.Key(3), 0, 0)
		expect(GroupKey.EpochIds(client, 1)).toBe(nil)
		expect(GroupKey.EpochIds(client, 2)).never.toBe(nil)
		GroupKey.Reset(client)
		expect(GroupKey.CurrentEpoch(client)).toBe(nil)
		expect(GroupKey.EpochIds(client, 3)).toBe(nil)
	end)

	it("forgetting an epoch clears the LIVE boundaries that name it: its number comes round again", function()
		local stale = { LiveEpoch = 1, LiveBSeq = 200, LiveVSeq = 9 }
		local current = { LiveEpoch = 2, LiveBSeq = 5, LiveVSeq = 0 }
		client.DefineList = { stale, current }
		GroupKey.Install(client, 1, Fakes.Key(1), 0, 0)
		GroupKey.Install(client, 2, Fakes.Key(2), 0, 0)
		expect(stale.LiveEpoch).toBe(1)
		Fakes.Advance(client, 3)
		GroupKey.Install(client, 3, Fakes.Key(3), 0, 0)
		-- Any later frame with epoch number 1 belongs to a newer epoch.
		expect(stale.LiveEpoch).toBe(0)
		expect(current.LiveEpoch).toBe(2)
	end)

	it("a number that comes round inside its retired grace replaces that entry and clears its boundaries", function()
		local stale = { LiveEpoch = 1, LiveBSeq = 200, LiveVSeq = 9 }
		local current = { LiveEpoch = 2, LiveBSeq = 5, LiveVSeq = 0 }
		client.DefineList = { stale, current }
		GroupKey.Install(client, 1, Fakes.Key(1), 0, 0)
		GroupKey.Install(client, 2, Fakes.Key(2), 0, 0)
		-- A frozen client can catch up on every REKEY at once.
		GroupKey.Install(client, 1, Fakes.Key(3), 0, 0)
		expect(stale.LiveEpoch).toBe(0)
		expect(current.LiveEpoch).toBe(2)
		-- A new handshake that repeats the current epoch must preserve its boundaries.
		GroupKey.Install(client, 1, Fakes.Key(3), 0, 0)
		current.LiveEpoch = 1
		GroupKey.Install(client, 1, Fakes.Key(3), 0, 0)
		expect(current.LiveEpoch).toBe(1)
	end)

	it("returns nothing for an unknown epoch", function()
		expect(GroupKey.ForEpoch(client, 9, "B", 0)).toBe(nil)
	end)
end)
