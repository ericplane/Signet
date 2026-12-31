-- Checks that harness control messages cost the same bytes across entries at
-- measurement boundaries.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local LIBS = { "Zap", "RemoteEvent", "NetRayCompile" }
local SCENARIOS = { "SmallEvents", "EntitiesMoving20" }
-- Each pair of messages bounds one measurement window.
local WINDOWS = { { "Baseline", "Warmup" }, { "Measure", "Collect" }, { "Quiet", "QuietCollect" } }

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local out = `{TMP}/signet-test-control-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)
local argv = { "run", "bench/tools/sim/sim.luau", place, "--clock", "steps", "--clients", "2" }
for _, a in { "--libs", table.concat(LIBS, ","), "--scenarios", table.concat(SCENARIOS, ",") } do
	table.insert(argv, a)
end
for _, a in { "--trace-control", "--quiet", "--out", out } do
	table.insert(argv, a)
end
local result = process.exec(Tools.Path("lune"), argv)
assert(result.ok, `the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
local control = fs.readFile(`{out}/sim_control.txt`)
local printed = fs.readFile(`{out}/sim_bench_lines.txt`)
pcall(fs.removeDir, out)

local rows = {}
for line in string.gmatch(control, "[^\n]+") do
	table.insert(rows, serde.decode("json", line))
end
local bytes: { [string]: { [string]: { [string]: number } } } = {}
local lib, scen = nil, nil
for i, row in rows do
	if (row.Op == "Pair" or row.Op == "ValidateStart" or row.Op == "Baseline") and row.Lib then
		lib, scen = row.Lib, row.Scenario or scen
	end
	for _, w in WINDOWS do
		if row.Op ~= w[1] then
			continue
		end
		local from = i
		while from > 1 and rows[from - 1].At == row.At do
			from -= 1
		end
		local to = i
		while rows[to] and rows[to].Op ~= w[2] do
			to += 1
		end
		assert(rows[to], `{w[1]} of {lib} / {scen} without {w[2]}`)
		local sum = 0
		for at = from, to do
			sum += rows[at].Bytes * rows[at].Copies
		end
		bytes[scen] = bytes[scen] or {}
		bytes[scen][w[1]] = bytes[scen][w[1]] or {}
		bytes[scen][w[1]][lib] = sum
	end
end

local idle: { [string]: { [string]: string } } = {}
for line in string.gmatch(printed, "[^\n]+") do
	local json = string.match(line, "@@BENCH (%b{})")
	local r = if json then serde.decode("json", json) else nil
	if r and r.Type == "Result" then
		local server = r.Server.Net
		local clients = {}
		for _, c in r.Clients do
			table.insert(clients, `{c.Net.BaseRecvKBps}/{c.Net.QuietRecvKBps}`)
		end
		idle[r.Scenario] = idle[r.Scenario] or {}
		idle[r.Scenario][r.Lib] = `{server.BaseSendKBps}/{server.QuietSendKBps} {table.concat(clients, " ")}`
	end
end

for _, s in SCENARIOS do
	for _, w in WINDOWS do
		local first = bytes[s] and bytes[s][w[1]] and bytes[s][w[1]][LIBS[1]]
		is(first ~= nil, true, `{LIBS[1]} / {s}: its {w[1]} window traced`)
		for _, name in LIBS do
			is(bytes[s][w[1]][name], first, `{name} / {s}: control bytes in its {w[1]} window, as {LIBS[1]}'s`)
		end
	end
	local first = idle[s] and idle[s][LIBS[1]]
	is(first ~= nil, true, `{LIBS[1]} / {s}: a Result`)
	for _, name in LIBS do
		is(idle[s][name], first, `{name} / {s}: idle rates (server base/quiet, clients'), as {LIBS[1]}'s`)
	end
end
print(`test_control_sim: {tests} checks passed`)
