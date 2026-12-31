--!nonstrict
-- An unknown name on Net must raise an error that suggests what to use instead.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net: any = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local ALL = "Call, CallArgs, CallClient, CancelToken, Client, Configure, Debug, Decode, Define, Duplex, Encode, Err, "
	.. "Flush, Group, IsCallFailure, Iter, Near, Now, Ok, OnLog, Ping, Server, Stats, Stop, T, ToClient, ToClientArgs, "
	.. "ToServer, ToServerArgs, Use, Value, Version"
local EVENT = "Make an event with Net.ToServer, Net.ToClient or Net.Duplex."
local CALL = "Make a call with Net.Call, or with Net.CallClient when the server asks a client."
local FACE = "Send, listen and answer on the member itself, as in require(...).Server.Hit.On."

local HINTS: { [string]: string } = {
	Event = EVENT,
	RemoteEvent = EVENT,
	Signal = EVENT,
	Function = CALL,
	RemoteFunction = CALL,
	State = "Make a value that clients follow with Net.Value.",
	Namespace = "Net.Define names a table of events, calls and values that both realms require.",
	On = FACE,
	FireServer = FACE,
	Grant = "Use Net.Server.Grant.",
	OnRejected = "Use Net.Client.OnRejected.",
	grant = "Use Net.Server.Grant.",
	Why = "Use Net.Debug.Why.",
	Trace = "Use Net.Debug.Trace.",
	Audit = "Use Net.Debug.Audit.",
	Start = "Signet starts on its own when the game runs; you do not call Net.Start.",
	Id = `Net has {ALL}.`,
	WaitReady = "Use Net.Client.WaitReady or Net.Server.WaitReady.",
	t = "Did you mean Net.T?",
	define = "Did you mean Net.Define?",
	ToSever = "Did you mean Net.ToServer?",
	Wibble = `Net has {ALL}.`,
}

describe("a name Net does not have", function()
	it("raises on the line that reads it, and says what to use", function()
		for name, hint in HINTS do
			local function read()
				return Net[name]
			end
			local ok, err = pcall(read)
			expect(ok).toBe(false)
			local line, message = string.match(tostring(err), "MissingName%.spec.-:(%d+): (.*)$")
			expect(message).toBe(`Signet: there is no Net.{name}. {hint}`)
			expect(tonumber(line)).toBe(debug.info(read, "l") + 1)
		end
	end)

	it("raises on a sim's Net too", function()
		local Bundle = Net.Define("MissingName", { Hit = Net.ToServer(t.U8) })
		local sim: any = SignetTest.Loopback(Bundle)
		for _, net in { sim.ServerNet, sim.ClientNet(sim.Players[1]) } do
			expect(function()
				return net.Event
			end).toThrow(`Signet: there is no Net.Event. {EVENT}`)
			expect(net._Internal).toBeNil()
		end
		sim.Destroy()
	end)
end)

it("rawget asks without raising, and an underscore or a key that is no name is nil", function()
	expect(rawget(Net, "Event")).toBeNil()
	expect(rawget(Net, "Define")).toBe(Net.Define)
	expect(Net._Nothing).toBeNil()
	expect(Net[1]).toBeNil()
	expect(Net["$$typeof"]).toBeNil()
	expect(Net["1foo"]).toBeNil()
end)

it("lists its members as before", function()
	local names = {}
	for name in pairs(Net) do
		if string.sub(name, 1, 1) ~= "_" then
			table.insert(names, name)
		end
	end
	table.sort(names)
	expect(table.concat(names, ", ")).toBe(ALL)
end)
