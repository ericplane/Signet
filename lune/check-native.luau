--!nonstrict
-- Checks native code size against per-module baselines. Run `lune run lune/check-native
-- [--tree=.] [--jobs=6] [--json=out.json] [--update --reason="..."] [--all]`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("./lib/Tools")
local PerfSuite = require("./lib/PerfSuite")
local Ledger = require("./lib/Ledger")
local args = require("./lib/Args")()

local GATE = "native"
local RULER = "bench/tests/test_native_size.luau"
local CACHE = ".cache/perfgate/native-cache.json"

local tree = "."
local jobs = 6
local update, all = false, false
local reason: string? = nil
local jsonPath: string? = nil
local baselinePath = Ledger.FILES.native
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "tree" then
		tree = value
	elseif key == "jobs" then
		-- The parentheses discard the message that assert also returns.
		jobs = math.max(1, (assert(tonumber(value), "--jobs must be a number")))
	elseif key == "update" then
		update = true
	elseif key == "reason" then
		reason = value
	elseif key == "all" then
		all = true
	elseif key == "json" then
		jsonPath = value
	elseif key == "baseline" then
		baselinePath = value
	else
		error(`unknown argument {arg} (use --tree= --jobs= --json= --update --reason= --all --baseline=)`)
	end
end
Ledger.RequireReason(GATE, update, reason)
assert(fs.isFile(RULER), `run from the repository root ({RULER} not found)`)

local started = os.clock()
local root = PerfSuite.Abs(tree)
local source = PerfSuite.TreeHash(root)
local lune = Tools.Path("lune")
local luneVersion = _VERSION
local rulerHash = string.sub(serde.hash("sha1", fs.readFile(RULER)), 1, 12)

local function hash(text: string): string
	return string.sub(serde.hash("sha1", text), 1, 12)
end

local function hasNative(text: string): boolean
	return string.find(text, "^%-%-!native") ~= nil
		or string.find(text, "\n%-%-!native") ~= nil
		or string.find(text, "@native", 1, true) ~= nil
end

-- List every module under src/ by its path relative to the tree.
local modules: { { Rel: string, Full: string, Hash: string, Native: boolean } } = {}
local function walk(rel: string)
	local full = root .. "/" .. rel
	local names = fs.readDir(full)
	table.sort(names)
	for _, name in names do
		local childRel = rel .. "/" .. name
		local childFull = root .. "/" .. childRel
		if fs.isDir(childFull) then
			walk(childRel)
		elseif string.sub(name, -5) == ".luau" then
			local text = fs.readFile(childFull)
			table.insert(modules, { Rel = childRel, Full = childFull, Hash = hash(text), Native = hasNative(text) })
		end
	end
end
walk("src")

local baseline = if fs.isFile(baselinePath) then serde.decode("json", fs.readFile(baselinePath)) else nil
local cache = if fs.isFile(CACHE) then serde.decode("json", fs.readFile(CACHE)) else {}
if cache.Lune ~= luneVersion or cache.Ruler ~= rulerHash then
	cache = { Lune = luneVersion, Ruler = rulerHash, Units = {} }
end
-- Native code size depends on both the Lune build and the platform.
local platform = `{process.os}-{process.arch}`
local advisory = baseline ~= nil and (baseline.Lune ~= luneVersion or (baseline.Platform or platform) ~= platform)
local reuseBaseline = baseline ~= nil
	and not advisory
	and baseline.Lune == luneVersion
	and baseline.Ruler == rulerHash
	and not update
	and not all

local function child(arguments: { string }): (number?, string?)
	local argv = { "run", RULER, "--" }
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

-- Modules without native code cost zero units. Reuse baseline or cached sizes for
-- unchanged source and measure the rest.
local units: { [string]: number } = {}
local origin: { [string]: string } = {}
local queue = {}
for _, m in modules do
	if not m.Native then
		units[m.Rel], origin[m.Rel] = 0, "none"
		continue
	end
	local row = reuseBaseline and baseline.Modules[m.Rel]
	if row and row.Hash == m.Hash then
		units[m.Rel], origin[m.Rel] = row.Units, "baseline"
	elseif not update and not all and cache.Units[m.Hash] ~= nil then
		units[m.Rel], origin[m.Rel] = cache.Units[m.Hash], "cache"
	else
		table.insert(queue, m)
	end
end

local n0 = if reuseBaseline then baseline.N0 else nil
local errors: { string } = {}
if #queue > 0 then
	if n0 == nil then
		local value, problem = child({ "--child=n0" })
		assert(value, `check-native: the ruler's calibration failed: {problem}`)
		assert(
			value >= 1700 and value <= 2000,
			`check-native: an empty module holds {value} pads: the ruler is not measuring`
		)
		n0 = value
	end
	local nextIndex, running = 1, 0
	local function worker()
		while nextIndex <= #queue do
			local m = queue[nextIndex]
			nextIndex += 1
			local n, problem = child({ "--child=" .. m.Full, "--n0=" .. n0 })
			if n == nil then
				table.insert(errors, `{m.Rel}: {problem}`)
			elseif n < 0 then
				table.insert(errors, `{m.Rel}: over the ceiling of one module (it never compiles natively)`)
			else
				units[m.Rel], origin[m.Rel] = n0 - n, "measured"
				cache.Units[m.Hash] = n0 - n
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
	PerfSuite.WriteJson(CACHE, cache)
end

local total = 0
for _, m in modules do
	total += units[m.Rel] or 0
end

if update then
	advisory = false
	assert(#errors == 0, `check-native: cannot update with errors: {table.concat(errors, "; ")}`)
	local out = {
		About = "Baselines of lune/check-native (the native step of lune/test-all), written by "
			.. '`lune run lune/check-native -- --update --reason="..."`: ladder2 units per src module; budget per module '
			.. "the module and the total at their baseline (exact). bench/gates/README.md.",
		Source = source,
		Lune = luneVersion,
		Platform = platform,
		Ruler = rulerHash,
		N0 = n0,
		Total = total,
		Modules = {},
	}
	for _, m in modules do
		if m.Native then
			out.Modules[m.Rel] = { Hash = m.Hash, Units = units[m.Rel] }
		end
	end
	PerfSuite.WriteJson(baselinePath, out)
	Ledger.Append(GATE, baselinePath, source, reason)
	baseline = out
end

local failures: { string } = {}
local lower: { string } = {}
if baseline == nil then
	table.insert(failures, `no baseline {baselinePath}: record one with --update --reason="..."`)
	baseline = { Modules = {}, Total = 0 }
end
for _, problem in errors do
	table.insert(failures, problem)
end

print("check-native: ladder2 units per src module (exact; budget: each module and the total at their baseline)")
print(string.format("  %-34s %7s %8s %7s  %s", "module", "units", "baseline", "budget", "from"))
local measuredCount = 0
for _, m in modules do
	local now = units[m.Rel]
	if now == nil then
		continue
	end
	if origin[m.Rel] == "measured" then
		measuredCount += 1
	end
	local row = baseline.Modules[m.Rel]
	local base = if row then row.Units else nil
	local status = ""
	local limit = "-"
	if base == nil then
		if now > 0 then
			status = "FAIL (no baseline)"
			table.insert(
				failures,
				`{m.Rel}: {now} units of native code and no baseline (--update --reason="..." records it)`
			)
		end
	else
		local ceiling = Ledger.NativeLimit(base)
		limit = tostring(ceiling)
		if now > ceiling then
			status = "FAIL"
			table.insert(
				failures,
				`{m.Rel}: {now} units > budget {ceiling} (+ {now - base}; a raise needs --update --reason=)`
			)
		elseif now < base then
			status = "lower"
			table.insert(lower, `{m.Rel} {now} (baseline {base})`)
		end
	end
	if now > 0 or base ~= nil then
		print(
			string.format(
				"  %-34s %7d %8s %7s  %s %s",
				string.sub(m.Rel, 5),
				now,
				tostring(base or "-"),
				limit,
				origin[m.Rel],
				status
			)
		)
	end
end
local totalCeiling = Ledger.NativeLimit(baseline.Total or 0)
local totalStatus = "ok"
if total > totalCeiling then
	totalStatus = "FAIL"
	table.insert(failures, `total: {total} units > budget {totalCeiling} (baseline {baseline.Total})`)
elseif total < (baseline.Total or 0) then
	totalStatus = "lower"
end
print(
	string.format(
		"  %-34s %7d %8s %7d  %s",
		"TOTAL (every src module)",
		total,
		tostring(baseline.Total),
		totalCeiling,
		totalStatus
	)
)

if jsonPath then
	PerfSuite.WriteJson(
		jsonPath,
		{ Source = source, Lune = luneVersion, Ruler = rulerHash, N0 = n0, Total = total, Units = units }
	)
end
if #lower > 0 and not update then
	print(`  below the baseline: {table.concat(lower, "; ")}`)
	print('  lock the gain in: lune run lune/check-native -- --update --reason="..." (bench/gates/README.md)')
end
local seconds = math.floor((os.clock() - started) * 10) / 10
if advisory then
	for _, failure in failures do
		print("  (advisory) " .. failure)
	end
	print(
		`check-native: ADVISORY: the baseline is for {baseline.Platform or "?"} / {baseline.Lune}, this is {platform} /`
			.. ` {luneVersion}; only a module over the ceiling of one module fails`
	)
	failures = errors
end
if #failures > 0 then
	for _, failure in failures do
		print("  " .. failure)
	end
	print(`check-native: FAIL ({measuredCount} measured, {seconds} s; bench/gates/README.md)`)
	process.exit(1)
end
print(`check-native: PASS (source {source}; {measuredCount} of {#modules} modules measured, {seconds} s)`)
