--!nonstrict
-- The server holds events until the client requires their define. Changing keys while
-- some events still wait in bulk must preserve their order and deliver each once.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Main = Net.Define("RekeyHeldMain", {
	Large = Net.ToClient(t.Buffer(20000)),
	Bulk = Net.ToClient(t.U8, { Priority = "Bulk" }),
})
local Late = Net.Define("RekeyHeldLate", {
	Say = Net.ToClient(t.U8),
	Shared = Net.ToClient(t.U8, { Broadcast = "Always" }),
	Bulk = Net.ToClient(t.U8, { Priority = "Bulk" }),
	Wide = Net.ToClient(t.Buffer(20000), { Priority = "Bulk" }),
	Large = Net.ToClient(t.Buffer(20000), { Broadcast = "Always" }),
})

local record = Harness.Internal.BundleRecord(Late)

local function start(mode: string, server: any?)
	local sim = track.Loopback(Main, {
		Players = 0,
		Manual = true,
		Seed = 5,
		Mode = mode,
		Defines = { Late },
		Config = { Server = server },
	})
	table.remove(sim._Records, table.find(sim._Records, record)) -- define absent on the client
	local alice = sim.AddPlayer()
	sim.Run(1)
	return sim, alice
end

local function rekey(sim, player)
	SessionServer.Rehello(Harness.Server(sim), Harness.Session(sim, player), Harness.Const.Rehello.FlushError)
end

local function listen(sim, player, name: string): { any }
	local got = {}
	Harness.Internal.Runtime.Register(sim._ClientRuntime(player), record)
	sim.AsOf(Late, player)[name].On(function(value)
		table.insert(got, if type(value) == "buffer" then buffer.len(value) else value)
	end)
	return got
end

describe("a re-key while events wait for the client to require their define", function()
	for _, mode in Harness.Modes do
		for _, name in { "Say", "Shared", "Bulk" } do
			for _, way in { "Fire", "FireAll" } do
				it(`hands each on once and in order ({mode}, {name}.{way})`, function()
					for apart = 0, 3 do -- frames between steps
						local sim, alice = start(mode)
						local member = sim.ServerOf(Late)[name]
						local function send(n: number)
							if way == "Fire" then
								member.Fire(alice, n)
							else
								member.FireAll(n)
							end
						end
						send(1)
						Harness.Frames(sim, apart)
						send(2)
						rekey(sim, alice)
						send(3)
						Harness.Frames(sim, apart)
						send(4)
						local got = listen(sim, alice, name)
						send(5)
						Harness.Frames(sim, 60)
						send(6)
						Harness.Frames(sim, 5)
						expect(got).toEqual({ 1, 2, 3, 4, 5, 6 })
					end
				end)
			end
		end

		it(`leaves out what found no room there ({mode})`, function()
			local sim, alice = start(mode)
			local sent = {}
			for i = 1, 257 do
				sim.ServerOf(Late).Shared.FireAll(i % 256)
				sent[i] = i % 256
			end
			rekey(sim, alice)
			local got = listen(sim, alice, "Shared")
			Harness.Frames(sim, 60)
			expect(sim.Stats().Definitions["RekeyHeldLate.Shared"].DroppedByReason).toEqual({ Held = 1 })
			sent[257] = nil
			expect(got).toEqual(sent)
		end)

		it(`goes on with what is on its way ({mode})`, function()
			local sim, alice = start(mode, { OutboundBytesPerSecond = 60000, OutboundBurst = 16000 })
			local large = sim.ServerOf(Late).Large
			for i = 1, 3 do
				large.FireAll(buffer.create(15000 + i))
			end
			local got = listen(sim, alice, "Large")
			local ds = Harness.Internal.Runtime.Member(Harness.Server(sim), record.ByPath.Large).Define
			local session = Harness.Session(sim, alice)
			Harness.StepUntil(sim, function()
				return session.Acks[session.SlotOf[ds]] == 0
			end, 60, "the client's word that it has the define")
			expect(Harness.PlayerState(sim, alice).Holds[ds] ~= nil).toBe(true)
			large.FireAll(buffer.create(15004))
			rekey(sim, alice)
			Harness.Frames(sim, 180)
			expect(got).toEqual({ 15001, 15002, 15003, 15004 })
		end)
	end
end)

describe("bulk events sent before a player was ready, for a define their client requires late", function()
	local function slow(mode: string)
		local sim = track.Loopback(Main, {
			Players = 0,
			Manual = true,
			Seed = 5,
			Mode = mode,
			Defines = { Late },
			Config = {
				Profile = { ServerToClient = "Signed", SaltIds = true },
				Server = { OutboundBytesPerSecond = 30000, OutboundBurst = 4000 },
			},
		})
		table.remove(sim._Records, table.find(sim._Records, record))
		return sim, sim.AddPlayer()
	end

	for _, mode in Harness.Modes do
		for _, way in { "Fire", "FireAll" } do
			it(`stay ahead of those sent later ({mode}, {way})`, function()
				local both = 0
				for apart = 10, 70, 6 do -- event after which the client requires the define
					local sim, alice = slow(mode)
					local other, sent = {}, {}
					sim.As(alice).Bulk.On(function(n)
						table.insert(other, n)
					end)
					local member = sim.ServerOf(Late).Bulk
					local function send(n: number)
						sent[n] = n
						if way == "Fire" then
							member.Fire(alice, n)
						else
							member.FireAll(n)
						end
						sim.Server.Bulk.Fire(alice, n)
					end
					for n = 1, 4 do
						send(n)
					end
					-- This send and the ones below leave no spare bandwidth for bulk.
					sim.Server.Large.Fire(alice, buffer.create(9000))
					local got = nil
					for n = 5, 80 do
						Harness.Frames(sim, 1)
						local session = Harness.Session(sim, alice)
						if session.DrainComplete and (session :: any)._BulkCanon >= session.Bulk.Head then
							both += 1
						end
						send(n)
						if n <= 60 then
							sim.Server.Large.Fire(alice, buffer.create(600))
						end
						if n == apart then
							got = listen(sim, alice, "Bulk")
						end
					end
					Harness.Frames(sim, 180)
					local early = {}
					for _, n in got :: any do
						if way == "Fire" or n <= apart then
							-- Once the client has the define, FireAll bypasses bulk and
							-- can overtake held events.
							table.insert(early, n)
						end
					end
					expect({ apart, early }).toEqual({
						apart,
						if way == "Fire" then sent else table.move(sent, 1, apart, 1, {}),
					})
					table.sort(got :: any)
					expect({ apart, got, other }).toEqual({ apart, sent, sent })
				end
				expect(both > 0).toBe(true)
			end)
		end

		it(`are heard once when the broadcast itself waits for bandwidth ({mode})`, function()
			local sim, alice = slow(mode)
			local late = sim.ServerOf(Late)
			late.Bulk.FireAll(1)
			sim.Server.Large.Fire(alice, buffer.create(9000))
			local got = nil
			for n = 1, 60 do
				Harness.Frames(sim, 1)
				sim.Server.Large.Fire(alice, buffer.create(600))
				if n == 20 then
					-- The 17,000-byte broadcast exceeds the smallest frame limit, so it
					-- must wait for bandwidth.
					late.Wide.FireAll(buffer.create(17000))
					got = listen(sim, alice, "Wide")
				end
			end
			Harness.Frames(sim, 180)
			expect(got).toEqual({ 17000 })
		end)
	end
end)
