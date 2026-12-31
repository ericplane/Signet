--!strict
-- Signal.Fire must skip a listener disconnected earlier in the same call and deliver
-- the next call even if game code closes the parked runner.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signal = require(ReplicatedStorage.Packages.Signet.Core.Signal)

describe("Signal.Fire", function()
	it("skips a listener that an earlier listener of the same Fire disconnected", function()
		local signal: any = Signal.New()
		local ran: { string } = {}
		local second: any = nil
		signal:Connect(function()
			table.insert(ran, "first")
			second:Disconnect()
		end)
		second = signal:Connect(function()
			table.insert(ran, "second")
		end)
		signal:Fire()
		expect(ran).toEqual({ "first" })
		signal:Fire()
		expect(ran).toEqual({ "first", "first" })
	end)

	it("loses no call after game code closed the parked runner thread", function()
		local signal: any = Signal.New()
		local kept: thread? = nil
		local count = 0
		signal:Connect(function()
			kept = coroutine.running()
			count += 1
		end)
		signal:Fire()
		expect(count).toBe(1)
		coroutine.close(kept :: thread)
		signal:Fire()
		expect(count).toBe(2)
	end)
end)
