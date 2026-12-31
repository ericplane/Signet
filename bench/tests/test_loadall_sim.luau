-- Checks library setup order and equal loading across measured pairs.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local LIBS = { "RemoteEvent", "CpuCalibration", "Signet" }
local KNOWN, BAND = 60, 1

local tests = 0

local function disturbedSignet(): string
	local game = roblox.deserializePlace(fs.readFile(place))
	local patched = 0
	for _, inst in game:GetDescendants() do
		if inst.ClassName == "ModuleScript" and inst.Name == "Signet" and inst.Parent.Name == "Adapters" then
			local head = "\t\tServer = function(ctx)\n"
			local at = string.find(inst.Source, head, 1, true)
			assert(at, "the Signet adapter's Server head not found")
			local burn = "\t\t\tlocal windows, was = 0, false\n"
				.. '\t\t\tgame:GetService("RunService").Heartbeat:Connect(function()\n'
				.. "\t\t\t\tlocal measuring = ctx.Measuring()\n"
				.. "\t\t\t\tif measuring and not was then\n"
				.. "\t\t\t\t\twindows += 1\n"
				.. "\t\t\t\t\tlocal stop = if windows == 1 then os.clock() + 0.06 else 0\n"
				.. "\t\t\t\t\twhile os.clock() < stop do\n"
				.. "\t\t\t\t\tend\n"
				.. "\t\t\t\tend\n"
				.. "\t\t\t\twas = measuring\n"
				.. "\t\t\tend)\n"
			inst.Source = string.sub(inst.Source, 1, at + #head - 1) .. burn .. string.sub(inst.Source, at + #head)
			patched += 1
		end
	end
	assert(patched == 1, `{patched} Signet adapters patched`)
	local copy =
		`{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-loadall-{os.time()}-{math.random(1e6)}.rbxl`
	fs.writeFile(copy, roblox.serializePlace(game))
	return copy
end
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local function run(loadAll: boolean, extra: { string }?, from: string?, libs: { string }?): (string, { any }, any)
	local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-loadall-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = {
		"run",
		"bench/tools/sim/sim.luau",
		from or place,
		"--engine-order",
		"live",
		"--clock",
		"steps",
		"--libs",
		table.concat(libs or LIBS, ","),
	}
	for _, a in
		{
			"--scenarios",
			"EntitiesMoving20",
			"--set",
			"Duration=2",
			"--set",
			"Baseline=1",
			"--set",
			"Quiet=1",
			"--set",
			"CallProbe=1",
			"--set",
			"LabelProbe=250",
			"--set",
			`LoadAll={loadAll}`,
			"--out",
			out,
			"--quiet",
			"--trace-labels",
		}
	do
		table.insert(argv, a)
	end
	table.move(extra or {}, 1, #(extra or {}), #argv + 1, argv)
	local result = process.exec(Tools.Path("lune"), argv)
	local records = {}
	local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
	for line in string.gmatch(lines, "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		if json then
			table.insert(records, serde.decode("json", json))
		end
	end
	local labels = if fs.isFile(`{out}/sim_labels.json`)
		then serde.decode("json", fs.readFile(`{out}/sim_labels.json`))
		else nil
	pcall(fs.removeDir, out)
	return result.stdout .. result.stderr, records, labels
end

local function harnessLabels(byWorld: any, world: string): number
	local n = 0
	for label, calls in assert(byWorld[world], `no labels counted for {world}`) do
		if string.sub(label, 1, 6) == "Bench/" and string.sub(label, 1, 16) ~= "Bench/LabelProbe" then
			n += calls
		end
	end
	return n
end

local function check(loadAll: boolean)
	local said, records, counted = run(loadAll)
	local mode = if loadAll then "LoadAll" else "at its turn"
	assert(string.find(said, " 0 script errors", 1, true), `{mode}: script errors:\n{string.sub(said, -2000)}`)
	tests += 1
	local byType, results, setups = {}, {}, {}
	for _, r in records do
		byType[r.Type] = byType[r.Type] or r
		if r.Type == "Result" then
			results[r.Lib] = r
		elseif r.Type == "Setup" then
			table.insert(setups, r)
		end
	end
	local runRecord = byType.Run
	is(runRecord.FormatVersion, 23, `{mode}: Run FormatVersion`)
	is(runRecord.Loading.Mode, if loadAll then "first" else "turn", `{mode}: the Run record's loading`)
	is(runRecord.RunInfo.Loading, runRecord.Loading.Mode, `{mode}: and RunInfo's`)
	-- Under LoadAll the unmeasured ColdStart entry loads last.
	local loaded = table.clone(LIBS)
	if loadAll then
		table.insert(loaded, "ColdStart")
	end
	is(#setups, #loaded, `{mode}: one Setup record per entry`)
	for i, s in setups do
		is(s.Lib, loaded[i], `{mode}: set up in run order`)
		is(s.Loaded, if loadAll then "first" else nil, `{mode}: {s.Lib}'s Setup record says how`)
	end
	if loadAll then
		is(table.concat(runRecord.Loading.Order, ","), table.concat(loaded, ","), "LoadAll: the load order")
		is(setups[#setups].Kind, "ColdStart", "LoadAll: the do-nothing entry's Setup record")
		is(setups[#setups].Ballast, nil, "LoadAll: the do-nothing entry is not ballast")
	end
	is(results.ColdStart, nil, `{mode}: the do-nothing entry never measured`)

	for realm, probe in { server = byType.SpanProbe.Server, client = select(2, next(byType.SpanProbe.Clients)) } do
		is(probe.BracketComplete, true, `{mode}: the {realm}'s bracket complete`)
		is(probe.BracketZones, if loadAll then "newest, middle" else "newest", `{mode}: the {realm}'s zones proved`)
		for _, position in { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" } do
			local entry = probe.Positions[position]
			is(entry.MiddleCovered, if loadAll then true else nil, `{mode}: the {realm}'s middle zone at {position}`)
		end
	end

	local calib, base = results.CpuCalibration.Summary, results.RemoteEvent.Summary
	for _, p in { "Srv", "Cli" } do
		is(calib[p .. "SpanCpuMethod"], "bracket", `{mode}: {p} total holds the bracket`)
		local excess = calib[p .. "SpanCpuBracketMsPerSec"] - base[p .. "SpanCpuBracketMsPerSec"]
		assert(
			math.abs(excess - KNOWN) <= BAND,
			`{mode}: {p} the calibration entry's bracket over RemoteEvent's reads {excess}, not {KNOWN} +- {BAND}`
		)
		tests += 1
	end

	for lib, r in results do
		is(r.Server.Frames.BracketLib, lib, `{mode}: {lib}'s server window closed at its own foot`)
		for _, c in r.Clients do
			is(c.Frames.BracketLib, lib, `{mode}: {lib}'s client window closed at its own foot`)
		end
	end

	local calls = byType.CallProbe
	assert(calls, `{mode}: a CallProbe record`)
	for _, name in { "FireClient150", "FireClient2048", "FireAllClients150", "FireAllClients2048" } do
		is(calls.Server[name].Call.N, 20, `{mode}: server {name} timed 20 times (20 a second, 1 s)`)
		assert(calls.Server[name].Call.P50Us > 0 and calls.Server[name].Make.P50Us > 0, `{mode}: {name} timed`)
		tests += 1
	end
	local client = select(2, next(calls.Clients))
	is(client.FireServer150.Call.N, 60, `{mode}: the client's FireServer timed 60 times`)

	-- Check Signet's clock on both peers. Its first window is fresh only with setup on
	-- its turn.
	local signet = results.Signet
	is(signet.Server.LibClock.Window, 1, `{mode}: Signet's first window on the server`)
	is(signet.Server.LibClock.Fresh, if loadAll then nil else true, `{mode}: fresh only when set up at its turn`)
	assert(signet.Server.LibClock.FlushP50Us > 0, `{mode}: a flush median read`)
	tests += 1
	is(signet.Summary.SrvLibClockWindow, 1, `{mode}: the Summary's window`)
	is(type(signet.Summary.SrvLibFlushP50Us), if loadAll then "nil" else "number", `{mode}: the median where fresh`)
	is(results.RemoteEvent.Server.LibClock, nil, `{mode}: no clock without the hook`)

	-- Labels start disabled and every realm runs the label probe after the last pair.
	is(runRecord.Config.ProfilerLabels, false, `{mode}: profiler labels off by default`)
	local labels = byType.LabelProbe
	assert(labels, `{mode}: a LabelProbe record`)
	is(labels.ProfilerLabels, false, `{mode}: the probe says the run had no labels`)
	local last, probes = 0, 0
	for i, r in records do
		if r.Type == "Result" then
			last = i
		end
	end
	for i, r in records do
		if r.Type == "LabelProbe" then
			assert(i > last, `{mode}: the label probe after the run's last Result`)
			probes += 1
		end
	end
	is(probes, 1, `{mode}: one label probe`)
	for _, world in { "S", "C1" } do
		is(harnessLabels(counted, world), 0, `{mode}: no harness label on {world} with labels off`)
	end
	for realm, probe in { server = labels.Server, client = select(2, next(labels.Clients)) } do
		is(probe.Made, 250, `{mode}: the {realm}'s new labels`)
		is(probe.New.N, 250, `{mode}: the {realm}'s new labels timed`)
		is(#probe.NewBlocks, 3, `{mode}: the {realm}'s blocks of 100`)
		for _, series in { "Clock", "Fixed", "FixedAfter" } do
			is(probe[series].N, 200, `{mode}: the {realm}'s {series} timed 200 times`)
		end
	end
end

check(true)
check(false)

-- Warp10 runs last in LiveAll but must load before Signet. The ranked Signet entry
-- loads after its variants so its callbacks run first.
do
	local said, records = run(true, nil, nil, { "RemoteEvent", "Signet", "SignetSigned", "SignetOff", "Warp10" })
	assert(string.find(said, " 0 script errors", 1, true), `Warp10 last: script errors:\n{string.sub(said, -2000)}`)
	tests += 1
	local order, ran = nil, {}
	for _, r in records do
		if r.Type == "Run" then
			order = r.Loading.Order
		elseif r.Type == "Result" then
			table.insert(ran, r.Lib)
		end
	end
	is(
		table.concat(order, ","),
		"RemoteEvent,Warp10,SignetSigned,SignetOff,Signet,ColdStart",
		"Warp10 last: Signet's entries load last of the libraries, the ranked one after the others"
	)
	is(
		table.concat(ran, ","),
		"RemoteEvent,Signet,SignetSigned,SignetOff,Warp10",
		"Warp10 last: and they run in the configured order"
	)
end

do
	local cells = {}
	local remeasure = assert(
		string.match(fs.readFile("bench/src/Config.luau"), "\nlocal REMEASURE: RemeasureConfig = (%b{})"),
		"Config's REMEASURE"
	)
	for name in string.gmatch(assert(string.match(remeasure, "Cells = (%b{})"), "REMEASURE.Cells"), '"(%w+)"') do
		table.insert(cells, name)
	end
	is(#cells, 8, "the eight CPU cells")
	local list = {
		"EntitiesMoving20",
		"EntitiesMoving60",
		"EntitiesStatic",
		"SmallEvents",
		"SmallEventsStress",
		"Booleans",
		"MixedStrings",
		"MixedBroadcast60",
		"RpcRoundTrip",
		"Burst",
		"LargePayload",
		"InstanceRefs",
		"ManyEvents",
		"StateCrowd",
		"StateKeyed",
	}
	for _, cell in cells do
		is(table.find(list, cell) ~= nil, true, `the CPU cell {cell} among the scenarios`)
	end
	for _, on in { false, true } do
		local mode = if on then "labels on" else "labels off"
		local said, records, counted = run(
			false,
			{
				"--libs",
				"RemoteEvent",
				"--scenarios",
				table.concat(list, ","),
				"--set",
				"LabelProbe=0",
				if on then "--set" else nil,
				if on then "ProfilerLabels=true" else nil,
			} :: { string }
		)
		assert(string.find(said, " 0 script errors", 1, true), `{mode}: script errors:\n{string.sub(said, -2000)}`)
		tests += 1
		local measured = {}
		for _, rec in records do
			if rec.Type == "Run" then
				is(rec.Config.ProfilerLabels, on, `{mode}: the run's setting`)
			elseif rec.Type == "Result" and rec.Lib == "RemoteEvent" then
				measured[rec.Scenario] = true
			end
		end
		for _, cell in cells do
			is(measured[cell], true, `{mode}: {cell} measured`)
		end
		for _, world in { "S", "C1" } do
			if on then
				assert(harnessLabels(counted, world) > 0, `{mode}: the harness labels on {world}`)
				tests += 1
				for _, cell in cells do
					local label = `Bench/RemoteEvent/{cell}/Measure`
					assert((counted[world][label] or 0) > 0, `{mode}: {label} on {world}`)
					tests += 1
				end
			else
				is(harnessLabels(counted, world), 0, `{mode}: no harness label on {world}`)
			end
		end
	end
end

do
	local copy = disturbedSignet()
	local said, records = run(false, {
		"--set",
		"Repeat=2",
		"--set",
		'Remeasure={Max=2,Abs=10,Rel=0.5,Cells={Server={"EntitiesMoving20"},Client={}}}',
	}, copy)
	pcall(fs.removeFile, copy)
	assert(string.find(said, " 0 script errors", 1, true), `again: script errors:\n{string.sub(said, -2000)}`)
	tests += 1
	local kept = {}
	for _, r in records do
		if r.Type == "Result" and r.Lib == "Signet" then
			kept[r.Round] = r
		end
	end
	is(kept[1].Summary.Attempts, 2, "again: round 1 measured once more")
	is(kept[1].Summary.Attempt, 2, "again: and the later attempt kept")
	is(kept[1].Server.LibClock.Window, 2, "again: Signet's clock reads the kept attempt's window")
	is(kept[1].Server.LibClock.Fresh, nil, "again: not fresh")
	is(kept[1].Summary.SrvLibFlushP50Us, nil, "again: no median as the pair's")
	is(kept[2].Summary.Attempts, 1, "again: round 2 measured once")
	is(kept[2].Server.LibClock.Window, 3, "again: round 2 reads window 3")
	is(kept[2].Server.LibClock.Fresh, nil, "again: round 2 not fresh")
	is(kept[2].Summary.SrvLibFlushP50Us, nil, "again: round 2 no median")
end

print(`test_loadall_sim: {tests} checks passed`)
