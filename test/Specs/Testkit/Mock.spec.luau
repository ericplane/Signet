--!nonstrict
-- Stand-in face trees isolate Mock and Emit from schema construction.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Mock = require(ReplicatedStorage.DevPackages.SignetTest.Mock)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

-- Both Shop faces share one fake runtime. A missing namespace entry raises the same
-- spelling error as a face.
local function shop(studio: boolean?)
	local net, ctl = Fakes.Net()
	local _, record = Fakes.Bundle("Shop", {
		Buy = { Kind = "Call" },
		Sell = { Kind = "Call", Tuple = true },
		["Ability.Cast"] = { Kind = "Call" },
		Stock = {
			Kind = "ToClient",
			Payload = {
				S2C = {
					Explain = function(value)
						return if type(value) == "table" then nil else `data: expected a table (t.Map), got {value}`
					end,
				},
			},
		},
		Confirm = { Kind = "CallClient" },
	})
	local rt = { Name = "Client", Studio = studio ~= false }
	local function member(path)
		return { Record = record.ByPath[path], FullName = record.ByPath[path].FullName, Runtime = rt }
	end
	local function strict(name, tree)
		return setmetatable(tree, {
			__index = function(_, key)
				error(`Signet: {name} has no definition '{key}'`, 2)
			end,
		})
	end
	local invoked = {}
	local function original(path, side)
		return ctl.RegisterFace({
			Invoke = function()
				table.insert(invoked, path)
				return "real"
			end,
			Try = function()
				return { Ok = true, Value = "real" }
			end,
			Extra = "kept",
		}, rt, member(path), side)
	end
	local client = strict("Shop", {
		Buy = original("Buy", "Client"),
		Sell = original("Sell", "Client"),
		Ability = strict("Shop.Ability", { Cast = original("Ability.Cast", "Client") }),
		Stock = ctl.RegisterFace({ On = function() end }, rt, member("Stock"), "Client"),
		Confirm = ctl.RegisterFace({ Handle = function() end }, rt, member("Confirm"), "Client"),
	})
	local server = strict("Shop", {
		Buy = ctl.RegisterFace({ Handle = function() end }, rt, member("Buy"), "Server"),
		Confirm = original("Confirm", "Server"),
	})
	return net, client, server, invoked, rt
end

describe("Mock", function()
	it("answers mocked calls locally and drops the trailing InvokeOptions", function()
		local net, client, _, invoked = shop()
		local seen
		local mocked = Mock.Mock(net, client, {
			Buy = function(...)
				seen = table.pack(...)
				return { Coins = 50 }
			end,
		})
		expect(mocked.Buy.Invoke({ Item = "Sword" }, { Timeout = 1 })).toEqual({ Coins = 50 })
		expect(seen.n).toBe(1)
		expect(seen[1]).toEqual({ Item = "Sword" })
		expect(mocked.Buy.Try({ Item = "Sword" })).toEqual({ Ok = true, Value = { Coins = 50 } })
		expect(mocked.Buy.Extra).toBe("kept")
		expect(#invoked).toBe(0)
	end)

	it("spreads tuple arguments and passes the player first on a server CallClient face", function()
		local net, client, server = shop()
		local tupleArgs, serverArgs
		local mockedClient = Mock.Mock(net, client, {
			Sell = function(...)
				tupleArgs = table.pack(...)
				return true
			end,
		})
		mockedClient.Sell.Invoke(1, "two", 3)
		expect(tupleArgs.n).toBe(3)
		expect(tupleArgs[2]).toBe("two")
		local mockedServer = Mock.Mock(net, server, {
			Confirm = function(...)
				serverArgs = table.pack(...)
				return "ok"
			end,
		})
		expect(mockedServer.Confirm.Invoke("player", { Q = 1 }, { Timeout = 2 })).toBe("ok")
		expect(serverArgs.n).toBe(2)
		expect(serverArgs[1]).toBe("player")
	end)

	it("reaches calls inside namespaces and passes everything else through", function()
		local net, client, _, invoked = shop()
		local mocked = Mock.Mock(net, client, {
			["Ability.Cast"] = function()
				return "mocked"
			end,
		})
		expect(mocked.Ability.Cast.Invoke()).toBe("mocked")
		expect(mocked.Ability).toBe(mocked.Ability)
		expect(mocked.Buy).toBe(client.Buy)
		expect(mocked.Buy.Invoke()).toBe("real")
		expect(invoked).toEqual({ "Buy" })
		expect(function()
			return mocked.Byu
		end).toThrow("Shop has no definition 'Byu'")
	end)

	it("turns an erroring answer into a HandlerError CallFailure", function()
		local net, client = shop()
		local mocked = Mock.Mock(net, client, {
			Buy = function()
				error("sold out", 0)
			end,
		})
		local ok, failure = pcall(mocked.Buy.Invoke, {})
		expect(ok).toBe(false)
		expect(failure.Error).toBe("HandlerError")
		expect(failure.Call).toBe("Shop.Buy")
		expect(failure.Detail).toBe("sold out")
		expect(mocked.Buy.Try({})).toEqual({ Ok = false, Error = "HandlerError" })
	end)

	it("rejects answers that do not name a call this side invokes", function()
		local net, client, server = shop()
		local answer = function() end
		expect(function()
			Mock.Mock(net, client, { Buyy = answer })
		end).toThrow("this face has no call 'Buyy'")
		expect(function()
			Mock.Mock(net, client, { Stock = answer })
		end).toThrow("'Stock' is a ToClient member")
		expect(function()
			Mock.Mock(net, server, { Buy = answer })
		end).toThrow("only calls this side invokes")
		expect(function()
			Mock.Mock(net, client, { Buy = 5 })
		end).toThrow('answers["Buy"] must be a function')
		expect(function()
			Mock.Mock({}, client, {})
		end).toThrow("_Internal")
	end)
end)

describe("Emit", function()
	it("dispatches through Runtime.Emit with no player", function()
		local net, client, _, _, rt = shop()
		local emitted
		net._Internal.Runtime.Emit = function(...)
			emitted = table.pack(...)
		end
		Mock.Emit(net, client.Stock, { [12] = 3 })
		expect(emitted[1]).toBe(rt)
		expect(emitted[2].FullName).toBe("Shop.Stock")
		expect(emitted[3]).toBeNil()
		expect(emitted[4]).toEqual({ [12] = 3 })
	end)

	it("validates the value against the schema in Studio", function()
		local net, client = shop(true)
		expect(function()
			Mock.Emit(net, client.Stock, 5)
		end).toThrow("Signet: Shop.Stock.Emit: data: expected a table (t.Map), got 5")
	end)

	it("outside Studio dispatches the value unchecked, as the hover doc says", function()
		local net, client = shop(false)
		local emitted
		net._Internal.Runtime.Emit = function(...)
			emitted = table.pack(...)
		end
		Mock.Emit(net, client.Stock, 5)
		expect(emitted[4]).toBe(5)
	end)

	it("rejects values that are not receiving event faces", function()
		local net, client = shop()
		expect(function()
			Mock.Emit(net, {}, 1)
		end).toThrow("expected an event face")
		expect(function()
			Mock.Emit(net, client.Buy, 1)
		end).toThrow("has no listeners on the Client")
	end)
end)
