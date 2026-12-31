--!nonstrict
-- Compact strings must survive single sends, bursts, broadcasts, lists and calls.
-- Patches must preserve them both as keys and inside rows.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local describe, it, expect, afterEach = Jest.describe, Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local loose = { PerSecond = 500, Burst = 500 }
local Short = t.String(20, { Compact = true })
local Line = t.Struct({ n = t.U16, from = Short, to = t.Optional(Short), text = t.String(256, { Compact = true }) })
local Bundle = Net.Define("CompactTexts", {
	Say = Net.ToServer(Line, { RateLimit = loose }),
	Hear = Net.ToClient(Line, { Broadcast = "Always" }),
	Tags = Net.ToClient(t.Struct({ id = t.U8, tag = Short }), { Delivery = "Latest", LatestKey = "id" }),
	Echo = Net.Call(Line, t.Array(Short, 4), { RateLimit = loose }),
	Board = Net.Value(
		t.Map(Short, t.Struct({ title = Short, note = t.Optional(Short), score = t.U16 }), 64),
		{ Delta = true }
	),
})

local WORDS = {
	"Iron Sword",
	"gg",
	"",
	"abc",
	"abcd",
	"Night_Owls 7",
	"Sky Pirates",
	"en-US",
	"Señor",
	"a.b.c.d",
	"ZZZZZZZZZZZZZZZZZZZZ",
}
local function text(n, phase)
	local word = string.rep("Trade 2 pets for_gems ", n // 22 + 1)
	return string.sub(word, 1, n - 1) .. (if phase % 3 == 0 then "!" else "z")
end
local function line(i)
	return {
		n = i,
		from = WORDS[i % #WORDS + 1],
		to = if i % 2 == 0 then WORDS[i // 2 % #WORDS + 1] else nil,
		text = text(i % 90 + 1, i),
	}
end

for _, mode in { "Integrity", "Off" } do
	describe(`compact texts in Mode {mode}`, function()
		it("arrive as they were sent, alone and in bursts, both ways", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice = sim.Players[1]
			local up, down, sent = {}, {}, {}
			sim.Server.Say.On(function(_, v)
				table.insert(up, v)
			end)
			sim.As(sim.Players[2]).Hear.On(function(v)
				table.insert(down, v)
			end)
			sim.Step(5)
			for i = 1, 240 do
				table.insert(sent, line(i))
				sim.As(alice).Say.Fire(sent[i])
				sim.Server.Hear.FireAll(sent[i])
				if i < 180 or i % 10 == 0 then
					sim.Step(2)
				end
			end
			sim.Step(10)
			expect(up).toEqual(sent)
			expect(down).toEqual(sent)
		end)

		it("arrive in lists and in the answers of calls", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local C = sim.As(sim.Players[1])
			local tags, list = {}, {}
			C.Tags.On(function(v)
				tags[v.id] = v.tag
			end)
			for i = 1, 40 do
				list[i] = { id = i, tag = WORDS[i % #WORDS + 1] }
			end
			sim.Server.Tags.FireAllEach(list)
			sim.Server.Echo.Handle(function(_, v)
				return { v.from, v.to or "none", "ok-", v.from }
			end)
			local answer
			task.spawn(function()
				answer = C.Echo.Try(line(14))
			end)
			sim.Step(20)
			expect(#tags).toBe(40)
			for i, v in list do
				expect(tags[i]).toBe(v.tag)
			end
			expect(answer).toEqual({ Ok = true, Value = { line(14).from, line(14).to, "ok-", line(14).from } })
		end)

		it("key a Delta value and lie in its rows through patches", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local C, S = sim.As(sim.Players[1]), sim.Server
			local want, seen = {}, 0
			for i = 1, 40 do
				want[`{WORDS[i % #WORDS + 1]:sub(1, 12)} {i}`] = { title = WORDS[i % 7 + 1], score = i }
			end
			S.Board.Set(table.clone(want))
			C.Board.Observe(function()
				seen += 1
			end)
			sim.Step(5)
			expect(C.Board.Get()).toEqual(want)
			local keys = {}
			for key in want do
				table.insert(keys, key)
			end
			table.sort(keys)
			for round = 1, 60 do
				local patch, removed = {}, {}
				for k = 1, 1 + round % 3 do
					local key = keys[(round * 7 + k * 11) % #keys + 1]
					if round % 5 == 0 then
						table.insert(removed, key)
						want[key] = nil
					else
						local row = { title = WORDS[(round + k) % #WORDS + 1], score = round * k }
						row.note = if round % 4 == 0 then WORDS[round % #WORDS + 1] else nil
						patch[key] = row
						want[key] = row
					end
				end
				S.Board.Patch(patch, removed)
				sim.Step(2)
				expect(C.Board.Get()).toEqual(want)
				expect(S.Board.Get()).toEqual(want)
			end
			expect(seen > 40).toBe(true)
		end)
	end)
end
