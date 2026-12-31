--!nonstrict
-- A fake runtime records calls through each face.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Runtime = {}
local Rpc = {}
JestGlobals.jest.mock(Signet.Runtime, function()
	return Runtime
end)
JestGlobals.jest.mock(Signet.Rpc.Rpc, function()
	return Rpc
end)
local Define = require(Signet.Schema.Define)
local Faces = require(Signet.Schema.Faces)
local Node = require(Signet.Schema.Node)
local Stats = require(Signet.Features.Stats)
local Values = require(Signet.Features.Values)
local Groups = require(Signet.Features.Groups)
local Writer = require(Signet.Codec.Writer)
local Signal = require(Signet.Core.Signal)
local Const = require(Signet.Core.Const)
local Log = require(Signet.Features.Log)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local U8 = Node.Leaf("U8")
local NONE = Node.Leaf("None")
local CHUNK = "ReplicatedStorage.Shared.Net.Face"

local function messageOf(fn)
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

local function keys(face)
	local out = {}
	for key in face do
		table.insert(out, key)
	end
	table.sort(out)
	return out
end

local record, server, client, calls, portError, defineState

-- Installs a stand-in Runtime port that records every call and returns `portError`.
local function installPort()
	calls = {}
	portError = nil
	defineState = {}
	local states = {}
	Fakes.Patch(Runtime, "Member", function(rt, member)
		local ms = states[member]
		if ms == nil then
			local ds = defineState[rt]
			if ds == nil then
				ds = { Record = member.Define, Mismatch = false, Runtime = rt }
				defineState[rt] = ds
			end
			ms = {
				Record = member,
				Define = ds,
				Runtime = rt,
				FullName = member.FullName,
				Listeners = {},
				Guards = {},
				Waiters = {},
				Warned = {},
			}
			ms.Stats = Stats.Member(rt, ms)
			if member.Kind == "Value" then
				Values.Register(rt, ms)
			end
			states[member] = ms
			rt.Members[member] = ms
		end
		return ms
	end)
	for _, name in { "Fire", "FireAll", "FireList", "FireExcept", "FireFilter", "FireGroup", "Handle" } do
		Fakes.Patch(Runtime, name, function(_, ms, ...)
			table.insert(calls, { name, ms.FullName, table.pack(...) })
			return portError
		end)
	end
	Fakes.Patch(Runtime, "Connect", function(_, ms, callback, once)
		table.insert(calls, { "Connect", ms.FullName, once, callback })
		return Signal.Connection.New(), portError
	end)
	Fakes.Patch(Runtime, "Guard", function(_, ms, guard)
		table.insert(calls, { "Guard", ms.FullName, guard })
		return Signal.Connection.New(), portError
	end)
	Fakes.Patch(Runtime, "Wait", function(_, ms)
		table.insert(calls, { "Wait", ms.FullName })
		return portError, "first", "second"
	end)
end

local function invokeReturns(status, a, b)
	Fakes.Patch(Runtime, "Invoke", function(_, ms, player, options, ...)
		table.insert(calls, { "Invoke", ms.FullName, player, options, table.pack(...) })
		return status, a, b
	end)
end

beforeEach(function()
	Define.Reset()
	Log.Reset()
	TestHost.SetEcho(false)
	Fakes.InstallCodec()
	Fakes.Patch(Writer, "NewStream", function(cap)
		return Fakes.Stream(cap)
	end)
	installPort()
	record = Define.Record(Define.Define("Face", {
		Hit = Define.Spec("ToServer", U8),
		Score = Define.Spec("ToClient", U8),
		Chat = Define.Spec("Duplex", U8),
		Buy = Define.Spec("Call", U8, U8),
		Ask = Define.Spec("CallClient", U8, NONE),
		Lives = Define.Spec("Value", U8, nil, { Default = 3 }),
		Sell = Define.Curried("Call", function(_item: number, _qty: number) end)(U8, U8, U8),
		Ability = { Cast = Define.Spec("ToServer", U8) },
	}, nil, CHUNK))
	server = Fakes.Runtime({ Realm = "Server", Players = { Fakes.Player(1) } })
	client = Fakes.Runtime({ Realm = "Client" })
end)

afterEach(function()
	Fakes.RestoreAll()
	Define.Reset()
	Log.Reset()
	TestHost.SetEcho(true)
end)

describe("Faces.Build", function()
	it("gives each kind and side exactly its verbs", function()
		local s = Faces.Build(server, record, "Server")
		local c = Faces.Build(client, record, "Client")
		expect(keys(s.Hit)).toEqual({ "Guard", "On", "Once", "Wait" })
		expect(keys(c.Hit)).toEqual({ "Fire" })
		expect(keys(s.Score)).toEqual({ "Fire", "FireAll", "FireExcept", "FireFilter", "FireGroup", "FireList" })
		expect(keys(c.Score)).toEqual({ "On", "Once", "Wait" })
		expect(#keys(s.Chat)).toBe(10)
		expect(keys(c.Chat)).toEqual({ "Fire", "On", "Once", "Wait" })
		expect(keys(s.Buy)).toEqual({ "Guard", "Handle" })
		expect(keys(c.Buy)).toEqual({ "Invoke", "Try" })
		expect(keys(s.Ask)).toEqual({ "Invoke", "Try" })
		expect(keys(c.Ask)).toEqual({ "Handle" })
		expect(keys(s.Lives)).toEqual({ "ClearFor", "ClearForGroup", "Get", "GetFor", "Set", "SetFor", "SetForGroup" })
		expect(keys(c.Lives)).toEqual({ "Get", "Observe" })
		expect(keys(s.Ability.Cast)).toEqual({ "Guard", "On", "Once", "Wait" })
	end)

	it("caches trees, namespaces and member faces per runtime", function()
		local s = Faces.Build(server, record, "Server")
		expect(Faces.Build(server, record, "Server")).toBe(s)
		expect(s.Ability).toBe(s.Ability)
		expect(s.Hit).toBe(s.Hit)
		expect(table.isfrozen(s.Hit)).toBe(true)
		local other = Faces.Build(Fakes.Runtime(), record, "Server")
		expect(other).never.toBe(s)
	end)

	it("refuses the other realm's side unless the runtime is in edit mode", function()
		expect(messageOf(function()
			Faces.Build(server, record, "Client")
		end)).toContain("'Face.Client' cannot be built on a Server runtime")
		local edit = Fakes.Runtime({ EditMode = true })
		expect(Faces.Build(edit, record, "Client").Hit).never.toBeNil()
	end)

	it("serves misses, writes and tostring of every member face from one metatable", function()
		local s = Faces.Build(server, record, "Server")
		local c = Faces.Build(client, record, "Client")
		expect(getmetatable(s.Hit)).toBe(getmetatable(c.Chat))
		expect(getmetatable(s.Hit)).toBe(getmetatable(s.Ability.Cast))
		-- Every runtime in the VM shares the metatable. A write would change every
		-- face, so the metatable must be frozen.
		expect(table.isfrozen(getmetatable(s.Hit))).toBe(true)
		expect(function()
			(getmetatable(c.Chat) :: any).__tostring = function()
				return "x"
			end
		end).toThrow()
		expect(tostring(s.Hit)).toBe("Signet.Face(Face.Hit, Server)")
		expect(tostring(c.Chat)).toBe("Signet.Face(Face.Chat, Client)")
		expect(messageOf(function()
			return s.Ability.Cast.Fire
		end)).toContain("Signet: Face.Ability.Cast is client->server; the server can On/Once/Wait/Guard it.")
		expect(messageOf(function()
			s.Lives.Nope = 1
		end)).toContain("Signet: Face.Lives is read-only")
		local _, ms, side = Faces.Info(c.Chat)
		expect(ms.FullName).toBe("Face.Chat")
		expect(side).toBe("Client")
	end)

	it("exposes (runtime, member, side) through Info only for member faces", function()
		local s = Faces.Build(server, record, "Server")
		local rt, ms, side = Faces.Info(s.Hit)
		expect(rt).toBe(server)
		expect(ms.FullName).toBe("Face.Hit")
		expect(side).toBe("Server")
		expect(Faces.Info(s)).toBeNil()
		expect(Faces.Info({})).toBeNil()
	end)
end)

describe("runtime backstops", function()
	it("names the right verbs when a face is used from the wrong side", function()
		local c = Faces.Build(client, record, "Client")
		local s = Faces.Build(server, record, "Server")
		expect(messageOf(function()
			return c.Score.Fire
		end)).toContain(
			"Signet: Face.Score is server->client; clients can On/Once/Wait it. Declare it with Net.ToServer or Net.Duplex to send."
		)
		expect(messageOf(function()
			return s.Hit.Fire
		end)).toContain(
			"Signet: Face.Hit is client->server; the server can On/Once/Wait/Guard it. Declare it with Net.ToClient or Net.Duplex to send."
		)
		expect(messageOf(function()
			return c.Chat.FireAll
		end)).toContain("Face.Chat is two-way; clients can Fire/On/Once/Wait it (FireAll, FireAllEach, FireList")
		expect(messageOf(function()
			return c.Buy.Handle
		end)).toContain("Face.Buy is a client->server call; clients can Invoke/Try it.")
		expect(messageOf(function()
			return c.Lives.Set
		end)).toContain("Face.Lives is a replicated value; clients can Get/Observe it (only the server sets it).")
	end)

	it("suggests the nearest verb or definition", function()
		local c = Faces.Build(client, record, "Client")
		expect(messageOf(function()
			return c.Hit.Fier
		end)).toContain("Signet: Face.Hit has no member 'Fier' (did you mean 'Fire'? the client face has Fire)")
		expect(messageOf(function()
			return c.Hti
		end)).toContain("Signet: Face has no definition 'Hti' (did you mean 'Hit'?)")
		expect(messageOf(function()
			return c.Ability.Cats
		end)).toContain("Signet: Face.Ability has no definition 'Cats' (did you mean 'Cast'?)")
		expect(messageOf(function()
			c.Hit = 1
		end)).toContain("readonly")
		expect(messageOf(function()
			Faces.Build(server, record, "Server").Ability.Cast = 1
		end)).toContain("Signet: Face.Ability is read-only")
	end)

	it("catches colon calls in every build", function()
		local c = Faces.Build(client, record, "Client")
		local s = Faces.Build(server, record, "Server")
		expect(messageOf(function()
			c.Hit:Fire(4)
		end)).toContain("Signet: Face.Hit.Fire: data is the event object itself; call it with '.' not ':'")
		expect(messageOf(function()
			s.Score:Fire(Fakes.Player(1), 4)
		end)).toContain("Signet: Face.Score.Fire: called with ':'; call it with '.' not ':'")
		expect(messageOf(function()
			s.Hit:On(function() end)
		end)).toContain("Signet: Face.Hit.On: called with ':'")
		expect(messageOf(function()
			s.Lives:Set(4)
		end)).toContain("Signet: Face.Lives.Set: data is the event object itself")
		expect(#calls).toBe(0)
	end)

	it("throws on every verb while the define's schema differs from the server's", function()
		local c = Faces.Build(client, record, "Client")
		local hit = c.Hit
		local _, ms = Faces.Info(hit)
		ms.Define.Mismatch = true
		expect(messageOf(function()
			hit.Fire(1)
		end)).toContain(
			`Signet: Face schema differs from the server's (this client's is {record.HashHex}). Client and server must run the same definitions.`
		)
		expect(messageOf(function()
			c.Lives.Get()
		end)).toContain("Face schema differs from the server's")
	end)

	-- A new face does not list its lazy verbs. Include them explicitly so each verb
	-- runs with the arguments its face accepts.
	local LAZY_VERBS =
		{ Score = { "FireAllEach" }, Chat = { "FireAllEach" }, Lives = { "Patch", "PatchFor", "PatchForGroup" } }
	local function eachVerb(run)
		local alice, group = Fakes.Player(1), Groups.Get(server, "Lobby")
		local function nothing() end
		local arguments = {
			FireAll = { 1 },
			FireAllEach = { { 1, 2 } },
			FireList = { { alice }, 1 },
			FireExcept = { alice, 1 },
			FireFilter = { nothing, 1 },
			FireGroup = { group, 1 },
			On = { nothing },
			Once = { nothing },
			Wait = {},
			Guard = { nothing },
			Handle = { nothing },
			Observe = { nothing },
			Get = {},
			Set = { 1 },
			SetFor = { alice, 1 },
			SetForGroup = { group, 1 },
			ClearFor = { alice },
			ClearForGroup = { group },
			GetFor = { alice },
			Patch = { { 1 } },
			PatchFor = { alice, { 1 } },
			PatchForGroup = { group, { 1 } },
		}
		local count = 0
		for side, rt in { Server = server, Client = client } do
			local faces = Faces.Build(rt, record, side)
			for _, name in { "Hit", "Score", "Chat", "Buy", "Ask", "Lives", "Sell" } do
				local face = faces[name]
				local verbs = keys(face)
				for _, verb in if side == "Server" then LAZY_VERBS[name] or {} else {} do
					table.insert(verbs, verb)
				end
				for _, verb in verbs do
					local args = arguments[verb]
					if args == nil then -- Fire, Invoke, Try
						args = if side == "Server" then { alice, 1 } else { 1 }
					end
					if name == "Ask" and side == "Server" and verb ~= "Handle" then
						args = { alice, 1 }
					end
					count += 1
					run(face, verb, args, `Signet: Face.{name}.{verb}: `)
				end
			end
		end
		expect(count).toBe(53)
	end

	it("every verb called with ':' names itself and does nothing", function()
		invokeReturns(Const.InvokeResult.Ok, 1)
		eachVerb(function(face, verb, args, lead)
			local message = messageOf(function()
				face[verb](face, table.unpack(args))
			end)
			expect(message).toContain(lead)
			expect(message).toContain("call it with '.' not ':'")
		end)
		expect(#calls).toBe(0)
	end)

	it("every verb is refused under another schema and works under the same", function()
		invokeReturns(Const.InvokeResult.Ok, 1)
		eachVerb(function(face, verb, args)
			local _, ms = Faces.Info(face)
			ms.Define.Mismatch = true
			expect(messageOf(function()
				face[verb](table.unpack(args))
			end)).toContain("Face schema differs from the server's")
			expect(#calls).toBe(0)
			ms.Define.Mismatch = false
			if string.sub(verb, 1, 5) ~= "Patch" and verb ~= "FireAllEach" then
				face[verb](table.unpack(args))
			end
			table.clear(calls)
		end)
	end)
end)

describe("verbs", function()
	it("forward payloads to the port and raise its text on the caller's line", function()
		local s = Faces.Build(server, record, "Server")
		local alice = Fakes.Player(1)
		s.Score.Fire(alice, 5)
		s.Score.FireAll(6)
		s.Score.FireList({ alice }, 7)
		expect(calls[1][1]).toBe("Fire")
		expect(calls[1][3][1]).toBe(alice)
		expect(calls[1][3][2]).toBe(5)
		expect(calls[2][3][1]).toBe(6)
		expect(calls[3][3][1][1]).toBe(alice)
		portError = "Signet: Face.Score.FireAll: data: expected integer 0..255 (t.U8), got 300"
		local ok, err = pcall(function()
			s.Score.FireAll(300)
		end)
		expect(ok).toBe(false)
		expect(err).toContain("Faces.spec")
		expect(err).toContain(portError)
	end)

	it("validates FireList, FireFilter and FireGroup arguments", function()
		local s = Faces.Build(server, record, "Server")
		expect(messageOf(function()
			s.Score.FireList(5, 1)
		end)).toContain("FireList: expected a list of players")
		expect(messageOf(function()
			s.Score.FireFilter(5, 1)
		end)).toContain("FireFilter: expected a predicate function")
		expect(messageOf(function()
			s.Score.FireGroup(Groups.Get(Fakes.Runtime(), "Other"), 1)
		end)).toContain("FireGroup: expected a Net.Group of this runtime")
		local lobby = Groups.Get(server, "Lobby")
		s.Score.FireGroup(lobby, 1)
		expect(calls[1][3][1]).toBe(lobby)
	end)

	it("connects listeners and guards, and returns Wait's values", function()
		local s = Faces.Build(server, record, "Server")
		local callback = function() end
		local connection = s.Hit.On(callback)
		expect(connection.Connected).toBe(true)
		s.Hit.Once(callback)
		expect(calls[1][3]).toBe(false)
		expect(calls[2][3]).toBe(true)
		s.Hit.Guard(function()
			return true
		end)
		expect(calls[3][1]).toBe("Guard")
		local a, b = s.Hit.Wait()
		expect(a).toBe("first")
		expect(b).toBe("second")
		expect(messageOf(function()
			s.Hit.On(5)
		end)).toContain("Signet: Face.Hit.On: expected a function, got number 5")
		portError = "Signet: Face.Hit.On: this face belongs to a stopped runtime"
		expect(messageOf(function()
			s.Hit.On(callback)
		end)).toContain("stopped runtime")
	end)

	it("maps Invoke and Try results", function()
		local c = Faces.Build(client, record, "Client")
		invokeReturns(Const.InvokeResult.Ok, 42)
		expect(c.Buy.Invoke(1)).toBe(42)
		local result = c.Buy.Try(1, { Timeout = 2 })
		expect(result.Ok).toBe(true)
		expect(result.Value).toBe(42)
		expect(calls[2][4].Timeout).toBe(2)

		Fakes.RestoreAll()
		Fakes.InstallCodec()
		installPort()
		local failure = { Error = "Timeout", Call = "Face.Buy" }
		Fakes.Patch(Rpc, "Failure", function(callError, name, detail)
			return { Error = callError, Call = name, Detail = detail }
		end)
		invokeReturns(Const.InvokeResult.Failed, "Timeout", "detail")
		local ok, raised = pcall(c.Buy.Invoke, 1)
		expect(ok).toBe(false)
		expect(raised.Error).toBe(failure.Error)
		expect(raised.Call).toBe(failure.Call)
		expect(raised.Detail).toBe("detail")
		local tried = c.Buy.Try(1)
		expect(tried.Ok).toBe(false)
		expect(tried.Error).toBe("Timeout")

		invokeReturns(
			Const.InvokeResult.Programming,
			"Signet: Face.Buy.Invoke yields; call it from a task or script thread"
		)
		expect(messageOf(function()
			c.Buy.Try(1)
		end)).toContain("Face.Buy.Invoke yields")
	end)

	it("passes no InvokeOptions from tuple call faces and the player from CallClient faces", function()
		local c = Faces.Build(client, record, "Client")
		local s = Faces.Build(server, record, "Server")
		invokeReturns(Const.InvokeResult.Ok, true)
		c.Sell.Invoke(1, 2)
		expect(calls[1][4]).toBeNil()
		expect(calls[1][5].n).toBe(2)
		local alice = Fakes.Player(1)
		s.Ask.Invoke(alice, 3, { Key = "k" })
		expect(calls[2][3]).toBe(alice)
		expect(calls[2][4].Key).toBe("k")
	end)

	it("rejects unknown InvokeOptions keys with a suggestion", function()
		local c = Faces.Build(client, record, "Client")
		invokeReturns(Const.InvokeResult.Ok, 1)
		expect(messageOf(function()
			c.Buy.Invoke(1, { key = "k" })
		end)).toContain(
			"Signet: Face.Buy.Invoke: unknown option \"key\" (did you mean 'Key'? valid: Timeout, Cancel, Key)"
		)
		expect(messageOf(function()
			c.Buy.Try(1, { Timeout = -1 })
		end)).toContain("Timeout must be a finite number of seconds > 0")
		for text, options in
			{
				["options must be a table ({ Timeout, Cancel, Key }), got number 5"] = 5,
				['Cancel must be a Net.CancelToken(), got string "x"'] = { Cancel = "x" },
				["Key must be a string, got number 5"] = { Key = 5 },
			} :: any
		do
			expect(messageOf(function()
				c.Buy.Invoke(1, options)
			end)).toContain((string.gsub(text, "string ", "")))
		end
		expect(#calls).toBe(0)
	end)

	it("refuses a request where a call takes none, on both sides, and passes the options behind nil", function()
		record = Define.Record(Define.Define("FaceNone", {
			Ping = Define.Spec("Call", NONE, U8),
			Poke = Define.Spec("CallClient", NONE, U8),
		}, nil, CHUNK))
		defineState = {}
		local s, c = Faces.Build(server, record, "Server"), Faces.Build(client, record, "Client")
		local alice, options = Fakes.Player(1), { Timeout = 2 }
		invokeReturns(Const.InvokeResult.Ok, 1)
		for _, verb in { "Invoke", "Try" } do
			expect(messageOf(function()
				c.Ping[verb](options)
			end)).toContain(`Signet: FaceNone.Ping.{verb}: this call takes no request (t.None)`)
			expect(messageOf(function()
				s.Poke[verb](alice, options)
			end)).toContain(`pass nil in its place, then the options: {verb}(player, nil, options)`)
			expect(#calls).toBe(0)
			c.Ping[verb](nil, options)
			s.Poke[verb](alice, nil, options)
			expect({ calls[1][4], calls[2][4] }).toEqual({ options, options })
			table.clear(calls)
		end
	end)

	it("a destroyed group takes no sends", function()
		local s = Faces.Build(server, record, "Server")
		local lobby = Groups.Get(server, "Lobby")
		lobby:Destroy()
		expect(messageOf(function()
			s.Score.FireGroup(lobby, 1)
		end)).toContain("Signet: group 'Lobby' was destroyed")
		expect(#calls).toBe(0)
	end)

	it("drives values through Features/Values", function()
		local s = Faces.Build(server, record, "Server")
		local alice = Fakes.Player(1)
		expect(s.Lives.Get()).toBe(3)
		s.Lives.Set(4)
		expect(s.Lives.Get()).toBe(4)
		s.Lives.SetFor(alice, 5)
		expect(s.Lives.GetFor(alice)).toBe(5)
		s.Lives.ClearFor(alice)
		expect(s.Lives.GetFor(alice)).toBe(4)
		expect(messageOf(function()
			s.Lives.Set(300)
		end)).toContain("Signet: Face.Lives.Set: data: expected integer 0..255 (t.Int), got 300")
		expect(messageOf(function()
			s.Lives.SetFor("alice", 1)
		end)).toContain('Signet: Face.Lives.SetFor: expected a Player, got "alice"')
		server.State = "Stopped"
		expect(messageOf(function()
			s.Lives.Set(1)
		end)).toContain("Signet: Face.Lives.Set: this face belongs to a stopped runtime")
	end)

	it("observes client values", function()
		local c = Faces.Build(client, record, "Client")
		local seen = {}
		c.Lives.Observe(function(value)
			table.insert(seen, value)
		end)
		local _, ms = Faces.Info(c.Lives)
		Values.Apply(client, ms, 7)
		expect(seen).toEqual({ 3, 7 })
		expect(c.Lives.Get()).toBe(7)
	end)
end)
