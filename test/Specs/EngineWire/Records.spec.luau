--!nonstrict
-- Check control record bytes and whether the parser stages a whole frame atomically
-- with stand-in codecs.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local Fixtures = require(script.Parent.Fixtures)

local describe, it, expect, jest = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest
local beforeEach = JestGlobals.beforeEach

local Signet = Fixtures.Signet

local log: { { any } } = {}
local behaviour: { [string]: any } = {}

local function recorder(name: string, default: any)
	return function(...)
		table.insert(log, { name, table.pack(...) })
		local value = behaviour[name]
		if value == nil then
			value = default
		end
		if type(value) == "function" then
			return value(...)
		end
		return value
	end
end

-- Read arguments at the staging offsets used by Dispatch.
local HEADER = 6
local flat: { any } = {}
local flatN = 0
local staged: { any } = {}
local ENTRY = {
	__index = function(entry, key)
		if key == "Args" then
			return table.move(flat, entry.At, entry.At + entry.Argc - 1, 1, {})
		elseif key == "Bytes" then
			return flat[entry.Base + 4]
		elseif key == "Heap" then
			return flat[entry.Base + 6]
		end
		return nil
	end,
}
local function stage(fields: { [string]: any }, args: number): ({ any }, number)
	local base = flatN
	flatN = base + HEADER + args + fields.Argc
	fields.Base = base
	fields.At = base + HEADER + 1 + args
	table.insert(staged, setmetatable(fields, ENTRY))
	return flat, fields.At
end
local LANES = { Event = "R", EventU = "U", EventB = "B", EventV = "V" }
-- The parser can stage directly into Dispatch's table. An increase in Count marks the
-- start of an entry.
local function dispatchState()
	return setmetatable({ Staged = flat }, {
		__index = function(_, key)
			return if key == "Count" then flatN else nil
		end,
		__newindex = function(_, key, count)
			while key == "Count" and flatN < count do
				local base = flatN
				local entry = {
					Kind = "Event",
					Lane = LANES[flat[base + 1]],
					Member = flat[base + 2],
					Player = flat[base + 3],
					Argc = flat[base + 5],
				}
				entry.Base, entry.At = base, base + HEADER + 1
				table.insert(staged, setmetatable(entry, ENTRY))
				flatN = base + HEADER + entry.Argc
			end
		end,
	})
end
local fakeDispatch = {
	EventV = "EventV",
	EventKind = { R = "Event", U = "EventU", B = "EventB", V = "EventV" },
	Header = HEADER,
	EventArgs = HEADER + 1,
	CallArgs = HEADER + 5,
	BytesAt = 4,
	HeapAt = 6,
	Mark = function()
		return flatN
	end,
	Rollback = function(_rt, mark)
		for i = flatN, mark + 1, -1 do
			flat[i] = nil
		end
		flatN = math.min(flatN, mark)
		while #staged > 0 and staged[#staged].Base >= mark do
			table.remove(staged)
		end
	end,
	StageEvent = function(_rt, ms, player, argc, lane)
		return stage({ Kind = "Event", Lane = lane, Member = ms, Player = player, Argc = argc }, 0)
	end,
	StageCall = function(_rt, ms, player, corr, argc, key, verdict)
		return stage(
			{ Kind = "Call", Member = ms, Player = player, Corr = corr, Argc = argc, Key = key, Verdict = verdict },
			4
		)
	end,
}
jest.mock(Signet.Sched.Dispatch, function()
	return fakeDispatch
end)
jest.mock(Signet.Rpc.Rpc, function()
	return { OnResponse = recorder("Rpc.OnResponse", 0), OnCancel = recorder("Rpc.OnCancel") }
end)
jest.mock(Signet.Session.Server, function()
	return {
		OnConfirm = recorder("Server.OnConfirm", 0),
		OnDefineAck = recorder("Server.OnDefineAck", 0),
		OnResync = recorder("Server.OnResync", 0),
	}
end)
jest.mock(Signet.Session.Client, function()
	return {
		OnRekey = recorder("Client.OnRekey"),
		OnDefines = recorder("Client.OnDefines"),
		OnLive = recorder("Client.OnLive"),
		OnRehello = recorder("Client.OnRehello"),
		OnQuarantined = recorder("Client.OnQuarantined"),
		OnRevoke = recorder("Client.OnRevoke"),
		OnPhase = recorder("Client.OnPhase"),
		WantKeyframes = recorder("Client.WantKeyframes"),
	}
end)
jest.mock(Signet.Codec.Delta, function()
	return {
		NewRx = function()
			return {}
		end,
		Read = recorder("Delta.Read", function(_plan, _rx, r, _c, out, at)
			out[at] = "delta"
			return 0, r.Limit
		end),
	}
end)
jest.mock(Signet.Sched.Datagram, function()
	return {
		AcceptLatest = recorder("Datagram.AcceptLatest", true),
		AcceptUnordered = recorder("Datagram.AcceptUnordered", true),
	}
end)
-- Empty fake buckets force the inline token check to call Bucket.Take, where the test
-- records it.
local function emptyBucket(kind: string)
	return { Kind = kind, Tokens = 0, Last = 0, Rate = 0, Cap = 0, Spilled = 0, Credit = 0, CreditUntil = 0, Floor = 0 }
end
jest.mock(Signet.Gate.Bucket, function()
	return {
		New = recorder("Bucket.New", function()
			return emptyBucket("bucket")
		end),
		Credit = recorder("Bucket.Credit"),
		Take = recorder("Bucket.Take", true),
		Refund = recorder("Bucket.Refund"),
		Debit = recorder("Bucket.Debit"),
	}
end)
jest.mock(Signet.Gate.Violations, function()
	local Const = require(Signet.Core.Const)
	local drop, strike = recorder("Stats.Drop"), recorder("Violations.Strike", true)
	return {
		Strike = strike,
		RateRefused = recorder("Violations.RateRefused", false),
		-- Record the counts, drops and strikes that RecordFailure would issue.
		-- EngineSession tests Violations itself.
		RecordFailure = function(rt, ms, status, player)
			local class = Const.StatusClass(status)
			local key = "DecodeFailures." .. class
			rt.Stats.Security[key] = (rt.Stats.Security[key] or 0) + 1
			if class == "Race" then
				local name = "EnumSkew"
				for _, reason in { "InstanceMissing", "InstanceGone", "RefMismatch" } do
					if Const.Status[reason] == status then
						name = reason
					end
				end
				drop(rt, ms, name, player)
				return
			end
			drop(rt, ms, if class == "Policy" then "InstancePolicy" else "Value", player)
			local kind = Const.StatusViolation[status]
			if player ~= nil and kind ~= nil then
				strike(rt, player, kind, ms.FullName)
			end
		end,
	}
end)
jest.mock(Signet.Features.Stats, function()
	return { Drop = recorder("Stats.Drop") }
end)

local Records = require(Signet.Wire.Records)
local Registry = require(Signet.Schema.Registry)
local Ids = require(Signet.Wire.Ids)
local Frag = require(Signet.Wire.Frag)
local Const = require(Signet.Core.Const)

local Status = Const.Status
local CTRL = Const.Ctrl

beforeEach(function()
	table.clear(log)
	table.clear(behaviour)
	table.clear(staged)
end)

local function called(name: string): { any }?
	for i = #log, 1, -1 do
		if log[i][1] == name then
			return log[i][2]
		end
	end
	return nil
end

local function count(name: string): number
	local n = 0
	for _, entry in log do
		if entry[1] == name then
			n += 1
		end
	end
	return n
end

-- Read one byte per value. Use 0xFF for Range, 0xFE for an InstanceGone race, 0xFD to
-- consume an Instance ref and 0xFC for Truncated. Only a structural failure stops the
-- decoder before the end of the body.
local function u8Codec(arity: number?)
	local n = arity or 1
	return {
		Arity = n,
		Decode = function(r, c, out, at)
			local status = 0
			for i = 0, n - 1 do
				if c >= r.Limit then
					return Status.Truncated, c
				end
				local v = buffer.readu8(r.Buf, c)
				c += 1
				if v == 0xFC then
					return Status.Truncated, c
				elseif v == 0xFF and status == 0 then
					status = Status.Range
				elseif v == 0xFE and status == 0 then
					status = Status.InstanceGone
				elseif v == 0xFD then
					if r.RefCursor >= r.RefCount then
						return Status.RefsShort, c
					end
					r.RefCursor += 1
					v = r.Refs[r.RefCursor]
				end
				if not r.Skip then
					out[at + i] = v
				end
			end
			return status, c
		end,
	}
end

local MEMBERS = {
	{ Path = "Hit", Kind = "ToServer" },
	{ Path = "Aim", Kind = "ToServer", Hot = true },
	{ Path = "Buy", Kind = "Call" },
	{ Path = "Snap", Kind = "ToClient" },
	{ Path = "Pos", Kind = "ToClient", Hot = true },
}

-- Give both runtimes one shared define with matching ids and installed codecs.
local function world(options)
	options = options or {}
	local record = Fixtures.Record("Rec", MEMBERS)
	for _, member in record.Members do
		member.Payload = { C2S = u8Codec(), S2C = u8Codec() }
		member.Request = { C2S = u8Codec(2), S2C = u8Codec(2) }
		member.Options.RateLimit = { PerSecond = 10, Burst = 20 }
		member.Options.Cost = 1
	end
	record.ByPath.Aim.Options.Delivery = "Unreliable"
	record.ByPath.Pos.Options.Delivery = "Latest"
	record.ByPath.Pos.Options.LatestKey = nil
	if options.Idempotent then
		record.ByPath.Buy.Options.Idempotent = true
	end
	local server = Fixtures.Runtime("Server")
	server.Config = {
		Server = {
			Limits = { EventsPerFrame = options.EventsPerFrame or 256, EventsPerSecond = 600 },
			MemoryCeiling = options.MemoryCeiling or 1572864,
		},
	}
	server.Clock = {
		Now = function()
			return options.Now or 100
		end,
	}
	server.Stats = { Security = { FragAbandoned = 0, MemoryCeilingHits = 0 } }
	server.Host = {}
	Registry.Init(server)
	local ds = Fixtures.Define(server, record)
	Registry.Allocate(server, ds)
	local player = { Name = "P" }
	server.PlayerStates[player] = {
		PerMember = {},
		Memory = 0,
		Uncharged = 1e6,
		UnchargedAt = math.huge,
		Gap = 0,
		GapAt = 0,
	}
	local buckets = Buckets(server.PlayerStates[player])
	buckets.Events, buckets.RFrames = emptyBucket("events"), emptyBucket("events")
	local session = Fixtures.Session(player, nil)
	session.State = options.State or "Est"
	session.SlotOf[ds] = 1
	session.Manifest[1] = ds
	session.Acks = { [1] = 0 }
	session.RevokedAt = {}
	session.Lossy = false
	session.FragRest = 0
	local key = buffer.create(16)
	buffer.writeu32(key, 0, 0xABCDEF)
	session.IdsC2S = Ids.New(key)
	return {
		Record = record,
		Server = server,
		Define = ds,
		Player = player,
		Session = session,
		Key = key,
		Member = function(path)
			return Fixtures.MemberState(ds, path)
		end,
	}
end

local function reader(buf: buffer, refs: { any }?)
	return {
		Buf = buf,
		Limit = buffer.len(buf),
		Refs = refs or {},
		RefCount = if refs then #refs else 0,
		RefCursor = 0,
		Direction = "C2S",
		Skip = false,
		HeapUsed = 0,
		GenericLeft = 4096,
		ServerTime = 0,
		MaxRewind = 1,
		FailStatus = 0,
		TicketN = 0,
		Tickets = {},
		TicketScopes = {},
	}
end

local function serverParse(w, bytes: buffer, lane: string?, refs: { any }?)
	local ctx = {
		Runtime = w.Server,
		Player = w.Player,
		Session = w.Session,
		Lane = lane or "R",
		Direction = "C2S",
		Broadcast = false,
		Reader = reader(bytes, refs),
		Ids = w.Session.IdsC2S,
		Nested = { Frag = false },
		Events = 0,
		Epoch = nil,
		Seq = 7,
	}
	return Records.Parse(w.Server, ctx, 0, buffer.len(bytes)), ctx
end

-- Prefix the member's body bytes with its salted wire id as a varint.
local function rec(w, path: string, ...: number): { number }
	local wire = Ids.Encode(Ids.New(w.Key), w.Member(path).GlobalC2S)
	local out = {}
	if wire < 128 then
		table.insert(out, wire)
	else
		table.insert(out, bit32.bor(bit32.band(wire, 0x7F), 0x80))
		table.insert(out, bit32.rshift(wire, 7))
	end
	for _, v in { ... } do
		table.insert(out, v)
	end
	return out
end

local function frame(...: { number }): buffer
	local bytes = {}
	for _, part in { ... } do
		for _, v in part do
			table.insert(bytes, v)
		end
	end
	return Fixtures.Bytes(bytes)
end

describe("control writers", function()
	it("write the documented bodies and commit one record each", function()
		local s = Fixtures.Stream(8)
		local nonce = Fixtures.Bytes({ 1, 2, 3, 4, 5, 6, 7, 8 })
		Records.WriteConfirm(s, nonce, 1)
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0001" .. "0102030405060708" .. "01")
		local key = buffer.create(32)
		buffer.writeu8(key, 31, 0xAA)
		Records.WriteRekey(s, 7, key, 0x01020304, 5)
		expect(s.Ends[2] - s.Ends[1]).toBe(2 + 41)
		expect(Fixtures.Hex(s.Buf, s.Ends[1], 3)).toBe("000207")
		expect(Fixtures.Hex(s.Buf, s.Ends[1] + 35, 8)).toBe("0403020105000000")
		Records.WriteRpcCancel(s, 0x1234)
		expect(Fixtures.Hex(s.Buf, s.Ends[2], 4)).toBe("0006b424")
		Records.WriteRehello(s, 3)
		expect(Fixtures.Hex(s.Buf, s.Ends[3], 3)).toBe("000a03")
		Records.WriteQuarantined(s)
		expect(Fixtures.Hex(s.Buf, s.Ends[4], 2)).toBe("000b")
		Records.WriteLive(s, 300, 2, 9, 10)
		expect(Fixtures.Hex(s.Buf, s.Ends[5], s.Ends[6] - s.Ends[5])).toBe(
			"0009" .. "ac02" .. "02" .. "09000000" .. "0a000000"
		)
		Records.WriteDefineAck(s, { { Slot = 1, Status = 0 }, { Slot = 200, Status = 1 } })
		expect(Fixtures.Hex(s.Buf, s.Ends[6], s.Ends[7] - s.Ends[6])).toBe("0008" .. "02" .. "0100" .. "c80101")
		expect(s.Count).toBe(7)
		for k = 1, 7 do
			expect(s.Prio[k]).toBe(Const.Prio.High)
			expect(s.RefEnds[k]).toBe(0)
		end
	end)

	it("every writer writes the same record however little room is left, over whatever the slot held", function()
		local entry =
			{ NameTag = 1, Tag0 = 2, Tag1 = 3, C2SHotBase = 1, C2SColdBase = 0, S2CHotBase = 0, S2CColdBase = 128 }
		local big = buffer.create(20000)
		buffer.fill(big, 0, 7)
		local writers: { (s: any) -> () } = {
			function(s)
				Records.WriteConfirm(s, buffer.create(8), 1)
			end,
			function(s)
				Records.WriteRekey(s, 7, buffer.create(32), 1, 2)
			end,
			function(s)
				Records.WriteRehello(s, 3)
			end,
			Records.WriteQuarantined,
			function(s)
				Records.WriteDefineAck(s, { { Slot = 1, Status = 0 }, { Slot = 200, Status = 1 } })
			end,
			function(s)
				Records.WriteDefines(s, { entry, entry })
			end,
			function(s)
				Records.WritePhaseAsk(s, 3)
			end,
			function(s)
				Records.WritePhase(s, 1, 2, 3)
			end,
			function(s)
				Records.WriteRevoke(s, { 1, 127, 128, 300, 16383, 16384 })
			end,
		}
		for _, n in { 1, 127, 128, 16383, 16384 } do
			table.insert(writers, function(s)
				Records.WriteRpcCancel(s, n)
			end)
			table.insert(writers, function(s)
				Records.WriteLive(s, n, 2, 9, 10)
			end)
			for _, len in { 0, 1, 63, 64, 127, 128, 8191, 8192, 16384 } do
				table.insert(writers, function(s)
					Records.WriteRpcRes(s, n, big, len, nil, 0)
				end)
				table.insert(writers, function(s)
					Records.WriteRpcErr(s, n, Const.Rpc.Error, big, len)
				end)
			end
		end
		for _, write in writers do
			local roomy = Fixtures.Stream(40000)
			write(roomy)
			local size = roomy.N
			for _, room in { 0, 1, 2, 3, 4, size - 3, size - 2, size - 1, size, size + 1 } do
				if room >= 0 then
					local s = Fixtures.Stream(16 + room)
					s.N = 16
					s.Born[1], s.Gen[1], s.Member[1] = 99, 5, "old"
					write(s)
					expect(s.N - 16).toBe(size)
					expect(buffer.readstring(s.Buf, 16, size) == buffer.readstring(roomy.Buf, 0, size)).toBe(true)
					expect({ s.Ends[1], s.Born[1], s.Gen[1], s.Member[1] or false }).toEqual({ s.N, 0, 0, false })
				end
			end
		end
	end)

	it("RPC_RES carries corr, lenRefs, ref count and body; RPC_ERR corr, status and detail", function()
		local s = Fixtures.Stream(4)
		s.RefN = 3
		Records.WriteRpcRes(s, 0x0201, Fixtures.Bytes({ 9, 8, 7 }), 3, { "a", "b" }, 2)
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0003" .. "8104" .. "07" .. "02" .. "090807")
		expect(s.RefCommitted).toBe(2)
		expect(s.Refs[1]).toBe("a")
		expect(s.RefEnds[1]).toBe(2)
		Records.WriteRpcRes(s, 1, Fixtures.Bytes({ 4 }), 1, nil, 0)
		-- The one-byte correlation id makes this reply 5 bytes. A u32 would make it 8.
		expect(Fixtures.Hex(s.Buf, s.Ends[1], s.N - s.Ends[1])).toBe("0003" .. "01" .. "02" .. "04")
		Records.WriteRpcErr(s, 1, Const.Rpc.Busy, nil, 0)
		expect(Fixtures.Hex(s.Buf, s.Ends[2], s.N - s.Ends[2])).toBe("000f" .. "01" .. "02" .. "00")
		Records.WriteRpcErr(s, 2, Const.Rpc.Error, Fixtures.Bytes({ 0x68, 0x69 }), 2)
		expect(Fixtures.Hex(s.Buf, s.Ends[3], s.N - s.Ends[3])).toBe("000f" .. "02" .. "01" .. "02" .. "6869")
		expect(s.Count).toBe(4)
		expect(s.RefEnds[4]).toBe(2)
	end)

	it("DEFINES carries a count and the manifest entries", function()
		local s = Fixtures.Stream(4)
		local entry =
			{ NameTag = 1, Tag0 = 2, Tag1 = 3, C2SHotBase = 1, C2SColdBase = 0, S2CHotBase = 0, S2CColdBase = 128 }
		Records.WriteDefines(s, { entry, entry })
		expect(s.N).toBe(2 + 1 + 2 * Registry.EntrySize(entry))
		expect(Fixtures.Hex(s.Buf, 0, 3)).toBe("000702")
		local back = Registry.ReadEntry(s.Buf, 3, s.N)
		expect(back.S2CColdBase).toBe(128)
	end)

	it("EventHeader / CallHeader write the id (and the corr)", function()
		local b = buffer.create(8)
		expect(Records.EventHeader(b, 0, 300)).toBe(2)
		expect(Records.CallHeader(b, 2, 5, 0x1234)).toBe(5)
		expect(Fixtures.Hex(b, 0, 5)).toBe("ac0205b424")
		expect(Records.WriteFrag).toBe(Frag.WriteRecord)
	end)

	it("BroadcastWrap reframes a unicast record as a bRecord with its refs", function()
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, Fixtures.Bytes({ 0x01, 0xEE }), {})
		Fixtures.Append(src, Fixtures.Bytes({ 0xAC, 0x02, 9, 8, 7 }), { "x", "y" })
		local dst = Fixtures.Stream(4)
		Records.BroadcastWrap(dst, src, 2, 77)
		expect(Fixtures.Hex(dst.Buf, 0, dst.N)).toBe("4d" .. "07" .. "02" .. "090807")
		expect(dst.RefCommitted).toBe(2)
		expect(dst.Refs[2]).toBe("y")
		Records.BroadcastWrap(dst, src, 1, 0)
		expect(Fixtures.Hex(dst.Buf, dst.Ends[1], dst.N - dst.Ends[1])).toBe("00" .. "02" .. "ee")
		expect(dst.RefEnds[2]).toBe(2)
	end)
end)

describe("Parse (server)", function()
	it("stages events by salted id with their record sizes", function()
		local w = world()
		local status = serverParse(w, frame(rec(w, "Hit", 5), rec(w, "Hit", 6)))
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(2)
		expect(staged[1].Member).toBe(w.Member("Hit"))
		expect(staged[1].Player).toBe(w.Player)
		expect(staged[1].Args[1]).toBe(5)
		expect(staged[2].Args[1]).toBe(6)
		expect(staged[1].Bytes).toBe(#rec(w, "Hit", 5))
		expect(staged[1].Heap).toBe(0)
	end)

	it("refuses unknown ids, the wrong lane, unacked and revoked defines", function()
		local w = world()
		expect((serverParse(w, Fixtures.Bytes({ 99, 1 })))).toBe(Status.UnknownId)
		expect((serverParse(w, frame(rec(w, "Aim", 1)), "R"))).toBe(Status.WrongLane)
		expect((serverParse(w, frame(rec(w, "Hit", 1)), "U"))).toBe(Status.WrongLane)
		expect((serverParse(w, frame(rec(w, "Aim", 1)), "U"))).toBe(Status.Ok)
		w.Session.Acks[1] = 1
		expect((serverParse(w, frame(rec(w, "Hit", 1))))).toBe(Status.NotAcked)
		w.Session.Acks[1] = 0
		w.Session.RevokedAt[w.Define] = 99.5 -- revoked 0.5 seconds ago
		table.clear(staged)
		expect((serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 2))))).toBe(Status.Ok)
		expect(#staged).toBe(0)
		-- Even after 10 seconds, drops stay silent until a new grant.
		w.Session.RevokedAt[w.Define] = 90
		expect((serverParse(w, frame(rec(w, "Hit", 1))))).toBe(Status.Ok)
		expect(#staged).toBe(0)
	end)

	it("keeps a revoked define silent whenever its frame arrived (a frame that waited in the backlog)", function()
		local w = world()
		w.Session.RevokedAt[w.Define] = 95 -- 5 seconds before the clock reads 100
		local function parseArrived(arrivedAt: number?)
			local bytes = frame(rec(w, "Hit", 1))
			local ctx = {
				Runtime = w.Server,
				Player = w.Player,
				Session = w.Session,
				Lane = "R",
				Direction = "C2S",
				Broadcast = false,
				Reader = reader(bytes),
				Ids = w.Session.IdsC2S,
				Nested = { Frag = false },
				Events = 0,
				Epoch = nil,
				Seq = 7,
				ArrivedAt = arrivedAt,
			}
			table.clear(staged)
			return Records.Parse(w.Server, ctx, 0, buffer.len(bytes))
		end
		expect(parseArrived(96)).toBe(Status.Ok)
		expect(parseArrived(97.5)).toBe(Status.Ok)
		expect(parseArrived(nil)).toBe(Status.Ok)
		expect(#staged).toBe(0)
	end)

	it("drops one event on a value or race status and keeps the frame", function()
		local w = world()
		local status = serverParse(w, frame(rec(w, "Hit", 0xFF), rec(w, "Hit", 0xFE), rec(w, "Hit", 3)))
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(1)
		expect(staged[1].Args[1]).toBe(3)
		local strike = called("Violations.Strike")
		expect(strike[2]).toBe(w.Player)
		expect(strike[3]).toBe("Range")
		expect(strike[4]).toBe("Rec.Hit")
		-- The race must leave the strike count unchanged.
		expect(count("Violations.Strike")).toBe(1)
		local reasons = {}
		for _, entry in log do
			if entry[1] == "Stats.Drop" then
				table.insert(reasons, entry[2][3])
			end
		end
		expect(reasons).toEqual({ "Value", "InstanceGone" })
		expect(w.Server.Stats.Security["DecodeFailures.Value"]).toBe(1)
		expect(w.Server.Stats.Security["DecodeFailures.Race"]).toBe(1)
	end)

	it("returns a structural status for the whole frame", function()
		local w = world()
		expect((serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 0xFC))))).toBe(Status.Truncated)
		expect((serverParse(w, frame(rec(w, "Hit"))))).toBe(Status.Truncated)
		expect((serverParse(w, Fixtures.Bytes({ 0x80, 0x80, 0x80, 0x01 })))).toBe(Status.VarIntTooLong)
	end)

	it("walks a rate-refused event without staging it", function()
		local w = world()
		behaviour["Bucket.Take"] = false
		local status = serverParse(w, frame(rec(w, "Hit", 0xFF), rec(w, "Hit", 4)))
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(0)
		expect(called("Stats.Drop")[3]).toBe("Rate")
		local refused = called("Violations.RateRefused")
		expect(refused[3]).toBe("EventRate")
		expect(refused[4]).toBe(10)
		expect(count("Violations.Strike")).toBe(0)
	end)

	it("charges both buckets inline exactly as Bucket.Take and Bucket.Refund would, gap credit included", function()
		local Actual = jest.requireActual(Signet.Gate.Bucket)
		-- Use the real Bucket.Take for cases the inline path delegates, including gap
		-- credit.
		behaviour["Bucket.Take"] = Actual.Take
		behaviour["Bucket.Refund"] = Actual.Refund
		local function bucket(rate: number, cap: number, tokens: number, last: number, credit: number, untilAt: number)
			local b = Actual.New(rate, cap, 0)
			b.Tokens, b.Last, b.Credit, b.CreditUntil = tokens, last, credit, untilAt
			return b
		end
		local refused = 0
		local n = 0
		for _, tokens in { 0, 0.5, 1, 4 } do
			for _, credit in { 0, 0.4, 3 } do
				-- At 101 the bucket is ahead of the cached clock, so no refill is due.
				for _, last in { 101, 100, 99.97, 99 } do
					for _, untilAt in { 50, 200 } do
						for _, eventsTokens in { 0, 1, 40 } do
							local w = world()
							local ms = w.Member("Hit")
							local ps = w.Server.PlayerStates[w.Player]
							ps.PerMember[ms] = bucket(10, 30, tokens, last, credit, untilAt)
							Buckets(ps).Events = bucket(600, 600, eventsTokens, last, credit, untilAt)
							local twinM, twinE = table.clone(ps.PerMember[ms]), Buckets(ps).Events()
							serverParse(w, frame(rec(w, "Hit", 1)))
							local expected = Actual.Take(twinM, 1, 100)
							if expected and not Actual.Take(twinE, 1, 100) then
								Actual.Refund(twinM, 1)
								expected = false
							end
							expect(#staged == 1).toBe(expected)
							-- Only server buckets need to track the refill a full
							-- bucket discards as Spilled.
							twinM.Spilled, twinE.Spilled = ps.PerMember[ms].Spilled, Buckets(ps).Events.Spilled
							expect(ps.PerMember[ms]).toEqual(twinM)
							expect(Buckets(ps).Events()).toEqual(twinE)
							refused += if expected then 0 else 1
							n += 1
							table.clear(staged)
						end
					end
				end
			end
		end
		expect(n).toBe(288)
		expect(refused > 0 and refused < n).toBe(true)
	end)

	it("notes the refill that finds a bucket full, for the gap credit", function()
		local Actual = jest.requireActual(Signet.Gate.Bucket)
		local w = world()
		local ms = w.Member("Hit")
		local ps = w.Server.PlayerStates[w.Player]
		ps.PerMember[ms], Buckets(ps).Events = Actual.New(10, 30, 98), Actual.New(600, 1200, 98)
		ps.PerMember[ms].Tokens, Buckets(ps).Events.Tokens = 25, 1000
		serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 2)))
		expect({ ps.PerMember[ms].Tokens, ps.PerMember[ms].Spilled }).toEqual({ 28, 15 })
		expect({ Buckets(ps).Events.Tokens, Buckets(ps).Events.Spilled }).toEqual({ 1198, 1000 })
	end)

	it("gives a member's bucket, made at its first event, the credit of the last gap as of that gap", function()
		local w = world()
		local ps = w.Server.PlayerStates[w.Player]
		ps.Gap, ps.GapAt = 3, 95
		serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 2)))
		expect(count("Bucket.Credit")).toBe(1)
		local args = called("Bucket.Credit")
		expect(args[1]).toBe(ps.PerMember[w.Member("Hit")])
		expect({ args[2], args[3] }).toEqual({ 3, 95 })
	end)

	it("refunds the per-event token when the global events bucket refuses", function()
		local w = world()
		local takes = 0
		behaviour["Bucket.Take"] = function(bucket)
			takes += 1
			-- Player buckets from Gate/Bank have no Kind.
			return bucket.Kind ~= nil
		end
		serverParse(w, frame(rec(w, "Hit", 1)))
		expect(takes).toBe(2)
		expect(count("Bucket.Refund")).toBe(1)
		expect(called("Violations.RateRefused")[4]).toBe(600)
		expect(#staged).toBe(0)
	end)

	it("caps events per frame at Limits.EventsPerFrame", function()
		local w = world({ EventsPerFrame = 2 })
		expect((serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 2))))).toBe(Status.Ok)
		expect((serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 2), rec(w, "Hit", 3))))).toBe(Status.TooManyEvents)
	end)

	it("counts call records toward Limits.EventsPerFrame too", function()
		local w = world({ EventsPerFrame = 2 })
		expect((serverParse(w, frame(rec(w, "Buy", 1, 7, 8), rec(w, "Hit", 2))))).toBe(Status.Ok)
		table.clear(staged)
		local status = serverParse(w, frame(rec(w, "Buy", 1, 7, 8), rec(w, "Buy", 2, 7, 8), rec(w, "Hit", 3)))
		expect(status).toBe(Status.TooManyEvents)
	end)

	it(
		"admits, counts and charges each record of a run of one id, whatever its codec (a client's loop is not its)",
		function()
			for _, global in { 1, 200 } do
				local w = world({ EventsPerFrame = 3 })
				local ms = w.Member("Hit")
				w.Record.ByPath.Hit.Payload.C2S._EncodeMode = "Plain"
				w.Server.Registry.C2S[ms.GlobalC2S] = nil
				ms.GlobalC2S = global
				w.Server.Registry.C2S[global] = ms
				local one = rec(w, "Hit", 1)
				expect(#one).toBe(if global == 1 then 2 else 3)
				local takes = 0
				behaviour["Bucket.Take"] = function()
					takes += 1
					return true
				end
				table.clear(staged)
				expect((serverParse(w, frame(one, one, one)))).toBe(Status.Ok)
				expect(takes).toBe(6)
				expect(#staged).toBe(3)
				for _, e in staged do
					expect(e.Player).toBe(w.Player)
				end
				expect((serverParse(w, frame(one, one, one, one)))).toBe(Status.TooManyEvents)
			end
		end
	)

	it("takes 1 per-member token and Cost global tokens per event and per call", function()
		local w = world()
		w.Record.ByPath.Hit.Options.Cost = 5
		w.Record.ByPath.Buy.Options.Cost = 3
		local takes = {}
		behaviour["Bucket.Take"] = function(bucket, cost)
			table.insert(takes, { bucket.Kind or "events", cost })
			return true
		end
		expect((serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Buy", 1, 7, 8))))).toBe(Status.Ok)
		expect(takes).toEqual({ { "bucket", 1 }, { "events", 5 }, { "bucket", 1 }, { "events", 3 } })
	end)

	it("answers only a few rate-refused calls per frame; the rest are walked and dropped unstaged", function()
		local w = world()
		behaviour["Bucket.Take"] = false
		local parts = {}
		for i = 1, 20 do
			table.insert(parts, rec(w, "Buy", i, 7, 8))
		end
		expect((serverParse(w, frame(table.unpack(parts))))).toBe(Status.Ok)
		expect(#staged).toBe(8)
		for _, call in staged do
			expect(call.Verdict).toBe(Const.Rpc.Rate)
		end
	end)

	it("feeds every rate-refused call to the sustained RpcRate rule with the rate that refused it", function()
		local w = world()
		behaviour["Bucket.Take"] = false
		local parts = {}
		for i = 1, 20 do
			table.insert(parts, rec(w, "Buy", i, 7, 8))
		end
		expect((serverParse(w, frame(table.unpack(parts))))).toBe(Status.Ok)
		expect(count("Violations.RateRefused")).toBe(20)
		local refused = called("Violations.RateRefused")
		expect(refused[2]).toBe(w.Player)
		expect(refused[3]).toBe("RpcRate")
		expect(refused[4]).toBe(10)
		expect(count("Violations.Strike")).toBe(0)
		-- A refusal by the global events bucket must identify the global rate.
		table.clear(log)
		behaviour["Bucket.Take"] = function(bucket)
			-- Player buckets from Gate/Bank have no Kind.
			return bucket.Kind ~= nil
		end
		serverParse(w, frame(rec(w, "Buy", 1, 7, 8)))
		expect(called("Violations.RateRefused")[3]).toBe("RpcRate")
		expect(called("Violations.RateRefused")[4]).toBe(600)
		-- An admitted call should report no refusal.
		table.clear(log)
		behaviour["Bucket.Take"] = true
		serverParse(w, frame(rec(w, "Buy", 1, 7, 8)))
		expect(count("Violations.RateRefused")).toBe(0)
	end)

	it("strikes a decoy event before rate admission: walked, staged nowhere, counted", function()
		local w = world()
		w.Server.Stats.Security.Decoys = 0
		w.Member("Hit").Decoy = true
		-- Make every bucket refuse so an admission check would hide the decoy.
		behaviour["Bucket.Take"] = false
		local status = serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 0xFF)))
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(0)
		expect(w.Server.Stats.Security.Decoys).toBe(2)
		expect(count("Violations.Strike")).toBe(2)
		local strike = called("Violations.Strike")
		expect(strike[2]).toBe(w.Player)
		expect(strike[3]).toBe("Decoy")
		expect(strike[4]).toBe("Rec.Hit")
		-- Decoy detection must happen before rate limits can hide the record.
		expect(count("Bucket.Take")).toBe(0)
		expect(count("Violations.RateRefused")).toBe(0)
		expect(count("Stats.Drop")).toBe(0)
	end)

	it("strikes a decoy call without staging or answering it, idempotency key or not", function()
		local w = world({ Idempotent = true })
		w.Server.Stats.Security.Decoys = 0
		w.Member("Buy").Decoy = true
		local status = serverParse(w, frame(rec(w, "Buy", 1, 1, 0x61, 7, 8), rec(w, "Buy", 2, 0, 7, 8)))
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(0)
		expect(w.Server.Stats.Security.Decoys).toBe(2)
		expect(count("Violations.Strike")).toBe(2)
		expect(called("Violations.Strike")[3]).toBe("Decoy")
		expect(called("Violations.Strike")[4]).toBe("Rec.Buy")
		expect(count("Bucket.Take")).toBe(0)
	end)

	it("keeps a structurally broken decoy record structural and the per-frame cap first", function()
		local w = world({ EventsPerFrame = 1 })
		w.Server.Stats.Security.Decoys = 0
		w.Member("Hit").Decoy = true
		expect((serverParse(w, frame(rec(w, "Hit", 0xFC))))).toBe(Status.Truncated)
		expect(count("Violations.Strike")).toBe(0)
		expect((serverParse(w, frame(rec(w, "Hit", 1), rec(w, "Hit", 2))))).toBe(Status.TooManyEvents)
		expect(w.Server.Stats.Security.Decoys).toBe(1)
	end)

	it("drops a U record of a define whose DEFINE_ACK is still pending silently, R stays structural", function()
		local w = world()
		w.Session.Acks = {}
		local status = serverParse(w, frame(rec(w, "Aim", 1)), "U")
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(0)
		expect((serverParse(w, frame(rec(w, "Hit", 1)), "R"))).toBe(Status.NotAcked)
		-- A mismatch is a definite answer, so even U must report NotAcked.
		w.Session.Acks = { [1] = 1 }
		expect((serverParse(w, frame(rec(w, "Aim", 1)), "U"))).toBe(Status.NotAcked)
		-- In Studio a reload can fix the mismatch before the new DEFINE_ACK arrives.
		w.Server.Studio = true
		expect((serverParse(w, frame(rec(w, "Aim", 1)), "U"))).toBe(Status.Ok)
		expect(#staged).toBe(0)
		expect((serverParse(w, frame(rec(w, "Hit", 1)), "R"))).toBe(Status.NotAcked)
	end)

	it("stages calls with corr, idempotency key and the token verdict", function()
		local w = world({ Idempotent = true })
		local status = serverParse(w, frame(rec(w, "Buy", 0xB4, 0x24, 3, 0x61, 0x62, 0x63, 7, 8)))
		expect(status).toBe(Status.Ok)
		expect(staged[1].Kind).toBe("Call")
		expect(staged[1].Corr).toBe(0x1234)
		expect(staged[1].Key).toBe("abc")
		expect(staged[1].Verdict).toBe(0)
		expect(staged[1].Args).toEqual({ 7, 8 })
		table.clear(staged)
		behaviour["Bucket.Take"] = false
		serverParse(w, frame(rec(w, "Buy", 1, 1, 0x61, 7, 8)))
		expect(staged[1].Verdict).toBe(Const.Rpc.Rate)
		expect(staged[1].Args).toEqual({})
	end)

	it("takes an idempotent call without arguments, whose key ends the frame", function()
		local w = world({ Idempotent = true })
		w.Record.ByPath.Buy.Request.C2S = u8Codec(0)
		expect((serverParse(w, frame(rec(w, "Buy", 1, 2, 0x61, 0x62))))).toBe(Status.Ok)
		expect({ #staged, staged[1].Key, staged[1].Argc }).toEqual({ 1, "ab", 0 })
		expect((serverParse(w, frame(rec(w, "Buy", 1, 3, 0x61, 0x62))))).toBe(Status.Truncated)
	end)

	it("reads the arguments of a call it does not stage with nothing kept, and the next record as ever", function()
		local w = world({ Idempotent = true })
		local request, seen = w.Record.ByPath.Buy.Request.C2S, {}
		local decode = request.Decode
		request.Decode = function(r, ...)
			table.insert(seen, r.Skip)
			return decode(r, ...)
		end
		expect((serverParse(w, frame(rec(w, "Buy", 1, 0, 7, 8), rec(w, "Hit", 9))))).toBe(Status.Ok)
		expect(seen).toEqual({ true })
		expect(staged[1].Args).toEqual({ 9 })
	end)

	it("drops a call with a bad idempotency key (no reply) and strikes", function()
		local w = world({ Idempotent = true })
		local status = serverParse(w, frame(rec(w, "Buy", 1, 0, 7, 8), rec(w, "Hit", 9)))
		expect(status).toBe(Status.Ok)
		expect(#staged).toBe(1)
		expect(staged[1].Member).toBe(w.Member("Hit"))
		expect(called("Violations.Strike")[3]).toBe("Range")
		expect((serverParse(w, frame(rec(w, "Buy", 1, 65), table.create(65, 1), { 7, 8 })))).toBe(Status.Ok)
		expect(count("Violations.Strike")).toBe(2)
		-- A game may save call.Key in a DataStore, which rejects invalid UTF-8.
		expect((serverParse(w, frame(rec(w, "Buy", 1, 3, 0x61, 0xFF, 0x62, 7, 8), rec(w, "Hit", 9))))).toBe(Status.Ok)
		expect(count("Violations.Strike")).toBe(3)
		expect(#staged).toBe(2)
		expect(staged[2].Member).toBe(w.Member("Hit"))
		expect((serverParse(w, frame(rec(w, "Buy", 1, 3, 0x61, 0xC3, 0xA9, 7, 8))))).toBe(Status.Ok)
		expect(staged[3].Key).toBe("a\195\169")
	end)

	it("requires every vararg ref to be consumed", function()
		local w = world()
		expect((serverParse(w, frame(rec(w, "Hit", 0xFD)), "R", { "inst" }))).toBe(Status.Ok)
		expect(staged[1].Args[1]).toBe("inst")
		expect((serverParse(w, frame(rec(w, "Hit", 1)), "R", { "extra" }))).toBe(Status.LeftoverRefs)
		expect((serverParse(w, frame(rec(w, "Hit", 0xFD)), "R", {}))).toBe(Status.RefsShort)
	end)

	it("hands latest records to Datagram.AcceptLatest with the frame seq", function()
		local w = world()
		w.Record.ByPath.Aim.Options.Delivery = "Latest"
		behaviour["Datagram.AcceptLatest"] = false
		expect((serverParse(w, frame(rec(w, "Aim", 4)), "U"))).toBe(Status.Ok)
		local accept = called("Datagram.AcceptLatest")
		expect(accept[2]).toBe("U")
		expect(accept[3]).toBe(w.Member("Aim"))
		expect(accept[6]).toBe(7)
		expect(#staged).toBe(0)
		expect(called("Stats.Drop")[3]).toBe("LatestOlder")
	end)
end)

describe("Parse control (server)", function()
	it("an Await session's frame must open with CONFIRM", function()
		local w = world({ State = "Await" })
		expect((serverParse(w, frame(rec(w, "Hit", 1))))).toBe(19)
		local confirm = frame({ 0, CTRL.Confirm, 1, 2, 3, 4, 5, 6, 7, 8, 1 }, rec(w, "Hit", 1))
		expect((serverParse(w, confirm))).toBe(Status.Ok)
		local args = called("Server.OnConfirm")
		expect(args[2]).toBe(w.Session)
		expect(Fixtures.Hex(args[3])).toBe("0102030405060708")
		expect(args[4]).toBe(1)
		behaviour["Server.OnConfirm"] = Status.BadControl
		expect((serverParse(w, confirm))).toBe(Status.BadControl)
	end)

	it("parses DEFINE_ACK and bounds its count by the manifest", function()
		local w = world()
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.DefineAck, 1, 1, 0 })))).toBe(Status.Ok)
		expect(called("Server.OnDefineAck")[3]).toEqual({ { Slot = 1, Status = 0 } })
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.DefineAck, 2, 1, 0, 2, 0 })))).toBe(Status.BadControl)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.DefineAck, 0 })))).toBe(Status.BadControl)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.DefineAck, 1, 1 })))).toBe(Status.Truncated)
	end)

	it("hands RPC_RES, RPC_ERR and RPC_CANCEL to Rpc and continues after the reply body", function()
		local w = world()
		behaviour["Rpc.OnResponse"] = function(_rt, _session, _corr, _status, r, _start, _len, refCount)
			r.RefCursor += refCount
			return Status.Ok
		end
		local status = serverParse(
			w,
			frame(
				{ 0, CTRL.RpcRes, 0xA2, 0x22, 5, 1, 0xAA, 0xBB },
				{ 0, CTRL.RpcErr, 3, Const.Rpc.Error, 1, 0x21 },
				{ 0, CTRL.RpcCancel, 9 },
				rec(w, "Hit", 1)
			),
			"R",
			{ "inst" }
		)
		expect(status).toBe(Status.Ok)
		local replies = {}
		for _, entry in log do
			if entry[1] == "Rpc.OnResponse" then
				table.insert(replies, entry[2])
			end
		end
		local res = replies[1]
		expect(res[1] == w.Server).toBe(true)
		expect(res[2] == w.Session).toBe(true)
		expect(res[3]).toBe(0x1122)
		expect(res[4]).toBe(Const.Rpc.Ok)
		expect(res[6]).toBe(6)
		expect(res[7]).toBe(2)
		expect(res[8]).toBe(1)
		expect(replies[2][3]).toBe(3)
		expect(replies[2][4]).toBe(Const.Rpc.Error)
		expect(replies[2][6]).toBe(13)
		expect(replies[2][7]).toBe(1)
		expect(replies[2][8]).toBe(0)
		expect(called("Rpc.OnCancel")[3]).toBe(9)
		expect(#staged).toBe(1)
		behaviour["Rpc.OnResponse"] = Status.Malformed
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcRes, 1, 0 })))).toBe(Status.Malformed)
		behaviour["Rpc.OnResponse"] = nil
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcRes, 1, 9, 1 })))).toBe(Status.Truncated)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcRes, 1, 1 })))).toBe(Status.Truncated)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcRes, 1, 1, 0 })))).toBe(Status.Malformed)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcRes, 1, 1, 2 })))).toBe(Status.RefsShort)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcErr, 1, Const.Rpc.Ok, 0 })))).toBe(Status.Malformed)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcErr, 1, 7, 0 })))).toBe(Status.Malformed)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcErr, 1 })))).toBe(Status.Truncated)
	end)

	it("refuses server-only types, reserved types and control on datagram lanes", function()
		local w = world()
		for _, ctrlType in { CTRL.Rekey, CTRL.Defines, CTRL.Live, CTRL.Rehello, CTRL.Quarantined, CTRL.Limits, 13, 255 } do
			expect((serverParse(w, Fixtures.Bytes({ 0, ctrlType, 0, 0, 0 })))).toBe(Status.BadControl)
		end
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcCancel, 1 }), "U"))).toBe(Status.BadControl)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcErr, 1, 2, 0 }), "U"))).toBe(Status.BadControl)
		-- Control type 5 is reserved.
		expect((serverParse(w, Fixtures.Bytes({ 0, 5, 1, 0 })))).toBe(Status.BadControl)
	end)

	it("takes one event off the uncharged ones for each control record", function()
		local w = world()
		local ps = w.Server.PlayerStates[w.Player]
		local before = ps.Uncharged
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.RpcCancel, 1, 0, CTRL.RpcCancel, 2 })))).toBe(Status.Ok)
		expect(count("Rpc.OnCancel")).toBe(2)
		expect(before - ps.Uncharged).toBe(2)
	end)

	it("reassembles a FRAG'd record across frames and stages it once complete", function()
		local w = world()
		w.Record.ByPath.Hit.Payload.C2S = u8Codec(400)
		local body = table.create(400, 3)
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, frame(rec(w, "Hit", table.unpack(body))))
		local frames, charged = 0, 0
		local ps = w.Server.PlayerStates[w.Player]
		while src.HeadOff < src.Ends[1] do
			local dst = Fixtures.Stream(16)
			expect(Frag.Split(dst, src, 1, 150, false) > 0).toBe(true)
			local f = buffer.create(dst.N)
			buffer.copy(f, 0, dst.Buf, 0, dst.N)
			expect((serverParse(w, f))).toBe(Status.Ok)
			frames += 1
			charged = math.max(charged, ps.Memory)
		end
		expect(frames >= 3).toBe(true)
		expect(#staged).toBe(1)
		expect(#staged[1].Args).toBe(400)
		expect(w.Session.Reasm).toBeNil()
		expect(next(w.Server.ReasmOpen)).toBeNil()
		-- The declared total must count towards the memory ceiling only while
		-- reassembly is open.
		expect(charged).toBe(src.Ends[1])
		expect(ps.Memory).toBe(0)
	end)

	it("keeps a reassembled record of a revoked define silent, however late its chunks arrive", function()
		local w = world()
		w.Record.ByPath.Hit.Payload.C2S = u8Codec(400)
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, frame(rec(w, "Hit", table.unpack(table.create(400, 3)))))
		local chunks = {}
		while src.HeadOff < src.Ends[1] do
			local dst = Fixtures.Stream(16)
			Frag.Split(dst, src, 1, 150, false)
			local f = buffer.create(dst.N)
			buffer.copy(f, 0, dst.Buf, 0, dst.N)
			table.insert(chunks, f)
		end
		expect(#chunks >= 3).toBe(true)
		-- Revoke the define while the upload is in progress.
		w.Session.RevokedAt[w.Define] = 99
		local function parseArrived(f: buffer, arrivedAt: number): number
			local ctx = {
				Runtime = w.Server,
				Player = w.Player,
				Session = w.Session,
				Lane = "R",
				Direction = "C2S",
				Broadcast = false,
				Reader = reader(f),
				Ids = w.Session.IdsC2S,
				Nested = { Frag = false },
				Events = 0,
				Epoch = nil,
				Seq = 7,
				ArrivedAt = arrivedAt,
			}
			return Records.Parse(w.Server, ctx, 0, buffer.len(f))
		end
		for i, f in chunks do
			-- The client can send before it learns of REVOKE. Let the first chunk
			-- arrive 0.5 seconds after revocation and the last 6 seconds after.
			expect(parseArrived(f, if i == 1 then 99.5 else 105)).toBe(Status.Ok)
		end
		expect(#staged).toBe(0)
		for i, f in chunks do
			expect(parseArrived(f, if i == 1 then 99.5 elseif i < #chunks then 105 else 110)).toBe(Status.Ok)
		end
		expect(#staged).toBe(0)
	end)

	it("abandons a reassembly silently at the memory ceiling, and DropReassembly releases a charge", function()
		local w = world({ MemoryCeiling = 300 })
		w.Record.ByPath.Hit.Payload.C2S = u8Codec(400)
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, frame(rec(w, "Hit", table.unpack(table.create(400, 3)))))
		local function chunk(): buffer
			local dst = Fixtures.Stream(16)
			Frag.Split(dst, src, 1, 150, false)
			local f = buffer.create(dst.N)
			buffer.copy(f, 0, dst.Buf, 0, dst.N)
			return f
		end
		expect((serverParse(w, chunk()))).toBe(Status.Ok)
		expect(w.Session.Reasm).toBeNil()
		expect(w.Server.Stats.Security.FragAbandoned).toBe(1)
		expect(w.Server.Stats.Security.MemoryCeilingHits).toBe(1)
		expect((serverParse(w, chunk()))).toBe(Status.Ok)
		expect(#staged).toBe(0)
		local ps = w.Server.PlayerStates[w.Player]
		expect(ps.Memory).toBe(0)

		local open = world()
		open.Record.ByPath.Hit.Payload.C2S = u8Codec(400)
		local again = Fixtures.Stream(16)
		Fixtures.Append(again, frame(rec(open, "Hit", table.unpack(table.create(400, 3)))))
		local dst = Fixtures.Stream(16)
		Frag.Split(dst, again, 1, 150, false)
		local f = buffer.create(dst.N)
		buffer.copy(f, 0, dst.Buf, 0, dst.N)
		expect((serverParse(open, f))).toBe(Status.Ok)
		local openPs = open.Server.PlayerStates[open.Player]
		expect(openPs.Memory).toBe(again.Ends[1])
		Records.DropReassembly(open.Server, open.Session)
		expect(open.Session.Reasm).toBeNil()
		expect(openPs.Memory).toBe(0)
	end)

	-- Parse the first of three client chunks to leave reassembly open on the server.
	local function opened()
		local w = world()
		w.Record.ByPath.Hit.Payload.C2S = u8Codec(400)
		w.Server.Sessions[w.Player] = w.Session
		local src = Fixtures.Stream(16)
		Fixtures.Append(src, frame(rec(w, "Hit", table.unpack(table.create(400, 3)))))
		local dst = Fixtures.Stream(16)
		Frag.Split(dst, src, 1, 150, false)
		local f = buffer.create(dst.N)
		buffer.copy(f, 0, dst.Buf, 0, dst.N)
		expect((serverParse(w, f))).toBe(Status.Ok)
		expect(w.Session.Reasm).never.toBeNil()
		return w
	end

	it("the Heartbeat expires the reassemblies it lists, per runtime, and forgets a closed session", function()
		local w, other = opened(), opened()
		Records.ExpireReassembly(w.Server, 100)
		expect(w.Session.Reasm).never.toBeNil()
		local rest = w.Session.Reasm.Total - w.Session.Reasm.Got
		Records.ExpireReassembly(w.Server, 1e6)
		expect(w.Session.Reasm).toBeNil()
		expect({ rest > 200, w.Session.FragRest }).toEqual({ true, rest })
		expect(w.Server.Stats.Security.FragAbandoned).toBe(1)
		expect(w.Server.PlayerStates[w.Player].Memory).toBe(0)
		expect(other.Session.Reasm).never.toBeNil()
		other.Server.Sessions[other.Player] = nil
		Records.ExpireReassembly(other.Server, 1e6)
		expect(other.Server.Stats.Security.FragAbandoned).toBe(0)
		other.Server.Sessions[other.Player] = other.Session
		Records.ExpireReassembly(other.Server, 1e6)
		expect(other.Session.Reasm).never.toBeNil()
	end)

	it("lists an open reassembly on its own runtime: a server dropped mid-upload is collectable", function()
		local alive = setmetatable({}, { __mode = "v" })
		do
			local w = opened()
			expect(w.Server.ReasmOpen[w.Session]).toBe(true)
			alive.Server = w.Server
		end
		-- Lune cannot force collection. Allocate until successive weak references
		-- clear.
		for _ = 1, 3 do
			local canary = setmetatable({ {} }, { __mode = "v" })
			local n = 0
			while canary[1] ~= nil and n < 5e7 do
				local _ = table.create(256)
				n += 1
			end
			expect(canary[1]).toBeNil()
		end
		expect(alive.Server).toBeNil()
	end)

	it("refuses a FRAG inside a reassembled record and a continuation with nothing open", function()
		local w = world()
		local inner = Fixtures.Stream(16)
		Frag.WriteRecord(inner, Const.FragFlags.First + Const.FragFlags.Last, 1, Fixtures.Bytes({ 1 }), 0, 1)
		local innerBytes = buffer.create(inner.N)
		buffer.copy(innerBytes, 0, inner.Buf, 0, inner.N)
		local outer = Fixtures.Stream(16)
		Frag.WriteRecord(outer, Const.FragFlags.First + Const.FragFlags.Last, inner.N, innerBytes, 0, inner.N)
		local f = buffer.create(outer.N)
		buffer.copy(f, 0, outer.Buf, 0, outer.N)
		expect((serverParse(w, f))).toBe(Status.NestedFrag)
		w.Session.Reasm = nil
		local continuation = Fixtures.Bytes({ 0, CTRL.Frag, Const.FragFlags.Last, 1, 7 })
		expect((serverParse(w, continuation))).toBe(Status.Frag)
		w.Session.Lossy = true
		expect((serverParse(w, continuation))).toBe(Status.Ok) -- silent while Lossy
		expect(w.Session.FragRest).toBe(0)
	end)

	it("refuses more than one record in a FRAG, and tells a FRAG cut short from a wrong one", function()
		local function wrapped(...: { number }): buffer
			local w = world()
			local inner, outer = frame(...), Fixtures.Stream(16)
			local n = buffer.len(inner)
			Frag.WriteRecord(outer, Const.FragFlags.First + Const.FragFlags.Last, n, inner, 0, n)
			local f = buffer.create(outer.N)
			buffer.copy(f, 0, outer.Buf, 0, outer.N)
			return (serverParse(w, f)) :: any
		end
		local w = world()
		expect(wrapped(rec(w, "Hit", 1))).toBe(Status.Ok)
		expect(wrapped(rec(w, "Hit", 1), rec(w, "Hit", 2))).toBe(Status.Reassembly)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.Frag, Const.FragFlags.Last, 5, 7 })))).toBe(Status.Truncated)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.Frag, 0x80, 1, 7 })))).toBe(Status.Malformed)
	end)

	it("takes 64 KB behind the longest head of a call, and not a byte more", function()
		for total, status in { [65536 + 71] = Status.Ok, [65536 + 72] = Status.Frag } do
			local w = world()
			local s = Fixtures.Stream(16)
			Frag.WriteRecord(s, Const.FragFlags.First, total, buffer.create(100), 0, 100)
			local f = buffer.create(s.N)
			buffer.copy(f, 0, s.Buf, 0, s.N)
			expect({ total, (serverParse(w, f)) }).toEqual({ total, status })
		end
	end)

	it("takes the rest of a record the server gave up on, to the byte, with its refs, and nothing more", function()
		local w = opened()
		Records.ExpireReassembly(w.Server, 1e6)
		local rest = w.Session.FragRest
		local LAST = Const.FragFlags.Last
		local function parse(flags: number, len: number, refN: number?, refs: { any }?): number
			local s = Fixtures.Stream(16)
			Frag.WriteRecord(s, flags, nil, buffer.create(len), 0, len, refN)
			local f = buffer.create(s.N)
			buffer.copy(f, 0, s.Buf, 0, s.N)
			return (serverParse(w, f, "R", refs))
		end
		-- Only a final chunk can supply the last byte.
		expect(parse(0, rest)).toBe(Status.Frag)
		expect(parse(LAST, rest - 1)).toBe(Status.Frag)
		expect(parse(0, rest + 1)).toBe(Status.Frag)
		expect(parse(0, 0)).toBe(Status.Frag)
		expect(w.Session.FragRest).toBe(rest)
		expect(parse(0, rest - 5)).toBe(Status.Ok)
		expect(parse(LAST, 5, 2, { "a" })).toBe(Status.RefsShort)
		expect(w.Session.FragRest).toBe(0)
		w.Session.FragRest = 5
		-- Three refs arrive but the record names only two.
		expect(parse(LAST, 5, 2, { "a", "b", "c" })).toBe(Status.LeftoverRefs)
		w.Session.FragRest = 5
		expect(parse(LAST, 5, 2, { "a", "b" })).toBe(Status.Ok)
		expect(parse(LAST, 1)).toBe(Status.Frag)
		expect(parse(LAST, 0)).toBe(Status.Frag) -- no reassembly open
		w.Session.FragRest = 5
		local s = Fixtures.Stream(16)
		Frag.WriteRecord(s, Const.FragFlags.First, 200, buffer.create(100), 0, 100)
		local f = buffer.create(s.N)
		buffer.copy(f, 0, s.Buf, 0, s.N)
		expect((serverParse(w, f))).toBe(Status.Ok)
		expect(w.Session.FragRest).toBe(0) -- new record started
		expect(#staged).toBe(0)
	end)

	it("refuses a payload that opens with the retired ZSTD record (control type 5) and stages nothing", function()
		local w = world()
		-- A varint length of 129 follows control type 5.
		local records = { { 0, 5, 0x81, 0x01 } }
		for i = 1, 3 do
			table.insert(records, rec(w, "Hit", i))
		end
		expect((serverParse(w, frame(table.unpack(records))))).toBe(Status.BadControl)
		expect(#staged).toBe(0)
		expect(called("Bucket.Debit")).toBeNil()
	end)
end)

-- Prefix one member's bodies with 0, BATCH, its salted id and the record count.
local function batch(w, path: string, bodies: { { number } }): { number }
	local head = rec(w, path)
	local out = { 0, CTRL.Batch }
	table.move(head, 1, #head, 3, out)
	table.insert(out, #bodies)
	for _, body in bodies do
		table.move(body, 1, #body, #out + 1, out)
	end
	return out
end

describe("Parse an Unordered member's record", function()
	-- Give Hit Unordered delivery. Its id precedes a u32 record number and a one-byte
	-- body.
	local function unordered(w)
		w.Record.ByPath.Hit.Options.Delivery = "Unordered"
		return w.Member("Hit")
	end
	local function numbered(n: number, value: number): { number }
		return { n % 256, n // 256 % 256, n // 65536 % 256, n // 16777216, value }
	end
	local function one(w, n: number, value: number): { number }
		local out = rec(w, "Hit")
		table.move(numbered(n, value), 1, 5, #out + 1, out)
		return out
	end
	-- Reuse the same context for the next frame as Gate does.
	local function again(w, ctx, bytes: buffer): number
		ctx.Reader = reader(bytes)
		return Records.Parse(w.Server, ctx, 0, buffer.len(bytes))
	end
	-- Collect calls to Datagram.AcceptUnordered and bucket debits in execution order.
	local function steps(): { string }
		local out = {}
		for _, entry in log do
			if entry[1] == "Datagram.AcceptUnordered" then
				table.insert(out, `{entry[2][2]} {entry[2][5]} {if entry[2][6] then "counted" else "read"}`)
			elseif entry[1] == "Bucket.Take" then
				table.insert(out, "take")
			end
		end
		return out
	end

	it("reads the number ahead of the body, asks before any rate take and records it at delivery", function()
		local w = world()
		local ms = unordered(w)
		expect((serverParse(w, frame(one(w, 3000000513, 7))))).toBe(Status.Ok)
		expect(#staged).toBe(1)
		expect(staged[1].Args).toEqual({ 7 })
		expect(staged[1].Bytes).toBe(#rec(w, "Hit") + 5)
		expect(steps()).toEqual({ "R 3000000513 read", "take", "take", "R 3000000513 counted" })
		local asked = called("Datagram.AcceptUnordered")
		expect(asked[3]).toBe(ms)
		expect(asked[4]).toBe(w.Player)
		-- Check that the datagram copy follows the same rule and that no other lane
		-- qualifies.
		table.clear(log)
		expect((serverParse(w, frame(one(w, 514, 8)), "U"))).toBe(Status.Ok)
		expect(steps()).toEqual({ "U 514 read", "take", "take", "U 514 counted" })
	end)

	it("walks a copy whose twin was delivered: nothing staged, charged, counted or recorded", function()
		local w = world()
		unordered(w)
		behaviour["Datagram.AcceptUnordered"] = function(_rt, _lane, _ms, _player, n)
			return n ~= 1
		end
		expect((serverParse(w, frame(one(w, 1, 7), one(w, 2, 8), one(w, 1, 9))))).toBe(Status.Ok)
		expect(#staged).toBe(1)
		expect(staged[1].Args).toEqual({ 8 })
		-- The window follows reliable copies even when they are duplicates. Count all
		-- three in frame order.
		expect(steps()).toEqual({
			"R 1 read",
			"R 2 read",
			"take",
			"take",
			"R 1 read",
			"R 1 counted",
			"R 2 counted",
			"R 1 counted",
		})
		expect(called("Stats.Drop")).toBeNil()
		expect(called("Violations.Strike")).toBeNil()
		-- A dropped datagram copy must leave no mark on the window.
		table.clear(log)
		table.clear(staged)
		expect((serverParse(w, frame(one(w, 1, 7), one(w, 2, 8), one(w, 1, 9)), "U"))).toBe(Status.Ok)
		expect(#staged).toBe(1)
		expect(steps()).toEqual({ "U 1 read", "U 2 read", "take", "take", "U 1 read", "U 2 counted" })
	end)

	it("does not record the number of a copy it refuses: no rate token, a value that does not fit", function()
		local w = world()
		unordered(w)
		behaviour["Bucket.Take"] = false
		expect((serverParse(w, frame(one(w, 4, 7))))).toBe(Status.Ok)
		expect(steps()).toEqual({ "R 4 read", "take" })
		behaviour["Bucket.Take"] = nil
		table.clear(log)
		expect((serverParse(w, frame(one(w, 5, 0xFF))))).toBe(Status.Ok)
		expect(steps()).toEqual({ "R 5 read", "take", "take" })
		expect(#staged).toBe(0)
	end)

	it("records a frame's numbers when its parse ends well: a frame refused later records none", function()
		local w = world()
		unordered(w)
		local status, ctx = serverParse(w, frame(one(w, 7, 1), one(w, 8, 2), one(w, 9, 0xFC)))
		expect(status).toBe(Status.Truncated)
		expect(steps()).toEqual({ "R 7 read", "take", "take", "R 8 read", "take", "take", "R 9 read", "take", "take" })
		-- Each later frame must record only its own numbers, once each.
		table.clear(log)
		expect(again(w, ctx, frame(one(w, 7, 1), one(w, 8, 2)))).toBe(Status.Ok)
		expect(again(w, ctx, frame(one(w, 9, 3)))).toBe(Status.Ok)
		expect(steps()).toEqual({
			"R 7 read",
			"take",
			"take",
			"R 8 read",
			"take",
			"take",
			"R 7 counted",
			"R 8 counted",
			"R 9 read",
			"take",
			"take",
			"R 9 counted",
		})
	end)

	it("records nothing of a frame whose refs are left over", function()
		local w = world()
		unordered(w)
		local status = serverParse(w, frame(one(w, 7, 1)), "R", { workspace })
		expect(status).toBe(Status.LeftoverRefs)
		expect(steps()).toEqual({ "R 7 read", "take", "take" })
	end)

	it("leaves nothing of a parse that threw for the next frame", function()
		local w = world()
		unordered(w)
		local _, ctx = serverParse(w, frame(one(w, 6, 0)))
		behaviour["Datagram.AcceptUnordered"] = function(_rt, _lane, _ms, _player, n)
			if n == 9 then
				error("thrown inside a parse")
			end
			return true
		end
		local ok = pcall(again, w, ctx, frame(one(w, 7, 1), one(w, 9, 2)))
		expect(ok).toBe(false)
		table.clear(log)
		expect(again(w, ctx, frame(one(w, 8, 3)))).toBe(Status.Ok)
		expect(steps()).toEqual({ "R 8 read", "take", "take", "R 8 counted" })
	end)

	it("charges a BATCH's elements one by one, each after its number is read", function()
		local w = world()
		local ms = unordered(w)
		-- Give the buckets enough tokens that batchRun would debit a Reliable run
		-- before reading the records.
		local ps = w.Server.PlayerStates[w.Player]
		Buckets(ps).Events.Tokens, Buckets(ps).Events.Last = 10, 100
		ps.PerMember[ms] = { Kind = "member", Tokens = 10, Last = 100, Rate = 0, Cap = 10 }
		behaviour["Datagram.AcceptUnordered"] = function(_rt, _lane, _ms, _player, n)
			return n == 0
		end
		local frames = frame(batch(w, "Hit", { numbered(0, 5), numbered(1, 6), numbered(2, 7), numbered(3, 8) }))
		expect((serverParse(w, frames))).toBe(Status.Ok)
		expect(#staged).toBe(1)
		expect(staged[1].Args).toEqual({ 5 })
		expect({ ps.PerMember[ms].Tokens, Buckets(ps).Events.Tokens }).toEqual({ 9, 9 })
	end)

	it("refuses a number cut short, and the member on a broadcast lane", function()
		local w = world()
		unordered(w)
		local short = rec(w, "Hit")
		table.move({ 1, 0, 0 }, 1, 3, #short + 1, short)
		expect((serverParse(w, frame(short)))).toBe(Status.Truncated)
		expect(called("Datagram.AcceptUnordered")).toBeNil()
	end)
end)

describe("Parse BATCH (control type 14)", function()
	it("stages each element as its lone record would, in order, each counted as id + body", function()
		local w = world()
		local status =
			serverParse(w, frame(rec(w, "Hit", 9), batch(w, "Hit", { { 5 }, { 6 }, { 7 } }), rec(w, "Hit", 8)))
		expect(status).toBe(Status.Ok)
		local got, bytes = {}, {}
		for _, entry in staged do
			expect(entry.Member).toBe(w.Member("Hit"))
			table.insert(got, entry.Args[1])
			table.insert(bytes, entry.Bytes)
		end
		expect(got).toEqual({ 9, 5, 6, 7, 8 })
		local id = #rec(w, "Hit")
		expect(bytes).toEqual({ id + 1, id + 1, id + 1, id + 1, id + 1 })
	end)

	it("admits, charges and counts every element: tokens, Cost and Limits.EventsPerFrame", function()
		local w = world({ EventsPerFrame = 3 })
		w.Record.ByPath.Hit.Options.Cost = 5
		local takes = {}
		behaviour["Bucket.Take"] = function(bucket, cost)
			table.insert(takes, { bucket.Kind or "events", cost })
			return #takes ~= 4
		end
		expect((serverParse(w, frame(batch(w, "Hit", { { 1 }, { 2 }, { 3 } }))))).toBe(Status.Ok)
		expect(takes).toEqual({
			{ "bucket", 1 },
			{ "events", 5 },
			{ "bucket", 1 },
			{ "events", 5 },
			{ "bucket", 1 },
			{ "events", 5 },
		})
		-- The parser must skip only the refused element and stage both neighbours.
		expect(#staged).toBe(2)
		expect(staged[2].Args[1]).toBe(3)
		expect(count("Bucket.Refund")).toBe(1)
		expect(count("Violations.RateRefused")).toBe(1)
		behaviour["Bucket.Take"] = nil
		table.clear(staged)
		local four = batch(w, "Hit", { { 1 }, { 2 }, { 3 }, { 4 } })
		expect((serverParse(w, frame(four)))).toBe(Status.TooManyEvents)
		expect((serverParse(w, frame(rec(w, "Hit", 1), batch(w, "Hit", { { 2 }, { 3 }, { 4 } }))))).toBe(
			Status.TooManyEvents
		)
	end)

	it("strikes every decoy element and stages calls with their corr and arguments", function()
		local w = world()
		w.Server.Stats.Security.Decoys = 0
		w.Member("Hit").Decoy = true
		expect((serverParse(w, frame(batch(w, "Hit", { { 1 }, { 2 }, { 3 } }))))).toBe(Status.Ok)
		expect(#staged).toBe(0)
		expect(w.Server.Stats.Security.Decoys).toBe(3)
		expect(count("Violations.Strike")).toBe(3)
		expect((serverParse(w, frame(batch(w, "Buy", { { 1, 7, 8 }, { 2, 9, 10 } }))))).toBe(Status.Ok)
		expect(#staged).toBe(2)
		expect({ staged[1].Corr, staged[1].Args[1], staged[1].Args[2] }).toEqual({ 1, 7, 8 })
		expect({ staged[2].Corr, staged[2].Args[1], staged[2].Args[2] }).toEqual({ 2, 9, 10 })
	end)

	it("drops one element on a value status and keeps the frame; a structural one fails it", function()
		local w = world()
		expect((serverParse(w, frame(batch(w, "Hit", { { 1 }, { 0xFF }, { 3 } }))))).toBe(Status.Ok)
		expect(#staged).toBe(2)
		expect(called("Violations.Strike")[3]).toBe("Range")
		expect((serverParse(w, frame(batch(w, "Hit", { { 1 }, { 0xFC }, { 3 } }))))).toBe(Status.Truncated)
		local short = batch(w, "Hit", { { 1 }, { 2 }, { 3 } })
		table.remove(short)
		expect((serverParse(w, frame(short)))).toBe(Status.Truncated)
	end)

	it("refuses a count below 2, id 0, a cut header, unknown ids, the wrong lane and unacked defines", function()
		local w = world()
		local hit = rec(w, "Hit")
		for _, n in { 0, 1 } do
			local b = batch(w, "Hit", { { 1 } })
			b[3 + #hit] = n
			expect((serverParse(w, frame(b)))).toBe(Status.Malformed)
		end
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.Batch, 0, 2, 1, 2 })))).toBe(Status.Malformed)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.Batch })))).toBe(Status.Truncated)
		expect((serverParse(w, frame({ 0, CTRL.Batch }, hit)))).toBe(Status.Truncated)
		expect((serverParse(w, Fixtures.Bytes({ 0, CTRL.Batch, 99, 2, 1, 2 })))).toBe(Status.UnknownId)
		expect((serverParse(w, frame(batch(w, "Aim", { { 1 }, { 2 } }))))).toBe(Status.WrongLane)
		expect((serverParse(w, frame(batch(w, "Hit", { { 1 }, { 2 } })), "U"))).toBe(Status.BadControl)
		w.Session.Acks[1] = 1
		expect((serverParse(w, frame(batch(w, "Hit", { { 1 }, { 2 } }))))).toBe(Status.NotAcked)
		expect(#staged).toBe(0)
	end)

	it("refuses a BATCH inside a reassembled record (a sender folds whole records only)", function()
		local w = world()
		local inner = Fixtures.Bytes(batch(w, "Hit", { { 1 }, { 2 } }))
		local outer = Fixtures.Stream(16)
		Frag.WriteRecord(
			outer,
			Const.FragFlags.First + Const.FragFlags.Last,
			buffer.len(inner),
			inner,
			0,
			buffer.len(inner)
		)
		local f = buffer.create(outer.N)
		buffer.copy(f, 0, outer.Buf, 0, outer.N)
		expect((serverParse(w, f))).toBe(Status.BadControl)
		expect(#staged).toBe(0)
	end)
end)

-- Start from equal balances and compare charges for individual records, a BATCH and a
-- BATCH with a built-in codec that lets batchRun debit the bucket itself.
describe("a BATCH's run (the records after its first)", function()
	local Actual = jest.requireActual(Signet.Gate.Bucket)
	local function bucket(rate: number, cap: number, tokens: number, last: number, credit: number?)
		local b = Actual.New(rate, cap, 0)
		b.Tokens, b.Last, b.Credit, b.CreditUntil = tokens, last, credit or 0, 200
		return b
	end
	local function forms(path: string, bodies: { { number } }, options: any?, setup: ((w: any) -> ())?)
		behaviour["Bucket.New"], behaviour["Bucket.Take"], behaviour["Bucket.Refund"] =
			Actual.New, Actual.Take, Actual.Refund
		local dispatch: any = fakeDispatch
		dispatch.StageRun = jest.requireActual(Signet.Sched.Dispatch).StageRun
		local out = {}
		for i, form in { "lone", "batch", "leaf" } do
			table.clear(staged)
			table.clear(log)
			local w = world(options)
			w.Server.Sched = w.Server.Sched or {}
			w.Server.Sched.Dispatch = dispatchState()
			w.Record.ByPath.Hit.Payload.C2S._EncodeMode = if form == "leaf" then "Plain" else nil
			local ps = w.Server.PlayerStates[w.Player]
			Buckets(ps).Events = bucket(600, 600, 600, 100)
			if setup then
				setup(w)
			end
			ps = w.Server.PlayerStates[w.Player]
			local reads, ackReads = 0, 0
			local acks = w.Session.Acks
			w.Session.Acks = setmetatable({}, {
				__index = function(_, slot)
					ackReads += 1
					return acks[slot]
				end,
			})
			if ps then
				local members = ps.PerMember
				ps.PerMember = setmetatable({}, {
					__index = function(_, key)
						reads += 1
						return members[key]
					end,
					__newindex = members,
				})
			end
			local parts = {}
			if form ~= "lone" then
				parts[1] = batch(w, path, bodies)
			else
				for k, body in bodies do
					parts[k] = rec(w, path, table.unpack(body))
				end
			end
			local status, ctx = serverParse(w, frame(table.unpack(parts)))
			local entries = {}
			for k, entry in staged do
				entries[k] = { entry.Kind, entry.Corr or false, entry.Args, entry.Bytes }
			end
			local members = if ps then getmetatable(ps.PerMember).__newindex else nil
			out[i] = {
				Status = status,
				Events = ctx.Events,
				Staged = entries,
				Member = if members then members[w.Member(path)] or false else false,
				Bucket = if ps then Buckets(ps).Events() else false,
				Drops = count("Stats.Drop"),
				Refused = count("Violations.RateRefused"),
				Strikes = count("Violations.Strike"),
				SlowTakes = count("Bucket.Take"),
				Reads = reads,
				Acks = ackReads,
			}
		end
		local lone, run, leaf = out[1], out[2], out[3]
		local reads, ackReads = { lone.Reads, run.Reads }, { lone.Acks, run.Acks, leaf.Acks }
		for _, one in out do
			one.Reads, one.Acks = nil, nil
		end
		expect(run).toEqual(lone)
		expect(leaf).toEqual(lone)
		return run, reads, ackReads
	end
	local SIX = { { 1 }, { 2 }, { 3 }, { 4 }, { 5 }, { 6 } }

	it("leaves the buckets, the counts and the staged events its lone records leave, over 1,296 states", function()
		local states, partial, whole, none = 0, 0, 0, 0
		for _, limited in { true, false } do
			for _, cost in { 1, 0.75, 2 } do
				for _, tokens in { 0, 0.5, 1, 2.5, 6, 40 } do
					for _, events in { 0, 1, 2.5, 5, 6 * cost, 40 } do
						-- At 101 the bucket is ahead of the cached clock, so no refill
						-- is due.
						for _, last in { 101, 100, 99.97 } do
							for _, credit in { 0, 3 } do
								local run, reads = forms("Hit", SIX, nil, function(w)
									local options = w.Record.ByPath.Hit.Options
									options.Cost = cost
									local ps = w.Server.PlayerStates[w.Player]
									Buckets(ps).Events = bucket(600, 600, events, last, credit)
									if limited then
										ps.PerMember[w.Member("Hit")] = bucket(10, 30, tokens, last, credit)
									else
										options.RateLimit = nil
									end
								end)
								states += 1
								expect(reads[2] <= reads[1] + 1).toBe(true)
								if #run.Staged == 6 then
									whole += 1
									if run.SlowTakes == 0 then
										expect(reads).toEqual(if limited then { 6, 2 } else { 0, 1 })
									end
								elseif #run.Staged == 0 then
									none += 1
								else
									partial += 1
								end
							end
						end
					end
				end
			end
		end
		expect(states).toBe(1296)
		expect(whole > 100 and partial > 100 and none > 100).toBe(true)
	end)

	it("makes the member's bucket with its first record and takes the rest from it", function()
		local run, reads, ackReads = forms("Hit", SIX, nil, nil)
		expect(#run.Staged).toBe(6)
		-- The member starts with its burst of 20 plus one second of refill, or 30
		-- tokens. Six records cost six tokens.
		expect(run.Member.Tokens).toBe(30 - 6)
		expect(reads).toEqual({ 6, 2 })
		-- A strike handler can revoke the define mid-run, so check acknowledgement for
		-- each record. Built-in codecs run no handler and can check the remaining run
		-- together.
		expect(ackReads).toEqual({ 6, 6, 2 })
	end)

	it("stops at the frame's event cap, and a frame dropped midway has charged what its lone records had", function()
		local capped = forms("Hit", SIX, { EventsPerFrame = 4 }, nil)
		expect(capped.Status).toBe(Status.TooManyEvents)
		expect({ capped.Events, #capped.Staged }).toEqual({ 5, 4 })
		local cut = forms("Hit", { { 1 }, { 2 }, { 3 }, { 0xFC }, { 5 }, { 6 } }, nil, nil)
		expect(cut.Status).toBe(Status.Truncated)
		expect({ cut.Events, cut.Bucket.Tokens, cut.Member.Tokens }).toEqual({ 4, 600 - 4, 30 - 4 })
		local value = forms("Hit", { { 1 }, { 0xFF }, { 3 }, { 0xFE }, { 5 }, { 6 } }, nil, nil)
		expect({ value.Status, #value.Staged, value.Strikes, value.Bucket.Tokens }).toEqual({ Status.Ok, 4, 1, 594 })
	end)

	it("charges and stops the same for a decoder that may run user code, with and without a rate limit", function()
		for _, limited in { true, false } do
			local function custom(w)
				w.Record.ByPath.Hit.Payload.C2S._EncodeMode = "Custom"
				if not limited then
					w.Record.ByPath.Hit.Options.RateLimit = nil
				end
			end
			forms("Hit", { { 1 }, { 2 }, { 0xFC }, { 4 } }, nil, function(w)
				if not limited then
					w.Record.ByPath.Hit.Options.RateLimit = nil
				end
			end)
			local whole = forms("Hit", SIX, nil, custom)
			expect({ #whole.Staged, whole.Bucket.Tokens }).toEqual({ 6, 594 })
			local exact = forms("Hit", SIX, { EventsPerFrame = 6 }, custom)
			expect({ exact.Status, #exact.Staged }).toEqual({ Status.Ok, 6 })
			for cap = 1, 5 do
				local capped = forms("Hit", SIX, { EventsPerFrame = cap }, custom)
				expect({ capped.Status, #capped.Staged }).toEqual({ Status.TooManyEvents, cap })
			end
			local cut = forms("Hit", { { 1 }, { 2 }, { 3 }, { 0xFC }, { 5 } }, nil, custom)
			expect({ cut.Status, cut.Events }).toEqual({ Status.Truncated, 4 })
			for tokens = 0, 6 do
				local short = forms("Hit", SIX, nil, function(w)
					custom(w)
					Buckets(w.Server.PlayerStates[w.Player]).Events = bucket(600, 600, tokens, 100)
				end)
				expect(#short.Staged).toBe(tokens)
			end
		end
	end)

	it("leaves calls, decoys, a define in its revoke grace and a player without state to memberRecord", function()
		local calls, reads = forms("Buy", { { 1, 7, 8 }, { 2, 9, 10 }, { 3, 11, 12 } }, nil, nil)
		expect(#calls.Staged).toBe(3)
		expect(calls.Staged[3]).toEqual({ "Call", 3, { 11, 12 }, calls.Staged[3][4] })
		expect(reads[2]).toBe(reads[1])
		local decoys = forms("Hit", SIX, nil, function(w)
			w.Server.Stats.Security.Decoys = 0
			w.Member("Hit").Decoy = true
		end)
		expect({ #decoys.Staged, decoys.Strikes, decoys.Bucket.Tokens }).toEqual({ 0, 6, 600 })
		local grace = forms("Hit", SIX, nil, function(w)
			w.Session.RevokedAt[w.Define] = 99.5 -- revoked half a second before arrival
		end)
		expect({ grace.Status, #grace.Staged, grace.Bucket.Tokens }).toEqual({ Status.Ok, 0, 594 })
		local stateless = forms("Hit", SIX, nil, function(w)
			w.Server.PlayerStates[w.Player] = nil
		end)
		expect({ stateless.Status, #stateless.Staged, stateless.Drops }).toEqual({ Status.Ok, 0, 6 })
	end)
end)

describe("Parse (client)", function()
	local function clientWorld()
		local w = world()
		local cli = Fixtures.Runtime("Client")
		cli.Clock = {
			Now = function()
				return 0
			end,
		}
		cli.Stats = { Security = {} }
		cli.Config = { Server = { Limits = { EventsPerFrame = 256 } } }
		cli.Sched = { Dispatch = dispatchState() }
		Registry.Init(cli)
		local ds = Fixtures.Define(cli, w.Record)
		-- Match the define using the bases in the server manifest.
		ds.Slot = 1
		ds.S2CHotBase, ds.S2CColdBase = w.Define.S2CHotBase, w.Define.S2CColdBase
		for _, ms in ds.Members do
			local twin = Fixtures.MemberState(w.Define, ms.Record.Path)
			ms.GlobalS2C = twin.GlobalS2C
			if ms.GlobalS2C then
				cli.Registry.S2C[ms.GlobalS2C] = ms
			end
		end
		w.Client = cli
		w.ClientDefine = ds
		w.ClientSession = { Reasm = nil }
		return w
	end

	local function clientParse(w, bytes, lane, broadcast, refs, seq, epoch, single, stop)
		local r = reader(bytes, refs)
		r.Direction = "S2C"
		local ctx = {
			Runtime = w.Client,
			Player = nil,
			Session = w.ClientSession,
			Lane = lane,
			Direction = "S2C",
			Broadcast = broadcast,
			Reader = r,
			Ids = Ids.New(nil),
			Nested = { Frag = false },
			Events = 0,
			Epoch = epoch or 1,
			Seq = seq or 10,
			Single = single,
		}
		return Records.Parse(w.Client, ctx, 0, stop or buffer.len(bytes))
	end

	-- Encode the wire id as LEB128.
	local function vid(id: number): { number }
		if id < 128 then
			return { id }
		end
		return { bit32.bor(bit32.band(id, 0x7F), 0x80), bit32.rshift(id, 7) }
	end

	local function bRec(id: number, body: { number }, refCount: number?): { number }
		local out = vid(id)
		local hasRefs = refCount ~= nil and refCount > 0
		local lenRefs = #body * 2 + (if hasRefs then 1 else 0)
		while lenRefs >= 0x80 do
			table.insert(out, bit32.bor(bit32.band(lenRefs, 0x7F), 0x80))
			lenRefs = bit32.rshift(lenRefs, 7)
		end
		table.insert(out, lenRefs)
		if hasRefs then
			table.insert(out, refCount)
		end
		for _, v in body do
			table.insert(out, v)
		end
		return out
	end

	it("dispatches S2C control records to Session/Client", function()
		local w = clientWorld()
		local rekey = { 0, CTRL.Rekey, 3 }
		for i = 1, 32 do
			rekey[3 + i] = i
		end
		for _, v in { 1, 0, 0, 0, 2, 0, 0, 0 } do
			table.insert(rekey, v)
		end
		local status = clientParse(
			w,
			frame(
				rekey,
				{ 0, CTRL.Live, 1, 3, 9, 0, 0, 0, 4, 0, 0, 0 },
				{ 0, CTRL.Rehello, 2 },
				{ 0, CTRL.Quarantined }
			),
			"R",
			false
		)
		expect(status).toBe(Status.Ok)
		local args = called("Client.OnRekey")
		expect(args[2]).toBe(3)
		expect(buffer.readu8(args[3], 31)).toBe(32)
		expect(args[4]).toBe(1)
		expect(args[5]).toBe(2)
		local live = called("Client.OnLive")
		expect({ live[2], live[3], live[4], live[5] }).toEqual({ 1, 3, 9, 4 })
		expect(called("Client.OnRehello")[2]).toBe(2)
		expect(count("Client.OnQuarantined")).toBe(1)
		expect(clientParse(w, Fixtures.Bytes({ 0, CTRL.Confirm, 1 }), "R", false)).toBe(Status.BadControl)
	end)

	it("PHASE (control type 17): writer and client parser agree; the server refuses it C2S", function()
		local w = clientWorld()
		local s = Fixtures.Stream(8)
		Records.WritePhase(s, 0xC3, 0xABCDEF, 7)
		-- The 7 bytes are 0, type 17, seq8, a little-endian u24 stamp and the double
		-- count.
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0011" .. "c3" .. "efcdab" .. "07")
		expect(s.Prio[1]).toBe(Const.Prio.High)
		local f = buffer.create(s.N)
		buffer.copy(f, 0, s.Buf, 0, s.N)
		expect(clientParse(w, f, "R", false)).toBe(Status.Ok)
		local args = called("Client.OnPhase")
		expect({ args[2], args[3], args[4] }).toEqual({ 0xC3, 0xABCDEF, 7 })
		-- Try the largest stamp and count, then cut one byte from the body.
		s = Fixtures.Stream(8)
		Records.WritePhase(s, 255, 16777215, 255)
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0011" .. "ff" .. "ffffff" .. "ff")
		expect(clientParse(w, Fixtures.Bytes({ 0, CTRL.Phase, 1, 2, 3, 4 }), "R", false)).toBe(Status.Truncated)
		-- PHASE cannot travel on a datagram lane. From a client it falls outside the
		-- allowed controls and earns a High BadControl violation.
		expect(clientParse(w, f, "U", false)).toBe(Status.BadControl)
		expect((serverParse(world(), f))).toBe(Status.BadControl)
	end)

	it("REVOKE (control type 13): writer and client parser agree; the server refuses it C2S", function()
		local w = clientWorld()
		local s = Fixtures.Stream(8)
		Records.WriteRevoke(s, { 2, 300 })
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("000d" .. "02" .. "02" .. "ac02")
		expect(s.Prio[1]).toBe(Const.Prio.High)
		local f = buffer.create(s.N)
		buffer.copy(f, 0, s.Buf, 0, s.N)
		expect(clientParse(w, f, "R", false)).toBe(Status.Ok)
		expect(called("Client.OnRevoke")[2]).toEqual({ 2, 300 })
		-- An empty list or a count beyond the body is malformed. A partial slot id is
		-- truncated.
		expect(clientParse(w, Fixtures.Bytes({ 0, 13, 0 }), "R", false)).toBe(Status.Malformed)
		expect(clientParse(w, Fixtures.Bytes({ 0, 13, 3, 1 }), "R", false)).toBe(Status.Malformed)
		expect(clientParse(w, Fixtures.Bytes({ 0, 13, 1, 0x80 }), "R", false)).toBe(Status.Truncated)
		-- REVOKE belongs on the reliable unicast lane. Datagrams and broadcast records
		-- cannot carry it.
		expect(clientParse(w, f, "U", false)).toBe(Status.BadControl)
		-- Clients cannot send REVOKE. The server treats it as High BadControl.
		local server = world()
		expect((serverParse(server, f))).toBe(Status.BadControl)
	end)

	it(
		-- Include a normal event after RESYNC to check where the parser resumes.
		"RESYNC (control type 16): writer and server parser agree; the client and datagram lanes refuse it",
		function()
			local s = Fixtures.Stream(8)
			Records.WriteResync(s, Const.LaneId.B)
			expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0010" .. "04")
			local f = buffer.create(s.N)
			buffer.copy(f, 0, s.Buf, 0, s.N)
			local server = world()
			expect((serverParse(server, frame({ 0, CTRL.Resync, Const.LaneId.R }, rec(server, "Hit", 1))))).toBe(
				Status.Ok
			)
			expect(called("Server.OnResync")[2]).toBe(server.Session)
			expect(called("Server.OnResync")[3]).toBe(Const.LaneId.R)
			expect(#staged).toBe(1)
			expect((serverParse(server, f))).toBe(Status.Ok)
			expect(called("Server.OnResync")[3]).toBe(Const.LaneId.B)
			behaviour["Server.OnResync"] = Status.BadControl
			expect((serverParse(server, f))).toBe(Status.BadControl)
			behaviour["Server.OnResync"] = nil
			expect((serverParse(server, Fixtures.Bytes({ 0, CTRL.Resync })))).toBe(Status.Truncated)
			expect((serverParse(server, f, "U"))).toBe(Status.BadControl)
			expect(clientParse(clientWorld(), f, "R", false)).toBe(Status.BadControl)
		end
	)

	it("PHASE_ASK (control type 18): the server notes the frame that asks, one ask a frame", function()
		local s = Fixtures.Stream(8)
		Records.WritePhaseAsk(s)
		expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0012")
		local f = buffer.create(s.N)
		buffer.copy(f, 0, s.Buf, 0, s.N)
		local server = world()
		-- A client can keep asking after a live switch to Timer. The server still
		-- accepts the ask, but the gate's phasePoint answers only under Phase.
		local rx = { Last = 0 }
		server.Session.RxR = rx
		expect((serverParse(server, f))).toBe(Status.Ok)
		expect(rx.PhaseAsk).toBe(7)
		rx.PhaseAsk = nil
		server.Server.Config.Server.ClientFlush = "Phase"
		expect((serverParse(server, frame({ 0, CTRL.PhaseAsk }, rec(server, "Hit", 1))))).toBe(Status.Ok)
		-- Store the asking frame's sequence on the receive lane for phasePoint.
		expect(rx.PhaseAsk).toBe(7)
		-- The record after the ask must still parse.
		expect(#staged).toBe(1)
		-- Try a second ask in one frame and an ask before the lane has keys.
		rx.PhaseAsk = false
		expect((serverParse(server, frame({ 0, CTRL.PhaseAsk }, { 0, CTRL.PhaseAsk })))).toBe(Status.BadControl)
		server.Session.RxR = nil
		expect((serverParse(server, f))).toBe(Status.BadControl)
		server.Session.RxR = rx
		expect((serverParse(server, f, "U"))).toBe(Status.BadControl)
		-- Only clients can send PHASE_ASK.
		expect(clientParse(clientWorld(), f, "R", false)).toBe(Status.BadControl)
	end)

	it(
		"PHASE_ASK in Mode Off: a token byte names the frame, which carries no seq; the lane's count notes it",
		function()
			local s = Fixtures.Stream(8)
			Records.WritePhaseAsk(s, 201)
			expect(Fixtures.Hex(s.Buf, 0, s.N)).toBe("0012c9")
			local server = world()
			server.Server.Profile = table.clone(server.Server.Profile)
			server.Server.Profile.Mode = Const.Mode.Off
			server.Server.Config.Server.ClientFlush = "Phase"
			local rx = { Last = 12 }
			server.Session.RxR = rx
			expect((serverParse(server, frame({ 0, CTRL.PhaseAsk, 201 }, rec(server, "Hit", 1))))).toBe(Status.Ok)
			-- Mode Off has a sequence of 0, so use the gate's count of frames on this
			-- lane.
			expect(rx.PhaseAsk).toBe(12)
			expect(rx.PhaseToken).toBe(201)
			expect(#staged).toBe(1)
			-- Omit the token, then try a second ask in the same frame.
			rx.PhaseAsk = false
			expect((serverParse(server, frame({ 0, CTRL.PhaseAsk })))).toBe(Status.Truncated)
			rx.PhaseAsk = 12
			expect((serverParse(server, frame({ 0, CTRL.PhaseAsk, 7 })))).toBe(Status.BadControl)
		end
	)

	it("a control record cut short at any byte is refused, and nobody hears of it", function()
		local entry =
			{ NameTag = 5, Tag0 = 6, Tag1 = 7, C2SHotBase = 0, C2SColdBase = 200, S2CHotBase = 3, S2CColdBase = 0 }
		local function whole(write)
			local s = Fixtures.Stream(8)
			write(s)
			return s.Buf, s.N
		end
		local toClient = {
			Rekey = function(s)
				Records.WriteRekey(s, 7, buffer.create(32), 1, 2)
			end,
			Defines = function(s)
				Records.WriteDefines(s, { entry, entry })
			end,
			Live = function(s)
				Records.WriteLive(s, 300, 2, 9, 10)
			end,
			Rehello = function(s)
				Records.WriteRehello(s, 3)
			end,
			Revoke = function(s)
				Records.WriteRevoke(s, { 2, 300 })
			end,
			Phase = function(s)
				Records.WritePhase(s, 1, 2, 3)
			end,
			RpcRes = function(s)
				Records.WriteRpcRes(s, 300, buffer.create(200), 200, nil, 0)
			end,
			RpcErr = function(s)
				Records.WriteRpcErr(s, 300, Const.Rpc.Error, buffer.create(130), 130)
			end,
			RpcCancel = function(s)
				Records.WriteRpcCancel(s, 300)
			end,
		}
		local toServer = {
			Confirm = function(s)
				Records.WriteConfirm(s, buffer.create(8), 1)
			end,
			DefineAck = function(s)
				Records.WriteDefineAck(s, { { Slot = 1, Status = 0 }, { Slot = 300, Status = 1 } })
			end,
			Resync = function(s)
				Records.WriteResync(s, 4)
			end,
			RpcRes = toClient.RpcRes,
			RpcErr = toClient.RpcErr,
			RpcCancel = toClient.RpcCancel,
		}
		local w = clientWorld()
		w.Session.Manifest = { w.Define, w.Define }
		for side, records in { Client = toClient, Server = toServer } do
			for name, write in records do
				local b, n = whole(write)
				for len = 1, n do
					local part = buffer.create(len)
					buffer.copy(part, 0, b, 0, len)
					table.clear(log)
					local status = if side == "Client" then clientParse(w, part, "R", false) else (serverParse(w, part))
					local cut = status == Status.Truncated or status == Status.Malformed
					expect(`{side} {name} {len}: {cut} {#log}`).toBe(
						`{side} {name} {len}: {len < n} {if len < n then 0 else 1}`
					)
				end
			end
		end
	end)

	it("parses DEFINES entries for Session/Client", function()
		local w = clientWorld()
		local s = Fixtures.Stream(8)
		local entry =
			{ NameTag = 5, Tag0 = 6, Tag1 = 7, C2SHotBase = 0, C2SColdBase = 200, S2CHotBase = 3, S2CColdBase = 0 }
		Records.WriteDefines(s, { entry })
		local f = buffer.create(s.N)
		buffer.copy(f, 0, s.Buf, 0, s.N)
		expect(clientParse(w, f, "R", false)).toBe(Status.Ok)
		local entries = called("Client.OnDefines")[2]
		expect(#entries).toBe(1)
		expect(entries[1].C2SColdBase).toBe(200)
	end)

	it(
		"broadcast: skips records of defines not LIVE (with their refs) and dispatches LIVE ones by threshold",
		function()
			local w = clientWorld()
			local snap = Fixtures.MemberState(w.ClientDefine, "Snap").GlobalS2C
			local body = frame(bRec(snap, { 0xFD }, 1), bRec(snap, { 4 }))
			expect(clientParse(w, body, "B", true, { "ref" })).toBe(Status.Ok)
			expect(#staged).toBe(0)
			w.ClientDefine.Live = true
			w.ClientDefine.LiveEpoch = 1
			w.ClientDefine.LiveBSeq = 10
			expect(clientParse(w, body, "B", true, { "ref" }, 10, 1)).toBe(Status.Ok)
			expect(#staged).toBe(0) -- sequence at or below the LIVE threshold
			expect(clientParse(w, body, "B", true, { "ref" }, 11, 1)).toBe(Status.Ok)
			expect(#staged).toBe(2)
			expect(staged[1].Args[1]).toBe("ref")
			table.clear(staged)
			-- In a later epoch the earlier LIVE threshold no longer excludes records.
			expect(clientParse(w, body, "B", true, { "ref" }, 1, 2)).toBe(Status.Ok)
			expect(#staged).toBe(2)
			expect(clientParse(w, frame(bRec(9999, { 1, 2 })), "B", true)).toBe(Status.Ok)
		end
	)

	it(
		"single-record B frame: one [id][body] up to the frame end, owning every ref; skipped whole unless LIVE",
		function()
			local w = clientWorld()
			local snap = Fixtures.MemberState(w.ClientDefine, "Snap").GlobalS2C
			local one = frame(vid(snap), { 0xFD })
			expect(clientParse(w, one, "B", true, { "ref" }, 11, 1, true)).toBe(Status.Ok)
			expect(#staged).toBe(0)
			w.ClientDefine.Live = true
			w.ClientDefine.LiveEpoch = 1
			w.ClientDefine.LiveBSeq = 10
			expect(clientParse(w, one, "B", true, { "ref" }, 10, 1, true)).toBe(Status.Ok)
			expect(#staged).toBe(0) -- exactly at the LIVE threshold
			expect(clientParse(w, one, "B", true, { "ref" }, 11, 1, true)).toBe(Status.Ok)
			expect(#staged).toBe(1)
			expect(staged[1].Args[1]).toBe("ref")
			-- A single record must consume every payload byte and every ref in the
			-- frame.
			expect(clientParse(w, frame(vid(snap), { 4, 5 }), "B", true, nil, 11, 1, true)).toBe(Status.Malformed)
			expect(clientParse(w, frame(vid(snap), { 4 }), "B", true, { "x" }, 11, 1, true)).toBe(Status.LeftoverRefs)
			expect(clientParse(w, frame(vid(snap), { 0xFD }), "B", true, {}, 11, 1, true)).toBe(Status.RefsShort)
			-- FRAG control records keep their usual layout. An unknown id skips the
			-- frame, while an incomplete id is truncated.
			expect(clientParse(w, Fixtures.Bytes({ 0, 4, CTRL.Frag, 0 }), "B", true, nil, 11, 1, true)).toBe(
				Status.Malformed
			)
			expect(clientParse(w, frame(vid(9999), { 1, 2 }), "B", true, { "r" }, 11, 1, true)).toBe(Status.Ok)
			expect(clientParse(w, Fixtures.Bytes({ 0x80 }), "B", true, nil, 11, 1, true)).toBe(Status.Truncated)
			-- Without the single-record flag the same bytes describe a truncated
			-- broadcast record.
			expect(clientParse(w, frame(vid(snap), { 4, 5 }), "B", true, nil, 11, 1, false)).toBe(Status.Truncated)
		end
	)

	it("broadcast framing errors are structural", function()
		local w = clientWorld()
		local snap = Fixtures.MemberState(w.ClientDefine, "Snap").GlobalS2C
		w.ClientDefine.Live = true
		w.ClientDefine.LiveEpoch = 0
		-- End the payload before the length or, for a single record, before the id. The
		-- parser must leave the tag bytes alone.
		local tagged = frame(vid(snap), { 2, 1, 0, 0 })
		expect(clientParse(w, tagged, "B", true, nil, nil, nil, false, #vid(snap) + 2)).toBe(Status.Ok)
		expect(clientParse(w, tagged, "B", true, nil, nil, nil, false, #vid(snap))).toBe(Status.Truncated)
		expect(clientParse(w, tagged, "B", true, nil, nil, nil, true, 0)).toBe(Status.Truncated)
		expect(clientParse(w, frame(vid(snap), { 6, 1 }), "B", true)).toBe(Status.Truncated)
		expect(clientParse(w, frame(vid(snap), { 3, 0, 1 }), "B", true)).toBe(Status.Malformed)
		expect(clientParse(w, frame(vid(snap), { 3, 2, 0xFD }), "B", true, { "a" })).toBe(Status.RefsShort)
		expect(clientParse(w, frame(vid(snap), { 4, 1, 2 }), "B", true)).toBe(Status.Malformed)
		expect(clientParse(w, Fixtures.Bytes({ 0, 4, CTRL.Rekey, 0 }), "B", true)).toBe(Status.BadControl)
	end)

	it("broadcast: each record must consume exactly the refs its lenRefs declares (a lie is structural)", function()
		local w = clientWorld()
		local snap = Fixtures.MemberState(w.ClientDefine, "Snap").GlobalS2C
		w.ClientDefine.Live = true
		w.ClientDefine.LiveEpoch = 0
		-- The total ref count matches even though the two individual records disagree.
		local lie = frame(bRec(snap, { 0xFD }, 2), bRec(snap, { 0xFD }))
		expect(clientParse(w, lie, "B", true, { "a", "b" })).toBe(Status.Malformed)
		-- Give each record the correct ref count for comparison.
		table.clear(staged)
		local honest = frame(bRec(snap, { 0xFD }, 1), bRec(snap, { 0xFD }, 1))
		expect(clientParse(w, honest, "B", true, { "a", "b" })).toBe(Status.Ok)
		expect(#staged).toBe(2)
		expect(staged[1].Args[1]).toBe("a")
		expect(staged[2].Args[1]).toBe("b")
	end)

	-- When the codec decodes built-in leaves, one loop can handle consecutive records
	-- that repeat the first id.
	it(
		"records that repeat an id: a Latest key's own newest, a decoder's noted failure, an Unordered member",
		function()
			local function leaf(decode)
				return { Arity = 1, _EncodeMode = "Plain", Decode = decode }
			end
			local function read(delivery: string, lane: string, decode, ...: { number })
				local w = clientWorld()
				w.ClientDefine.Live, w.ClientDefine.LiveEpoch = true, 0
				local pos = Fixtures.MemberState(w.ClientDefine, "Pos")
				pos.Record.Options.Delivery = delivery
				pos.Record.Options.LatestKey = if delivery == "Latest" then "id" else nil
				pos.Record.Payload.S2C = leaf(decode)
				pos.LatestRx = { U = { [5] = 6, [6] = 7 } }
				local records = {}
				for i, body in { ... } do
					records[i] = table.move(body, 1, #body, #vid(pos.GlobalS2C) + 1, vid(pos.GlobalS2C))
				end
				table.clear(staged)
				table.clear(log)
				local status = clientParse(w, frame(table.unpack(records)), lane, false, nil, 7)
				return status, pos
			end
			local function keyed(r, c, out, at)
				out[at] = { id = buffer.readu8(r.Buf, c) }
				return 0, c + 1
			end
			-- In frame 7, key 5 was last heard in frame 6 and key 6 has already arrived
			-- in this frame.
			behaviour["Datagram.AcceptLatest"] = function(_rt, _lane, _ms, _player, key)
				return key == 1
			end
			local status, pos = read("Latest", "U", keyed, { 1 }, { 5 }, { 5 }, { 6 }, { 5 })
			expect(status).toBe(Status.Ok)
			expect(#staged).toBe(2)
			expect(staged[2].Args[1].id).toBe(5)
			expect(pos.LatestRx.U).toEqual({ [5] = 7, [6] = 7 })
			expect(count("Stats.Drop")).toBe(3)
			behaviour["Datagram.AcceptLatest"] = nil
			-- Report a failure only through the reader as Codec/Refs can do.
			status = read("Reliable", "R", function(r, c, out, at)
				out[at] = buffer.readu8(r.Buf, c)
				r.FailStatus = if out[at] == 2 then Status.Range else 0
				return 0, c + 1
			end, { 1 }, { 2 }, { 3 })
			expect(status).toBe(Status.Ok)
			expect(#staged).toBe(2)
			expect(staged[2].Args[1]).toBe(3)
			-- Each Unordered body follows a u32 record number.
			status = read("Unordered", "R", function(r, c, out, at)
				out[at] = buffer.readu8(r.Buf, c)
				return 0, c + 1
			end, { 1, 0, 0, 0, 8 }, { 2, 0, 0, 0, 9 })
			expect(status).toBe(Status.Ok)
			expect(#staged).toBe(2)
			expect(staged[2].Args[1]).toBe(9)
		end
	)

	it("records that repeat an id stage, drop and refuse as each record alone does", function()
		-- Keep decoding identical and vary only LEAF_MODE. The general decoder provides
		-- the reference result.
		local function codec(arity: number, leaf: boolean)
			local inner = u8Codec(arity)
			return {
				Arity = arity,
				_EncodeMode = if leaf then "Plain" else nil,
				Decode = function(r, c, out, at)
					-- A second decode of a refused record would double the heap charge.
					r.HeapUsed += 8
					return inner.Decode(r, c, out, at)
				end,
			}
		end
		-- Test Latest and plain datagrams on V and two reliable members on B.
		local configs = {
			{ Name = "one-byte ids and lengths", Lane = "V" },
			{ Name = "two-byte ids that share their first byte", Lane = "V", Pos = 200, Snap = 328 },
			{ Name = "a two-byte length", Lane = "V", SnapArity = 70 },
			{ Name = "the reliable lane", Lane = "B" },
			{ Name = "a define not LIVE", Lane = "V", NotLive = true },
			{ Name = "unicast, one-byte ids", Lane = "U" },
			{ Name = "unicast, two-byte ids that share their first byte", Lane = "U", Pos = 200, Snap = 328 },
			{ Name = "unicast, several arguments", Lane = "U", SnapArity = 3 },
			{ Name = "unicast, reliable", Lane = "R" },
			{ Name = "a retired broadcast epoch", Lane = "V", Retired = true },
		}
		local rng = Random.new(151)
		for _, config in configs do
			local w = clientWorld()
			local ds = w.ClientDefine
			ds.Live, ds.LiveEpoch = not config.NotLive, 0
			local snap, pos = Fixtures.MemberState(ds, "Snap"), Fixtures.MemberState(ds, "Pos")
			for ms, global in { [pos] = config.Pos, [snap] = config.Snap } do
				w.Client.Registry.S2C[ms.GlobalS2C] = nil
				ms.GlobalS2C = global
				w.Client.Registry.S2C[global] = ms
			end
			local broadcast = config.Lane == "B" or config.Lane == "V"
			if config.Lane == "B" or config.Lane == "R" then
				pos.Record.Options.Delivery = "Reliable"
			else
				snap.Record.Options.Delivery = "Unreliable"
			end
			local arity = { [snap.GlobalS2C] = config.SnapArity or 1, [pos.GlobalS2C] = 1 }
			local ids = { snap.GlobalS2C, pos.GlobalS2C }
			local function outcome(bytes: buffer, refs: { any }, leaf: boolean): { any }
				snap.Record.Payload.S2C = codec(arity[snap.GlobalS2C], leaf)
				pos.Record.Payload.S2C = codec(1, leaf)
				table.clear(log)
				table.clear(staged)
				local accepted = 0
				behaviour["Datagram.AcceptLatest"] = function()
					accepted += 1
					-- Treat the second value in each group of three as older than the
					-- stored value.
					return accepted % 3 ~= 2
				end
				local r = reader(bytes, refs)
				r.Direction = "S2C"
				local ctx = {
					Runtime = w.Client,
					Session = w.ClientSession,
					Lane = config.Lane,
					Direction = "S2C",
					Broadcast = broadcast,
					Reader = r,
					Ids = Ids.New(nil),
					Nested = { Frag = false },
					Events = 0,
					Epoch = 1,
					Seq = 10,
					Retired = config.Retired,
				}
				local status = Records.Parse(w.Client, ctx, 0, buffer.len(bytes))
				local entries = {}
				for _, e in staged do
					table.insert(entries, { e.Lane, e.Member.Record.Path, e.Argc, e.Args, e.Bytes, e.Heap })
				end
				local calls = {}
				for _, l in log do
					local a = l[2][3]
					table.insert(
						calls,
						`{l[1]} {if type(a) == "table" and a.Record then a.Record.Path else tostring(a)} {if l[1]
								== "Datagram.AcceptLatest"
							then l[2][6]
							else ""}`
					)
				end
				return { status, entries, calls, r.HeapUsed, r.RefCursor }
			end
			local runs, staging = 0, 0
			for _ = 1, 300 do
				local parts, refs = {}, {}
				local id = ids[rng:NextInteger(1, 2)]
				for i = 1, rng:NextInteger(1, 14) do
					if rng:NextNumber() < 0.25 then
						id = ids[rng:NextInteger(1, 2)]
					end
					local len = arity[id]
					local x = rng:NextNumber()
					if x < 0.04 then
						len += 1
					elseif x < 0.06 then
						len -= 1
					end
					local body = {}
					for j = 1, len do
						body[j] = 1 + j
					end
					local y = rng:NextNumber()
					if len > 0 and y < 0.09 then
						-- Insert a value failure, a race or a structural error at a
						-- random byte.
						body[rng:NextInteger(1, len)] = if y < 0.04 then 0xFF elseif y < 0.07 then 0xFE else 0xFC
					end
					local refCount = nil
					-- No leaf codec reads a reference. A broadcast record says that it
					-- has one, and the loops must leave it to the ordinary parser.
					if broadcast and len > 0 and rng:NextNumber() < 0.05 then
						body[len] = 0xFD
						refCount = 1
						table.insert(refs, `ref{i}`)
					end
					local part = bRec(id, body, refCount)
					if not broadcast then
						part = table.move(body, 1, len, #vid(id) + 1, vid(id))
					end
					table.insert(parts, part)
					if i > 1 and parts[i - 1][1] == parts[i][1] then
						runs += 1
					end
				end
				if rng:NextNumber() < 0.08 then
					table.remove(parts[#parts])
				end
				local bytes = frame(table.unpack(parts))
				local got = outcome(bytes, refs, true)
				expect(got).toEqual(outcome(bytes, refs, false))
				if got[1] == Status.Ok and #got[2] > 1 and got[2][#got[2]][2] == "Pos" then
					staging += 1
				end
			end
			expect(runs > 300).toBe(true)
			expect(`{config.Name}: {staging > 20}`).toBe(`{config.Name}: {not config.NotLive}`)
		end
		-- Check each staged record's bytes and the order in which the newest values
		-- pass on.
		behaviour["Datagram.AcceptLatest"] = nil
		table.clear(log)
		table.clear(staged)
		local w = clientWorld()
		w.ClientDefine.Live, w.ClientDefine.LiveEpoch = true, 0
		local pos = Fixtures.MemberState(w.ClientDefine, "Pos")
		pos.Record.Payload.S2C = codec(1, true)
		local id = pos.GlobalS2C
		expect(clientParse(w, frame(bRec(id, { 1 }), bRec(id, { 2 }), bRec(id, { 3 })), "V", true)).toBe(Status.Ok)
		expect(#staged).toBe(3)
		for i, e in staged do
			expect(e.Args[1]).toBe(i)
			expect(e.Bytes).toBe(3)
		end
		expect(count("Datagram.AcceptLatest")).toBe(3)
	end)

	it("broadcast: repeated records of a codec not of built-in leaves are read one by one, refs checked", function()
		local w = clientWorld()
		w.ClientDefine.Live, w.ClientDefine.LiveEpoch = true, 0
		local pos = Fixtures.MemberState(w.ClientDefine, "Pos")
		pos.Record.Payload.S2C = u8Codec(1)
		local id = pos.GlobalS2C
		expect(clientParse(w, frame(bRec(id, { 1 }), bRec(id, { 0xFD })), "V", true, { "x" })).toBe(Status.Malformed)
	end)

	it("broadcast: repeated records of a Delta = true value are each read as a delta", function()
		local w = clientWorld()
		w.ClientDefine.Live, w.ClientDefine.LiveEpoch = true, 0
		local pos = Fixtures.MemberState(w.ClientDefine, "Pos")
		pos.Record.Payload.S2C = { Arity = 1, _EncodeMode = "Plain", Decode = u8Codec(1).Decode }
		pos.Record.Delta = {}
		pos.Value = {}
		local id = pos.GlobalS2C
		expect(clientParse(w, frame(bRec(id, { 1 }), bRec(id, { 2 })), "V", true)).toBe(Status.Ok)
		expect(count("Delta.Read")).toBe(2)
		expect(#staged).toBe(2)
		for _, e in staged do
			expect(e.Args[1]).toBe("delta")
		end
	end)

	it("asks for keyframes when a delta fails; a wrong value drops its record, broken bytes the frame", function()
		for status, class in { [Status.Range] = "Value", [Status.Truncated] = "", [Status.DecodeBudget] = "" } do
			table.clear(log)
			local w = clientWorld()
			w.Client.Stats = { Security = {} }
			w.ClientDefine.Live, w.ClientDefine.LiveEpoch = true, 0
			local pos = Fixtures.MemberState(w.ClientDefine, "Pos")
			pos.Record.Payload.S2C = { Arity = 1, _EncodeMode = "Plain", Decode = u8Codec(1).Decode }
			pos.Record.Delta = {}
			pos.Value = {}
			behaviour["Delta.Read"] = function(_plan, _rx, r)
				return status, r.Limit
			end
			local result = clientParse(w, frame(bRec(pos.GlobalS2C, { 1 })), "V", true)
			expect(result).toBe(if class == "" then status else Status.Ok)
			expect({ #staged, count("Client.WantKeyframes"), count("Stats.Drop") }).toEqual({
				0,
				1,
				if class == "" then 0 else 1,
			})
		end
	end)

	it("broadcast: reassembles a FRAG'd bRecord paced over several frames", function()
		local w = clientWorld()
		w.ClientDefine.Live = true
		w.ClientDefine.LiveEpoch = 0
		local snap = Fixtures.MemberState(w.ClientDefine, "Snap")
		snap.Record.Payload.S2C = u8Codec(3000)
		local body = table.create(3000, 7)
		body[3000] = 0xFD -- one Instance ref in the final chunk's frame
		local bs = Fixtures.Stream(16)
		Fixtures.Append(bs, frame(bRec(snap.GlobalS2C, body, 1)), { "inst" })
		local frames = 0
		while bs.HeadOff < bs.Ends[1] do
			local pay = Fixtures.Stream(16)
			expect(Frag.Split(pay, bs, 1, 1200, true) > 0).toBe(true)
			local raw = buffer.create(pay.N)
			buffer.copy(raw, 0, pay.Buf, 0, pay.N)
			local refs = table.move(pay.Refs, 1, pay.RefCommitted, 1, {})
			frames += 1
			expect(clientParse(w, raw, "B", true, refs, 20, 0)).toBe(Status.Ok)
		end
		expect(frames >= 3).toBe(true)
		expect(#staged).toBe(1)
		expect(#staged[1].Args).toBe(3000)
		expect(staged[1].Args[3000]).toBe("inst")
		expect(w.ClientSession._ReasmB).toBeNil()
	end)

	it("the retired ZSTD record (control type 5) is structural on every S2C lane", function()
		local w = clientWorld()
		expect(clientParse(w, Fixtures.Bytes({ 0, 5, 0x81, 0x01, 7 }), "R", false)).toBe(Status.BadControl)
		-- The broadcast wrapper carries control type 5 followed by a varint length and
		-- bytes.
		expect(clientParse(w, frame(bRec(0, { 5, 0x81, 0x01, 1, 2, 3 })), "B", true, nil, 20, 0)).toBe(
			Status.BadControl
		)
		expect(#staged).toBe(0)
	end)

	it("unicast S2C: unknown ids are structural, latest records go through AcceptLatest", function()
		local w = clientWorld()
		expect(clientParse(w, Fixtures.Bytes({ 99, 1 }), "R", false)).toBe(Status.UnknownId)
		local pos = Fixtures.MemberState(w.ClientDefine, "Pos").GlobalS2C
		expect(clientParse(w, Fixtures.Bytes({ pos, 5 }), "U", false, nil, 42)).toBe(Status.Ok)
		local accept = called("Datagram.AcceptLatest")
		expect(accept[5]).toBeNil()
		expect(accept[6]).toBe(42)
		expect(#staged).toBe(1)
	end)

	it("a BATCH on R dispatches every element; B and datagram lanes refuse it", function()
		local w = clientWorld()
		local snap = Fixtures.MemberState(w.ClientDefine, "Snap").GlobalS2C
		local out = { 0, CTRL.Batch }
		table.move(vid(snap), 1, #vid(snap), 3, out)
		table.move({ 3, 4, 5, 6 }, 1, 4, #out + 1, out)
		expect(clientParse(w, Fixtures.Bytes(out), "R", false)).toBe(Status.Ok)
		expect(#staged).toBe(3)
		expect({ staged[1].Args[1], staged[2].Args[1], staged[3].Args[1] }).toEqual({ 4, 5, 6 })
		table.clear(staged)
		expect(clientParse(w, Fixtures.Bytes(bRec(0, table.move(out, 2, #out, 1, {}))), "B", true)).toBe(
			Status.BadControl
		)
		expect(clientParse(w, Fixtures.Bytes(out), "U", false)).toBe(Status.BadControl)
		expect(#staged).toBe(0)
	end)

	it(
		"broadcast V BATCH: dispatches elements (leaf and general/ref paths), skips unknown/not-LIVE in O(1), enforces all checks",
		function()
			local function bBatch(id: number, bodies: { { number } }, refCount: number?): { number }
				local inner = { CTRL.Batch }
				for _, byte in vid(id) do
					table.insert(inner, byte)
				end
				table.insert(inner, #bodies)
				for _, body in bodies do
					for _, byte in body do
						table.insert(inner, byte)
					end
				end
				return bRec(0, inner, refCount)
			end

			local w = clientWorld()
			local ds = w.ClientDefine
			local pos = Fixtures.MemberState(ds, "Pos")
			local snap = Fixtures.MemberState(ds, "Snap")
			local posId = pos.GlobalS2C

			-- An unknown or inactive define should take constant time to skip. Consume
			-- its declared refs so the next record still parses.
			local unknownSkip = frame(bBatch(9999, { { 0xFD }, { 0xFD } }, 2), bBatch(posId, { { 1 }, { 2 } }))
			expect(clientParse(w, unknownSkip, "V", true, { "u1", "u2" }, 10, 1)).toBe(Status.Ok)
			expect(#staged).toBe(0)

			ds.Live = true
			ds.LiveEpoch = 1
			ds.LiveVSeq = 10
			expect(clientParse(w, frame(bBatch(posId, { { 1 }, { 2 } })), "V", true, nil, 10, 1)).toBe(Status.Ok)
			-- Sequence 10 is at LiveVSeq 10, so skip the entire batch.
			expect(#staged).toBe(0)

			-- Once LIVE, try the general path with refs, the fast path for built-in
			-- leaves and consecutive batches in one V frame.
			expect(
				clientParse(
					w,
					frame(bBatch(posId, { { 0xFD }, { 4 } }, 1), bBatch(posId, { { 5 }, { 6 } })),
					"V",
					true,
					{ "r1" },
					11,
					1
				)
			).toBe(Status.Ok)
			expect(#staged).toBe(4)
			expect({ staged[1].Args[1], staged[2].Args[1], staged[3].Args[1], staged[4].Args[1] }).toEqual({
				"r1",
				4,
				5,
				6,
			})
			for _, e in staged do
				expect(e.Bytes).toBe(#vid(posId) + 1)
			end
			expect(count("Datagram.AcceptLatest")).toBe(4)

			-- On the fast path a value failure or race drops only that element.
			-- LatestOlder drops only stale elements.
			table.clear(staged)
			table.clear(log)
			pos.Record.Payload.S2C = { Arity = 1, _EncodeMode = "Plain", Decode = u8Codec(1).Decode }
			local acceptN = 0
			behaviour["Datagram.AcceptLatest"] = function()
				acceptN += 1
				return acceptN ~= 2
			end
			local mixed = frame(bBatch(posId, { { 10 }, { 20 }, { 0xFF }, { 0xFE }, { 30 } }))
			expect(clientParse(w, mixed, "V", true, nil, 12, 1)).toBe(Status.Ok)
			expect(#staged).toBe(2)
			expect({ staged[1].Args[1], staged[2].Args[1] }).toEqual({ 10, 30 })
			for _, e in staged do
				expect({ flat[e.Base + 1], e.Member == pos, e.Argc, e.Bytes }).toEqual({
					"EventV",
					true,
					1,
					#vid(posId) + 1,
				})
			end
			expect(count("Stats.Drop")).toBe(3)
			behaviour["Datagram.AcceptLatest"] = nil
			-- A codec can continue past a bad value and report failure through the
			-- reader. The parser must still drop that element.
			local plain = pos.Record.Payload.S2C.Decode
			pos.Record.Payload.S2C.Decode = function(source, c, out, base)
				local status, after = plain(source, c, out, base)
				if out[base] == 20 then
					source.FailStatus = Status.NonFinite
				end
				return status, after
			end
			table.clear(staged)
			expect(clientParse(w, frame(bBatch(posId, { { 10 }, { 20 }, { 30 } })), "V", true, nil, 12, 1)).toBe(
				Status.Ok
			)
			expect({ #staged, staged[1].Args[1], staged[2].Args[1] }).toEqual({ 2, 10, 30 })
			pos.Record.Payload.S2C.Decode = plain
			-- Refuse the first element, the last or all of them. A structural error
			-- anywhere must fail the whole frame.
			for _, case in
				{
					{ { 0xFF, 1, 2 }, { 1, 2 } },
					{ { 1, 2, 0xFE }, { 1, 2 } },
					{ { 0xFF, 0xFF }, {} },
					{ { 0xFC, 1, 2 }, {}, Status.Truncated },
					{ { 1, 0xFF, 0xFC }, { 1 }, Status.Truncated },
				}
			do
				table.clear(staged)
				local before = flatN
				local bodies = {}
				for i, byte in case[1] do
					bodies[i] = { byte }
				end
				expect(clientParse(w, frame(bBatch(posId, bodies)), "V", true, nil, 12, 1)).toBe(case[3] or Status.Ok)
				local got = {}
				for i, e in staged do
					got[i] = e.Args[1]
				end
				expect(got).toEqual(case[2])
				expect(flatN - before).toBe(7 * #got)
				for i = flatN + 1, flatN + 7 do
					expect(flat[i]).toBeNil()
				end
			end

			-- A plain datagram needs no Latest ordering. A decoder that can call user
			-- code takes the general path but must deliver and refuse the same events.
			pos.Record.Options.Delivery = "Unreliable"
			for _, mode in { "Plain", "Custom" } do
				pos.Record.Payload.S2C._EncodeMode = mode
				local asked = count("Datagram.AcceptLatest")
				for _, case in
					{
						{ { 1, 2, 3 }, { 1, 2, 3 } },
						{ { 1, 0xFF, 3 }, { 1, 3 } },
						{ { 1, 0xFC, 3 }, { 1 }, Status.Truncated },
					}
				do
					table.clear(staged)
					local bodies = {}
					for i, byte in case[1] do
						bodies[i] = { byte }
					end
					expect(clientParse(w, frame(bBatch(posId, bodies)), "V", true, nil, 12, 1)).toBe(
						case[3] or Status.Ok
					)
					local got = {}
					for i, e in staged do
						got[i] = e.Args[1]
					end
					expect(got).toEqual(case[2])
				end
				expect(count("Datagram.AcceptLatest")).toBe(asked)
			end
			pos.Record.Options.Delivery = "Latest"
			pos.Record.Payload.S2C._EncodeMode = "Plain"

			-- Reject counts below 2, id 0, truncated headers or bodies, trailing bytes
			-- and incorrect ref counts. A reliable member on V gives WrongLane and a
			-- batch on B gives BadControl.
			expect(clientParse(w, frame(bRec(0, { CTRL.Batch, posId, 1, 7 })), "V", true, nil, 13, 1)).toBe(
				Status.Malformed
			)
			expect(clientParse(w, frame(bRec(0, { CTRL.Batch, 0, 2, 7, 8 })), "V", true, nil, 13, 1)).toBe(
				Status.Malformed
			)
			expect(clientParse(w, frame(bRec(0, { CTRL.Batch, posId })), "V", true, nil, 13, 1)).toBe(Status.Truncated)
			expect(clientParse(w, frame(bRec(0, { CTRL.Batch, posId, 3, 7, 8 })), "V", true, nil, 13, 1)).toBe(
				Status.Truncated
			)
			expect(clientParse(w, frame(bRec(0, { CTRL.Batch, posId, 2, 7, 8, 9 })), "V", true, nil, 13, 1)).toBe(
				Status.Malformed
			)
			expect(clientParse(w, frame(bBatch(posId, { { 0xFD }, { 4 } }, 2)), "V", true, { "a", "b" }, 13, 1)).toBe(
				Status.Malformed
			)
			expect(clientParse(w, frame(bBatch(snap.GlobalS2C, { { 1 }, { 2 } })), "V", true, nil, 13, 1)).toBe(
				Status.WrongLane
			)
			expect(clientParse(w, frame(bBatch(posId, { { 1 }, { 2 } })), "B", true, nil, 13, 1)).toBe(
				Status.BadControl
			)
		end
	)
end)
