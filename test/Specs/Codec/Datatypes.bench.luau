--!strict
-- This benchmark measures generic reads and writes of Roblox datatypes.

local function setup(require: any, _mode: string): any
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Signet = ReplicatedStorage.Packages.Signet
	local T = require(Signet.Schema.T)
	local Node = require(Signet.Schema.Node)
	local Compile = require(Signet.Schema.Compile)
	local Writer = require(Signet.Codec.Writer)
	local Reader = require(Signet.Codec.Reader)
	local reader, out = Reader.New(), {}

	local function compile(schema: any): any
		return Compile.Payload(Node.Normalize(schema, "Bench.D"), { Direction = "S2C", Path = "Bench.D" } :: any)
	end
	-- A failed read would time the error path. Decode each value once with the same
	-- reader as the timed case.
	local function wireOf(codec: any, value: { [string]: any }): buffer
		local s = Writer.NewStream(1024)
		local b, size, st = codec.Encode(s, s.Buf, 0, value)
		assert(st == nil, "the bench value must encode")
		local wire = buffer.create(size)
		buffer.copy(wire, 0, b, 0, size)
		Reader.Reset(reader, wire, 0, size, out, 0, "S2C")
		local status, cursor = codec.Decode(reader, 0, out, 1)
		assert(status == 0 and cursor == size, "the bench wire must decode whole")
		for key in value do
			assert(typeof(out[1][key]) == typeof(value[key]), "the bench wire must decode every field")
		end
		return wire
	end

	-- The event carries one value of each fixed-size datatype.
	local datatypes = compile(T.Struct({
		color = T.Color3,
		frame = T.UDim2,
		range = T.NumberRange,
		brick = T.BrickColor,
		size = T.UDim,
	}))
	local datatypeValue = {
		color = Color3.fromRGB(200, 120, 40),
		frame = UDim2.new(0.5, -20, 1, 8),
		range = NumberRange.new(1, 4),
		brick = BrickColor.new(21),
		size = UDim.new(0.25, 6),
	}
	local sequences = compile(T.Struct({
		curve = T.NumberSequence(8),
		gradient = T.ColorSequence(8),
		at = T.DateTime,
		glow = T.Color3Hdr,
		ticket = T.Ticket("Bench"),
	}))
	-- Clear the ticket registration so other benchmarks sharing this scope can run
	-- without crypto.
	Node.TicketScopes.Bench = nil
	local sequenceValue = {
		curve = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.3, 1, 0.1),
			NumberSequenceKeypoint.new(0.7, 0.6),
			NumberSequenceKeypoint.new(1, 0),
		}),
		gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 200, 0)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 80, 0)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(60, 60, 60)),
		}),
		at = DateTime.fromUnixTimestampMillis(1798000000123),
		-- selene: allow(roblox_incorrect_color3_new_bounds)
		glow = Color3.new(2.5, 1.25, 0.4), -- HDR channels above 1
		ticket = "Tk3x9QpZ",
	}
	-- The same pose exercises Exact and the default Auto mode, which uses an aligned
	-- tag or a 48-bit quaternion.
	local frames = compile(T.Struct({
		exact = T.CFrame({ Rotation = "Exact" }),
		auto = T.CFrame(),
	}))
	local frameValue = {
		exact = CFrame.new(10, 4, -3) * CFrame.Angles(0.3, 1.1, -0.2),
		auto = CFrame.new(-250, 12.5, 77) * CFrame.Angles(0, 2.2, 0.1),
	}
	-- A quarter turn gives Auto an aligned rotation. The Quat case also
	-- quantises the position.
	local poses = compile(T.Struct({
		aligned = T.CFrame(),
		quat = T.CFrame({ Rotation = "Quat", Bits = 12, Position = T.F16 }),
	}))
	local poseValue = {
		aligned = CFrame.new(32, 0.5, -16, 0, 0, 1, 0, 1, 0, -1, 0, 0),
		quat = CFrame.new(12.5, 3.25, -40.75) * CFrame.Angles(0.4, -1.3, 0.25),
	}

	return {
		Stream = Writer.NewStream(1024),
		Reader = reader,
		ReaderModule = Reader,
		Out = out,
		Datatypes = datatypes,
		DatatypeValue = datatypeValue,
		DatatypeWire = wireOf(datatypes, datatypeValue),
		Sequences = sequences,
		SequenceValue = sequenceValue,
		SequenceWire = wireOf(sequences, sequenceValue),
		Frames = frames,
		FrameValue = frameValue,
		FrameWire = wireOf(frames, frameValue),
		Poses = poses,
		PoseValue = poseValue,
		PoseWire = wireOf(poses, poseValue),
	}
end

local function encodeCase(name: string, codecKey: string, valueKey: string): any
	return {
		Name = name,
		Iterations = 20000,
		Run = function(state: any, n: number)
			local s, codec, value = state.Stream, state[codecKey], state[valueKey]
			for _ = 1, n do
				s.Heap = 0
				codec.Encode(s, s.Buf, 0, value)
			end
		end,
	}
end

local function decodeCase(name: string, codecKey: string, wireKey: string): any
	return {
		Name = name,
		Iterations = 20000,
		Run = function(state: any, n: number)
			local r, codec, wire, out, ReaderModule =
				state.Reader, state[codecKey], state[wireKey], state.Out, state.ReaderModule
			local len = buffer.len(wire)
			for _ = 1, n do
				ReaderModule.Reset(r, wire, 0, len, out, 0, "S2C")
				codec.Decode(r, 0, out, 1)
			end
		end,
	}
end

return {
	Name = "Codec datatypes",
	Setup = setup,
	Cases = {
		encodeCase(
			"datatype struct encode (Color3, UDim2, NumberRange, BrickColor, UDim)",
			"Datatypes",
			"DatatypeValue"
		),
		decodeCase(
			"datatype struct decode (Color3, UDim2, NumberRange, BrickColor, UDim)",
			"Datatypes",
			"DatatypeWire"
		),
		encodeCase("CFrame struct encode (Exact + Auto)", "Frames", "FrameValue"),
		decodeCase("CFrame struct decode (Exact + Auto)", "Frames", "FrameWire"),
		encodeCase(
			"sequence struct encode (NumberSequence, ColorSequence, DateTime, Color3Hdr, Ticket)",
			"Sequences",
			"SequenceValue"
		),
		decodeCase(
			"sequence struct decode (NumberSequence, ColorSequence, DateTime, Color3Hdr, Ticket)",
			"Sequences",
			"SequenceWire"
		),
		encodeCase("CFrame struct encode (aligned Auto + Quat with an F16 position)", "Poses", "PoseValue"),
		decodeCase("CFrame struct decode (aligned Auto + Quat with an F16 position)", "Poses", "PoseWire"),
	},
}
