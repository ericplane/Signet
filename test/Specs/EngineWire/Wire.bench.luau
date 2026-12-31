--!nonstrict
-- Measure the cost of wire operations per record.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

return {
	Name = "EngineWire",
	Setup = function(require)
		local Signet = ReplicatedStorage.Packages.Signet
		local Ids = require(Signet.Wire.Ids)
		local Handshake = require(Signet.Wire.Handshake)
		local Frag = require(Signet.Wire.Frag)
		local Records = require(Signet.Wire.Records)
		local key = buffer.create(16)
		for i = 0, 15 do
			buffer.writeu8(key, i, i * 37 % 256)
		end
		local warm = Ids.New(key)
		for id = 1, 16383 do
			Ids.Encode(warm, id)
		end
		local pub = buffer.create(32)
		for i = 0, 31 do
			buffer.writeu8(pub, i, (i * 13 + 5) % 127)
		end
		local hostile = buffer.create(32)
		buffer.fill(hostile, 0, 0xFF)
		buffer.writeu8(hostile, 31, 0x7F)
		local big = buffer.create(65536)
		local function stream()
			return {
				Buf = buffer.create(256),
				Cap = 256,
				N = 0,
				Refs = {},
				RefN = 0,
				RefCommitted = 0,
				Count = 0,
				Ends = {},
				RefEnds = {},
				Prio = {},
				Born = {},
				Member = {},
				Head = 1,
				HeadOff = 0,
				HeadRef = 0,
				Gen = {},
				GenericLeft = 0,
				Heap = 0,
				Hwm = 0,
				HwmAt = 0,
			}
		end
		local record = stream()
		record.Buf = buffer.create(70)
		record.Cap = 70
		buffer.writeu8(record.Buf, 0, 0xAC)
		buffer.writeu8(record.Buf, 1, 0x02)
		record.N = 66
		record.Count = 1
		record.Ends[1] = 66
		record.RefEnds[1] = 0
		record.Prio[1] = 2
		record.Born[1] = 0
		return {
			Ids = Ids,
			Handshake = Handshake,
			Frag = Frag,
			Records = Records,
			Key = key,
			Warm = warm,
			Hello = Handshake.WriteHello(pub, buffer.create(8)),
			HostileHello = Handshake.WriteHello(hostile, buffer.create(8)),
			Big = big,
			Stream = stream,
			Record = record,
		}
	end,
	Cases = {
		{
			Name = "Ids.Encode memoised (per record)",
			Iterations = 200000,
			Run = function(state, iterations)
				local encode, t = state.Ids.Encode, state.Warm
				local acc = 0
				for i = 1, iterations do
					acc += encode(t, 128 + i % 1000)
				end
				return acc
			end,
		},
		{
			Name = "Ids.Decode memoised (per record)",
			Iterations = 200000,
			Run = function(state, iterations)
				local decode, t = state.Ids.Decode, state.Warm
				local acc = 0
				for i = 1, iterations do
					acc += decode(t, 128 + i % 1000)
				end
				return acc
			end,
		},
		{
			Name = "Ids first use: salt both pools (per id)",
			Iterations = 16383,
			Run = function(state, iterations)
				local t = state.Ids.New(state.Key)
				local encode = state.Ids.Encode
				for id = 1, iterations do
					encode(t, id)
				end
			end,
		},
		{
			Name = "Handshake.HelloShape, honest key",
			Iterations = 20000,
			Run = function(state, iterations)
				local accepts, hello = state.Handshake.HelloShape, state.Hello
				for _ = 1, iterations do
					accepts(hello)
				end
			end,
		},
		{
			Name = "Handshake.HelloShape, non-canonical key (worst-case scan)",
			Iterations = 20000,
			Run = function(state, iterations)
				local accepts, hello = state.Handshake.HelloShape, state.HostileHello
				for _ = 1, iterations do
					accepts(hello)
				end
			end,
		},
		{
			Name = "FRAG 64 KB: split into 16 KB frames + reassemble (per KB)",
			Iterations = 64,
			Run = function(state, iterations)
				local Frag = state.Frag
				for _ = 1, iterations // 64 do
					local src = state.Stream()
					src.Buf = state.Big
					src.Cap = 65536
					src.N = 65536
					src.Count = 1
					src.Ends[1] = 65536
					src.RefEnds[1] = 0
					src.Born[1] = 0
					local re = nil
					while src.HeadOff < 65536 do
						local dst = state.Stream()
						Frag.Split(dst, src, 1, 16378, false)
						local _, flags, total, off, len = Frag.ReadRecord(dst.Buf, 2, dst.N)
						if re == nil then
							re = Frag.New(total, "R", 0)
						end
						Frag.Feed(re, flags, total, dst.Buf, off, len, 0, 4194304)
					end
				end
			end,
		},
		{
			Name = "Records.BroadcastWrap, 64 B record",
			Iterations = 20000,
			Run = function(state, iterations)
				local wrap, src = state.Records.BroadcastWrap, state.Record
				local dst = state.Stream()
				for i = 1, iterations do
					if i % 200 == 0 then
						dst = state.Stream()
					end
					wrap(dst, src, 1, 300)
				end
			end,
		},
		-- Store the checksum in state.Sink so the benchmark runner cannot mistake it
		-- for an elapsed time.
		{
			Name = "Ids.Encode memoised (per record, wall clock)",
			Iterations = 200000,
			Run = function(state, iterations)
				local encode, t = state.Ids.Encode, state.Warm
				local acc = 0
				for i = 1, iterations do
					acc += encode(t, 128 + i % 1000)
				end
				state.Sink = acc
			end,
		},
		{
			Name = "Ids.Decode memoised (per record, wall clock)",
			Iterations = 200000,
			Run = function(state, iterations)
				local decode, t = state.Ids.Decode, state.Warm
				local acc = 0
				for i = 1, iterations do
					acc += decode(t, 128 + i % 1000)
				end
				state.Sink = acc
			end,
		},
	},
}
