--!optimize 2
--!strict
-- Repeated bytes compress better together under the engine's zstd. A RUN stores
-- equal-sized bodies in byte planes, with byte j of body i at j * count + i.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)

local readu8 = buffer.readu8
local writeu8 = buffer.writeu8
local writeu32 = buffer.writeu32

local STATUS = Const.Status
local PLANES_RUN, PLANES_MIN = Const.Wire.PlanesRun, Const.Wire.PlanesMin

local Planes = {}

-- Neither direction yields or calls out, so both can share a scratch copy.
local scratch = buffer.create(0)

local function copied(b: buffer, at: number, len: number): buffer
	if buffer.len(scratch) < len then
		scratch = buffer.create(math.max(len, 1024))
	end
	buffer.copy(scratch, 0, b, at, len)
	return scratch
end

--- Write one plane at a time, combining a byte from each of four bodies into a word.
@native
function Planes.Split(b: buffer, at: number, count: number, size: number): ()
	local src = copied(b, at, count * size)
	local two, three = 2 * size, 3 * size
	for j = 0, size - 1 do
		local c = j
		for i = at, at + count - 4, 4 do
			local low, high =
				readu8(src, c) + readu8(src, c + size) * 256, readu8(src, c + two) + readu8(src, c + three) * 256
			writeu32(b, i, low + high * 65536)
			c += 4 * size
		end
		at += count
		for i = at - count % 4, at - 1 do
			writeu8(b, i, readu8(src, c))
			c += size
		end
	end
end

--- Read four planes at once to restore one word of each body.
@native
function Planes.Join(b: buffer, at: number, count: number, size: number): ()
	local src = copied(b, at, count * size)
	local two, three = 2 * count, 3 * count
	local c = 0
	for j = at, at + size - 4, 4 do
		for i = j, j + (count - 1) * size, size do
			local low, high =
				readu8(src, c) + readu8(src, c + count) * 256, readu8(src, c + two) + readu8(src, c + three) * 256
			writeu32(b, i, low + high * 65536)
			c += 1
		end
		c += three
	end
	for j = at + size - size % 4, at + size - 1 do
		for i = j, j + (count - 1) * size, size do
			writeu8(b, i, readu8(src, c))
			c += 1
		end
	end
end

--- Restores RUN bodies in place to BATCH order and returns the status and count. Only
--- fixed-size reliable events without references qualify. Calls and Unordered events
--- carry extra data beside the payload.
function Planes.Restore(
	record: Shapes.MemberRecord,
	direction: Shapes.Direction,
	b: buffer,
	at: number,
	stop: number
): (number, number)
	local codec: Shapes.CompiledCodec? = (record.Payload :: any)[direction]
	local size = if codec ~= nil then codec.Size.Fixed else nil
	if size == nil or record.Kind == "Value" or record.Options.Delivery ~= "Reliable" then
		return STATUS.Malformed, 0
	end
	local count = (stop - at) / size
	if count < 2 or count % 1 ~= 0 then
		return STATUS.Truncated, 0
	elseif count >= PLANES_RUN and size > 1 and stop - at >= PLANES_MIN then
		Planes.Join(b, at, count, size)
	end
	return STATUS.Ok, count
end

--- Takes back what Restore did to a RUN of this size.
function Planes.Undo(size: number, b: buffer, at: number, stop: number): ()
	local count = (stop - at) // size
	if count >= PLANES_RUN and size > 1 and stop - at >= PLANES_MIN then
		Planes.Split(b, at, count, size)
	end
end

return table.freeze(Planes)
