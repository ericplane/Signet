--!nonstrict
-- The codecs in Schema/Wraps convert a value and send it through other codecs. Each
-- must keep its value and its documented size, and report errors like any other codec
-- of t.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Harness = require(script.Parent.Parent.Integration.Harness)
local Canon = require(Signet.Schema.Canon)
local Zero = require(Signet.Codec.Zero)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
end)

local UUID = "0F8FAD5B-D9CB-469F-A165-70867728950E"

-- Net.Encode adds a 5-byte header, so subtract it to measure the body alone.
local function size(codec, value): number
	return buffer.len(Net.Encode(codec, value)) - 5
end

local function trip(codec, value)
	local result = Net.Decode(codec, Net.Encode(codec, value))
	expect(result.Error).toBeNil()
	return result.Value
end

local function raised(fn, ...): string
	local ok, err = pcall(fn, ...)
	expect(ok).toBe(false)
	return (string.gsub(tostring(err), "^.-:%d+: ", ""))
end

-- Lune's Vector3 userdata never compares equal to a vector. Compare the components
-- instead.
local function xyz(v): { number }
	return { v.X, v.Y, v.Z }
end

-- The matrix difference stays accurate for small angles where acos loses precision.
local function angleBetween(a: CFrame, b: CFrame): number
	local ca, cb = { a:GetComponents() }, { b:GetComponents() }
	local sum = 0
	for i = 4, 12 do
		local d = ca[i] - cb[i]
		sum += d * d
	end
	return 2 * math.asin(math.min(1, math.sqrt(sum) / (2 * math.sqrt(2))))
end

-- Shoemake's method samples rotations uniformly.
local function randomRotation(rng: Random): CFrame
	local u1, u2, u3 = rng:NextNumber(), rng:NextNumber(), rng:NextNumber()
	local a, b = math.sqrt(1 - u1), math.sqrt(u1)
	local tau = 2 * math.pi
	return CFrame.new(
		0,
		0,
		0,
		a * math.sin(tau * u2),
		a * math.cos(tau * u2),
		b * math.sin(tau * u3),
		b * math.cos(tau * u3)
	)
end

describe("the converting codecs of t", function()
	it("gives one codec per precision of a rotation and names the three there are", function()
		expect(t.Rotation()).toBe(t.Rotation(10))
		expect(t.Rotation(7)).never.toBe(t.Rotation(15))
		for _, bits in { 8, 0, "10" } do
			expect(raised(t.Rotation, bits)).toBe(
				`Signet: t.Rotation expects 7, 10 or 15 bits per component (3, 4 or 6 bytes), got {bits}`
			)
		end
		expect({ Canon.Text(t.Rotation(7)), Canon.Text(t.Uuid) }).toEqual({ "rotation(7)", "uuid" })
	end)

	it("round-trips each value in its documented size", function()
		expect(size(t.Uuid, UUID)).toBe(16)
		expect(trip(t.Uuid, string.lower(UUID))).toBe(UUID)
		expect(trip(t.Uuid, `\{{UUID}}`)).toBe(UUID)
		expect(trip(t.Uuid, "00000000-0000-0000-0000-000000000000")).toBe("00000000-0000-0000-0000-000000000000")
		expect(trip(t.Uuid, "ffffffff-ffff-ffff-ffff-ffffffffffff")).toBe("FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")

		local ray = trip(t.Ray, Ray.new(Vector3.new(1, 2, 3), Vector3.new(0, -1, 0.5)))
		expect({ typeof(ray), xyz(ray.Origin), xyz(ray.Direction) }).toEqual({ "Ray", { 1, 2, 3 }, { 0, -1, 0.5 } })
		expect(size(t.Ray, ray)).toBe(24)

		local rect = trip(t.Rect, Rect.new(Vector2.new(1, 2), Vector2.new(30, 40.5)))
		expect({ typeof(rect), rect.Min.X, rect.Min.Y, rect.Max.X, rect.Max.Y }).toEqual({ "Rect", 1, 2, 30, 40.5 })
		expect(size(t.Rect, rect)).toBe(16)

		local cell = trip(t.Vector3int16, Vector3int16.new(-32768, 0, 32767))
		expect({ typeof(cell), cell.X, cell.Y, cell.Z }).toEqual({ "Vector3int16", -32768, 0, 32767 })
		expect(size(t.Vector3int16, cell)).toBe(6)

		local pixel = trip(t.Vector2int16, Vector2int16.new(-1, 300))
		expect({ typeof(pixel), pixel.X, pixel.Y }).toEqual({ "Vector2int16", -1, 300 })
		expect(size(t.Vector2int16, pixel)).toBe(4)

		local info = TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.InOut, 3, true, 0.25)
		local tween = trip(t.TweenInfo, info)
		expect({
			typeof(tween),
			tween.Time,
			tween.EasingStyle,
			tween.EasingDirection,
			tween.RepeatCount,
			tween.Reverses,
			tween.DelayTime,
		}).toEqual({ "TweenInfo", 0.5, Enum.EasingStyle.Back, Enum.EasingDirection.InOut, 3, true, 0.25 })
		expect(size(t.TweenInfo, info)).toBe(12)
		expect(trip(t.TweenInfo, TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1)).RepeatCount).toBe(
			-1
		)
		for _, count in { 63, 64, 255, 300, 100000 } do
			local long = TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.InOut, count, true, 0.25)
			expect(trip(t.TweenInfo, long).RepeatCount).toBe(count)
			expect(size(t.TweenInfo, long)).toBe(if count < 64 then 12 elseif count < 8192 then 13 else 14)
		end

		expect({ size(t.Rotation(7), CFrame.identity), size(t.Rotation(), CFrame.identity) }).toEqual({ 3, 4 })
		expect(size(t.Rotation(15), CFrame.identity)).toBe(6)
	end)

	it("keeps a rotation within its precision's bound, and leaves the position behind", function()
		local rng = Random.new(166)
		local special = {
			CFrame.identity,
			CFrame.Angles(math.pi, 0, 0),
			CFrame.Angles(0, math.pi, 0),
			CFrame.Angles(0, 0, math.pi),
			CFrame.Angles(0, math.pi / 2, 0),
			CFrame.Angles(0, 0, -math.pi / 2),
			-- This rotation gives the quaternion (1/2, 1/2, 1/2, 1/2).
			CFrame.fromAxisAngle(Vector3.new(1, 1, 1) / math.sqrt(3), 2 * math.pi / 3),
			CFrame.fromAxisAngle(Vector3.new(-1, 1, -1) / math.sqrt(3), -2 * math.pi / 3),
		}
		for _, bits in { 7, 10, 15 } do
			local codec = t.Rotation(bits)
			-- Each of the three stored components can be off by half a step. The error
			-- bound is largest when the omitted component is as small as possible
			-- (1/2).
			local bound = 2 * math.sqrt(6) / (2 ^ bits - 1)
			local worst = 0
			for _, cf in special do
				worst = math.max(worst, angleBetween(cf, trip(codec, cf)))
			end
			for _ = 1, 400 do
				local cf = randomRotation(rng)
				worst = math.max(worst, angleBetween(cf, trip(codec, cf)))
			end
			expect(worst <= bound + 1e-6).toBe(true)
			expect(worst > bound / 4).toBe(true)
		end
		local turned = trip(t.Rotation(), CFrame.new(5, 6, 7) * CFrame.Angles(0, 1, 0))
		expect(xyz(turned.Position)).toEqual({ 0, 0, 0 })
		expect(angleBetween(turned, CFrame.Angles(0, 1, 0)) < 0.005).toBe(true)
	end)

	it("evens out a CFrame whose axes have drifted from length 1", function()
		local pure = CFrame.Angles(1, 0, 0)
		local parts = { pure:GetComponents() }
		for i = 4, 12 do
			parts[i] *= 1.05
		end
		local drifted = CFrame.new(table.unpack(parts))
		expect(angleBetween(trip(t.Rotation(15), drifted), pure) < 0.02).toBe(true)
	end)

	it("takes the braces off a braced UUID and nothing else", function()
		for _, text in { `x{UUID}x`, `({UUID})`, `\{{UUID}x`, `x{UUID}}`, ` {UUID} ` } do
			expect(#text).toBe(38)
			expect((pcall(Net.Encode, t.Uuid, text))).toBe(false)
		end
	end)

	it("refuses bytes that are no rotation, and so has no zero value for one", function()
		for _, bits in { 7, 10, 15 } do
			local codec = t.Rotation(bits)
			local bytes = Net.Encode(codec, CFrame.identity)
			local empty = buffer.create(buffer.len(bytes))
			buffer.copy(empty, 0, bytes, 0, 5) -- the header stays and the body is zero
			expect(Net.Decode(codec, bytes).Ok).toBe(true)
			expect(Net.Decode(codec, empty).Error).toBe(
				`the bytes do not decode as this schema (Range at t.Rotation({bits}))`
			)
			expect((Zero.Of(codec))).toBe(false)
		end
		local bytes = Net.Encode(t.Rotation(7), CFrame.identity)
		-- Components of 0, 0 and 63 out of 127 give a length of 1.00003.
		buffer.writeu8(bytes, 5, 63)
		buffer.writeu16(bytes, 6, 0)
		expect(Net.Decode(t.Rotation(7), bytes).Ok).toBe(false)
		-- 15-bit components take 47 bits. The last bit of the six bytes would name a fifth
		-- component.
		bytes = Net.Encode(t.Rotation(15), CFrame.identity)
		expect(buffer.readu8(bytes, 6)).toBe(0x70)
		buffer.writeu8(bytes, 6, 0xF0)
		expect(Net.Decode(t.Rotation(15), bytes).Ok).toBe(false)
	end)

	it("names the field, the codec and the value when it refuses one", function()
		local Bundle = Net.Define("WrapsErrors", {
			Spin = Net.ToServer({
				id = t.Uuid,
				facing = t.Rotation(),
				cells = t.Array(t.Vector3int16, 4),
				ray = t.Optional(t.Ray),
			}),
		})
		local sim = track.Loopback(Bundle)
		local alice = sim.As(sim.Players[1])
		local function refusal(field: string, value): string
			local data = { id = UUID, facing = CFrame.identity, cells = {} }
			data[field] = value
			return raised(alice.Spin.Fire, data)
		end
		expect({
			refusal("id", "not-a-uuid"),
			refusal("id", nil),
			refusal("facing", Vector3.zero),
			refusal("cells", { Vector3int16.new(1, 2, 3), 5 }),
			refusal("cells", { Vector3.new(1, 2, 3) }),
			refusal("ray", Ray.new(Vector3.new(0, 0 / 0, 0), Vector3.zero)),
		}).toEqual({
			`Signet: WrapsErrors.Spin.Fire: data.id: expected UUID like "{UUID}" (t.Uuid), got "not-a-uuid"`,
			`Signet: WrapsErrors.Spin.Fire: data.id: expected UUID like "{UUID}" (t.Uuid), got nil`,
			"Signet: WrapsErrors.Spin.Fire: data.facing: expected CFrame with a finite rotation (t.Rotation(10)), got (0, 0, 0)",
			"Signet: WrapsErrors.Spin.Fire: data.cells[2]: expected Vector3int16 (t.Vector3int16), got 5",
			"Signet: WrapsErrors.Spin.Fire: data.cells[1]: expected Vector3int16 (t.Vector3int16), got (1, 2, 3)",
			"Signet: WrapsErrors.Spin.Fire: data.ray.origin: expected finite Vector3 (t.Vector3()), got (0, nan, 0)",
		})
		local turned = CFrame.Angles(0, 1, 0)
		local lookalike = {
			GetComponents = function()
				return turned:GetComponents()
			end,
		}
		expect((pcall(alice.Spin.Fire, { id = UUID, facing = lookalike, cells = {} }))).toBe(false)
	end)

	it("tells the codecs apart in t.Either", function()
		local either = t.Either(t.Uuid, t.Either(t.Rotation(), t.U8))
		expect({ trip(either, UUID), typeof(trip(either, CFrame.identity)), trip(either, 7) }).toEqual({
			UUID,
			"CFrame",
			7,
		})
		local both = { Say = Net.ToServer(t.Either(t.Uuid, t.String(8))) }
		expect(raised(Net.Define, "WrapsEither", both)).toBe(
			"Signet: WrapsEither.Say: t.Either(t.Uuid, t.String(8)) members are both strings; use t.Variant"
		)
	end)

	it("lets t.Refine see a value as it will arrive", function()
		local seen = {}
		local upper = t.Refine(t.Uuid, function(id)
			table.insert(seen, id)
			return id == string.upper(id)
		end, "an upper-case id")
		expect(trip(upper, string.lower(UUID))).toBe(UUID)
		expect(seen).toEqual({ UUID, UUID })
		local turns = {}
		local turned = t.Refine(t.Rotation(7), function(cf)
			table.insert(turns, { cf:GetComponents() })
			return true
		end, "any rotation")
		trip(turned, CFrame.Angles(0, 1, 0))
		expect(#turns).toBe(2)
		expect(turns[1]).toEqual(turns[2])
	end)

	it("goes from a client to the server without AllowCustom, and back", function()
		local Bundle = Net.Define("WrapsTrip", {
			Spin = Net.ToServer({ id = t.Uuid, facing = t.Rotation(), cell = t.Vector3int16 }),
			Show = Net.ToClient({ area = t.Rect, beam = t.Ray, tween = t.TweenInfo }),
		})
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local spun, shown
		sim.Server.Spin.On(function(player, value)
			spun = { player, value }
		end)
		sim.As(alice).Show.On(function(value)
			shown = value
		end)
		local facing = CFrame.Angles(0, math.pi / 2, 0)
		sim.As(alice).Spin.Fire({ id = string.lower(UUID), facing = facing, cell = Vector3int16.new(1, -2, 3) })
		sim.Server.Show.Fire(alice, {
			area = Rect.new(0, 0, 10, 20),
			beam = Ray.new(Vector3.new(0, 5, 0), Vector3.new(0, -10, 0)),
			tween = TweenInfo.new(2, Enum.EasingStyle.Sine),
		})
		sim.Step(3)
		expect(spun[1]).toBe(alice)
		expect({ spun[2].id, spun[2].cell.X, spun[2].cell.Y, spun[2].cell.Z }).toEqual({ UUID, 1, -2, 3 })
		expect(angleBetween(spun[2].facing, facing) < 2 * math.sqrt(6) / 1023).toBe(true)
		expect({
			shown.area.Max.X,
			shown.area.Max.Y,
			xyz(shown.beam.Direction),
			shown.tween.Time,
			shown.tween.EasingStyle,
		}).toEqual({
			10,
			20,
			{ 0, -10, 0 },
			2,
			Enum.EasingStyle.Sine,
		})
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
