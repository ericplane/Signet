--!strict
-- Fits converted schemas within Signet's definition budgets.

local Model = require("./Model")

type Node = Model.Node

local Fit = {}

-- The values of Const.Wire's C2SUploadSize, C2SMaxSize, RefsC2S, RefsS2C and
-- C2SMaxRetained. Sizes and retained limits are in bytes.
local C2S_RECORD = 16384
local C2S_MAX = 65536
local C2S_REFS = 64
local S2C_REFS = 255
local C2S_RETAINED = 262144
-- Records with references cannot be fragmented. They must fit Const.Wire.MaxRelFrame
-- less the frame overhead.
local REF_FRAME = 16384 - 11 - 6
-- The id, length and reference count take nine of the 949 bytes of
-- Const.Wire.DatagramCheckV. Each reference reserves six more.
local DATAGRAM = 940
local REF_RESERVE = 6

-- The byte charges of Codec/Heap and Codec/Ops.
local TABLE, NODE, SLOT, STRING, USERDATA, WRAPPER = 48, 32, 16, 24, 64, 112
local GENERIC_CEILING = 262144

local FIXED: { [string]: number } = {
	U8 = 1,
	I8 = 1,
	U16 = 2,
	I16 = 2,
	U24 = 3,
	I24 = 3,
	U32 = 4,
	I32 = 4,
	VarUInt = 8,
	VarInt = 8,
	F16 = 2,
	F24 = 3,
	F32 = 4,
	F64 = 8,
	RawF32 = 4,
	RawF64 = 8,
	Angle = 2,
	Timestamp = 3,
	EnumItem = 2,
}

-- Each Roblox datatype decodes to one userdata. The table gives its wire size in bytes.
local DATATYPE: { [string]: number } = {
	Color3 = 3,
	Color3Hdr = 6,
	UDim = 8,
	UDim2 = 16,
	BrickColor = 2,
	NumberRange = 8,
	DateTime = 6,
}

-- Constructors without an explicit maximum use Const.DefaultMax.
local DEFAULT_MAX: { [string]: number } = {
	String = 256,
	Buffer = 1024,
	Unknown = 1024,
	Array = 256,
	Map = 64,
	Set = 64,
}

-- Chosen lengths are lowered to these floors before any element count is reduced.
local LENGTH_FLOOR: { [string]: number } = { String = 32, Buffer = 32, Unknown = 64 }

local ROTATION: { [string]: number } = { Auto = 7, Aligned = 1, Quat = 8, Exact = 36 }

local function varint(n: number): number
	local groups = 1
	while n >= 128 and groups < 8 do
		n //= 128
		groups += 1
	end
	return groups
end

local function width(range: number): number
	if range < 256 then
		return 1
	elseif range < 65536 then
		return 2
	elseif range < 16777216 then
		return 3
	elseif range < 4294967296 then
		return 4
	end
	return 7
end

-- As in Analysis.TagBits, enums and variants with up to 16 members use the header.
-- Larger sets put the tag in the body.
local function tagBits(count: number): number
	if count <= 1 or count > 16 then
		return 0
	end
	local bits = 0
	while 2 ^ bits < count do
		bits += 1
	end
	return bits
end

local function hashTable(keys: number): number
	local nodes = if keys > 0 then 1 else 0
	while nodes < keys do
		nodes *= 2
	end
	return TABLE + NODE * nodes
end

function Fit.MaxLength(node: Node): number
	return node.MaxLength or DEFAULT_MAX[node.Kind] or 0
end

type Aliases = { [string]: Node }

local function resolve(node: Node, aliases: Aliases): Node
	local depth = 0
	while node.Kind == "Named" do
		depth += 1
		local target = aliases[(node :: any).Name]
		if target == nil or depth > 32 then
			error(`Signet: unknown type {(node :: any).Name}`, 0)
		end
		node = target
	end
	return node
end

-- Wire and heap sizes ---------------------------------------------------------

-- Upper bounds of a record or value: its encoded bytes, Instance references and decoded
-- heap bytes.
export type Size = { Bytes: number, Refs: number, Retained: number }

local function sized(bytes: number, refs: number, retained: number): Size
	return { Bytes = bytes, Refs = refs, Retained = retained }
end

-- Header bits count apart from the body's bytes, because the enclosing struct, tuple or
-- container packs them.
type Measure = { Bytes: number, Bits: number, Refs: number, Retained: number }

local function measured(bytes: number, bits: number, refs: number, retained: number): Measure
	return { Bytes = bytes, Bits = bits, Refs = refs, Retained = retained }
end

-- Array elements, map keys and values and variant cases each pay for their own header.
local function embedded(m: Measure): number
	return m.Bytes + (m.Bits + 7) // 8
end

local measure: (node: Node, c2s: boolean, aliases: Aliases) -> Measure

function measure(node: Node, c2s: boolean, aliases: Aliases): Measure
	local kind = node.Kind
	local fixed = FIXED[kind]
	if fixed then
		return measured(fixed, 0, 0, 0)
	elseif DATATYPE[kind] then
		return measured(DATATYPE[kind], 0, 0, USERDATA)
	elseif kind == "Named" then
		return measure(resolve(node, aliases), c2s, aliases)
	elseif kind == "Bool" then
		return measured(0, 1, 0, 0)
	elseif kind == "None" then
		return measured(0, 0, 0, 0)
	elseif kind == "Enum" or kind == "Literal" then
		local count = if node.Values then #node.Values else math.huge
		if count <= 16 then
			return measured(0, tagBits(count), 0, 0)
		end
		return measured(if count <= 256 then 1 else 2, 0, 0, 0)
	elseif kind == "Int" then
		return measured(width((node.Max or 0) - (node.Min or 0)), 0, 0, 0)
	elseif kind == "Float" then
		if node.Step then
			return measured(width(math.ceil(((node.Max or 0) - (node.Min or 0)) / node.Step)), 0, 0, 0)
		end
		return measured(4, 0, 0, 0)
	elseif kind == "String" or kind == "Buffer" then
		local max = Fit.MaxLength(node)
		return measured(varint(max) + max, 0, 0, STRING + max)
	elseif kind == "Unknown" then
		local max = Fit.MaxLength(node)
		return measured(max + 2, 0, 0, math.min(GENERIC_CEILING, max * 32))
	elseif kind == "Vector3" or kind == "Vector2" then
		local each = if node.Component then measure(node.Component, c2s, aliases).Bytes else 4
		return if kind == "Vector3" then measured(3 * each, 0, 0, 0) else measured(2 * each, 0, 0, USERDATA)
	elseif kind == "CFrame" then
		local position = if node.Position then measure(node.Position, c2s, aliases).Bytes else 4
		return measured(ROTATION[node.Rotation or "Auto"] + 3 * position, 0, 0, USERDATA)
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		return measured(1 + (if kind == "NumberSequence" then 12 else 7) * (node.MaxLength or 20), 0, 0, USERDATA)
	elseif kind == "Instance" or kind == "AnyInstance" or kind == "Player" then
		return measured(if c2s then 2 else 0, 0, 1, 0)
	elseif kind == "Optional" then
		local inner = measure(node.Inner :: Node, c2s, aliases)
		return measured(inner.Bytes, 1 + inner.Bits, inner.Refs, inner.Retained)
	elseif kind == "Clamp" then
		return measure(node.Inner :: Node, c2s, aliases)
	elseif kind == "Wrap" then
		local inner = measure(node.Inner :: Node, c2s, aliases)
		return measured(embedded(inner), 0, inner.Refs, inner.Retained)
	elseif kind == "Array" then
		local max = Fit.MaxLength(node)
		local item = resolve(node.Item :: Node, aliases)
		if item.Kind == "Bool" then
			return measured(varint(max) + (max + 7) // 8, 0, 0, TABLE + SLOT * max)
		end
		-- A presence bitmap precedes the optional elements. Each present value has its
		-- own header.
		local optional = item.Kind == "Optional"
		local e = measure(if optional then item.Inner :: Node else item, c2s, aliases)
		local bitmap = if optional then (max + 7) // 8 else 0
		return measured(varint(max) + bitmap + max * embedded(e), 0, max * e.Refs, TABLE + max * (SLOT + e.Retained))
	elseif kind == "Map" or kind == "Set" then
		local max = Fit.MaxLength(node)
		local key = measure(node.Key :: Node, c2s, aliases)
		local value = if kind == "Map" then measure(node.Value :: Node, c2s, aliases) else measured(0, 0, 0, 0)
		return measured(
			varint(max) + max * (embedded(key) + embedded(value)),
			0,
			max * (key.Refs + value.Refs),
			hashTable(max) + max * (key.Retained + value.Retained)
		)
	elseif kind == "Struct" then
		local bytes, bits, refs, retained, count = 0, 0, 0, 0, 0
		for _, child in node.Fields or {} do
			local m = measure(child, c2s, aliases)
			bytes += m.Bytes
			bits += m.Bits
			refs += m.Refs
			retained += m.Retained
			count += 1
		end
		return measured(bytes + (bits + 7) // 8, 0, refs, retained + hashTable(count))
	elseif kind == "Variant" then
		local bytes, refs, retained, count = 0, 0, 0, 0
		for _, child in node.Cases or {} do
			local m = measure(child, c2s, aliases)
			bytes = math.max(bytes, embedded(m))
			refs = math.max(refs, m.Refs)
			retained = math.max(retained, m.Retained)
			count += 1
		end
		return measured((if count > 16 then 1 else 0) + bytes, tagBits(count), refs, retained + WRAPPER)
	elseif kind == "Either" or kind == "Result" then
		local a = measure((node.A or node.Ok) :: Node, c2s, aliases)
		local b = measure((node.B or node.Err) :: Node, c2s, aliases)
		return measured(
			math.max(a.Bytes, b.Bytes),
			1 + a.Bits + b.Bits,
			math.max(a.Refs, b.Refs),
			math.max(a.Retained, b.Retained) + WRAPPER
		)
	end
	return measured(8, 0, 0, USERDATA)
end

-- A record contains one payload or a tuple with a shared header.
local function recordSize(single: Node?, args: { Node }?, c2s: boolean, aliases: Aliases): Size
	if args then
		local bytes, bits, refs, retained = 0, 0, 0, 0
		for _, arg in args do
			local m = measure(arg, c2s, aliases)
			bytes += m.Bytes
			bits += m.Bits
			refs += m.Refs
			retained += m.Retained
		end
		return sized(bytes + (bits + 7) // 8, refs, retained)
	end
	local m = measure(single or { Kind = "None" }, c2s, aliases)
	return sized(embedded(m), m.Refs, m.Retained)
end

-- The unresolved flag distinguishes a placeholder for an unreadable type from a source
-- type that explicitly accepts any value.
local function holdsUnknown(node: Node, aliases: Aliases, depth: number, unresolved: boolean): boolean
	if depth > 64 then
		return false
	end
	local kind = node.Kind
	if kind == "Unknown" then
		return (node.Unresolved == true) == unresolved
	elseif kind == "Named" then
		return holdsUnknown(resolve(node, aliases), aliases, depth + 1, unresolved)
	end
	for _, field in { "Inner", "Item", "Key", "Value", "A", "B", "Ok", "Err" } do
		local child = (node :: any)[field]
		if child and holdsUnknown(child, aliases, depth + 1, unresolved) then
			return true
		end
	end
	for _, children in { node.Fields, node.Cases } do
		for _, child in children or {} do
			if holdsUnknown(child, aliases, depth + 1, unresolved) then
				return true
			end
		end
	end
	return false
end

-- Adjustable bounds -----------------------------------------------------------

-- A bound the converter chose, with the cost of one more element or byte. Without an
-- alias the bound is in the record itself.
type Candidate = { Node: Node, Alias: string?, Length: boolean, Unit: Size }

-- Collects the bounds chosen for the record. With `edit`, those inside its aliases
-- count too.
local function candidates(
	node: Node,
	scale: number,
	c2s: boolean,
	aliases: Aliases,
	out: { Candidate },
	alias: string?,
	edit: boolean,
	depth: number
)
	local kind = node.Kind
	if kind == "Named" then
		local name = (node :: any).Name
		if edit and depth < 32 then
			candidates(aliases[name] :: Node, scale, c2s, aliases, out, name, edit, depth + 1)
		end
		return
	end
	local function add(length: boolean, unit: Size)
		-- Repeated aliases and merged fields can lead to the same node twice. Its bound
		-- counts once, with the cost of both.
		for _, seen in out do
			if seen.Node == node and seen.Alias == alias then
				seen.Unit =
					sized(seen.Unit.Bytes + unit.Bytes, seen.Unit.Refs + unit.Refs, seen.Unit.Retained + unit.Retained)
				return
			end
		end
		table.insert(out, { Node = node, Alias = alias, Length = length, Unit = unit })
	end
	local adjustable = (node.MaxLength == nil or node.Chosen == true) and DEFAULT_MAX[kind] ~= nil
	local max = Fit.MaxLength(node)
	if kind == "String" or kind == "Buffer" or kind == "Unknown" then
		if adjustable then
			local perByte = if kind == "Unknown" then 32 else 1
			add(true, sized(scale, 0, scale * perByte))
		end
		return
	end
	if kind == "Array" or kind == "Set" or kind == "Map" then
		local entry: Size
		if kind == "Array" then
			local item = resolve(node.Item :: Node, aliases)
			if item.Kind == "Bool" then
				entry = sized(1 / 8, 0, 0)
			else
				local optional = item.Kind == "Optional"
				local e = measure(if optional then item.Inner :: Node else item, c2s, aliases)
				entry = sized(embedded(e) + (if optional then 1 / 8 else 0), e.Refs, e.Retained)
			end
			candidates(node.Item :: Node, scale * max, c2s, aliases, out, alias, edit, depth)
		else
			local key = measure(node.Key :: Node, c2s, aliases)
			local value = if kind == "Map" then measure(node.Value :: Node, c2s, aliases) else measured(0, 0, 0, 0)
			entry = sized(embedded(key) + embedded(value), key.Refs + value.Refs, key.Retained + value.Retained)
			candidates(node.Key :: Node, scale * max, c2s, aliases, out, alias, edit, depth)
			if kind == "Map" then
				candidates(node.Value :: Node, scale * max, c2s, aliases, out, alias, edit, depth)
			end
		end
		if adjustable then
			-- Rounding the hash size up to a power of two can cost two nodes per entry.
			local overhead = if kind == "Array" then SLOT else 2 * NODE
			add(false, sized(scale * entry.Bytes, scale * entry.Refs, scale * (overhead + entry.Retained)))
		end
		return
	end
	for _, field in { "Inner", "A", "B", "Ok", "Err" } do
		local child = (node :: any)[field]
		if child then
			candidates(child, scale, c2s, aliases, out, alias, edit, depth)
		end
	end
	for _, children in { node.Fields, node.Cases } do
		for _, child in children or {} do
			candidates(child, scale, c2s, aliases, out, alias, edit, depth)
		end
	end
end

-- Replaces `target`, found by identity, and shares all nodes outside the path to it.
local function replace(node: Node, target: Node, replacement: Node): Node
	if node == target then
		return replacement
	elseif node.Kind == "Named" then
		return node
	end
	local copy: any = nil
	local function set(key: string, value: any)
		copy = copy or table.clone(node)
		copy[key] = value
	end
	for _, field in { "Inner", "Item", "Key", "Value", "Component", "Position", "A", "B", "Ok", "Err" } do
		local child = (node :: any)[field]
		if child then
			local next = replace(child, target, replacement)
			if next ~= child then
				set(field, next)
			end
		end
	end
	for _, field in { "Fields", "Cases" } do
		local children = (node :: any)[field]
		if children then
			local changed: { [string]: Node }? = nil
			for name, child in children do
				local next = replace(child, target, replacement)
				if next ~= child then
					local copied = changed or table.clone(children)
					copied[name] = next
					changed = copied
				end
			end
			if changed then
				set(field, changed)
			end
		end
	end
	return copy or node
end

export type Input = {
	Kind: Model.MemberKind,
	Delivery: "Reliable" | "Unreliable",
	Tuple: boolean,
	Args: { Node }?,
	Payload: Node?,
	Response: Node?,
}

export type Plan = {
	Args: { Node }?,
	Payload: Node?,
	Response: Node?,
	Delivery: "Reliable" | "Unreliable",
	Chunk: boolean,
	Upload: boolean,
	AllowUnknown: boolean,
	Unresolved: boolean, -- placeholder for an unreadable type
	Notes: { string },
	AliasNotes: { string }, -- changes to shared aliases with editAliases
}

local LABEL: { [string]: string } = {
	String = "string",
	Buffer = "buffer",
	Unknown = "t.Unknown",
	Array = "array",
	Map = "map",
	Set = "set",
}

local DIMENSIONS = { "Bytes", "Refs", "Retained" }

-- Positive values show how far the record exceeds each budget.
local function over(s: Size, c2s: boolean): Size
	local bytes = if c2s then C2S_RECORD else math.huge
	if s.Refs > 0 then
		bytes = math.min(bytes, REF_FRAME)
	end
	return sized(
		s.Bytes - bytes,
		s.Refs - (if c2s then C2S_REFS else S2C_REFS),
		if c2s then s.Retained - C2S_RETAINED else 0
	)
end

-- Fitting records to budgets --------------------------------------------------

-- Reduces the chosen bounds until the record fits its direction's budgets. A change to
-- an alias affects all its uses.
local function shrink(
	single: Node?,
	args: { Node }?,
	c2s: boolean,
	aliases: Aliases,
	edit: boolean,
	plan: Plan
): (Node?, { Node }?, Size)
	local current = recordSize(single, args, c2s, aliases)
	for _ = 1, 64 do
		local excess = over(current, c2s)
		if excess.Bytes <= 0 and excess.Refs <= 0 and excess.Retained <= 0 then
			break
		end
		local found: { Candidate } = {}
		for _, root in args or { single or { Kind = "None" } :: Node } do
			candidates(root, 1, c2s, aliases, found, nil, edit, 0)
		end
		-- Lengths go before counts, then the largest contributor to an exceeded budget.
		local best: Candidate? = nil
		local bestNew, bestRank = 0, -math.huge
		for _, candidate in found do
			local old = Fit.MaxLength(candidate.Node)
			-- The converted bound must still admit the source minimum.
			local floor = math.max(
				if candidate.Length then LENGTH_FLOOR[candidate.Node.Kind] else 1,
				candidate.Node.MinLength or 0
			)
			local need, share = 0, 0
			for _, key in DIMENSIONS do
				local e, unit = (excess :: any)[key], (candidate.Unit :: any)[key]
				if e > 0 and unit > 0 then
					need = math.max(need, math.ceil(e / unit))
					share = math.max(share, unit * old)
				end
			end
			if need > 0 and old > floor then
				local rank = (if candidate.Length then 1e15 else 0) + share
				if rank > bestRank then
					best, bestNew, bestRank = candidate, math.max(floor, old - need), rank
				end
			end
		end
		if best == nil then
			break
		end
		local chosen = best :: Candidate
		local old = Fit.MaxLength(chosen.Node)
		local replacement = table.clone(chosen.Node)
		replacement.MaxLength = bestNew
		-- Another record using this alias may need a lower bound, so the choice stays
		-- adjustable.
		replacement.Chosen = true
		local budget = if excess.Refs > 0
			then `Signet's Instance ref budget ({if c2s then C2S_REFS else S2C_REFS} refs per record)`
			elseif excess.Retained > 0 then "Signet's 256 KB client-to-server decode budget"
			elseif c2s and current.Refs == 0 then "Signet's 16 KB client-to-server record"
			else "one reliable frame (a record with Instance refs is never fragmented)"
		local label = LABEL[chosen.Node.Kind]
		local alias = chosen.Alias
		if alias then
			aliases[alias] = replace(aliases[alias], chosen.Node, replacement)
			table.insert(
				plan.AliasNotes,
				`the {label} bound {old} in {alias} became {bestNew} so the record fits {budget}; every definition using {alias} gets the lower bound.`
			)
		else
			if args then
				local copy = table.clone(args)
				for i, arg in copy do
					copy[i] = replace(arg, chosen.Node, replacement)
				end
				args = copy
			else
				single = replace(single :: Node, chosen.Node, replacement)
			end
			table.insert(plan.Notes, `the {label} bound {old} became {bestNew} so the record fits {budget}.`)
		end
		current = recordSize(single, args, c2s, aliases)
	end
	return single, args, current
end

local function fitRecord(plan: Plan, member: Input, response: boolean, c2s: boolean, aliases: Aliases, edit: boolean)
	local tuple = member.Tuple and not response
	local single = if response then plan.Response elseif tuple then nil else plan.Payload
	local args = if tuple then plan.Args else nil
	for _, node in args or { single or { Kind = "None" } :: Node } do
		-- Only an explicit source type that accepts any value earns AllowUnknown. An
		-- unreadable type must never enable it.
		if c2s and holdsUnknown(node, aliases, 0, false) then
			plan.AllowUnknown = true
		end
		if holdsUnknown(node, aliases, 0, true) then
			plan.Unresolved = true
		end
	end
	local fitted: Size
	single, args, fitted = shrink(single, args, c2s, aliases, edit, plan)
	if response then
		plan.Response = single
	elseif tuple then
		plan.Args = args
	else
		plan.Payload = single
	end
	local excess = over(fitted, c2s)
	if c2s and excess.Bytes > 0 and fitted.Refs == 0 and fitted.Bytes <= C2S_MAX and member.Kind ~= "CallClient" then
		plan.Upload = true
		table.insert(
			plan.Notes,
			`can encode to {fitted.Bytes} B from the client (over 16 KB), so it takes RateLimit = "Upload" (1 per second, burst 4); lower its bounds to keep a faster preset.`
		)
	elseif excess.Bytes > 0 then
		table.insert(
			plan.Notes,
			`can encode to {fitted.Bytes} B, over Net.Define's budget for this record (16 KB from a client, one reliable frame with Instance refs): lower its bounds or split it.`
		)
	end
	if excess.Refs > 0 then
		table.insert(
			plan.Notes,
			`can carry {fitted.Refs} Instance refs; Net.Define refuses it: lower its bounds or use t.Handle.`
		)
	end
	if excess.Retained > 0 then
		table.insert(
			plan.Notes,
			`can decode to about {fitted.Retained} B of heap from the client; Net.Define refuses it above 256 KB: lower its bounds or split it.`
		)
	end
end

function Fit.Member(member: Input, aliases: Aliases, editAliases: boolean?): Plan
	local kind = member.Kind
	local edit = editAliases == true
	local plan: Plan = {
		Args = member.Args,
		Payload = member.Payload,
		Response = member.Response,
		Delivery = member.Delivery,
		Chunk = false,
		Upload = false,
		AllowUnknown = false,
		Unresolved = false,
		Notes = {},
		AliasNotes = {},
	}
	local isCall = kind == "Call" or kind == "CallClient"
	-- These members send the payload or request to the server. A call's response
	-- travels in the opposite direction.
	fitRecord(plan, member, false, kind == "ToServer" or kind == "Duplex" or kind == "Call", aliases, edit)
	if kind == "Duplex" then
		fitRecord(plan, member, false, false, aliases, edit)
	elseif isCall then
		fitRecord(plan, member, true, kind == "CallClient", aliases, edit)
	end
	if plan.AllowUnknown then
		table.insert(
			plan.Notes,
			"carries t.Unknown from the client, so it sets AllowUnknown = true (the source accepted any value here too); replace it with a typed schema."
		)
	end
	if plan.Unresolved then
		table.insert(
			plan.Notes,
			"holds a type the converter could not read, written as t.Unknown without AllowUnknown: Net.Define refuses it client-sent and its size is unknown, so write its t.* codec (delivery stays as the source had it)."
		)
	end

	if not isCall and plan.Delivery == "Unreliable" then
		local directions = if kind == "ToClient"
			then { false }
			elseif kind == "ToServer" then { true }
			else { true, false }
		local worst, worstCost = 0, 0
		for _, c2s in directions do
			local s = recordSize(plan.Payload, if member.Tuple then plan.Args else nil, c2s, aliases)
			if s.Bytes + REF_RESERVE * s.Refs > worstCost then
				worst, worstCost = s.Bytes, s.Bytes + REF_RESERVE * s.Refs
			end
		end
		if worstCost > DATAGRAM and not plan.Unresolved then
			local payload = if member.Tuple or plan.Payload == nil then nil else resolve(plan.Payload :: Node, aliases)
			if payload and payload.Kind == "Array" and kind == "ToClient" then
				plan.Chunk = true
				table.insert(
					plan.Notes,
					`can encode to {worst} B, more than one datagram (about {DATAGRAM} B), so it sets Chunk = true: the array is split across datagrams and each piece arrives as its own event.`
				)
			else
				plan.Delivery = "Reliable"
				table.insert(
					plan.Notes,
					`can encode to {worst} B, more than one datagram (about {DATAGRAM} B), so it became Reliable; keep it Unreliable by lowering its bounds{if kind
							== "ToClient"
						then ", or send a top-level array with Chunk = true"
						else ""}.`
				)
			end
		end
	end
	return plan
end

--- Returns the estimated wire bytes, Instance references and decoded heap bytes for
--- specs.
function Fit.Size(single: Node?, args: { Node }?, c2s: boolean, aliases: Aliases?): Size
	return recordSize(single, args, c2s, aliases or {})
end

return Fit
