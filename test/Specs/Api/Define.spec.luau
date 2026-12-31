--!nonstrict
-- A codec stub isolates define-time schema checks.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Define = require(Signet.Schema.Define)
local Node = require(Signet.Schema.Node)
local Env = require(Signet.Core.Env)
local Log = require(Signet.Features.Log)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local U8 = Node.Leaf("U8")
local NONE = Node.Leaf("None")
local MODEL = Node.Leaf("Instance", { ClassName = "Model" })
local CHUNK = "ReplicatedStorage.Shared.Net.Game"

local codecCalls
local function messageOf(fn)
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

beforeEach(function()
	Define.Reset()
	Log.Reset()
	TestHost.SetEcho(false)
	codecCalls = Fakes.InstallCodec()
end)

afterEach(function()
	Fakes.RestoreAll()
	Define.Reset()
	Log.Reset()
	Env.Override(nil)
	TestHost.SetEcho(true)
end)

describe("constructors", function()
	it("return frozen specs", function()
		local spec = Define.Spec("ToServer", U8, nil, { Delivery = "Reliable" })
		expect(table.isfrozen(spec)).toBe(true)
		expect(spec.Payload).toBe(U8)
		local callSpec = Define.Spec("Call", U8, NONE)
		expect(callSpec.Request).toBe(U8)
		expect(callSpec.Response).toBe(NONE)
	end)

	it("reject options that are not a table", function()
		expect(messageOf(function()
			Define.Spec("ToClient", U8, nil, "Reliable")
		end)).toContain('Signet: Net.ToClient: options must be a table, got "Reliable"')
	end)

	it("check the curried codec count against the signature", function()
		local stage = Define.Curried("ToServer", function(_position: Vector3, _speed: number) end)
		local spec = stage(U8, U8)
		expect(spec.Tuple).toBe(true)

		expect(#spec.Args).toBe(2)
		expect(messageOf(function()
			stage(U8)
		end)).toContain("Net.ToServerArgs(...): the signature has 2 parameter(s) but 1 codec(s) were given")
		expect(messageOf(function()
			stage(U8, nil)
		end)).toContain("the codec for parameter 2 is nil")
	end)

	it("take the response first for tuple calls", function()
		local stage = Define.Curried("Call", function(_item: string, _qty: number) end)
		local spec = stage(NONE, U8, U8)
		expect(spec.Response).toBe(NONE)
		expect(#spec.Args).toBe(2)
		expect(messageOf(function()
			stage()
		end)).toContain("pass the response codec first")
	end)

	it("reject bad signatures", function()
		expect(messageOf(function()
			Define.Curried("ToServer", "nope")
		end)).toContain("Net.ToServerArgs: the first argument is the signature")
		expect(messageOf(function()
			Define.Curried("ToServer", function(...)
				return ...
			end)
		end)).toContain("must not be variadic")
		expect(messageOf(function()
			Define.Curried("Call", function(_a, _b, _c, _d, _e, _f, _g, _h) end)
		end)).toContain("the tuple form takes at most 7")
	end)
end)

describe("Net.Define", function()
	local function game(options)
		return Define.Define("Game", {
			Hit = Define.Spec("ToServer", { damage = U8 }),
			Move = Define.Spec("ToServer", U8, nil, { Delivery = "Unreliable" }),
			Score = Define.Spec("ToClient", U8),
			Chat = Define.Spec("Duplex", U8),
			Buy = Define.Spec("Call", U8, U8),
			Ask = Define.Spec("CallClient", U8, NONE),
			Lives = Define.Spec("Value", U8, nil, { Default = 3 }),
			Ability = { Cast = Define.Curried("ToServer", function(_slot: number) end)(U8) },
		}, options, CHUNK)
	end

	it("builds a frozen record with sorted members, codecs per direction and labels", function()
		local bundle = game()
		local record = Define.Record(bundle)
		expect(record).never.toBeNil()
		expect(table.isfrozen(record)).toBe(true)
		local paths = {}
		for index, member in record.Members do
			paths[index] = member.Path
			expect(table.isfrozen(member)).toBe(true)
			expect(member.Define).toBe(record)
		end
		expect(paths).toEqual({ "Ability.Cast", "Ask", "Buy", "Chat", "Hit", "Lives", "Move", "Score" })
		local hit = record.ByPath.Hit
		expect(hit.FullName).toBe("Game.Hit")
		expect(hit.Label).toBe("Signet:on:Game.Hit")
		expect(hit.C2S).toBe(true)
		expect(hit.S2C).toBe(false)
		expect(hit.Payload.C2S).never.toBeNil()
		expect(hit.Payload.S2C).toBeNil()
		expect(record.ByPath.Chat.Payload.S2C).never.toBeNil()
		expect(record.ByPath.Buy.Request.C2S).never.toBeNil()
		expect(record.ByPath.Buy.Response.S2C).never.toBeNil()
		expect(record.ByPath.Ask.Request.S2C).never.toBeNil()
		expect(record.ByPath.Ask.Response.C2S.Arity).toBe(0)
		expect(record.ByPath["Ability.Cast"].Tuple).toBe(true)
		expect(record.ByPath["Ability.Cast"].Arity).toBe(1)
		expect(record.Tree.Ability.Cast).toBe(record.ByPath["Ability.Cast"])
		expect(record.Tree.Hit).toBe(hit)
		expect(#codecCalls.Checked).toBe(8)
	end)

	it("orders each direction hot first, then by Path, and sets canonical indices", function()
		local record = Define.Record(game())
		local c2s = {}
		for index, member in record.C2S do
			c2s[index] = member.Path
			expect(member.C2SIndex).toBe(index)
		end
		expect(c2s).toEqual({ "Move", "Ability.Cast", "Buy", "Chat", "Hit" })
		expect(record.HotC2S).toBe(1)
		local s2c = {}
		for index, member in record.S2C do
			s2c[index] = member.Path
			expect(member.S2CIndex).toBe(index)
		end
		expect(s2c).toEqual({ "Ask", "Chat", "Lives", "Score" })
		expect(record.HotS2C).toBe(0)
	end)

	it("computes hashes, units and the audience from the module's location", function()
		local record = Define.Record(game())
		expect(record.HashHex).toBe("0000000800000002")
		expect(record.NameHash0).toBe(4)
		expect(record.Units).toBe(7 + 4)
		expect(record.Audience).toBe("Everyone")

		expect(record.ModuleName).toBe(CHUNK)
		expect(record.Lazy).toBe(false)
	end)

	it("validates and deep-freezes a copy of a value's default", function()
		local default = { n = 5 }
		local record = Define.Record(Define.Define("Defaults", {
			Round = Define.Spec("Value", { n = U8 }, nil, { Default = default }),
		}, nil, CHUNK))
		local stored = record.ByPath.Round.Default
		expect(stored.n).toBe(5)
		expect(table.isfrozen(stored)).toBe(true)
		expect(table.isfrozen(default)).toBe(false)
		expect(messageOf(function()
			Define.Define("BadDefault", { Lives = Define.Spec("Value", U8, nil, { Default = 300 }) }, nil, CHUNK)
		end)).toBe("Signet: BadDefault.Lives: default: expected integer 0..255 (t.U8), got 300")
	end)

	it("uses the zero value, or demands a Default when there is none", function()
		local record = Define.Record(Define.Define("Zero", { Lives = Define.Spec("Value", U8) }, nil, CHUNK))
		expect(record.ByPath.Lives.Default).toBe(0)
		expect(messageOf(function()
			Define.Define("Arena", { Map = Define.Spec("Value", MODEL) }, nil, CHUNK)
		end)).toBe("Signet: Arena.Map: Net.Value needs a Default (t.Instance has no zero value) or t.Optional(...)")
	end)

	it("rejects codecs, non-definitions, reserved and dotted names", function()
		expect(messageOf(function()
			Define.Define("Bad", { Hit = U8 }, nil, CHUNK)
		end)).toBe("Signet: Bad.Hit: 'Hit' is a codec, not a definition; wrap it, e.g. Net.ToServer(...)")
		expect(messageOf(function()
			Define.Define("Bad", { Hit = 5 }, nil, CHUNK)
		end)).toContain("Signet: Bad.Hit: 'Hit' is not a definition (got number)")
		expect(messageOf(function()
			Define.Define("Bad", { __Hit = Define.Spec("ToServer", U8) }, nil, CHUNK)
		end)).toBe("Signet: Bad.__Hit: names starting with '__' are reserved")
		expect(messageOf(function()
			Define.Define("Bad", { ["A.B"] = Define.Spec("ToServer", U8) }, nil, CHUNK)
		end)).toContain("must be non-empty and contain no '.'")
		expect(messageOf(function()
			Define.Define("Bad.Name", {}, nil, CHUNK)
		end)).toContain("the define name must be a non-empty string without '.'")
		expect(messageOf(function()
			Define.Define("Bad", Define.Spec("ToServer", U8), nil, CHUNK)
		end)).toContain("Net.Define expects a table of definitions")
	end)

	it("limits namespaces to 8 levels", function()
		local function nest(depth)
			local leaf = { Hit = Define.Spec("ToServer", U8) }
			for _ = 1, depth do
				leaf = { N = leaf }
			end
			return leaf
		end
		expect(function()
			Define.Define("Deep8", nest(8), nil, CHUNK)
		end).never.toThrow()
		expect(messageOf(function()
			Define.Define("Deep9", nest(9), nil, CHUNK)
		end)).toContain("namespaces nest at most 8 levels")
	end)

	it("names both modules for a duplicate and replaces on a re-require from the same module", function()
		local first = Define.Record(Define.Define("Dup", { Hit = Define.Spec("ToServer", U8) }, nil, CHUNK))
		expect(messageOf(function()
			Define.Define("Dup", {}, nil, "ReplicatedStorage.Other")
		end)).toBe(
			`Signet: the define 'Dup' exists twice: in {CHUNK} and in ReplicatedStorage.Other. Define names must be unique in a game; rename one.`
		)
		local second = Define.Record(Define.Define("Dup", { Hit = Define.Spec("ToServer", U8) }, nil, CHUNK))
		expect(second.Serial > first.Serial).toBe(true)
		expect(#Define.All()).toBe(1)
		expect(Define.All()[1]).toBe(second)
	end)

	it("surfaces option errors with the member path", function()
		expect(messageOf(function()
			Define.Define("Opt", { Hit = Define.Spec("ToServer", U8, nil, { relaible = true }) }, nil, CHUNK)
		end)).toContain("Signet: Opt.Hit: unknown option 'relaible'")
	end)

	it("notifies OnDefine listeners and forgets everything on Reset", function()
		local seen = {}
		local disconnect = Define.OnDefine(function(record)
			table.insert(seen, record.Name)
		end)
		local bundle = game()
		disconnect()
		Define.Define("After", {}, nil, CHUNK)
		expect(seen).toEqual({ "Game" })
		expect(#Define.All()).toBe(2)
		Define.Reset()
		expect(#Define.All()).toBe(0)
		expect(Define.Record(bundle)).never.toBeNil()
		expect(function()
			game()
		end).never.toThrow()
	end)

	it("re-raises a failing listener after every listener ran", function()
		local ran = false
		local a = Define.OnDefine(function()
			error("register failed")
		end)
		local b = Define.OnDefine(function()
			ran = true
		end)
		expect(messageOf(function()
			Define.Define("Listen", {}, nil, CHUNK)
		end)).toContain("register failed")
		expect(ran).toBe(true)
		a()
		b()
	end)
end)

describe("audience and Studio advisories", function()
	it("classifies chunk names by service", function()
		expect(Define.Classify("ReplicatedStorage.Shared.Combat")).toBe("Everyone")
		expect(Define.Classify("Workspace.Thing")).toBe("Everyone")
		expect(Define.Classify("StarterPlayer.StarterPlayerScripts.X")).toBe("Everyone")
		expect(Define.Classify("ServerStorage.Admin")).toBe("Granted")
		expect(Define.Classify("ServerScriptService.Admin")).toBe("Granted")
		expect(Define.Classify("@ServerStorage.Admin")).toBe("Granted")
		-- Jest without debug.loadmodule and Lune's luau.load can wrap the module path
		-- in a chunk name. The path must still give the same audience.
		expect(Define.Classify(`[string "ServerStorage.Admin"]`)).toBe("Granted")
		expect(Define.Classify("=ReplicatedStorage.Net")).toBe("Everyone")
		expect(Define.ChunkPath(`[string "ServerStorage.Admin"]`)).toBe("ServerStorage.Admin")
		expect(Define.Classify("Somewhere.Else")).toBe("Unknown")
		expect(Define.Classify(nil)).toBe("Unknown")
	end)

	it("honours an explicit audience and warns in Studio when the location is unknown", function()
		Env.Override({ Studio = true })
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record)
		end)
		local explicit = Define.Record(Define.Define("Admin", {}, { Audience = "Granted" }, CHUNK))
		expect(explicit.Audience).toBe("Granted")

		local unknown = Define.Record(Define.Define("Loose", {}, nil, "CoreGui.X"))
		expect(unknown.Audience).toBe("Everyone")

		expect(logs[1].Code).toBe("DEFINE_AUDIENCE_UNKNOWN")
		local granted = Define.Record(Define.Define("Server", {}, nil, "ServerStorage.Net.Server"))
		expect(granted.Audience).toBe("Granted")
	end)

	it("warns past 150 solver units and on stale generated types", function()
		Env.Override({ Studio = true })
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record.Code)
		end)
		local defs = {}
		for index = 1, 151 do
			defs[`E{index}`] = Define.Spec("ToClient", U8)
		end
		Define.Define("Huge", defs, nil, CHUNK)
		expect(logs).toEqual({ "DEFINE_BUDGET" })
		Define.Define("Typed", {}, { Types = { DefineHash = "0000000000000000" } }, CHUNK)
		expect(logs[2]).toBe("TYPES_STALE")
		Define.Define("Fresh", {}, { Types = { DefineHash = "0000000000000002" } }, CHUNK)
		expect(#logs).toBe(2)
	end)

	it("stays quiet outside Studio", function()
		Env.Override({ Studio = false })
		local logs = {}
		Log.OnLog(function(record)
			table.insert(logs, record.Code)
		end)
		Define.Define("Quiet", {}, nil, "CoreGui.X")
		expect(logs).toEqual({})
	end)
end)

describe("bundles", function()
	it("raise the realm error on the wrong side and name unknown fields", function()
		local bundle = Define.Define("Realm", { Hit = Define.Spec("ToServer", U8) }, nil, CHUNK)
		expect(messageOf(function()
			return bundle.Client
		end)).toContain(
			"Signet: 'Realm.Client' is client-only, but this code runs on the server. Use require(...).Server here."
		)
		expect(messageOf(function()
			return bundle.Severe
		end)).toContain("Signet: 'Realm' has no field 'Severe'")
		expect(messageOf(function()
			bundle.Server = 1
		end)).toContain("'Realm' is read-only")
		expect(tostring(bundle)).toBe("Signet.Bundle(Realm)")
	end)
end)
