--!optimize 1
--!nocheck
-- Codec constructors build frozen schema nodes.

local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Env = require(script.Parent.Parent.Core.Env)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Raise = require(script.Parent.Parent.Core.Raise)
local ClassTypes = require(script.Parent.ClassTypes)
local EnumTypes = require(script.Parent.EnumTypes)
local Node = require(script.Parent.Node)
local Options = require(script.Parent.Options)
local Wraps = require(script.Parent.Wraps)

type Codec<T> = Types.Codec<T>

local PREFIX = Const.Prefix

-- Most games need only some codecs. Load the long lists in Schema/Classes and
-- Schema/Enums on first use. Actors load both in advance because require is unavailable
-- in parallel.
if Env.InActor() then
	Lazy.Load("Classes")
	Lazy.Load("Enums")
end
local function namespace(module: Lazy.Name, title: string, example: string): any
	return setmetatable(
		{},
		table.freeze({
			__index = function(_, name: string)
				return (Lazy.Loaded[module] or Lazy.Load(module)).Node(name)
			end,
			__call = function(_, name: any)
				local sample = if type(name) == "string" and name ~= "" then name else example
				Raise.User(`{PREFIX}t.{title} is indexed with '.', not called: write t.{title}.{sample}`)
			end,
			__newindex = function()
				error(`Signet: t.{title} is read-only`, 2)
			end,
		})
	)
end

-- Nested checks need the user call site regardless of stack depth.
local function argError(name: string, message: string): never
	return Raise.User(`{PREFIX}t.{name} {message}`)
end

local function needNumber(name: string, value: any, what: string)
	if type(value) ~= "number" then
		argError(name, `expects a number for {what}, got {typeof(value)}`)
	end
end

local function optNumber(name: string, value: any, what: string)
	if value ~= nil and type(value) ~= "number" then
		argError(name, `expects a number or nil for {what}, got {typeof(value)}`)
	end
end

local function optBool(name: string, value: any, what: string)
	if value ~= nil and type(value) ~= "boolean" then
		argError(name, `expects a boolean or nil for {what}, got {typeof(value)}`)
	end
end

local function optTable(name: string, value: any, what: string)
	if value ~= nil and type(value) ~= "table" then
		argError(name, `expects a table or nil for {what}, got {typeof(value)}`)
	end
end

-- A misspelled ownership or bounds option must fail validation.
local function optionKeys(name: string, value: any, valid: { string })
	if value == nil then
		return
	end
	local unknown: { string }? = nil
	for key in value do
		if type(key) ~= "string" or table.find(valid, key) == nil then
			unknown = unknown or {}
			table.insert(unknown :: { string }, tostring(key))
		end
	end
	if unknown == nil then
		return
	end
	table.sort(unknown)
	local key = unknown[1]
	local suggestion = Options.DidYouMean(key, valid)
	local list = table.concat(valid, ", ")
	local hint = if suggestion ~= nil then `did you mean '{suggestion}'? valid: {list}` else `valid: {list}`
	Raise.User(`{PREFIX}t.{name}: unknown option '{key}' ({hint})`)
end

local CFRAME_OPTIONS = { "Rotation", "Position", "Bits" }
local FLOAT_OPTIONS = { "Clamp" }
local STRING_OPTIONS = { "AllowControl", "NoRichText", "Min", "Compact" }
local COMPACT_MAX = 256 -- bytes supported by Codec/Compact
local LENGTH_OPTIONS = { "Min" }
local REF_OPTIONS = { "Within", "Owner", "Bind" }

-- Omitted and zero minimum lengths have the same schema digest.
local function minOf(name: string, options: any, max: number): number?
	local least = if options ~= nil then options.Min else nil
	if least == nil or least == 0 then
		return nil
	elseif type(least) ~= "number" or least ~= least // 1 or least < 0 or not (least <= max) then
		local got = if type(least) == "number" then tostring(least) else typeof(least)
		argError(name, `expects a whole-number Min in 0..{max} (the max), got {got}`)
	end
	return least
end

local function schemaOf(name: string, value: any, what: string): any
	if Node.IsNode(value) then
		return value
	end
	local ok, result = pcall(Node.Normalize, value, `t.{name} {what}`)
	if not ok then
		Raise.User(result)
	end
	return result
end

local function codecArg(name: string, value: any, what: string): any
	if not Node.IsNode(value) then
		argError(name, `expects a codec (t.*) for {what}, got {typeof(value)}`)
	end
	return value
end

local function classNameOf(name: string, value: any): string
	if Node.IsNode(value) then
		local kind = value.Kind
		if kind == "Instance" or kind == "Player" or kind == "AnyInstance" then
			return value.ClassName
		end
	end
	return argError(name, `expects t.Instance.<Class>, t.Player or t.AnyInstance, got {typeof(value)}`)
end

-- Keep the first missing member index so errors can name its schema path.
local function members(...: any): ({ any }, number?)
	local count, given = select("#", ...), { ... }
	local values = table.create(count)
	local hole = nil
	for i = 1, count do
		local v = given[i]
		if v == nil then
			hole = hole or i
		else
			table.insert(values, v)
		end
	end
	return table.freeze(values), hole
end

local VAR_INT = Node.Leaf("VarInt") :: Codec<number>

--[=[
	@class t

	The codecs on [Net.T]. A codec defines the wire layout and validation. See [Types and byte
	costs](../reference/types-and-byte-costs.md).
]=]
local T = {

	--[=[
		@within t
		@prop U8 Codec<number>
		@tag Codecs

		An unsigned integer 0..255: 1 byte. Values outside the width fail the send.
	]=]
	U8 = Node.Leaf("U8") :: Codec<number>,
	--[=[
		@within t
		@prop U16 Codec<number>
		@tag Codecs

		An unsigned integer 0..65,535: 2 bytes.
	]=]
	U16 = Node.Leaf("U16") :: Codec<number>,
	--[=[
		@within t
		@prop U24 Codec<number>
		@tag Codecs

		An unsigned integer 0..16,777,215: 3 bytes.
	]=]
	U24 = Node.Leaf("U24") :: Codec<number>,
	--[=[
		@within t
		@prop U32 Codec<number>
		@tag Codecs

		An unsigned integer 0..4,294,967,295: 4 bytes.
	]=]
	U32 = Node.Leaf("U32") :: Codec<number>,
	--[=[
		@within t
		@prop I8 Codec<number>
		@tag Codecs

		A signed integer -128..127: 1 byte.
	]=]
	I8 = Node.Leaf("I8") :: Codec<number>,
	--[=[
		@within t
		@prop I16 Codec<number>
		@tag Codecs

		A signed integer -32,768..32,767: 2 bytes.
	]=]
	I16 = Node.Leaf("I16") :: Codec<number>,
	--[=[
		@within t
		@prop I24 Codec<number>
		@tag Codecs

		A signed integer -8,388,608..8,388,607: 3 bytes.
	]=]
	I24 = Node.Leaf("I24") :: Codec<number>,
	--[=[
		@within t
		@prop I32 Codec<number>
		@tag Codecs

		A signed integer -2^31..2^31 - 1: 4 bytes.
	]=]
	I32 = Node.Leaf("I32") :: Codec<number>,
	--[=[
		@within t
		@prop VarUInt Codec<number>
		@tag Codecs

		A whole number 0..2^53: 1 to 8 bytes (LEB128), 1 byte below 128.
	]=]
	VarUInt = Node.Leaf("VarUInt") :: Codec<number>,
	--[=[
		@within t
		@prop VarInt Codec<number>
		@tag Codecs

		A whole number -2^53..2^53: 1 to 8 bytes (zigzag LEB128), 1 byte within -64..63.
	]=]
	VarInt = VAR_INT,
	--[=[
		@within t
		@prop UserId Codec<number>
		@tag Codecs

		A Roblox `Player.UserId` (a 64-bit integer; Studio's test players have -1, -2, ...): [t.VarInt], 4 bytes
		below 134,217,728, 5 below 17,179,869,184. Not [t.U32]: an id above 4,294,967,295 fails its send.
	]=]
	UserId = VAR_INT,
	--[=[
		@within t
		@prop F16 Codec<number>
		@tag Codecs

		A half float: 2 bytes, about 3 significant digits, |x| <= 65,504. Finite only (NaN and inf are refused in
		both directions, as for every float but [t.Raw]).
	]=]
	F16 = Node.Leaf("F16") :: Codec<number>,
	--[=[
		@within t
		@prop F24 Codec<number>
		@tag Codecs

		A 24-bit float (17-bit mantissa, about 5 digits): 3 bytes. Finite only.
	]=]
	F24 = Node.Leaf("F24") :: Codec<number>,
	--[=[
		@within t
		@prop F32 Codec<number>
		@tag Codecs

		A 32-bit float: 4 bytes. Finite only.
	]=]
	F32 = Node.Leaf("F32") :: Codec<number>,
	--[=[
		@within t
		@prop F64 Codec<number>
		@tag Codecs

		A Luau number exactly: 8 bytes. Finite only.
	]=]
	F64 = Node.Leaf("F64") :: Codec<number>,
	--[=[
		@within t
		@prop Angle Codec<number>
		@tag Codecs

		An angle in radians, wrapped to [0, 2 pi): 2 bytes, step 9.6e-5 rad.
	]=]
	Angle = Node.Leaf("Angle") :: Codec<number>,
	--[=[
		@within t
		@prop Timestamp Codec<number>
		@tag Codecs

		A server time (`Net.Now()`): 3 bytes (ms mod 2^24, rebuilt nearest the arrival). A client stamp is clamped
		to [arrival - `Server.MaxRewind` (1 s), arrival + 0.05 s].
	]=]
	Timestamp = Node.Leaf("Timestamp") :: Codec<number>,
	--[=[
		@within t
		@prop Bool Codec<boolean>
		@tag Codecs

		A boolean: 1 bit in the scope header (8 per byte).
	]=]
	Bool = Node.Leaf("Bool") :: Codec<boolean>,
	--[=[
		@within t
		@prop None Codec<nil>
		@tag Codecs

		No value (nil): 0 bytes. `Fire()` with no argument; a [t.None] call request reaches its handler as `nil`,
		before the call context.
	]=]
	None = Node.Leaf("None") :: Codec<nil>,
	--[=[
		@within t
		@prop Uuid Codec<string>
		@tag Codecs

		A UUID as text, in either case and with or without braces: 16 bytes. It arrives as
		`HttpService:GenerateGUID(false)` writes one, in upper case without braces.
	]=]
	Uuid = Wraps.Uuid :: Codec<string>,
	--[=[
		@within t
		@prop AnyInstance Instance
		@tag Codecs

		Any Instance, sent as an engine reference beside the frame (client-sent: plus a 2-byte binding tag). A
		missing or destroyed instance drops the record (`Dropped.InstanceMissing` / `InstanceGone`).
	]=]
	AnyInstance = Node.Leaf("AnyInstance", { ClassName = "Instance" }) :: Instance,
	--[=[
		@within t
		@prop Player Player
		@tag Codecs

		A Player, sent like [t.AnyInstance].
	]=]
	Player = Node.Leaf("Player", { ClassName = "Player" }) :: Player,
	--[=[
		@within t
		@prop Instance ClassTypes.InstanceCodecs
		@tag Codecs

		Instance classes as codecs: `t.Instance.BasePart` has the type BasePart and checks `IsA` on arrival.
	]=]
	Instance = namespace("Classes", "Instance", "BasePart") :: ClassTypes.InstanceCodecs,
	--[=[
		@within t
		@prop EnumItem EnumTypes.EnumCodecs
		@tag Codecs

		Roblox enums as codecs: `t.EnumItem.Material`, 1 byte below item value 128, else 2.
	]=]
	EnumItem = namespace("Enums", "EnumItem", "Material") :: EnumTypes.EnumCodecs,

	--[=[
		@within t
		@prop Color3 Codec<Color3>
		@tag Codecs

		A Color3 with channels in [0, 1]: 3 bytes (8 bits per channel). The sender raises outside [0, 1].
	]=]
	Color3 = Node.Leaf("Color3") :: Codec<Color3>,
	--[=[
		@within t
		@prop Color3Hdr Codec<Color3>
		@tag Codecs

		A Color3 with any finite channels (HDR): 6 bytes (3 x f16).
	]=]
	Color3Hdr = Node.Leaf("Color3Hdr") :: Codec<Color3>,
	--[=[
		@within t
		@prop UDim Codec<UDim>
		@tag Codecs

		A UDim: 8 bytes (f32 scale, i32 offset).
	]=]
	UDim = Node.Leaf("UDim") :: Codec<UDim>,
	--[=[
		@within t
		@prop UDim2 Codec<UDim2>
		@tag Codecs

		A UDim2: 16 bytes.
	]=]
	UDim2 = Node.Leaf("UDim2") :: Codec<UDim2>,
	--[=[
		@within t
		@prop DateTime Codec<DateTime>
		@tag Codecs

		A DateTime to the millisecond: 6 bytes (since 1970; earlier dates are refused).
	]=]
	DateTime = Node.Leaf("DateTime") :: Codec<DateTime>,
	--[=[
		@within t
		@prop BrickColor Codec<BrickColor>
		@tag Codecs

		A BrickColor: 2 bytes.
	]=]
	BrickColor = Node.Leaf("BrickColor") :: Codec<BrickColor>,
	--[=[
		@within t
		@prop NumberRange Codec<NumberRange>
		@tag Codecs

		A NumberRange: 8 bytes (2 x f32).
	]=]
	NumberRange = Node.Leaf("NumberRange") :: Codec<NumberRange>,
	--[=[
		@within t
		@prop Ray Codec<Ray>
		@tag Codecs

		A Ray: 24 bytes (its origin and direction as 6 x f32).
	]=]
	Ray = Wraps.Ray :: Codec<Ray>,
	--[=[
		@within t
		@prop Rect Codec<Rect>
		@tag Codecs

		A Rect: 16 bytes (its two corners as 4 x f32).
	]=]
	Rect = Wraps.Rect :: Codec<Rect>,
	--[=[
		@within t
		@prop Vector3int16 Codec<Vector3int16>
		@tag Codecs

		A Vector3int16: 6 bytes (3 x i16).
	]=]
	Vector3int16 = Wraps.Vector3int16 :: Codec<Vector3int16>,
	--[=[
		@within t
		@prop Vector2int16 Codec<Vector2int16>
		@tag Codecs

		A Vector2int16: 4 bytes (2 x i16).
	]=]
	Vector2int16 = Wraps.Vector2int16 :: Codec<Vector2int16>,
	--[=[
		@within t
		@prop TweenInfo Codec<TweenInfo>
		@tag Codecs

		A TweenInfo: 12 bytes, or more for a repeat count outside -64..63 (a [t.VarInt]).
	]=]
	TweenInfo = Wraps.TweenInfo :: Codec<TweenInfo>,
	--[=[
		@within t
		@prop Raw { F32: Codec<number>, F64: Codec<number> }
		@tag Codecs

		Floats that also carry NaN and +-inf, unchecked: `t.Raw.F32` (4 bytes), `t.Raw.F64` (8 bytes).
	]=]
	Raw = {
		--[=[
			@within t
			@prop Raw.F32 Codec<number>
			@tag Codecs

			An unchecked 32-bit float that accepts NaN and infinity.
		]=]
		F32 = Node.Leaf("RawF32") :: Codec<number>,
		--[=[
			@within t
			@prop Raw.F64 Codec<number>
			@tag Codecs

			An unchecked 64-bit float that accepts NaN and infinity.
		]=]
		F64 = Node.Leaf("RawF64") :: Codec<number>,
	},
}

-- Weak values let identical schemas share a node until the last caller releases it.
local function weakValues(): { [any]: any }
	return setmetatable({}, { __mode = "v" }) :: any
end
local internString = weakValues()
local internBuffer = weakValues()
local internUnknown = weakValues()
local internInt = weakValues()
local internFloat = weakValues()
local internOptional = weakValues()
local internArray = weakValues()
local internVector3 = weakValues()
local internVector2 = weakValues()
local internTicket = weakValues()
local DEFAULT = newproxy() -- key for an omitted maximum
local NO_COMPONENT = newproxy() -- key for t.Vector3() or t.Vector2() without a component

-- An omitted maximum uses the default key. NaN bypasses the cache.
local function maxKey(value: number?): any
	if value == nil then
		return DEFAULT
	end
	return if value == value then value else nil
end

--[=[
	@within t
	@function Unknown
	@tag Codecs
	@param maxBytes number?
	@return Codec<unknown>

	Any plain Luau value (nil, booleans, numbers, strings, buffers, Vector3 and tables of them, 16 levels
	deep): a tag byte plus the value, at most `maxBytes` (default 1,024). Client-sent use requires
	`AllowUnknown = true`.
]=]
-- Bounds the encoded size of a plain Luau value.
function T.Unknown(maxBytes: number?): Codec<unknown>
	optNumber("Unknown", maxBytes, "the max")
	local key = maxKey(maxBytes)
	local hit = if key ~= nil then internUnknown[key] else nil
	if hit then
		return hit
	end
	local node = Node.Make({
		Kind = "Unknown",
		MaxLength = maxBytes or Const.DefaultMax.Unknown,
		LengthDefaulted = if maxBytes == nil then true else nil,
	})
	if key ~= nil then
		internUnknown[key] = node
	end
	return node
end

--[=[
	@within t
	@function CFrame
	@tag Codecs
	@param options CFrameOptions?
	@return Codec<CFrame>

	A CFrame: by default 13 bytes for an axis-aligned rotation, else 19 (12 B position + a 1 B tag + 6 B
	rotation). `Rotation` picks the layout ("Auto", "Aligned", "Quat", "Exact"), `Position` the component
	codec, `Bits` the quaternion precision. Positions must be finite; rotations are renormalised on arrival.
]=]
-- Builds a CFrame codec with configurable position and rotation precision.
function T.CFrame(options: Types.CFrameOptions?): Codec<CFrame>
	optTable("CFrame", options, "the options")
	optionKeys("CFrame", options, CFRAME_OPTIONS)
	local o = options or {}
	local rotation = o.Rotation
	if rotation ~= nil and type(rotation) ~= "string" then
		argError("CFrame", `expects a string Rotation, got {typeof(rotation)}`)
	end
	optNumber("CFrame", o.Bits, "Bits")
	if o.Position ~= nil then
		codecArg("CFrame", o.Position, "Position")
	end
	rotation = rotation or "Auto"
	return Node.Make({
		Kind = "CFrame",
		Rotation = rotation,
		Bits = if rotation == "Quat" then (o.Bits or 15) else o.Bits,
		Position = o.Position,
	})
end

--[=[
	@within t
	@function Rotation
	@tag Codecs
	@param bits number?
	@return Codec<CFrame>

	The rotation of a CFrame without its position, as its quaternion's three smallest components: 3 bytes with 7
	`bits` each, 4 with 10 (the default) or 6 with 15. It is off by at most 2.2, 0.27 or 0.009 degrees and arrives
	at the origin.
]=]
-- Encodes the rotation of a CFrame without its position.
function T.Rotation(bits: number?): Codec<CFrame>
	return Wraps.Rotation(if bits == nil then 10 else bits)
		or argError("Rotation", `expects 7, 10 or 15 bits per component (3, 4 or 6 bytes), got {bits}`)
end

--[=[
	@within t
	@function Int
	@tag Codecs
	@param min number
	@param max number
	@return Codec<number>

	An integer in [min, max], sent as `value - min` in the smallest width that holds `max - min`: 1 byte up to
	255, then 2, 3, 4 or 7 bytes (up to 2^53). Out-of-range or fractional values fail the send; the receiver
	refuses anything above the range.
]=]
-- Encodes a whole number in the inclusive range.
function T.Int(min: number, max: number): Codec<number>
	needNumber("Int", min, "the min")
	needNumber("Int", max, "the max")
	local hit = if min == min then internInt[min] else nil
	if hit and hit.Max == max then
		return hit
	end
	local node = Node.Make({ Kind = "Int", Min = min, Max = max })
	if min == min then
		internInt[min] = node
	end
	return node
end

--[=[
	@within t
	@function Float
	@tag Codecs
	@param min number
	@param max number
	@param step number?
	@param options FloatOptions?
	@return Codec<number>

	A number in [min, max]. Without `step`: an f32 (4 bytes) range-checked on both sides. With `step`:
	rounded to the nearest `min + q * step` or to `max`. The last index always means `max`, even when the
	last step is shorter. The index takes 1 byte up to 255 steps, then 2, 3 or 4. `{ Clamp = true }` saturates
	out-of-range values on the sender instead of raising.
]=]
-- Encodes a number in the inclusive range, optionally quantized to a step.
function T.Float(min: number, max: number, step: number?, options: Types.FloatOptions?): Codec<number>
	needNumber("Float", min, "the min")
	needNumber("Float", max, "the max")
	optNumber("Float", step, "the step")
	optTable("Float", options, "the options")
	optionKeys("Float", options, FLOAT_OPTIONS)
	if options ~= nil then
		optBool("Float", options.Clamp, "Clamp")
	end
	local clamp = if options ~= nil and options.Clamp == true then true else nil
	local hit = if min == min then internFloat[min] else nil
	if hit and hit.Max == max and hit.Step == step and hit.Clamp == clamp then
		return hit
	end
	local node = Node.Make({ Kind = "Float", Min = min, Max = max, Step = step, Clamp = clamp })
	if min == min then
		internFloat[min] = node
	end
	return node
end

--[=[
	@within t
	@function Clamp
	@tag Codecs
	@param codec Codec<number>
	@return Codec<number>

	A [t.F16], [t.F24] or [t.Float] whose sender saturates out-of-range values instead of raising. The wire,
	the receiver's checks and the define hash are unchanged.
]=]
-- Saturates outgoing values to the bounds of the supplied float codec.
function T.Clamp(codec: Codec<number>): Codec<number>
	local inner = codecArg("Clamp", codec, "the codec")
	return Node.Make({ Kind = "Clamp", Inner = inner, Clamp = true })
end

--[=[
	@within t
	@function String
	@tag Codecs
	@param maxBytes number?
	@param options StringOptions?
	@return Codec<string>

	A string of at most `maxBytes` bytes (default 256): a varint length plus the bytes. The receiver checks
	the length before reading. Client-sent strings must be valid UTF-8 and, unless `AllowControl`, hold no
	control characters but tab and line feed and no explicit bidirectional formatting characters
	(U+202A-U+202E, U+2066-U+2069); `NoRichText` also refuses any `<`, so no rich-text tag gets through.
	`Min` sets the fewest bytes (`{ Min = 1 }`: not empty), checked on both sides.
	`Compact` is for names and ids in small messages: text of nothing but ASCII letters, digits, spaces and
	underscores takes six bits a character instead of eight ("IronSword": 8 B with its length, not 10). Any
	other text still fits and takes its usual size. It costs a little time, and the max is at most 256. Leave
	it off in messages with 100 names or more: Roblox compresses those itself, and plain text better.
]=]
-- Bounds a string by its length in bytes.
function T.String(maxBytes: number?, options: Types.StringOptions?): Codec<string>
	optNumber("String", maxBytes, "the max")
	optTable("String", options, "the options")
	optionKeys("String", options, STRING_OPTIONS)
	if options ~= nil then
		optBool("String", options.NoRichText, "NoRichText")
		optBool("String", options.AllowControl, "AllowControl")
		optBool("String", options.Compact, "Compact")
	end
	local key = if options == nil then maxKey(maxBytes) else nil
	local hit = if key ~= nil then internString[key] else nil
	if hit then
		return hit
	end
	local o = options or {}
	local max = maxBytes or Const.DefaultMax.String
	if o.Compact and max > COMPACT_MAX then
		argError("String", `expects a max of at most {COMPACT_MAX} bytes with Compact, got {max}`)
	end
	local node = Node.Make({
		Kind = "String",
		MaxLength = max,
		MinLength = minOf("String", options, max),
		LengthDefaulted = if maxBytes == nil then true else nil,
		AllowControl = if o.AllowControl == true then true else nil,
		NoRichText = if o.NoRichText == true then true else nil,
		Compact = if o.Compact == true then true else nil,
	})
	if key ~= nil then
		internString[key] = node
	end
	return node
end

--[=[
	@within t
	@function Buffer
	@tag Codecs
	@param maxBytes number?
	@param options LengthOptions?
	@return Codec<buffer>

	A buffer of at most `maxBytes` bytes (default 1,024): a varint length plus the bytes. `{ Min = n }` sets
	the fewest bytes (`t.Buffer(32, { Min = 32 })`: exactly 32).
]=]
-- Bounds a buffer by its length in bytes.
function T.Buffer(maxBytes: number?, options: Types.LengthOptions?): Codec<buffer>
	optNumber("Buffer", maxBytes, "the max")
	optTable("Buffer", options, "the options")
	optionKeys("Buffer", options, LENGTH_OPTIONS)
	local key = if options == nil then maxKey(maxBytes) else nil
	local hit = if key ~= nil then internBuffer[key] else nil
	if hit then
		return hit
	end
	local max = maxBytes or Const.DefaultMax.Buffer
	local node = Node.Make({
		Kind = "Buffer",
		MaxLength = max,
		MinLength = minOf("Buffer", options, max),
		LengthDefaulted = if maxBytes == nil then true else nil,
	})
	if key ~= nil then
		internBuffer[key] = node
	end
	return node
end

--[=[
	@within t
	@function Vector3
	@tag Codecs
	@param component Codec<number>?
	@return Codec<Vector3>

	A Vector3: three components of `component` (default [t.F32]: 12 bytes; [t.F16]: 6; a stepped [t.Float]:
	its width each).
]=]
-- Encodes three coordinates using the given component codec.
function T.Vector3(component: Codec<number>?): Codec<Vector3>
	if component ~= nil then
		codecArg("Vector3", component, "the component")
	end
	local key = if component == nil then NO_COMPONENT else component
	local hit = internVector3[key]
	if hit then
		return hit
	end
	local node = Node.Make({ Kind = "Vector3", Component = component })
	internVector3[key] = node
	return node
end

--[=[
	@within t
	@function Vector2
	@tag Codecs
	@param component Codec<number>?
	@return Codec<Vector2>

	A Vector2: two components of `component` (default [t.F32]: 8 bytes).
]=]
-- Encodes two coordinates using the given component codec.
function T.Vector2(component: Codec<number>?): Codec<Vector2>
	if component ~= nil then
		codecArg("Vector2", component, "the component")
	end
	local key = if component == nil then NO_COMPONENT else component
	local hit = internVector2[key]
	if hit then
		return hit
	end
	local node = Node.Make({ Kind = "Vector2", Component = component })
	internVector2[key] = node
	return node
end

--[=[
	@within t
	@function NumberSequence
	@tag Codecs
	@param max number
	@return Codec<NumberSequence>

	A NumberSequence of at most `max` keypoints (at most 20): 1 + 12 bytes per keypoint.
]=]
-- Bounds the number of keypoints in a NumberSequence.
function T.NumberSequence(max: number): Codec<NumberSequence>
	needNumber("NumberSequence", max, "the max")
	return Node.Make({ Kind = "NumberSequence", MaxLength = max })
end

--[=[
	@within t
	@function ColorSequence
	@tag Codecs
	@param max number
	@return Codec<ColorSequence>

	A ColorSequence of at most `max` keypoints (at most 20): 1 + 7 bytes per keypoint.
]=]
-- Bounds the number of keypoints in a ColorSequence.
function T.ColorSequence(max: number): Codec<ColorSequence>
	needNumber("ColorSequence", max, "the max")
	return Node.Make({ Kind = "ColorSequence", MaxLength = max })
end

--[=[
	@within t
	@function Enum
	@tag Codecs
	@param ... E & ("\0" | string)
	@return Codec<E>

	One of the given strings (`t.Enum("sword", "bow")`), sent as its index: header bits up to 16 members, then
	1 byte up to 256, then 2. Roblox enums are `t.EnumItem.<Name>`.
]=]
-- Encodes one of the supplied strings by its index.
function T.Enum<E>(...: E & ("\0" | string)): Codec<E>
	local values, hole = members(...)
	for _, v in values do
		if type(v) ~= "string" then
			argError(
				"Enum",
				if type(v) == "table"
					then 'expects its strings one by one, t.Enum("a", "b"), got a table'
					else `expects strings, got {typeof(v)} (use t.Literal for other constants)`
			)
		end
	end
	return Node.Make({ Kind = "Enum", Values = values, Hole = hole })
end

--[=[
	@within t
	@function Literal
	@tag Codecs
	@param ... V
	@return Codec<V>

	One of the given constants (strings, numbers or booleans, at most 256): 0 bytes for a single value, else
	its index (header bits up to 16 values, else 1 byte).
]=]
-- Encodes one of the supplied literal values.
function T.Literal<V>(...: V): Codec<V>
	local values, hole = members(...)
	for _, v in values do
		local kind = type(v)
		if kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
			argError("Literal", `expects strings, numbers or booleans, got {typeof(v)}`)
		end
	end
	return Node.Make({ Kind = "Literal", Values = values, Hole = hole })
end

--[=[
	@within t
	@function Optional
	@tag Codecs
	@param schema S
	@return OptionalCodec<S>

	The schema or nil: 1 presence bit in the scope header, plus the value when present. Optional struct fields
	may be omitted by the sender.
]=]
-- Allows a value to be absent.
function T.Optional<S>(schema: S): Types.OptionalCodec<S>
	local inner = schemaOf("Optional", schema, "inner")
	local hit = internOptional[inner]
	if hit then
		return hit
	end
	local node = Node.Make({ Kind = "Optional", Inner = inner })
	internOptional[inner] = node
	return node
end

--[=[
	@within t
	@function Array
	@tag Codecs
	@param item S
	@param maxLength number?
	@param options LengthOptions?
	@return ArrayCodec<S>

	A list of `item` values, at most `maxLength` (default 256): a varint count plus the items (booleans 1 bit
	each). The receiver checks the count against the bytes left before allocating. `{ codec }` is shorthand
	with the default max. `{ Min = n }` sets the fewest items.
]=]
-- Encodes a bounded list of values with the same item schema.
function T.Array<S>(item: S, maxLength: number?, options: Types.LengthOptions?): Types.ArrayCodec<S>
	optNumber("Array", maxLength, "the max")
	optTable("Array", options, "the options")
	optionKeys("Array", options, LENGTH_OPTIONS)
	local itemNode = schemaOf("Array", item, "item")
	local max = maxLength or Const.DefaultMax.Array
	local defaulted = if maxLength == nil then true else nil
	local least = minOf("Array", options, max)
	local hit = internArray[itemNode]
	if hit and hit.MaxLength == max and hit.LengthDefaulted == defaulted and hit.MinLength == least then
		return hit
	end
	local node = Node.Make({
		Kind = "Array",
		Item = itemNode,
		MaxLength = max,
		MinLength = least,
		LengthDefaulted = defaulted,
	})
	if max == max then
		internArray[itemNode] = node
	end
	return node
end

--[=[
	@within t
	@function Map
	@tag Codecs
	@param key K
	@param value V
	@param maxLength number?
	@param options LengthOptions?
	@return MapCodec<K, V>

	A table from `key` to `value` codecs, at most `maxLength` entries (default 64): a varint count plus the
	pairs. A duplicate key from the wire is refused. `{ Min = n }` sets the fewest entries.
]=]
-- Encodes a bounded map with typed keys and values.
function T.Map<K, V>(key: K, value: V, maxLength: number?, options: Types.LengthOptions?): Types.MapCodec<K, V>
	optNumber("Map", maxLength, "the max")
	optTable("Map", options, "the options")
	optionKeys("Map", options, LENGTH_OPTIONS)
	local max = maxLength or Const.DefaultMax.Map
	return Node.Make({
		Kind = "Map",
		Key = schemaOf("Map", key, "key"),
		Value = schemaOf("Map", value, "value"),
		MaxLength = max,
		MinLength = minOf("Map", options, max),
		LengthDefaulted = if maxLength == nil then true else nil,
	})
end

--[=[
	@within t
	@function Set
	@tag Codecs
	@param key K
	@param maxLength number?
	@param options LengthOptions?
	@return SetCodec<K>

	A set `{ [K]: true }`, at most `maxLength` keys (default 64): a varint count plus the keys. `{ Min = n }`
	sets the fewest keys.
]=]
-- Encodes a bounded set whose keys use the supplied codec.
function T.Set<K>(key: K, maxLength: number?, options: Types.LengthOptions?): Types.SetCodec<K>
	optNumber("Set", maxLength, "the max")
	optTable("Set", options, "the options")
	optionKeys("Set", options, LENGTH_OPTIONS)
	local max = maxLength or Const.DefaultMax.Set
	return Node.Make({
		Kind = "Set",
		Key = schemaOf("Set", key, "key"),
		MaxLength = max,
		MinLength = minOf("Set", options, max),
		LengthDefaulted = if maxLength == nil then true else nil,
	})
end

--[=[
	@within t
	@function Struct
	@tag Codecs
	@param fields F
	@return StructCodec<F>

	A record with named fields (a plain `{ field = codec }` table means the same): the fields in sorted key
	order with no keys or tags, booleans and optional bits packed into one header. Extra fields on the sender
	are not sent; in Studio one that misspells an optional field, as `Helth` for a missing `Health`, raises.
]=]
-- Encodes named fields in sorted key order.
function T.Struct<F>(fields: F): Types.StructCodec<F>
	if type(fields) ~= "table" or Node.IsNode(fields) or rawlen(fields) > 0 then
		argError("Struct", `expects a table of named codecs, got {typeof(fields)}`)
	end
	return schemaOf("Struct", fields, "fields")
end

--[=[
	@within t
	@function Variant
	@tag Codecs
	@param cases F
	@return VariantCodec<F>

	A tagged union: `t.Variant({ Move = a, Stop = b })` carries `{ Type = "Move", Value = ... }`. The tag is
	header bits up to 16 cases, else 1 byte.
]=]
-- Encodes a tagged union with a payload schema for each case.
function T.Variant<F>(cases: F): Types.VariantCodec<F>
	if type(cases) ~= "table" or Node.IsNode(cases) then
		argError("Variant", `expects a table of named cases, got {typeof(cases)}`)
	end
	local out = {}
	local order = {}
	for name, case in cases do
		if type(name) ~= "string" then
			argError("Variant", `case names must be strings, got {typeof(name)}`)
		end
		out[name] = schemaOf("Variant", case, `case '{name}'`)
		table.insert(order, name)
	end
	table.sort(order)
	return Node.Make({ Kind = "Variant", Cases = table.freeze(out), CaseOrder = table.freeze(order) })
end

--[=[
	@within t
	@function Either
	@tag Codecs
	@param a A
	@param b B
	@return EitherCodec<A, B>

	One of two schemas, told apart by `typeof` (their value classes must differ): a selector bit plus the
	value.
]=]
-- Encodes a value matching one of two distinct Luau value classes.
function T.Either<A, B>(a: A, b: B): Types.EitherCodec<A, B>
	return Node.Make({
		Kind = "Either",
		A = schemaOf("Either", a, "first member"),
		B = schemaOf("Either", b, "second member"),
	})
end

--[=[
	@within t
	@function Result
	@tag Codecs
	@param ok V
	@param err E
	@return ResultCodec<V, E>

	`{ Ok = true, Value = ok }` or `{ Ok = false, Error = err }`: a selector bit plus the case. Build values
	with [Net.Ok] / [Net.Err].
]=]
-- Encodes a success value or an error value.
function T.Result<V, E>(ok: V, err: E): Types.ResultCodec<V, E>
	return Node.Make({ Kind = "Result", Ok = schemaOf("Result", ok, "Ok"), Err = schemaOf("Result", err, "Err") })
end

--[=[
	@within t
	@function Handle
	@tag Codecs
	@param class C
	@return HandleCodec<C>

	A streaming-safe reference to an instance of `class` (`t.Instance.Model`): the receiver gets a
	`Net.Handle` with `:Get()` and `:Wait()`, and a record is never dropped because the instance has not
	streamed in.
]=]
-- Receives a streaming-safe handle to an instance of the given class.
function T.Handle<C>(class: C): Types.HandleCodec<C>
	return Node.Make({ Kind = "Handle", ClassName = classNameOf("Handle", class) })
end

--[=[
	@within t
	@function Ref
	@tag Codecs
	@param class C
	@param policy RefPolicy?
	@return C

	An instance of `class` with a server-checked policy: `Within` an ancestor, `Owner = "Self"` (in the
	sender's Character or Backpack), and `Bind = false` to drop the 2-byte binding tag.
]=]
-- Checks an instance against its class and reference policy.
function T.Ref<C>(class: C, policy: Types.RefPolicy?): C
	local name = classNameOf("Ref", class)
	optTable("Ref", policy, "the policy")
	optionKeys("Ref", policy, REF_OPTIONS)
	local p = policy or {}
	if p.Within ~= nil and typeof(p.Within) ~= "Instance" then
		argError("Ref", `expects an Instance for Within, got {typeof(p.Within)}`)
	end
	if p.Owner ~= nil and p.Owner ~= "Self" then
		argError("Ref", `expects Owner = "Self" or nil, got {tostring(p.Owner)}`)
	end
	if p.Bind ~= nil and type(p.Bind) ~= "boolean" then
		argError("Ref", `expects a boolean Bind, got {typeof(p.Bind)}`)
	end
	return Node.Make({
		Kind = "Ref",
		ClassName = name,
		Policy = table.freeze({ Within = p.Within, Owner = p.Owner, Bind = p.Bind ~= false }),
	})
end

--[=[
	@within t
	@function Ticket
	@tag Codecs
	@param scope string
	@return Codec<Ticket>

	A server-issued one-time token for `scope` (1 to 64 bytes): 8 bytes on the wire. Only [Server.Issue] makes
	one; the server redeems it on arrival, before middleware and handlers, and drops records whose tickets do
	not redeem. The face type is `Net.Ticket`, which a client cannot forge.
]=]
-- Encodes a server-issued ticket for the named scope.
function T.Ticket(scope: string): Codec<Types.Ticket>
	if type(scope) ~= "string" or #scope == 0 or #scope > 64 then
		local got = if type(scope) == "string" then `{#scope} bytes` else typeof(scope)
		argError("Ticket", `expects a scope name of 1..64 bytes, got {got}`)
	end
	local hit = internTicket[scope]
	if hit then
		return hit
	end
	local node = Node.Make({ Kind = "Ticket", Scope = scope })
	internTicket[scope] = node
	Node.TicketScopes[scope] = true
	return node
end

--[=[
	@within t
	@function Custom
	@tag Codecs
	@param impl CustomCodec<V>
	@return Codec<V>

	Your own codec: `Write` / `Read` between `MinSize` and `MaxSize` bytes, then `Validate`. Client-sent use
	requires `AllowCustom = true`: `Read` runs on attacker bytes. `Read` and `Validate` must not yield while a
	frame is read: a yield there is their error. A client tries both on what `Write` wrote before it sends.
]=]
-- Builds a bounded codec using supplied read and write functions.
function T.Custom<V>(impl: Types.CustomCodec<V>): Codec<V>
	if type(impl) ~= "table" then
		argError("Custom", `expects a table \{ Id, MinSize, MaxSize, Write, Read, Validate? \}, got {typeof(impl)}`)
	end
	if type(impl.Id) ~= "string" then
		argError("Custom", `expects a string Id, got {typeof(impl.Id)}`)
	end
	needNumber("Custom", impl.MinSize, "MinSize")
	needNumber("Custom", impl.MaxSize, "MaxSize")
	if type(impl.Write) ~= "function" or type(impl.Read) ~= "function" then
		argError("Custom", "expects Write and Read functions")
	end
	if impl.Validate ~= nil and type(impl.Validate) ~= "function" then
		argError("Custom", `expects a function or nil for Validate, got {typeof(impl.Validate)}`)
	end
	return Node.Make({
		Kind = "Custom",
		Custom = table.freeze({
			Id = impl.Id,
			MinSize = impl.MinSize,
			MaxSize = impl.MaxSize,
			Write = impl.Write,
			Read = impl.Read,
			Validate = impl.Validate,
		}),
	})
end

--[=[
	@within t
	@function Wrap
	@tag Codecs
	@param inner S
	@param toWire WrapToWire<S, V>
	@param fromWire WrapFromWire<S, V>
	@return Codec<V>

	A game type over a wire schema: `toWire` converts on the sender, `fromWire` on the receiver after the
	inner schema validated the value (it must not yield there: a yield is its error). An error of `fromWire`
	drops the event and strikes no one; a rule that should count goes into a [t.Refine] around `inner`. The
	wire is the inner schema's.
]=]
-- Converts between a game value and its wire representation.
function T.Wrap<S, V>(inner: S, toWire: Types.WrapToWire<S, V>, fromWire: Types.WrapFromWire<S, V>): Codec<V>
	local node = schemaOf("Wrap", inner, "inner")
	if type(toWire) ~= "function" or type(fromWire) ~= "function" then
		argError("Wrap", "expects (inner, toWire, fromWire) with two functions")
	end
	return Node.Make({ Kind = "Wrap", Inner = node, ToWire = toWire, FromWire = fromWire })
end

--[=[
	@within t
	@function Refine
	@tag Codecs
	@param inner S
	@param check RefineCheck<S>
	@param what string?
	@return S

	`inner` whose values must also pass `check`: a pure function of the value that returns true for one it
	accepts (`what` names them in errors: "a name that is not taken"). The sender refuses a value it does not
	accept and the receiver drops one, as a value outside the schema; the wire and the value type are
	`inner`'s. The sender checks the value as it will arrive: rounded by its codec, without a metatable. A check
	that needs the player or the game's state belongs in a Guard.
]=]
-- Requires values to pass both the inner schema and a predicate.
function T.Refine<S>(inner: S, check: Types.RefineCheck<S>, what: string?): S
	local node = schemaOf("Refine", inner, "inner")
	if type(check) ~= "function" then
		argError("Refine", `expects (inner, check, what?) with a check function, got {typeof(check)}`)
	end
	if what ~= nil and type(what) ~= "string" then
		argError("Refine", `expects a string or nil for what, got {typeof(what)}`)
	end
	local label = what or "a value its check accepts"
	local function pass(value: any): any
		if check(value) ~= true then
			error(`expected {label}`, 0)
		end
		return value
	end
	return Node.Make({ Kind = "Wrap", Inner = node, ToWire = pass, FromWire = pass, Refine = label })
end

do
	local names, valid = {}, {}
	for key, value in T do
		if type(value) == "function" then
			names[value] = `t.{key}`
		end
		table.insert(valid, key)
	end
	table.sort(valid)
	names[T.Instance] = "t.Instance itself: name a class, as in t.Instance.BasePart, or use t.AnyInstance"
	names[T.EnumItem] = "t.EnumItem itself: name an enum, as in t.EnumItem.Material"
	names[T.Raw] = "t.Raw itself: use t.Raw.F32 or t.Raw.F64"
	Node.NameFunctions(names)

	setmetatable(
		T.Raw :: any,
		table.freeze({
			__index = function(_, key: any)
				Raise.User(`{PREFIX}t.Raw.{tostring(key)} is not a codec (use t.Raw.F32 or t.Raw.F64)`)
			end,
			__call = function()
				Raise.User(`{PREFIX}t.Raw is indexed with '.', not called: write t.Raw.F32 or t.Raw.F64`)
			end,
			__iter = function(self: any)
				return next, self
			end,
			__newindex = function()
				error("Signet: t.Raw is read-only", 2)
			end,
		})
	)
	table.freeze(T.Raw :: any)

	local LUAU = {
		number = "t.U8, t.U16 or t.U32 for a whole number, t.F32 for any other",
		boolean = "t.Bool",
		table = "a plain table of codecs, { name = t.String(20) }",
		any = "t.Unknown(), or a real schema",
		["nil"] = "t.None, or t.Optional(...) for a field that may be nil",
	}
	-- A misspelt codec would give nil and silently remove the field from its struct.
	setmetatable(
		T :: any,
		table.freeze({
			__index = function(_, key: any)
				local name = tostring(key)
				local hint = LUAU[string.lower(name)]
				if hint == nil then
					local guess = Options.DidYouMean(name, valid, true)
					if guess ~= nil then
						hint = `did you mean t.{guess}?`
					end
				end
				Raise.User(`{PREFIX}t.{name} is not a codec{if hint ~= nil then ` ({hint})` else ""}`)
			end,
		})
	)
end

return T
