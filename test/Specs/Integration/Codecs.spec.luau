--!nonstrict
-- Real sends in both directions exercise each codec and the receive checks that depend
-- on the sender.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local arena = Instance.new("Folder")
arena.Name = "IntegrationCodecsArena"
arena.Parent = workspace
local inside = Instance.new("Part")
inside.Name = "Inside"
inside.Parent = arena
local outside = Instance.new("Part")
outside.Name = "Outside"
outside.Parent = workspace
local model = Instance.new("Model")
model.Name = "IntegrationCodecsModel"
model.Parent = workspace

local Point = t.Wrap(t.Vector2(t.Float(-1000, 1000, 1)), function(p)
	return Vector2.new(p.X, p.Y)
end, function(v)
	return { X = v.X, Y = v.Y }
end)

local Rgb = t.Custom({
	Id = "IntegrationRgb",
	MinSize = 3,
	MaxSize = 3,
	Write = function(b, offset, value)
		buffer.writeu8(b, offset, value.R)
		buffer.writeu8(b, offset + 1, value.G)
		buffer.writeu8(b, offset + 2, value.B)
		return 3
	end,
	Read = function(b, offset)
		return { R = buffer.readu8(b, offset), G = buffer.readu8(b, offset + 1), B = buffer.readu8(b, offset + 2) }, 3
	end,
	Validate = function(value)
		return type(value) == "table"
	end,
})

local Everything = {
	u8 = t.U8,
	u16 = t.U16,
	u24 = t.U24,
	u32 = t.U32,
	i8 = t.I8,
	i16 = t.I16,
	i24 = t.I24,
	i32 = t.I32,
	vu = t.VarUInt,
	vi = t.VarInt,
	f16 = t.F16,
	f24 = t.F24,
	f32 = t.F32,
	f64 = t.F64,
	int = t.Int(-5, 1000),
	unit = t.Float(0, 1, 1 / 256),
	flag = t.Bool,
	text = t.String(32),
	bytes = t.Buffer(16),
	color = t.Color3,
	udim = t.UDim2,
	range = t.NumberRange,
	v3 = t.Vector3(),
	v3q = t.Vector3(t.Float(-64, 64, 1 / 64)),
	v2 = t.Vector2(),
	cf = t.CFrame({ Rotation = "Exact" }),
	choice = t.Enum("Red", "Green", "Blue"),
	lit = t.Literal(1, 2, 3),
	opt = t.Optional(t.U8),
	none = t.Optional(t.U8),
	list = t.Array(t.U16, 16),
	bits = t.Array(t.Bool, 20),
	map = t.Map(t.String(8), t.U8, 8),
	set = t.Set(t.U8, 8),
	variant = t.Variant({ Num = t.U8, Text = t.String(8) }),
	either = t.Either(t.U8, t.String(8)),
	result = t.Result(t.U8, t.String(8)),
	nested = { inner = { deep = t.Bool, n = t.U8 } },
	part = t.Instance.BasePart,
	anything = t.AnyInstance,
	who = t.Player,
	material = t.EnumItem.Material,
	point = Point,
}

local Bundle = Net.Define("IntegrationCodecs", {
	All = Net.Duplex(Everything),
	Loose = Net.Duplex({ blob = t.Unknown(128), rgb = Rgb }, { AllowUnknown = true, AllowCustom = true }),
	Spot = Net.ToServer(t.Ref(t.Instance.BasePart, { Within = arena })),
	Mine = Net.ToServer(t.Ref(t.Instance.BasePart, { Owner = "Self" })),
	Group = Net.ToServer(t.Instance.Model),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function sample(player)
	local bytes = buffer.create(16)
	for i = 0, 15 do
		buffer.writeu8(bytes, i, i * 13 % 256)
	end
	return {
		u8 = 255,
		u16 = 65535,
		u24 = 16777215,
		u32 = 4294967295,
		i8 = -128,
		i16 = -32768,
		i24 = -8388608,
		i32 = -2147483648,
		vu = 2 ^ 40,
		vi = -(2 ^ 40),
		f16 = 1.5,
		f24 = -2.25,
		f32 = 3.25,
		f64 = math.pi,
		int = 999,
		unit = 0.5,
		flag = true,
		text = "héllo wörld",
		bytes = bytes,
		color = Color3.new(1, 0.5, 0),
		udim = UDim2.new(0.5, 10, 1, -20),
		range = NumberRange.new(1, 4),
		v3 = Vector3.new(1.5, -2.5, 1000),
		v3q = Vector3.new(1.25, -63.5, 0.015625),
		v2 = Vector2.new(-7, 9.5),
		cf = CFrame.new(1, 2, 3) * CFrame.Angles(0, math.pi / 2, 0),
		choice = "Blue",
		lit = 3,
		opt = 7,
		none = nil,
		list = { 1, 2, 65535 },
		bits = {
			true,
			false,
			true,
			true,
			false,
			false,
			true,
			false,
			true,
			true,
			true,
			false,
			false,
			false,
			true,
			false,
			true,
			false,
			true,
			true,
		},
		map = { a = 1, bb = 2 },
		set = { [3] = true, [9] = true },
		variant = { Type = "Text", Value = "hi" },
		either = "word",
		result = { Ok = false, Error = "nope" },
		nested = { inner = { deep = true, n = 42 } },
		part = inside,
		anything = model,
		who = player,
		material = Enum.Material.Grass,
		point = { X = 12, Y = -34 },
	}
end

local function check(got, sent)
	for key, value in sent do
		local v = got[key]
		local kind = typeof(value)
		if key == "cf" then
			local a, b = { v:GetComponents() }, { value:GetComponents() }
			for i = 1, 12 do
				expect(math.abs(a[i] - b[i]) < 1e-5).toBe(true)
			end
		elseif kind == "buffer" then
			expect(buffer.tostring(v)).toBe(buffer.tostring(value))
		elseif kind == "Color3" then
			-- Each t.Color3 channel has 8 bits, so allow half a step for rounding.
			local eps = 0.5 / 255 + 1e-6
			expect(math.abs(v.R - value.R) <= eps and math.abs(v.G - value.G) <= eps and math.abs(v.B - value.B) <= eps).toBe(
				true
			)
		else
			expect(v).toEqual(value)
		end
	end
	expect(got.none).toBeNil()
end

for _, mode in Harness.Modes do
	describe(`every codec end to end in Mode {mode}`, function()
		it("round-trips one struct holding every codec family, client to server and back", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local up, down
			sim.Server.All.On(function(player, data)
				expect(player).toBe(alice)
				up = data
			end)
			sim.As(bob).All.On(function(data)
				down = data
			end)
			local value = sample(bob)
			sim.As(alice).All.Fire(value)
			sim.Server.All.Fire(bob, sample(alice))
			sim.Step(2)
			expect(#sim.Violations(alice)).toBe(0)
			expect(up).never.toBeNil()
			check(up, value)
			expect(down).never.toBeNil()
			check(down, sample(alice))
		end)

		it("round-trips t.Unknown, t.Custom and t.Wrap where the define allows them", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local up, down
			sim.Server.Loose.On(function(_, data)
				up = data
			end)
			sim.As(alice).Loose.On(function(data)
				down = data
			end)
			local value = { blob = { 1, "two", { three = true } }, rgb = { R = 1, G = 2, B = 3 } }
			sim.As(alice).Loose.Fire(value)
			sim.Server.Loose.Fire(alice, value)
			sim.Step(2)
			expect(up).toEqual(value)
			expect(down).toEqual(value)
			expect(#sim.Violations(alice)).toBe(0)
		end)
	end)
end

describe("sender-aware C2S policies", function()
	it("t.Ref Within accepts an Instance inside the root and refuses one outside (policy, low)", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Spot.On(function(_, part)
			table.insert(got, part)
		end)
		sim.As(alice).Spot.Fire(inside)
		sim.Forge(alice, "Spot", outside)
		sim.As(alice).Spot.Fire(inside)
		sim.Step()
		-- Refusing one record must leave the others in the frame intact.
		expect(got).toEqual({ inside, inside })
		local violations = sim.Violations(alice)
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("InstancePolicy")
		expect(violations[1].Severity).toBe("Low")
	end)

	it("t.Ref Owner = Self accepts only Instances the sender owns", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local mine = Instance.new("Part")
		mine.Name = "AliceTool"
		mine.Parent = workspace
		FakePlayer.Own(alice, mine)
		local got = {}
		sim.Server.Mine.On(function(player, part)
			table.insert(got, { player, part })
		end)
		sim.As(alice).Mine.Fire(mine)
		sim.Forge(bob, "Mine", mine)
		sim.Step()
		expect(#got).toBe(1)
		expect(got[1][1]).toBe(alice)
		expect(#sim.Violations(alice)).toBe(0)
		expect(sim.Violations(bob)[1].Kind).toBe("InstancePolicy")
	end)

	it("a renamed Instance fails its binding tag as a race (no strike), the same Instance unchanged passes", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Group.On(function()
			got += 1
		end)
		sim.As(alice).Group.Fire(model)
		-- Rename the model between the client's send and the server's decode.
		model.Name = "IntegrationCodecsRenamed"
		sim.Step()
		model.Name = "IntegrationCodecsModel"
		sim.As(alice).Group.Fire(model)
		sim.Step()
		expect(got).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
		local dropped = sim.Stats().Definitions["IntegrationCodecs.Group"].Dropped
		expect(dropped.RefMismatch).toBe(1)
	end)

	it("refuses t.Unknown values over their byte budget from a client without striking honest ones", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Loose.On(function()
			got += 1
		end)
		expect(function()
			sim.As(alice).Loose.Fire({ blob = string.rep("x", 500), rgb = { R = 1, G = 1, B = 1 } })
		end).toThrow("IntegrationCodecs.Loose.Fire")
		sim.As(alice).Loose.Fire({ blob = "small", rgb = { R = 1, G = 1, B = 1 } })
		sim.Step()
		expect(got).toBe(1)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
