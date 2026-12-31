--!optimize 1
--!strict
-- Schema and member hashes are independent of table iteration order.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Analysis = require(script.Parent.Analysis)

type SchemaNode = Shapes.SchemaNode

local Canon = {}

local bxor, band, lshift, rshift, lrotate = bit32.bxor, bit32.band, bit32.lshift, bit32.rshift, bit32.lrotate

-- Both partial products stay below 2^48, so the product modulo 2^32 is exact.
local function mul32(a: number, b: number): number
	local bLo, bHi = b % 65536, b // 65536
	return (a * bLo + ((a * bHi) % 65536) * 65536) % 4294967296
end

-- Split the Murmur3 finaliser constants to keep both products exact.
local function fmix32(h: number): number
	h = bxor(h, rshift(h, 16))
	h = (h * 0xCA6B + ((h * 0x85EB) % 65536) * 65536) % 4294967296
	h = bxor(h, rshift(h, 13))
	h = (h * 0xAE35 + ((h * 0xC2B2) % 65536) * 65536) % 4294967296
	return bxor(h, rshift(h, 16))
end

function Canon.Hash(b: buffer, off: number, len: number): (number, number)
	local h0, h1 = 0, 0x811C9DC5
	local stop = off + len
	local c = off
	while c + 4 <= stop do
		local k = buffer.readu32(b, c)
		local m = (k * 0x2D51 + ((k * 0xCC9E) % 65536) * 65536) % 4294967296
		m = lrotate(m, 15)
		m = (m * 0x3593 + ((m * 0x1B87) % 65536) * 65536) % 4294967296
		h0 = bxor(h0, m)
		h0 = lrotate(h0, 13)
		h0 = (h0 * 5 + 0xE6546B64) % 4294967296
		-- Lane 1 uses FNV-1a over words.
		h1 = bxor(h1, k)
		h1 = (lshift(h1, 24) + h1 * 403) % 4294967296
		c += 4
	end
	if c < stop then
		local k = 0
		for i = stop - 1, c, -1 do
			k = k * 256 + buffer.readu8(b, i)
		end
		local m = mul32(k, 0xCC9E2D51)
		m = lrotate(m, 15)
		m = mul32(m, 0x1B873593)
		h0 = bxor(h0, m)
		h1 = bxor(h1, k)
		h1 = (lshift(h1, 24) + h1 * 403) % 4294967296
	end
	h0 = fmix32(bxor(h0, len % 4294967296))
	h1 = fmix32(bxor(h1, len % 4294967296))
	return h0, h1
end

function Canon.HashString(s: string): (number, number)
	local n = #s
	local b = buffer.create(n)
	buffer.writestring(b, 0, s, n)
	return Canon.Hash(b, 0, n)
end

function Canon.Hex(h0: number, h1: number): string
	return string.format("%08x%08x", band(h0, 0xFFFFFFFF), band(h1, 0xFFFFFFFF))
end

local MEMBER_KIND: { [string]: number } =
	{ ToServer = 1, ToClient = 2, Duplex = 3, Call = 4, CallClient = 5, Value = 6 }
local DELIVERY: { [string]: number } = { Reliable = 0, Unreliable = 1, Latest = 2, Unordered = 3 }
local BROADCAST: { [string]: number } = { Auto = 0, Always = 1, Never = 2 }
local PRIORITY: { [string]: number } = { High = 0, Normal = 1, Low = 2, Bulk = 3 }

local P0, M0 = 4294967291, 1048573
local P1, M1 = 4294967279, 1046527
local TOKEN_LIMIT = 4294967291
local MARK = 4294967290

local stringDigest = Analysis.StringDigest
local realWords = Analysis.RealWords
local analyze = Analysis.Of

function Canon.NodeDigest(node: SchemaNode): (number, number)
	local info = analyze(node)
	return info.D0, info.D1
end

-- Cache each frozen options table's result under a weak key so definitions can be
-- collected.
local optionMemo0: { [boolean]: { [any]: number } } = {
	[true] = setmetatable({}, { __mode = "k" }) :: any,
	[false] = setmetatable({}, { __mode = "k" }) :: any,
}
local optionMemo1: { [boolean]: { [any]: number } } = {
	[true] = setmetatable({}, { __mode = "k" }) :: any,
	[false] = setmetatable({}, { __mode = "k" }) :: any,
}

-- Only options that affect peer decoding or enforcement enter the hash. Sender-local
-- scheduling and diagnostics can differ between peers.
local function optionsDigest(opts: Shapes.NormalizedOptions, isCall: boolean): (number, number)
	local hit = optionMemo0[isCall][opts]
	if hit ~= nil then
		return hit, optionMemo1[isCall][opts]
	end
	local codes = (if opts.Hot then 1 else 0)
		+ (if opts.Chunk then 2 else 0)
		+ (if opts.AllowUnknown then 4 else 0)
		+ (if opts.AllowCustom then 8 else 0)
		+ (if opts.Idempotent then 16 else 0)
		+ 32 * (DELIVERY[opts.Delivery] or 0)
		+ 128 * (BROADCAST[opts.Broadcast] or 0)
		+ 512 * (PRIORITY[opts.Priority] or 1)
		+ (if opts.Delta then 2048 else 0) -- zero preserves hashes when Delta is absent
	local l0, l1 = stringDigest(opts.LatestKey or "")
	local a = ((codes * M0 + l0) % P0) :: number
	local b = ((codes * M1 + l1) % P1) :: number
	local rate = opts.RateLimit
	if rate then
		local r0, r1 = realWords(rate.PerSecond)
		local r2, r3 = realWords(rate.Burst)
		a = ((((a * M0 + 1) % P0 * M0 + r0) % P0 * M0 + r1) % P0 * M0 + r2) % P0
		a = (a * M0 + r3) % P0
		b = ((((b * M1 + 1) % P1 * M1 + r0) % P1 * M1 + r1) % P1 * M1 + r2) % P1
		b = (b * M1 + r3) % P1
	else
		a = (a * M0) % P0
		b = (b * M1) % P1
	end
	local c0, c1 = realWords(opts.Cost)
	local inFlight = if isCall then opts.InFlight else 0
	if not (inFlight >= 0 and inFlight < TOKEN_LIMIT and inFlight == inFlight // 1) then
		inFlight = MARK
	end
	a = (((a * M0 + c0) % P0 * M0 + c1) % P0 * M0 + inFlight) % P0
	b = (((b * M1 + c0) % P1 * M1 + c1) % P1 * M1 + inFlight) % P1

	a = bxor(a, rshift(a, 16))
	a = (a * M0) % P0
	a = bxor(a, rshift(a, 13))
	b = bxor(b, rshift(b, 15))
	b = (b * M1) % P1
	b = bxor(b, rshift(b, 12))
	if table.isfrozen(opts) then
		optionMemo0[isCall][opts], optionMemo1[isCall][opts] = a, b
	end
	return a, b
end

function Canon.MemberHash(member: Shapes.MemberRecord): (number, number)
	local kind = member.Kind
	local isCall = kind == "Call" or kind == "CallClient"
	local codes = (MEMBER_KIND[kind] or 0)
		+ (if member.C2S then 8 else 0)
		+ (if member.S2C then 16 else 0)
		+ (if member.Tuple then 32 else 0)
	local a, b = stringDigest(member.Path)
	local o0, o1 = optionsDigest(member.Options, isCall)
	a = ((a * M0 + codes) % P0 * M0 + o0) % P0
	b = ((b * M1 + codes) % P1 * M1 + o1) % P1
	-- A schema starts with 0 for none, 1 for a node or 2 for a tuple followed by its
	-- count and arguments. A call hashes the request before the response.
	for part = 1, if isCall then 2 else 1 do
		local single: SchemaNode? = if part == 2
			then member.ResponseSchema
			elseif isCall then member.RequestSchema
			else member.Schema
		local args = if part == 1 and member.Tuple then member.Args else nil
		if args then
			a = ((a * M0 + 2) % P0 * M0 + #args) % P0
			b = ((b * M1 + 2) % P1 * M1 + #args) % P1
			for _, node in args do
				local info = analyze(node)
				a = (a * M0 + info.D0) % P0
				b = (b * M1 + info.D1) % P1
			end
		elseif single then
			local info = analyze(single)
			a = ((a * M0 + 1) % P0 * M0 + info.D0) % P0
			b = ((b * M1 + 1) % P1 * M1 + info.D1) % P1
		else
			a = (a * M0) % P0
			b = (b * M1) % P1
		end
	end
	-- A bijective finaliser cannot change collisions, so keep both lanes as they are.
	return a, b
end

local function pathLess(x: Shapes.MemberRecord, y: Shapes.MemberRecord): boolean
	return x.Path < y.Path
end

function Canon.DefineHash(name: string, members: { Shapes.MemberRecord }): (number, number)
	local sorted = table.clone(members)
	table.sort(sorted, pathLess)
	local a, b = stringDigest(name)
	a = (a * M0 + #sorted) % P0
	b = (b * M1 + #sorted) % P1
	for _, member in sorted do
		local h0, h1 = member.Hash0, member.Hash1
		if h0 == nil or h1 == nil then
			h0, h1 = Canon.MemberHash(member)
		end
		a = ((a * M0 + h0) % P0 * M0 + h1) % P0
		b = ((b * M1 + h0) % P1 * M1 + h1) % P1
	end
	return fmix32(a), fmix32(b)
end

local function num(v: number): string
	if v == math.floor(v) and math.abs(v) < 1e15 then
		return string.format("%d", v)
	end
	return string.format("%.17g", v)
end

local function stepText(step: number): string
	local k = 1 / step
	local rk = math.floor(k + 0.5)
	if rk > 1 and rk <= 1e6 and math.abs(k - rk) <= 1e-9 * rk then
		return `1/{rk}`
	end
	return num(step)
end

local function constText(v: any): string
	if type(v) == "string" then
		return string.format("%q", v)
	elseif type(v) == "number" then
		return num(v)
	end
	return tostring(v)
end

local LEAF_TEXT: { [string]: string } = {
	U8 = "u8",
	U16 = "u16",
	U24 = "u24",
	U32 = "u32",
	I8 = "i8",
	I16 = "i16",
	I24 = "i24",
	I32 = "i32",
	VarUInt = "varuint",
	VarInt = "varint",
	F16 = "f16",
	F24 = "f24",
	F32 = "f32",
	F64 = "f64",
	RawF32 = "raw.f32",
	RawF64 = "raw.f64",
	Angle = "angle",
	Timestamp = "timestamp",
	Bool = "bool",
	None = "none",
	Color3 = "color3",
	Color3Hdr = "color3hdr",
	UDim = "udim",
	UDim2 = "udim2",
	BrickColor = "brickcolor",
	NumberRange = "numberrange",
	DateTime = "datetime",
	Player = "player",
	AnyInstance = "anyinstance",
}

-- Only declared minimum lengths enter the canonical text.
local function minText(n: any): string
	return if n.MinLength then `,min{num(n.MinLength)}` else ""
end

local function text(x: SchemaNode): string
	local kind = x.Kind
	local n = x :: any
	local leaf = LEAF_TEXT[kind]
	if leaf then
		return leaf
	elseif kind == "Clamp" then
		return text(n.Inner)
	elseif kind == "Int" then
		return `int({num(n.Min)},{num(n.Max)})`
	elseif kind == "Float" then
		return if n.Step
			then `float({num(n.Min)},{num(n.Max)},{stepText(n.Step)})`
			else `float({num(n.Min)},{num(n.Max)})`
	elseif kind == "String" then
		local extra = (if n.AllowControl then ",control" else "") .. (if n.NoRichText then ",norichtext" else "")
		return `string({num(n.MaxLength)}{minText(n)}{extra}{if n.Compact then ",compact" else ""})`
	elseif kind == "Buffer" or kind == "Unknown" then
		return `{string.lower(kind)}({num(n.MaxLength)}{minText(n)})`
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		return `{string.lower(kind)}({num(n.MaxLength)})`
	elseif kind == "Enum" then
		return `enum({table.concat(n.Values, ",")})`
	elseif kind == "Literal" then
		local parts = {}
		for _, v in n.Values do
			table.insert(parts, constText(v))
		end
		return `literal({table.concat(parts, ",")})`
	elseif kind == "EnumItem" then
		return `enumitem({n.EnumName})`
	elseif kind == "Ticket" then
		return `ticket({constText(n.Scope)})`
	elseif kind == "Vector3" or kind == "Vector2" then
		return `{string.lower(kind)}({if n.Component then text(n.Component) else ""})`
	elseif kind == "CFrame" then
		local parts = { string.lower(n.Rotation) }
		if n.Rotation == "Quat" then
			table.insert(parts, tostring(n.Bits))
		end
		if n.Position then
			table.insert(parts, text(n.Position))
		end
		return `cframe({table.concat(parts, ",")})`
	elseif kind == "Instance" then
		return `inst({n.ClassName})`
	elseif kind == "Ref" then
		return `ref({n.ClassName}{if n.Policy and n.Policy.Bind == false then ",nobind" else ""})`
	elseif kind == "Handle" then
		return `handle({n.ClassName})`
	elseif kind == "Optional" then
		return `optional({text(n.Inner)})`
	elseif kind == "Wrap" then
		return if n.Name then string.lower(n.Name) else `{if n.Refine then "refine" else "wrap"}({text(n.Inner)})`
	elseif kind == "Array" then
		return `array({text(n.Item)},{num(n.MaxLength)}{minText(n)})`
	elseif kind == "Map" then
		return `map({text(n.Key)},{text(n.Value)},{num(n.MaxLength)}{minText(n)})`
	elseif kind == "Set" then
		return `set({text(n.Key)},{num(n.MaxLength)}{minText(n)})`
	elseif kind == "Struct" then
		local parts = {}
		for _, key in n.FieldOrder do
			table.insert(parts, `{key}:{text(n.Fields[key])}`)
		end
		return `struct\{{table.concat(parts, ",")}\}`
	elseif kind == "Variant" then
		local parts = {}
		for _, name in n.CaseOrder do
			table.insert(parts, `{name}:{text(n.Cases[name])}`)
		end
		return `variant\{{table.concat(parts, ",")}\}`
	elseif kind == "Either" then
		return `either({text(n.A)},{text(n.B)})`
	elseif kind == "Result" then
		return `result({text(n.Ok)},{text(n.Err)})`
	elseif kind == "Custom" then
		return `custom({n.Custom.Id},{num(n.Custom.MinSize)},{num(n.Custom.MaxSize)})`
	end
	return string.lower(kind)
end

function Canon.Text(x: SchemaNode): string
	return text(x)
end

return Canon
