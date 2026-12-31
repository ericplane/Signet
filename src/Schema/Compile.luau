--!optimize 1
--!strict
-- Schemas are checked at definition time. Codec plans and functions are built on first
-- use.

local Const = require(script.Parent.Parent.Core.Const)
local Env = require(script.Parent.Parent.Core.Env)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Signal = require(script.Parent.Parent.Core.Signal)
local Presets = require(script.Parent.Parent.Features.Presets)
local Ops = require(script.Parent.Parent.Codec.Ops)
local Validate = require(script.Parent.Parent.Codec.Validate)
local Modules = require(script.Parent.Parent.Core.Lazy)

local Writer: typeof(require(script.Parent.Parent.Codec.Writer)) = nil :: any
local Reader: typeof(require(script.Parent.Parent.Codec.Reader)) = nil :: any
local Columnar: typeof(require(script.Parent.Parent.Codec.Columnar)) = nil :: any
local Arity: typeof(require(script.Parent.Parent.Codec.Arity)) = nil :: any

local function loadCodec()
	if Writer == nil then
		local codec = script.Parent.Parent.Codec
		Reader = require(codec.Reader) :: any
		Columnar = require(codec.Columnar) :: any
		Arity = require(codec.Arity) :: any
		Writer = require(codec.Writer) :: any
		if Env.InActor() then
			Modules.Load("Compact") -- require is unavailable in parallel
		end
	end
end
local Node = require(script.Parent.Node)
local Size = require(script.Parent.Size)
local Analysis = require(script.Parent.Analysis)

type SchemaNode = Shapes.SchemaNode
type CompiledCodec = Shapes.CompiledCodec
type CompileOptions = Shapes.CompileOptions

local PREFIX = Const.Prefix
local WIRE = Const.Wire
local MAX_HEADER_BITS = 52
local BY_KIND = Ops.ByKind
local SCALAR_OPS = Ops.Scalar
local describe = Validate.Describe

local Compile = {}

-- Rounded key plans use 1 for an index and 2 for a float. A table treats both signs of
-- floating zero as the same key.
local ROUNDED_KEY: { [number]: number } = {
	[Ops.F16] = 2,
	[Ops.F24] = 2,
	[Ops.F32] = 2,
	[Ops.RAWF32] = 2,
	[Ops.FLOAT] = 2,
	[Ops.QFLOAT] = 1,
	[Ops.ANGLE] = 1,
	[Ops.TIMESTAMP] = 1,
}

-- Record how each Luau key type rounds or whether game code converts it. Return true
-- when distinct keys can still merge on receipt. The server clamps client timestamps
-- and the game controls conversions.
local function roundedKeys(p: any, out: { [string]: any }): boolean
	while p.Op == Ops.SCOPE1 or p.Op == Ops.OPT or (p.Op == Ops.WRAP and p.Node.Refine) do
		p = if p.Op == Ops.SCOPE1 then p.Field else p.Inner
	end
	if p.Op == Ops.EITHER then
		local a = roundedKeys(p.A, out)
		return roundedKeys(p.B, out) or a
	elseif p.Op == Ops.WRAP or p.Op == Ops.CUSTOM then
		out.Converted = true
		return true
	elseif p.Op == Ops.VEC3A then
		out.vector = { Width = 2, Float = false, Parts = 3 }
	else
		local three = p.Op == Ops.VEC3C
		local number = if three then p.Comp else p
		local rounded = ROUNDED_KEY[number.Op]
		if rounded then
			out[if three then "vector" else "number"] =
				{ Width = number.Size, Float = rounded == 2, Parts = if three then 3 else 1 }
		end
	end
	return p.Op == Ops.TIMESTAMP
end

local function defineError(path: string, message: string): never
	error(`{PREFIX}{path}: {message}`, 0)
end

local function sizeError(name: string, message: string): never
	error(`{PREFIX}{name} {message}`, 0)
end

local function commas(n: number): string
	local s = string.format("%d", n)
	local out = string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1,")))
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return out
end

local function bytesText(n: number): string
	if n >= 1000000 then
		return string.format("%.1f MB", n / 1000000)
	elseif n >= 1000 then
		return string.format("%.1f KB", n / 1000)
	end
	return `{commas(n)} B`
end

local rootPath = ""
local depth = 0
local segKind: { number } = {}
local segText: { any } = {}

local function here(): string
	return Node.JoinPath(rootPath, depth, segKind, segText)
end

local check = Analysis.Check
local minRefs = Analysis.MinRefs

-- A plan references its node, and Luau weak tables are not ephemerons. Weak keys alone
-- would keep the node alive. Weak values release plans when no compiled codec uses
-- them.
local fieldMemo: { [string]: { [any]: any } } = {
	C2S = setmetatable({}, { __mode = "v" }) :: any,
	S2C = setmetatable({}, { __mode = "v" }) :: any,
}
local embedMemo: { [any]: any } = setmetatable({}, { __mode = "v" }) :: any
local inlineMemo: { [any]: any } = setmetatable({}, { __mode = "v" }) :: any

-- Checking converted values ---------------------------------------------------
local function kinds(names: string): { [string]: boolean }
	local set = {}
	for _, kind in string.split(names, " ") do
		set[kind] = true
	end
	return set
end

-- These kinds reach the receiver unchanged. Others round or are rebuilt. A table loses
-- its metatable and any keys absent from the schema.
local EXACT = kinds(
	"U8 U16 U24 U32 I8 I16 I24 I32 VarUInt VarInt F64 RawF64 Int Bool None String Buffer Literal Enum EnumItem BrickColor "
		.. "Instance Player AnyInstance Ref Ticket Optional Either"
)
-- The properties of a referenced Instance can change in transit.
local LIVE = kinds("Instance Player AnyInstance Ref Handle")

-- Both sides should run t.Refine on the same value. The sender already has it in mode 0
-- or decodes its own bytes in READ_BACK. A game's t.Wrap or a timestamp clamp can hide
-- the final value in UNSEEN. The second result says whether the sender can rely on the
-- receiver agreeing.
local READ_BACK, UNSEEN = 1, 2

local function foresight(node: SchemaNode): (number, boolean)
	local sees, sure = 0, true
	Node.Walk(node, function(n: SchemaNode)
		local kind = n.Kind
		if kind == "Timestamp" or (kind == "Wrap" and not n.Refine and not n.Name) then
			sees, sure = UNSEEN, false
		elseif sees == 0 and not n.Refine and not EXACT[kind] then
			sees = READ_BACK
		end
		if LIVE[kind] then
			sure = false
		end
	end)
	return sees, sure
end

local EMPTY = buffer.create(0)
local spare: Shapes.Reader? = nil

-- Only the server applies its inbound reference rules. Read references back as a client
-- would.
local function readBack(plan: any, s: Shapes.Stream, b: buffer, from: number, to: number, refAt: number): any
	local r: Shapes.Reader = spare or Reader.New()
	spare = nil -- a nested send can run in t.Custom Read
	Reader.Reset(r, b, from, to, s.Refs, s.RefN, "S2C")
	r.RefCursor = refAt
	r.GenericLeft = math.huge
	local st, c, value = Reader.ReadField(plan, r, from, 0, 0)
	local whole = st == 0 and r.FailStatus == 0 and c == to
	r.Buf, r.Refs = EMPTY, {}
	spare = r
	if not whole then
		error("expected a value that reads back from what was written", 0)
	end
	return value
end

local function acceptArrival(accept: (any) -> any, sent: any, arrives: any)
	local ok, why = pcall(accept, arrives)
	if not ok then
		local from, to = Validate.FormatValue(sent), Validate.FormatValue(arrives)
		local how = if from == to then "rounded, and without a metatable or other keys" else `as {to}`
		error(`{Signal.Text(why)}, got {from}, which arrives {how}`, 0)
	end
end

local compileField: (node: SchemaNode, dir: Shapes.Direction) -> any

local function same(value: any): any
	return value
end

-- Embedded header-bearing fields need a SCOPE1 with their own ceil(bits / 8) header
-- bytes.
local function embed(fp: any): any
	if fp.Bits == 0 then
		return fp
	end
	local hit = embedMemo[fp]
	if hit then
		return hit
	end
	local bytes = (fp.Bits + 7) // 8
	local p = {
		Op = Ops.SCOPE1,
		Field = fp,
		Bits = 0,
		HeaderBytes = bytes,
		HeaderLimit = Ops.Pow2[fp.Bits],
		Size = if fp.Size ~= nil then bytes + fp.Size else nil,
		Node = fp.Node,
	}
	embedMemo[fp] = p
	return p
end

-- Inline scopes take their header bits from an enclosing header or an array's bit row.
local function inline(P: any): any
	local hit = inlineMemo[P]
	if hit then
		return hit
	end
	local hb = P.HeaderBytes
	local p = table.clone(P)
	p.Bits = P.HeaderBits
	p.HeaderBytes = 0
	p.HeaderLimit = 1
	p.Block = P.Block - hb
	p.MinBlock = P.MinBlock - hb
	p.Size = if P.Size ~= nil then P.Size - hb else nil
	p.Inline = true
	inlineMemo[P] = p
	return p
end

local function hoisted(fp: any): any
	if fp.Op == Ops.STRUCT then
		return inline(fp)
	end
	local hit = inlineMemo[fp]
	if hit then
		return hit
	end
	local inner = inline(fp.Inner)
	local p = { Op = Ops.OPT, Inner = inner, InnerBits = inner.Bits, Bits = 1 + inner.Bits, Node = fp.Node }
	inlineMemo[fp] = p
	return p
end

local FLAT_OPS: { [number]: boolean } = {
	[Ops.VEC3] = true,
	[Ops.VEC3A] = true,
	[Ops.VEC3C] = true,
	[Ops.INST] = true,
	[Ops.ENUMH] = true,
	[Ops.ENUM8] = true,
	[Ops.ENUM16] = true,
	[Ops.LIT1] = true,
	[Ops.ENUMITEM] = true,
	[Ops.VARUINT] = true,
	[Ops.VARINT] = true,
	[Ops.NONE] = true,
}

-- Struct and tuple plans ------------------------------------------------------
-- Struct keys follow sorted field order. Tuple keys start at one. Analysis chooses
-- which fields share this header.
local function buildScope(
	keyList: { any },
	nodeList: { SchemaNode },
	dir: Shapes.Direction,
	isStruct: boolean,
	hoist: { boolean }?
): any
	local count = #keyList
	local flagKeys, flagKind, flagMask, flagPlan = {}, {}, {}, {}
	local boolKeys, boolMasks = {}, {}
	local ops, keys, subs, shifts = table.create(count), table.create(count), table.create(count), table.create(count)
	local fixedSizes: { number } = table.create(count) :: { number } -- 0 for variable fields
	local nflags, nbools, n = 0, 0, 0
	local bit = 0
	local fixedBytes = 0
	local allFixed = true
	local flat = true
	local pow2 = Ops.Pow2
	for index = 1, count do
		local key = keyList[index]
		local fp = compileField(nodeList[index], dir)
		if hoist and hoist[index] then
			fp = hoisted(fp)
		end
		local op = fp.Op
		local shift = 0
		local bits = fp.Bits
		if bits > 0 then
			shift = bit
			bit += bits
			local kind = if op == Ops.BOOLH then 1 elseif op == Ops.OPT and fp.InnerBits == 0 then 2 else 3
			local mask = pow2[shift] or 2 ^ shift
			nflags += 1
			flagKeys[nflags], flagKind[nflags], flagMask[nflags], flagPlan[nflags] = key, kind, mask, fp
			if kind == 1 then
				nbools += 1
				boolKeys[nbools], boolMasks[nbools] = key, mask
			end
		end
		if op ~= Ops.BOOLH then
			n += 1
			ops[n], keys[n], subs[n], shifts[n] = op, key, fp, shift
			local size = fp.Size
			if size ~= nil then
				fixedSizes[n] = size
				fixedBytes += size
			else
				fixedSizes[n] = 0
				allFixed = false
			end
			if not (SCALAR_OPS[op] or FLAT_OPS[op]) then
				flat = false
			end
		end
	end
	-- Reserve the fixed tail again after a variable field.
	local rest = table.create(n, 0)
	local acc = 0
	for i = n, 1, -1 do
		rest[i] = acc
		acc += fixedSizes[i]
	end
	local headerBytes = (bit + 7) // 8
	local block = headerBytes + fixedBytes
	local P: any = {
		Op = Ops.STRUCT,
		Bits = 0,
		HeaderBits = bit,
		HeaderBytes = headerBytes,
		HeaderLimit = pow2[bit],
		NFlags = nflags,
		FlagKeys = flagKeys,
		FlagKind = flagKind,
		FlagMask = flagMask,
		FlagPlan = flagPlan,
		NBools = nbools,
		BoolKeys = boolKeys,
		BoolMasks = boolMasks,
		N = n,
		Ops = ops,
		Keys = keys,
		Subs = subs,
		Shifts = shifts,
		Block = block,
		MinBlock = block,
		Rest = rest,
		RestMin = rest,
		Size = if allFixed then block else nil,
		Retained = 0,
		AllBools = nbools == nflags,
		-- Without a budget charge, a failed encode needs no rollback.
		Flat = flat,
		Node = nil,
	}
	if isStruct then
		local template = {}
		for index = 1, count do
			template[keyList[index]] = false
		end
		P.Template = table.freeze(template)
		P.Retained = Ops.TableRetained(count, 0)
	end
	return P
end

local function scalarPlan(node: SchemaNode): any?
	local kind = node.Kind
	local n = node :: any
	local op = BY_KIND[kind]
	if op and SCALAR_OPS[op] then
		return { Op = op, Size = Ops.Fixed[op], Bits = 0, Node = node }
	elseif kind == "Int" then
		local min, max = n.Min, n.Max
		local width = Size.ScalarSize(node) :: number
		return {
			Op = Ops.INT,
			Size = width,
			Width = width,
			Min = min,
			Max = max,
			Range = max - min,
			Bits = 0,
			Node = node,
		}
	elseif kind == "Float" then
		local min, max, step = n.Min, n.Max, n.Step
		-- A Vector3 stores 0.3 as about 0.30000001. Both sides read an outward-rounded
		-- f32 limit as the declared bound.
		local lo, hi = Ops.F32Down(min), Ops.F32Up(max)
		if step == nil then
			-- The bounds are at most 2^53 in magnitude, so accepted values stay finite
			-- as f32.
			return {
				Op = Ops.FLOAT,
				Size = 4,
				Min = min,
				Max = max,
				Lo = lo,
				Hi = hi,
				Clamp = n.Clamp == true,
				Bits = 0,
				Node = node,
			}
		end
		local steps = Ops.FloatSteps(min, max, step)
		local width = Ops.Width(steps)
		return {
			Op = Ops.QFLOAT,
			Size = width,
			Width = width,
			Min = min,
			Max = max,
			Lo = lo,
			Hi = hi,
			Step = step,
			Steps = steps,
			Clamp = n.Clamp == true,
			Bits = 0,
			Node = node,
		}
	elseif kind == "Clamp" then
		local p = table.clone(scalarPlan(n.Inner) :: any)
		p.Clamp = true
		p.Node = node
		return p
	end
	return nil
end

local function cframePlan(node: SchemaNode): any
	local n = node :: any
	local rotation = n.Rotation
	local pos: any = nil
	local posBytes = 12
	if n.Position ~= nil then
		pos = scalarPlan(n.Position)
		if pos.Op == Ops.F32 then
			pos = nil
		else
			posBytes = 3 * pos.Size
		end
	end
	local p: any = { Op = Ops.CFRAME, Rotation = rotation, Pos = pos, PosBytes = posBytes, Bits = 0, Node = node }
	if rotation == "Exact" then
		p.Size, p.MinBytes, p.MaxBytes = 48, 48, 48
	elseif rotation == "Aligned" then
		p.Size, p.MinBytes, p.MaxBytes = 1 + posBytes, 1 + posBytes, 1 + posBytes
	elseif rotation == "Quat" then
		local bits = n.Bits
		p.QuatBits = bits
		p.QuatBytes = (2 + 3 * bits + 7) // 8
		p.Size = p.QuatBytes + posBytes
		p.MinBytes, p.MaxBytes = p.Size, p.Size
	else
		p.MinBytes, p.MaxBytes = 1 + posBytes, 7 + posBytes
	end
	return p
end

local function membersPlan(node: SchemaNode): any
	local values = (node :: any).Values
	local count = #values
	local index: { [any]: number } = {}
	for i, v in values do
		index[v] = i - 1
	end
	local p: any = { Values = values, Index = index, Count = count, Node = node }
	if count == 1 then
		p.Op, p.Size, p.Bits = Ops.LIT1, 0, 0
	elseif count <= 16 then
		p.Op, p.Size, p.Bits = Ops.ENUMH, 0, Size.TagBits(count)
	elseif count <= 256 then
		p.Op, p.Size, p.Bits = Ops.ENUM8, 1, 0
	else
		p.Op, p.Size, p.Bits = Ops.ENUM16, 2, 0
	end
	return p
end

-- Field plans -----------------------------------------------------------------
local function computeField(node: SchemaNode, dir: Shapes.Direction): any
	local kind = node.Kind
	local n = node :: any
	local scalar = scalarPlan(node)
	if scalar then
		return scalar
	elseif kind == "Bool" then
		return { Op = Ops.BOOLH, Size = 0, Bits = 1, Node = node }
	elseif kind == "None" then
		return { Op = Ops.NONE, Size = 0, Bits = 0, Node = node }
	elseif kind == "VarUInt" or kind == "VarInt" then
		return { Op = BY_KIND[kind], Bits = 0, Node = node }
	elseif kind == "Enum" or kind == "Literal" then
		return membersPlan(node)
	elseif kind == "EnumItem" then
		local Enums = Modules.Loaded.Enums or Modules.Load("Enums")
		local groups = Enums.Groups(n.EnumName)
		return {
			Op = Ops.ENUMITEM,
			EnumName = n.EnumName,
			Resolve = Enums.Table,
			Groups = groups,
			ValueLimit = 128 ^ groups,
			Bits = 0,
			Node = node,
		}
	elseif kind == "Vector3" or kind == "Vector2" then
		local three = kind == "Vector3"
		local comp = n.Component
		if comp == nil or comp.Kind == "F32" then
			return { Op = if three then Ops.VEC3 else Ops.VEC2, Size = if three then 12 else 8, Bits = 0, Node = node }
		end
		local cp = scalarPlan(comp) :: any
		if three and cp.Op == Ops.ANGLE then
			return { Op = Ops.VEC3A, Size = 6, Bits = 0, Node = node }
		end
		local dims = if three then 3 else 2
		return { Op = if three then Ops.VEC3C else Ops.VEC2C, Comp = cp, Size = dims * cp.Size, Bits = 0, Node = node }
	elseif kind == "CFrame" then
		return cframePlan(node)
	elseif
		kind == "Color3"
		or kind == "Color3Hdr"
		or kind == "UDim"
		or kind == "UDim2"
		or kind == "BrickColor"
		or kind == "NumberRange"
		or kind == "DateTime"
	then
		local op = BY_KIND[kind]
		return { Op = op, Size = Ops.Fixed[op], Bits = 0, Node = node }
	elseif kind == "Ticket" then
		return { Op = Ops.TICKET, Size = Ops.Fixed[Ops.TICKET], Scope = n.Scope, Bits = 0, Node = node }
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		return {
			Op = if kind == "NumberSequence" then Ops.NUMSEQ else Ops.COLSEQ,
			MaxLength = n.MaxLength,
			Bits = 0,
			Node = node,
		}
	elseif kind == "String" or kind == "Buffer" then
		local compact = if n.Compact then Modules.Loaded.Compact or Modules.Load("Compact") else nil
		return {
			Op = if compact then Ops.COMPACT elseif kind == "String" then Ops.STRING else Ops.BUFFER,
			Write = compact and compact.Write,
			Read = compact and compact.Read,
			MaxLength = n.MaxLength,
			MinLength = n.MinLength or 0,
			Policy = kind == "String" and dir == "C2S",
			AllowControl = n.AllowControl == true,
			NoRichText = n.NoRichText == true,
			Bits = 0,
			Node = node,
		}
	elseif kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref" then
		local policy = if kind == "Ref" then n.Policy else nil
		local bind = dir == "C2S" and not (policy ~= nil and policy.Bind == false)
		return {
			Op = Ops.INST,
			ClassName = n.ClassName,
			C2S = dir == "C2S",
			Bind = bind,
			Policy = if policy and (policy.Within ~= nil or policy.Owner ~= nil) then policy else nil,
			Size = if bind then WIRE.BindTagBytes else 0,
			Bits = 0,
			Node = node,
		}
	elseif kind == "Handle" then
		return { Op = Ops.HANDLE, ClassName = n.ClassName, Size = 0, Bits = 0, Node = node }
	elseif kind == "Optional" then
		local inner = compileField(n.Inner, dir)
		return { Op = Ops.OPT, Inner = inner, InnerBits = inner.Bits, Bits = 1 + inner.Bits, Node = node }
	elseif kind == "Array" then
		local item = n.Item
		local ik = item.Kind
		local itemNode = if ik == "Optional" then item.Inner else item
		local itemPlan = embed(compileField(itemNode, dir))
		local itemSize = Size.Of(item, dir)
		local elemRefs: number? = nil
		if ik ~= "Bool" and ik ~= "Optional" and itemSize.MinSize == 0 then
			elemRefs = minRefs(item) -- positive by the definition check
		end
		local p: any = {
			Op = Ops.ARRAY,
			Item = itemPlan,
			MaxLength = n.MaxLength,
			MinLength = n.MinLength or 0,
			-- Remaining references bound zero-byte elements sent by the server.
			MinElemBits = if elemRefs ~= nil then 0 else itemSize.MinElemBits,
			MinElemRefs = elemRefs,
			Bools = ik == "Bool",
			Optional = ik == "Optional",
			ItemSize = if ik ~= "Bool" and ik ~= "Optional" then itemPlan.Size else nil,
			Bits = 0,
			Node = node,
		}
		local rowBits = Analysis.Of(node).RowBits
		if rowBits > 0 then
			-- A single bit row follows the array count and precedes all element bodies.
			p.RowBits = rowBits
			p.Row = inline(itemPlan)
			p.ItemSize = p.Row.Size
			p.MinElemBits = 8 * (itemSize :: any).Body + rowBits
			p.Layout = Columnar.Layout(itemPlan, dir)
		elseif ik == "Struct" and itemPlan.HeaderBits == 0 then
			p.Layout = Columnar.Layout(itemPlan, dir)
		end
		return p
	elseif kind == "Map" or kind == "Set" then
		local key = embed(compileField(n.Key, dir))
		local rounded: { [string]: any } = {}
		local merge = roundedKeys(key, rounded)
		if rounded.Converted and Size.Of(n.Key, dir).Refs > 0 then
			rounded = {} -- equal bytes may name two Instances
		end
		local value: any = nil
		local minEntry = Size.MinSize(n.Key, dir)
		if kind == "Map" then
			value = embed(compileField(n.Value, dir))
			minEntry += Size.MinSize(n.Value, dir)
		end
		local entryRefs: number? = nil
		if minEntry == 0 then
			entryRefs = minRefs(n.Key) + (if kind == "Map" then minRefs(n.Value) else 0)
		end
		return {
			Op = if kind == "Map" then Ops.MAP else Ops.SET,
			Key = key,
			Value = value,
			MaxLength = n.MaxLength,
			MinLength = n.MinLength or 0,
			MinEntryBits = 8 * minEntry,
			RoundedKey = if next(rounded) then rounded else nil,
			KeysMerge = merge,
			-- For zero-byte entries, divide the remaining frame references by
			-- MinEntryRefs to bound the count.
			MinEntryRefs = entryRefs,
			Bits = 0,
			Node = node,
		}
	elseif kind == "Struct" then
		local order = n.FieldOrder
		local fields = n.Fields
		local nodes = table.create(#order) :: { SchemaNode }
		for i, key in order do
			nodes[i] = fields[key]
		end
		local P = buildScope(order, nodes, dir, true, Analysis.Of(node).Hoist)
		P.Node = node
		return P
	elseif kind == "Variant" then
		local order = n.CaseOrder
		local count = #order
		local cases, names, index = table.create(count), table.create(count), {}
		for i, name in order do
			cases[i] = embed(compileField(n.Cases[name], dir))
			names[i] = name
			index[name] = i - 1
		end
		local tagBits = Size.TagBits(count)
		return {
			Op = Ops.VARIANT,
			Cases = cases,
			Names = names,
			Index = index,
			Count = count,
			TagBits = if count <= 16 then tagBits else 0,
			Bits = if count <= 16 then tagBits else 0,
			Node = node,
		}
	elseif kind == "Either" then
		local a = compileField(n.A, dir)
		local b = compileField(n.B, dir)
		return {
			Op = Ops.EITHER,
			A = a,
			B = b,
			WA = a.Bits,
			WB = b.Bits,
			ClassA = Validate.TypeClasses(n.A),
			ClassB = Validate.TypeClasses(n.B),
			Bits = 1 + a.Bits + b.Bits,
			Node = node,
		}
	elseif kind == "Result" then
		local ok = compileField(n.Ok, dir)
		local err = compileField(n.Err, dir)
		return {
			Op = Ops.RESULT,
			OkPlan = ok,
			ErrPlan = err,
			WO = ok.Bits,
			WE = err.Bits,
			Bits = 1 + ok.Bits + err.Bits,
			Node = node,
		}
	elseif kind == "Unknown" then
		return { Op = Ops.UNKNOWN, MaxLength = n.MaxLength, Bits = 0, Node = node }
	elseif kind == "Custom" then
		local spec = n.Custom
		return {
			Op = Ops.CUSTOM,
			Spec = spec,
			C2S = dir == "C2S",
			Bits = 0,
			Size = if spec.MinSize == spec.MaxSize then spec.MinSize else nil,
			Node = node,
		}
	elseif kind == "Wrap" then
		local inner = embed(compileField(n.Inner, dir))
		local toWire, encode, unsure = n.ToWire, nil, false
		if n.Refine then
			-- The inner codec writes first so t.Refine checks only values it accepts.
			local accept = toWire
			local sees, sure = foresight(n.Inner)
			toWire, unsure = same, not sure
			encode = function(plan: any, s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
				local st
				local from, refAt = c, s.RefN
				b, c, st = Writer.WriteValue(plan, s, b, c, v)
				if st == nil then
					if sees == READ_BACK then
						acceptArrival(accept, v, readBack(plan, s, b, from, c, refAt))
					else
						accept(v)
					end
				end
				return b, c, st
			end
		end
		return {
			Op = Ops.WRAP,
			Inner = inner,
			ToWire = toWire,
			Encode = encode,
			Unsure = unsure,
			FromWire = n.FromWire,
			Bits = 0,
			Node = node,
		}
	end

	return error(`{PREFIX}unsupported codec {describe(node)}`, 0)
end

function compileField(node: SchemaNode, dir: Shapes.Direction): any
	local cache = fieldMemo[dir]
	local hit = cache[node]
	if hit then
		return hit
	end
	local p = computeField(node, dir)
	cache[node] = p
	return p
end

-- Codec construction ----------------------------------------------------------
local function encoderFor(P: any): Shapes.EncodeFn
	return Writer.Encoder(P)
end

local function decoderFor(P: any): Shapes.DecodeFn
	return Reader.Decoder(P)
end

local function explainNothing(): string?
	return nil
end

local pendingNames: { [any]: { string } } = setmetatable({}, { __mode = "k" }) :: any

local function refusing(misnamed: (...any) -> boolean, encode: Shapes.EncodeFn, tuple: boolean): Shapes.EncodeFn
	if tuple then
		return function(s: Shapes.Stream, b: buffer, c: number, ...: any): (buffer, number, number?)
			if misnamed(...) then
				return b, c, Const.Status.EncodeFail
			end
			return encode(s, b, c, ...)
		end
	end
	return function(s: Shapes.Stream, b: buffer, c: number, value: any): (buffer, number, number?)
		if misnamed(value) then
			return b, c, Const.Status.EncodeFail
		end
		return encode(s, b, c, value)
	end
end

-- In Studio, a likely misspelling of an optional field stops the encode and names the
-- field.
local function checkNames(
	fields: { [string]: any },
	nodes: { SchemaNode },
	root: (i: number) -> string
): { [string]: any }
	local checks: { [number]: (v: any) -> boolean }, last = {}, 0
	if Env.CheckNames or Env.IsStudio() then -- Net.Encode may precede the first runtime
		for i, node in nodes do
			local names = Validate.NameCheck(node)
			if names then
				checks[i], last = names, i
			end
		end
	end
	if last == 0 then
		return fields
	end
	local misnamed: (...any) -> boolean = if last == 1
		then checks[1]
		else function(...: any): boolean
			for i, names in checks do
				if names((select(i, ...))) then
					return true
				end
			end
			return false
		end
	fields.Misnamed = misnamed
	fields.Encode = refusing(misnamed, fields.Encode, #nodes > 1)
	for _, name in { "Explain", "ExplainNoValue" } do
		local explain = fields[name]
		fields[name] = function(...: any): string?
			local why = explain(...)
			for i in checks do
				why = why or Validate.Misnamed(nodes[i], (select(i, ...)), root(i))
			end
			return why
		end
	end
	return fields
end

local function materialize(codec: any): { [string]: any }
	loadCodec()
	local dir = codec.Direction
	if codec.Tuple then
		local nodes: { SchemaNode } = codec.Args
		local count = #nodes
		local names = pendingNames[codec]
		pendingNames[codec] = nil
		local keys = table.create(count)
		for i = 1, count do
			keys[i] = i
		end
		local P = buildScope(keys, nodes, dir, false, Analysis.Tuple(nodes, false).Hoist)
		local encode = Arity.Encoder(count, P)
		local function root(i: number): string
			local name = names and names[i]
			return if name then `argument {i} ({name})` else `argument {i}`
		end
		local function explain(withValue: boolean, ...: any): string?
			for i, node in nodes do
				local v = select(i, ...)
				local message = if withValue
					then Validate.Explain(node, v, root(i), dir)
					else Validate.ExplainNoValue(node, v, root(i), dir)
				if message then
					return message
				end
			end
			return nil
		end
		return checkNames({
			-- Plain tuples charge no budget, so they need no rollback wrapper.
			Encode = if Arity.Plain(P)
				then encode
				else function(s: Shapes.Stream, b: buffer, c: number, ...: any): (buffer, number, number?)
					local heap, generic = s.Heap, s.GenericLeft
					local b2, c2, st = encode(s, b, c, ...)
					if st then
						s.Heap = heap
						s.GenericLeft = generic
					end
					return b2, c2, st
				end,
			Decode = Arity.Decoder(count, P),
			Explain = function(...: any): string?
				return explain(true, ...)
			end,
			ExplainNoValue = function(...: any): string?
				return explain(false, ...)
			end,
			Private = { Plan = P },
		}, nodes, root)
	end
	local node: SchemaNode = codec.Node
	if node.Kind == "None" then
		return {
			Encode = Arity.Encoder(0, {}),
			Decode = Arity.Decoder(0, {}),
			Explain = explainNothing,
			ExplainNoValue = explainNothing,
			Private = { Plan = { Op = Ops.NONE } },
		}
	end
	local P = embed(compileField(node, dir))
	return checkNames({
		Encode = encoderFor(P),
		Decode = decoderFor(P),
		Explain = function(value: any): string?
			return Validate.Explain(node, value, "data", dir)
		end,
		ExplainNoValue = function(value: any): string?
			return Validate.ExplainNoValue(node, value, "data", dir)
		end,
		Private = { Plan = P },
	}, { node }, function()
		return "data"
	end)
end

local LAZY_FIELDS: { [string]: boolean } =
	{ Encode = true, Decode = true, Explain = true, ExplainNoValue = true, Misnamed = true, Private = true }
local frozenFields: { [any]: { [string]: any } } = setmetatable({}, { __mode = "k" }) :: any

local Lazy = {}
Lazy.__index = function(codec: any, key: any): any
	if not LAZY_FIELDS[key] then
		return nil
	end
	local fields = frozenFields[codec]
	if fields == nil then
		fields = materialize(codec)
		if table.isfrozen(codec) then
			frozenFields[codec] = fields
		else
			for name, value in fields do
				rawset(codec, name, value)
			end
			setmetatable(codec, nil)
		end
	end
	return (fields :: { [string]: any })[key]
end

-- Arithmetic on tables or userdata can run metamethods, so Stream also checks argument
-- types.
local ENCODE_MODE: { [string]: "Plain" | "Numeric" } = {
	None = "Plain",
	Bool = "Plain",
	U8 = "Numeric",
	U16 = "Numeric",
	U24 = "Plain",
	U32 = "Plain",
	I8 = "Plain",
	I16 = "Plain",
	I24 = "Plain",
	I32 = "Plain",
	VarUInt = "Plain",
	VarInt = "Plain",
	F16 = "Plain",
	F24 = "Plain",
	F32 = "Numeric",
	F64 = "Plain",
	RawF32 = "Plain",
	RawF64 = "Plain",
	Int = "Plain",
	Float = "Plain",
	Angle = "Plain",
	Timestamp = "Plain",
	String = "Plain",
	Buffer = "Plain",
	Vector3 = "Plain",
	Enum = "Plain",
	Literal = "Plain",
}

-- Direct struct encoders need safe field reads. Stream checks numbers and required
-- vectors before arithmetic. Other eligible kinds check their own inputs.
local DIRECT_FIELD: { [string]: number } =
	{ Bool = 2, String = 2, Buffer = 2, Enum = 2, Literal = 2, Clamp = 1, Vector3 = 3 }
for kind in ENCODE_MODE do
	if DIRECT_FIELD[kind] == nil and kind ~= "None" then
		DIRECT_FIELD[kind] = 1
	end
end

-- Direct sends ----------------------------------------------------------------
local function numberFields(node: SchemaNode): boolean
	if node.Kind ~= "Struct" then
		return false
	end
	local n = node :: any
	for _, key in n.FieldOrder do
		local field = n.Fields[key]
		local class = DIRECT_FIELD[(if field.Kind == "Optional" then field.Inner else field).Kind]
		if class == nil or (class == 3 and field.Kind == "Optional") then
			return false
		end
	end
	return true
end

local frozenKeys: { [any]: { any } } = setmetatable({}, { __mode = "k" }) :: any
local frozenChecked: { [any]: Shapes.EncodeFn | false } = setmetatable({}, { __mode = "k" }) :: any

--- Direct senders use separate lists of required numbers, optional numbers and vectors.
--- A fourth list holds both strings and buffers. The final result is the maximum body
--- size in bytes after subtracting their capacities.
function Compile.NumberKeys(
	codec: CompiledCodec
): ({ string }, { string } | false, { string } | false, { string } | false, number)
	local memo = frozenKeys[codec]
	if memo ~= nil then
		return memo[1], memo[2], memo[3], memo[4], memo[5]
	end
	local n = codec.Node :: any
	local order: { string } = n.FieldOrder
	local required: { string } = order -- reuse field order while every field is a required number
	local optional: { string } | false = false
	local vectors: { string } | false = false
	local texts: { string } | false = false
	-- Subtract each string and buffer limit to leave the maximum size of the rest of
	-- the body.
	local room = codec.Size.MaxSize :: number
	for i, key in order do
		local field = n.Fields[key]
		local maybe = field.Kind == "Optional"
		local inner = if maybe then field.Inner else field
		local class = DIRECT_FIELD[inner.Kind]
		local number = class == 1
		if (inner.Kind == "String" or inner.Kind == "Buffer") and inner.MaxLength > 0 then
			local list = texts or {}
			table.insert(list, key)
			texts = list
			room -= inner.MaxLength
		end
		if class == 3 then
			local list = vectors or {}
			table.insert(list, key)
			vectors = list
		end
		if required == order and (maybe or not number) then
			required = table.move(order, 1, i - 1, 1, {}) -- required numbers seen so far
		end
		if number and maybe then
			local list = optional or {}
			table.insert(list, key)
			optional = list
		elseif number and required ~= order then
			table.insert(required, key)
		end
	end
	if table.isfrozen(codec) then
		frozenKeys[codec] = { required, optional, vectors, texts, room }
	else
		rawset(codec :: any, "_Numbers", required)
		rawset(codec :: any, "_MaybeNumbers", optional)
		rawset(codec :: any, "_Vectors", vectors)
		rawset(codec :: any, "_Texts", texts)
		rawset(codec :: any, "_Room", room)
	end
	return required, optional, vectors, texts, room
end

--- Struct encoders and some fixed-size encoders can perform Stream's checks as they
--- write each field. If no such encoder is available or it refuses a value, Stream
--- checks and encodes the value itself.
function Compile.Checked(codec: CompiledCodec): Shapes.EncodeFn | false
	local memo = frozenChecked[codec]
	if memo ~= nil then
		return memo
	end
	local P = codec.Private.Plan -- materialise the plan first to load Writer
	local checked: any = false
	if codec._EncodeMode == "Struct" then
		checked = Writer.FlatStruct(P, true) or Writer.Checked(P)
	elseif
		(codec._EncodeMode == "Plain" or codec._EncodeMode == "Numeric")
		and not codec.Tuple
		and codec.Size.Fixed
	then
		checked = Arity.Atom(P) or false
	end
	if checked and codec.Misnamed ~= nil then
		checked = refusing(codec.Misnamed, checked, false)
	end
	if table.isfrozen(codec) then
		frozenChecked[codec] = checked
	else
		rawset(codec :: any, "_Checked", checked)
	end
	return checked
end

function Compile.Payload(node: SchemaNode, options: CompileOptions): CompiledCodec
	local dir = options.Direction
	local path = options.Path
	check(node, path, nil)
	local size = Size.Of(node, dir)
	local codec: any = {
		Path = path,
		Direction = dir,
		Node = node,
		Tuple = false,
		Arity = if node.Kind == "None" then 0 else 1,
		Size = size,
		HeapCharge = size.MaxRetained,
		_EncodeMode = if size.MaxSize ~= nil and numberFields(node)
			then "Struct"
			elseif node.Kind == "Array" and (node :: any).Item.Kind == "Bool" then "Bools"
			else ENCODE_MODE[node.Kind],
	}
	return setmetatable(codec, Lazy) :: any
end

function Compile.Args(nodes: { SchemaNode }, options: CompileOptions): CompiledCodec
	local dir = options.Direction
	local path = options.Path
	local count = #nodes
	if count > WIRE.MaxArgs then
		defineError(path, `a tuple takes at most {WIRE.MaxArgs} arguments, got {count}`)
	end
	local bits = 0
	local encodeMode: ("Plain" | "Numeric")? = if count >= 1 and count <= 2 then "Numeric" else "Plain"
	for i, node in nodes do
		check(node, path, i)
		bits += Size.Bits(node)
		local fieldMode = ENCODE_MODE[node.Kind]
		if encodeMode ~= nil and fieldMode ~= "Numeric" then
			encodeMode = fieldMode
		end
	end
	if bits > MAX_HEADER_BITS then
		defineError(
			path,
			`needs {bits} header bits (one per Bool or Optional, plus enum tags); a struct holds at most {MAX_HEADER_BITS}: move some fields into a nested struct`
		)
	end
	local size = Size.OfArgs(nodes, dir)
	local codec: any = {
		Path = path,
		Direction = dir,
		Args = nodes,
		Tuple = true,
		Arity = count,
		Size = size,
		HeapCharge = size.MaxRetained,
		_EncodeMode = encodeMode,
	}
	local names = (options :: any).ArgNames :: { string }?
	if names then
		pendingNames[codec] = names
	end
	return setmetatable(codec, Lazy) :: any
end

-- Datagram sizes --------------------------------------------------------------
function Compile.DatagramCost(codec: CompiledCodec, idBytes: number, lane: "U" | "V"): number
	local size = codec.Size
	local maxSize = size.MaxSize or 0
	local refs = size.Refs
	local cost = idBytes + maxSize + WIRE.RefReserve * refs
	if lane == "V" then
		cost += Size.VarIntLength(maxSize * 2 + (if refs > 0 then 1 else 0)) + (if refs > 0 then 1 else 0)
	end
	return cost
end

local scanNode: (node: SchemaNode, visit: (node: SchemaNode) -> ()) -> ()

local function scanInto(child: SchemaNode, segment: number, text: any, visit: (node: SchemaNode) -> ())
	depth += 1
	segKind[depth], segText[depth] = segment, text
	scanNode(child, visit)
	depth -= 1
end

function scanNode(node: SchemaNode, visit: (node: SchemaNode) -> ())
	visit(node)
	local n = node :: any
	local kind = node.Kind
	if kind == "Struct" then
		for _, key in n.FieldOrder do
			scanInto(n.Fields[key], 2, key, visit)
		end
	elseif kind == "Array" then
		scanInto(n.Item, 0, "[]", visit)
	elseif kind == "Map" then
		scanInto(n.Key, 0, "[key]", visit)
		scanInto(n.Value, 0, "[value]", visit)
	elseif kind == "Set" then
		scanInto(n.Key, 0, "[key]", visit)
	elseif kind == "Optional" or kind == "Clamp" or kind == "Wrap" then
		scanNode(n.Inner, visit)
	elseif kind == "Either" then
		scanInto(n.A, 0, ".A", visit)
		scanInto(n.B, 0, ".B", visit)
	elseif kind == "Result" then
		scanInto(n.Ok, 0, ".Value", visit)
		scanInto(n.Err, 0, ".Error", visit)
	elseif kind == "Variant" then
		for _, name in n.CaseOrder do
			scanInto(n.Cases[name], 2, name, visit)
		end
	elseif kind == "Vector3" or kind == "Vector2" then
		if n.Component then
			scanNode(n.Component, visit)
		end
	elseif kind == "CFrame" then
		if n.Position then
			scanNode(n.Position, visit)
		end
	end
end

local function scanCodec(codec: CompiledCodec, fullName: string, visit: (node: SchemaNode) -> ())
	rootPath = fullName
	if codec.Tuple then
		for i, node in codec.Args :: { SchemaNode } do
			depth = 1
			segKind[1], segText[1] = 3, i
			scanNode(node, visit)
		end
	else
		depth = 0
		scanNode(codec.Node :: SchemaNode, visit)
	end
	depth = 0
end

local function largestArray(codec: CompiledCodec, fullName: string): (any?, number)
	local best, bestBytes = nil, 0
	local dir = codec.Direction
	scanCodec(codec, fullName, function(node: SchemaNode)
		if node.Kind == "Array" then
			local bytes = Size.Of(node, dir).MaxSize or 0
			if bytes > bestBytes then
				best, bestBytes = node, bytes
			end
		end
	end)
	return best, bestBytes
end

local function checkDatagram(member: Shapes.MemberRecord, codec: CompiledCodec)
	local opts = member.Options
	local delivery = opts.Delivery
	if delivery == "Reliable" or opts.Chunk then
		return
	end
	local unordered = delivery == "Unordered"
	-- Budget two ID bytes even for Hot members because allocation can force a cold ID.
	-- Unordered records carry four extra bytes and bypass broadcast.
	local idBytes = if unordered then 6 else 2
	local maxSize = codec.Size.MaxSize or 0
	local lanes: { { any } } = if codec.Direction == "S2C" and not unordered
		then { { "V", WIRE.DatagramCheckV, "broadcast" }, { "U", WIRE.DatagramCheckU, "unicast" } }
		else { { "U", WIRE.DatagramCheckU, "unicast" } }
	for _, lane in lanes do
		local cost = Compile.DatagramCost(codec, idBytes, lane[1])
		if cost > lane[2] then
			local room = lane[2] - (cost - maxSize)
			local kindWord = if delivery == "Latest"
				then "a latest"
				elseif unordered then "an unordered"
				else "an unreliable"
			local hint = ""
			local array, arrayBytes = largestArray(codec, member.FullName)
			if array then
				local n = array :: any
				local each = math.max(Size.Of(n.Item, codec.Direction).MaxSize or 1, 1)
				local over = maxSize - room
				local lowered = n.MaxLength - math.ceil(over / each)
				if lowered >= 0 and arrayBytes > over then
					hint = `Lower t.Array(..., {n.MaxLength}) to <= {lowered}, or use Delivery = "Reliable".`
				end
			end
			if hint == "" then
				hint = `Use a smaller schema, or Delivery = "Reliable".`
			end
			sizeError(
				member.FullName,
				`can encode to {commas(maxSize)} B; {kindWord} event must fit one datagram ({commas(room)} B for this record on the {lane[3]} lane). {hint}`
			)
		end
	end
end

local function heaviest(codec: CompiledCodec, fullName: string): SchemaNode
	local dir = codec.Direction
	local best: SchemaNode = if codec.Tuple then (codec.Args :: { SchemaNode })[1] else codec.Node :: SchemaNode
	local bestRetained = -1
	scanCodec(codec, fullName, function(node: SchemaNode)
		local kind = node.Kind
		if kind == "Array" or kind == "Map" or kind == "Set" or kind == "String" or kind == "Buffer" then
			local retained = Size.Of(node, dir).MaxRetained
			if retained > bestRetained then
				best, bestRetained = node, retained
			end
		end
	end)
	return best
end

-- Member limits ---------------------------------------------------------------
local function checkCodec(
	member: Shapes.MemberRecord,
	codec: CompiledCodec,
	options: { Studio: boolean, Warn: (string, string) -> () }
)
	local name = member.FullName
	local opts = member.Options
	local size = codec.Size
	local maxSize = size.MaxSize or 0
	local dir = codec.Direction
	local c2s = dir == "C2S"
	if c2s then
		-- CallClient takes no RateLimit, so the error for a large response cannot
		-- suggest Upload as the one below does.
		if member.Kind == "CallClient" and maxSize > WIRE.C2SUploadSize then
			sizeError(
				name,
				`response can encode to {commas(maxSize)} B; CallClient responses are capped at {commas(
					WIRE.C2SUploadSize
				)} B. Use a smaller response schema.`
			)
		end
		-- Size.Generic marks schemas with generic codecs. Each such codec needs
		-- explicit permission to read client bytes.
		if size.Generic and not (opts.AllowUnknown and opts.AllowCustom) then
			local kind = member.Kind
			local where = if kind == "CallClient"
				then "in a CallClient response (the client sends it)"
				elseif kind == "Call" then "in a Call request (the client sends it)"
				else "on client->server events"
			scanCodec(codec, name, function(node: SchemaNode)
				if node.Kind == "Unknown" and not opts.AllowUnknown then
					defineError(here(), `t.Unknown is not allowed {where} (set AllowUnknown = true)`)
				elseif node.Kind == "Custom" and not opts.AllowCustom then
					defineError(here(), `t.Custom is not allowed {where} (set AllowCustom = true)`)
				end
			end)
		end
		if maxSize > WIRE.C2SMaxSize then
			sizeError(
				name,
				`can encode to {commas(maxSize)} B; client->server events are capped at {commas(WIRE.C2SMaxSize)} B.`
			)
		end
		if maxSize > WIRE.C2SUploadSize then
			local rate = opts.RateLimit
			if not (rate and Presets.IsUploadOrStricter(rate)) then
				local upload = Defaults.RatePresets.Upload
				sizeError(
					name,
					`can encode to {commas(maxSize)} B; client->server events above {commas(WIRE.C2SUploadSize)} B need RateLimit = "Upload" (at most {upload.PerSecond} per second, burst {upload.Burst}).`
				)
			end
		end
		if size.MaxRetained > WIRE.C2SMaxRetained or size.Amp > WIRE.AmpError then
			local node = heaviest(codec, name)
			local nodeSize = Size.Of(node, dir)
			defineError(
				name,
				`{describe(node)} can retain {bytesText(nodeSize.MaxRetained)} from {bytesText(nodeSize.MaxSize or 0)} on the wire; lower the max or send a buffer.`
			)
		elseif size.Amp > WIRE.AmpWarn and size.MaxRetained > WIRE.AmpWarnRetained and options.Studio then
			options.Warn(
				"DEFINE_ADVISORY",
				`{PREFIX}{name}: decoding can retain up to {math.floor(size.Amp)} bytes per wire byte (above {WIRE.AmpWarn}); consider a buffer or smaller containers.`
			)
		end
	end
	local refCap = if c2s then WIRE.RefsC2S else WIRE.RefsS2C
	if size.Refs > refCap then
		local worst: SchemaNode = if codec.Tuple then (codec.Args :: { SchemaNode })[1] else codec.Node :: SchemaNode
		scanCodec(codec, name, function(node: SchemaNode)
			if
				(node.Kind == "Array" or node.Kind == "Map" or node.Kind == "Set")
				and Size.Of(node, dir).Refs > refCap
			then
				worst = node
			end
		end)
		local side = if c2s then "client->server" else "server->client"
		defineError(
			name,
			`{describe(worst)} can carry {size.Refs} refs; {side} frames carry at most {refCap}. Lower the max or use t.Handle.`
		)
	end
	if size.Refs > 0 then
		-- A record with references cannot be fragmented. It must fit in one reliable
		-- frame even with maximum overhead.
		local room = WIRE.MaxRelFrame - 11 - 6
		if maxSize > room then
			sizeError(
				name,
				`can encode to {commas(maxSize)} B with Instance refs; a record with refs is never fragmented and must fit one reliable frame ({commas(
					room
				)} B). Lower the max or use t.Handle.`
			)
		end
	end
	if options.Studio then
		scanCodec(codec, name, function(node: SchemaNode)
			local n = node :: any
			if c2s and n.LengthDefaulted then
				options.Warn(
					"DEFINE_DEFAULT_MAX",
					`{PREFIX}{here()}: {describe(node)} uses the default max ({commas(n.MaxLength)}) on a client->server event; give it an explicit max.`
				)
			elseif not c2s and node.Kind == "Float" and n.Step and not n.Clamp then
				options.Warn(
					"DEFINE_ADVISORY",
					`{PREFIX}{here()}: {describe(node)} drops server->client values outside its range on live servers; add \{ Clamp = true \} if saturating is acceptable.`
				)
			end
		end)
	end
	checkDatagram(member, codec)
end

local SCALAR_KINDS: { [string]: boolean } = {
	U8 = true,
	U16 = true,
	U24 = true,
	U32 = true,
	I8 = true,
	I16 = true,
	I24 = true,
	I32 = true,
	VarUInt = true,
	VarInt = true,
	Int = true,
	String = true,
	Enum = true,
	Literal = true,
	EnumItem = true,
	Bool = true,
	F32 = true,
	F64 = true,
	Float = true,
}

-- StreamingEnabled can delay a required S2C Instance beyond its containing message.
local function streamingEnabled(): boolean
	local ok, value = pcall(function()
		return (workspace :: any).StreamingEnabled == true
	end)
	return ok and value == true
end

local function checkGroup(
	member: Shapes.MemberRecord,
	group: { [string]: CompiledCodec }?,
	options: { Studio: boolean, Warn: (code: string, message: string) -> () }
)
	if group then
		local c2s, s2c = group.C2S, group.S2C
		if c2s then
			checkCodec(member, c2s, options)
		end
		if s2c then
			checkCodec(member, s2c, options)
		end
	end
end

local function streamingAdvisories(
	member: Shapes.MemberRecord,
	group: { [string]: CompiledCodec }?,
	warn: (code: string, message: string) -> ()
)
	local codec = group and group.S2C
	if codec then
		local outcome = if group == member.Response
			then "the call then fails with BadResponse"
			else "it is then dropped"
		local optional: SchemaNode? = nil
		scanCodec(codec, member.FullName, function(node: SchemaNode)
			local kind = node.Kind
			local held = node == optional -- missing optional references arrive as nil
			optional = if kind == "Optional" then (node :: any).Inner else nil
			if not held and (kind == "Instance" or kind == "Player" or kind == "AnyInstance" or kind == "Ref") then
				warn(
					"DEFINE_ADVISORY",
					`{PREFIX}{here()}: {describe(node)} can arrive before its Instance under StreamingEnabled ({outcome}); consider t.Handle or t.Optional.`
				)
			end
		end)
	end
end

function Compile.CheckMember(
	member: Shapes.MemberRecord,
	options: { Studio: boolean, Warn: (code: string, message: string) -> () }
): ()
	local payload, request, response = member.Payload :: any, member.Request :: any, member.Response :: any
	checkGroup(member, payload, options)
	checkGroup(member, request, options)
	checkGroup(member, response, options)
	local key = member.Options.LatestKey
	if key ~= nil then
		local schema = member.Schema
		local field = if schema and schema.Kind == "Struct" then (schema.Fields :: any)[key] else nil
		if field == nil or not SCALAR_KINDS[field.Kind] then
			defineError(
				member.FullName,
				`LatestKey '{tostring(key)}' must name a top-level field of the payload struct holding a number, string, boolean or enum`
			)
		end
	end
	if options.Studio and streamingEnabled() then
		streamingAdvisories(member, payload, options.Warn)
		streamingAdvisories(member, request, options.Warn)
		streamingAdvisories(member, response, options.Warn)
	end
end

Compile.Field = function(node: SchemaNode, direction: Shapes.Direction): any
	loadCodec()
	check(node, "schema", nil)
	return compileField(node, direction)
end

return Compile
