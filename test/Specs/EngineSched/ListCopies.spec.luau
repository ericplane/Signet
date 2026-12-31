--!nonstrict
-- FireList, FireGroup, FireFilter and FireExcept can encode once and read the shared id
-- once per send. A player who is still loading needs the general route.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Test = require(RS.DevPackages.SignetTest)
local Net = require(RS.Packages.Signet)
local Stream = require(RS.Packages.Signet.Sched.Stream)
local describe, it, expect = Jest.describe, Jest.it, Jest.expect
local bundle = Net.Define("ServerScopedCheck", {
	Hit = Net.ToClient(Net.T.U16),
	Slow = Net.ToClient(Net.T.U16, { Priority = "Low" }),
	Inventory = Net.ToClient(Net.T.U16, { Priority = "Bulk" }),
	Puff = Net.ToClient(Net.T.U16, { Delivery = "Unreliable" }),
	Twin = Net.ToClient(Net.T.U16, { Delivery = "Unordered" }),
	Level = Net.ToClient(Net.T.U16, { Delivery = "Latest" }),
	Unit = Net.ToClient({ id = Net.T.U8, x = Net.T.U16 }, { Delivery = "Latest", LatestKey = "id" }),
}, { Audience = "Everyone" })

local function listen(sim, player)
	local got = {}
	local client = sim.As(player)
	for _, name in { "Hit", "Slow", "Inventory", "Puff", "Twin", "Level", "Unit" } do
		got[name] = {}
		client[name].On(function(v)
			table.insert(got[name], v)
		end)
	end
	return got
end

describe("a send to a list of players", function()
	for _, mode in { "Off", "Integrity" } do
		it(`reads each canonical id once when copying to direct targets ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 4, Seed = 7 })
			sim.Step(10)
			local group = sim.ServerNet.Group("Crew")
			local p, q, r, out = table.unpack(sim.Players)
			local got = {}
			for _, pl in sim.Players do
				got[pl] = listen(sim, pl)
				if pl ~= out then
					group:Add(pl)
				end
			end
			local list = { p, q, p, r }
			local old, calls = Stream.IdLength, 0
			Stream.IdLength = function(...)
				calls += 1
				return old(...)
			end
			local ok, err = pcall(function()
				sim.Server.Hit.FireList(list, 10)
				sim.Server.Slow.FireGroup(group, 11)
				sim.Server.Inventory.FireFilter(function(pl)
					return pl ~= out
				end, 12)
				sim.Server.Puff.FireExcept(out, 13)
				sim.Server.Twin.FireGroup(group, 14)
				sim.Server.Level.FireList(list, 15)
				sim.Server.Unit.FireExcept(out, { id = 1, x = 16 })
				sim.Server.Unit.FireExcept(out, { id = 2, x = 17 })
				sim.Server.Unit.FireExcept(out, { id = 1, x = 18 })
			end)
			Stream.IdLength = old
			assert(ok, tostring(err))
			sim.Step(10)
			for _, pl in { p, q, r } do
				expect(got[pl]).toEqual({
					Hit = { 10 },
					Slow = { 11 },
					Inventory = { 12 },
					Puff = { 13 },
					Twin = { 14 },
					Level = { 15 },
					Unit = { { id = 1, x = 18 }, { id = 2, x = 17 } },
				})
			end
			expect(got[out]).toEqual({
				Hit = {},
				Slow = {},
				Inventory = {},
				Puff = {},
				Twin = {},
				Level = {},
				Unit = {},
			})
			expect(calls).toBe(9)
			sim.Destroy()
		end)
		it(`routes pending reliable copies and drops early datagrams behind the hook ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 1, Seed = 7, Manual = true })
			sim.Run(0.75)
			local p, q = sim.Players[1], sim.AddPlayer({ LoadDelay = 0.1 })
			local first, second = listen(sim, p), listen(sim, q)
			local group = sim.ServerNet.Group("Crew")
			group:Add(p)
			group:Add(q)
			local list = { p, q }
			local count = 0
			local hook = sim.ServerNet.Use({
				Name = "veto",
				Outbound = function()
					count += 1
					return false
				end,
			})
			sim.Server.Hit.FireGroup(group, 1)
			hook:Disconnect()
			sim.Server.Hit.FireList(list, 2)
			sim.Server.Puff.FireList(list, 3)
			sim.Run(1)
			expect(count).toBe(1)
			expect(first.Hit).toEqual({ 2 })
			expect(second.Hit).toEqual({ 2 })
			expect(first.Puff).toEqual({ 3 })
			expect(second.Puff).toEqual({})
			sim.Destroy()
		end)
		it(`writes an Unordered copy as Fire does: the player's own number, and a datagram twin ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 2, Seed = 7 })
			sim.Step(10)
			local p, q = table.unpack(sim.Players)
			local function lanes(player)
				local session = sim._ServerRuntime.Sessions[player]
				local out = {}
				for i, s in { session.Rel, session.Dgram } do
					out[i] = {}
					for k = s.Head, s.Count do
						local start = Stream.Start(s, k)
						table.insert(out[i], buffer.tostring(s.Buf):sub(start + 1, s.Ends[k]))
					end
				end
				return out
			end
			-- Give p a one-record lead over q before sending to both.
			sim.Server.Twin.Fire(p, 7)
			sim.Server.Twin.FireList({ p, q }, 7)
			sim.Server.Twin.Fire(p, 7)
			sim.Server.Twin.Fire(q, 7)
			for player, count in { [p] = 3, [q] = 2 } do
				local rel, dgram = table.unpack(lanes(player))
				expect(#rel).toBe(count)
				expect(dgram).toEqual(rel)
				for k, bytes in rel do
					expect((string.unpack("<I4", bytes, #bytes - 5))).toBe(k - 1)
					expect(string.sub(bytes, 1, -7)).toBe(string.sub(rel[count], 1, -7))
				end
			end
			sim.Destroy()
		end)
		it(`drops a Latest copy for a player who is loading, between two who are ready ({mode})`, function()
			local sim = Test.Loopback(bundle, { Mode = mode, Players = 2, Seed = 7, Manual = true })
			sim.Run(0.75)
			local p, r = table.unpack(sim.Players)
			local q = sim.AddPlayer({ LoadDelay = 0.1 })
			local got = { listen(sim, p), listen(sim, q), listen(sim, r) }
			sim.Server.Level.FireList({ p, q, r }, 5)
			sim.Server.Level.FireList({ q, p }, 6)
			sim.Server.Level.FireList({ p, q }, 7)
			sim.Run(1)
			expect(got[2].Level).toEqual({})
			sim.Server.Level.FireList({ q, p }, 8)
			sim.Run(0.1)
			expect(got[1].Level).toEqual({ 7, 8 })
			expect(got[2].Level).toEqual({ 8 })
			expect(got[3].Level).toEqual({ 5 })
			for i, pl in { p, q, r } do
				for _, name in { "Hit", "Slow", "Inventory", "Puff", "Twin", "Unit" } do
					expect(got[i][name]).toEqual({})
				end
				expect(#sim.Violations(pl)).toBe(0)
			end
			sim.Destroy()
		end)
	end
end)

local T = Net.T
local copies = Net.Define("ListCopiesKinds", {
	Rel = Net.ToClient(T.Buffer(300)),
	Low = Net.ToClient(T.Buffer(300), { Priority = "Low" }),
	Bulk = Net.ToClient(T.Buffer(300), { Priority = "Bulk" }),
	Puff = Net.ToClient(T.Buffer(300), { Delivery = "Unreliable" }),
	LowPuff = Net.ToClient(T.Buffer(300), { Delivery = "Unreliable", Priority = "Low" }),
	Part = Net.ToClient({ a = T.AnyInstance, b = T.AnyInstance }, { Delivery = "Unreliable" }),
	RelPart = Net.ToClient({ a = T.AnyInstance, b = T.AnyInstance }),
	Any = Net.ToClient(T.Unknown(64), { Delivery = "Unreliable" }),
})

it(
	"a copy lies in the player's stream as Fire leaves it: bytes, Instances, member, priority, age and charge",
	function()
		local sim = Test.Loopback(copies, { Mode = "Integrity", Players = 2, Seed = 7 })
		sim.Step(10)
		local p, q = table.unpack(sim.Players)
		local sessions = sim._ServerRuntime.Sessions
		local values = {
			Part = { a = workspace, b = RS },
			RelPart = { a = workspace, b = RS },
			Any = { 1, { 2, { "three" } } },
		}
		local charged = 0
		for _, name in { "Rel", "Low", "Bulk", "Puff", "LowPuff", "Part", "RelPart", "Any" } do
			local function last(player)
				local session = sessions[player]
				local out = {}
				for _, lane in { "Rel", "Bulk", "Dgram" } do
					local s = session[lane]
					if s ~= nil and s.Count >= s.Head then
						local k = s.Count
						local refs =
							table.move(s.Refs, (if k == 1 then 0 else s.RefEnds[k - 1]) + 1, s.RefEnds[k], 1, {})
						charged += s.Gen[k]
						out[lane] = {
							Count = k,
							Bytes = buffer.tostring(s.Buf):sub(Stream.Start(s, k) + 1, s.Ends[k]),
							Refs = #refs,
							First = refs[1] == workspace,
							Member = s.Member[k] and s.Member[k].FullName,
							Prio = s.Prio[k],
							Born = s.Born[k],
							Gen = s.Gen[k],
						}
					end
				end
				return out
			end
			local value = values[name] or buffer.fromstring(string.rep("ab", 60))
			sim.Server[name].Fire(p, value)
			sim.Server[name].Fire(q, value)
			local fired = { last(p), last(q) }
			sim.ServerNet.Flush()
			sim.Server[name].FireList({ p, q }, value)
			local copied = { last(p), last(q) }
			expect((next(copied[1]))).never.toBeNil()
			expect({ name, copied }).toEqual({ name, fired })
			sim.ServerNet.Flush()
		end
		expect(charged > 0).toBe(true)
		sim.Destroy()
	end
)
