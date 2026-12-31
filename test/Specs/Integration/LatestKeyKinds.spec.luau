--!nonstrict
-- The option check and the compiler agree on which fields a LatestKey may name.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Node = require(Signet.Schema.Node)
local Compile = require(Signet.Schema.Compile)
local Options = require(Signet.Schema.Options)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Net = Harness.Net
local t = Net.T

local LATEST = { Delivery = "Latest", LatestKey = "id" }

local KEYS = {
	{ "U8", t.U8, true },
	{ "U16", t.U16, true },
	{ "U24", t.U24, true },
	{ "U32", t.U32, true },
	{ "I8", t.I8, true },
	{ "I24", t.I24, true },
	{ "I32", t.I32, true },
	{ "VarInt", t.VarInt, true },
	{ "Literal", t.Literal("a"), true },
	{ "EnumItem", t.EnumItem.Material, true },
	{ "I16", t.I16, true },
	{ "F32", t.F32, true },
	{ "F64", t.F64, true },
	{ "Int", t.Int(0, 500), true },
	{ "Float", t.Float(0, 1, 0.01), true },
	{ "VarUInt", t.VarUInt, true },
	{ "Bool", t.Bool, true },
	{ "String", t.String(8), true },
	{ "Enum", t.Enum("a", "b"), true },
	{ "F16", t.F16, false },
	{ "F24", t.F24, false },
	{ "Clamp", t.Clamp(t.F16), false },
	{ "Angle", t.Angle, false },
	{ "Instance", t.Instance.Part, false },
	{ "Player", t.Player, false },
	{ "AnyInstance", t.AnyInstance, false },
	{ "Ref", t.Ref(t.Instance.Part), false },
	{ "Vector3", t.Vector3(), false },
	{ "Struct", { a = t.U8 }, false },
}

describe("LatestKey", function()
	for _, case in KEYS do
		local name, codec, allowed = case[1], case[2], case[3]
		it(`{if allowed then "takes" else "refuses"} a {name} field at both checks`, function()
			local member = { Tuple = false, Schema = Node.Normalize({ id = codec, x = t.U8 }, "Example.Spot") }
			local byOptions = pcall(Options.Event, LATEST, "ToClient", member, "Example.Spot")
			local byDefine = pcall(Net.Define, `LatestKey{name}`, {
				Spot = Net.ToClient({ id = codec, x = t.U8 }, LATEST),
			})
			-- A refusal in Options stops Net.Define before it reaches
			-- Compile.CheckMember.
			member.Options, member.FullName = LATEST, "Example.Spot"
			local byCompiler = pcall(Compile.CheckMember, member, { Studio = false })
			expect(byCompiler).toBe(allowed)
			expect(byOptions).toBe(allowed)
			expect(byDefine).toBe(allowed)
		end)
	end

	it("names the field's kind in the refusal", function()
		local member = { Tuple = false, Schema = Node.Normalize({ id = t.F16, x = t.U8 }, "Example.Spot") }
		expect(function()
			Options.Event(LATEST, "ToClient", member, "Example.Spot")
		end).toThrow("must name a scalar field (number, boolean, string or enum), got a F16")
	end)
end)
