-- Check that Baseline and Quiet wait for every client to settle. Slow smoothing and a
-- zero server receive meter reproduce what live servers show. After S3 stress a client
-- can otherwise get few or no Quiet samples.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-settle-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)

local QUIET = 1
local SCENARIOS = { "SmallEventsStress", "SmallEvents", "Burst", "EntitiesMoving20" }
local argv = { "run", "bench/tools/sim/sim.luau", place, "--engine-order", "live", "--clock", "steps" }
for _, a in
	{
		"--out",
		out,
		"--quiet",
		"--clients",
		"2",
		"--libs",
		"RemoteEvent,Signet",
		"--scenarios",
		table.concat(SCENARIOS, ","),
		"--stats-alpha",
		"0.02",
		"--server-recv-zero",
		"--set",
		"Duration=2",
		"--set",
		"Baseline=1",
		"--set",
		`Quiet={QUIET}`,
		"--set",
		"CallProbe=0",
	}
do
	table.insert(argv, a)
end
local ok, result = pcall(process.exec, Tools.Path("lune"), argv)
local said = if ok then result.stdout .. result.stderr else tostring(result)
local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
pcall(fs.removeDir, out)
assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)

local results = {}
for line in string.gmatch(lines, "[^\n]+") do
	local json = string.match(line, "@@BENCH (%b{})")
	local rec = if json then serde.decode("json", json) else nil
	if rec and rec.Type == "Result" and rec.Supported ~= false then
		results[`{rec.Lib}/{rec.Scenario}`] = rec
	end
end

local failures, checks = {}, 0
local function check(cond: boolean, what: string)
	checks += 1
	if not cond then
		table.insert(failures, what)
	end
end
-- Allow one and a half frames for the Quiet message and the step clock.
local FULL = QUIET - 1.5 / 60
local pairs = 0
for _, lib in { "RemoteEvent", "Signet" } do
	for _, scen in SCENARIOS do
		local key = `{lib}/{scen}`
		local rec = results[key]
		check(rec ~= nil, `{key}: a Result`)
		if not rec then
			continue
		end
		pairs += 1
		local summary = rec.Summary or {}
		check(summary.ClientSettleMissed == nil, `{key}: every client's settle reply came in time`)
		check(type(summary.ClientQuietSettleS) == "number", `{key}: the wait for the clients' settles is recorded`)
		for _, c in rec.Clients or {} do
			local net = c.Net or {}
			local q = net.QuietSeconds
			check(type(q) == "number" and q >= FULL, `{key} {c.Name}: Quiet window {q} s of {QUIET}`)
			check(type(net.IdleSendKBps) == "number", `{key} {c.Name}: net of both idle windows (no NetIdleFallback)`)
			local b = net.BaseSeconds
			check(b == nil or b <= 1 + 1.5 / 60, `{key} {c.Name}: Baseline reads stop at its end ({b} s)`)
		end
	end
end
check(pairs == 2 * #SCENARIOS, `{pairs} pairs read`)
if #failures > 0 then
	print(table.concat(failures, "\n"))
	print(`test_settle_sim: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`test_settle_sim: {checks} checks passed`)
