--!strict
-- The codec picks its vector implementation when it loads. Install these buffer
-- operations first.
local readf32, writef32 = buffer.readf32, buffer.writef32
local SUBNORMAL = 1.1754943508222875e-38 -- the smallest normal f32
local F32_MAX = 3.4028234663852886e38

export type Calls = { Write: number, Read: number }

return function(fault: string?): (any, Calls)
	local calls: Calls = { Write = 0, Read = 0 }
	local lib = table.clone(buffer) :: any
	if fault == "absent" then
		lib.writevectorf32x3 = nil
		lib.readvectorf32x3 = nil
		return lib, calls
	end
	function lib.writevectorf32x3(b: buffer, offset: number, value: vector)
		calls.Write += 1
		local size = if fault == "wide" then 16 else 12
		if type(value) ~= "vector" then
			error("invalid argument #3 to 'writevectorf32x3' (vector expected)", 2)
		elseif offset < 0 or offset + size > buffer.len(b) then
			error("buffer access out of bounds", 2)
		elseif fault == "throw" then
			error("writevectorf32x3 stand-in fault", 2)
		end
		local v: any = value
		local x, y, z = v.X, v.Y, v.Z
		if fault == "order" then
			x, y = y, x
		elseif fault == "zero" then
			x, y, z = x + 0, y + 0, z + 0
		elseif fault == "limits" then
			x = if math.abs(x) == F32_MAX then x * 2 else x
			y = if math.abs(y) == F32_MAX then y * 2 else y
			z = if math.abs(z) == F32_MAX then z * 2 else z
		elseif fault == "wide" then
			buffer.writeu32(b, offset + 12, 0)
		end
		writef32(b, offset, x)
		writef32(b, offset + 4, y)
		writef32(b, offset + 8, z)
	end
	function lib.readvectorf32x3(b: buffer, offset: number): vector
		calls.Read += 1
		local x, y, z = readf32(b, offset), readf32(b, offset + 4), readf32(b, offset + 8)
		if fault == "flush" then
			x = if math.abs(x) < SUBNORMAL then 0 else x
			y = if math.abs(y) < SUBNORMAL then 0 else y
			z = if math.abs(z) < SUBNORMAL then 0 else z
		elseif fault == "limits" then
			x = if math.abs(x) == F32_MAX then x * 2 else x
			y = if math.abs(y) == F32_MAX then y * 2 else y
			z = if math.abs(z) == F32_MAX then z * 2 else z
		elseif fault == "table" then
			return { X = x, Y = y, Z = z } :: any
		end
		return vector.create(x, y, z)
	end
	return lib, calls
end
