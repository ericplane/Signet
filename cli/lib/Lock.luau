--!strict
-- Builds lockfile entries from registered definitions and their wire layouts.

local Json = require("./Json")
local Model = require("./Model")

type Node = Model.Node
type Member = Model.Member
type Define = Model.Define
type Codec = Model.Codec
type Internals = Model.Internals
type LockEntry = Model.LockEntry
type LockFile = Model.LockFile

local Lock = {}

local function tupleText(nodes: { Node }, internals: Internals): string
	local parts: { string } = {}
	for _, node in nodes do
		table.insert(parts, internals.Canon.Text(node))
	end
	return "(" .. table.concat(parts, ",") .. ")"
end

--- Returns the member's canonical schema text with the response after the request for
--- calls.
function Lock.SchemaText(member: Member, internals: Internals): string
	local kind = member.Kind
	if kind == "Call" or kind == "CallClient" then
		local request = if member.Tuple and member.Args
			then tupleText(member.Args, internals)
			else internals.Canon.Text(assert(member.RequestSchema, "call without a request schema"))
		local response = internals.Canon.Text(assert(member.ResponseSchema, "call without a response schema"))
		return request .. "->" .. response
	end
	if member.Tuple and member.Args then
		return tupleText(member.Args, internals)
	end
	return internals.Canon.Text(assert(member.Schema, "event without a payload schema"))
end

--- Lists every compiled codec for the member in a fixed order.
function Lock.Codecs(member: Member): { Codec }
	local list: { Codec } = {}
	for _, group in { member.Payload, member.Request, member.Response } do
		if group then
			if group.C2S then
				table.insert(list, group.C2S)
			end
			if group.S2C then
				table.insert(list, group.S2C)
			end
		end
	end
	return list
end

--- Returns a record's worst-case datagram bytes, with two bytes for the id as in
--- Net.Define and Schema/Compile.DatagramCost, because Hot cannot guarantee a one-byte
--- id.
function Lock.DatagramCost(codec: Codec, lane: "U" | "V", internals: Internals): number
	local cost = internals.DatagramCost
	if cost then
		return cost(codec, 2, lane)
	end
	-- A fake may lack DatagramCost. The sum is then two id bytes, MaxSize and
	-- RefReserve per reference. Lane V adds lenRefs, and a count byte when there are
	-- references.
	local size = codec.Size
	local maxSize = size.MaxSize or math.huge
	local bytes = 2 + maxSize + internals.Wire.RefReserve * size.Refs
	if lane == "V" then
		local lenRefs = if maxSize < 128 then 1 elseif maxSize < 16384 then 2 else 3
		bytes += lenRefs + (if size.Refs > 0 then 1 else 0)
	end
	return bytes
end

function Lock.DatagramFit(member: Member, internals: Internals): boolean?
	local delivery = member.Options.Delivery
	if delivery ~= "Unreliable" and delivery ~= "Latest" and delivery ~= "Unordered" then
		return nil
	end
	local wire = internals.Wire
	local payload = member.Payload
	local unordered = delivery == "Unordered"
	local room = wire.DatagramCheckU - (if unordered then 4 else 0)
	if payload.C2S and Lock.DatagramCost(payload.C2S, "U", internals) > room then
		return false
	end
	if payload.S2C then
		if Lock.DatagramCost(payload.S2C, "U", internals) > room then
			return false
		end
		if not unordered and Lock.DatagramCost(payload.S2C, "V", internals) > wire.DatagramCheckV then
			return false
		end
	end
	return true
end

local function rateText(member: Member): string?
	local options = member.Options
	if options.RateLimit == nil then
		return nil
	end
	if options.RatePreset then
		return options.RatePreset
	end
	local limit = options.RateLimit :: { PerSecond: number, Burst: number }
	return `{Lock.Number(limit.PerSecond)}/{Lock.Number(limit.Burst)}`
end

--- Formats numbers the same way everywhere: plain digits for integers, "%.17g" for
--- fractions.
function Lock.Number(n: number): string
	if n % 1 == 0 and math.abs(n) < 2 ^ 53 then
		return string.format("%d", n)
	end
	return string.format("%.17g", n)
end

function Lock.Entry(define: Define, member: Member, internals: Internals): LockEntry
	local minBytes = math.huge
	local maxBytes: number? = 0
	local refs, retained = 0, 0
	local codecs = Lock.Codecs(member)
	if #codecs == 0 then
		error(`Signet: {member.FullName} has no compiled codec`, 0)
	end
	for _, codec in codecs do
		local size = codec.Size
		minBytes = math.min(minBytes, size.MinSize)
		if size.MaxSize == nil then
			maxBytes = nil
		elseif maxBytes ~= nil then
			maxBytes = math.max(maxBytes, size.MaxSize)
		end
		refs = math.max(refs, size.Refs)
		retained = math.max(retained, size.MaxRetained)
	end
	return {
		Path = member.Path,
		Kind = member.Kind,
		C2S = if member.C2SIndex then member.C2SIndex - 1 else nil,
		S2C = if member.S2CIndex then member.S2CIndex - 1 else nil,
		Delivery = member.Options.Delivery,
		Schema = Lock.SchemaText(member, internals),
		MinBytes = minBytes,
		MaxBytes = maxBytes,
		Refs = refs,
		MaxRetained = retained,
		DatagramFit = Lock.DatagramFit(member, internals),
		RateLimit = rateText(member),
		Audience = define.Audience,
	}
end

--- Builds the lockfile from one realm's define records. Duplicate define names raise an
--- error.
function Lock.Build(defines: { Define }, internals: Internals): LockFile
	local out: { [string]: Model.LockDefine } = {}
	for _, define in defines do
		if out[define.Name] then
			error(`Signet: two modules define "{define.Name}"`, 0)
		end
		local entries: { LockEntry } = {}
		for _, member in define.Members do
			table.insert(entries, Lock.Entry(define, member, internals))
		end
		table.sort(entries, function(a: LockEntry, b: LockEntry): boolean
			return a.Path < b.Path
		end)
		out[define.Name] = { Hash = define.HashHex, Entries = Json.Array(entries) }
	end
	return {
		LockVersion = internals.Version.Lock,
		Signet = internals.Version.Package,
		Protocol = internals.Version.Protocol,
		Defines = out,
	}
end

function Lock.Encode(lock: LockFile): string
	return Json.Encode(lock)
end

return Lock
