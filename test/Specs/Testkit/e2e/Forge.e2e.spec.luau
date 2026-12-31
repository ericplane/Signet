--!nonstrict
-- Forge must emit the same bytes and refs as the real codec for every valid value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Gate = require(script.Parent.Gate)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local it, expect = JestGlobals.it, JestGlobals.expect

local function hex(b: buffer, from: number, to: number): string
	local parts = {}
	for i = from, to - 1 do
		table.insert(parts, string.format("%02x", buffer.readu8(b, i)))
	end
	return table.concat(parts, " ")
end

Gate.Describe("Forge matches the codec byte for byte", function()
	local Net = Gate.Modules()
	local t = Net.T
	local internal = Net._Internal

	local part = Instance.new("Part")
	part.Name = "TestkitForgeTarget"
	part.Parent = workspace

	local twenty = {}
	for i = 1, 20 do
		twenty[i] = "m" .. i
	end

	-- Each name maps to a definition followed by the values to try.
	local cases = {
		Hit = {
			Net.ToServer({ target = t.Instance.BasePart, damage = t.U16, crit = t.Bool }),
			{ target = part, damage = 25, crit = true },
		},
		Move = {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Net.ToServerArgs(function(position: Vector3, speed: number, sprinting: boolean) end)(
				t.Vector3(),
				t.F32,
				t.Bool
			),
			Vector3.new(1, 2, 3),
			16,
			true,
		},
		Flags = {
			Net.ToServer({
				a = t.Bool,
				b = t.Optional(t.U8),
				c = t.Enum("x", "y", "z"),
				d = t.Either(t.U8, t.String(8)),
			}),
			{ a = true, b = 5, c = "z", d = "hi" },
		},
		Nested = {
			Net.ToServer({ inner = { on = t.Bool, v = t.U8 }, list = t.Array(t.Optional(t.Bool), 8) }),
			{ inner = { on = true, v = 9 }, list = { true } },
		},
		-- Nested struct header bits join their scope's header while
		-- they fit its last byte.
		Hoisted = {
			Net.ToServer({
				flag = t.Bool,
				inner = { on = t.Bool, v = t.U8, mode = t.Enum("a", "b", "c") },
				opt = t.Optional({ a = t.Bool, s = t.String(8) }),
			}),
			{ flag = true, inner = { on = true, v = 9, mode = "c" }, opt = { a = true, s = "hi" } },
		},
		HoistedAbsent = {
			Net.ToServer({ flag = t.Bool, opt = t.Optional({ a = t.Bool, deep = { b = t.Bool, n = t.U8 } }) }),
			{ flag = false },
		},
		HoistedDeep = {
			Net.ToServer({ flag = t.Bool, opt = t.Optional({ a = t.Bool, deep = { b = t.Bool, n = t.U8 } }) }),
			{ flag = true, opt = { a = false, deep = { b = true, n = 3 } } },
		},
		HoistedTuple = {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Net.ToServerArgs(function(on: boolean, extra: any) end)(t.Bool, t.Struct({ x = t.Bool, y = t.U8 })),
			true,
			{ x = true, y = 4 },
		},
		-- The array puts every element's header bits in one row before the bodies.
		RowColumnar = {
			Net.ToServer(t.Array(t.Struct({ id = t.U16, on = t.Bool, off = t.Bool, up = t.Bool }), 16)),
			{
				{ id = 1, on = true, off = false, up = true },
				{ id = 2, on = false, off = true, up = true },
				{ id = 3, on = true, off = true, up = false },
			},
		},
		RowGeneric = {
			Net.ToServer(t.Array(t.Struct({ name = t.String(8), on = t.Bool, tag = t.Optional(t.U8) }), 16)),
			{ { name = "a", on = true, tag = 7 }, { name = "bb", on = false }, { name = "", on = true, tag = 0 } },
		},
		Bools = { Net.ToServer(t.Array(t.Bool, 16)), { true, false, true, true, false, false, false, false, true } },
		Result = { Net.ToServer(t.Result(t.U8, t.String(8))), { Ok = false, Error = "no" } },
		Variant = { Net.ToServer(t.Variant({ A = t.U8, B = t.U16 })), { Type = "B", Value = 300 } },
		Map = { Net.ToServer(t.Map(t.String(8), t.U8, 4)), { k = 3 } },
		Numbers = {
			Net.ToServer({
				i16 = t.I16,
				u24 = t.U24,
				vu = t.VarUInt,
				vi = t.VarInt,
				f16 = t.F16,
				q = t.Float(-1, 1, 1 / 1024),
				int = t.Int(1, 9),
				angle = t.Angle,
				f64 = t.F64,
			}),
			{ i16 = -2, u24 = 70000, vu = 300, vi = -5, f16 = 0.5, q = 0.25, int = 7, angle = 1, f64 = 1 / 3 },
		},
		Text = { Net.ToServer({ s = t.String(16), b = t.Buffer(8) }), { s = "hello", b = buffer.fromstring("ab") } },
		Datatypes = {
			Net.ToServer({ v2 = t.Vector2(), color = t.Color3, size = t.UDim2, range = t.NumberRange }),
			{
				v2 = Vector2.new(1, 2),
				color = Color3.new(1, 0, 0.5),
				size = UDim2.new(0.5, 10, 1, -4),
				range = NumberRange.new(1, 2),
			},
		},
		Frames = {
			Net.ToServer({
				aligned = t.CFrame(),
				rotated = t.CFrame(),
				quat = t.CFrame({ Rotation = "Quat", Bits = 15 }),
			}),
			{
				aligned = CFrame.new(1, 2, 3),
				rotated = CFrame.new(4, 5, 6) * CFrame.Angles(0.3, 0.2, 0.1),
				quat = CFrame.Angles(0, 1, 0),
			},
		},
		Inline = {
			Net.ToServer({
				a = t.Optional(t.Bool),
				b = t.Optional(t.Either(t.Bool, t.U8)),
				c = t.Either(t.Bool, t.U8),
				d = t.Either(t.U8, t.Optional(t.Bool)),
				e = t.Result(t.Bool, t.Enum("x", "y", "z")),
				f = t.Optional(t.Bool),
			}),
			{ a = true, b = nil, c = 7, d = false, e = { Ok = false, Error = "z" }, f = false },
		},
		InlineTop = { Net.ToServer(t.Optional(t.Either(t.Bool, t.U8))), true },
		WrappedFlag = {
			Net.ToServer({
				on = t.Bool,
				w = t.Wrap(t.Bool, function(v)
					return v.On
				end, function(on)
					return { On = on }
				end),
				o = t.Optional(t.Wrap(t.Bool, function(v)
					return v.On
				end, function(on)
					return { On = on }
				end)),
			}),
			{ on = true, w = { On = true }, o = { On = false } },
		},
		InlineArray = { Net.ToServer(t.Array(t.Either(t.Bool, t.U8), 4)), { true, 3, false } },
		-- Exact rotation writes all 12 results of GetComponents in order,
		-- starting with the position.
		Exact = {
			Net.ToServer(t.CFrame({ Rotation = "Exact" })),
			CFrame.new(4, 5, 6) * CFrame.Angles(0.3, 0.2, 0.1),
		},
		Tags = { Net.ToServer({ lit = t.Literal(1, 2), big = t.Enum(table.unpack(twenty)) }), { lit = 2, big = "m17" } },
		Wrapped = {
			Net.ToServer(t.Wrap(t.U8, function(v)
				return v.Id
			end, function(id)
				return { Id = id }
			end)),
			{ Id = 42 },
		},
	}

	local defs = {}
	for name, case in cases do
		defs[name] = case[1]
	end
	local bundle = Net.Define("TestkitE2EForge", defs)
	local record = internal.BundleRecord(bundle)

	for name, case in cases do
		it(name, function()
			local member = record.ByPath[name]
			local codec = member.Payload.C2S
			local values = table.pack(table.unpack(case, 2))
			local s = internal.Codec.Writer.NewStream()
			local b, c, status = codec.Encode(s, s.Buf, 0, table.unpack(values, 1, values.n))
			expect(status).toBeNil()
			local schema = if member.Tuple then member.Args else member.Schema
			local forged, len, refs = Forge.Encode(Net, schema, member.Tuple, "C2S", table.unpack(values, 1, values.n))
			expect(hex(forged, 0, len)).toBe(hex(b, 0, c))
			expect(#refs).toBe(s.RefN)
			for i = 1, s.RefN do
				expect(refs[i]).toBe(s.Refs[i])
			end
		end)
	end
end)
