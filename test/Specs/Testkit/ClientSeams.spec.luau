--!nonstrict
-- The launch probes decorate the cached transport every time Loopback acquires it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local raw = MockNet.ClientSeams
local Bundle = Net.Define("TestkitClientSeamsOnce", { Ping = Net.ToServer(Net.T.U8) })

afterEach(function()
	MockNet.ClientSeams = raw
end)

describe("instrumenting Loopback client transports", function()
	for _, mode in { "Off", "Integrity" } do
		it(`installs each decorator once even with delayed startup ({mode})`, function()
			local calls, actual, counted = 0, 0, 0
			MockNet.ClientSeams = function(net, player)
				calls += 1
				local seams = raw(net, player)
				local index = calls
				local fire = seams.Transport.FireServer
				seams.Transport.FireServer = function(lane, frame, ...)
					if index == 1 then
						actual += buffer.len(frame)
					end
					counted += buffer.len(frame)
					fire(lane, frame, ...)
				end
				return seams
			end
			local sim = SignetTest.Loopback(Bundle, { Mode = mode, Seed = 7, LoadDelay = 0.1 })
			sim.Destroy()
			expect(actual).toBeGreaterThan(0)
			expect(counted).toBe(actual)
			expect(calls).toBe(1)
		end)
	end
end)
