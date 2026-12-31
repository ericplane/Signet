--!nonstrict
-- These cases exercise mocks on both simulated faces and faces returned by Net.Define.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Gate = require(script.Parent.Gate)

local it, expect = JestGlobals.it, JestGlobals.expect

Gate.Describe("Mock and Emit end to end", function()
	local Net, SignetTest = Gate.Modules()
	local t = Net.T
	local Shop = Net.Define("TestkitE2EShop", {
		Buy = Net.Call({ item = t.String(32) }, { coins = t.U32 }),
		Stock = Net.ToClient(t.Map(t.U16, t.U8, 64)),
	})

	it("answers mocked calls on a sim's client face without touching the network", function()
		local sim = SignetTest.Loopback(Shop)
		local client = sim.As(sim.Players[1])
		local mocked = SignetTest.Mock(client, {
			Buy = function(request)
				return { coins = #request.item }
			end,
		})
		expect(mocked.Buy.Invoke({ item = "Sword" })).toEqual({ coins = 5 })
		expect(mocked.Buy.Try({ item = "Bow" })).toEqual({ Ok = true, Value = { coins = 3 } })
		expect(mocked.Stock).toBe(client.Stock)
		sim.Destroy()
	end)

	it("raises a CallFailure Net.IsCallFailure recognises when an answer errors", function()
		local sim = SignetTest.Loopback(Shop)
		local mocked = SignetTest.Mock(sim.As(sim.Players[1]), {
			Buy = function()
				error("closed", 0)
			end,
		})
		local ok, failure = pcall(mocked.Buy.Invoke, { item = "Sword" })
		expect(ok).toBe(false)
		expect(Net.IsCallFailure(failure)).toBe(true)
		expect(failure.Error).toBe("HandlerError")
		sim.Destroy()
	end)

	it("emits to a face's local listeners and validates the value", function()
		local sim = SignetTest.Loopback(Shop)
		local client = sim.As(sim.Players[1])
		local got
		client.Stock.On(function(stock)
			got = stock
		end)
		SignetTest.Emit(client.Stock, { [12] = 3 })
		sim.Step()
		expect(got).toEqual({ [12] = 3 })
		expect(function()
			SignetTest.Emit(client.Stock, { [12] = 300 })
		end).toThrow("Signet: TestkitE2EShop.Stock")
		sim.Destroy()
	end)
end)
