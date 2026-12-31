--!nonstrict
-- A player belongs to one simulation. These cases pass that player to the game's Net
-- and to another simulation, and use game faces from the other realm.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local Lobby = Net.Define("SimPlayerLobby", {
	Score = Net.ToClient(t.U8),
	Ask = Net.CallClient(t.U8, t.Bool),
	Lives = Net.Value(t.U8),
	Bag = Net.Value({ coins = t.U16 }),
	Ready = Net.ToServer(t.Bool),
})

local GAME =
	"Player1 of a SignetTest sim, which has a Net of its own. In the test, give your code sim.ServerNet and sim.Server."
local OTHER = "Player1 of another SignetTest sim. Take the player from this sim's sim.Players."

-- Strip the source location so the check compares only the error text.
local function raised(fn: any, ...: any): string
	local ok, err = pcall(fn, ...)
	expect(ok).toBe(false)
	return string.match(tostring(err), "^[^\n]-:%d+: (.*)$") or tostring(err)
end

-- Collect the error or warning from each way of passing a player
-- to Net or a server face.
local function answers(net: any, server: any, player: any): { [string]: string }
	local out, lines = {}, {}
	local connection = Net.OnLog(function(record)
		if record.Code == "SEND_INVALID" then
			table.insert(lines, record.Message)
		end
	end)
	local red = net.Group("Red")
	out.Add = raised(red.Add, red, player)
	out.Grant = raised(net.Server.Grant, player, "SimPlayerLobby")
	out.Ping = raised(net.Ping, player)
	out.Near = raised(net.Near, Vector3.zero, 5, player)
	out.Why = raised(net.Debug.Why, "SimPlayerLobby.Score", player)
	out.SetFor = raised(server.Lives.SetFor, player, 1)
	out.PatchFor = raised(server.Bag.PatchFor, player, { coins = 1 })
	out.Ask = raised(server.Ask.Try, player, 1)
	server.Score.Fire(player, 5)
	server.Score.FireList({ player }, 5)
	server.Score.FireExcept(player, 5)
	out.Fire, out.FireList, out.FireExcept = lines[1], lines[2], lines[3]
	connection:Disconnect()
	out.Emit = raised(SignetTest.Emit, server.Ready, player, true)
	return out
end

local function expected(got: string): { [string]: string }
	return {
		Add = `Signet: Red:Add expects a Player, got {got}`,
		Grant = `Signet: Net.Server.Grant expects a Player, got {got}`,
		Ping = `Signet: Net.Ping expects a Player (or nothing), got {got}`,
		Near = `Signet: Net.Near expects a Player to exclude (or nil), got {got}`,
		Why = `Signet: Net.Debug.Why expects a Player, got {got}`,
		SetFor = `Signet: SimPlayerLobby.Lives.SetFor: expected a Player, got {got}`,
		PatchFor = `Signet: SimPlayerLobby.Bag.PatchFor: expected a Player, got {got}`,
		Ask = `Signet: SimPlayerLobby.Ask.Invoke: expected a player as the first argument, got {got}`,
		Emit = `SignetTest.Emit: SimPlayerLobby.Ready expects a Player, got {got}`,
		Fire = `Signet: SimPlayerLobby.Score.Fire: cannot reach {got}`,
		FireList = `Signet: SimPlayerLobby.Score.FireList: cannot reach {got}`,
		FireExcept = `Signet: SimPlayerLobby.Score.FireExcept: cannot exclude {got}`,
	}
end

describe("a sim's player", function()
	afterEach(function()
		Net.Stop()
	end)

	it("given to the game's own Net says that the sim has its own", function()
		local sim = SignetTest.Loopback(Lobby)
		local player = sim.Players[1]
		local rt = (Net :: any)._Internal.FaceInfo(Lobby.Server.Score)
		expect(rt.Default).toBe(true)
		-- Only a Studio send warns here.
		rt.Studio = true
		expect(answers(Net, Lobby.Server, player)).toEqual(expected(GAME))
		sim.RemovePlayer(player)
		expect(raised(Net.Server.IsReady, player)).toBe(`Signet: Net.Server.IsReady expects a Player, got {GAME}`)
		sim.Destroy()
	end)

	it("given to another sim says whose players to take", function()
		local sim, other = SignetTest.Loopback(Lobby), SignetTest.Loopback(Lobby)
		expect(answers(sim.ServerNet, sim.Server, other.Players[1])).toEqual(expected(OTHER))
		sim.Destroy()
		other.Destroy()
	end)

	it("given to FireList in place of a list is what the warning names", function()
		local sim, other = SignetTest.Loopback(Lobby), SignetTest.Loopback(Lobby)
		local lines = {}
		local connection = Net.OnLog(function(record)
			table.insert(lines, record.Message)
		end)
		sim.Server.Score.FireList(other.Players[1], 5)
		connection:Disconnect()
		expect(lines).toEqual({ `Signet: SimPlayerLobby.Score.FireList: cannot reach {OTHER}` })
		sim.Destroy()
		other.Destroy()
	end)

	it("is not what a table with a name is taken for", function()
		local fake = setmetatable({ Name = "Player1" }, {
			__tostring = function()
				return "Player1"
			end,
		})
		expect(raised(Net.Server.IsReady, fake)).toBe("Signet: Net.Server.IsReady expects a Player, got table Player1")
	end)
end)

describe("the game's own face of the other realm", function()
	local NOT_HERE = "Signet: 'SimPlayerLobby.Client' is client-only, but this code runs on the server. "

	it("names the sim's client while a sim lives, and only then", function()
		local function ready()
			Lobby.Client.Ready.Fire(true)
		end
		expect(raised(ready)).toBe(NOT_HERE .. "Use require(...).Server here.")
		local sim = SignetTest.Loopback(Lobby)
		expect(raised(ready)).toBe(
			NOT_HERE .. "Use require(...).Server here, or the client of your test's sim: sim.As(player)."
		)
		sim.Destroy()
		sim.Destroy()
		expect(raised(ready)).toBe(NOT_HERE .. "Use require(...).Server here.")
	end)

	it("is not said for a sim that could not be built", function()
		local Env = (Net :: any)._Internal.Env
		local before = Env.Sims
		expect(function()
			SignetTest.Loopback(Lobby, { Config = { Server = { Nothing = 1 } } })
		end).toThrow("Nothing")
		expect(Env.Sims).toBe(before)
	end)

	it("names the sim's server to code that runs on the client", function()
		local Env = (Net :: any)._Internal.Env
		local sim = SignetTest.Loopback(Lobby)
		Env.Override({ Realm = "Client", Running = true })
		local message = raised(function()
			return Lobby.Server
		end)
		Env.Override({})
		expect(message).toBe(
			"Signet: 'SimPlayerLobby.Server' is server-only, but this code runs on the client. "
				.. "Use require(...).Client here, or the server of your test's sim: sim.Server."
		)
		sim.Destroy()
	end)
end)
