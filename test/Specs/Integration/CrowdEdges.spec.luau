--!nonstrict
-- A player must hear the same values in the same order whether FireAllEach keeps a list
-- as rows or the server sends each value separately.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Ids = require(ReplicatedStorage.Packages.Signet.Wire.Ids)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Net = Harness.Net
local t = Net.T
local LATEST = { Delivery = "Latest", LatestKey = "id" }
local UNRELIABLE = { Delivery = "Unreliable" }

local whileEncoding: (() -> ())? = nil
local Edges = Net.Define("CrowdEdges", {
	Near = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), LATEST),
	Next = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), LATEST),
	Real = Net.ToClient(t.Struct({ id = t.F32, hp = t.U8 }), LATEST),
	Below = Net.ToClient(t.Struct({ id = t.Int(-100, 155), hp = t.U8 }), LATEST),
	Strict = Net.ToClient(
		t.Struct({ id = t.Int(-100, 155) }),
		{ Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop" }
	),
	Bare = Net.ToClient(t.Struct({ id = t.U16 }), LATEST),
	Tiny = Net.ToClient(t.Struct({ id = t.U16 }), UNRELIABLE),
	Odd = Net.ToClient(
		t.Custom({
			Id = "CrowdEdgesOdd",
			MinSize = 4,
			MaxSize = 4,
			Write = function(b, c, v)
				buffer.writeu16(b, c, v)
				local other = whileEncoding
				whileEncoding = nil
				if other ~= nil then
					other()
				end
				buffer.writeu16(b, c + 2, v)
				return 4
			end,
			Read = function(b, c)
				return `{buffer.readu16(b, c)} {buffer.readu16(b, c + 2)}`, 4
			end,
		}),
		UNRELIABLE
	),
}, { Audience = "Everyone" })

local wide = {}
for i = 1, 300 do
	wide[`M{i}`] = Net.ToClient(t.Struct({ id = t.U16 }), UNRELIABLE)
end
local Wide = Net.Define("CrowdEdgesWide", wide, { Audience = "Everyone" })

local function run(from: number, n: number, step: number?): { any }
	local list = {}
	for i = 1, n do
		list[i] = { id = from + (i - 1) * (step or 1) }
	end
	return list
end

local function with(list: { any }, hp: number): { any }
	for _, v in list do
		v.hp = hp
	end
	return list
end

local function show(v: any): string
	return if type(v) ~= "table" then tostring(v) elseif v.hp ~= nil then `{v.id}:{v.hp}` else tostring(v.id)
end

-- Each step takes one flush. Return what the player hears with lists
-- or individual sends.
local function hear(steps: { (each: (member: string, list: { any }) -> (), S: any) -> () }, lists: boolean): { string }
	local sim = track.Loopback(Edges, { Players = 1 })
	sim.Step(4)
	local heard = {}
	for _, name in { "Near", "Next", "Real", "Below", "Strict", "Bare", "Tiny", "Odd" } do
		sim.As(sim.Players[1])[name].On(function(v)
			table.insert(heard, `{name} {show(v)}`)
		end)
	end
	local S = sim.Server
	local function each(member: string, list: { any })
		if lists then
			S[member].FireAllEach(list)
		else
			for i = 1, #list do
				S[member].FireAll(list[i])
			end
		end
	end
	for _, step in steps do
		step(each, S)
		sim.Step(1)
	end
	sim.Step(6)
	table.insert(heard, `left out {sim.Stats().Definitions["CrowdEdges.Near"].Sent}`)
	track.Cleanup()
	return heard
end

local function same(steps: { any }, least: number)
	local singles, lists = hear(steps, false), hear(steps, true)
	expect(#singles > least).toBe(true)
	expect(lists).toEqual(singles)
end

describe("a list kept as rows", function()
	it("leaves what waits behind it when it becomes slots", function()
		same({
			function(each, S)
				each("Near", with(run(1, 12), 1))
				S.Next.FireAll({ id = 1, hp = 1 })
				S.Next.FireAll({ id = 2, hp = 2 })
				S.Bare.FireAll({ id = 3 })
				S.Near.FireAll({ id = 5, hp = 9 })
			end,
		}, 14)
	end)

	it("gives the slots their keys back, and refuses those that do not fit the type", function()
		same({
			function(each, S)
				each("Below", with(run(-100, 20), 1))
				S.Below.FireAll({ id = -90, hp = 9 })
			end,
			function(each)
				each("Strict", run(150, 12))
			end,
			function(each)
				each("Strict", run(-105, 20))
			end,
			function(each)
				each("Strict", run(1, 12, 0.5))
			end,
		}, 20 + 6 + 15 + 6)
	end)

	it("does not take a second list past what was sent between", function()
		same({
			function(each, S)
				each("Near", with(run(1, 12), 1))
				S.Next.FireAll({ id = 1, hp = 1 })
				each("Near", with(run(30, 12), 2))
			end,
			function(each)
				each("Near", with(run(1, 12), 1))
				each("Next", with(run(1, 12), 1))
				each("Near", with(run(13, 12), 2))
			end,
		}, 60)
	end)

	it("finds a key again in a second list", function()
		local down = run(20, 10, -1)
		same({
			function(each)
				each("Near", with(down, 1))
				each("Near", with(run(12, 10), 2))
			end,
			-- These keys travel with their rows in both orders.
			function(each)
				each("Real", with(run(20, 10, -1), 1))
				each("Real", with(run(12, 10), 2))
			end,
			function(each)
				each("Near", with(run(1, 20), 3))
			end,
			-- The block must forget the previous list's keys.
			function(each)
				each("Near", with(run(13, 8), 4))
				each("Near", with(run(9, 12), 5))
			end,
		}, 40)
	end)

	it("ends at the 1,024 keys that wait for an event", function()
		same({
			function(each)
				each("Bare", run(1, 1100))
			end,
			function(each)
				each("Bare", run(1, 1000))
				each("Bare", run(2000, 100))
			end,
		}, 1500)
	end)

	it("goes on after 255 rows in one datagram", function()
		same({
			function(each, S)
				each("Bare", run(1, 700, 9))
				each("Tiny", run(1, 300))
				S.Tiny.FireAll({ id = 9 })
				each("Tiny", run(1, 200))
				each("Tiny", run(1, 200))
			end,
		}, 1400)
	end)

	it("writes a key again that only counts as the same", function()
		local zero, minus = with(run(0, 12), 1), with(run(0, 12), 1)
		minus[1].id = -0
		same({
			function(each)
				each("Real", zero)
			end,
			function(each)
				each("Real", minus)
			end,
			function(each)
				each("Real", zero)
			end,
		}, 36)
	end)

	it("asks a list with a metatable once for each value", function()
		local function steps()
			return {
				function(each, S)
					local list = with(run(1, 12), 1)
					each(
						"Near",
						setmetatable({}, {
							__len = function()
								return #list
							end,
							__index = function(_, i)
								if i == 8 then
									S.Near.FireAll({ id = 3, hp = 77 })
									S.Next.FireAll({ id = 3, hp = 78 })
								end
								return list[i]
							end,
						})
					)
				end,
			}
		end
		same(steps(), 13)
	end)

	it("stays out of a record that is being written", function()
		same({
			function(each, S)
				S.Tiny.FireAll({ id = 1 })
				whileEncoding = function()
					each("Tiny", run(100, 20))
					each("Near", with(run(100, 20), 1))
				end
				S.Odd.FireAll(7)
				S.Tiny.FireAll({ id = 2 })
			end,
		}, 43)
	end)

	it("knows its member's two-byte id from another's", function()
		local sim = track.Loopback(Wide, { Players = 1 })
		sim.Step(4)
		local byId = {}
		for _, ms in Harness.Server(sim).Members do
			local name = string.match(ms.FullName, "^CrowdEdgesWide%.(.+)$")
			if name ~= nil then
				byId[Ids.Encode(Harness.Server(sim).GroupKey.Ids, ms.GlobalS2C)] = name
			end
		end
		local pairsHeard = 0
		for id, name in byId do
			local other = byId[id + 128] -- same first id byte
			if id >= 128 and other ~= nil and pairsHeard < 5 then
				pairsHeard += 1
				local heard = {}
				for _, member in { name, other } do
					sim.As(sim.Players[1])[member].On(function(v)
						table.insert(heard, `{member} {v.id}`)
					end)
				end
				local want = {}
				for _, member in { name, other, name } do
					sim.Server[member].FireAllEach(run(1, 20))
					for i = 1, 20 do
						table.insert(want, `{member} {i}`)
					end
				end
				sim.Step(4)
				expect(heard).toEqual(want)
			end
		end
		expect(pairsHeard).toBe(5)
	end)
end)
