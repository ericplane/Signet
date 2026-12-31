--!optimize 2
--!strict
-- Codec plans share these opcodes, field layouts, memory charges and float helpers.

local Heap = require(script.Parent.Heap)

local Ops = {}

Ops.U8 = 1
Ops.U16 = 2
Ops.F32 = 3
Ops.VEC3 = 4 -- three f32 components of a Vector3 in 12 bytes
Ops.VEC3A = 5 -- three t.Angle components of a Vector3 in 6 bytes
-- An Instance takes no bytes except for its two-byte client-to-server binding tag. The
-- plan holds ClassName, Bind, Policy and Inbound.
Ops.INST = 6
Ops.U32 = 7
Ops.I8 = 8
Ops.I16 = 9
Ops.I32 = 10
Ops.F64 = 11
Ops.ANGLE = 12 -- u16 angle modulo 2 pi
Ops.INT = 13 -- Min, Range (max - min), Width 1/2/3/4/7
Ops.QFLOAT = 14 -- Min, Max, Lo, Hi, Step, Steps, Width, Clamp
-- The NaN-safe f32 range check accepts outward-rounded Lo and Hi and reads them as Min
-- and Max. Clamp controls values outside the range.
Ops.FLOAT = 15
Ops.F16 = 16 -- Clamp
Ops.F24 = 17 -- Clamp
Ops.U24 = 18
Ops.I24 = 19
Ops.RAWF32 = 20
Ops.RAWF64 = 21
Ops.VEC3C = 22 -- Vector3 component plan Comp and width CSize
Ops.VEC2 = 23 -- Vector2 of two f32
Ops.VEC2C = 24 -- Vector2 with a component plan
Ops.TIMESTAMP = 25 -- milliseconds modulo 2^24 in three bytes
-- For 17 to 256 members, t.Enum and t.Literal use a u8 index. The plan stores Values,
-- Index and Count.
Ops.ENUM8 = 26
Ops.ENUM16 = 27 -- u16 index for t.Enum with 257 to 65,535 members
Ops.ENUMITEM = 28 -- variable-length item.Value with EnumName and Resolve
Ops.VARUINT = 29
Ops.VARINT = 30

Ops.STRING = 31 -- MaxLength, MinLength, Policy (C2S), AllowControl, NoRichText
Ops.BUFFER = 32 -- MaxLength, MinLength
-- An inline struct uses bits from its enclosing header or row.
Ops.STRUCT = 33
-- Array plans hold Item, MaxLength, MinLength and MinElemBits. They can also carry
-- MinElemRefs, Bools, Optional, Layout, RowBits and Row. The first use resolves
-- ItemsReader and ItemsWriter. False selects the per-element codec.
Ops.ARRAY = 34
Ops.MAP = 35 -- Key, Value, MaxLength, MinLength, MinEntryBits, MinEntryRefs?
Ops.SET = 36 -- Key, MaxLength, MinLength, MinEntryBits, MinEntryRefs?
Ops.OPT = 37 -- Inner (field plan), InnerBits
Ops.EITHER = 38 -- A, B (field plans), WA, WB, ClassA, ClassB
Ops.RESULT = 39 -- OkPlan, ErrPlan (field plans), WO, WE
-- Cases holds embedded plans at tag + 1. The plan also stores Names, Index, Count and
-- TagBits. Above 16 cases the tag takes one byte in the body.
Ops.VARIANT = 40
-- For two to 16 members the t.Enum or t.Literal index fits in the header. The plan
-- stores Values, Index and Count.
Ops.ENUMH = 41
Ops.BOOLH = 42 -- one header bit and no body
Ops.LIT1 = 43 -- no bits or bytes for a single t.Literal or t.Enum member
Ops.SCOPE1 = 44 -- embedded Field with HeaderBytes
-- Rotation selects Auto, Aligned, Quat or Exact. Bits sets the precision. Pos gives the
-- component plan or nil for f32.
Ops.CFRAME = 45
Ops.COLOR3 = 46
Ops.COLOR3HDR = 47
Ops.UDIM = 48
Ops.UDIM2 = 49
Ops.BRICKCOLOR = 50
Ops.NUMRANGE = 51
Ops.NUMSEQ = 52 -- MaxLength
Ops.COLSEQ = 53 -- MaxLength
Ops.DATETIME = 54
Ops.HANDLE = 55 -- ClassName
Ops.UNKNOWN = 56 -- MaxLength
Ops.CUSTOM = 57 -- Spec
-- The plan holds the embedded Inner plan, ToWire, FromWire and Encode. A t.Refine
-- writes Inner before checking the value.
Ops.WRAP = 58
Ops.NONE = 59
Ops.TICKET = 60 -- eight-byte server token with a Scope
Ops.COMPACT = 61 -- STRING fields plus Write and Read from Codec/Compact

Ops.Fixed = table.freeze({
	[Ops.U8] = 1,
	[Ops.U16] = 2,
	[Ops.F32] = 4,
	[Ops.VEC3] = 12,
	[Ops.VEC3A] = 6,
	[Ops.U32] = 4,
	[Ops.I8] = 1,
	[Ops.I16] = 2,
	[Ops.I32] = 4,
	[Ops.F64] = 8,
	[Ops.ANGLE] = 2,
	[Ops.FLOAT] = 4,
	[Ops.F16] = 2,
	[Ops.F24] = 3,
	[Ops.U24] = 3,
	[Ops.I24] = 3,
	[Ops.RAWF32] = 4,
	[Ops.RAWF64] = 8,
	[Ops.VEC2] = 8,
	[Ops.TIMESTAMP] = 3,
	[Ops.ENUM8] = 1,
	[Ops.ENUM16] = 2,
	[Ops.COLOR3] = 3,
	[Ops.COLOR3HDR] = 6,
	[Ops.UDIM] = 8,
	[Ops.UDIM2] = 16,
	[Ops.BRICKCOLOR] = 2,
	[Ops.NUMRANGE] = 8,
	[Ops.DATETIME] = 6,
	[Ops.ENUMH] = 0,
	[Ops.BOOLH] = 0,
	[Ops.LIT1] = 0,
	[Ops.NONE] = 0,
	[Ops.TICKET] = 8,
}) :: { [number]: number }

Ops.ByKind = table.freeze({
	U8 = Ops.U8,
	U16 = Ops.U16,
	U24 = Ops.U24,
	U32 = Ops.U32,
	I8 = Ops.I8,
	I16 = Ops.I16,
	I24 = Ops.I24,
	I32 = Ops.I32,
	VarUInt = Ops.VARUINT,
	VarInt = Ops.VARINT,
	F16 = Ops.F16,
	F24 = Ops.F24,
	F32 = Ops.F32,
	F64 = Ops.F64,
	RawF32 = Ops.RAWF32,
	RawF64 = Ops.RAWF64,
	Angle = Ops.ANGLE,
	Timestamp = Ops.TIMESTAMP,
	Color3 = Ops.COLOR3,
	Color3Hdr = Ops.COLOR3HDR,
	UDim = Ops.UDIM,
	UDim2 = Ops.UDIM2,
	BrickColor = Ops.BRICKCOLOR,
	NumberRange = Ops.NUMRANGE,
	DateTime = Ops.DATETIME,
	None = Ops.NONE,
}) :: { [string]: number }

Ops.Scalar = table.freeze({
	[Ops.U8] = true,
	[Ops.U16] = true,
	[Ops.F32] = true,
	[Ops.U32] = true,
	[Ops.I8] = true,
	[Ops.I16] = true,
	[Ops.I32] = true,
	[Ops.F64] = true,
	[Ops.ANGLE] = true,
	[Ops.INT] = true,
	[Ops.QFLOAT] = true,
	[Ops.FLOAT] = true,
	[Ops.F16] = true,
	[Ops.F24] = true,
	[Ops.U24] = true,
	[Ops.I24] = true,
	[Ops.RAWF32] = true,
	[Ops.RAWF64] = true,
	[Ops.TIMESTAMP] = true,
}) :: { [number]: boolean }

local pow2: { [number]: number } = {}
for k = 0, 56 do
	pow2[k] = 2 ^ k
end
Ops.Pow2 = table.freeze(pow2)

-- Encoder and decoder must charge identical retained bytes for each value.
Ops.ChargeTable = Heap.ChargeTable
Ops.ChargeNode = Heap.ChargeNode
Ops.ChargeSlot = Heap.ChargeSlot
Ops.ChargeString = 24 -- header bytes plus the string or buffer length
Ops.ChargeUserdata = 64 -- bytes for CFrame, Color3 or Vector2, excluding native Vector3
Ops.ChargeWrapper = 112 -- bytes for a two-key Type, Ok or handle wrapper
Ops.GenericTable = 64
Ops.GenericKey = 64
Ops.GenericSlot = 16
Ops.GenericString = 24

Ops.TableRetained = Heap.TableRetained

-- Float planning lives here so defining a schema does not load the native quantizer.
Ops.F24Max = 4294950912 -- (2 - 2^-17) * 2^31

local f32Scratch = buffer.create(4)

function Ops.RoundF32(x: number): number
	buffer.writef32(f32Scratch, 0, x)
	return buffer.readf32(f32Scratch, 0)
end

-- Returns the adjacent f32 above or below the finite f32 x, as selected by up.
local function f32Next(x: number, up: boolean): number
	if x == 0 then
		local tiny = 1.401298464324817e-45
		return if up then tiny else -tiny
	end
	buffer.writef32(f32Scratch, 0, x)
	local u = buffer.readu32(f32Scratch, 0)
	if (x > 0) == up then
		u += 1
	else
		u -= 1
	end
	buffer.writeu32(f32Scratch, 0, u)
	return buffer.readf32(f32Scratch, 0)
end

local VECTOR_PROBE = {
	-0,
	1.401298464324817e-45,
	-1.1754942106924411e-38,
	3.4028234663852886e38,
	-3.4028234663852886e38,
	-1.401298464324817e-45,
}

-- Vector reads and writes must match three f32 operations even at odd offsets and leave
-- adjacent bytes intact.
local function vectorAgrees(write: any, read: any): boolean
	local want, got, back = buffer.create(25), buffer.create(25), buffer.create(25)
	for i = 1, 4, 3 do
		local c = 4 * i - 3
		local x, y, z = VECTOR_PROBE[i], VECTOR_PROBE[i + 1], VECTOR_PROBE[i + 2]
		buffer.writef32(want, c, x)
		buffer.writef32(want, c + 4, y)
		buffer.writef32(want, c + 8, z)
		write(got, c, vector.create(x, y, z))
		local v = read(want, c)
		if type(v) ~= "vector" then
			return false
		end
		buffer.writef32(back, c, v.X)
		buffer.writef32(back, c + 4, v.Y)
		buffer.writef32(back, c + 8, v.Z)
	end
	local bytes = buffer.tostring(want)
	return buffer.tostring(got) == bytes and buffer.tostring(back) == bytes
end

local okVector, vectorSame = pcall(vectorAgrees, buffer.writevectorf32x3, buffer.readvectorf32x3)
Ops.VectorIO = okVector and vectorSame

function Ops.F32Up(x: number): number
	local f = Ops.RoundF32(x)
	if f < x then
		f = f32Next(f, true)
	end
	return f
end

function Ops.F32Down(x: number): number
	local f = Ops.RoundF32(x)
	if f > x then
		f = f32Next(f, false)
	end
	return f
end

--- Rounding 255 steps up to 256 changes the wire width. Keep peers in agreement by
--- snapping to the nearest integer n within n * 2^-40.
function Ops.FloatSteps(min: number, max: number, step: number): number
	local r = (max - min) / step
	local n = math.floor(r + 0.5)
	if math.abs(r - n) <= n * 9.094947017729282e-13 then -- 2^-40
		return n
	end
	return math.ceil(r)
end

function Ops.Width(steps: number): number
	if steps <= 255 then
		return 1
	elseif steps <= 65535 then
		return 2
	elseif steps <= 16777215 then
		return 3
	end
	return 4
end

return Ops
