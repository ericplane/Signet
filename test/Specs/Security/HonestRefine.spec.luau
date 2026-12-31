--!nonstrict
-- A refinement sees the value as it arrives. A client must earn no strike for sending a
-- value its own check accepts, even if the sender cannot know the final value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)
local Values = require(script.Parent.Parent.EngineSched.RandomValues)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Part = t.Instance.BasePart
local FAST = { PerSecond = 5000, Burst = 5000 }

-- Compare engine values by their numeric components and treat both signs of zero alike.
local function bytesOf(v): string
	local kind = typeof(v)
	if kind == "number" then
		return string.pack("<d", v + 0)
	elseif kind == "string" then
		return v
	elseif kind == "buffer" then
		return buffer.tostring(v)
	elseif kind == "vector" or kind == "Vector3" then
		return string.pack("<ddd", v.X + 0, v.Y + 0, v.Z + 0)
	elseif kind == "Vector2" then
		return string.pack("<dd", v.X + 0, v.Y + 0)
	elseif kind == "CFrame" then
		return string.pack("<" .. string.rep("d", 12), v:GetComponents())
	elseif kind == "Color3" then
		return string.pack("<ddd", v.R, v.G, v.B)
	elseif kind == "UDim" then
		return string.pack("<dd", v.Scale, v.Offset)
	elseif kind == "UDim2" then
		return bytesOf(v.X) .. bytesOf(v.Y)
	elseif kind == "NumberRange" then
		return string.pack("<dd", v.Min, v.Max)
	elseif kind == "NumberSequence" or kind == "ColorSequence" then
		local parts = {}
		for i, point in v.Keypoints do
			local envelope = if kind == "NumberSequence" then point.Envelope else 0
			parts[i] = bytesOf(point.Time) .. bytesOf(point.Value) .. bytesOf(envelope)
		end
		return table.concat(parts)
	elseif kind == "DateTime" then
		return bytesOf(v.UnixTimestampMillis)
	elseif kind == "BrickColor" then
		return bytesOf(v.Number)
	elseif kind == "table" and getmetatable(v) == nil then
		local parts = {}
		for key, x in v do
			table.insert(parts, bytesOf(key) .. "=" .. bytesOf(x))
		end
		table.sort(parts)
		return table.concat(parts, ";")
	end
	return if kind == "Instance" then v.Name else tostring(kind == "boolean" and v)
end

-- The check rejects roughly half the inputs so even a one-bit difference
-- can change the verdict.
local function odd(v): boolean
	local text = bytesOf(v)
	local sum = #text
	for i = 1, #text do
		sum = (sum * 31 + string.byte(text, i)) % 65521
	end
	return sum % 2 == 1
end

local KINDS = {
	F16 = t.F16,
	F24 = t.F24,
	F32 = t.F32,
	F64 = t.F64,
	RawF32 = t.Raw.F32,
	RawF64 = t.Raw.F64,
	U8 = t.U8,
	I32 = t.I32,
	VarInt = t.VarInt,
	Int = t.Int(-5, 300),
	Angle = t.Angle,
	Float = t.Float(-3, 0.1),
	Step = t.Float(0, 10, 0.3),
	ClampHalf = t.Clamp(t.F16),
	ClampFloat = t.Clamp(t.Float(-1, 1)),
	ClampStep = t.Clamp(t.Float(0, 1, 0.1)),
	Vector3 = t.Vector3(),
	Vector3Half = t.Vector3(t.F16),
	Vector3Angle = t.Vector3(t.Angle),
	Vector3Step = t.Vector3(t.Float(-10, 10, 0.1)),
	Vector2 = t.Vector2(),
	Vector2Step = t.Vector2(t.Float(-1, 1, 0.01)),
	CFrame = t.CFrame(),
	CFrameExact = t.CFrame({ Rotation = "Exact" }),
	CFrameQuat = t.CFrame({ Rotation = "Quat", Bits = 12, Position = t.F16 }),
	Color3 = t.Color3,
	Color3Hdr = t.Color3Hdr,
	UDim = t.UDim,
	UDim2 = t.UDim2,
	NumberRange = t.NumberRange,
	NumberSequence = t.NumberSequence(8),
	ColorSequence = t.ColorSequence(8),
	DateTime = t.DateTime,
	BrickColor = t.BrickColor,
	String = t.String(20),
	Buffer = t.Buffer(20),
	Enum = t.Enum("a", "b", "c", "d"),
	Unknown = t.Unknown(2000),
	Optional = t.Optional(t.F32),
	Either = t.Either(t.F32, t.String(8)),
	Result = t.Result(t.F16, t.U8),
	Variant = t.Variant({ a = t.F32, b = t.Vector2(), c = t.None }),
	Struct = t.Struct({ a = t.F32, b = t.Optional(t.F16), at = t.Vector3(), on = t.Bool }),
	List = t.Array(t.Float(0, 1), 9),
	Rows = t.Array(t.Struct({ a = t.F32, b = t.Bool }), 6),
	Map = t.Map(t.U8, t.F32, 6),
	Set = t.Set(t.F32, 6),
	Place = t.Struct({ part = Part, n = t.F32, more = t.Array(Part, 3) }),
}
-- The game's custom codec passes the result of Read to Validate.
local function own(id: string, size: number, write, read, validate)
	return t.Custom({ Id = id, MinSize = 1, MaxSize = size, Write = write, Read = read, Validate = validate })
end
local function writeSingle(b, o, v)
	buffer.writef32(b, o, v)
	return 4
end
local function readSingle(b, o)
	return buffer.readf32(b, o), 4
end

local NAMES = {}
local up, down = {}, {}
for name, schema in KINDS do
	table.insert(NAMES, name)
	local rule = t.Refine(schema, odd, "an odd value")
	up[name] = Net.ToServer(rule, { RateLimit = FAST, AllowUnknown = name == "Unknown" or nil })
	down[name] = Net.ToClient(rule)
end
table.sort(NAMES)
up.F32 = Net.ToServer(own("HonestRefineOdd", 4, writeSingle, readSingle, odd), { AllowCustom = true, RateLimit = FAST })
local Up, Down = Net.Define("HonestRefineUp", up), Net.Define("HonestRefineDown", down)

local LIMITS = { EventsPerSecond = 5000, EventsBurst = 5000 }

-- Fire one random value of each kind per round. Count successful sends
-- and deliveries separately.
local function play(sim, seed: number, rounds: number, fire: (name: string, v: any) -> (), on: (string, () -> ()) -> ())
	local rng, ctx = Rng.New(seed), Values.World(sim.Players)
	ctx.ServerTime = Harness.Server(sim).Clock.ServerTime()
	local sent, heard = {}, {}
	for _, name in NAMES do
		sent[name], heard[name] = 0, 0
		on(name, function()
			heard[name] += 1
		end)
	end
	for _ = 1, rounds do
		for _, name in NAMES do
			if pcall(fire, name, Values.Value(KINDS[name], rng, ctx)) then
				sent[name] += 1
			end
		end
		Harness.Frames(sim, 1)
	end
	Harness.Frames(sim, 30)
	return sent, heard
end

describe("a t.Refine over every kind of value", function()
	it("whatever a client's own copy accepts, the server does", function()
		local sim = track.Loopback(Up, { Mode = "Integrity", Seed = 5, Config = { Server = { Limits = LIMITS } } })
		local alice = sim.Players[1]
		Harness.Join(sim, alice)
		local me = sim.As(alice)
		local sent, heard = play(sim, 71, 120, function(name, v)
			me[name].Fire(v)
		end, function(name, call)
			sim.Server[name].On(call)
		end)
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
		expect(heard).toEqual(sent)
		-- Every kind needs enough successful sends for the comparison to matter.
		for _, name in NAMES do
			expect({ name, sent[name] > 15 }).toEqual({ name, true })
		end
	end)

	it("and whatever the server's accepts, a client does", function()
		local sim = track.Loopback(Down, { Mode = "Off", Seed = 6 })
		local alice = sim.Players[1]
		Harness.Join(sim, alice)
		local sent, heard = play(sim, 72, 120, function(name, v)
			sim.Server[name].Fire(alice, v)
		end, function(name, call)
			sim.As(alice)[name].On(call)
		end)
		expect(heard).toEqual(sent)
	end)
end)

local function close(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end
local function contains(text: string, part: string): boolean
	return string.find(text, part, 1, true) ~= nil
end

local Purse = {}
Purse.__index = Purse
function Purse.Fits(self): boolean
	return self.Coins <= 100
end

local arena = Instance.new("Folder")
arena.Name = "HonestRefine"
arena.Parent = game:GetService("Workspace")

local soft = { Fresh = true }
local reads = 0
local function counted(id: string)
	return own(id, 4, writeSingle, function(b, o)
		reads += 1
		return readSingle(b, o)
	end)
end
local Rules = Net.Define("HonestRefineRules", {
	Tenth = Net.ToServer(t.Refine(t.F32, function(v)
		return v <= 0.1
	end, "at most a tenth")),
	Twice = Net.ToServer(t.Refine(
		t.Refine(t.F32, function(v)
			return v > 0
		end),
		function(v)
			return v <= 0.1
		end,
		"at most a tenth"
	)),
	Asked = Net.ToServer(counted("HonestRefineAsked"), { AllowCustom = true }),
	Told = Net.ToClient(counted("HonestRefineTold")),
	Split = Net.ToServer(t.Refine(t.Struct({ a = t.F32, b = t.F32, sum = t.F32 }), function(v)
		return v.a + v.b == v.sum
	end, "a and b to add up to sum")),
	Buy = Net.ToServer(t.Refine(t.Struct({ Coins = t.U16 }), function(v)
		return v:Fits()
	end)),
	Count = Net.ToServer(t.Refine(t.Struct({ a = t.U8, b = t.Optional(t.U8) }), function(v)
		local n = 0
		for _ in v do
			n += 1
		end
		return n == 2
	end, "both fields")),
	Recent = Net.ToServer(t.Refine(t.Timestamp, function()
		return soft.Fresh
	end, "a stamp the game likes")),
	Cents = Net.ToServer(t.Refine(
		t.Wrap(t.U16, function(v)
			return v.Cents
		end, function(v)
			return { Cents = v // 2 }
		end),
		function(v)
			return v.Cents % 2 == 0
		end,
		"an even sum"
	)),
	Seen = Net.ToServer(t.Refine(t.Struct({ part = Part }), function(v)
		return v.part.Transparency < 1
	end, "a part one can see")),
	Text = Net.ToClient(t.Refine(t.F32, function(v)
		return v <= 0.1
	end, "at most a tenth")),
	Level = Net.Value(
		t.Struct({ share = t.Refine(t.F32, function(v)
			return v <= 0.1
		end, "at most a tenth"), n = t.U8 }),
		{ Delta = true, Default = { share = 0, n = 0 } }
	),
	Mark = Net.ToServer(t.U8),
	Share = Net.ToServer(
		own("HonestRefineShare", 4, writeSingle, readSingle, function(v)
			return v <= 0.1
		end),
		{ AllowCustom = true }
	),
	Rest = Net.ToServer(
		own("HonestRefineRest", 8, function(b, o, v)
			buffer.writestring(b, o, v)
			return #v
		end, function(b, o, available)
			return buffer.readstring(b, o, available), available
		end),
		{ AllowCustom = true }
	),
})

local function start()
	local sim = track.Loopback(Rules, { Mode = "Integrity", Seed = 3 })
	local alice = sim.Players[1]
	Harness.Join(sim, alice)
	return sim, alice, sim.As(alice)
end

describe("a value that arrives as another than the one sent", function()
	it("is refused at the client that sends it, with both", function()
		local sim, alice, me = start()
		local function why(name, v): string
			local ok, err = pcall(me[name].Fire, v)
			return if ok then "sent" else err
		end
		local prefix = "Signet: HonestRefineRules."
		expect(why("Tenth", 0.1)).toBe(
			prefix
				.. "Tenth.Fire: the encode raised: expected at most a tenth, got 0.1, which arrives as 0.10000000149012"
		)
		expect(why("Split", { a = 0.1, b = 0.2, sum = 0.1 + 0.2 })).toBe(
			prefix
				.. "Split.Fire: the encode raised: expected a and b to add up to sum, got a table with 3 entries, which "
				.. "arrives rounded, and without a metatable or other keys"
		)
		expect(contains(why("Twice", 0.1), "expected at most a tenth, got 0.1, which arrives as 0.10000000149012")).toBe(
			true
		)
		expect(contains(why("Buy", setmetatable({ Coins = 5 }, Purse)), "without a metatable")).toBe(true)
		expect(contains(why("Count", { a = 1, c = 2 }), "arrives as a table with 1 entry")).toBe(true)
		expect({ why("Tenth", 0.09), why("Split", { a = 0.25, b = 0.5, sum = 0.75 }), why("Count", { a = 1, b = 2 }) }).toEqual({
			"sent",
			"sent",
			"sent",
		})
		Harness.Frames(sim, 10)
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
	end)

	it("a table of any kind arrives without its class", function()
		local Class = {
			__index = {
				Fits = function()
					return true
				end,
			},
		}
		for name, case in
			{
				Array = { t.Array(t.U8, 4), { 1, 2 } },
				Map = { t.Map(t.U8, t.U8, 4), { [3] = 1 } },
				Set = { t.Set(t.U8, 4), { [3] = true } },
				Struct = { t.Struct({ a = t.U8 }), { a = 1 } },
				Rows = { t.Array({ a = t.U8 }, 4), { { a = 1 } } },
				Variant = { t.Variant({ a = t.U8 }), { Type = "a", Value = 1 } },
				Unknown = { t.Unknown(100), { a = 1 } },
			}
		do
			local schema: any = t.Refine(case[1], function(v)
				return getmetatable(v) == nil or v:Fits()
			end)
			local strict: any = t.Refine(case[1], function(v)
				return v:Fits()
			end)
			expect({ name, (pcall(Net.Encode, schema, case[2])) }).toEqual({ name, true })
			local ok, err = pcall(Net.Encode, strict, setmetatable(case[2] :: any, Class))
			expect({ name, ok, err }).toEqual({ name, false, err })
		end
	end)

	it("of two Instances in one frame, each rule sees its own", function()
		local sim, alice, me = start()
		local shown, hidden = Instance.new("Part"), Instance.new("Part")
		shown.Parent, hidden.Parent, hidden.Transparency = arena, arena, 1
		me.Seen.Fire({ part = shown })
		expect((pcall(me.Seen.Fire, { part = hidden }))).toBe(false)
		me.Seen.Fire({ part = shown })
		Harness.Frames(sim, 10)
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
	end)

	it("is refused at a server that sends it, in a delta value and by Net.Encode", function()
		local sim, alice, me = start()
		for _, send in
			{
				function()
					sim.Server.Text.Fire(alice, 0.1)
				end,
				function()
					sim.Server.Level.Set({ share = 0.1, n = 1 })
				end,
				function()
					Net.Encode(
						t.Refine(t.F32, function(v)
							return v <= 0.1
						end),
						0.1
					)
				end,
			}
		do
			local ok, err = pcall(send)
			expect({ ok, contains(err, "which arrives as 0.10000000149012") }).toEqual({ false, true })
		end
		sim.Server.Level.Set({ share = 0.09, n = 2 })
		Harness.Frames(sim, 10)
		local level = me.Level.Get()
		expect({ close(level.share, buffer.readf32(buffer.fromstring(string.pack("<f", 0.09)), 0)), level.n }).toEqual({
			true,
			2,
		})
	end)
end)

describe("a t.Custom on a client's sends", function()
	it("refuses a value whose bytes the server's Read or Validate would not take", function()
		local sim, alice, me = start()
		for name, case in
			{
				Share = { 0.1, "Validate refuses the value that Read returns for it", 0.05 },
				Rest = { "abc", "Read took 8 bytes where Write wrote 3", "abcdefgh" },
			}
		do
			local ok, err = pcall(me[name].Fire, case[1])
			local text =
				`Signet: HonestRefineRules.{name}.Fire: the encode raised: t.Custom("HonestRefine{name}"): {case[2]}`
			expect({ ok, err }).toEqual({ false, text })
			local got = nil
			sim.Server[name].On(function(_, v)
				got = v
			end)
			me[name].Fire(case[3])
			Harness.Frames(sim, 10)
			expect(if name == "Share" then math.abs(got - 0.05) < 1e-8 else got == case[3]).toBe(true)
		end
		expect(Harness.PlayerState(sim, alice).Strikes).toEqual({})
	end)

	it("a server's sends run Read at the client alone", function()
		local sim, alice, me = start()
		local counts = {}
		local function count(fire, ...)
			reads = 0
			fire(...)
			table.insert(counts, reads)
			Harness.Frames(sim, 10)
			table.insert(counts, reads)
		end
		count(me.Asked.Fire, 1)
		count(sim.Server.Told.Fire, alice, 1)
		expect(counts).toEqual({ 1, 2, 0, 1 })
	end)
end)

describe("a value its sender cannot foresee", function()
	it("is a failed Guard where the server's check refuses it, with a line and no more", function()
		local part = Instance.new("Part")
		part.Parent = arena
		for _, case in
			{
				{
					"Recent",
					function(sim)
						return Harness.Server(sim).Clock.ServerTime()
					end,
					function()
						soft.Fresh = false
					end,
					"a stamp the game likes",
				},
				{
					"Cents",
					function()
						return { Cents = 6 }
					end,
					function() end,
					"an even sum",
				},
				{
					"Seen",
					function()
						return { part = part }
					end,
					function()
						part.Transparency = 1
					end,
					"a part one can see",
				},
			}
		do
			local sim, alice, me = start()
			local logs = Harness.Logs()
			local got = {}
			for _, name in { case[1], "Mark" } do
				sim.Server[name].On(function()
					table.insert(got, name)
				end)
			end
			me[case[1]].Fire(case[2](sim))
			me.Mark.Fire(1)
			case[3]()
			Harness.Frames(sim, 10)
			logs.Stop()
			soft.Fresh = true
			local reports = sim.Violations(alice)
			expect({ got, #reports, reports[1].Kind, reports[1].Severity }).toEqual({ { "Mark" }, 1, "Guard", "Info" })
			expect(sim.ServerNet.Server.Score(alice)).toBe(0)
			local lines = logs.Find("LISTENER_ERROR")
			local text =
				`{case[1]} from Player1 (1) was dropped: its t.Refine refused the value that arrived: expected {case[4]}. The sender`
			expect({ #lines, contains(lines[1].Message, text) }).toEqual({ 1, true })
			track.Cleanup()
		end
	end)
end)
