--!strict
-- The benchmark runner uses this small workload for its smoke check.
local EncodingService = game:GetService("EncodingService")

local function setup(_require: any, _mode: string)
	local payload = buffer.create(1024)
	for i = 0, 1023 do
		buffer.writeu8(payload, i, (i * 7) % 13)
	end
	return { Payload = payload, Out = buffer.create(1024) }
end

return {
	Name = "Host smoke",
	Setup = setup,
	Cases = {
		{
			Name = "buffer u32 write+read (64 B)",
			Iterations = 20000,
			Run = function(state: any, n: number)
				local out = state.Out
				local acc = 0
				for i = 1, n do
					for offset = 0, 60, 4 do
						buffer.writeu32(out, offset, i + offset)
						acc += buffer.readu32(out, offset)
					end
				end
				state.Sink = acc
			end,
		},
		{
			Name = "zstd compress 1 KB (level 1)",
			Iterations = 200,
			Run = function(state: any, n: number)
				for _ = 1, n do
					EncodingService:CompressBuffer(state.Payload, Enum.CompressionAlgorithm.Zstd, 1)
				end
			end,
		},
	},
}
