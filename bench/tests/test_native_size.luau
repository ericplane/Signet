-- Checks generated benchmark modules against the per-module native code limit.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local STUDIO_CEILING = 1840 -- Studio's per-module ceiling in ruler units (engine 0.744)
local MAX_SHARE = 85
-- A calibration outside this range cannot measure the ceiling reliably.
local N0_RANGE = { 1700, 2000 }

local PAD = [[
@native function P.f%d(b: buffer, o: number, t: { [string]: number }, x: number): number
	local a = buffer.readu16(b, o) + x
	local c = bit32.band(a * 3 + %d, 0xFFFF)
	if c > 500 then
		buffer.writeu32(b, o + 4, c)
		t.count = (t.count or 0) + 1
	else
		t.miss = (t.miss or 0) + c %% 7
	end
	for i = 1, 4 do
		a = bit32.bxor(a, bit32.lrotate(c + i, 5))
	end
	local v = vector.create(x, a, c)
	return a + math.floor(x * 0.5) + vector.magnitude(v)
end
]]

local SPIN = [[
@native function P.Spin(n: number): number
	local a, b, c, d = 0x61707865, 0x3320646E, 0x79622D32, 0x6B206574
	for i = 1, n do
		a = bit32.bor(a + b, 0)
		d = bit32.lrotate(bit32.bxor(d, a), 16)
		c = bit32.bor(c + d + i, 0)
		b = bit32.lrotate(bit32.bxor(b, c), 12)
	end
	return bit32.bxor(a, b, c, d)
end
]]

local function block(n: number): string
	local parts = { "do\n@native local function __LadderPads()\nlocal P = {}\n" }
	for i = 1, n do
		table.insert(parts, string.format(PAD, i, 1000 + i))
	end
	table.insert(parts, SPIN)
	table.insert(parts, "\t_G.NATIVE_PAD_SPIN = P.Spin\nend\n__LadderPads()\nend\n")
	return table.concat(parts)
end

-- Insert padding after leading comments, directives and blank lines so directives stay
-- first.
local function variant(source: string, n: number): string
	local lines = string.split(source, "\n")
	local at = 1
	while at <= #lines do
		local s = string.gsub(lines[at], "^%s+", "")
		if s == "" or string.sub(s, 1, 2) == "--" then
			local eq = string.match(s, "^%-%-%[(=*)%[")
			if eq then
				local close = "]" .. eq .. "]"
				while at <= #lines and not string.find(lines[at], close, 1, true) do
					at += 1
				end
			end
			at += 1
		else
			break
		end
	end
	local head = table.concat(lines, "\n", 1, at - 1)
	local tail = table.concat(lines, "\n", at)
	return (if head ~= "" then head .. "\n" else "") .. block(n) .. tail
end

-- Check whether the padded module compiles natively.
local function native(source: string, n: number): boolean
	local bytecode = luau.compile(variant(source, n), { optimizationLevel = 2, debugLevel = 1 })
	-- selene: allow(global_usage) -- the pad block hands its spin function back through _G (ladder2 as calibrated)
	_G.NATIVE_PAD_SPIN = nil
	local chunk = luau.load(bytecode, { debugName = "variant", codegenEnabled = true })
	pcall(chunk)
	-- selene: allow(global_usage) -- the same hand-back
	local spin = _G.NATIVE_PAD_SPIN
	assert(spin ~= nil, "the pad block did not run")
	-- A native spin takes 35 us against at least 180 us interpreted. One fast spin
	-- proves native execution even if load slows the others.
	for _ = 1, 60 do
		local t0 = os.clock()
		spin(4000)
		if (os.clock() - t0) * 1e6 < 120 then
			return true
		end
	end
	return false
end

-- Find the largest pad count through hi that compiles natively. Return -1 if zero
-- fails.
local function search(source: string, hi: number): number
	if not native(source, 0) then
		return -1
	end
	if native(source, hi) then
		return hi
	end
	local lo = 0
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if native(source, mid) then
			lo = mid
		else
			hi = mid
		end
	end
	return lo
end

local args = {}
for index, arg in process.args do
	if not (index == 1 and arg == "--") then
		table.insert(args, arg)
	end
end
local options = {}
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	assert(key, `unknown argument {arg} (use --dir= --max= --jobs= --json=)`)
	options[key] = value
end

-- Each child prints one measurement as JSON.
if options.child then
	local out
	if options.child == "n0" then
		out = { n = search("return nil\n", 8000) }
	else
		out = { n = search(fs.readFile(options.child), tonumber(options.n0) :: number) }
	end
	print("RESULT " .. serde.encode("json", out))
	return
end

-- The parent lists modules, calibrates the ruler and collects measurements.
local dir = if options.dir and options.dir ~= "" then options.dir else "bench/generated"
local maxShare = tonumber(options.max) or MAX_SHARE
local jobs = math.max(1, tonumber(options.jobs) or 6)
local script = "bench/tests/test_native_size.luau"
local lune = "lune"
do
	local Tools = require("../../lune/lib/Tools")
	lune = Tools.Path("lune")
end
assert(fs.isFile(script), "run from the repository root")

local modules: { string } = {}
local function walk(path: string)
	local names = fs.readDir(path)
	table.sort(names)
	for _, name in names do
		local full = path .. "/" .. name
		if fs.isDir(full) then
			walk(full)
		elseif string.sub(name, -5) == ".luau" then
			table.insert(modules, full)
		end
	end
end
walk(dir)
assert(#modules > 0, `no .luau module under {dir}`)

local function child(arguments: { string }): (number?, string?)
	local argv = { "run", script, "--" }
	table.move(arguments, 1, #arguments, #argv + 1, argv)
	local ok, result = pcall(process.exec, lune, argv)
	if not ok then
		return nil, `could not start {lune}: {result}`
	end
	local line = string.match(result.stdout or "", "RESULT (%b{})")
	if not result.ok or not line then
		return nil, `child failed ({result.code}): {string.sub((result.stderr or "") .. (result.stdout or ""), 1, 300)}`
	end
	return serde.decode("json", line).n, nil
end

local t0 = os.clock()
local n0, calibrationError = child({ "--child=n0" })
assert(n0, `calibration failed: {calibrationError}`)
if n0 < N0_RANGE[1] or n0 > N0_RANGE[2] then
	print(
		`test_native_size: FAIL, an empty module holds {n0} pads, outside {N0_RANGE[1]}-{N0_RANGE[2]}: the ruler is not`
	)
	print("measuring (is native code generation available in this Lune?)")
	process.exit(1)
end

type Row = { Path: string, Bytes: number, Native: boolean, N: number?, Units: number?, Share: number?, Error: string? }
local rows: { Row } = {}
local queue = {}
for _, path in modules do
	local source = fs.readFile(path)
	local hasNative = string.find(source, "^%-%-!native") ~= nil
		or string.find(source, "\n%-%-!native") ~= nil
		or string.find(source, "@native", 1, true) ~= nil
	local row: Row = { Path = path, Bytes = #source, Native = hasNative }
	if hasNative then
		table.insert(queue, row)
	else
		row.Units, row.Share = 0, 0
	end
	table.insert(rows, row)
end

local running = 0
local nextIndex = 1
local function worker()
	while nextIndex <= #queue do
		local row = queue[nextIndex]
		nextIndex += 1
		local n, err = child({ "--child=" .. row.Path, "--n0=" .. n0 })
		if n == nil then
			row.Error = err
		else
			row.N = n
			if n >= 0 then
				row.Units = n0 - n
				row.Share = math.round((n0 - n) / STUDIO_CEILING * 1000) / 10
			end
		end
	end
	running -= 1
end
for _ = 1, math.min(jobs, #queue) do
	running += 1
	task.spawn(worker)
end
while running > 0 do
	task.wait(0.05)
end

table.sort(rows, function(a, b)
	local sa = if a.N == -1 or a.Error then math.huge else a.Share or 0
	local sb = if b.N == -1 or b.Error then math.huge else b.Share or 0
	if sa ~= sb then
		return sa > sb
	end
	return a.Path < b.Path
end)

local limitUnits = math.floor(STUDIO_CEILING * maxShare / 100)
local failures = {}
print(
	`native code size of every module under {dir} (ladder2 units; Studio's ceiling {STUDIO_CEILING}, the gate {maxShare} %`
)
print(`= {limitUnits} units; Lune's empty module {n0})`)
for _, row in rows do
	local shown
	if row.Error then
		shown = "error"
		table.insert(failures, `{row.Path}: {row.Error}`)
	elseif row.N == -1 then
		shown = "OVER the ceiling: never compiles natively"
		table.insert(failures, `{row.Path}: over the ceiling of one module (it never compiles natively)`)
	elseif not row.Native then
		shown = "no native code"
	else
		shown = string.format("%5d units %5.1f %%", row.Units :: number, row.Share :: number)
		if (row.Units :: number) > limitUnits then
			table.insert(failures, `{row.Path}: {row.Share} % of the ceiling, over {maxShare} %`)
		end
	end
	print(string.format("  %-44s %8d B  %s", string.sub(row.Path, #dir + 2), row.Bytes, shown))
end

if options.json and options.json ~= "" then
	fs.writeFile(
		options.json,
		serde.encode("json", { N0 = n0, StudioCeiling = STUDIO_CEILING, MaxShare = maxShare, Modules = rows }, true)
	)
end

local seconds = math.floor((os.clock() - t0) * 10) / 10
if #failures > 0 then
	print(`test_native_size: FAIL ({#failures} of {#rows} modules, {seconds} s)`)
	for _, f in failures do
		print("  " .. f)
	end
	print(
		-- The ceiling applies to a single module, so splitting the schema gives each
		-- part its own allowance.
		"Split the schema whose generated module is too large (bench/tools/gen_idl.sh)."
	)
	process.exit(1)
end
print(
	`test_native_size: {#rows} modules ({#queue} with native code) at or under {maxShare} % of the ceiling, {seconds} s`
)
