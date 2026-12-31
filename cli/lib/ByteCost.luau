--!strict
-- Builds the byte-cost reference page from the codecs used to encode each example.

local ByteCost = {}

type Build = (t: any) -> any

export type Row = {
	Expr: string, -- example as shown in the guide
	Build: Build,
	Luau: string, -- the value type
	Wire: string, -- wire layout
	Check: string, -- what the receiver verifies
	Expect: { number },
	ExpectC2S: { number }?, -- expected sizes with client binding tags
}

export type Section = { Title: string, Intro: string?, Rows: { Row } }

local function row(
	expr: string,
	build: Build,
	luau: string,
	wire: string,
	check: string,
	expect: { number },
	c2s: { number }?
): Row
	return { Expr = expr, Build = build, Luau = luau, Wire = wire, Check = check, Expect = expect, ExpectC2S = c2s }
end

ByteCost.Sections = {
	{
		Title = "Numbers",
		Intro = "Integers carry no range check beyond their width. Floats are finite only (NaN and +-inf are rejected in both directions) unless they are `t.Raw.*`.",
		Rows = {
			row("t.U8 / t.I8", function(t)
				return t.U8
			end, "number", "1", "none needed", { 1, 1 }),
			row("t.U16 / t.I16", function(t)
				return t.U16
			end, "number", "2", "none needed", { 2, 2 }),
			row("t.U24 / t.I24", function(t)
				return t.U24
			end, "number", "3", "none needed", { 3, 3 }),
			row("t.U32 / t.I32", function(t)
				return t.U32
			end, "number", "4", "none needed", { 4, 4 }),
			row("t.VarUInt / t.VarInt", function(t)
				return t.VarUInt
			end, "number", "1-8 (LEB128; VarInt zigzag)", "<= 8 groups, <= 2^53", { 1, 8 }),
			row("t.UserId", function(t)
				return t.UserId
			end, "number", "1-8 (t.VarInt: 4 below 2^27, 5 below 2^34)", "<= 8 groups, <= 2^53", { 1, 8 }),
			row(
				"t.Int(0, 100)",
				function(t)
					return t.Int(0, 100)
				end,
				"number",
				"width of max - min: 1 (< 2^8), 2, 3, 4, 7 (<= 2^53); sends v - min",
				"<= max - min",
				{ 1, 1 }
			),
			row("t.Int(0, 50000)", function(t)
				return t.Int(0, 50000)
			end, "number", "2", "<= max - min", { 2, 2 }),
			row("t.F16", function(t)
				return t.F16
			end, "number", "2, arithmetic encode, real subnormals", "exponent 31 (inf / NaN) rejected", { 2, 2 }),
			row("t.F24", function(t)
				return t.F24
			end, "number", "3 (1 sign, 6 exponent, 17 mantissa)", "finite", { 3, 3 }),
			row("t.F32 / t.F64", function(t)
				return t.F32
			end, "number", "4 / 8", "finite (x - x == 0)", { 4, 4 }),
			row("t.Raw.F32 / t.Raw.F64", function(t)
				return t.Raw.F32
			end, "number", "4 / 8", "none: NaN and +-inf allowed", { 4, 4 }),
			row("t.Float(0, 1)", function(t)
				return t.Float(0, 1)
			end, "number", "4 (f32)", "finite; NaN-safe range test", { 4, 4 }),
			row(
				"t.Float(0, 1, 1 / 255)",
				function(t)
					return t.Float(0, 1, 1 / 255)
				end,
				"number",
				"smallest width holding ceil((max - min) / step) steps: 1 B up to 255, 2 B up to 65,535, 3, else 4",
				"q <= steps; decodes to min + q * step, the last index to max",
				{ 1, 1 }
			),
			row("t.Float(-1000, 1000, 0.01)", function(t)
				return t.Float(-1000, 1000, 0.01)
			end, "number", "3 (200,000 steps)", "q <= steps", { 3, 3 }),
			row("t.Clamp(t.F16)", function(t)
				return t.Clamp(t.F16)
			end, "number", "as the inner codec", "the sender saturates instead of failing", { 2, 2 }),
			row("t.Angle", function(t)
				return t.Angle
			end, "number", "2 (u16, wraps mod 2 pi, step 9.6e-5 rad)", "none", { 2, 2 }),
			row(
				"t.Timestamp",
				function(t)
					return t.Timestamp
				end,
				"number (server time)",
				"3 (ms mod 2^24, rebuilt nearest arrival; unambiguous within +-2.3 h)",
				"client stamps clamped to [arrival - 1.0 s, arrival + 0.05 s]",
				{ 3, 3 }
			),
		},
	},
	{
		Title = "Booleans, nothing, literals and enums",
		Intro = "Booleans, optional presence bits, Either / Result selectors and small tags share the scope header: 1 bit each, rounded up to whole bytes per struct, tuple or top-level payload. The Alone column includes that header byte.",
		Rows = {
			row("t.Bool", function(t)
				return t.Bool
			end, "boolean", "1 header bit; arrays 1 bit per element", "padding bits zero", { 1, 1 }),
			row("t.None", function(t)
				return t.None
			end, "nil", "0", "t.Array(t.None) is a definition error", { 0, 0 }),
			row('t.Literal("a")', function(t)
				return t.Literal("a")
			end, '"a"', "0 for one value", "none", { 0, 0 }),
			row('t.Literal("a", "b", "c")', function(t)
				return t.Literal("a", "b", "c")
			end, '"a" | "b" | "c"', "header bits (<= 16 values) or u8 index (<= 256)", "index < count", { 1, 1 }),
			row(
				't.Enum("sword", "bow", "staff")',
				function(t)
					return t.Enum("sword", "bow", "staff")
				end,
				'"sword" | "bow" | "staff"',
				"header bits (<= 16 members), u8 (17-256), u16 (257-65,535)",
				"index < count",
				{ 1, 1 }
			),
			row(
				"t.EnumItem.Material",
				function(t)
					return t.EnumItem.Material
				end,
				"Enum.Material",
				"varuint(item.Value): 1 B below 128, else 2",
				"dense value table; an item unknown to the server is a race (EnumSkew), never a strike",
				{ 1, 2 }
			),
		},
	},
	{
		Title = "Strings and buffers",
		Intro = "Lengths are checked against the declared max and the bytes remaining before anything is allocated. Default maxima when none is given: string 256 B, buffer 1024 B (client-reachable fields relying on a default warn once in Studio).",
		Rows = {
			row(
				"t.String(32)",
				function(t)
					return t.String(32)
				end,
				"string",
				"varint(len) + len",
				"len <= max and <= remaining before reading; C2S: UTF-8 and control-character policy",
				{ 1, 33 }
			),
			row("t.String()", function(t)
				return t.String()
			end, "string", "varint(len) + len, max 256", "as above", { 1, 258 }),
			row(
				"t.String(32, { Compact = true })",
				function(t)
					return t.String(32, { Compact = true })
				end,
				"string",
				"1 + 6 bits a character for letters, digits, spaces and underscores (from 4 on); any other text 1 + len",
				"as above; only the shorter form of a text is accepted",
				{ 1, 33 }
			),
			row("t.Buffer(1024)", function(t)
				return t.Buffer(1024)
			end, "buffer", "varint(len) + len", "as string, no UTF-8", { 1, 1026 }),
			row("t.Uuid", function(t)
				return t.Uuid
			end, "string", "16; arrives in upper case without braces", "none needed", { 16, 16 }),
		},
	},
	{
		Title = "Roblox datatypes",
		Rows = {
			row("t.Vector3()", function(t)
				return t.Vector3()
			end, "Vector3", "3 x component (default t.F32): 12", "per component", { 12, 12 }),
			row("t.Vector3(t.F16)", function(t)
				return t.Vector3(t.F16)
			end, "Vector3", "6", "per component", { 6, 6 }),
			row("t.Vector3(t.Float(-1, 1, 1 / 1024))", function(t)
				return t.Vector3(t.Float(-1, 1, 1 / 1024))
			end, "Vector3", "6 (2-byte steps)", "per component", { 6, 6 }),
			row("t.Vector2()", function(t)
				return t.Vector2()
			end, "Vector2", "2 x component: 8", "per component", { 8, 8 }),
			row(
				"t.CFrame()",
				function(t)
					return t.CFrame()
				end,
				"CFrame",
				"13 axis-aligned, else 19: u8 tag + (0 or 3 x u16) + 12 B position",
				"tag >= 28 structural; renormalised; position finite",
				{ 13, 19 }
			),
			row('t.CFrame({ Rotation = "Aligned" })', function(t)
				return t.CFrame({ Rotation = "Aligned" })
			end, "CFrame", "1 + position = 13", "sender errors on a non-aligned rotation", { 13, 13 }),
			row('t.CFrame({ Rotation = "Quat" })', function(t)
				return t.CFrame({ Rotation = "Quat" })
			end, "CFrame", "6 (15-bit smallest-three) + position = 18; at most 0.009 deg off", "finite", { 18, 18 }),
			row('t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F16 })', function(t)
				return t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F16 })
			end, "CFrame", "4 + 6 = 10; at most 0.27 deg off", "finite", { 10, 10 }),
			row(
				't.CFrame({ Rotation = "Exact" })',
				function(t)
					return t.CFrame({ Rotation = "Exact" })
				end,
				"CFrame",
				"48 (12 x f32)",
				"finite; near a rotation (squared row lengths within 0.1 of 1, row dot products within 0.1 of 0, no reflection)",
				{ 48, 48 }
			),
			row(
				"t.Rotation()",
				function(t)
					return t.Rotation()
				end,
				"CFrame",
				"4 (10-bit smallest-three) without the position; 3 with 7 bits, 6 with 15",
				"a unit quaternion",
				{ 4, 4 }
			),
			row("t.Color3 / t.Color3Hdr", function(t)
				return t.Color3
			end, "Color3", "3 (u8 per channel) / 6 (3 x f16)", "t.Color3 sender errors outside [0, 1]", { 3, 3 }),
			row("t.UDim / t.UDim2", function(t)
				return t.UDim2
			end, "UDim / UDim2", "8 / 16 (f32 scale + i32 offset)", "exact", { 16, 16 }),
			row("t.BrickColor", function(t)
				return t.BrickColor
			end, "BrickColor", "2", "valid number", { 2, 2 }),
			row("t.NumberRange", function(t)
				return t.NumberRange
			end, "NumberRange", "8", "finite", { 8, 8 }),
			row("t.NumberSequence(4)", function(t)
				return t.NumberSequence(4)
			end, "NumberSequence", "1 + 12 n", "n <= max <= 20", { 1, 49 }),
			row("t.ColorSequence(4)", function(t)
				return t.ColorSequence(4)
			end, "ColorSequence", "1 + 7 n", "n <= max <= 20", { 1, 29 }),
			row("t.DateTime", function(t)
				return t.DateTime
			end, "DateTime", "6 (u48 ms since the Unix epoch)", "pre-1970 rejected", { 6, 6 }),
			row("t.Ray", function(t)
				return t.Ray
			end, "Ray", "24 (6 x f32)", "finite", { 24, 24 }),
			row("t.Rect", function(t)
				return t.Rect
			end, "Rect", "16 (4 x f32)", "finite", { 16, 16 }),
			row("t.Vector3int16 / t.Vector2int16", function(t)
				return t.Vector3int16
			end, "Vector3int16 / Vector2int16", "6 / 4 (3 x i16 / 2 x i16)", "none needed", { 6, 6 }),
			row(
				"t.TweenInfo",
				function(t)
					return t.TweenInfo
				end,
				"TweenInfo",
				"1 B header, f32 time and delay, two enum items, a varint repeat count: 12 for a count within -64..63",
				"as its parts",
				{ 12, 21 }
			),
		},
	},
	{
		Title = "Instances",
		Intro = "Instances travel as engine-encoded remote arguments (6 B each, outside the sealed buffer). Client-to-server Instance fields add a 2-byte binding tag inside the signed payload, so a hook that swaps the argument is detected, unless the two Instances share ClassName, Name and the parent's Name or their tags collide (the tag folds those three to 16 bits).",
		Rows = {
			row(
				"t.Instance.BasePart",
				function(t)
					return t.Instance.BasePart
				end,
				"BasePart",
				"0 + one engine ref; C2S + 2 B binding tag",
				"typeof, IsA, binding tag, C2S policy",
				{ 0, 0 },
				{ 2, 2 }
			),
			row("t.Player / t.AnyInstance", function(t)
				return t.Player
			end, "Player / Instance", "same", "same", { 0, 0 }, { 2, 2 }),
			row(
				't.Ref(t.Instance.Tool, { Owner = "Self", Bind = false })',
				function(t)
					return t.Ref(t.Instance.Tool, { Owner = "Self", Bind = false })
				end,
				"Tool",
				"0 + ref; no binding tag when Bind = false",
				'plus Within, Owner = "Self"',
				{ 0, 0 },
				{
					0,
					0,
				}
			),
			row(
				"t.Handle(t.Instance.Model)",
				function(t)
					return t.Handle(t.Instance.Model)
				end,
				"Net.Handle<Model>",
				"0 + one engine InstanceHandle",
				'typeof == "InstanceHandle"; never drops the event',
				{ 0, 0 }
			),
		},
	},
	{
		Title = "Containers",
		Intro = "Default maxima when none is given: array 256, map and set 64. Counts are checked against the max and against `count x minimum element size <= remaining bytes` before `table.create`.",
		Rows = {
			row("t.Optional(t.U8)", function(t)
				return t.Optional(t.U8)
			end, "number?", "1 presence bit + the value if present", "none", { 1, 2 }),
			row(
				"t.Array(t.U8, 10) / { t.U8 }",
				function(t)
					return t.Array(t.U8, 10)
				end,
				"{ number }",
				"varint(n) + elements; bools 1 bit each; optionals a presence bitmap; structs a row of their header bits",
				"n <= max and n x minElemBits <= 8 x remaining",
				{ 1, 11 }
			),
			row("t.Map(t.U8, t.U16, 4)", function(t)
				return t.Map(t.U8, t.U16, 4)
			end, "{ [number]: number }", "varint(n) + pairs", "as array; a duplicate key is a value error", { 1, 13 }),
			row("t.Set(t.U8, 4)", function(t)
				return t.Set(t.U8, 4)
			end, "{ [number]: true }", "varint(n) + keys", "as array", { 1, 5 }),
			row(
				"{ hp = t.U8, alive = t.Bool }",
				function(t)
					return t.Struct({ hp = t.U8, alive = t.Bool })
				end,
				"{ hp: number, alive: boolean }",
				"header + fields in sorted key order; 0 B framing",
				"per field",
				{ 2, 2 }
			),
			row(
				"t.Variant({ A = t.U8, B = t.U16 })",
				function(t)
					return t.Variant({ A = t.U8, B = t.U16 })
				end,
				'{ Type: "A", Value: number } | { Type: "B", Value: number }',
				"tag (header bits <= 16 cases, else u8) + case",
				"tag < cases",
				{ 2, 3 }
			),
			row("t.Either(t.U8, t.String(8))", function(t)
				return t.Either(t.U8, t.String(8))
			end, "number | string", "1 selector bit + member; members need disjoint typeof classes", "none", { 2, 10 }),
			row(
				"t.Result(t.U8, t.String(8))",
				function(t)
					return t.Result(t.U8, t.String(8))
				end,
				"{ Ok: true, Value: number } | { Ok: false, Error: string }",
				"1 selector bit + member",
				"none",
				{ 2, 10 }
			),
		},
	},
	{
		Title = "Escape hatches",
		Intro = "Generic values are charged against a constant per-frame retained-heap ceiling. `t.Unknown` and `t.Custom` are forbidden client-to-server unless the definition sets AllowUnknown / AllowCustom: a `t.Custom` reader is game code running on attacker bytes.",
		Rows = {
			row("t.Unknown()", function(t)
				return t.Unknown()
			end, "unknown", "1 B tag + payload (default max 1024 B)", "depth <= 16, generic ceiling", { 1, 1024 }),
			row(
				't.Custom({ Id = "Rgb565", MinSize = 2, MaxSize = 2, Write = ..., Read = ... })',
				function(t)
					return t.Custom({
						Id = "Rgb565",
						MinSize = 2,
						MaxSize = 2,
						Write = function(b: buffer, offset: number, value: number): number
							buffer.writeu16(b, offset, value)
							return 2
						end,
						Read = function(b: buffer, offset: number, _available: number): (number, number)
							return buffer.readu16(b, offset), 2
						end,
					})
				end,
				"T (from Read)",
				"the user's own bytes",
				"bytes read within [MinSize, MaxSize], then Validate",
				{ 2, 2 }
			),
			row(
				"t.Wrap(t.U16, toWire, fromWire)",
				function(t)
					return t.Wrap(t.U16, function(v: number): number
						return v
					end, function(v: number): number
						return v
					end)
				end,
				"T (the game's own type)",
				"as the inner codec",
				"inner checks, then fromWire on the validated value",
				{ 2, 2 }
			),
		},
	},
} :: { Section }

-- Returns minimum and maximum bytes. A nil maximum means the size is unbounded.
export type Measure = (node: any, direction: "S2C" | "C2S") -> (number, number?)

export type Report = { Measured: number, Unmeasured: number, Mismatches: { string } }

local function range(min: number, max: number?): string
	if max == nil or max < 0 then
		return `{min}+`
	elseif min == max then
		return tostring(min)
	end
	return `{min}-{max}`
end

local function escape(text: string): string
	return (string.gsub(text, "|", "\\|"))
end

export type Options = {
	T: any?, -- Net.T
	-- Wraps Schema/Size.Of when the codec modules are available.
	Measure: Measure?,
	DefaultMax: { [string]: number }?, -- Const.DefaultMax (shown in the intro)
}

--- Returns the full Markdown page and the measurements behind it.
function ByteCost.Generate(options: Options): (string, Report)
	local report: Report = { Measured = 0, Unmeasured = 0, Mismatches = {} }
	local lines: { string } = {
		"<!-- Generated by `signet docs bytecost` from the codec metadata. Do not edit by hand. -->",
		"# Types and byte costs",
		"",
		"Every `t.*` codec, its value type, its wire layout and what the receiver checks. **Alone** is the",
		"measured size of the codec sent as a whole payload (its scope header included), server to client;",
		"a second figure is the client-to-server size where it differs.",
		"",
		"**Scope header.** Every struct, every tuple argument list and every top-level payload is a scope. It",
		"starts with `ceil(bits / 8)` header bytes holding, in field order, one bit per `t.Bool`, one presence bit",
		"per `t.Optional`, one selector bit per `t.Either` / `t.Result`, and `ceil(log2 n)` bits per small",
		"`t.Enum` / `t.Literal` / `t.Variant` tag. Struct fields are written in sorted key order with no keys,",
		"counts or per-value tags, so a struct costs the sum of its fields plus its header. A nested struct (or",
		"`t.Optional` struct) whose body takes a byte puts its header bits in its parent's header when they fit",
		"the bits that header leaves free, and an array of such structs writes every element's header bits in",
		"one row after its count, then the elements without headers, unless that would raise the heap the",
		"receiver can retain per wire byte above both its level without it and half the define limit.",
		"",
	}
	local defaults = options.DefaultMax
	if defaults then
		table.insert(
			lines,
			`Default maxima when none is given: string {defaults.String} B, buffer {defaults.Buffer} B, array {defaults.Array}, map {defaults.Map}, set {defaults.Set}, t.Unknown {defaults.Unknown} B.`
		)
		table.insert(lines, "")
	end
	local unmeasuredNote = false
	for _, section in ByteCost.Sections do
		table.insert(lines, "## " .. section.Title)
		table.insert(lines, "")
		if section.Intro then
			table.insert(lines, section.Intro)
			table.insert(lines, "")
		end
		table.insert(lines, "| Codec | Value type | Wire bytes | Alone | Receiver check |")
		table.insert(lines, "|---|---|---|---|---|")
		for _, item in section.Rows do
			local alone: string
			local measured = false
			if options.T and options.Measure then
				local ok, node = pcall(item.Build, options.T)
				if ok then
					local okS2C, min, max = pcall(options.Measure, node, "S2C")
					local okC2S, cmin, cmax = pcall(options.Measure, node, "C2S")
					if okS2C and okC2S then
						measured = true
						local s2c = range(min :: number, max)
						local c2s = range(cmin :: number, cmax)
						alone = if s2c == c2s then s2c else `{s2c} (C2S {c2s})`
						local expect = range(item.Expect[1], item.Expect[2])
						if s2c ~= expect then
							table.insert(
								report.Mismatches,
								`{item.Expr}: measured {s2c} B, the codec contract promises {expect} B`
							)
						end
						if item.ExpectC2S then
							local expectC2S = range(item.ExpectC2S[1], item.ExpectC2S[2])
							if c2s ~= expectC2S then
								table.insert(
									report.Mismatches,
									`{item.Expr}: measured {c2s} B client-to-server, the codec contract promises {expectC2S} B`
								)
							end
						end
					end
				end
			end
			if measured then
				report.Measured += 1
			else
				report.Unmeasured += 1
				unmeasuredNote = true
				local s2c = range(item.Expect[1], item.Expect[2])
				local c2s = if item.ExpectC2S then range(item.ExpectC2S[1], item.ExpectC2S[2]) else s2c
				alone = (if s2c == c2s then s2c else `{s2c} (C2S {c2s})`) .. " \\*"
			end
			table.insert(
				lines,
				`| \`{escape(item.Expr)}\` | \`{escape(item.Luau)}\` | {escape(item.Wire)} | {alone} | {escape(
					item.Check
				)} |`
			)
		end
		table.insert(lines, "")
	end
	if unmeasuredNote then
		table.insert(
			lines,
			"\\* Not measured: this page was generated without the codec modules, so the figure is the size the codec contract promises. Regenerate with `signet docs bytecost`."
		)
		table.insert(lines, "")
	end
	return table.concat(lines, "\n"), report
end

return ByteCost
