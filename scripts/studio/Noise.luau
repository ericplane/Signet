--!nonstrict
-- The engine compresses buffers, so only random bytes keep their size on the way.
return function(size: number): buffer
	local b = buffer.create(size)
	for i = 0, size - 1 do
		buffer.writeu8(b, i, math.random(0, 255))
	end
	return b
end
