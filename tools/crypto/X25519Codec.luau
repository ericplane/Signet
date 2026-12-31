--!strict
-- Checks the formatted module against the limb shifts, expected results and public
-- known-answer test supplied by gen_x25519.py.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Loader = require("./emu/Loader")

local V = serde.decode("json", fs.readFile(process.args[1]))
local source, count = string.gsub(
	V.source,
	"(\nlocal function encode%b().-\nend\n)",
	"%1local dec, enc, scratch = decode, encode, dig\n",
	1
)
assert(count == 1, "missing encode")
source, count = string.gsub(
	source,
	"\nreturn X25519\n$",
	[[
	assert(decode == dec and encode == enc and dig == scratch, "codec bindings changed")
	return { decode = dec, encode = enc, FieldKat = X25519.FieldKat }
]]
)
assert(count == 1, "missing module return")
local X = Loader.new(nil, {}, nil, { ["src/Security/X25519.luau"] = source })("src/Security/X25519")

local function bytes(hex: string): string
	return (string.gsub(hex, "..", function(h)
		return string.char(tonumber(h, 16) :: number)
	end))
end

local counts = { decode = 0, encode = 0, FieldKat = 0 }
local failures = {}
local function record(kind, index, ok)
	counts[kind] += 1
	if not ok and #failures < 8 then
		table.insert(failures, `{kind}[{index}]`)
	end
end

for index, case in V.decode do
	local limbs = table.create(12, -1)
	local ran = pcall(X.decode, limbs, buffer.fromstring(bytes(case.input)), case.off)
	local match = true
	for i = 1, 12 do
		match = match and limbs[i] == case.answer[i] * 2 ^ V.shift[i]
	end
	record("decode", index, ran and match == case.expect)
end
for index, case in V.encode do
	local limbs = table.create(12, 0)
	for i = 1, 12 do
		limbs[i] = case.input[i] * 2 ^ V.shift[i]
	end
	local sentinel = string.rep(string.char(165), 38)
	local out = buffer.fromstring(sentinel)
	local ran = pcall(X.encode, out, case.off, limbs)
	local result = buffer.tostring(out)
	local intact = result:sub(1, case.off) == sentinel:sub(1, case.off)
		and result:sub(case.off + 33) == sentinel:sub(case.off + 33)
	local match = result:sub(case.off + 1, case.off + 32) == bytes(case.answer)
	record("encode", index, ran and intact and match == case.expect)
end
for _, kind in { "Lazy", "Bor" } do
	local out = buffer.create(32)
	local ran = pcall(X.FieldKat, out, kind)
	record("FieldKat", kind, ran and buffer.tostring(out) == bytes(V.field))
end
if #failures > 0 then
	error("unexpected rows: " .. table.concat(failures, ", "))
end
print(`decode {counts.decode}, encode {counts.encode}, FieldKat {counts.FieldKat}`)
