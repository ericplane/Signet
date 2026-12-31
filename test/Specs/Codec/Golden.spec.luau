--!nonstrict
-- Golden bytes are tied to the protocol version.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = H.T
local Version = require(H.Signet.Version)

local function hex(schema, value, direction)
	local bytes, _, st = H.Encode(H.Codec(schema, direction), value)
	assert(st == nil, `encode failed: {tostring(st)}`)
	return H.Hex(bytes)
end

-- This independent FNV-1a16 calculation splits the multiplication into 16-bit parts so
-- the check does not depend on Codec/Refs.
local function fnv16(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		local lo, hi = h % 65536, h // 65536
		h = (lo * 16777619 + ((hi * 16777619) % 65536) * 65536) % 4294967296
	end
	return bit32.bxor(h // 65536, h % 65536)
end

-- The golden payload uses the same seeded generator as the codec benchmark.
local seed = 12345
local function rand(): number
	seed = (seed * 1664525 + 1013904223) % 4294967296
	return seed / 4294967296
end

local function entities(n: number)
	seed = 12345
	local list = table.create(n)
	for i = 1, n do
		list[i] = {
			id = i * 7 + 3,
			pos = vector.create(H.F32(rand() * 1000 - 500), H.F32(rand() * 200), H.F32(rand() * 1000 - 500)),
			rot = vector.create(
				H.F32((rand() * 2 - 1) * math.pi * 0.5),
				H.F32((rand() * 2 - 1) * math.pi),
				H.F32((rand() * 2 - 1) * 0.3)
			),
			hp = math.floor(rand() * 101),
			alive = rand() < 0.9,
			crouching = rand() < 0.2,
			sprinting = rand() < 0.4,
			grounded = rand() < 0.7,
		}
	end
	return list
end

local Entity = t.Struct({
	id = t.U16,
	pos = t.Vector3(),
	rot = t.Vector3(t.Angle),
	hp = t.U8,
	alive = t.Bool,
	crouching = t.Bool,
	sprinting = t.Bool,
	grounded = t.Bool,
})

describe("protocol", function()
	it("golden bytes are tied to protocol 1", function()
		expect(Version.Protocol).toBe(1)
	end)
end)

describe("scalars", function()
	it("writes little-endian fixed widths", function()
		expect(hex(t.U16, 25)).toBe("19 00")
		expect(hex(t.I16, -2)).toBe("fe ff")
		expect(hex(t.U24, 0x010203)).toBe("03 02 01")
		expect(hex(t.I24, -1)).toBe("ff ff ff")
		expect(hex(t.F32, 16)).toBe("00 00 80 41")
		expect(hex(t.F16, 1)).toBe("00 3c")
		expect(hex(t.Int(1, 9), 9)).toBe("08")
		expect(hex(t.Float(0, 1, 1 / 255), 1)).toBe("ff")
		expect(hex(t.Angle, math.pi)).toBe("00 80")
		expect(hex(t.Bool, true)).toBe("01")
	end)

	it("writes LEB128 and split zigzag varints", function()
		expect(hex(t.VarUInt, 127)).toBe("7f")
		expect(hex(t.VarUInt, 128)).toBe("80 01")
		expect(hex(t.VarUInt, 300)).toBe("ac 02")
		expect(hex(t.VarInt, 0)).toBe("00")
		expect(hex(t.VarInt, -1)).toBe("01")
		expect(hex(t.VarInt, 1)).toBe("02")
		expect(hex(t.VarInt, -64)).toBe("7f")
		expect(hex(t.VarInt, 64)).toBe("80 01")
	end)

	it("sends a UserId as t.VarInt: one past 2^32 in 5 bytes, Studio's -1 in 1", function()
		expect(t.UserId).toBe(t.VarInt)
		expect(#string.split(hex(t.UserId, 10_000_000_000), " ")).toBe(5)
		expect(#string.split(hex(t.UserId, 123_456_789), " ")).toBe(4)
		expect(hex(t.UserId, -1)).toBe("01")
	end)

	it("packs enum tags and optional presence into the scope header", function()
		-- Sorted keys put Bool a in bit 0, Optional b in bit 1 and the 3 choices of
		-- Enum c in bits 2 and 3.
		local schema = { a = t.Bool, b = t.Optional(t.U8), c = t.Enum("x", "y", "z") }
		expect(hex(schema, { a = true, b = 5, c = "z" })).toBe("0b 05")
		expect(hex(schema, { a = false, c = "x" })).toBe("00")
	end)

	it("writes headers over 32 bits little-endian", function()
		local fields = {}
		local value = {}
		for i = 1, 40 do
			local key = string.format("f%02d", i)
			fields[key] = t.Bool
			value[key] = i == 1 or i == 40
		end
		expect(hex(fields, value)).toBe("01 00 00 00 80")
	end)

	it("writes CFrames: aligned 13 B, auto 19 B, quat 18 B, exact 48 B", function()
		local id = CFrame.new(1, 2, 3)
		expect(#string.split(hex(t.CFrame(), id), " ")).toBe(13)
		expect(string.sub(hex(t.CFrame(), id), 1, 2)).toBe("00")
		local turned = CFrame.new(1, 2, 3) * CFrame.Angles(0.3, 0.2, 0.1)
		expect(#string.split(hex(t.CFrame(), turned), " ")).toBe(19)
		expect(#string.split(hex(t.CFrame({ Rotation = "Quat" }), turned), " ")).toBe(18)
		expect(#string.split(hex(t.CFrame({ Rotation = "Quat", Bits = 10, Position = t.F16 }), turned), " ")).toBe(10)
		expect(#string.split(hex(t.CFrame({ Rotation = "Exact" }), turned), " ")).toBe(48)
		expect(#string.split(hex(t.CFrame({ Rotation = "Aligned" }), id), " ")).toBe(13)
	end)

	it("writes the Roblox datatypes at their documented sizes", function()
		local function size(schema, v)
			return #string.split(hex(schema, v), " ")
		end
		expect(size(t.Color3, Color3.new(1, 0, 0.5))).toBe(3)
		expect(hex(t.Color3, Color3.new(1, 0, 0.5))).toBe("ff 00 80")
		-- selene: allow(roblox_incorrect_color3_new_bounds)
		expect(size(t.Color3Hdr, Color3.new(2, 0, 0))).toBe(6)
		expect(size(t.UDim, UDim.new(0.5, 10))).toBe(8)
		expect(size(t.UDim2, UDim2.new(0.5, 10, 1, -4))).toBe(16)
		expect(size(t.BrickColor, BrickColor.new("Bright red"))).toBe(2)
		expect(size(t.NumberRange, NumberRange.new(1, 2))).toBe(8)
		expect(size(t.DateTime, DateTime.fromUnixTimestampMillis(1700000000123))).toBe(6)
		expect(size(t.NumberSequence(4), NumberSequence.new(0, 1))).toBe(1 + 12 * 2)
		expect(size(t.ColorSequence(4), ColorSequence.new(Color3.new(1, 1, 1)))).toBe(1 + 7 * 2)
		expect(size(t.Vector3(t.F16), vector.create(1, 2, 3))).toBe(6)
		expect(size(t.Vector2(), Vector2.new(1, 2))).toBe(8)
		expect(size(t.EnumItem.KeyCode, Enum.KeyCode.A)).toBe(1)
		expect(size(t.EnumItem.KeyCode, Enum.KeyCode.KeypadZero)).toBe(2)
	end)

	it("writes a t.Ticket as its 8 raw bytes in both directions; only the server's reader records it", function()
		for _, dir in { "C2S", "S2C" } do
			expect(hex(t.Ticket("Offer"), "ABCDEFGH", dir)).toBe("41 42 43 44 45 46 47 48")
			expect(
				hex(
					t.Struct({ on = t.Bool, ticket = t.Ticket("Offer") }),
					{ on = true, ticket = "\0\1\2\3\4\5\6\7" },
					dir
				)
			).toBe("01 00 01 02 03 04 05 06 07")
		end
		local schema = t.Array(t.Ticket("Offer"), 4)
		local bytes = H.Bytes("02 41 41 41 41 41 41 41 41 42 42 42 42 42 42 42 42")
		local st, c, out, r = H.Decode(H.Codec(schema, "C2S"), bytes)
		expect(st).toBe(0)
		expect(c).toBe(17)
		expect(out[1]).toEqual({ "AAAAAAAA", "BBBBBBBB" })
		expect(r.TicketN).toBe(2)
		expect(r.Tickets[2]).toBe("BBBBBBBB")
		expect(r.TicketScopes[1]).toBe("Offer")
		local _, _, s2c, client = H.Decode(H.Codec(schema, "S2C"), bytes)
		expect(s2c[1]).toEqual({ "AAAAAAAA", "BBBBBBBB" })
		expect(client.TicketN).toBe(0)
		local _, _, _, skipped = H.Decode(H.Codec(schema, "C2S"), bytes, nil, { Skip = true })
		expect(skipped.TicketN).toBe(0)
		expect((H.Encode(H.Codec(t.Ticket("Offer")), "short"))).toBe(nil)
		expect(H.Codec(t.Ticket("Offer")).Explain(12345678)).toMatch(
			'expected a ticket from Net.Server.Issue %(t.Ticket%("Offer"%)%)'
		)
	end)
end)

describe("worked examples", function()
	it("(a) Hit: header, damage, then the binding tag; the Instance is a vararg", function()
		local workspace = game:GetService("Workspace")
		local dummy = Instance.new("Model")
		dummy.Name = "Dummy"
		dummy.Parent = workspace
		local head = Instance.new("Part")
		head.Name = "Head"
		head.Parent = dummy
		local Hit = { target = t.Instance.BasePart, damage = t.U16, crit = t.Bool }
		local codec = H.Codec(Hit, "C2S")
		local bytes, refs = H.Encode(codec, { target = head, damage = 25, crit = true })
		local tag = fnv16("Part\0Head\0Dummy")
		expect(H.Hex(bytes)).toBe(string.format("01 19 00 %02x %02x", tag % 256, tag // 256))
		expect(refs[1]).toBe(head)
		-- The server sends no binding tag, so the Instance takes 0 bytes in the body.
		local s2c = H.Encode(H.Codec(Hit, "S2C"), { target = head, damage = 25, crit = true })
		expect(H.Hex(s2c)).toBe("01 19 00")
		dummy:Destroy()
	end)

	it("(a) Move tuple: header bit, position, speed", function()
		local codec = H.Args({ t.Vector3(), t.F32, t.Bool }, "C2S")
		local bytes = H.Encode(codec, vector.create(1, 2, 3), 16, true)
		expect(buffer.len(bytes)).toBe(1 + 12 + 4)
		expect(buffer.readu8(bytes, 0)).toBe(1)
		expect(H.Hex(bytes):sub(-11)).toBe("00 00 80 41")
	end)

	it("(b) the 100-entity snapshot is 2151 B (21 B per element and a 50 B flag row)", function()
		local codec = H.Codec(t.Array(Entity, 128))
		local list = entities(100)
		local bytes = H.Encode(codec, list)
		expect(buffer.len(bytes)).toBe(2151)
		local decoded = H.RoundTrip(codec, list)
		for i, e in list do
			local d = decoded[i]
			expect(d.id).toBe(e.id)
			expect(d.hp).toBe(e.hp)
			expect(d.pos).toBe(e.pos)
			expect(d.alive).toBe(e.alive)
			expect(d.grounded).toBe(e.grounded)
			expect(math.abs(((d.rot.Y - e.rot.Y) + math.pi) % (2 * math.pi) - math.pi) < 1e-4).toBe(true)
		end
	end)

	it("(b) with a quantized position the snapshot is 1551 B", function()
		local Quantized = t.Struct({
			id = t.U16,
			pos = t.Vector3(t.Float(-2040, 2040, 1 / 16)),
			rot = t.Vector3(t.Angle),
			hp = t.U8,
			alive = t.Bool,
			crouching = t.Bool,
			sprinting = t.Bool,
			grounded = t.Bool,
		})
		local bytes = H.Encode(H.Codec(t.Array(Quantized, 128)), entities(100))
		expect(buffer.len(bytes)).toBe(1551)
	end)

	it("1000 booleans are 127 B", function()
		local list = table.create(1000)
		for i = 1, 1000 do
			list[i] = i % 3 == 0
		end
		local bytes = H.Encode(H.Codec(t.Array(t.Bool, 1000)), list)
		expect(buffer.len(bytes)).toBe(127)
	end)

	it("the profile payload is 57 B (guild's and settings' header bits ride in the profile's header)", function()
		local Profile = {
			name = t.String(64),
			title = t.Optional(t.String(64)),
			level = t.U16,
			guild = t.Optional({ name = t.String(64), rank = t.U8, motto = t.Optional(t.String(256)) }),
			settings = { volume = t.U8, sensitivity = t.F32, language = t.Optional(t.String(16)) },
			lastMessage = t.Optional(t.String(1024)),
		}
		local value = {
			name = "Builderman_1234",
			title = "Grand Champion",
			level = 57,
			guild = { name = "Night Owls", rank = 3 },
			settings = { volume = 80, sensitivity = H.F32(0.35), language = "en-US" },
		}
		expect(buffer.len((H.Encode(H.Codec(Profile), value)))).toBe(57)
	end)

	it("the small (u8, f32) event body is 5 B (6 with its 1 B wire id)", function()
		local bytes = H.Encode(H.Args({ t.U8, t.F32 }), 7, H.F32(3.25))
		expect(H.Hex(bytes)).toBe("07 00 00 50 40")
	end)

	it("the 50-entry map<string, u32> is 592 B", function()
		local m = {}
		seed = 12345
		for i = 1, 50 do
			m["item_" .. i] = math.floor(rand() * 100001)
		end
		local bytes = H.Encode(H.Codec(t.Map(t.String(64), t.U32, 1000)), m)
		expect(buffer.len(bytes)).toBe(592)
	end)

	it("(c) the Buy request is 7 B of body and the ok response 14 B", function()
		local Item = t.Struct({ id = t.U16, name = t.String(24), rarity = t.Enum("common", "rare", "epic") })
		local request = H.Encode(H.Codec({ item = t.String(32), qty = t.U8 }, "C2S"), { item = "Sword", qty = 1 })
		expect(H.Hex(request)).toBe("05 53 77 6f 72 64 01")
		local response = H.Codec(t.Result({ coins = t.U32, item = Item }, t.Enum("not-enough-coins", "sold-out")))
		local ok = H.Encode(
			response,
			{ Ok = true, Value = { coins = 500, item = { id = 7, name = "Sword", rarity = "epic" } } }
		)
		expect(H.Hex(ok)).toBe("01 f4 01 00 00 02 07 00 05 53 77 6f 72 64")
		local err = H.Encode(response, { Ok = false, Error = "sold-out" })
		expect(H.Hex(err)).toBe("02")
	end)

	it("(d) a 30-player latest snapshot is 271 B", function()
		local Pos = t.Array(t.Struct({ id = t.U8, pos = t.Vector3(t.Float(-2040, 2040, 1 / 16)), yaw = t.Angle }), 32)
		local list = {}
		for i = 1, 30 do
			list[i] = { id = i, pos = vector.create(i, -i, i * 2), yaw = i / 10 }
		end
		expect(buffer.len((H.Encode(H.Codec(Pos), list)))).toBe(271)
	end)
end)
