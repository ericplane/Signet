--!nonstrict
-- On every delivery mode and in calls, t.Handle carries an engine InstanceHandle
-- alongside the frame in both directions.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Part = t.Instance.BasePart
local Handle = t.Handle(Part)
local FAST = { PerSecond = 500, Burst = 500 }
local Main = Net.Define("IntegrationHandles", {
	Use = Net.ToServer(Handle, { RateLimit = FAST }),
	Race = Net.ToServer(Handle, { Delivery = "Unordered", RateLimit = FAST }),
	Aim = Net.ToServer(Handle, { Delivery = "Unreliable", RateLimit = FAST }),
	Hold = Net.ToServer({ id = t.U8, on = Handle }, { Delivery = "Latest", LatestKey = "id" }),
	Many = Net.ToServer({ list = t.Array(Handle, 30), set = t.Set(Handle, 10), map = t.Map(Handle, t.U8, 10) }),
	Plain = Net.ToServer(Part),
	Ask = Net.Call(Handle, Handle),
	AskClient = Net.CallClient(Handle, Handle),
	Show = Net.ToClient(Handle),
	Flash = Net.ToClient(Handle, { Delivery = "Unreliable" }),
})

local arena = Instance.new("Folder")
arena.Name = "IntegrationHandles"
arena.Parent = game:GetService("Workspace")
local part = Instance.new("Part")
part.Parent = arena

local function start(mode: string)
	local sim = track.Loopback(Main, { Mode = mode, Players = 1, Config = { Server = { Policy = "Report" } } })
	local alice = sim.Players[1]
	Harness.Join(sim, alice)
	return sim, alice, sim.As(alice)
end

for _, mode in Harness.Modes do
	describe(`t.Handle (Mode {mode})`, function()
		it("reaches the server from a client on every delivery, and marks no one", function()
			local sim, alice, me = start(mode)
			local got = {}
			for _, name in { "Use", "Race", "Aim" } do
				sim.Server[name].On(function(_, handle)
					table.insert(got, `{name} {handle:Get() == part} {handle:Wait(1) == part}`)
				end)
			end
			sim.Server.Hold.On(function(_, value)
				table.insert(got, `Hold {value.on:Get() == part}`)
			end)
			local received
			sim.As(alice).Show.On(function(handle)
				received = handle
			end)
			sim.Server.Show.Fire(alice, part)
			Harness.Frames(sim, 10)
			-- The same handle can start as an Instance, an engine handle or a handle
			-- received from the other side.
			for _, value in { part, InstanceHandle.new(part), received } do
				table.clear(got)
				me.Use.Fire(value)
				me.Race.Fire(value)
				me.Aim.Fire(value)
				me.Hold.Fire({ id = 1, on = value })
				Harness.Frames(sim, 10)
				table.sort(got)
				expect(got).toEqual({ "Aim true true", "Hold true", "Race true true", "Use true true" })
			end
			expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
		end)

		it("carries lists, sets and maps of handles, 50 in one event", function()
			local sim, alice, me = start(mode)
			local list, set, map = table.create(30, part), {}, {}
			for i = 1, 10 do
				local other = Instance.new("Part")
				other.Name = `H{i}`
				other.Parent = arena
				set[other], map[other] = true, i
			end
			local seen
			sim.Server.Many.On(function(_, value)
				seen = { List = 0, Set = 0, Map = 0 }
				for _, handle in value.list do
					seen.List += if handle:Get() == part then 1 else 0
				end
				for handle in value.set do
					seen.Set += if set[handle:Get()] then 1 else 0
				end
				for handle, i in value.map do
					seen.Map += if map[handle:Get()] == i then 1 else 0
				end
			end)
			me.Many.Fire({ list = list, set = set, map = map })
			Harness.Frames(sim, 10)
			expect(seen).toEqual({ List = 30, Set = 10, Map = 10 })
			expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
		end)

		it("goes both ways in calls, and tells of an Instance the receiver does not have as nil", function()
			local sim, alice, me = start(mode)
			sim.Server.Ask.Handle(function(_, handle)
				return handle
			end)
			me.AskClient.Handle(function(handle)
				return handle
			end)
			for _, target in { part, false } do
				local value = InstanceHandle.new(target or nil)
				for _, call in
					{
						function()
							return me.Ask.Try(value)
						end,
						function()
							return sim.Server.AskClient.Try(alice, value)
						end,
					}
				do
					local result = sim.Await(call)
					expect(result.Ok).toBe(true)
					expect(result.Value:Get() == (target or nil)).toBe(true)
				end
			end
			local flashed = 0
			me.Flash.On(function(handle)
				flashed += if handle:Get() == part then 1 else 0
			end)
			sim.Server.Flash.Fire(alice, part)
			Harness.Frames(sim, 10)
			expect(flashed).toBe(1)
			expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
		end)

		it("marks a client that puts a handle in an Instance's place, or an Instance in a handle's", function()
			for name, forged in { Plain = InstanceHandle.new(part), Use = part } do
				local sim, alice, me = start(mode)
				local heard = 0
				sim.Server[name].On(function()
					heard += 1
				end)
				local transport = Harness.Client(sim, alice).Transport
				local fire = transport.FireServer
				transport.FireServer = function(lane, frame, ref, ...)
					return if ref == nil then fire(lane, frame) else fire(lane, frame, forged, ...)
				end
				me[name].Fire(part)
				Harness.Frames(sim, 10)
				expect({ heard, Harness.PlayerState(sim, alice).Strikes }).toEqual({ 0, { InstanceType = 1 } })
				track.Cleanup()
			end
		end)
	end)
end
