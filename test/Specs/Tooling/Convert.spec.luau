--!strict
-- These cases check how the converter reads Blink and packet definitions and emits
-- Signet modules.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Blink = require(script.Parent.Cli.Blink)
local Fixtures = require(script.Parent.Fixtures)
local Emit = require(script.Parent.Cli.Emit)
local Packet = require(script.Parent.Cli.Packet)
local Defaults = require(ReplicatedStorage.Packages.Signet.Core.Defaults)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function contains(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

-- Running the module would require Signet, so compile it only. If loadstring is
-- unavailable, skip the check and return true with no error.
local function compiles(source: string): (boolean, string?)
	local loader: ((source: string) -> (any, string?))? = Fixtures.Loadstring()
	if loader == nil then
		return true, nil
	end
	local chunk, err = loader(source)
	return chunk ~= nil, err
end

-- This shortened game definition uses Blink 0.18 syntax.
local GAME_BLINK = [==[
-- Representative network definition
option Casing = Pascal
option ServerOutput = "out/Server.luau"

type Health = u8(0..100)
type ItemId = u16

enum WeaponKind = { Sword, Bow, Staff }

struct Item {
    Id: ItemId,
    Name: string(1..32),
    Count: u8(1..99),
    Rarity: enum { Common, Rare }?,
    Tags: string(..16)[..8],
}

map Inventory = { [ItemId]: Item }

enum Action = "Type" {
    Attack { Target: u16, Weapon: WeaponKind },
    Move { Direction: vector(0..1) },
}

--[[ a block
comment ]]
event InventoryUpdate { From: Server, Type: Reliable, Call: SingleAsync, Data: Inventory }
event EntitySnapshot { From: Server, Type: Unreliable, Call: SingleSync, Data: Health[..64] }
event PlayerAction { From: Client, Type: Reliable, Call: ManyAsync, Data: Action }
event AimUpdate { From: Client, Type: Unreliable, Call: SingleSync, Data: (vector, f32) }
event Interact { From: Client, Type: Reliable, Call: SingleAsync, Data: (Instance(BasePart), CFrame, Instance?) }
event Ready { From: Client, Type: Reliable, Call: SingleAsync }
event Polled { From: Client, Type: Reliable, Call: Polling, Data: (u8, boolean) }

scope Shop {
    function Buy { Yield: Coroutine, Data: (ItemId, u8(1..99)), Return: (boolean, string(..64)?) }
    function Catalog { Yield: Coroutine, Return: Item[..200] }
}
]==]

local SOURCES = {
	"Blink.AimUpdate.On(function(player, direction: Vector3, power: number) end)",
	"Blink.Buy.On(function(Player, item, quantity) return true, nil end)",
}

describe("Blink.Parse", function()
	local ir = Blink.Parse(GAME_BLINK, { File = "Game.blink", Sources = SOURCES })
	local byName: { [string]: any } = {}
	for _, member in ir.Members do
		byName[member.Name] = member
	end

	it("names the define after the file and keeps declaration order", function()
		expect(ir.Name).toBe("Game")
		expect(ir.From).toBe("blink")
		expect(#ir.Members).toBe(9)
		expect(ir.Members[1].Name).toBe("InventoryUpdate")
	end)

	it("maps directions and delivery", function()
		expect(byName.InventoryUpdate.Kind).toBe("ToClient")
		expect(byName.PlayerAction.Kind).toBe("ToServer")
		expect(byName.EntitySnapshot.Delivery).toBe("Unreliable")
		expect(byName.Buy.Kind).toBe("Call")
		expect(byName.Buy.Namespace).toEqual({ "Shop" })
	end)

	it("maps types and aliases", function()
		local aliases: { [string]: any } = {}
		for _, alias in ir.Aliases do
			aliases[alias.Name] = alias.Node
		end
		expect(aliases.Health).toEqual({ Kind = "Int", Min = 0, Max = 100 })
		expect(aliases.ItemId).toEqual({ Kind = "U16" })
		expect(aliases.WeaponKind).toEqual({ Kind = "Enum", Values = { "Sword", "Bow", "Staff" } })
		expect(aliases.Item.Fields.Tags).toEqual({
			Kind = "Array",
			Item = { Kind = "String", MaxLength = 16 },
			MaxLength = 8,
		})
		expect(aliases.Item.Fields.Rarity.Kind).toBe("Optional")
		expect(aliases.Item.FieldOrder).toEqual({ "Count", "Id", "Name", "Rarity", "Tags" })
		expect(aliases.Inventory.Kind).toBe("Map")
		expect(aliases.Action.Kind).toBe("Variant")
		expect(aliases.Action.Cases.Move.Fields.Direction).toEqual({
			Kind = "Vector3",
			Component = { Kind = "Float", Min = -1, Max = 1 },
		})
	end)

	it("keeps tuples and takes handler names from the game's sources", function()
		expect(byName.AimUpdate.Tuple).toBe(true)
		expect(byName.AimUpdate.ArgNames).toEqual({ "direction", "power" })
		expect(byName.Buy.ArgNames).toEqual({ "item", "quantity" })
		expect(byName.Interact.ArgNames).toBeNil()
		expect(byName.Interact.Args[1]).toEqual({ Kind = "Instance", ClassName = "BasePart" })
		expect(byName.Interact.Args[3]).toEqual({ Kind = "Optional", Inner = { Kind = "AnyInstance" } })
	end)

	it("records lossy steps as notes", function()
		local all = table.concat(ir.Notes, "\n")
		expect(all).toMatch("tagged enum")
		expect(all).never.toMatch("minimum length")
		local buyNotes = table.concat(byName.Buy.Notes, "\n")
		expect(buyNotes).toMatch("Return was a tuple")
		expect(table.concat(byName.Polled.Notes, "\n")).toMatch("Net.Iter")
	end)

	it("reports errors with the file and line", function()
		-- Jest strips a leading file name and line number from exceptions. Use pcall to
		-- keep both in the message.
		local function message(source: string): string
			local options: Blink.Options = { File = "Bad.blink" }
			local ok, err = pcall(Blink.Parse, source, options)
			expect(ok).toBe(false)
			return tostring(err)
		end
		expect(message("type A = u8\n\nevent X { From: Client, Data: Missing }")).toBe(
			"Signet: Bad.blink:3: unknown type 'Missing'"
		)
		expect(message("event X { From: Client")).toBe("Signet: Bad.blink:1: expected '}', got '<end of file>'")
		expect(message('import "x" as Y')).toMatch("import is not supported")
	end)
end)

describe("Emit.Module from Blink", function()
	local ir = Blink.Parse(GAME_BLINK, { File = "Game.blink", Sources = SOURCES })
	local output = Emit.Module(ir)

	it("emits a define module that compiles", function()
		local ok, err = compiles(output.Source)
		expect(err).toBeNil()
		expect(ok).toBe(true)
		expect(contains(output.Source, 'return Net.Define("Game", {')).toBe(true)
		expect(contains(output.Source, "local t = Net.T")).toBe(true)
	end)

	it("emits aliases as locals and members with PascalCase options", function()
		local source = output.Source
		expect(contains(source, "local Health = t.Int(0, 100)")).toBe(true)
		expect(contains(source, "local Inventory = t.Map(ItemId, Item)")).toBe(true)
		expect(contains(source, "InventoryUpdate = Net.ToClient(Inventory),")).toBe(true)
		expect(contains(source, 'EntitySnapshot = Net.ToClient(t.Array(Health, 64), { Delivery = "Unreliable" }),')).toBe(
			true
		)
		expect(contains(source, 'Ready = Net.ToServer(t.None, { RateLimit = "Default" }),')).toBe(true)
	end)

	it("emits the curried tuple form with the scanned names", function()
		expect(
			contains(
				output.Source,
				'AimUpdate = Net.ToServerArgs(function(direction: Vector3, power: number) end, { Delivery = "Unreliable", RateLimit = "Default" })(t.Vector3(), t.F32),'
			)
		).toBe(true)
		expect(
			contains(
				output.Source,
				"Interact = Net.ToServerArgs(function(arg1: BasePart, arg2: CFrame, arg3: Instance?) end"
			)
		).toBe(true)
		expect(
			contains(output.Source, "\tShop = {\n\t\tBuy = Net.CallArgs(function(item: number, quantity: number) end")
		).toBe(true)
	end)

	it("lists every decision in the report", function()
		local report = output.Report
		expect(contains(report, "# Migration report: Game")).toBe(true)
		expect(contains(report, "- [ ] **Interact**: no handler parameter names found")).toBe(true)
		expect(contains(report, '- [ ] **PlayerAction**: client-reachable: confirm RateLimit "Default"')).toBe(true)
		expect(contains(report, '- [ ] **Shop.Buy**: client-reachable: confirm RateLimit "Rpc"')).toBe(true)
	end)

	it("emits struct payloads with Struct = true", function()
		local structOutput = Emit.Module(ir, { Struct = true })
		expect(
			contains(
				structOutput.Source,
				"AimUpdate = Net.ToServer({\n\t\tdirection = t.Vector3(),\n\t\tpower = t.F32,\n\t}"
			)
		).toBe(true)
		expect(compiles(structOutput.Source)).toBe(true)
		expect(contains(structOutput.Report, "update call sites")).toBe(true)
	end)
end)

describe("Packet recording shim", function()
	local function record(): (any, any, any)
		local shim, recorder = Packet.Shim()
		local P = shim
		local module = {
			Hit = P("Hit", P.Instance, P.NumberU16, P.Boolean8),
			Score = P("Score", P.NumberU32),
			Buy = P("Buy", P.NumberU8, { Name = P.String, Tags = { P.String } }):Response(P.Boolean8, P.String),
			Chat = P("Chat", P.StringLong),
			Weird = P("Weird", P.Rect, { [P.String] = P.NumberU8 }),
			Ping = P("Ping"),
		}
		-- A module can use its packets while loading, so the shim
		-- must accept these calls.
		module.Hit.OnServerEvent:Connect(function() end)
		module.Score:Fire(1)
		return shim, recorder, module
	end

	it("records packets, types and responses", function()
		local _, recorder = record()
		expect(#recorder.Packets).toBe(6)
		local buy = recorder.Packets[3]
		expect(buy.Name).toBe("Buy")
		expect(#buy.Types).toBe(2)
		expect(#(buy.Response :: { any })).toBe(2)
	end)

	it("converts Packet types", function()
		local shim = Packet.Shim()
		local notes = {}
		expect(Packet.Convert(shim.NumberS16, notes)).toEqual({ Kind = "I16" })
		expect(Packet.Convert(shim.Vector3S16, notes)).toEqual({ Kind = "Vector3", Component = { Kind = "I16" } })
		expect(Packet.Convert(shim.CFrameF24U8, notes)).toEqual({
			Kind = "CFrame",
			Rotation = "Quat",
			Bits = 10,
			Position = { Kind = "F24" },
		})
		expect(Packet.Convert({ shim.NumberU8 }, notes).Kind).toBe("Array")
		expect(Packet.Convert({ [shim.String] = shim.NumberU8 }, notes).Kind).toBe("Map")
		expect(Packet.Convert({ b = shim.Boolean8, a = shim.NumberU8 }, notes).FieldOrder).toEqual({ "a", "b" })
		expect(Packet.Convert(shim.Any, notes)).toEqual({ Kind = "Unknown" })
		expect(table.concat(notes, "\n")).toMatch("not Instances or other datatypes")
	end)

	it("decides directions and names from the game's sources", function()
		local _, recorder, module = record()
		local sources = {
			[[Packets.Hit.OnServerEvent:Connect(function(player, target: BasePart, damage, crit) end)
			Packets.Score.OnClientEvent:Connect(function(score) end)
			Packets.Buy.OnServerInvoke = function(player, item, info) return true, "" end
			Packets.Chat.OnServerEvent:Connect(function(p, text) end)
			Packets.Chat.OnClientEvent:Connect(function(text) end)]],
		}
		local ir = Packet.Build(recorder, module, { Name = "Packets", Source = "Packets.luau", Sources = sources })
		local byName = {}
		for _, member in ir.Members do
			byName[member.Name] = member
		end
		expect(byName.Hit.Kind).toBe("ToServer")
		expect(byName.Hit.ArgNames).toEqual({ "target", "damage", "crit" })
		expect(byName.Score.Kind).toBe("ToClient")
		expect(byName.Score.Tuple).toBe(false)
		expect(byName.Buy.Kind).toBe("Call")
		expect(byName.Buy.Response.Kind).toBe("Struct")
		expect(byName.Chat.Kind).toBe("Duplex")
		expect(byName.Weird.Kind).toBe("Duplex")
		expect(byName.Ping.Payload).toBeNil()

		local output = Emit.Module(ir)
		expect(compiles(output.Source)).toBe(true)
		expect(
			contains(
				output.Source,
				'Hit = Net.ToServerArgs(function(target: Instance, damage: number, crit: boolean) end, { RateLimit = "Default" })(t.AnyInstance, t.U16, t.Bool),'
			)
		).toBe(true)
		expect(contains(output.Source, "Score = Net.ToClient(t.U32),")).toBe(true)
		expect(contains(output.Source, "Ping = Net.Duplex(t.None")).toBe(true)
		expect(contains(output.Report, "Duplex has no tuple form")).toBe(true)
		expect(contains(output.Source, "\targ1 = t.Rect,\n")).toBe(true)
	end)

	it("refuses a packet without a name", function()
		local shim = Packet.Shim()
		expect(function()
			shim(1)
		end).toThrow("expects a string name")
	end)
end)

describe("Emit.Expr", function()
	it("spells every codec as the API does", function()
		local function e(node: any): string
			return Emit.Expr(node, "")
		end
		expect(e({ Kind = "RawF32" })).toBe("t.Raw.F32")
		expect(e({ Kind = "Float", Min = 0, Max = 1, Step = 0.5 })).toBe("t.Float(0, 1, 0.5)")
		expect(e({ Kind = "String" })).toBe("t.String()")
		expect(e({ Kind = "Enum", Values = { "a", 'b"c' } })).toBe('t.Enum("a", "b\\"c")')
		expect(e({ Kind = "EnumItem", EnumName = "KeyCode" })).toBe("t.EnumItem.KeyCode")
		expect(e({ Kind = "CFrame", Rotation = "Aligned" })).toBe('t.CFrame({ Rotation = "Aligned" })')
		expect(e({ Kind = "Set", Key = { Kind = "U8" }, MaxLength = 4 })).toBe("t.Set(t.U8, 4)")
		expect(e({ Kind = "Struct", Fields = { ["a b"] = { Kind = "Bool" } }, FieldOrder = { "a b" } })).toBe(
			'{\n\t["a b"] = t.Bool,\n}'
		)
		expect(function()
			e({ Kind = "Nope" })
		end).toThrow("cannot emit schema kind Nope")
	end)

	it("refuses a module defining a name twice", function()
		expect(function()
			Emit.Module({
				Name = "Dup",
				Source = "x",
				From = "blink",
				Aliases = {},
				Notes = {},
				Members = {
					{ Name = "A", Namespace = {}, Kind = "ToClient", Delivery = "Reliable", Tuple = false, Notes = {} },
					{ Name = "A", Namespace = {}, Kind = "ToClient", Delivery = "Reliable", Tuple = false, Notes = {} },
				},
			} :: any)
		end).toThrow('defines "A" twice')
	end)
end)

-- The full fixtures in ConvertFixtures use Blink 0.18.9 syntax checked against the
-- compiler's output.
describe("Blink 0.18 types", function()
	local function parse(source: string, sources: { string }?): any
		local options: Blink.Options = { File = "T.blink", Sources = sources }
		return Blink.Parse(source, options)
	end
	local function alias(ir: any, name: string): any
		for _, entry in ir.Aliases do
			if entry.Name == name then
				return entry.Node
			end
		end
		return nil
	end
	local function failure(source: string): string
		local ok, err = pcall(parse, source)
		expect(ok).toBe(false)
		return tostring(err)
	end

	it("reads vector<T>, a magnitude range and the older vector(T)", function()
		local ir = parse([[
type A = vector
type B = vector<f16>
type C = vector<u8>(0..9)
type D = vector(0..1)
type E = vector<f32>(-1..1)
type F = vector(i16)
type G = vector<f16>(0..1)
type H = vector<i16>(0..100)
type I = vector<u8>(0..300)
type J = vector(1..)
]])
		expect(alias(ir, "A")).toEqual({ Kind = "Vector3" })
		expect(alias(ir, "B")).toEqual({ Kind = "Vector3", Component = { Kind = "F16" } })
		-- Blink bounds the magnitude, so every component lies within [-max, max].
		expect(alias(ir, "C")).toEqual({ Kind = "Vector3", Component = { Kind = "Int", Min = 0, Max = 9 } })
		expect(alias(ir, "D")).toEqual({ Kind = "Vector3", Component = { Kind = "Float", Min = -1, Max = 1 } })
		expect(alias(ir, "E")).toEqual({ Kind = "Vector3", Component = { Kind = "Float", Min = -1, Max = 1 } })
		expect(alias(ir, "F")).toEqual({ Kind = "Vector3", Component = { Kind = "I16" } })
		expect(alias(ir, "G")).toEqual({ Kind = "Vector3", Component = { Kind = "F16" } })
		expect(alias(ir, "H")).toEqual({ Kind = "Vector3", Component = { Kind = "Int", Min = -100, Max = 100 } })
		expect(alias(ir, "I")).toEqual({ Kind = "Vector3", Component = { Kind = "U8" } })
		expect(alias(ir, "J")).toEqual({ Kind = "Vector3" })
		local notes = table.concat(ir.Notes, "\n")
		expect(notes).toMatch(
			"vector%(0%.%.1%) bounds the magnitude in Blink; Signet checks each component in %[%-1, 1%]"
		)
		expect(notes).toMatch("vector%(0%.%.1%) bounds the magnitude in Blink; Signet has no magnitude check")
		expect(notes).toMatch("vector%(1%.%.%) bounds the magnitude")
		expect(failure("type X = vector<boolean>")).toMatch("'boolean' is not a number type")
	end)

	it("reads an f32 range further than t.Float's bounds (2^53) as t.F32", function()
		local ir = parse([[
type A = f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)
type B = f32(0..1000000000000000000000000000000)
type C = f32(0..9007199254740992)
type D = vector(0..1000000000000000000000000000000)
type E = vector<f32>(0..9007199254740992)
]])
		expect(alias(ir, "A")).toEqual({ Kind = "F32" })
		expect(alias(ir, "B")).toEqual({ Kind = "F32" })
		expect(alias(ir, "C")).toEqual({ Kind = "Float", Min = 0, Max = 2 ^ 53 })
		expect(alias(ir, "D")).toEqual({ Kind = "Vector3" })
		expect(alias(ir, "E")).toEqual({ Kind = "Vector3", Component = { Kind = "Float", Min = -2 ^ 53, Max = 2 ^ 53 } })
		local notes = table.concat(ir.Notes, "\n")
		expect(contains(notes, "f32(0..1e+30) range check dropped (t.Float's bounds end at 2^53)")).toBe(true)
		expect(contains(notes, "f32(-3.4")).toBe(false)
		expect(contains(notes, "vector(0..1e+30) bounds the magnitude in Blink; Signet has no magnitude check")).toBe(
			true
		)
	end)

	it("reads CFrame<R, P> as the orientation component, then the position component", function()
		local ir = parse([[
type A = CFrame
type B = CFrame<f16, f32>
type C = CFrame<f32, f16>
type D = CFrame<f64>
type E = CFrame<u8, i16>
type F = CFrame<f64, f16>
type G = CFrame<f16, f64>
]])
		expect(alias(ir, "A")).toEqual({ Kind = "CFrame" })
		expect(alias(ir, "B")).toEqual({ Kind = "CFrame", Rotation = "Quat", Bits = 10 })
		expect(alias(ir, "C")).toEqual({ Kind = "CFrame", Position = { Kind = "F16" } })
		-- Exact rotation includes its own f32 position. Net.Define refuses a separate
		-- Position option.
		expect(alias(ir, "D")).toEqual({ Kind = "CFrame", Rotation = "Exact" })
		expect(alias(ir, "E")).toEqual({ Kind = "CFrame", Position = { Kind = "I16" } })
		expect(alias(ir, "F")).toEqual({ Kind = "CFrame", Rotation = "Exact" })
		expect(alias(ir, "G")).toEqual({ Kind = "CFrame", Rotation = "Quat", Bits = 10, Position = { Kind = "F64" } })
		local notes = table.concat(ir.Notes, "\n")
		expect(notes).toMatch("10%-bit quaternion")
		expect(notes).toMatch("truncated radians")
		expect(notes).toMatch("so no value changes")
		expect(notes).toMatch("the f16 position became f32")
	end)

	it("expands generic declarations at every use", function()
		local ir = parse([[
struct Page<T> { Items: T[..4], Next: u16? }
map Index<K, V> = { [K]: V }
enum Box<T> = "Kind" { Full { Value: T }, Empty {} }
struct Pair<A> { First: A, Second: A }
struct Holder {
	Pages: Page<u8>,
	Names: Index<string(..8), Pair<u16>>,
	Nested: Page<Page<boolean>>,
	Box: Box<f32>,
}
]])
		expect(alias(ir, "Page")).toBeNil()
		local holder = alias(ir, "Holder")
		expect(holder.Fields.Pages).toEqual({
			Kind = "Struct",
			Fields = {
				Items = { Kind = "Array", Item = { Kind = "U8" }, MaxLength = 4 },
				Next = { Kind = "Optional", Inner = { Kind = "U16" } },
			},
			FieldOrder = { "Items", "Next" },
		})
		expect(holder.Fields.Names.Kind).toBe("Map")
		expect(holder.Fields.Names.Key).toEqual({ Kind = "String", MaxLength = 8 })
		expect(holder.Fields.Names.Value.Fields.First).toEqual({ Kind = "U16" })
		expect(holder.Fields.Nested.Fields.Items.Item.Fields.Items.Item).toEqual({ Kind = "Bool" })
		expect(holder.Fields.Box.Cases.Full.Fields.Value).toEqual({ Kind = "F32" })
		expect(holder.Fields.Box.Cases.Empty).toEqual({ Kind = "None" })
		local output = Emit.Module(ir)
		expect(compiles(output.Source)).toBe(true)
		expect(failure("struct P<T> { a: T }\nstruct Q { p: P }")).toMatch("'P' is generic")
		expect(failure("struct P { a: u8 }\nstruct Q { p: P<u8> }")).toMatch("'P' is not generic")
		expect(failure("struct P<T> { a: T }\nstruct Q { p: P<u8, u8> }")).toMatch("takes 1 type argument")
	end)

	it("merges struct fields with ..", function()
		local ir = parse([[
struct Base { Id: u16, Name: string(..8) }
struct Pair<T> { Left: T }
struct Item { ..Base, Count: u8, ..Pair<boolean> }
]])
		local item = alias(ir, "Item")
		expect(item.FieldOrder).toEqual({ "Count", "Id", "Left", "Name" })
		expect(item.Fields.Left).toEqual({ Kind = "Bool" })
		expect(failure("struct A { x: u8 }\nstruct B { ..A, x: u8 }")).toMatch("field 'x' declared twice")
		expect(failure("enum E = { A }\nstruct B { ..E }")).toMatch("only a struct can be merged")
	end)

	it("maps a set to Blink's own value type, a struct of booleans", function()
		local ir = parse("set Flags = { Stunned, Burning }\nstruct S { Inline: set { A, B } }")
		expect(alias(ir, "Flags")).toEqual({
			Kind = "Struct",
			Fields = { Burning = { Kind = "Bool" }, Stunned = { Kind = "Bool" } },
			FieldOrder = { "Burning", "Stunned" },
		})
		expect(alias(ir, "S").Fields.Inline.FieldOrder).toEqual({ "A", "B" })
		expect(table.concat(ir.Notes, "\n")).toMatch("send every flag")
	end)

	it("reads players, leading-dot numbers, array minimums and Camel-cased handlers", function()
		local ir = parse(
			[[
type P = Instance(Player)
type R = f32(.5..1)
type L = u8[2..4]
event Say { From: Client, Type: Reliable, Call: SingleAsync, Data: (u8, string(..32)) }
]],
			{ "net.Say.on(function(player, channel, text) end)" }
		)
		expect(alias(ir, "P")).toEqual({ Kind = "Player" })
		expect(alias(ir, "R")).toEqual({ Kind = "Float", Min = 0.5, Max = 1 })
		expect(alias(ir, "L")).toEqual({ Kind = "Array", Item = { Kind = "U8" }, MaxLength = 4, MinLength = 2 })
		expect(ir.Members[1].ArgNames).toEqual({ "channel", "text" })
		expect(failure("type A = u8\ntype A = u16")).toMatch("'A' is declared twice")
		expect(failure("scope S { type A = u8 }\nscope S { type A = u8 }")).toMatch("'S.A' is declared twice")
	end)
end)

describe("Blink call semantics the shim cannot see", function()
	it("reports Yield: Future / Promise and Single* listener replacement", function()
		local ir = Blink.Parse(
			[[
event Hit { From: Client, Type: Reliable, Call: SingleSync, Data: u8 }
event Seen { From: Server, Type: Reliable, Call: ManyAsync, Data: u8 }
scope Shop {
    event Buy { From: Client, Type: Reliable, Call: SingleAsync, Data: u8 }
}
function Ask { Yield: Future, Data: struct { Q: string(1..8) }, Return: string(1..8)? }
function Vote { Yield: Promise, Data: u8, Return: u8 }
function Plain { Yield: Coroutine, Data: u8, Return: u8 }
]],
			{ File = "Semantics.blink" }
		)
		local report = Emit.Module(ir).Report
		expect(report).toMatch("%*%*Ask%*%*: Yield: Future: Signet's Invoke yields and returns the value")
		expect(report).toMatch("%*%*Vote%*%*: Yield: Promise:")
		expect(report).never.toMatch("%*%*Plain%*%*: Yield")
		expect(report).toMatch(
			"SingleSync / SingleAsync events %(Hit, Shop.Buy%) kept one listener, so a second On replaced the first"
		)
		expect(report).never.toMatch("Seen,")
	end)
end)

describe("Packet 1.7 types", function()
	it("follow Packet's own read and write functions", function()
		local shim = Packet.Shim()
		local notes = {}
		expect(Packet.Convert(shim.Boolean1, notes)).toEqual({ Kind = "Array", Item = { Kind = "Bool" }, MaxLength = 8 })
		expect(Packet.Convert(shim.NumberU4, notes)).toEqual({
			Kind = "Array",
			Item = { Kind = "Int", Min = 0, Max = 15 },
			MaxLength = 2,
		})
		expect(Packet.Convert(shim.BooleanNumber, notes)).toEqual({
			Kind = "Struct",
			Fields = { Boolean = { Kind = "Bool" }, Number = { Kind = "Int", Min = 0, Max = 127 } },
			FieldOrder = { "Boolean", "Number" },
		})
		expect(Packet.Convert(shim.EnumItem, notes)).toEqual({ Kind = "EnumItem", EnumName = "KeyCode" })
		expect(Packet.Convert(shim.Region3, notes).FieldOrder).toEqual({ "Max", "Min" })
		expect(Packet.Convert(shim.StringLong, notes)).toEqual({ Kind = "String", MaxLength = 16384, Chosen = true })
		expect(Packet.Convert(shim.Static1, notes)).toEqual({ Kind = "Unknown", Unresolved = true })
		expect(Packet.Convert(shim.DateTime, notes)).toEqual({ Kind = "Unknown", Unresolved = true })
		local all = table.concat(notes, "\n")
		expect(all).toMatch("change it to the enum this field sends")
		expect(all).toMatch("spell the values with t.Literal")
		expect(all).toMatch("Packet.DateTime is not a Packet 1.7 type")
	end)

	it("keeps a packet's ResponseTimeout as the call's Timeout", function()
		local shim, recorder = Packet.Shim()
		local buy = shim("Buy", shim.NumberU16):Response(shim.Boolean8)
		buy.ResponseTimeout = 4
		buy.ResponseTimeoutValue = false
		local ir = Packet.Build(recorder, { Buy = buy }, {
			Name = "TimeoutPackets",
			Source = "TimeoutPackets.luau",
			Sources = { "Packets.Buy.OnServerInvoke = function(player, item) return true end" },
		})
		expect(ir.Members[1].Timeout).toBe(4)
		local output = Emit.Module(ir)
		expect(contains(output.Source, 'Buy = Net.Call(t.U16, t.Bool, { RateLimit = "Rpc", Timeout = 4 }),')).toBe(true)
		expect(contains(output.Report, "ResponseTimeoutValue has no equivalent")).toBe(true)
	end)

	it("keeps a packet's ResponseTimeout within Signet's (0, 60] seconds", function()
		local shim, recorder = Packet.Shim()
		local packets: { [string]: any } = {}
		for _, case in { { "Long", 120 }, { "Forever", math.huge }, { "Zero", 0 }, { "Negative", -5 }, { "Max", 60 } } do
			local packet = shim(case[1], shim.String):Response(shim.Boolean8)
			packet.ResponseTimeout = case[2]
			packets[case[1]] = packet
		end
		local ir = Packet.Build(recorder, packets, {
			Name = "TimeoutLimits",
			Source = "TimeoutLimits.luau",
			Sources = { "Packets.Long.OnClientInvoke = function(text) return true end" },
		})
		local byName: { [string]: any } = {}
		for _, member in ir.Members do
			byName[member.Name] = member
		end
		expect(Packet.TimeoutMax).toBe(Defaults.CallOptions.TimeoutMax)
		expect(byName.Long.Timeout).toBe(60)
		expect(byName.Forever.Timeout).toBe(60)
		expect(byName.Max.Timeout).toBe(60)
		expect(byName.Zero.Timeout).toBeNil()
		expect(byName.Negative.Timeout).toBeNil()
		expect(table.concat(byName.Long.Notes, "\n")).toMatch(
			"Packet waited 120 s for the response; Signet's Timeout is at most 60 s, so it became 60"
		)
		expect(table.concat(byName.Forever.Notes, "\n")).toMatch("Packet waited without a limit")
		expect(table.concat(byName.Zero.Notes, "\n")).toMatch("ResponseTimeout 0 is not a positive number of seconds")
		local output = Emit.Module(ir)
		expect(contains(output.Source, "Long = Net.CallClient(t.String(255), t.Bool, { Timeout = 60 }),")).toBe(true)
	end)

	it("runs a module with a require that returns the shim for Packet only", function()
		local shim = Packet.Shim()
		local env = Packet.Environment(shim, { string = string })
		local ReplicatedStorageProxy = env.game:GetService("ReplicatedStorage")
		expect(env.require(ReplicatedStorageProxy.Packages.Packet)).toBe(shim)
		expect(env.require(ReplicatedStorageProxy:WaitForChild("Packet"))).toBe(shim)
		expect(env.require(env.script.Parent.Weapons)).never.toBe(shim)
		expect(env.string).toBe(string)
	end)
end)

describe("Emit keys", function()
	it("quotes Luau keywords used as field names", function()
		expect(Emit.Expr({ Kind = "Struct", Fields = { ["end"] = { Kind = "U8" } }, FieldOrder = { "end" } }, "")).toBe(
			'{\n\t["end"] = t.U8,\n}'
		)
	end)
end)
