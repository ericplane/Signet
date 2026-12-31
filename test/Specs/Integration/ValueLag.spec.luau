--!nonstrict
-- A small Patch caches a delta from the previous version. Call Encoded and Wrote only
-- for Alice to simulate Bob running out of budget. Bob falls three versions behind and
-- needs a delta from the version he holds.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Runtime = Harness.Internal.Runtime
local Values = require(ReplicatedStorage.Packages.Signet.Features.Values)
local Delta = require(ReplicatedStorage.Packages.Signet.Codec.Delta)
local Writer = require(ReplicatedStorage.Packages.Signet.Codec.Writer)
local t = Net.T

local Slot = t.Struct({ kind = t.U16, count = t.U16, worn = t.Bool })
local Schema = t.Map(t.U32, Slot, 1024)
local Bundle = Net.Define("IntegrationValueLag", {
	Inv = Net.Value(Schema, { Delta = true }),
})
local Record = Harness.Internal.BundleRecord(Bundle)

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function slot(kind: number, count: number, worn: boolean?)
	return { kind = kind, count = count, worn = worn == true }
end

local function text(r)
	return buffer.readstring(r.Buf, 0, r.N)
end

describe("A player behind the others", function()
	it("gets the record from the version it holds", function()
		local sim = track.Loopback(Bundle, { Players = 2, Mode = "Integrity", Seed = 5 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local srt = Harness.Server(sim)
		local ms = Runtime.Member(srt, Record.ByPath.Inv)
		local inv = ms.Value
		local map = {}
		for id = 1, 400 do
			map[id * 3] = slot(id, id % 7, id % 4 == 0)
		end
		sim.Server.Inv.Set(map)
		sim.Step(4)
		expect(sim.As(bob).Inv.Get()).toEqual(map)
		local start = table.clone(map)
		expect(inv._Held[bob].Ver).toBe(inv._Main.Ver)
		local written = 0
		for round = 1, 3 do
			local changes = {}
			for k = 1, 30 do -- less than one eighth of 400
				local id = ((round * 31 + k * 7) % 400 + 1) * 3
				map[id] = slot(round, 100 + k, k % 2 == 0)
				changes[id] = map[id]
			end
			local before = inv._Main.Img
			sim.Server.Inv.Patch(changes)
			expect(before.Next).toBe(inv._Main.Img) -- patch built in place
			written += if inv._Main.Img.Rec ~= nil then 1 else 0
			local rec, lead = Values.Encoded(srt, ms, alice)
			-- Alice holds the preceding version, so she can use the cached record.
			expect(rec == inv._Main.Img.Rec).toBe(true)
			Values.Wrote(srt, ms, alice, rec.N + 1, lead)
		end
		expect(written).toBe(3)
		expect(inv._Held[bob].Ver).toBe(inv._Main.Ver - 3)
		local rec, lead = Values.Encoded(srt, ms, bob)
		expect(lead ~= 0).toBe(true) -- nonzero lead marks a delta
		local twin = Delta.Plan(Schema, "LagTwin")
		local scratch = Writer.NewStream()
		local old, fresh = Delta.Image(twin, start, scratch), Delta.Image(twin, table.clone(map), scratch)
		expect(text(rec) == text(Delta.Encode(twin, old, fresh))).toBe(true)
		expect(text(rec) ~= text(inv._Main.Img.Rec)).toBe(true)
	end)
end)
