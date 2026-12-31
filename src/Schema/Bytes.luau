--!strict
-- Encodes and decodes standalone schema values. A format byte and 32 bits of the
-- schema's layout digest identify the body before decoding.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Raise = require(script.Parent.Parent.Core.Raise)
local Node = require(script.Parent.Node)
local Compile = require(script.Parent.Compile)
local Layout = require(script.Parent.Layout)
local Writer = require(script.Parent.Parent.Codec.Writer)
local Reader = require(script.Parent.Parent.Codec.Reader)

type SchemaNode = Shapes.SchemaNode
type Entry = { Codec: Shapes.CompiledCodec, Digest: number, Custom: boolean }

local Bytes = {}

-- A body layout change needs a new format version and a decoder for older entries.
Bytes.Format = 1
local HEADER = 5

-- Only a remote call can carry these kinds.
local INSTANCE = "bytes cannot hold an Instance (only a remote call carries one)"
local REFUSED: { [string]: string } = {
	Instance = INSTANCE,
	Player = INSTANCE,
	AnyInstance = INSTANCE,
	Ref = INSTANCE,
	Handle = INSTANCE,
	Ticket = "a ticket holds for one send on the server that issued it",
	Timestamp = "it is relative to when a packet arrives (store a t.F64 or a t.DateTime)",
}

local STATUS_NAME: { [number]: string } = {}
for name, code in Const.Status :: any do
	STATUS_NAME[code] = name
end

-- Each plan references its node. Weak keys alone would keep both alive, so entries are
-- weak too.
local entries: { [SchemaNode]: Entry } = setmetatable({}, { __mode = "kv" }) :: any
local NO_REFS: { any } = table.freeze({}) :: any
-- Remove each object from the pool while on loan so closing a suspended caller leaves
-- no busy flag or buffer behind. Keep at most 4096 bytes of stream capacity.
local KEEP = 4096
local CEILING = Writer.GenericCeiling
local EMPTY = buffer.create(0)
local scratch: Shapes.Stream? = nil
local spare: Shapes.Reader? = nil

local function entryOf(schema: any, verb: string): Entry
	local node = Node.Normalize(schema, `Net.{verb}`)
	local entry = entries[node]
	if entry ~= nil then
		return entry
	end
	local custom = false
	Node.Walk(node, function(n: SchemaNode, path: string)
		if n.Kind == "Custom" then
			custom = true -- private buffer visible to the game's writer
		end
		local why = REFUSED[n.Kind]
		if why ~= nil then
			local at = if path == ""
				then "data"
				elseif string.sub(path, 1, 1) == "[" then `data{path}`
				else `data.{path}`
			Raise.User(`{Const.Prefix}Net.{verb}: {at} is a t.{n.Kind}: {why}`)
		end
	end)
	entry = {
		Codec = Compile.Payload(node, { Direction = "S2C", Path = `Net.{verb}` } :: any),
		Digest = Layout.Digest(node),
		Custom = custom,
	}
	entries[node] = entry
	return entry
end

function Bytes.Encode(schema: any, value: any): buffer
	local entry = entryOf(schema, "Encode")
	local codec = entry.Codec
	local s: Shapes.Stream
	if not entry.Custom and scratch ~= nil then
		s = scratch
		scratch = nil
		s.N, s.RefN, s.Heap, s.GenericLeft = 0, 0, 0, CEILING
	else
		s = Writer.NewStream()
	end
	local ok, b, c, status = pcall(codec.Encode, s, s.Buf, 0, value)
	if not entry.Custom and s.Cap <= KEEP then
		scratch = s
	end
	if not ok or status ~= nil or type(c) ~= "number" then
		local explained, text = pcall(codec.Explain, value)
		local reason = if explained and type(text) == "string"
			then text
			elseif not ok and type(b) == "string" then b
			else "the value could not be encoded"
		Raise.User(`{Const.Prefix}Net.Encode: {reason}`)
	end
	local out = buffer.create(HEADER + c)
	buffer.writeu8(out, 0, Bytes.Format)
	buffer.writeu32(out, 1, entry.Digest)
	buffer.copy(out, HEADER, b, 0, c)
	return out
end

local function refused(why: string): any
	return { Ok = false, Error = why }
end

local function hex(n: number): string
	return string.format("%08x", n)
end

function Bytes.Decode(schema: any, bytes: any): any
	local entry = entryOf(schema, "Decode")
	if type(bytes) ~= "buffer" then
		Raise.User(`{Const.Prefix}Net.Decode: expected a buffer, got {typeof(bytes)}`)
	end
	local n = buffer.len(bytes)
	if n < HEADER then
		return refused(`{n} bytes are too few: Signet's bytes start with a {HEADER}-byte header`)
	end
	local format = buffer.readu8(bytes, 0)
	if format ~= Bytes.Format then
		return refused(`the bytes are format {format}; this Signet reads format {Bytes.Format}`)
	end
	local digest = buffer.readu32(bytes, 1)
	if digest ~= entry.Digest then
		return refused(`another schema wrote the bytes (digest {hex(digest)}; this schema's is {hex(entry.Digest)})`)
	end
	local r = spare or Reader.New(false)
	spare = nil
	Reader.Reset(r, bytes, HEADER, n, NO_REFS, 0, "S2C")
	r.GenericLeft = CEILING
	local out = {}
	local ok, status, c = pcall(entry.Codec.Decode, r, HEADER, out, 1)
	local failStatus, failPath = r.FailStatus, r.FailPath
	r.Buf, r.FailPath = EMPTY, nil
	spare = r
	if not ok then
		return refused(`the bytes do not decode: {status}`)
	end
	if status == 0 and failStatus ~= 0 then
		status = failStatus
	end
	if status ~= 0 then
		local at = if failPath ~= nil then ` at {failPath}` else ""
		return refused(`the bytes do not decode as this schema ({STATUS_NAME[status] or status}{at})`)
	elseif c ~= n then
		return refused(`{n - c} bytes are left after the value`)
	end
	return { Ok = true, Value = out[1] }
end

return Bytes
