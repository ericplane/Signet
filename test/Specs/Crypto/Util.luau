--!strict
-- Crypto specs share these byte generators, buffer copies and hex conversions.
local Util = {}

function Util.FromHex(h: string): buffer
	local b = buffer.create(#h // 2)
	for i = 0, #h // 2 - 1 do
		buffer.writeu8(b, i, tonumber(string.sub(h, 2 * i + 1, 2 * i + 2), 16) :: number)
	end
	return b
end

function Util.Hex(b: buffer, off: number?, n: number?): string
	local from = off or 0
	local count = n or (buffer.len(b) - from)
	local t = table.create(count)
	for i = 0, count - 1 do
		t[i + 1] = string.format("%02x", buffer.readu8(b, from + i))
	end
	return table.concat(t)
end

function Util.HexWords(...: number): string
	local out = {}
	for _, w in { ... } do
		for k = 0, 3 do
			table.insert(out, string.format("%02x", bit32.extract(w, k * 8, 8)))
		end
	end
	return table.concat(out)
end

--- A seeded linear congruential generator produces repeatable bytes
--- for reproducing failures.
function Util.Bytes(n: number, seed: number): buffer
	local b = buffer.create(n)
	local s = seed % 2147483647
	if s <= 0 then
		s += 2147483646
	end
	for i = 0, n - 1 do
		s = (s * 48271) % 2147483647
		buffer.writeu8(b, i, s % 256)
	end
	return b
end

function Util.Copy(b: buffer): buffer
	local c = buffer.create(buffer.len(b))
	buffer.copy(c, 0, b, 0, buffer.len(b))
	return c
end

function Util.Equal(a: buffer, b: buffer): boolean
	return buffer.len(a) == buffer.len(b) and buffer.tostring(a) == buffer.tostring(b)
end

return Util
