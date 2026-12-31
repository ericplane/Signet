-- Checks that drift probes stay outside measured windows using the simulator's
-- deterministic clock.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local root = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-drift-{os.time()}-{math.random(1e6)}`
fs.writeDir(root)

-- The slow copy reads the clock 1,000 times after DriftWork's early return.
local SLOW = `{root}/slow.rbxl`
do
	local game = roblox.deserializePlace(fs.readFile(place))
	local patched = 0
	for _, inst in game:GetDescendants() do
		if inst.ClassName == "ModuleScript" and inst.Name == "Measure" and inst.Parent.Name == "Shared" then
			local src = inst.Source
			local head = "\t\treturn\n\tend\n\tlocal t0 = os.clock()\n\tlocal x = d.Still.Calls + 1"
			local at = string.find(src, head, 1, true)
			assert(at, "Measure.DriftWork's head not found")
			inst.Source = string.sub(src, 1, at - 1)
				.. "\t\treturn\n\tend\n\tfor _ = 1, 1000 do\n\t\tos.clock()\n\tend\n"
				.. string.sub(src, at + #"\t\treturn\n\tend\n")
			patched += 1
		end
	end
	assert(patched == 1, `{patched} Measure modules patched`)
	fs.writeFile(SLOW, roblox.serializePlace(game))
end

-- Wrap DriftRecord in both scripts to record where each call runs.
local PROBE = `{root}/probe.rbxl`
do
	local game = roblox.deserializePlace(fs.readFile(place))
	local probes = {
		BenchOrchestrator = { "\nlocal function preflight(", "rec.Phase = Active.Phase" },
		BenchRunner = { "\nfunction Handlers.Settle(", "rec.Opened = Active.Base ~= nil" },
	}
	local patched = 0
	for _, inst in game:GetDescendants() do
		local probe = probes[inst.Name]
		if probe and (inst.ClassName == "Script" or inst.ClassName == "LocalScript") then
			local src, calls = string.gsub(inst.Source, "Measure%.DriftRecord%(", "Measure.ProbeDrift(")
			assert(calls > 0, `{inst.Name}: no Measure.DriftRecord call`)
			local at = string.find(src, probe[1], 1, true)
			assert(at, `{inst.Name}: {probe[1]} not found`)
			inst.Source = string.sub(src, 1, at)
				.. "Measure.ProbeDrift = function(d)\n\tlocal rec = Measure.DriftRecord(d)\n\t"
				.. probe[2]
				.. "\n\treturn rec\nend\n"
				.. string.sub(src, at + 1)
			patched += 1
		end
	end
	assert(patched == 2, `{patched} scripts probed`)
	fs.writeFile(PROBE, roblox.serializePlace(game))
end

local JOBS = {
	Off = { Place = place, Set = "DriftWork=false" },
	Slow = { Place = SLOW, Set = "DriftWork=true" },
	Probe = { Place = PROBE, Set = "DriftWork=true" },
}
local runs: { [string]: any } = {}
local running = 0
for name, job in JOBS do
	running += 1
	task.spawn(function()
		local out = `{root}/{name}`
		fs.writeDir(out)
		local argv = { "run", "bench/tools/sim/sim.luau", job.Place, "--engine-order", "live", "--clock", "steps" }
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
				"SmallEvents,EntitiesMoving20",
				"--set",
				"Duration=2",
				"--set",
				"Baseline=1",
				"--set",
				"Quiet=1",
				"--set",
				"CallProbe=0",
				"--set",
				job.Set,
			}
		do
			table.insert(argv, a)
		end
		local ok, result = pcall(process.exec, Tools.Path("lune"), argv)
		local run = { Said = if ok then result.stdout .. result.stderr else tostring(result), Results = {} }
		local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
		for line in string.gmatch(lines, "[^\n]+") do
			local json = string.match(line, "@@BENCH (%b{})")
			local rec = if json then serde.decode("json", json) else nil
			if rec and rec.Type == "Result" then
				run.Results[`{rec.Lib}/{rec.Scenario}`] = rec
			end
		end
		runs[name] = run
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.2)
end
pcall(fs.removeDir, root)

local tests = 0
-- A misplaced call would add 1 ms. The extra clock reads can move Signet's
-- twice-per-second safety Beat and stats sample by one frame, at most 0.04 ms in any
-- cell.
local STEP = 0.1
-- Flush pacing can also move one frame's work across MarkMeasureEnd.
local RELAXED = "^Signet/"
local function partSum(sums: any, k: string): number?
	local drain = string.match(k, "^Drain(.+)$")
	if drain and type(sums[drain]) == "number" then
		return sums[drain] + sums[k]
	end
	if type(sums["Drain" .. k]) == "number" then
		return sums[k] + sums["Drain" .. k]
	end
	return nil
end

-- Ignore Memory and Drift and report the path of the first differing leaf.
local function same(a: any, b: any, path: string)
	if
		string.find(path, "%.Frames%.Sums$")
		and string.find(path, RELAXED)
		and type(a) == "table"
		and type(b) == "table"
	then
		for k, v in a do
			local x, y = partSum(a, k), partSum(b, k)
			if x then
				if not (y and math.abs(x - y) < STEP) then
					error(`{path}.{k} (with its other part): {x} ~= {y}`, 0)
				end
				tests += 1
			else
				same(v, b[k], `{path}.{k}`)
			end
		end
		return
	end
	if type(a) == "number" and type(b) == "number" then
		if math.abs(a - b) >= STEP then
			error(`{path}: {a} ~= {b}`, 0)
		end
		tests += 1
		return
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		if a ~= b then
			error(`{path}: {a} ~= {b}`, 0)
		end
		tests += 1
		return
	end
	for k, v in a do
		if k ~= "Memory" and k ~= "Drift" and not string.find(k, "Widened$") then
			same(v, b[k], `{path}.{k}`)
		end
	end
	for k in b do
		if k ~= "Memory" and k ~= "Drift" and not string.find(k, "Widened$") and a[k] == nil then
			error(`{path}.{k}: only in the second run`, 0)
		end
	end
end

for name, run in runs do
	assert(string.find(run.Said, " 0 script errors", 1, true), `{name}: script errors:\n{string.sub(run.Said, -2000)}`)
end
local pairs = 0
for key, off in runs.Off.Results do
	local slow = runs.Slow.Results[key]
	assert(slow, `{key}: no Result in the slow run`)
	assert(off.Summary.SrvSpanCpuMethod == "bracket", `{key}: the bracket method`)
	-- Check keys from both summaries to catch fields unique to the slow run.
	local summary, slowSummary = {}, {}
	for _, from in { off.Summary, slow.Summary } do
		for k in from do
			if string.find(k, "Cpu") or string.find(k, "Frame") or string.find(k, "Heartbeat") or k == "SettleS" then
				summary[k], slowSummary[k] = off.Summary[k], slow.Summary[k]
			end
		end
	end
	same(summary, slowSummary, `{key} Summary`)
	local sides = { { off.Server, slow.Server, "Server" } }
	for i, c in off.Clients do
		table.insert(sides, { c, slow.Clients[i], c.Name })
	end
	for _, side in sides do
		for _, part in { "Baseline", "Quiet", "SpanCpu", "Frames", "Cpu" } do
			same(side[1][part], side[2][part], `{key} {side[3]}.{part}`)
		end
		local drift = side[2].Baseline.Drift
		assert(drift and drift.Still.Calls > 0, `{key} {side[3]}: the slow run recorded its drift work`)
		assert(side[1].Baseline.Drift == nil, `{key} {side[3]}: no drift record with DriftWork off`)
		tests += 2
	end
	pairs += 1
end
assert(pairs == 4, `{pairs} pairs compared`)
local probed = 0
for key, rec in runs.Probe.Results do
	local drift = rec.Server.Baseline.Drift
	assert(drift and drift.Phase == "Settle", `{key} Server: the drift record taken in {drift and drift.Phase}`)
	tests += 1
	for _, c in rec.Clients do
		drift = c.Baseline.Drift
		assert(
			drift and drift.Opened == false,
			`{key} {c.Name}: the drift record taken after the idle window's reading`
		)
		tests += 1
	end
	probed += 1
end
assert(probed == 4, `{probed} pairs probed`)

print(`test_drift_sim: {tests} checks passed`)
