--!strict
-- These cases check the Luau types the CLI prints for senders and receivers.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)
local LuauTypes = require(script.Parent.Cli.LuauTypes)
local TsTypes = require(script.Parent.Cli.TsTypes)
local TypeText = require(script.Parent.Cli.TypeText)
local Net = require(ReplicatedStorage.Packages.Signet) :: any

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local N, Member, Struct = Fixtures.N, Fixtures.Member, Fixtures.Struct

local function contains(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

local PARAMS = { Effect = { "name", "at" } }

describe("TypeText", function()
	it("renders receiver and sender value types", function()
		local node = Struct({
			id = N("U16"),
			tag = N("Optional", { Inner = N("Enum", { Values = { "a", "b" } }) }),
			parts = N("Array", { Item = N("Instance", { ClassName = "BasePart" }) }),
			["odd key"] = N("Bool"),
			more = N("Map", { Key = N("String"), Value = N("F32") }),
			pick = N("Variant", { Cases = { A = N("U8"), B = N("None") }, CaseOrder = { "A", "B" } }),
			res = N("Result", { Ok = N("U8"), Err = N("Enum", { Values = { "x" } }) }),
			any = N("Unknown"),
			model = N("Handle", { ClassName = "Model" }),
		})
		local out = TypeText.Luau(node, "Out")
		expect(contains(out, 'tag: ("a" | "b")?,')).toBe(true)
		expect(contains(out, "parts: { BasePart },")).toBe(true)
		expect(contains(out, '["odd key"]: boolean,')).toBe(true)
		expect(contains(out, "more: { [string]: number },")).toBe(true)
		expect(contains(out, '{ Type: "A", Value: number } | { Type: "B", Value: nil }')).toBe(true)
		expect(contains(out, '{ Ok: true, Value: number } | { Ok: false, Error: "x" }')).toBe(true)
		expect(contains(out, "any: unknown,")).toBe(true)
		expect(contains(out, "model: Handle<Model>,")).toBe(true)
		local sender = TypeText.Luau(node, "In")
		expect(contains(sender, "any: any,")).toBe(true)
		expect(contains(sender, "model: Model | InstanceHandle | Handle<Model>,")).toBe(true)
		local handles = N("Set", { Key = N("Handle", { ClassName = "Model" }) })
		expect(TypeText.Ts(handles, "In")).toBe("ReadonlySet<Model | InstanceHandle | Signet.Handle<Model>>")
		expect(TypeText.Ts(handles, "Out")).toBe("Set<Signet.Handle<Model>>")
		local keys = N("Map", { Key = handles.Key, Value = N("U8") })
		expect(TypeText.Ts(keys, "In")).toBe("ReadonlyMap<Model | InstanceHandle | Signet.Handle<Model>, number>")
		expect(TypeText.Ts(keys, "Out")).toBe("Map<Signet.Handle<Model>, number>")
		local mapped = TypeText.Luau(keys, "In")
		expect(contains(mapped, "{ [Model]: number }")).toBe(true)
		expect(contains(mapped, "{ [InstanceHandle]: number }")).toBe(true)
		expect(contains(mapped, "{ [Handle<Model>]: number }")).toBe(true)
		expect(TypeText.Luau(keys, "Out")).toBe("{ [Handle<Model>]: number }")
	end)

	it("renders a t.Refine as its inner schema, a converting codec of t as its value and a t.Wrap as any", function()
		local node = Struct({
			name = N("Wrap", { Inner = N("String"), Refine = "a name" }),
			color = N("Wrap", { Inner = N("U8") }),
			facing = Net.T.Rotation(),
			id = Net.T.Uuid,
		})
		expect(contains(TypeText.Luau(node, "Out"), "name: string,")).toBe(true)
		expect(contains(TypeText.Luau(node, "Out"), "color: any,")).toBe(true)
		expect(contains(TypeText.Luau(node, "In"), "facing: CFrame,")).toBe(true)
		expect(contains(TypeText.Luau(node, "Out"), "id: string,")).toBe(true)
		expect(contains(TypeText.Ts(node, "Out"), "facing: CFrame;")).toBe(true)
		expect(contains(TypeText.Ts(node, "In"), "readonly id: string;")).toBe(true)
		expect(contains(TypeText.Ts(node, "In"), "readonly name: string;")).toBe(true)
		expect(contains(TypeText.Ts(node, "Out"), "color: unknown;")).toBe(true)
	end)

	it("renders TypeScript with optional fields and readonly sender shapes", function()
		local node = Struct({
			id = N("U16"),
			tag = N("Optional", { Inner = N("String") }),
			list = N("Array", { Item = N("U8") }),
		})
		local out = TypeText.Ts(node, "Out")
		expect(contains(out, "tag?: string;")).toBe(true)
		expect(contains(out, "list: Array<number>;")).toBe(true)
		local sender = TypeText.Ts(node, "In")
		expect(contains(sender, "readonly id: number;")).toBe(true)
		expect(contains(sender, "readonly list: ReadonlyArray<number>;")).toBe(true)
	end)

	it("renders a t.Ticket as Signet.Ticket in TypeScript and any on the old solver", function()
		local node = Struct({ ticket = N("Ticket", { Scope = "Offer" }) })
		expect(contains(TypeText.Ts(node, "Out"), "ticket: Signet.Ticket;")).toBe(true)
		expect(contains(TypeText.Ts(node, "In"), "readonly ticket: Signet.Ticket;")).toBe(true)
		expect(contains(TypeText.Luau(node, "Out"), "ticket: any,")).toBe(true)
	end)
end)

describe("LuauTypes.Generate", function()
	local text =
		LuauTypes.Generate(Fixtures.Combat(), { Params = PARAMS, ModuleName = "ReplicatedStorage.Shared.Net.Combat" })

	it("exports DefineHash and the bundle types", function()
		expect(LuauTypes.ReadHash(text)).toBe("0123456789abcdef")
		expect(contains(text, "export type Bundle = { Server: Server, Client: Client }")).toBe(true)
		expect(contains(text, "--!strict")).toBe(true)
	end)

	it("points users at the public guide, never at the private plan", function()
		expect(contains(text, "docs/guide/cli.md")).toBe(true)
		expect(contains(text, "PLAN")).toBe(false)
	end)

	it("projects each member onto its realm faces", function()
		expect(contains(text, "On: (callback: (player: Player, data: Hit) -> ()) -> Connection,")).toBe(true)
		expect(
			contains(
				text,
				"Guard: (guard: (player: Player, data: Hit, context: GuardContext) -> boolean) -> Connection,"
			)
		).toBe(true)
		expect(contains(text, "Fire: (data: Hit) -> (),")).toBe(true)
		expect(contains(text, "FireAll: (data: { number }) -> (),")).toBe(true)
		expect(contains(text, "Wait: () -> { number },")).toBe(true)
	end)

	it("keeps tuple signature names on every face", function()
		expect(contains(text, "Fire: (player: Player, name: string, at: Vector3) -> (),")).toBe(true)
		expect(contains(text, "On: (callback: (name: string, at: Vector3) -> ()) -> Connection,")).toBe(true)
		expect(contains(text, "Wait: () -> (string, Vector3),")).toBe(true)
	end)

	it("falls back to arg1..argN without names", function()
		local plain = LuauTypes.Generate(Fixtures.Combat(), {})
		expect(contains(plain, "FireAll: (arg1: string, arg2: Vector3) -> (),")).toBe(true)
	end)

	it("nests namespaces and types calls", function()
		expect(contains(text, "\tAbility: {\n\t\tCast: {")).toBe(true)
		expect(
			contains(
				text,
				"Handle: (handler: (player: Player, request: AbilityCastRequest, call: CallContext) -> boolean) -> Connection,"
			)
		).toBe(true)
		expect(contains(text, "Invoke: (request: AbilityCastRequest, options: InvokeOptions?) -> boolean,")).toBe(true)
		expect(contains(text, "Try: (request: AbilityCastRequest, options: InvokeOptions?) -> CallResult<boolean>,")).toBe(
			true
		)
	end)

	it("names payload aliases after their path", function()
		expect(contains(text, "export type Hit = {")).toBe(true)
		expect(contains(text, "export type AbilityCastRequest = {")).toBe(true)
	end)

	it("covers values, duplex and server-to-client calls", function()
		local define = Fixtures.Define("State", {
			Member({ Path = "Round", Kind = "Value", S2C = true, Schema = N("U8") }),
			Member({ Path = "Ping", Kind = "Duplex", C2S = true, S2C = true, Schema = N("F64") }),
			Member({
				Path = "Confirm",
				Kind = "CallClient",
				S2C = true,
				RequestSchema = N("String"),
				ResponseSchema = N("Bool"),
			}),
			Member({ Path = "Ready", Kind = "ToServer", C2S = true, Schema = N("None") }),
		})
		local out = LuauTypes.Generate(define, {})
		expect(contains(out, "SetForGroup: (group: Group, value: number) -> (),")).toBe(true)
		expect(contains(out, "Observe: (callback: (value: number, previous: number?) -> ()) -> Connection,")).toBe(true)
		expect(contains(out, "Fire: (player: Player, data: number) -> (),")).toBe(true)
		expect(contains(out, "On: (callback: (player: Player, data: number) -> ()) -> Connection,")).toBe(true)
		expect(contains(out, "Invoke: (player: Player, request: string, options: InvokeOptions?) -> boolean,")).toBe(
			true
		)
		expect(contains(out, "Handle: (handler: (request: string, call: CallContext) -> boolean) -> Connection,")).toBe(
			true
		)
		expect(contains(out, "Fire: () -> (),")).toBe(true)
		expect(contains(out, "On: (callback: (player: Player) -> ()) -> Connection,")).toBe(true)
	end)

	it("is deterministic and compiles", function()
		expect(
			LuauTypes.Generate(
				Fixtures.Combat(),
				{ Params = PARAMS, ModuleName = "ReplicatedStorage.Shared.Net.Combat" }
			)
		).toBe(text)
		local loader = Fixtures.Loadstring()
		local chunk: (() -> any)? = if loader then loader(text) else nil
		-- Lune always provides loadstring, but some Studio contexts disable it.
		if chunk then
			local module: any = chunk()
			expect(module.DefineHash).toBe("0123456789abcdef")
		end
	end)
end)

describe("TsTypes.Generate", function()
	local text = TsTypes.Generate(Fixtures.Combat(), { Params = PARAMS })

	it("declares the bundle with dot-call faces", function()
		expect(contains(text, 'import type Signet from "@rbxts/signet";')).toBe(true)
		expect(contains(text, "declare const Combat: Combat.Bundle;")).toBe(true)
		expect(contains(text, "export = Combat;")).toBe(true)
		expect(
			contains(
				text,
				"readonly On: (this: void, callback: (this: void, player: Player, data: Hit) => void) => Signet.Connection;"
			)
		).toBe(true)
		expect(contains(text, "readonly Fire: (this: void, data: HitInput) => void;")).toBe(true)
	end)

	it("keeps tuple names and returns LuaTuple from Wait", function()
		expect(contains(text, "readonly Fire: (this: void, player: Player, name: string, at: Vector3) => void;")).toBe(
			true
		)
		expect(contains(text, "readonly Wait: (this: void) => LuaTuple<[string, Vector3]>;")).toBe(true)
	end)

	it("makes a t.None request optional for the sender only", function()
		local define = Fixtures.Define("Shop", {
			Member({
				Path = "Catalog",
				Kind = "Call",
				C2S = true,
				RequestSchema = N("None"),
				ResponseSchema = N("Optional", { Inner = N("U32") }),
			}),
		})
		local out = TsTypes.Generate(define, {})
		expect(
			contains(
				out,
				"readonly Invoke: (this: void, request?: undefined, options?: Signet.InvokeOptions) => number | undefined;"
			)
		).toBe(true)
		expect(
			contains(
				out,
				"(this: void, player: Player, request: undefined, call: Signet.CallContext) => number | undefined | void"
			)
		).toBe(true)
	end)
end)

describe("a Delta = true map's verbs", function()
	it("types PatchFor and PatchForGroup with Patch, and Observe's previous value and changed keys", function()
		local define = Fixtures.Define("State", {
			Member({
				Path = "Bag",
				Kind = "Value",
				S2C = true,
				Schema = N("Map", { Key = N("U8"), Value = N("U8"), MaxLength = 8 }),
				Options = { Delivery = "Reliable", Delta = true },
			}),
		})
		local luau = LuauTypes.Generate(define, {})
		for _, line in
			{
				"Patch: (changes: { [number]: number }, removed: { unknown }?) -> (),",
				"PatchFor: (player: Player, changes: { [number]: number }, removed: { unknown }?) -> (),",
				"PatchForGroup: (group: Group, changes: { [number]: number }, removed: { unknown }?) -> (),",
				"Observe: (callback: (value: { [number]: number }, previous: { [number]: number }?, changed: { number }?) -> ())",
			}
		do
			expect(contains(luau, line)).toBe(true)
		end
		local ts = TsTypes.Generate(define, {})
		local changes = "changes: ReadonlyMap<number, number>, removed?: ReadonlyArray<unknown>) => void;"
		for _, line in
			{
				`readonly Patch: (this: void, {changes}`,
				`readonly PatchFor: (this: void, player: Player, {changes}`,
				`readonly PatchForGroup: (this: void, group: Signet.Group, {changes}`,
				"previous?: Map<number, number>, changed?: ReadonlyArray<number>) => void",
			}
		do
			expect(contains(ts, line)).toBe(true)
		end
	end)
end)

describe("generated call handlers", function()
	it("return the Connection that Handle gives, on both sides and in both languages", function()
		local members = {}
		for _, kind in { "Call", "CallClient" } do
			table.insert(
				members,
				Member({
					Path = kind .. "Example",
					Kind = kind,
					C2S = kind == "Call",
					S2C = kind == "CallClient",
					RequestSchema = N("String"),
					ResponseSchema = N("Bool"),
				})
			)
		end
		local model = Fixtures.Define("HandlerConnections", members)
		local luau, ts = LuauTypes.Generate(model, {}), TsTypes.Generate(model, {})
		local _, inLuau = string.gsub(luau, "Handle: [^\n]+%-> Connection,", "")
		local _, inTs = string.gsub(ts, "Handle: [^\n]+=> Signet%.Connection;", "")
		expect({ inLuau, inTs }).toEqual({ 2, 2 })
	end)
end)
