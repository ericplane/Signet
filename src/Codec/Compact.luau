--!native
--!optimize 2
--!strict
-- With Compact enabled, t.String uses six bits per symbol for strings of at
-- least four bytes drawn from its 64-symbol alphabet. Other strings stay raw.
-- Net.Encode stores these bytes, so keep the alphabet order and prefixes fixed.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Ops)
local Reader = require(script.Parent.Reader)
local Utf8 = require(script.Parent.Utf8)
local Writer = require(script.Parent.Writer)

local Status = Const.Status
local FAIL, TRUNC = Status.EncodeFail, Status.Truncated
local CHARGE_STRING = Ops.ChargeString
local grow, utf8Buffer = Writer.Grow, Utf8.Buffer

local readu8, writeu8 = buffer.readu8, buffer.writeu8
local readu16, writeu16 = buffer.readu16, buffer.writeu16
local byte, writeu32 = string.byte, buffer.writeu32

local SYMBOL = buffer.fromstring("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _")
local OTHER = 255 -- greater than the sum of any four valid codes
local CODE = buffer.create(256)
buffer.fill(CODE, 0, OTHER)
for i = 0, 63 do
	writeu8(CODE, readu8(SYMBOL, i), i)
end

local Compact = {}

-- Four symbols fill three bytes. The next write overwrites the fourth, zero byte. A
-- byte outside the alphabet returns nil.
local function pack(b: buffer, to: number, v: string, n: number): number?
	local last = n - n % 4
	for i = 1, last, 4 do
		local c1, c2, c3, c4 = byte(v, i, i + 3)
		local w, x, y, z = readu8(CODE, c1), readu8(CODE, c2), readu8(CODE, c3), readu8(CODE, c4)
		if w + x + y + z >= OTHER then
			return nil
		end
		writeu32(b, to, w + 64 * x + 4096 * y + 262144 * z)
		to += 3
	end
	-- The last one to three symbols take as many bytes as there are symbols.
	local bits = 0
	for i = n, last + 1, -1 do
		local x = readu8(CODE, (byte(v, i)))
		if x == OTHER then
			return nil
		end
		bits = 64 * bits + x
	end
	for _ = 1, n % 4 do
		writeu8(b, to, bits)
		bits //= 256
		to += 1
	end
	return to
end

function Compact.Write(p: any, s: Shapes.Stream, b: buffer, c: number, v: any): (buffer, number, number?)
	if type(v) ~= "string" then
		return b, c, FAIL
	end
	local n = #v
	if n > p.MaxLength or n < p.MinLength then
		return b, c, FAIL
	end
	local at = c + (if n < 128 then 1 else 2)
	if at + n > s.Cap then
		b = grow(s, at + n, c, b)
	end
	local stop = if n >= 4 then pack(b, at, v, n) else nil
	local packed = stop ~= nil
	if stop == nil then
		stop = at + n
		buffer.writestring(b, at, v)
		if p.Policy and not utf8Buffer(b, at, n, p.AllowControl, p.NoRichText) then
			return b, c, FAIL
		end
	end
	-- Below 128 bytes, the prefix is n for raw text and 128 + n for packed text.
	-- Longer strings use 128 or 129 respectively, then n - 128.
	if n < 128 then
		writeu8(b, c, if packed then 128 + n else n)
	else
		writeu16(b, c, (if packed then 129 else 128) + 256 * (n - 128))
	end
	s.Heap += CHARGE_STRING + n
	return b, stop :: number, nil
end

local function packable(b: buffer, c: number, n: number): boolean
	for i = c, c + n - 1 do
		if readu8(CODE, readu8(b, i)) == OTHER then
			return false
		end
	end
	return n > 3
end

local plain = buffer.create(256)

local function unpack(b: buffer, c: number, n: number): string
	local last = n - n % 4
	for i = 0, last - 4, 4 do
		local bits = readu16(b, c) + 65536 * readu8(b, c + 2)
		local w, x = readu8(SYMBOL, bits % 64), readu8(SYMBOL, bits // 64 % 64)
		local y, z = readu8(SYMBOL, bits // 4096 % 64), readu8(SYMBOL, bits // 262144)
		writeu32(plain, i, w + 256 * x + 65536 * y + 16777216 * z)
		c += 3
	end
	local bits = 0
	for i = n - last - 1, 0, -1 do
		bits = 256 * bits + readu8(b, c + i)
	end
	for i = last, n - 1 do
		writeu8(plain, i, readu8(SYMBOL, bits % 64))
		bits //= 64
	end
	return buffer.readstring(plain, 0, n)
end

function Compact.Read(p: any, r: Shapes.Reader, c: number): (number, number, string?)
	local b, limit = r.Buf, r.Limit
	if c >= limit then
		return TRUNC, c, nil
	end
	local head = readu8(b, c)
	c += 1
	local n, packed = head, false
	if head > 131 then
		n, packed = head - 128, true
	elseif head > 129 then
		return Status.Malformed, c, nil
	elseif head > 127 then
		if c >= limit then
			return TRUNC, c, nil
		end
		n, packed = 128 + readu8(b, c), head == 129
		c += 1
	end
	if n > p.MaxLength then
		return Status.CountOverMax, c, nil
	end
	local stop = c + (if packed then (6 * n + 7) // 8 else n)
	if stop > limit then
		return TRUNC, c, nil
	end
	if n < p.MinLength then
		Reader.Note(r, Status.Range, p)
		return 0, stop, nil
	end
	local bad: number? = nil
	if packed then
		if n % 4 > 0 and readu8(b, stop - 1) >= 4 ^ (4 - n % 4) then
			bad = Status.Padding
		end
	elseif packable(b, c, n) then
		bad = Status.Padding
	elseif p.Policy and not utf8Buffer(b, c, n, p.AllowControl, p.NoRichText) then
		bad = Status.String
	end
	if bad then
		Reader.Note(r, bad, p)
		return 0, stop, nil
	end
	if r.Skip then
		return 0, stop, nil
	end
	r.HeapUsed += CHARGE_STRING + n
	return 0, stop, if packed then unpack(b, c, n) else buffer.readstring(b, c, n)
end

return table.freeze(Compact)
