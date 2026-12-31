--!strict
-- Generates TypeScript declarations for a Luau definition used from roblox-ts.

local Faces = require("./Faces")
local Model = require("./Model")
local TypeText = require("./TypeText")

type Define = Model.Define
type Member = Model.Member
type Node = Model.Node
type TypeRef = Faces.TypeRef
type Param = Faces.Param
type Fn = Faces.Fn

local TsTypes = {}

local NAMED: { [string]: string } = {
	Player = "Player",
	Connection = "Signet.Connection",
	Group = "Signet.Group",
	GuardContext = "Signet.GuardContext",
	CallContext = "Signet.CallContext",
	InvokeOptions = "Signet.InvokeOptions",
}

local RESERVED: { [string]: true } = { Server = true, Client = true, Bundle = true, InstanceHandle = true }

local function pascal(path: string): string
	local out: { string } = {}
	for segment in string.gmatch(path, "[^%.]+") do
		local clean = string.gsub(segment, "[^%w_]", "")
		if clean ~= "" then
			table.insert(out, string.upper(string.sub(clean, 1, 1)) .. string.sub(clean, 2))
		end
	end
	local name = table.concat(out)
	if name == "" or string.match(name, "^%d") then
		name = "T" .. name
	end
	return name
end

type Renderer = {
	Lines: { string },
	Used: { [string]: boolean },
	Base: string,
	Cache: { [string]: string },
}

local function isSimple(text: string): boolean
	return not string.find(text, "\n", 1, true) and #text <= 48
end

local function payloadText(r: Renderer, node: Node, mode: TypeText.Mode, slot: string, indent: string): string
	if string.sub(slot, 1, 3) == "Arg" then
		return TypeText.Ts(node, mode, indent)
	end
	local key = slot .. "/" .. mode
	if r.Cache[key] then
		return r.Cache[key]
	end
	local text = TypeText.Ts(node, mode, "\t")
	local result: string
	if isSimple(text) then
		result = text
	else
		local suffix = if slot == "Data" or slot == "Value" then "" else slot
		local base = r.Base .. suffix .. (if mode == "In" then "Input" else "")
		local name = if RESERVED[base] then base .. "Data" else base
		local candidate, n = name, 1
		while r.Used[candidate] do
			n += 1
			candidate = name .. tostring(n)
		end
		r.Used[candidate] = true
		table.insert(r.Lines, `\texport type {candidate} = {text};`)
		result = candidate
	end
	r.Cache[key] = result
	return result
end

local refText: (r: Renderer, ref: TypeRef, indent: string, asReturn: boolean) -> string

local function paramsText(r: Renderer, params: { Param }, indent: string): string
	local parts: { string } = { "this: void" }
	for _, param in params do
		local ref = param.Type
		-- A sender can omit a t.None request in Invoke(). The receiver keeps the
		-- positional parameter.
		local optional = ref.Tag == "Optional"
			or (ref.Tag == "Payload" and ref.Mode == "In" and ref.Node.Kind == "None")
		local inner = if ref.Tag == "Optional" then ref.Inner else ref
		table.insert(parts, `{param.Name}{if optional then "?" else ""}: {refText(r, inner, indent, false)}`)
	end
	return "(" .. table.concat(parts, ", ") .. ")"
end

local function returnsText(r: Renderer, returns: { TypeRef }, indent: string): string
	if #returns == 0 then
		return "void"
	elseif #returns == 1 then
		return refText(r, returns[1], indent, true)
	end
	local parts: { string } = {}
	for _, ref in returns do
		table.insert(parts, refText(r, ref, indent, false))
	end
	return "LuaTuple<[" .. table.concat(parts, ", ") .. "]>"
end

local function fnText(r: Renderer, params: { Param }, returns: { TypeRef }, indent: string): string
	return paramsText(r, params, indent) .. " => " .. returnsText(r, returns, indent)
end

function refText(r: Renderer, ref: TypeRef, indent: string, asReturn: boolean): string
	if ref.Tag == "Named" then
		return NAMED[ref.Name] or ref.Name
	elseif ref.Tag == "Payload" then
		local text = payloadText(r, ref.Node, ref.Mode, ref.Slot, indent)
		-- A handler that can return nil can also finish without a return statement.
		if asReturn and ref.Slot == "Response" and ref.Mode == "In" and Faces.AdmitsNil(ref.Node) then
			return text .. " | void"
		end
		return text
	elseif ref.Tag == "Players" then
		return "ReadonlyArray<Player>"
	elseif ref.Tag == "Except" then
		return "Player | ReadonlyArray<Player>"
	elseif ref.Tag == "Predicate" then
		return "(this: void, player: Player) => boolean"
	elseif ref.Tag == "List" then
		return `ReadonlyArray<{refText(r, ref.Inner, indent, false)}>`
	elseif ref.Tag == "Optional" then
		return refText(r, ref.Inner, indent, asReturn) .. " | undefined"
	elseif ref.Tag == "Result" then
		return `Signet.CallResult<{refText(r, ref.Inner, indent, false)}>`
	elseif ref.Tag == "Callback" then
		local text = fnText(r, ref.Params, ref.Returns, indent)
		return if asReturn then "(" .. text .. ")" else text
	end
	return "boolean"
end

type Tree = { Order: { string }, Children: { [string]: Tree }, Lines: { [string]: string } }

local function newTree(): Tree
	return { Order = {}, Children = {}, Lines = {} }
end

local function insert(tree: Tree, segments: { string }, text: string)
	local node = tree
	for i, segment in segments do
		if i == #segments then
			if node.Lines[segment] == nil and node.Children[segment] == nil then
				table.insert(node.Order, segment)
			end
			node.Lines[segment] = text
		else
			local child = node.Children[segment]
			if child == nil then
				child = newTree()
				node.Children[segment] = child
				table.insert(node.Order, segment)
			end
			node = child
		end
	end
end

local function renderTree(tree: Tree, indent: string): string
	local inner = indent .. "\t"
	local lines: { string } = {}
	for _, name in tree.Order do
		local key = TypeText.TsKey(name)
		local leaf = tree.Lines[name]
		local value = if leaf then leaf else renderTree(tree.Children[name], inner)
		table.insert(lines, `{inner}readonly {key}: {value};`)
	end
	if #lines == 0 then
		return "{}"
	end
	return "{\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
end

local function faceText(r: Renderer, fns: { Fn }, indent: string): string
	local inner = indent .. "\t"
	local lines: { string } = {}
	for _, f in fns do
		table.insert(lines, `{inner}readonly {f.Name}: {fnText(r, f.Params, f.Returns, inner)};`)
	end
	return "{\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
end

export type Options = {
	Params: { [string]: { string } }?,
	ModuleName: string?,
	-- The declaration defaults to the define name made into a valid identifier.
	Identifier: string?,
}

--- Returns the full text of `<Module>.d.ts` for one define record.
function TsTypes.Generate(define: Define, options: Options?): string
	local params = if options and options.Params then options.Params else {}
	local identifier = if options and options.Identifier then options.Identifier else pascal(define.Name)
	local used: { [string]: boolean } = table.clone(RESERVED) :: any
	local lines: { string } = {}
	local server, client = newTree(), newTree()
	local members = table.clone(define.Members)
	table.sort(members, function(a: Member, b: Member): boolean
		return a.Path < b.Path
	end)
	for _, member in members do
		local face = Faces.Of(member, params[member.Name])
		local r: Renderer = { Lines = lines, Used = used, Base = pascal(member.Path), Cache = {} }
		local segments = Faces.Segments(member.Path)
		local depth = "\t" .. string.rep("\t", #segments)
		insert(server, segments, faceText(r, face.Server, depth))
		insert(client, segments, faceText(r, face.Client, depth))
	end
	local source = if options and options.ModuleName then ` ({options.ModuleName})` else ""
	local out: { string } = {
		`// Generated by \`signet types --ts\` from the Signet define "{define.Name}"{source}.`,
		"// Do not edit: run `signet types --ts` again after changing the define.",
		`// DefineHash {define.HashHex}`,
		'import type Signet from "@rbxts/signet";',
		"",
		`declare const {identifier}: {identifier}.Bundle;`,
		"",
		`declare namespace {identifier} \{`,
	}
	for _, line in lines do
		table.insert(out, line)
	end
	table.insert(out, "\texport interface Server " .. renderTree(server, "\t"))
	table.insert(out, "\texport interface Client " .. renderTree(client, "\t"))
	table.insert(out, "\texport interface Bundle {")
	table.insert(out, "\t\treadonly Server: Server;")
	table.insert(out, "\t\treadonly Client: Client;")
	table.insert(out, "\t}")
	table.insert(out, "}")
	table.insert(out, "")
	table.insert(out, `export = {identifier};`)
	table.insert(out, "")
	return table.concat(out, "\n")
end

return TsTypes
