--!native
--!optimize 2
--!strict
-- The UTF-8 validator also enforces the text policy for client sends.

local Utf8 = {}

local readu8 = buffer.readu8
local readu32 = buffer.readu32
local band, bnot, bxor = bit32.band, bit32.bnot, bit32.bxor

--- Reject overlong forms, surrogates and code points above U+10FFFF. Unless
--- allowControl is set, also reject C0 except tab and newline, DEL, C1 (U+0080 to
--- U+009F) and explicit bidi formatting (U+202A to U+202E and U+2066 to U+2069). With
--- noRichText, reject the less-than sign too.
function Utf8.Buffer(b: buffer, offset: number, length: number, allowControl: boolean?, noRichText: boolean?): boolean
	local i, stop = offset, offset + length
	-- Check printable ASCII four bytes at a time. Other bytes and policy exceptions use
	-- the scalar validator.
	while i + 4 <= stop do
		local word = readu32(b, i)
		if band(word, 0x80808080) ~= 0 then
			break
		end
		-- A byte below 32 underflows on subtraction. DEL sets its high bit on addition.
		-- Printable ASCII cannot carry or borrow across bytes in either operation.
		if not allowControl and band(bit32.bor(word - 0x20202020, word + 0x01010101), 0x80808080) ~= 0 then
			break
		end
		if noRichText then
			local tag = bxor(word, 0x3C3C3C3C)
			if band(tag - 0x01010101, bnot(tag), 0x80808080) ~= 0 then
				break
			end
		end
		i += 4
	end
	while i < stop do
		local x = readu8(b, i)
		if x < 0x80 then
			if x < 0x20 then
				if not allowControl and x ~= 9 and x ~= 10 then
					return false
				end
			elseif x == 0x7F then
				if not allowControl then
					return false
				end
			elseif x == 0x3C and noRichText then
				return false
			end
			i += 1
		elseif x < 0xC2 then
			return false -- stray continuation byte or overlong 2-byte form
		elseif x < 0xE0 then
			if i + 1 >= stop then
				return false
			end
			local y = readu8(b, i + 1)
			if y < 0x80 or y > 0xBF then
				return false
			end
			if x == 0xC2 and y < 0xA0 and not allowControl then
				return false -- C1 control
			end
			i += 2
		elseif x < 0xF0 then
			if i + 2 >= stop then
				return false
			end
			local y, z = readu8(b, i + 1), readu8(b, i + 2)
			if y < 0x80 or y > 0xBF or z < 0x80 or z > 0xBF then
				return false
			end
			if (x == 0xE0 and y < 0xA0) or (x == 0xED and y > 0x9F) then
				return false -- overlong, or a UTF-16 surrogate
			end
			if x == 0xE2 and not allowControl then
				if (y == 0x80 and z >= 0xAA and z <= 0xAE) or (y == 0x81 and z >= 0xA6 and z <= 0xA9) then
					return false -- explicit bidi formatting
				end
			end
			i += 3
		elseif x < 0xF5 then
			if i + 3 >= stop then
				return false
			end
			local y, z, w = readu8(b, i + 1), readu8(b, i + 2), readu8(b, i + 3)
			if y < 0x80 or y > 0xBF or z < 0x80 or z > 0xBF or w < 0x80 or w > 0xBF then
				return false
			end
			if (x == 0xF0 and y < 0x90) or (x == 0xF4 and y > 0x8F) then
				return false -- overlong, or above U+10FFFF
			end
			i += 4
		else
			return false
		end
	end
	return true
end

function Utf8.Policy(s: string, allowControl: boolean, noRichText: boolean): boolean
	local n = #s
	local b = buffer.create(n)
	buffer.writestring(b, 0, s, n)
	return Utf8.Buffer(b, 0, n, allowControl, noRichText)
end

return Utf8
