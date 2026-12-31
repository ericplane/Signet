--!nonstrict
-- A t.Custom writer must deliver exactly the bytes it writes even when a previous
-- Latest send leaves data in the reserved space.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local track = H.Tracker()
Jest.afterEach(track.Cleanup)

-- The writer reserves 16 bytes but fills only the first 4 to 16.
local words = t.Custom({
	Id = "ReviewLatestWords",
	MinSize = 4,
	MaxSize = 16,
	Write = function(b, at, list)
		buffer.writeu32(b, at, #list)
		for i, word in list do
			buffer.writeu32(b, at + 4 * i, word)
		end
		return 4 + 4 * #list
	end,
	Read = function(b, at, available)
		local n = if available >= 4 then buffer.readu32(b, at) else 99
		if available < 4 + 4 * n then
			error("short")
		end
		local list = {}
		for i = 1, n do
			list[i] = buffer.readu32(b, at + 4 * i)
		end
		return list, 4 + 4 * n
	end,
})
local LATEST = { Delivery = "Latest" }
local nested: (() -> ())? = nil
local outer = t.Wrap(t.U8, function(v)
	local f = nested
	nested = nil
	if f then
		f()
	end
	return v
end, function(v)
	return v
end)
local def = Net.Define("ReviewLatestWords", {
	State = Net.ToClient({ a = t.U32, b = t.U32, c = t.U32 }, { Delivery = "Latest", LatestKey = "a" }),
	Echo = Net.ToClient(words, LATEST),
	Outer = Net.ToClient(outer),
	Mid = Net.ToClient(outer),
	Read = Net.Call(t.U8, words),
})

for _, mode in { "Off", "Integrity" } do
	Jest.it(`delivers a custom writer's bytes after Latest sends of every kind ({mode})`, function()
		local sim = track.Loopback(def, { Mode = mode, Players = 3 })
		local S, p, q = sim.Server, sim.Players[1], sim.Players[2]
		local group = sim.ServerNet.Group("ReviewLatestWords" .. mode)
		group:Add(p)
		group:Add(q)
		local got = {}
		for i, player in sim.Players do
			sim.As(player).Echo.On(function(list)
				table.insert(got, `{i}: {table.concat(list, " ")}`)
			end)
		end
		sim.Step(4)
		local function row(n: number)
			return { a = n, b = 1000 + n, c = 2000 + n }
		end
		local sends = {
			function()
				S.State.FireAll(row(1))
			end,
			function()
				S.State.FireAllEach({ row(1), row(2) })
			end,
			function()
				S.State.FireGroup(group, row(3))
			end,
			function()
				for i = 1, 3 do
					S.State.Fire(p, row(10 + i))
				end
			end,
		}
		for i, send in sends do
			for _, list in { {}, { i }, { i, 7, 8 } } do
				local text = table.concat(list, " ")
				send()
				S.Echo.Fire(p, list)
				sim.Step(3)
				send()
				S.Echo.FireGroup(group, list)
				sim.Step(3)
				-- Run the same send inside one encode and then inside
				-- two nested encodes.
				send()
				nested = function()
					S.Echo.Fire(q, list)
				end
				S.Outer.Fire(q, 1)
				sim.Step(3)
				send()
				nested = function()
					nested = function()
						S.Echo.Fire(q, list)
					end
					S.Mid.Fire(q, 2)
				end
				S.Outer.Fire(q, 1)
				sim.Step(3)
				table.sort(got)
				Jest.expect(got).toEqual({ `1: {text}`, `1: {text}`, `2: {text}`, `2: {text}`, `2: {text}` })
				table.clear(got)
			end
		end
		S.Read.Handle(function(_, n)
			sends[n]()
			return { n, 5 }
		end)
		for n = 1, #sends do
			local result = sim.Await(function()
				return sim.As(p).Read.Try(n)
			end)
			Jest.expect(result).toEqual({ Ok = true, Value = { n, 5 } })
		end
		Jest.expect(#sim.Violations(p)).toBe(0)
	end)
end
