--!native
--!optimize 2
--!strict
-- The native sweep evicts data and instructions between timed calls.
local Evict = {}

local buffers: { [number]: buffer } = {}
local salt = 0

function Evict.Sweep(bytes: number): ()
	local b = buffers[bytes]
	if b == nil then
		b = buffer.create(bytes)
		buffers[bytes] = b
	end
	salt = (salt + 1) % 251
	local s = salt
	for i = 0, bytes - 64, 64 do
		buffer.writeu8(b, i, buffer.readu8(b, i + 32) + s)
	end
end

return Evict
