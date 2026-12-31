--!nonstrict
-- Optimisation can inline small helpers. Reported errors must still point to the
-- caller's line.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach
local t = Net.T

local Probe = Net.Define("ErrorLines", {
	Hit = Net.ToServer(t.U8),
	Ping = Net.ToClient(t.U8),
	Buy = Net.Call(t.U8, t.U8),
	Round = Net.Value(t.U8),
})

local ctx: any = nil

beforeEach(function()
	local sim = SignetTest.Loopback(Probe, { Players = 1 })
	local alice = sim.Players[1]
	local dead = SignetTest.Loopback(Probe, { Players = 0 })
	dead.Destroy()
	ctx = {
		Sim = sim,
		Alice = alice,
		Server = sim.Server,
		Client = sim.As(alice),
		ServerNet = sim.ServerNet,
		ClientNet = sim.ClientNet(alice),
		Group = sim.ServerNet.Group("ErrorLinesTeam"),
		Dead = dead,
	}
end)

afterEach(function()
	ctx.Sim.Destroy()
	ctx = nil
end)

-- Each case gives a name, expected text and a function that records the call site in
-- c.Line just before making the call.
local CASES = {
	{
		"Api: a server-only function on the client",
		"is server-only",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ClientNet.Server.OnViolation(function() end)
		end,
	},
	{
		"Api: a client-only function on the server",
		"is client-only",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ServerNet.Client.OnReady(function() end)
		end,
	},
	{
		"Api: a callback that is not a function",
		"expects a function",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ServerNet.Server.OnViolation(5)
		end,
	},
	{
		"Api: a player argument that is not a Player",
		"expects a Player",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ServerNet.Server.IsReady(5)
		end,
	},
	{
		"Api: a timeout that is not a positive number",
		"timeout must be",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ServerNet.Server.WaitReady(c.Alice, -1)
		end,
	},
	{
		"Api: a define name that is not a string",
		"must be a define name",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ServerNet.Server.Grant(c.Alice, 5)
		end,
	},
	{
		"Faces: On without a function",
		"expected a function",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Client.Ping.On(5)
		end,
	},
	{
		"Faces: Guard without a function",
		"expected a function",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Server.Hit.Guard(5)
		end,
	},
	{
		"Faces: Handle without a function",
		"expected a function",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Server.Buy.Handle(5)
		end,
	},
	{
		"Faces: an unknown Try option",
		"unknown option",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Client.Buy.Try(1, { Bogus = true })
		end,
	},
	{
		"Faces: SetFor without a Player",
		"expected a Player",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Server.Round.SetFor(5, 1)
		end,
	},
	{
		"Groups: a method called with '.'",
		"call it with ':'",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Group.Add(c.Alice)
		end,
	},
	{
		"Groups: a member that is not a Player",
		"expects a Player",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Group:Add(5)
		end,
	},
	{
		"Net.Define: an unknown bundle field",
		"has no field",
		function(c)
			c.Line = debug.info(1, "l") + 1
			local _ = (Probe :: any).Bogus
		end,
	},
	{
		"Api: Net.Debug.Trace without a pattern",
		"expects a pattern",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.ServerNet.Debug.Trace(nil)
		end,
	},
	{
		"Rpc: a cancel token's Cancel called with a dot",
		"token:Cancel()",
		function(c)
			c.Line = debug.info(1, "l") + 1
			Net.CancelToken().Cancel()
		end,
	},
	{
		"Signal: a connection's Disconnect called with a dot",
		"connection:Disconnect()",
		function(c)
			local connection = c.Client.Ping.On(function() end)
			c.Line = debug.info(1, "l") + 1
			connection.Disconnect()
		end,
	},
	{
		"t: a constructor argument checked by a nested helper",
		"expects a number",
		function(c)
			c.Line = debug.info(1, "l") + 1
			t.Int("a" :: any, 5)
		end,
	},
	{
		"t: an unknown option",
		"unknown option",
		function(c)
			c.Line = debug.info(1, "l") + 1
			t.String(10, { Bogus = true } :: any)
		end,
	},
	{
		"SignetTest: an unknown Loopback option",
		"unknown",
		function(c)
			c.Line = debug.info(1, "l") + 1
			SignetTest.Loopback(Probe, { Bogus = true } :: any)
		end,
	},
	{
		"SignetTest: a Loss in percent",
		"Conditions.Loss must be a probability in 0..1, got 5",
		function(c)
			c.Line = debug.info(1, "l") + 1
			SignetTest.Loopback(Probe, { Conditions = { Loss = 5 } })
		end,
	},
	{
		"SignetTest: a Step that would never end",
		"frames must be an integer >= 0, got inf",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Sim.Step(math.huge)
		end,
	},

	{
		"SignetTest: a destroyed sim",
		"was destroyed",
		function(c)
			c.Line = debug.info(1, "l") + 1
			c.Dead.Step(1)
		end,
	},
	{
		"SignetTest: a FakePlayer helper without a FakePlayer",
		"expected a FakePlayer",
		function(c)
			c.Line = debug.info(1, "l") + 1
			FakePlayer.SetPosition(5 :: any, nil)
		end,
	},
}

describe("developer errors under optimization level 2", function()
	for _, case in CASES do
		local name, text, run = case[1], case[2], case[3]
		it(`{name} lands on the caller's line`, function()
			local ok, err = pcall(run, ctx)
			expect(ok).toBe(false)
			local message = tostring(err)
			expect(message).toContain(text)
			-- Lune puts the line number after ErrorLines.spec. Studio's loadstring also
			-- closes the quoted name and bracket first.
			expect(tonumber(string.match(message, 'ErrorLines%.spec"?%]?:(%d+):'))).toBe(ctx.Line)
		end)
	end
end)
