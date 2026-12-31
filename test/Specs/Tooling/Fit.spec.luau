--!strict
-- The convert command must fit each definition within the budgets Net.Define enforces.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Define = require(Signet.Schema.Define)
local Size = require(Signet.Schema.Size)
local Blink = require(script.Parent.Cli.Blink)
local Emit = require(script.Parent.Cli.Emit)
local Fit = require(script.Parent.Cli.Fit)
local Packet = require(script.Parent.Cli.Packet)
local Fixtures = require(script.Parent.Fixtures)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local N = Fixtures.N
local Struct = Fixtures.Struct

-- Build the real t.* node directly from the intermediate representation to check what
-- Emit.Expr should produce.
local build: (ir: any) -> any
function build(ir: any): any
	local kind = ir.Kind
	if kind == "Int" then
		return t.Int(ir.Min, ir.Max)
	elseif kind == "Float" then
		return t.Float(ir.Min, ir.Max, ir.Step)
	elseif kind == "String" then
		return t.String(ir.MaxLength)
	elseif kind == "Buffer" then
		return t.Buffer(ir.MaxLength)
	elseif kind == "Unknown" then
		return t.Unknown(ir.MaxLength)
	elseif kind == "Vector3" or kind == "Vector2" then
		return (t :: any)[kind](if ir.Component then build(ir.Component) else nil)
	elseif kind == "CFrame" then
		return t.CFrame({
			Rotation = ir.Rotation,
			Bits = ir.Bits,
			Position = if ir.Position then build(ir.Position) else nil,
		} :: any)
	elseif kind == "Instance" then
		return (t.Instance :: any)[ir.ClassName]
	elseif kind == "EnumItem" then
		return (t.EnumItem :: any)[ir.EnumName]
	elseif kind == "Enum" then
		return t.Enum(table.unpack(ir.Values))
	elseif kind == "NumberSequence" then
		return t.NumberSequence(ir.MaxLength)
	elseif kind == "Optional" then
		return t.Optional(build(ir.Inner))
	elseif kind == "Array" then
		return t.Array(build(ir.Item), ir.MaxLength)
	elseif kind == "Map" then
		return t.Map(build(ir.Key), build(ir.Value), ir.MaxLength)
	elseif kind == "Set" then
		return t.Set(build(ir.Key), ir.MaxLength)
	elseif kind == "Struct" then
		local fields = {}
		for name, field in ir.Fields do
			fields[name] = build(field)
		end
		return t.Struct(fields)
	elseif kind == "Variant" then
		local cases = {}
		for name, case in ir.Cases do
			cases[name] = build(case)
		end
		return t.Variant(cases)
	end
	return (t :: any)[kind]
end

-- Run the emitted module on this host and return its define record.
local function load(source: string): any
	local loader: ((source: string, name: string?) -> (any, string?))? = Fixtures.Loadstring()
	if loader == nil then
		return nil
	end
	local chunk, err = loader(source, "FitProbe")
	assert(chunk, err)
	-- Use this spec's require so the module registers with the same copy of Signet the
	-- spec inspects.
	-- selene: allow(deprecated)
	setfenv(chunk, setmetatable({ require = require, game = game }, { __index = getfenv(chunk) }))
	return Define.Record(chunk())
end

local function member(spec: { [string]: any }): any
	local out: { [string]: any } = {
		Name = "X",
		Namespace = {},
		Kind = "ToServer",
		Delivery = "Reliable",
		Tuple = false,
		Notes = {},
	}
	for key, value in spec do
		out[key] = value
	end
	return out
end

describe("Fit.Size", function()
	local SCHEMAS = {
		N("U8"),
		N("I32"),
		N("F16"),
		N("F64"),
		N("Bool"),
		N("Int", { Min = 0, Max = 100 }),
		N("Int", { Min = -5, Max = 70000 }),
		N("Float", { Min = 0, Max = 1 }),
		N("Float", { Min = 0, Max = 1, Step = 1 / 255 }),
		N("String", { MaxLength = 32 }),
		N("String"),
		N("Buffer", { MaxLength = 64 }),
		N("Unknown"),
		N("Unknown", { MaxLength = 100 }),
		N("Vector3"),
		N("Vector3", { Component = N("I16") }),
		N("Vector3", { Component = N("Int", { Min = 0, Max = 9 }) }),
		N("Vector2", { Component = N("F24") }),
		N("CFrame"),
		N("CFrame", { Rotation = "Quat", Bits = 10, Position = N("F16") }),
		N("CFrame", { Rotation = "Exact" }),
		N("CFrame", { Rotation = "Aligned" }),
		N("Color3"),
		N("DateTime"),
		N("BrickColor"),
		N("UDim2"),
		N("Instance", { ClassName = "BasePart" }),
		N("Player"),
		N("AnyInstance"),
		N("EnumItem", { EnumName = "KeyCode" }),
		N("NumberSequence", { MaxLength = 4 }),
		N("Optional", { Inner = N("String", { MaxLength = 8 }) }),
		N("Array", { Item = N("Bool"), MaxLength = 8 }),
		N("Array", { Item = Struct({ a = N("U8"), b = N("Bool") }) }),
		N("Array", { Item = N("Optional", { Inner = N("U8") }), MaxLength = 10 }),
		N("Array", { Item = N("Array", { Item = N("String", { MaxLength = 4 }), MaxLength = 4 }), MaxLength = 4 }),
		N("Map", { Key = N("String", { MaxLength = 8 }), Value = N("Array", { Item = N("U16"), MaxLength = 4 }) }),
		N("Map", { Key = N("String", { MaxLength = 24 }), Value = N("Unknown"), MaxLength = 15 }),
		N("Set", { Key = N("Enum", { Values = { "A", "B" } }), MaxLength = 4 }),
		Struct({
			a = N("Bool"),
			b = N("Bool"),
			c = N("Bool"),
			d = N("Bool"),
			e = N("Bool"),
			f = N("Bool"),
			g = N("Bool"),
			h = N("Bool"),
			i = N("Optional", { Inner = N("Bool") }),
			j = N("Enum", { Values = { "x", "y", "z" } }),
		}),
		{
			Kind = "Variant",
			Cases = { A = N("U8"), B = N("None"), C = Struct({ x = N("F32"), who = N("Player") }) },
			CaseOrder = { "A", "B", "C" },
		},
	}

	it("never estimates below Schema/Size", function()
		for i, ir in SCHEMAS do
			local node = build(ir)
			for _, direction in { "C2S", "S2C" } do
				local c2s = direction == "C2S"
				local real = Size.Of(node, direction :: any)
				local estimate = Fit.Size(ir, nil, c2s)
				local label = `#{i} {ir.Kind} {direction}`
				expect(`{label} bytes {estimate.Bytes >= (real.MaxSize or 0)}`).toBe(`{label} bytes true`)
				expect(`{label} refs {estimate.Refs >= real.Refs}`).toBe(`{label} refs true`)
				if c2s then
					expect(`{label} heap {estimate.Retained >= real.MaxRetained}`).toBe(`{label} heap true`)
				end
			end
		end
	end)

	-- Bools, Optional presence flags and enums or variants with up to 16
	-- choices use header bits.
	it("equals Schema/Size on bit-packed values", function()
		local flags = Struct({ a = N("Bool"), b = N("Bool"), c = N("Bool"), d = N("Bool"), e = N("Bool") })
		local EXACT = {
			N("Bool"),
			N("Optional", { Inner = N("U8") }),
			N("Enum", { Values = { "A", "B", "C" } }),
			N(
				"Enum",
				{ Values = { "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q" } }
			),
			flags,
			Struct({
				flags = flags,
				team = N("Enum", { Values = { "Red", "Blue" } }),
				hp = N("Optional", { Inner = N("U8") }),
			}),
			N("Array", { Item = N("Bool"), MaxLength = 20 }),
			N("Array", { Item = N("Optional", { Inner = N("Bool") }), MaxLength = 10 }),
			N("Array", { Item = N("Optional", { Inner = flags }), MaxLength = 10 }),
			N("Array", { Item = N("Enum", { Values = { "A", "B" } }), MaxLength = 10 }),
			N("Map", { Key = N("U8"), Value = N("Optional", { Inner = N("U16") }), MaxLength = 8 }),
			{
				Kind = "Variant",
				Cases = { A = N("Bool"), B = N("None"), C = Struct({ x = N("U8"), on = N("Bool") }) },
				CaseOrder = { "A", "B", "C" },
			},
		}
		for i, ir in EXACT do
			local node = build(ir)
			for _, direction in { "C2S", "S2C" } do
				local real = Size.Of(node, direction :: any).MaxSize
				local estimate = Fit.Size(ir, nil, direction == "C2S").Bytes
				expect(`#{i} {ir.Kind} {direction} {estimate}`).toBe(`#{i} {ir.Kind} {direction} {real}`)
			end
		end
		local args = { N("Bool"), N("Optional", { Inner = N("U8") }), N("Enum", { Values = { "A", "B" } }), N("U16") }
		local nodes = {}
		for i, ir in args do
			nodes[i] = build(ir)
		end
		expect(Fit.Size(nil, args, true).Bytes).toBe(Size.OfArgs(nodes, "C2S").MaxSize)
	end)

	it("never estimates a tuple below Schema/Size", function()
		local args = { N("U16"), N("String"), N("AnyInstance"), Struct({ a = N("Bool"), b = N("F32") }) }
		local nodes = {}
		for i, ir in args do
			nodes[i] = build(ir)
		end
		for _, direction in { "C2S", "S2C" } do
			local real = Size.OfArgs(nodes, direction :: any)
			local estimate = Fit.Size(nil, args, direction == "C2S")
			expect(estimate.Bytes >= (real.MaxSize or 0)).toBe(true)
			expect(estimate.Refs >= real.Refs).toBe(true)
			expect(estimate.Retained >= real.MaxRetained).toBe(true)
		end
	end)
end)

describe("Fit.Member", function()
	it("opts client-sent t.Unknown into AllowUnknown and nothing else", function()
		local unknown = N("Unknown")
		local function allow(spec: { [string]: any }): boolean
			return Fit.Member(member(spec), {}).AllowUnknown
		end
		expect(allow({ Kind = "ToServer", Payload = Struct({ blob = unknown }) })).toBe(true)
		expect(allow({ Kind = "Duplex", Payload = unknown })).toBe(true)
		expect(allow({ Kind = "Call", Tuple = true, Args = { N("U8"), unknown }, Response = N("Bool") })).toBe(true)
		expect(allow({ Kind = "CallClient", Payload = N("U8"), Response = unknown })).toBe(true)
		expect(allow({ Kind = "ToClient", Payload = unknown })).toBe(false)
		expect(allow({ Kind = "Call", Payload = N("U8"), Response = unknown })).toBe(false)
		expect(Fit.Member(member({ Payload = { Kind = "Named", Name = "Blob" } }), { Blob = unknown }).AllowUnknown).toBe(
			true
		)
	end)

	it("lowers the lengths it chose before the counts, and never a bound the source gave", function()
		local plan = Fit.Member(member({ Payload = N("Array", { Item = N("String") }) }), {})
		local payload = plan.Payload :: any
		expect(payload.MaxLength).toBeNil()
		expect(payload.Item.MaxLength).toBe(61)
		expect(table.concat(plan.Notes, "\n")).toMatch("string bound 256 became 61")
		expect(Fit.Size(payload, nil, true).Bytes <= 16384).toBe(true)

		local explicit = Fit.Member(
			member({ Payload = N("Array", { Item = N("String", { MaxLength = 200 }), MaxLength = 100 }) }),
			{}
		)
		expect(explicit.Payload).toEqual(N("Array", { Item = N("String", { MaxLength = 200 }), MaxLength = 100 }))
		expect(explicit.Upload).toBe(true)

		local huge = Fit.Member(
			member({ Payload = N("Array", { Item = N("String", { MaxLength = 1000 }), MaxLength = 100 }) }),
			{}
		)
		expect(huge.Upload).toBe(false)
		expect(table.concat(huge.Notes, "\n")).toMatch("lower its bounds or split it")
	end)

	it("rewrites a shared alias only when asked to", function()
		local big = N("Array", { Item = N("String") })
		local aliases = { Big = big }
		local plan = Fit.Member(member({ Payload = { Kind = "Named", Name = "Big" } }), aliases)
		expect((plan.Payload :: any).Kind).toBe("Named")
		expect(aliases.Big).toBe(big)
		expect(big.Item.MaxLength).toBeNil()

		local edited = Fit.Member(member({ Payload = { Kind = "Named", Name = "Big" } }), aliases, true)
		expect((edited.Payload :: any).Kind).toBe("Named")
		expect(big.Item.MaxLength).toBeNil()
		local lowered = aliases.Big :: any
		expect(lowered.Item.MaxLength).toBe(61)
		expect(Fit.Size(lowered, nil, true).Bytes <= 16384).toBe(true)
		expect(table.concat(edited.AliasNotes, "\n")).toMatch("the string bound 256 in Big became 61")
		expect(#edited.Notes).toBe(0)

		-- A bound stated in the source must survive even inside an alias.
		local spelled = { Big = N("Array", { Item = N("String", { MaxLength = 200 }), MaxLength = 100 }) }
		local kept = spelled.Big
		Fit.Member(member({ Payload = { Kind = "Named", Name = "Big" } }), spelled, true)
		expect(spelled.Big).toBe(kept)
	end)

	it("lowers an alias inside an alias, once for a node reached twice", function()
		local blob = N("Unknown")
		local aliases: { [string]: any } = {
			Blob = blob,
			Pair = Struct({ a = { Kind = "Named", Name = "Blob" }, b = { Kind = "Named", Name = "Blob" } }),
		}
		local items = N("Array", { Item = { Kind = "Named", Name = "Pair" }, MaxLength = 20 })
		local plan = Fit.Member(member({ Payload = items }), aliases, true)
		expect(aliases.Pair.Fields.a.Kind).toBe("Named")
		expect(#plan.AliasNotes).toBe(1)
		-- Both uses count. At 202 bytes per bound, 40 values just fit
		-- the 256 KB decode budget.
		expect(aliases.Blob.MaxLength).toBe(202)
		expect(Fit.Size(items, nil, true, aliases).Retained <= 262144).toBe(true)
		aliases.Blob = N("Unknown", { MaxLength = 203 })
		expect(Fit.Size(items, nil, true, aliases).Retained > 262144).toBe(true)
	end)

	it("chunks an oversized unreliable array and makes other oversized unreliable records reliable", function()
		local state = Struct({ id = N("U16"), at = N("Vector3"), hp = N("U8") })
		local chunked = Fit.Member(
			member({
				Kind = "ToClient",
				Delivery = "Unreliable",
				Payload = N("Array", { Item = state, MaxLength = 64 }),
			}),
			{}
		)
		expect(chunked.Chunk).toBe(true)
		expect(chunked.Delivery).toBe("Unreliable")
		local tuple = Fit.Member(
			member({
				Kind = "ToClient",
				Delivery = "Unreliable",
				Tuple = true,
				Args = { N("U16"), N("Array", { Item = state, MaxLength = 64 }) },
			}),
			{}
		)
		expect(tuple.Chunk).toBe(false)
		expect(tuple.Delivery).toBe("Reliable")
		local small = Fit.Member(member({ Kind = "ToServer", Delivery = "Unreliable", Payload = state }), {})
		expect(small.Delivery).toBe("Unreliable")
		expect(small.Chunk).toBe(false)
	end)

	it("keeps Instance refs within each direction's cap", function()
		local down = Fit.Member(member({ Kind = "ToClient", Payload = N("Array", { Item = N("AnyInstance") }) }), {})
		expect((down.Payload :: any).MaxLength).toBe(255)
		local up = Fit.Member(member({ Kind = "ToServer", Payload = N("Array", { Item = N("Player") }) }), {})
		expect((up.Payload :: any).MaxLength).toBe(64)
	end)

	it("emits what it fitted, and Net.Define accepts it", function()
		local state = Struct({ id = N("U16"), at = N("Vector3"), hp = N("U8") })
		local output = Emit.Module({
			Name = "FitProbe",
			Source = "FitProbe.blink",
			From = "blink",
			Aliases = {},
			Notes = {},
			Members = {
				member({ Name = "Tags", Payload = N("Array", { Item = N("String") }) }),
				member({
					Name = "Upload",
					Payload = N("Array", { Item = N("String", { MaxLength = 200 }), MaxLength = 100 }),
				}),
				member({
					Name = "Blob",
					Payload = N("Map", { Key = N("String", { MaxLength = 24 }), Value = N("Unknown") }),
				}),
				member({
					Name = "Snapshot",
					Kind = "ToClient",
					Delivery = "Unreliable",
					Payload = N("Array", { Item = state, MaxLength = 64 }),
				}),
				member({
					Name = "Burst",
					Kind = "ToClient",
					Delivery = "Unreliable",
					Tuple = true,
					Args = { N("U16"), N("Array", { Item = state, MaxLength = 64 }) },
					ArgNames = { "tick", "states" },
				}),
				member({ Name = "Parts", Kind = "ToClient", Payload = N("Array", { Item = N("AnyInstance") }) }),
			},
		})
		expect(output.Source).toMatch(
			'Upload = Net.ToServer%(t.Array%(t.String%(200%), 100%), { RateLimit = "Upload" }%),'
		)
		expect(output.Source).toMatch(
			'Blob = Net.ToServer%(t.Map%(t.String%(24%), t.Unknown%(125%)%), { RateLimit = "Default", AllowUnknown = true }%),'
		)
		expect(output.Source).toMatch('{ Delivery = "Unreliable", Chunk = true }')
		local record = load(output.Source)
		if Fixtures.Loadstring() == nil then
			-- Studio can disable loadstring through LoadStringEnabled.
			return
		end
		expect(record).never.toBeNil()
		local byPath: { [string]: any } = {}
		for _, m in record.Members do
			byPath[m.Path] = m
		end
		expect(byPath.Snapshot.Options.Chunk).toBe(true)
		expect(byPath.Burst.Options.Delivery).toBe("Reliable")
		expect(byPath.Blob.Options.AllowUnknown).toBe(true)
		expect(byPath.Upload.Options.RatePreset).toBe("Upload")
		expect(byPath.Parts.Schema.MaxLength).toBe(255)
	end)
end)

describe("converted modules load under Net.Define", function()
	local function blink(name: string, source: string): (any, Emit.Output)
		local output = Emit.Module(Blink.Parse(source, { File = name .. ".blink" }))
		return load(output.Source), output
	end
	local function byPath(record: any): { [string]: any }
		local out: { [string]: any } = {}
		for _, m in record.Members do
			out[m.Path] = m
		end
		return out
	end

	it("a named map or array with unbounded strings and t.Unknown, sent by the client", function()
		local record, output = blink(
			"AliasProbe",
			[[
type Blob = unknown
map Settings = { [string]: unknown }
struct Profile { Tags: string[], Extra: Blob }
event Save { From: Client, Type: Reliable, Call: SingleAsync, Data: Settings }
event Show { From: Server, Type: Reliable, Call: SingleAsync, Data: Settings }
event Edit { From: Client, Type: Reliable, Call: SingleAsync, Data: (Profile, Settings) }
]]
		)
		expect(output.Source).never.toMatch("local Settings = t.Map%(t.String%(%), t.Unknown%(%)%)")
		expect(output.Source).toMatch("local Settings = t.Map%(t.String%(%d+%), t.Unknown%(%d+%)%)")
		expect(output.Source).toMatch("Tags = t.Array%(t.String%(%d+%)%)")
		expect(output.Report).toMatch("in Settings became")
		expect(output.Report).toMatch("in Profile became")
		expect(output.Report).never.toMatch("lower the bounds it spells out")
		if Fixtures.Loadstring() == nil then
			return
		end
		local members = byPath(record)
		expect(members.Save.Options.AllowUnknown).toBe(true)
		expect(members.Show.Schema).toBe(members.Save.Schema)
	end)

	it("an unreliable snapshot of flags and enums that fits one datagram stays unreliable", function()
		local source = [[
set StatusFlags = { Stunned, Slowed, Burning, Shielded, Invisible }
enum Team = { Red, Blue }
struct EntityState { Id: u16, Position: vector, Yaw: f16, Health: u8(0..100), Armor: u8(0..100)?, Status: StatusFlags, Team: Team }
event Snapshot { From: Server, Type: Unreliable, Call: SingleSync, Data: struct { Tick: u32, Entities: EntityState[..40] } }
]]
		local record, output = blink("BitsProbe", source)
		expect(output.Source).toMatch('{ Delivery = "Unreliable" }%),')
		expect(output.Report).never.toMatch("became Reliable")
		if Fixtures.Loadstring() == nil then
			return
		end
		local snapshot = byPath(record).Snapshot
		expect(snapshot.Options.Delivery).toBe("Unreliable")
		local ir = Blink.Parse(source, { File = "BitsProbe.blink" })
		local aliases: { [string]: any } = {}
		for _, alias in ir.Aliases do
			aliases[alias.Name] = alias.Node
		end
		expect(Fit.Size(ir.Members[1].Payload, nil, false, aliases).Bytes).toBe(Size.Of(snapshot.Schema, "S2C").MaxSize)
	end)

	it("vector magnitude ranges and CFrame<f64>", function()
		local record, output = blink(
			"VectorProbe",
			[[
event Aim { From: Client, Type: Reliable, Call: SingleAsync, Data: vector(0..1) }
event Steer { From: Client, Type: Reliable, Call: SingleAsync, Data: vector<i16>(0..100) }
event Cf { From: Server, Type: Reliable, Call: SingleAsync, Data: CFrame<f64> }
event CfHalf { From: Server, Type: Reliable, Call: SingleAsync, Data: CFrame<f64, f16> }
]]
		)
		expect(output.Source).toMatch("Aim = Net.ToServer%(t.Vector3%(t.Float%(%-1, 1%)%)")
		expect(output.Source).toMatch('Cf = Net.ToClient%(t.CFrame%({ Rotation = "Exact" }%)%),')
		if Fixtures.Loadstring() == nil then
			return
		end
		local members = byPath(record)
		local CodecHelper = require(script.Parent.Parent.Codec.CodecHelper) :: any
		-- Blink accepts a vector of magnitude 1 with a negative component. The
		-- converted schema must accept it too.
		local codec = CodecHelper.Codec(members.Aim.Schema, "C2S")
		local bytes, refs, status = CodecHelper.Encode(codec, Vector3.new(-0.6, 0.8, 0))
		expect(status).toBeNil()
		expect((CodecHelper.Decode(codec, bytes, refs))).toBe(0)
		expect(members.Cf.Schema.Rotation).toBe("Exact")
		expect(members.CfHalf.Schema.Position).toBeNil()
	end)

	it("positional lists past the tuple arity become structs (8 arguments, 7 for a Call request)", function()
		local record, output = blink(
			"ArityProbe",
			[[
event Wide { From: Client, Type: Reliable, Call: SingleAsync, Data: (u8, u8, u8, u8, u8, u8, u8, u8, u8) }
event WideDown { From: Server, Type: Reliable, Call: SingleAsync, Data: (u8, u8, u8, u8, u8, u8, u8, u8, u8) }
event Eight { From: Client, Type: Reliable, Call: SingleAsync, Data: (u8, u8, u8, u8, u8, u8, u8, u8) }
function Ask { Yield: Coroutine, Data: (u8, u8, u8, u8, u8, u8, u8, u8), Return: u8 }
function Seven { Yield: Coroutine, Data: (u8, u8, u8, u8, u8, u8, u8), Return: u8 }
]]
		)
		expect(output.Source).toMatch("Wide = Net.ToServer%({")
		expect(output.Source).toMatch("WideDown = Net.ToClient%({")
		expect(output.Source).toMatch("Ask = Net.Call%({")
		expect(output.Source).toMatch("Eight = Net.ToServerArgs%(function%(arg1: number")
		expect(output.Source).toMatch("Seven = Net.CallArgs%(function%(arg1: number")
		expect(output.Report).toMatch(
			"%*%*Wide%*%*: 9 positional arguments are more than the tuple form takes %(8%), so they became struct fields"
		)
		expect(output.Report).toMatch("%*%*Ask%*%*: 8 positional arguments are more than the tuple form takes %(7%)")
		expect(output.Report).never.toMatch("%*%*Eight%*%*: %d+ positional")
		if Fixtures.Loadstring() == nil then
			return
		end
		local members = byPath(record)
		expect(members.Wide.Schema.Kind).toBe("Struct")
		expect(members.Ask.RequestSchema.Kind).toBe("Struct")
		expect(members.Eight.Tuple).toBe(true)
		expect(members.Seven.Tuple).toBe(true)
	end)

	it("a packet waiting longer than 60 s for its response", function()
		local shim, recorder = Packet.Shim()
		local confirm = shim("Confirm", shim.String):Response(shim.Boolean8)
		confirm.ResponseTimeout = 120
		local ir = Packet.Build(recorder, { Confirm = confirm }, {
			Name = "TimeoutProbe",
			Source = "TimeoutProbe.luau",
			Sources = { "Confirm.OnClientInvoke = function(text) return true end" },
		})
		local record = load(Emit.Module(ir).Source)
		if Fixtures.Loadstring() == nil then
			return
		end
		expect(byPath(record).Confirm.Options.Timeout).toBe(60)
	end)

	it("empty structs: t.None where nothing is sent, t.Bool inside a container", function()
		local record, output = blink(
			"EmptyProbe",
			[[
struct Empty {}
event A { From: Client, Type: Reliable, Call: SingleAsync, Data: struct {} }
event B { From: Client, Type: Reliable, Call: SingleAsync, Data: Empty[..4] }
event C { From: Server, Type: Reliable, Call: SingleAsync, Data: Empty }
event D { From: Client, Type: Reliable, Call: SingleAsync, Data: struct { Tag: u8, Nothing: struct {} } }
]]
		)
		expect(output.Source).toMatch("local Empty = t.None")
		expect(output.Source).toMatch("A = Net.ToServer%(t.None")
		expect(output.Source).toMatch("B = Net.ToServer%(t.Array%(t.Bool, 4%)")
		expect(output.Source).toMatch("C = Net.ToClient%(Empty")
		expect(output.Source).toMatch("Nothing = t.None")
		expect(output.Report).toMatch("Empty: an empty struct became t.None")
		expect(output.Report).toMatch("%*%*A%*%*: an empty struct became t.None")
		expect(output.Report).toMatch("%*%*B%*%*: an empty struct inside a container became t.Bool")
		if Fixtures.Loadstring() == nil then
			return
		end
		local members = byPath(record)
		expect(members.A.Arity).toBe(0)
		expect(members.B.Schema.Item.Kind).toBe("Bool")
	end)

	it("a packet with an empty table type", function()
		local shim, recorder = Packet.Shim()
		local ping = shim("Ping", {})
		local ir = Packet.Build(recorder, { Ping = ping }, {
			Name = "EmptyPackets",
			Source = "EmptyPackets.luau",
			Sources = {},
		})
		local output = Emit.Module(ir)
		expect(output.Source).toMatch("Ping = Net.Duplex%(t.None")
		local record = load(output.Source)
		if Fixtures.Loadstring() == nil then
			return
		end
		expect(byPath(record).Ping.Arity).toBe(0)
	end)

	it("names Net.Define refuses: a dotted define name and members starting with '__'", function()
		local output = Emit.Module(Blink.Parse(
			[[
event __Hidden { From: Client, Type: Reliable, Call: SingleAsync, Data: u8 }
event Hidden { From: Client, Type: Reliable, Call: SingleAsync, Data: u16 }
]],
			{ File = "shared.net.blink", Name = "shared.net" }
		))
		expect(output.Source).toMatch('Net.Define%("shared_net"')
		expect(output.Source).toMatch("Hidden_ = Net.ToServer%(t.U8")
		expect(output.Source).toMatch("Hidden = Net.ToServer%(t.U16")
		expect(output.Report).toMatch('the define name "shared.net" became "shared_net"')
		expect(output.Report).toMatch('%*%*Hidden_%*%*: renamed from "__Hidden"')
		local record = load(output.Source)
		if Fixtures.Loadstring() == nil then
			return
		end
		expect(record.Name).toBe("shared_net")
		expect(byPath(record).Hidden_.Schema.Kind).toBe("U8")
	end)
end)
