--!nonstrict
-- With streaming enabled, only required server-to-client Instances need an advisory. An
-- Optional already allows the Instance to be absent.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Compile = require(Signet.Schema.Compile)
local Node = require(Signet.Schema.Node)
local Options = require(Signet.Schema.Options)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
-- Roblox lets no script write StreamingEnabled.
local itLune = if TestHost.IsLune then it else it.skip
local t = Net.T

local prevStreaming = (workspace :: any).StreamingEnabled

afterEach(function()
	if TestHost.IsLune then
		(workspace :: any).StreamingEnabled = prevStreaming
	end
end)

local function checkStreaming(kind: string, schema: any, responseSchema: any?)
	local fullName = "StreamCheck.X"
	local isCall = kind == "Call" or kind == "CallClient"
	local node = Node.Normalize(schema, fullName)
	local respNode = if responseSchema ~= nil then Node.Normalize(responseSchema, fullName) else nil
	local member: any = {
		FullName = fullName,
		Kind = kind,
		Tuple = false,
		Schema = if isCall then nil else node,
		RequestSchema = if isCall then node else nil,
		ResponseSchema = respNode,
		C2S = kind == "ToServer" or kind == "Duplex" or kind == "Call",
		S2C = kind == "ToClient" or kind == "Duplex" or kind == "CallClient" or kind == "Value",
		Payload = {},
		Request = {},
		Response = {},
	}
	if isCall then
		member.Options = Options.Call(nil, kind :: any, member, fullName)
		local reqDir = if kind == "Call" then "C2S" else "S2C"
		local resDir = if kind == "Call" then "S2C" else "C2S"
		member.Request[reqDir] = Compile.Payload(node, { Direction = reqDir :: any, Path = fullName, Studio = true })
		member.Response[resDir] =
			Compile.Payload(respNode :: any, { Direction = resDir :: any, Path = fullName, Studio = true })
	else
		member.Options = Options.Event(nil, kind :: any, member, fullName)
		if member.S2C then
			member.Payload.S2C = Compile.Payload(node, { Direction = "S2C", Path = fullName, Studio = true })
		end
		if member.C2S then
			member.Payload.C2S = Compile.Payload(node, { Direction = "C2S", Path = fullName, Studio = true })
		end
	end
	local warnings = {}
	Compile.CheckMember(member, {
		Studio = true,
		Warn = function(code, message)
			table.insert(warnings, { code, message })
		end,
	})
	return warnings
end

describe("StreamingEnabled advisories", function()
	itLune(
		"warns on required S2C Instances, required fields inside optional structs, and Call S2C responses",
		function()
			(workspace :: any).StreamingEnabled = true
			local req = checkStreaming("ToClient", { target = t.Instance.BasePart })
			expect(#req).toBe(1)
			expect(req[1][1]).toBe("DEFINE_ADVISORY")
			expect(req[1][2]).toMatch("StreamingEnabled")

			local nestedReq = checkStreaming("ToClient", t.Optional({ target = t.Instance.BasePart }))
			expect(#nestedReq).toBe(1)
			expect(nestedReq[1][1]).toBe("DEFINE_ADVISORY")

			local callResp = checkStreaming("Call", t.U8, { target = t.Instance.BasePart })
			expect(#callResp).toBe(1)
			expect(callResp[1][1]).toBe("DEFINE_ADVISORY")
			expect(callResp[1][2]).toMatch("StreamingEnabled")
		end
	)

	itLune("does not warn on t.Optional(t.Instance.*), t.Optional(t.Ref(...)), t.Handle, or C2S-only", function()
		(workspace :: any).StreamingEnabled = true
		expect(#checkStreaming("ToClient", { target = t.Optional(t.Instance.BasePart) })).toBe(0)
		expect(#checkStreaming("ToClient", t.Array(t.Optional(t.Instance.BasePart), 8))).toBe(0)
		expect(#checkStreaming("ToClient", { target = t.Optional(t.Ref(t.Instance.BasePart)) })).toBe(0)
		expect(#checkStreaming("ToClient", { target = t.Handle(t.Instance.BasePart) })).toBe(0)
		expect(#checkStreaming("ToServer", { target = t.Instance.BasePart })).toBe(0)
		expect(#checkStreaming("Call", { target = t.Instance.BasePart }, t.Optional(t.Instance.BasePart))).toBe(0)
	end)
end)
