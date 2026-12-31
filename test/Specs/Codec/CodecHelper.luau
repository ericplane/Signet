--!nonstrict
-- Codec specs encode one body and decode it with a fresh reader.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Node = require(Signet.Schema.Node)
local Compile = require(Signet.Schema.Compile)
local T = require(Signet.Schema.T)
local Writer = require(Signet.Codec.Writer)
local Reader = require(Signet.Codec.Reader)

local Helper = {}

Helper.T = T
Helper.Const = Const
Helper.Status = Const.Status
Helper.Node = Node
Helper.Compile = Compile
Helper.Writer = Writer
Helper.Reader = Reader
Helper.Signet = Signet

function Helper.Codec(schema: any, direction: string?, path: string?): any
	local node = Node.Normalize(schema, path or "Test.X")
	return Compile.Payload(node, { Direction = direction or "S2C", Path = path or "Test.X" })
end

function Helper.Args(schemas: { any }, direction: string?, names: { string }?): any
	local nodes = {}
	for i, schema in schemas do
		nodes[i] = Node.Normalize(schema, `Test.X[{i}]`)
	end
	return Compile.Args(nodes, { Direction = direction or "S2C", Path = "Test.X", ArgNames = names } :: any)
end

--- Encodes one body and returns the bytes, references, status and stream. An exception
--- gives status "throw".
function Helper.Encode(codec: any, ...: any): (buffer?, { any }, any, any)
	local s = Writer.NewStream(16)
	local args = table.pack(...)
	local ok, b, c, st = pcall(codec.Encode, s, s.Buf, 0, table.unpack(args, 1, args.n))
	if not ok then
		return nil, {}, "throw", s
	end
	if st then
		return nil, {}, st, s
	end
	local out = buffer.create(c)
	buffer.copy(out, 0, b, 0, c)
	local refs = table.create(s.RefN)
	for i = 1, s.RefN do
		refs[i] = s.Refs[i]
	end
	return out, refs, nil, s
end

--- Decodes one body and returns the status, cursor, table of values and reader.
function Helper.Decode(codec: any, bytes: buffer, refs: { any }?, options: any?): (number, number, { any }, any)
	local r = Reader.New(options and options.Interpreted)
	local list = refs or {}
	local count = if options and options.RefCount then options.RefCount else #list
	Reader.Reset(r, bytes, 0, buffer.len(bytes), list, count, (options and options.Direction) or codec.Direction)
	if options then
		if options.Skip then
			r.Skip = true
		end
		if options.ServerTime then
			r.ServerTime = options.ServerTime
		end
		if options.MaxRewind then
			r.MaxRewind = options.MaxRewind
		end
		if options.Host then
			r.Host = options.Host
			r.Sender = options.Sender
		end
		if options.GenericLeft then
			r.GenericLeft = options.GenericLeft
		end
	end
	local out = {}
	local ok, st, c = pcall(codec.Decode, r, 0, out, 1)
	if not ok then
		error("decode threw: " .. tostring(st))
	end
	return st, c, out, r
end

--- Returns the decoded value and encoded bytes. Raises an error if either step fails or
--- the reader leaves bytes unread.
function Helper.RoundTrip(codec: any, value: any): (any, buffer?)
	local bytes, refs, st = Helper.Encode(codec, value)
	if st ~= nil then
		error(`encode failed with {tostring(st)}: {tostring(codec.Explain(value))}`)
	end
	local status, c, out = Helper.Decode(codec, bytes :: buffer, refs)
	if status ~= 0 then
		error(`decode failed with status {status}`)
	end
	if c ~= buffer.len(bytes :: buffer) then
		error(`decode consumed {c} of {buffer.len(bytes :: buffer)} bytes`)
	end
	return out[1], bytes
end

function Helper.Hex(b: buffer): string
	local parts = table.create(buffer.len(b))
	for i = 0, buffer.len(b) - 1 do
		parts[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(parts, " ")
end

function Helper.Bytes(hex: string): buffer
	local list = {}
	for byte in string.gmatch(hex, "%x%x") do
		table.insert(list, tonumber(byte, 16))
	end
	local b = buffer.create(#list)
	for i, v in list do
		buffer.writeu8(b, i - 1, v)
	end
	return b
end

function Helper.F32(x: number): number
	local b = buffer.create(4)
	buffer.writef32(b, 0, x)
	return buffer.readf32(b, 0)
end

--- Compares plain tables recursively and vectors by component.
function Helper.DeepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= type(b) then
		return false
	end
	if type(a) == "number" then
		return a ~= a and b ~= b
	end
	if type(a) == "buffer" then
		return buffer.len(a) == buffer.len(b) and buffer.tostring(a) == buffer.tostring(b)
	end
	if type(a) ~= "table" then
		return false
	end
	for k, v in a do
		if not Helper.DeepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

return Helper
