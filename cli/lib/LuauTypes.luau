--!strict
-- Generates concrete Luau face and payload types for one definition.

local Faces = require("./Faces")
local Model = require("./Model")
local TypeText = require("./TypeText")

type Define = Model.Define
type Member = Model.Member
type Node = Model.Node
type TypeRef = Faces.TypeRef
type Param = Faces.Param
type Fn = Faces.Fn

local LuauTypes = {}

local PRELUDE = [[
export type Connection = {
	Disconnect: (self: any) -> (),
	Destroy: (self: any) -> (),
	Connected: boolean,
}
export type Group = {
	Name: string,
	Add: (self: any, player: Player) -> (),
	Remove: (self: any, player: Player) -> (),
	Has: (self: any, player: Player) -> boolean,
	Players: (self: any) -> { Player },
	Clear: (self: any) -> (),
	Destroy: (self: any) -> (),
}
export type GuardContext = { Event: string, Now: number, LastAccepted: number }
export type CallContext = { Deadline: number, Cancelled: boolean, Key: string? }
export type CancelToken = { Cancel: (self: any) -> (), Cancelled: boolean }
export type InvokeOptions = { Timeout: number?, Cancel: CancelToken?, Key: string? }
export type CallError =
	"Timeout"
	| "RateLimited"
	| "Busy"
	| "Rejected"
	| "NoHandler"
	| "HandlerError"
	| "Disconnected"
	| "BadResponse"
	| "Cancelled"
export type CallResult<R> = { Ok: true, Value: R } | { Ok: false, Error: CallError }
export type Handle<T> = { Get: (self: any) -> T?, Wait: (self: any, timeout: number?) -> T? }
]]

-- Names that the prelude and the bundle use. No alias may take one.
local RESERVED: { [string]: true } = {
	Connection = true,
	Group = true,
	GuardContext = true,
	CallContext = true,
	CancelToken = true,
	InvokeOptions = true,
	CallError = true,
	CallResult = true,
	Handle = true,
	InstanceHandle = true,
	Server = true,
	Client = true,
	Bundle = true,
}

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

local function isSimple(text: string): boolean
	return not string.find(text, "\n", 1, true) and #text <= 48
end

type Aliases = {
	Lines: { string },
	Used: { [string]: boolean },
}

-- Allocates a unique alias name based on `base`.
local function aliasName(aliases: Aliases, base: string): string
	local name = if RESERVED[base] then base .. "Data" else base
	local candidate, n = name, 1
	while aliases.Used[candidate] do
		n += 1
		candidate = name .. tostring(n)
	end
	aliases.Used[candidate] = true
	return candidate
end

type Renderer = {
	Aliases: Aliases,
	Member: Member,
	Base: string,
	Cache: { [string]: string }, -- alias or inline text by slot and mode
}

local function payloadText(r: Renderer, node: Node, mode: TypeText.Mode, slot: string, indent: string): string
	if string.sub(slot, 1, 3) == "Arg" then
		return TypeText.Luau(node, mode, indent)
	end
	local key = slot .. "/" .. mode
	local cached = r.Cache[key]
	if cached then
		return cached
	end
	local text = TypeText.Luau(node, mode, "")
	local result: string
	if isSimple(text) then
		result = text
	elseif mode == "In" and TypeText.Luau(node, "Out", "") == text then
		-- The sender and receiver types match, so they can share the alias.
		result = payloadText(r, node, "Out", slot, indent)
	else
		local suffix = if slot == "Data" or slot == "Value" then "" else slot
		local name = aliasName(r.Aliases, r.Base .. suffix .. (if mode == "In" then "Input" else ""))
		table.insert(r.Aliases.Lines, `export type {name} = {text}`)
		result = name
	end
	r.Cache[key] = result
	return result
end

local refText: (r: Renderer, ref: TypeRef, indent: string) -> string

local function returnsText(r: Renderer, returns: { TypeRef }, indent: string): string
	if #returns == 0 then
		return "()"
	end
	local parts: { string } = {}
	for _, ref in returns do
		table.insert(parts, refText(r, ref, indent))
	end
	if #parts == 1 then
		local only = parts[1]
		return if string.find(only, "->", 1, true) or string.find(only, "|", 1, true) then `({only})` else only
	end
	return "(" .. table.concat(parts, ", ") .. ")"
end

local function fnText(r: Renderer, params: { Param }, returns: { TypeRef }, indent: string): string
	local parts: { string } = {}
	for _, param in params do
		table.insert(parts, `{param.Name}: {refText(r, param.Type, indent)}`)
	end
	return "(" .. table.concat(parts, ", ") .. ") -> " .. returnsText(r, returns, indent)
end

function refText(r: Renderer, ref: TypeRef, indent: string): string
	local tag = ref.Tag
	if ref.Tag == "Named" then
		return ref.Name
	elseif ref.Tag == "Payload" then
		return payloadText(r, ref.Node, ref.Mode, ref.Slot, indent)
	elseif tag == "Players" then
		return "{ Player }"
	elseif tag == "Except" then
		return "Player | { Player }"
	elseif tag == "Predicate" then
		return "(player: Player) -> boolean"
	elseif ref.Tag == "List" then
		local item = refText(r, ref.Inner, indent)
		if ref.Inner.Tag == "Payload" then
			return TypeText.Luau(ref.Inner.Node, ref.Inner.Mode, indent, item)
		end
		return `\{ {item} }`
	elseif ref.Tag == "Optional" then
		local inner = refText(r, ref.Inner, indent)
		return if string.find(inner, "[|>]") then `({inner})?` else inner .. "?"
	elseif ref.Tag == "Result" then
		return `CallResult<{refText(r, ref.Inner, indent)}>`
	elseif ref.Tag == "Callback" then
		return fnText(r, ref.Params, ref.Returns, indent)
	end
	return "boolean"
end

local function fieldFn(r: Renderer, f: Fn, indent: string): string
	return fnText(r, f.Params, f.Returns, indent)
end

type Tree = { Order: { string }, Children: { [string]: Tree }, Lines: { [string]: string } }

local function newTree(): Tree
	return { Order = {}, Children = {}, Lines = {} }
end

local function insert(tree: Tree, segments: { string }, faceText: string)
	local node = tree
	for i, segment in segments do
		if i == #segments then
			if node.Lines[segment] == nil and node.Children[segment] == nil then
				table.insert(node.Order, segment)
			end
			node.Lines[segment] = faceText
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
		local key = TypeText.LuauKey(name)
		local leaf = tree.Lines[name]
		if leaf then
			table.insert(lines, `{inner}{key}: {leaf},`)
		else
			table.insert(lines, `{inner}{key}: {renderTree(tree.Children[name], inner)},`)
		end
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
		table.insert(lines, `{inner}{f.Name}: {fieldFn(r, f, inner)},`)
	end
	return "{\n" .. table.concat(lines, "\n") .. "\n" .. indent .. "}"
end

export type Options = {
	-- Tuple parameter names by the member's leaf name, as Scan.SignatureParams returns
	-- them.
	Params: { [string]: { string } }?,
	-- The define module's instance path, shown in the header.
	ModuleName: string?,
	-- The name by which the define module requires this file, "<Define>.types" by
	-- default.
	FileStem: string?,
}

--- Returns the full source of `<Define>.types.luau` for one define record.
function LuauTypes.Generate(define: Define, options: Options?): string
	local params = if options and options.Params then options.Params else {}
	local aliases: Aliases = { Lines = {}, Used = table.clone(RESERVED) :: any }
	local server, client = newTree(), newTree()
	local members = table.clone(define.Members)
	table.sort(members, function(a: Member, b: Member): boolean
		return a.Path < b.Path
	end)
	for _, member in members do
		local face = Faces.Of(member, params[member.Name])
		local r: Renderer = { Aliases = aliases, Member = member, Base = pascal(member.Path), Cache = {} }
		local segments = Faces.Segments(member.Path)
		local depth = string.rep("\t", #segments)
		insert(server, segments, faceText(r, face.Server, depth))
		insert(client, segments, faceText(r, face.Client, depth))
	end

	local stem = if options and options.FileStem then options.FileStem else define.Name .. ".types"
	local source = if options and options.ModuleName then ` ({options.ModuleName})` else ""
	local out: { string } = {
		"--!strict",
		`-- Generated by \`signet types --luau\` from the Signet define "{define.Name}"{source}.`,
		"-- Do not edit: run `signet types --luau` again after changing the define. `signet check` fails CI when",
		"-- DefineHash no longer matches, and Net.Define warns TYPES_STALE in Studio.",
		"--",
		"-- Static aliases for both type solvers and no solver budget (see docs/guide/cli.md). In the define module:",
		`--     local Types = require(script.Parent["{stem}"])`,
		`--     return Net.Define("{define.Name}", \{ ... }, \{ Types = Types }) :: Types.Bundle`,
		"",
		PRELUDE,
	}
	if #aliases.Lines > 0 then
		table.insert(out, "-- Payloads (receiver form; an *Input alias is the sender form where it differs)")
		for _, line in aliases.Lines do
			table.insert(out, line)
		end
		table.insert(out, "")
	end
	table.insert(out, "export type Server = " .. renderTree(server, ""))
	table.insert(out, "export type Client = " .. renderTree(client, ""))
	table.insert(out, "export type Bundle = { Server: Server, Client: Client }")
	table.insert(out, "")
	table.insert(out, "return {")
	table.insert(out, `\tDefineHash = "{define.HashHex}",`)
	table.insert(out, "}")
	table.insert(out, "")
	return table.concat(out, "\n")
end

--- Returns the generated file's DefineHash, or nil if absent.
function LuauTypes.ReadHash(text: string): string?
	return string.match(text, 'DefineHash%s*=%s*"(%x+)"')
end

return LuauTypes
