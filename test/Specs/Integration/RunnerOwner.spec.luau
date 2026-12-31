--!nonstrict
-- A GUI, tool or character script can disappear while another script reuses its runner.
-- A listener waiting on that runner must still resume.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local ScriptOwners = require(script.Parent.Parent.Parent.Helpers.ScriptOwners)

local expect, it = JestGlobals.expect, JestGlobals.it
local describe = if TestHost.IsLune then JestGlobals.describe else JestGlobals.describe.skip

local Signet = ReplicatedStorage.Packages.Signet

-- Simulations leave runners alone, so reproduce how Runtime.Start takes ownership in a
-- game.
local function adopt(owners)
	local Signal = owners.Require(Signet.Core.Signal)
	if Signal.Adopt ~= nil then
		Signal.Adopt()
	end
end

local function setup()
	local owners = ScriptOwners.New()
	local Net, t = owners.Net, owners.Net.T
	local Bundle = Net.Define("RunnerOwner", {
		Coins = Net.Value(t.U16, { Default = 0 }),
		Early = Net.ToClient(t.U8),
		Later = Net.ToClient(t.U8),
	})
	local sim = owners.As("Boot", function()
		local made = owners.SignetTest.Loopback(Bundle, { Mode = "Off" })
		made.Step(3)
		adopt(owners)
		return made
	end)
	local function step()
		owners.As("Boot", function()
			sim.Step(3)
		end)
	end
	return owners, sim, sim.As(sim.Players[1]), step
end

describe("A runner made inside a script that is destroyed later", function()
	it("does not take the waits of another script's Observe callback with it", function()
		local owners, sim, client, step = setup()
		owners.As("Gui", function()
			client.Coins.Observe(function() end):Disconnect()
		end)
		local after = {}
		owners.As("Main", function()
			client.Coins.Observe(function(value)
				if value ~= 0 then
					owners.Wait()
					table.insert(after, value)
				end
			end)
		end)
		owners.Destroy("Gui")
		sim.Server.Coins.Set(7)
		step()
		owners.Frame()
		expect(after).toEqual({ 7 })
		sim.Destroy()
	end)

	it("does not take the waits of another script's On listener with it", function()
		local owners, sim, client, step = setup()
		local player = sim.Players[1]
		local after = {}
		owners.As("Main", function()
			client.Later.On(function(value)
				owners.Wait()
				table.insert(after, value)
			end)
		end)
		sim.Server.Early.Fire(player, 1)
		-- The wait keeps the runner busy so the GUI's queued event needs a new one.
		sim.Server.Later.Fire(player, 8)
		step()
		local early = 0
		owners.As("Gui", function()
			client.Early.On(function(value)
				early = value
			end)
		end)
		expect(early).toBe(1)
		owners.Destroy("Gui")
		sim.Server.Later.Fire(player, 9)
		step()
		owners.Frame()
		expect(after).toEqual({ 8, 9 })
		sim.Destroy()
	end)

	it("is not kept when Signet starts inside its own callback", function()
		local owners = ScriptOwners.New()
		local Signal = owners.Require(Signet.Core.Signal)
		local after = {}
		owners.As("Gui", function()
			Signal.Run(function()
				owners.As("Boot", function()
					Signal.Adopt()
				end)
			end, error)
		end)
		owners.Destroy("Gui")
		owners.As("Main", function()
			Signal.Run(function()
				owners.Wait()
				table.insert(after, 1)
			end, error)
		end)
		owners.Frame()
		expect(after).toEqual({ 1 })
	end)

	it("belongs to the script that started Signet, whoever used one before", function()
		local owners = ScriptOwners.New()
		local MockNet = owners.Require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
		local Runtime = owners.Require(Signet.Runtime)
		local Signal, Kept = owners.Require(Signet.Core.Signal), owners.Require(Signet.Core.Kept)
		local function owner()
			local thread
			owners.As("Gui", function()
				Signal.Run(function()
					thread = coroutine.running()
				end, function() end)
			end)
			return owners.OwnerOf(thread)
		end
		-- Find the owner of the thread that reads remote events.
		local function receiver()
			local thread
			owners.As("Gui", function()
				Kept.Handler({
					Run = function()
						thread = coroutine.running()
					end,
				}, "Run", nil)()
			end)
			return owners.OwnerOf(thread)
		end
		expect({ owner(), receiver() }).toEqual({ "Gui", "Gui" }) -- log sink before startup
		local seams = MockNet.ServerSeams(MockNet.New({ Seed = 5 }))
		local rt = Runtime.New({
			Realm = "Server",
			Name = "RunnerOwner",
			Default = true,
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		owners.As("Boot", function()
			Runtime.Start(rt)
		end)
		expect({ owner(), receiver() }).toEqual({ "Boot", "Boot" })
		Runtime.Stop(rt)
	end)
end)
