--!nonstrict
-- A non-nil request on a t.None call is usually a misplaced options table. Raising an
-- error keeps the caller from silently losing the timeout.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("NoneRequest", {
	Catalog = Net.Call(t.None, t.U8, { Timeout = 30 }),
	Ping = Net.CallClient(t.None, t.U8, { Timeout = 30 }),
})

it("Catalog.Try({ Timeout = 1 }) raises instead of waiting the definition's 30 s", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local alice = sim.Players[1]
	sim.Server.Catalog.Handle(function()
		sim.Wait(5)
		return 1
	end)
	sim.As(alice).Ping.Handle(function()
		return 2
	end)
	local out = {}
	sim.Spawn(function()
		local started = sim.ClientNet(alice).Now()
		local ok, err = pcall(sim.As(alice).Catalog.Try, { Timeout = 1 })
		out.try = if ok then `no error: Ok={err.Ok} after {sim.ClientNet(alice).Now() - started} s` else tostring(err)
		ok, err = pcall(sim.As(alice).Catalog.Invoke, { Timeout = 1 })
		out.invoke = if ok then "no error" else tostring(err)
		ok, err = pcall(sim.Server.Ping.Try, alice, { Timeout = 1 })
		out.server = if ok then "no error" else tostring(err)
		out.right = sim.As(alice).Catalog.Try(nil, { Timeout = 1 })
		out.plain = sim.Server.Ping.Try(alice)
	end)
	sim.Run(20)
	expect(out.try).toContain("NoneRequest.Catalog.Try: this call takes no request (t.None)")
	expect(out.try).toContain("Try(nil, options)")
	expect(out.invoke).toContain("NoneRequest.Catalog.Invoke: this call takes no request (t.None)")
	expect(out.server).toContain("Try(player, nil, options)")
	expect(out.right).toEqual({ Ok = false, Error = "Timeout" })
	expect(out.plain).toEqual({ Ok = true, Value = 2 })
	sim.Destroy()
end)
