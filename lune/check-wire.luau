--!nonstrict
-- Checks simulated bytes per message against each scenario's baseline. Run `lune run
-- lune/check-wire [--tree=.] [--json=out.json] [--update --reason="..."]
-- [--baseline=bench/gates/wire.json]`. To measure each entry separately, use `lune run
-- lune/check-wire -- --libs=Signet,SignetOff --alone --no-check --json=out.json`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("./lib/Tools")
local PerfSuite = require("./lib/PerfSuite")
local Ledger = require("./lib/Ledger")
local args = require("./lib/Args")()

local GATE = "wire"
local LIBS = "Signet,SignetOff"
-- A busy machine can change which messages drop in real time. Use --clock steps for
-- repeatable runs.
local RUNS = {
	{ Name = "shipped", Args = { "--clock", "steps", "--set", "RelaxLimits=false" } },
	{ Name = "relaxed", Args = { "--clock", "steps", "--set", 'Scenarios="Core"', "--set", "RelaxLimits=true" } },
}
local FIELDS = { "BytesPerMsg", "BytesPerMsgUp" }
local STATE = { StateCrowd = true, StateKeyed = true } -- S12
-- Window arithmetic can shift KB/s by 0.1% above the baseline. Bytes per message still
-- have to match exactly.
local KBPS_SLACK = 0.001

local tree = "."
local update = false
local reason: string? = nil
local jsonPath: string? = nil
local baselinePath = Ledger.FILES.wire
local libs = LIBS
local alone, check = false, true
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "tree" then
		tree = value
	elseif key == "libs" then
		libs = value
	elseif key == "alone" then
		alone = true
	elseif key == "no-check" then
		check = false
	elseif key == "update" then
		update = true
	elseif key == "reason" then
		reason = value
	elseif key == "json" then
		jsonPath = value
	elseif key == "baseline" then
		baselinePath = value
	else
		error(`unknown argument {arg} (use --tree= --json= --update --reason= --baseline= --libs= --alone --no-check)`)
	end
end
Ledger.RequireReason(GATE, update, reason)
assert(
	not (update and (alone or not check or libs ~= LIBS)),
	"--update measures the gate's runs: drop --libs, --alone and --no-check"
)

-- Each run includes every entry unless --alone gives each entry its own run.
local jobs = {}
for _, run in RUNS do
	if alone then
		for lib in string.gmatch(libs, "[^,]+") do
			table.insert(jobs, { Name = run.Name, Out = `{run.Name}-{lib}`, Libs = lib, Args = run.Args })
		end
	else
		table.insert(jobs, { Name = run.Name, Out = run.Name, Libs = libs, Args = run.Args })
	end
end

local started = os.clock()
local root = PerfSuite.Abs(tree)
local source = PerfSuite.TreeHash(root)
-- Keep concurrent trees separate and give --alone its own folder so lune/check-off can
-- run alongside this check.
local outRoot = `.cache/perfgate/wire/{string.sub(serde.hash("sha1", root), 1, 12)}{if alone then "-alone" else ""}`
for _, dir in { ".cache/perfgate/wire", outRoot } do
	if not fs.isDir(dir) then
		fs.writeDir(dir)
	end
end
for _, job in jobs do
	if not fs.isDir(`{outRoot}/{job.Out}`) then
		fs.writeDir(`{outRoot}/{job.Out}`)
	end
end
local place = outRoot .. "/bench.rbxl"
local built = Tools.Run("rojo", { "build", root .. "/bench.project.json", "-o", place })
if not built.ok then
	print(`check-wire: FAIL, rojo build {root}/bench.project.json failed\n{built.stdout}{built.stderr}`)
	process.exit(1)
end

local lune = Tools.Path("lune")
local sim = root .. "/bench/tools/sim/sim.luau"
local logs: { [string]: string } = {}
local running = 0
for _, job in jobs do
	running += 1
	task.spawn(function()
		local argv = { "run", sim, place, "--libs", job.Libs, "--out", `{outRoot}/{job.Out}`, "--quiet" }
		for _, a in job.Args do
			table.insert(argv, a)
		end
		local ok, result = pcall(process.exec, lune, argv)
		logs[job.Out] = if ok then (result.stdout or "") .. (result.stderr or "") else tostring(result)
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.05)
end

local measured: { [string]: number } = {}
-- Ledger.WireLimit needs to know which figures came from runs with drops.
local lossy: { [string]: boolean } = {}
local failures: { string } = {}
for _, run in jobs do
	local path = `{outRoot}/{run.Out}/sim_bench_lines.txt`
	local virtual = string.match(logs[run.Out] or "", "%[sim%] virtual[^\n]*")
	if not fs.isFile(path) or virtual == nil then
		table.insert(failures, `the {run.Out} simulator run did not finish:\n{string.sub(logs[run.Out] or "", -1500)}`)
		continue
	end
	local rows = 0
	for line in string.gmatch(fs.readFile(path), "[^\n]+") do
		local at = string.find(line, "{", 1, true)
		if at == nil then
			continue
		end
		local ok, record = pcall(serde.decode, "json", string.sub(line, at))
		if not ok or type(record) ~= "table" or record.Type ~= "Result" then
			continue
		end
		rows += 1
		local summary = record.Summary or {}
		local dropped = type(summary.LossPct) == "number" and summary.LossPct > 0
		for _, field in FIELDS do
			local value = summary[field]
			if type(value) == "number" then
				local key = `{run.Name} | {record.Lib} | {record.Scenario} | {field}`
				measured[key] = value
				lossy[key] = dropped
			end
		end
		-- S12 measures state in place of loss and latency. Use server outbound KB/s
		-- because these rows have no per-message figure.
		if STATE[record.Scenario] and type(summary.SrvOutKBps) == "number" then
			measured[`{run.Name} | {record.Lib} | {record.Scenario} | SrvOutKBps`] = summary.SrvOutKBps
		end
	end
	if rows == 0 then
		table.insert(failures, `the {run.Out} simulator run wrote no results ({path})`)
	end
end

if not check then
	-- With --no-check, lune/check-off only needs the measured figures.
	local keys = {}
	for key in measured do
		table.insert(keys, key)
	end
	table.sort(keys)
	print(`check-wire: bytes per message, the bench simulator ({if alone then "each entry alone" else libs}; no check)`)
	for _, key in keys do
		print(string.format("  %-66s %10.3f%s", key, measured[key], if lossy[key] then "  (drops)" else ""))
	end
	if jsonPath then
		PerfSuite.WriteJson(jsonPath, { Source = source, Alone = alone, Bytes = measured, Lossy = lossy })
	end
	for _, failure in failures do
		print("  " .. failure)
	end
	local seconds = math.floor((os.clock() - started) * 10) / 10
	print(`check-wire: {if #failures > 0 then "FAIL" else "measured"} ({#keys} figures, {seconds} s)`)
	process.exit(if #failures > 0 then 1 else 0)
end

local baseline = if fs.isFile(baselinePath) then serde.decode("json", fs.readFile(baselinePath)) else nil
if update then
	assert(#failures == 0, `check-wire: cannot update: {table.concat(failures, "; ")}`)
	local out = {
		About = "Baselines of lune/check-wire (the wire step of lune/test-all), written by "
			.. '`lune run lune/check-wire -- --update --reason="..."`: the bench simulator\'s Summary.BytesPerMsg / '
			.. "BytesPerMsgUp per Signet entry and scenario, exact (an increase fails; a row whose run dropped messages: "
			.. "over + 3 %). bench/gates/README.md.",
		Source = source,
		Lune = _VERSION,
		Bytes = measured,
	}
	PerfSuite.WriteJson(baselinePath, out)
	Ledger.Append(GATE, baselinePath, source, reason)
	baseline = out
end
if baseline == nil then
	table.insert(failures, `no baseline {baselinePath}: record one with --update --reason="..."`)
	baseline = { Bytes = {} }
end

local keys = {}
for key in measured do
	table.insert(keys, key)
end
for key in baseline.Bytes do
	if measured[key] == nil then
		table.insert(keys, key)
	end
end
table.sort(keys)

local lower: { string } = {}
print("check-wire: bytes per message, the bench simulator (exact; a row with drops: + 3 %; an increase fails)")
print(string.format("  %-66s %10s %10s", "run | entry | scenario | field", "measured", "baseline"))
for _, key in keys do
	local now, base = measured[key], baseline.Bytes[key]
	local status = "ok"
	if now == nil then
		status = "MISSING"
		table.insert(failures, `{key}: no longer measured (baseline {base})`)
	elseif base == nil then
		status = "no baseline"
		table.insert(failures, `{key}: {now} B and no baseline (--update --reason="..." records it)`)
	elseif string.find(key, "KBps", 1, true) ~= nil and now > base * (1 + KBPS_SLACK) + 1e-9 then
		status = "FAIL"
		table.insert(failures, `{key}: {now} > baseline {base}`)
	elseif string.find(key, "KBps", 1, true) == nil and now > Ledger.WireLimit(base, lossy[key] == true) + 1e-9 then
		status = "FAIL"
		table.insert(
			failures,
			`{key}: {now} B > baseline {base} B{if lossy[key] then " + 3 % (a row with drops)" else ""}`
		)
	elseif lossy[key] and now < base * (1 - Ledger.WIRE_LOSSY_NOISE) - 1e-9 then
		status = "lower"
		table.insert(lower, `{key} {now} (baseline {base})`)
	elseif not lossy[key] and now < base - 1e-9 then
		status = "lower"
		table.insert(lower, `{key} {now} (baseline {base})`)
	elseif lossy[key] then
		status = if now == base then "ok (drops)" else string.format("ok (drops: %+.1f %%)", (now / base - 1) * 100)
	end
	print(
		string.format(
			"  %-66s %10s %10s  %s",
			key,
			if now then string.format("%.3f", now) else "-",
			if base then string.format("%.3f", base) else "-",
			status
		)
	)
end

if jsonPath then
	PerfSuite.WriteJson(jsonPath, { Source = source, Bytes = measured })
end
if #lower > 0 and not update then
	print(`  fewer bytes than the baseline: {table.concat(lower, "; ")}`)
	print('  lock the gain in: lune run lune/check-wire -- --update --reason="..." (bench/gates/README.md)')
end
local seconds = math.floor((os.clock() - started) * 10) / 10
if #failures > 0 then
	for _, failure in failures do
		print("  " .. failure)
	end
	print(`check-wire: FAIL ({seconds} s; bench/gates/README.md)`)
	process.exit(1)
end
print(`check-wire: PASS (source {source}, {#keys} figures, {seconds} s)`)
