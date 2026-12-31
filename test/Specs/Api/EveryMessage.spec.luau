--!nonstrict
-- These cases check the wording of each codec constructor and schema error, and the
-- text each codec contributes to the lock file.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Canon = require(Signet.Schema.Canon)
local Const = require(Signet.Core.Const)
local Define = require(Signet.Schema.Define)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local t = Net.T :: any
local nan = 0 / 0
local WIRE = Const.Wire

local function names(count: number): { string }
	local out = table.create(count)
	for i = 1, count do
		out[i] = `N{i}`
	end
	return out
end

local function custom(change: { [string]: any }): any
	local impl: any = {
		Id = "Test",
		MinSize = 1,
		MaxSize = 4,
		Write = function() end,
		Read = function() end,
	}
	for key, value in change do
		impl[key] = value
	end
	return impl
end

local ARGUMENTS: { { any } } = {
	{ "t.Unknown expects a number or nil for the max, got string", t.Unknown, "64" },
	{ "t.CFrame expects a string Rotation, got number", t.CFrame, { Rotation = 4 } },
	{ "t.CFrame expects a number or nil for Bits, got string", t.CFrame, { Rotation = "Quat", Bits = "12" } },
	{ "t.CFrame expects a codec (t.*) for", t.CFrame, { Position = 4 } },
	{ "t.Vector3 expects a codec (t.*) for", t.Vector3, 4 },
	{ "t.Int expects a number for the min, got nil", t.Int },
	{ "t.Int expects a number for the max, got nil", t.Int, 1 },
	{ "t.Literal expects strings, numbers or booleans, got table", t.Literal, "A", {} },
	{ "t.Struct expects a table of named codecs, got number", t.Struct, 4 },
	{ "t.Struct expects a table of named codecs, got table", t.Struct, t.U8 },
	{ "t.Struct expects a table of named codecs, got table", t.Struct, { t.U8, t.U8 } },
	{ "t.Variant expects a table of named cases, got string", t.Variant, "A" },
	{ "t.Variant expects a table of named cases, got table", t.Variant, t.U8 },
	{ "t.Variant expects a table of named cases", t.Variant, nil },
	{ "t.Variant case names must be strings, got number", t.Variant, { { A = t.U8 } } },
	{ "t.Handle expects t.Instance.<Class>, t.Player or t.AnyInstance, got string", t.Handle, "Part" },
	{ "t.Ref expects t.Instance.<Class>, t.Player or t.AnyInstance", t.Ref, t.U8 },
	{ "t.Ref expects an Instance for Within, got string", t.Ref, t.Player, { Within = "Workspace" } },
	{ 't.Ref expects Owner = "Self" or nil, got Team', t.Ref, t.Player, { Owner = "Team" } },
	{ "t.Ref expects a boolean Bind, got number", t.Ref, t.Player, { Bind = 1 } },
	{ "t.Custom expects a table { Id, MinSize, MaxSize, Write, Read, Validate? }, got string", t.Custom, "Test" },
	{ "t.Custom expects a string Id, got number", t.Custom, custom({ Id = 4 }) },
	{ "t.Custom expects a number for MinSize, got string", t.Custom, custom({ MinSize = "1" }) },
	{ "t.Custom expects a number for MaxSize, got string", t.Custom, custom({ MaxSize = "1" }) },
	{ "t.Custom expects Write and Read functions", t.Custom, custom({ Write = 4 }) },
	{ "t.Custom expects Write and Read functions", t.Custom, custom({ Read = 4 }) },
	{ "t.Custom expects a function or nil for Validate, got number", t.Custom, custom({ Validate = 4 }) },
	{ "t.Wrap expects (inner, toWire, fromWire) with two functions", t.Wrap, t.U8, print },
	{ "t.Wrap expects (inner, toWire, fromWire) with two functions", t.Wrap, t.U8, nil, print },
}

local SCHEMAS: { { any } } = {
	{ "needs a whole-number max in 0..", t.String(-1) },
	{ "needs a whole-number max in 0..", t.Array(t.U8, 1.5) },
	{ "t.Clamp needs t.F16, t.F24 or t.Float, got t.U8", t.Clamp(t.U8) },
	{ "the component must be a number codec", t.Vector3(t.String(4)) },
	{ 't.CFrame Rotation must be "Auto", "Aligned", "Quat" or "Exact", got Euler', t.CFrame({ Rotation = "Euler" }) },
	{ "keeps a full f32 position; remove Position", t.CFrame({ Rotation = "Exact", Position = t.F16 }) },
	{ "t.CFrame Position must be a number codec", t.CFrame({ Position = t.Bool }) },
	{ "needs Bits in 8..16, got 7", t.CFrame({ Rotation = "Quat", Bits = 7 }) },
	{ "needs Bits in 8..16, got 17", t.CFrame({ Rotation = "Quat", Bits = 17 }) },
	{ "needs Bits in 8..16, got 8.5", t.CFrame({ Rotation = "Quat", Bits = 8.5 }) },
	{ "t.Literal() has 257 members (max 256)", t.Literal(table.unpack(names(WIRE.LiteralMax + 1))) },
	{ "t.Literal() member 2 is NaN", t.Literal(1, nan) },
	{ 't.Literal() lists "A" twice', t.Literal("A", "B", "A") },
	{ "t.NumberSequence(max) needs a whole-number max in 2..20, got 1", t.NumberSequence(1) },
	{ "t.ColorSequence(max) needs a whole-number max in 2..20, got 21", t.ColorSequence(21) },
	{ "is redundant inside t.Array", t.Array(t.Optional(t.Optional(t.U8)), 4) },
	{ "is redundant inside t.Array", t.Array(t.Optional(t.None), 4) },
	{ "values have no wire size; use t.Set(t.U8)", t.Map(t.U8, t.None, 4) },
	{ "entries have no wire size", t.Set(t.Literal("Only"), 4) },
	{ "needs at least one case", t.Variant({}) },
	{ "cannot be told apart by type; use t.Variant", t.Either(t.U8, t.Unknown(64)) },
	{ "members are both", t.Either(t.U8, t.F32) },
	{ "needs a whole-number max of at least 1 byte", t.Unknown(0) },
	{ "needs whole-number sizes with 0 <= MinSize <= MaxSize", t.Custom(custom({ MinSize = 5 })) },
	{ "needs whole-number sizes with 0 <= MinSize <= MaxSize", t.Custom(custom({ MinSize = -1 })) },
	{ "needs whole-number sizes with 0 <= MinSize <= MaxSize", t.Custom(custom({ MinSize = 0, MaxSize = 0 })) },
	{ "needs whole-number sizes with 0 <= MinSize <= MaxSize", t.Custom(custom({ MaxSize = 65537 })) },
}

describe("words of a refusal", function()
	it("every constructor names itself, what it wants and what it got", function()
		for _, case in ARGUMENTS do
			local ok, err = pcall(case[2], table.unpack(case, 3, 5))
			expect({ ok, tostring(err) }).toEqual({ false, expect.stringContaining(case[1]) })
			expect(tostring(err)).toContain("Signet: ")
		end
	end)

	it("a define names the member whose schema cannot be sent, and why", function()
		for i, case in SCHEMAS do
			local ok, err = pcall(function()
				local bundle = Net.Define(`EveryMessage{i}`, { Bad = Net.ToClient(case[2]) })
				return (bundle :: any).Server.Bad
			end)
			expect({ ok, tostring(err) }).toEqual({ false, expect.stringContaining(case[1]) })
			expect(tostring(err)).toContain(`EveryMessage{i}.Bad`)
		end
	end)

	it("counts too large for the wire are refused with their size", function()
		local cases = {}
		for _, name in names(WIRE.VariantMax + 1) do
			cases[name] = t.None
		end
		local function why(schema: any): string
			return select(2, pcall(Net.Define, "EveryMessageMany", { Bad = Net.ToClient(schema) })) :: any
		end
		expect(why(t.Variant(cases))).toContain("t.Variant has 257 cases (max 256)")
		-- Roblox cannot pass this many arguments.
		if TestHost.IsLune then
			local many = t.Enum(table.unpack(names(WIRE.EnumMax + 1)))
			expect(why(many)).toContain("t.Enum() has 65,536 members (max 65,535)")
		end
	end)

	it("a define names a wrong key, a wrong kind and wrong options", function()
		local function why(fn: (...any) -> ...any, ...: any): string
			local ok, err = pcall(fn, ...)
			expect(ok).toBe(false)
			return tostring(err)
		end
		expect(why(Net.Define, "EveryMessageKeys", { Net.ToClient(t.U8) })).toContain(
			"Signet: EveryMessageKeys: definition names must be strings, got number 1"
		)
		expect(why(Net.Define, "EveryMessageKeys", { Shop = { [true] = Net.ToClient(t.U8) } })).toContain(
			"Signet: EveryMessageKeys.Shop: definition names must be strings, got boolean true"
		)
		expect(why(Net.ToClientArgs :: any, function(_n: number) end, 4)).toContain(
			"options must be a table, got number 4"
		)
		expect(why(Net.ToClientArgs :: any, nil)).toContain("an annotated function literal")
		expect(why(Define.Spec :: any, "Both", t.U8)).toContain('unknown definition kind "Both"')
		expect(why(Define.Curried :: any, "Value", print)).toContain('"Value" has no tuple form')
	end)
end)

describe("the lock file's text", function()
	-- A changed text shows up as a changed schema in every game's lock file.
	local TEXTS: { { any } } = {
		{ "f16", t.Clamp(t.F16) },
		{ "int(-4,300)", t.Int(-4, 300) },
		{ "float(0,1)", t.Float(0, 1) },
		{ "float(0,1,1/16)", t.Float(0, 1, 1 / 16) },
		{ "float(0,8,2)", t.Float(0, 8, 2) },
		{ "float(0,1,0.29999999999999999)", t.Float(0, 1, 0.3) },
		{ "string(8,control)", t.String(8, { AllowControl = true }) },
		{ "buffer(8)", t.Buffer(8) },
		{ "unknown(64)", t.Unknown(64) },
		{ "numbersequence(5)", t.NumberSequence(5) },
		{ "colorsequence(6)", t.ColorSequence(6) },
		{ "enum(A,B)", t.Enum("A", "B") },
		{ 'literal("a",3,true)', t.Literal("a", 3, true) },
		{ "enumitem(KeyCode)", t.EnumItem.KeyCode },
		{ 'ticket("Shop")', t.Ticket("Shop") },
		{ "vector3()", t.Vector3() },
		{ "vector2(f16)", t.Vector2(t.F16) },
		{ "cframe(quat,12,f16)", t.CFrame({ Rotation = "Quat", Bits = 12, Position = t.F16 }) },
		{ "inst(Part)", t.Instance.Part },
		{ "player", t.Player },
		{ "ref(Part)", t.Ref(t.Instance.Part, { Owner = "Self" }) },
		{ "ref(Player,nobind)", t.Ref(t.Player, { Bind = false }) },
		{ "handle(Model)", t.Handle(t.Instance.Model) },
		{ "optional(u8)", t.Optional(t.U8) },
		{ "wrap(u8)", t.Wrap(t.U8, print, print) },
		{ "refine(u8)", t.Refine(t.U8, print) },
		{ "uuid", t.Uuid },
		{ "rotation(15)", t.Rotation(15) },
		{ "vector3int16", t.Vector3int16 },
		{ "array(bool,4)", t.Array(t.Bool, 4) },
		{ "map(u8,none,4)", t.Map(t.U8, t.None, 4) },
		{ "set(u8,4)", t.Set(t.U8, 4) },
		{ "struct{a:u8,b:bool}", t.Struct({ b = t.Bool, a = t.U8 }) },
		{ "variant{A:none,B:struct{x:u8}}", t.Variant({ B = { x = t.U8 }, A = t.None }) },
		{ "either(string(4),u8)", t.Either(t.String(4), t.U8) },
		{ "result(u8,string(4))", t.Result(t.U8, t.String(4)) },
		{ "custom(Test,1,4)", t.Custom(custom({})) },
	}

	it("names every kind of codec and every bound of it", function()
		for _, case in TEXTS do
			expect(Canon.Text(case[2])).toBe(case[1])
		end
	end)
end)
