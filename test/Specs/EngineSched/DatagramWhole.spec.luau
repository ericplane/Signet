--!nonstrict
-- Compare Datagram.Whole with Datagram.Pack on random queues. If Whole takes the
-- records, both must produce the same bytes, refs and state. Otherwise Whole must leave
-- the queue untouched.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Datagram = Fakes.Sched.Datagram
local Stream = Fakes.Sched.Stream

Fakes.Hooks(JestGlobals)

local ROOM = 954

-- Build the same pending records for each packer.
local function player(plan)
	local rt = Fakes.Runtime("Server")
	rt.Config.Server.Limits.MaxRelFrame = 256 -- generic charge ceiling of 4,096
	rt.FrameNow = 5
	local session = Fakes.Session(rt, Fakes.Player())
	local members = {
		Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 1 }),
		Fakes.Member(rt, { Delivery = "Latest", LatestKey = "id", GlobalS2C = 2, Priority = "High", Refresh = 1 }),
		Fakes.Member(rt, { Delivery = "Latest", GlobalS2C = 3, Priority = "Low" }),
		Fakes.Member(rt, { Delivery = "Unreliable", GlobalS2C = 4 }),
	}
	for i, one in plan.Records do
		local ms = members[one.Member]
		rt.Frame = i
		local body = buffer.fromstring(string.char(one.Member) .. string.rep(string.char(i), one.Size))
		local scratch = if one.Member == 4 then session.Dgram else Stream.New()
		Stream.AppendRaw(scratch, body, 0, one.Size + 1, one.Refs, #one.Refs, 2, ms, 0, one.Gen)
		if one.Member < 4 then
			local key = if one.Member == 3 then nil else one.Key
			Datagram.WriteLatest(rt, session.Latest, ms, key, scratch, 1)
		end
	end
	local meta = rt.Sched.Datagram.Meta[session.Latest]
	if meta ~= nil then
		meta.Over = plan.Over
		if plan.Stale then
			local slot = meta.Pending[1][1] or meta.Pending[2][1] or meta.Pending[3][1]
			if slot ~= nil then
				session.Latest[slot._Token] = nil
			end
		end
		if plan.Gone then
			for p = 1, 3 do
				table.clear(meta.Pending[p])
			end
		end
	end
	return rt, session
end

local function state(rt, session): { any }
	local dgram, dg = session.Dgram, rt.Sched.Datagram
	local meta = dg.Meta[session.Latest]
	local out: { any } = { dgram.Count, dgram.N, dgram.RefCommitted, #dgram.Refs, #dgram.Member, dg.FreshAt }
	if meta ~= nil then
		table.insert(out, { meta.Packs, meta.Over, meta.FreshAt })
		for p = 1, 3 do
			local list = {}
			for _, slot in meta.Pending[p] do
				table.insert(list, `{buffer.readstring(slot.Buf, 0, slot.Len)}`)
			end
			table.insert(out, list)
		end
		local slots = {}
		for _, slot in session.Latest do
			table.insert(slots, `{buffer.readstring(slot.Buf, 0, slot.Len)} {slot._Pending} {slot.Sent} {slot.SentAt}`)
		end
		table.sort(slots)
		table.insert(out, slots)
	end
	return out
end

local function compare(plan): boolean
	local rt, session = player(plan)
	local before = state(rt, session)
	local buf, len, refs = Datagram.Whole(rt, session, ROOM)
	if buf == nil then
		expect(state(rt, session)).toEqual(before)
		return false
	end
	local twin, other = player(plan)
	local frames = {}
	Datagram.Pack(twin, other, 4, ROOM, function(payload, n, list, refN)
		table.insert(frames, { buffer.readstring(payload, 0, n), table.move(list, 1, refN, 1, {}) })
	end, nil, nil, 1e6, 14)
	expect({ { buffer.readstring(buf, 0, len), refs or {} } }).toEqual(frames)
	expect(state(rt, session)).toEqual(state(twin, other))
	return true
end

describe("Datagram.Whole", function()
	it("makes the datagram that Pack makes, or changes nothing", function()
		local rng = Random.new(3)
		local ref = { "an Instance" }
		local taken = 0
		for _ = 1, 400 do
			local records = {}
			local crowded, plain = rng:NextNumber() < 0.3, rng:NextNumber() < 0.4
			for i = 1, rng:NextInteger(1, 7) do
				records[i] = {
					Member = if plain then 4 else rng:NextInteger(1, 4),
					Key = rng:NextInteger(1, 4),
					Size = if crowded then rng:NextInteger(100, 330) else rng:NextInteger(1, 60),
					Refs = if rng:NextNumber() < 0.15 then table.create(rng:NextInteger(1, 3), ref) else {},
					Gen = if rng:NextNumber() < 0.15 then rng:NextInteger(1, 3000) else 0,
				}
			end
			local over, stale = rng:NextNumber() < 0.1, rng:NextNumber() < 0.1
			taken += if compare({ Records = records, Over = over, Stale = stale }) then 1 else 0
		end
		expect(taken > 150 and taken < 350).toBe(true)
	end)

	it("takes a datagram that is full to the byte, and none a byte longer", function()
		local ref = { "an Instance" }
		for _, latest in { 0, 300 } do
			for _, refs in { {}, { ref }, { ref, ref, ref } } do
				for extra = 0, 1 do
					local size = ROOM - 6 * #refs - 1 - (if latest > 0 then latest + 1 else 0) + extra
					local records = { { Member = 4, Size = size, Refs = refs, Gen = 0 } }
					if latest > 0 then
						table.insert(records, { Member = 3, Size = latest, Refs = {}, Gen = 0 })
					end
					expect(compare({ Records = records, Over = false })).toBe(extra == 0)
				end
			end
		end
	end)

	it("ends a debt of slots that are gone, as Pack does", function()
		local records = { { Member = 4, Size = 5, Refs = {}, Gen = 0 }, { Member = 3, Size = 9, Refs = {}, Gen = 0 } }
		expect(compare({ Records = records, Over = true, Gone = true })).toBe(true)
	end)

	it("takes records up to the frame's generic ceiling, and none over it", function()
		for extra = 0, 1 do
			local records = {
				{ Member = 4, Size = 5, Refs = {}, Gen = 2000 },
				{ Member = 4, Size = 5, Refs = {}, Gen = 2096 + extra },
			}
			expect(compare({ Records = records, Over = false })).toBe(extra == 0)
		end
	end)
end)
