--!nonstrict
-- Studio reports a missing or invalid Player argument. A send to a player
-- who left stays quiet.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Harness = require(script.Parent.Harness)

local it, expect = JestGlobals.it, JestGlobals.expect
local t = Net.T

local Bundle = Net.Define("FireToNonPlayer", {
	Score = Net.ToClient(t.U32),
	Pos = Net.ToClient(t.Vector3(), { Delivery = "Latest" }),
	Word = Net.ToClient(t.String(200)),
	Ask = Net.CallClient(t.String(40), t.Bool, { Timeout = 2 }),
})

it("Fire with a forgotten or wrong player says so once in Studio; to a player who left it stays quiet", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 2 })
	local alice, bob = sim.Players[1], sim.Players[2]
	local lines = {}
	local connection = Net.OnLog(function(record)
		if record.Code == "SEND_INVALID" then
			table.insert(lines, record.Message)
		end
	end)
	sim.RemovePlayer(bob)
	sim.Step(1)
	-- A departed player gets no record and triggers no warning.
	sim.Server.Score.Fire(bob, 5)
	sim.Server.Score.Fire(alice, 5)
	expect(lines).toEqual({})
	-- Omitting the player puts the damage in the target position.
	local fire: any = sim.Server.Score.Fire
	fire(5)
	expect(#lines).toBe(1)
	expect(lines[1]).toContain("FireToNonPlayer.Score.Fire: the first argument is not a Player (got number 5)")
	expect(lines[1]).toContain("nothing was sent")
	fire("Player1", 5)
	fire(nil, 5)
	expect(#lines).toBe(1) -- once per event
	local pos: any = sim.Server.Pos.Fire
	pos(workspace, Vector3.zero)
	expect(#lines).toBe(2)
	expect(lines[2]).toContain("FireToNonPlayer.Pos.Fire: the first argument is not a Player (got Instance")
	local word: any = sim.Server.Word.Fire
	-- The same mistake can put a long string in the target position.
	word(string.rep("long ", 30))
	expect(lines[3]).toContain(`(got string {string.rep("long ", 8)}), so nothing was sent`)
	connection:Disconnect()
	sim.Destroy()
end)

it("a sim's player where the value belongs is named, in a number's place and in a struct's", function()
	local Extra = Net.Define("FireToNonPlayerExtra", {
		Line = Net.ToClient({ from = t.Player, text = t.String(20) }),
		Round = Net.Value(t.U8),
	})
	local sim = SignetTest.Loopback(Bundle, { Players = 1, Defines = { Extra } })
	local alice = sim.Players[1]
	local function raised(fn: any, ...: any): string
		local ok, err = pcall(fn, ...)
		expect(ok).toBe(false)
		return err
	end
	-- FireAll takes no player argument, so the player becomes the payload.
	local player = `got Player "{alice.Name}"`
	expect(raised(sim.Server.Score.FireAll, alice, 5)).toContain(
		`FireToNonPlayer.Score.FireAll: data: expected integer 0..4294967295 (t.U32), {player}`
	)
	expect(raised(sim.Server.Score.Fire, alice, alice)).toContain(`Score.Fire: data: expected integer`)
	expect(raised(sim.Server.Word.FireAll, alice, "hi")).toContain(`data: expected string (t.String), {player}`)
	local extra = sim.ServerOf(Extra)
	expect(raised(extra.Line.FireAll, alice, { from = alice, text = "hi" })).toContain(
		`FireToNonPlayerExtra.Line.FireAll: data: expected table (struct), {player}`
	)
	expect(raised(extra.Round.Set, alice, 3)).toContain(`Round.Set: data: expected integer 0..255 (t.U8), {player}`)
	-- A Player is valid inside a payload field that expects one.
	extra.Line.FireAll({ from = alice, text = "hi" })
	sim.Destroy()
end)

it("FireExcept and FireList say once in Studio what they were given in place of a player", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 3 })
	local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
	local lines, got = {}, {}
	local connection = Net.OnLog(function(record)
		if record.Code == "SEND_INVALID" then
			table.insert(lines, record.Message)
		end
	end)
	for i, player in sim.Players do
		sim.As(player).Score.On(function(value)
			table.insert(got, { value, i })
		end)
	end
	local except: any, list: any = sim.Server.Score.FireExcept, sim.Server.Score.FireList
	sim.RemovePlayer(carol)
	sim.Step(1)
	-- Players, departed players, an intentional nil and an empty list need no warning.
	except(alice, 1)
	except({ bob, carol }, 2)
	except(nil, 3)
	except({}, 4)
	list({ alice, carol, alice }, 5)
	list({}, 6)
	sim.Step(1)
	table.sort(got, function(a, b)
		return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
	end)
	expect(got).toEqual({ { 1, 2 }, { 2, 1 }, { 3, 1 }, { 3, 2 }, { 4, 1 }, { 4, 2 }, { 5, 1 } })
	expect(lines).toEqual({})
	-- Neither a player id nor a set of players excludes anyone.
	except(1001, 7)
	except({ [bob] = true }, 8)
	list({ [bob] = true }, 9)
	list({ alice, "bob" }, 10)
	sim.Step(1)
	expect(lines).toEqual({
		"Signet: FireToNonPlayer.Score.FireExcept: it was given something that is not a Player (got number 1001) and leaves nobody out for it. It takes the player, or a list of players, who must not get the value.",
		"Signet: FireToNonPlayer.Score.FireList: its list holds something that is not a Player (got boolean true), which was skipped. It takes a list of players.",
	})
	-- Both players get 7 and 8, neither gets 9 and only Alice gets 10.
	expect(#got).toBe(12)
	connection:Disconnect()
	sim.Destroy()
end)

it("stays quiet outside Studio", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	-- Runtime.New copies this flag from Host.IsStudio on a live server.
	Harness.Server(sim).Studio = false
	local lines = {}
	local connection = Net.OnLog(function(record)
		table.insert(lines, record.Message)
	end)
	local score: any = sim.Server.Score
	score.Fire(5)
	score.FireExcept(1001, 7)
	score.FireList({ [sim.Players[1]] = true }, 9)
	sim.Step(1)
	expect(lines).toEqual({})
	connection:Disconnect()
	sim.Destroy()
end)

it("a server call whose player is not a Player raises like one whose player is nil", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local out
	sim.Spawn(function()
		-- Omitting the player puts the question in the target position.
		local ok, err = pcall(sim.Server.Ask.Try, "Reset your house?")
		out = if ok then "no error: " .. tostring(err.Error) else tostring(err)
	end)
	sim.Run(3)
	expect(out).toContain("expected a player as the first argument")
	sim.Destroy()
end)

it("names a table by its type alone: its __tostring is the game's", function()
	local sim = SignetTest.Loopback(Bundle, { Players = 1 })
	local lines = {}
	local connection = Net.OnLog(function(record)
		table.insert(lines, record.Message)
	end)
	local fire: any = sim.Server.Score.Fire
	fire(setmetatable({}, {
		__tostring = function()
			error("not printable")
		end,
	}))
	connection:Disconnect()
	expect(#lines).toBe(1)
	expect(lines[1]).toContain("(got table)")
	sim.Destroy()
end)
