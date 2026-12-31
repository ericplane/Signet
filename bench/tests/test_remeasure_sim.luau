-- Checks retry selection and reporting when DisturbTest widens a measured window's CPU
-- noise floor.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("../../lune/lib/Tools")
local Remeasure = require("../src/Shared/Remeasure")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local root = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-remeasure-{os.time()}-{math.random(1e6)}`
local ABS = 10
local RULE = "Remeasure={Max=2,Abs=" .. ABS .. ",Rel=0.5,Cells=Config.Remeasure.Cells}"
local function disturb(realm: string, windows: string): string
	return 'DisturbTest={Realm="' .. realm .. '",Windows=' .. windows .. ",Ms=60}"
end
local JOBS: { [string]: { string } } = {
	Once = { "--libs", "RemoteEvent,DisturbTest", "--scenarios", "SmallEvents", "--set", "Repeat=2" },
	Every = { "--libs", "DisturbTest", "--scenarios", "SmallEvents" },
	Server = { "--libs", "DisturbTest", "--scenarios", "SmallEvents" },
	Client = { "--libs", "DisturbTest", "--scenarios", "EntitiesMoving20,MixedStrings" },
	Off = { "--libs", "DisturbTest", "--scenarios", "SmallEvents", "--set", "Remeasure=false" },
	Zero = { "--libs", "DisturbTest", "--scenarios", "SmallEvents" },
	Payload = { "--libs", "RemoteEvent,Packet", "--scenarios", "LargePayload" },
	ServerCell = { "--libs", "DisturbTest", "--scenarios", "EntitiesMoving20", "--set", disturb("Server", '"all"') },
	Settled = { "--libs", "DisturbTest", "--scenarios", "SmallEvents,MixedStrings", "--set", "Repeat=2" },
	Unsettled = { "--libs", "DisturbTest", "--scenarios", "SmallEvents", "--set", "Repeat=2" },
	-- Run Signet first. Its own frame callbacks need a lower marker that survives the
	-- next setup.
	Short = {
		"--libs",
		"Signet,RemoteEvent",
		"--scenarios",
		"SmallEvents,MixedStrings,CraftedValues",
		"--trace-progress",
	},
	ShortTurn = { "--libs", "Signet,RemoteEvent", "--scenarios", "SmallEvents,MixedStrings,CraftedValues" },
	Twice = {
		"--libs",
		"RemoteEvent,DisturbTest,RemoteEvent",
		"--scenarios",
		"SmallEvents",
		"--set",
		"PrintClientLines=true",
		"--set",
		disturb("Client", "{1}"),
	},
	Thrown = { "--libs", "DisturbTest,RemoteEvent", "--scenarios", "SmallEvents" },
	PreflightThrown = { "--libs", "DisturbTest,RemoteEvent", "--scenarios", "SmallEvents" },
}

-- Make a place copy that raises during DisturbTest immediately after the supplied text.
local function thrownPlace(name: string, after: string, what: string): string
	local game = roblox.deserializePlace(fs.readFile(place))
	local script = game:GetService("ServerScriptService"):FindFirstChild("BenchOrchestrator") :: any
	local at = string.find(script.Source, after, 1, true)
	assert(at and not string.find(script.Source, after, at + 1, true), `the orchestrator's text {what} not found`)
	local throw = `\tif Active.Lib == "DisturbTest" then\n\t\terror("planted: thrown {what}")\n\tend\n`
	script.Source = string.sub(script.Source, 1, at + #after - 1) .. throw .. string.sub(script.Source, at + #after)
	local copy = `{root}/{name}.rbxl`
	fs.writeDir(root)
	fs.writeFile(copy, roblox.serializePlace(game))
	return copy
end
local PLACES = {
	-- Fail after client results arrive but before reading them.
	Thrown = thrownPlace(
		"thrown",
		"\twaitAll(function()\n\t\treturn ResultReplies[key]\n\tend, Config.ResultTimeout)\n",
		"before the results are read"
	),
	-- Fail immediately after asking clients to begin preflight.
	PreflightThrown = thrownPlace(
		"preflight",
		'\tbroadcast("ValidateStart", { Lib = st.Adapter.Name, Scenario = scen.Id, Key = key })\n',
		"after ValidateStart"
	),
}
for _, name in { "Short", "ShortTurn" } do
	for _, a in { "--set", "Repeat=2", "--set", 'LaterRounds={"SmallEvents","Burst"}' } do
		table.insert(JOBS[name], a)
	end
end
table.insert(JOBS.Short, "--set")
table.insert(JOBS.Short, "LoadAll=false")
-- Disturb all three SmallEvents attempts and one MixedStrings attempt in round one.
-- Leave round two clean.
for _, a in { "--set", disturb("Client", "{1, 2, 3}"), "--set", 'LaterRounds={"SmallEvents"}' } do
	table.insert(JOBS.Settled, a)
end
table.insert(JOBS.Unsettled, "--set")
table.insert(JOBS.Unsettled, disturb("Client", '"all"'))
table.insert(JOBS.Payload, "--set")
table.insert(JOBS.Payload, 'Remeasure={Max=2,Abs=0,Rel=0,Cells={Server={"LargePayload"},Client={}}}')
table.insert(JOBS.Once, "--set")
table.insert(JOBS.Once, "PrintClientLines=true")
table.insert(JOBS.Once, "--set")
table.insert(JOBS.Once, disturb("Client", "{1}"))
for name, set in { Every = disturb("Client", '"all"'), Server = disturb("Server", '"all"') } do
	table.insert(JOBS[name], "--set")
	table.insert(JOBS[name], set)
end
table.insert(JOBS.Client, "--set")
table.insert(JOBS.Client, disturb("Client", '"all"'))
table.insert(JOBS.Off, "--set")
table.insert(JOBS.Off, disturb("Client", "{1}"))
table.insert(JOBS.Zero, "--set")
table.insert(JOBS.Zero, disturb("Client", "{1}"))
table.insert(JOBS.Zero, "--set")
table.insert(JOBS.Zero, "Remeasure={Max=0,Abs=1,Rel=0.5,Cells=Config.Remeasure.Cells}")

local runs: { [string]: any } = {}
local running = 0
for name, args in JOBS do
	running += 1
	task.spawn(function()
		local out = `{root}/{name}`
		fs.writeDir(out)
		local argv = {
			"run",
			"bench/tools/sim/sim.luau",
			PLACES[name] or place,
			"--engine-order",
			"live",
			"--clock",
			"steps",
			"--out",
			out,
			"--quiet",
		}
		for _, a in { "--set", "Duration=2", "--set", "Baseline=1", "--set", "Quiet=1", "--set", "CallProbe=0" } do
			table.insert(argv, a)
		end
		if name ~= "Off" and name ~= "Zero" and name ~= "Payload" and name ~= "Short" and name ~= "ShortTurn" then
			table.insert(argv, "--set")
			table.insert(argv, RULE)
		end
		table.move(args, 1, #args, #argv + 1, argv)
		local ok, result = pcall(process.exec, Tools.Path("lune"), argv)
		local run =
			{ Said = if ok then result.stdout .. result.stderr else tostring(result), ByType = {}, Progress = {} }
		run.Output = if fs.isFile(`{out}/sim_output.txt`) then fs.readFile(`{out}/sim_output.txt`) else ""
		for line in
			string.gmatch(
				if fs.isFile(`{out}/sim_progress.txt`) then fs.readFile(`{out}/sim_progress.txt`) else "",
				"[^\n]+"
			)
		do
			table.insert(run.Progress, serde.decode("json", line).Msg)
		end
		local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
		for line in string.gmatch(lines, "[^\n]+") do
			local json = string.match(line, "@@BENCH (%b{})")
			local rec = if json then serde.decode("json", json) else nil
			if rec then
				run.ByType[rec.Type] = run.ByType[rec.Type] or {}
				table.insert(run.ByType[rec.Type], rec)
			end
		end
		runs[name] = run
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.2)
end

local REPORT = [==[
import json, sys
sys.path.insert(0, "bench/tools")
import collect, report
root = sys.argv[1]
out = {}
for name in ("Settled", "Unsettled"):
    ds = report.build_dataset([root + "/" + name + "/sim_bench_lines.txt"])
    row = next(r for r in ds["rows"] if r["lib"] == "DisturbTest" and r["scen"] == "SmallEvents")
    out[name] = {"ms": row.get("CliSpanCpuMsPerSec"), "disturbed": row.get("CliSpanCpuDisturbed"), "rounds": row.get("rounds"),
                 "instrument": "DisturbTest" in ds["instruments"]}
records = report.read_input(root + "/Once/sim_bench_lines.txt")["records"]
clients = [r for r in records if r.get("Type") in ("Run", "ClientResult", "ClientKept")]
for name, recs in (("kept", clients), ("unsaid", [r for r in clients if r.get("Type") != "ClientKept"])):
    res = [v for v in collect.build(recs)[0].values() if v["Lib"] == "DisturbTest" and v["Round"] == 1]
    out[name] = {"ms": [c["SpanCpu"]["MsPerSec"] for c in res[0]["Clients"]], "attempt": res[0]["Summary"].get("Attempt"),
                 "disturbed": res[0]["Summary"].get("CliSpanCpuDisturbed"), "unranked": res[0]["Summary"].get("Unranked")}
out["lines"] = {r["Key"]: r["Data"]["SpanCpu"]["MsPerSec"] for r in clients if r.get("Type") == "ClientResult" and r["Lib"] == "DisturbTest"}
print(json.dumps(out))
]==]
local python, prefix = Tools.Python(9)
assert(python, "no Python 3.9+ for the report's rows")
local argv = table.clone(prefix)
for _, a in { "-c", REPORT, root } do
	table.insert(argv, a)
end
local said = process.exec(python, argv)
assert(said.code == 0, `the report's rows: {said.stderr}`)
local merged = serde.decode("json", said.stdout)
pcall(fs.removeDir, root)

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end
local function records(job: string, kind: string, lib: string?, scenario: string?): { any }
	local out = {}
	for _, r in runs[job].ByType[kind] or {} do
		if (lib == nil or r.Lib == lib) and (scenario == nil or r.Scenario == scenario) then
			table.insert(out, r)
		end
	end
	return out
end
local function result(job: string, lib: string, scenario: string, round: number?): any
	for _, r in records(job, "Result", lib, scenario) do
		if r.Round == (round or 1) then
			return r
		end
	end
	error(`{job}: no Result for {lib} / {scenario} round {round or 1}`)
end

-- Remove the serial but keep the attempt suffix on each reply key.
local function pairOf(key: string): string
	return (string.gsub(key, "/%d+(#?%d*)$", "%1"))
end

for name, run in runs do
	assert(string.find(run.Said, " 0 script errors", 1, true), `{name}: script errors:\n{string.sub(run.Said, -2000)}`)
	is(run.ByType.Run[1].FormatVersion, 23, `{name}: Run FormatVersion`)
	is(run.ByType.Done[1].OpenReplies, 0, `{name}: every reply bucket closed`)
	local seen = {}
	for _, kind in { "Result", "Attempt", "ClientResult" } do
		for _, r in run.ByType[kind] or {} do
			if r.Key then
				local id = `{kind} of {r.Client or "the server"} {r.Key}`
				is(seen[id], nil, `{name}: one {id}`)
				seen[id] = true
			end
		end
	end
end

do
	local plain = records("Twice", "Result", "RemoteEvent", "SmallEvents")
	is(#plain, 2, "Twice: RemoteEvent measured in both its turns")
	assert(plain[1].Key ~= plain[2].Key, `Twice: one key for both turns ({plain[1].Key})`)
	tests += 1
	is(pairOf(plain[1].Key), pairOf(plain[2].Key), "Twice: one pair's name")
	local lines = records("Twice", "ClientResult", "RemoteEvent")
	is(#lines, 2, "Twice: a client line for each turn")
	is(lines[1].Key == lines[2].Key, false, "Twice: the clients' replies under keys of their own")
	local kept = result("Twice", "DisturbTest", "SmallEvents")
	is(kept.Summary.Attempts, 2, "Twice: DisturbTest measured again between them")
	is(records("Twice", "Attempt", "DisturbTest")[1].Key ~= kept.Key, true, "Twice: each attempt its own key")
end

do
	local errors = records("Thrown", "Error", "DisturbTest", "SmallEvents")
	is(#errors, 1, "Thrown: the pair's error recorded")
	assert(string.find(errors[1].Error, "planted", 1, true), `Thrown: the error {errors[1].Error}`)
	tests += 1
	is(#records("Thrown", "Result", "DisturbTest"), 0, "Thrown: no Result for the pair that threw")
	is(result("Thrown", "RemoteEvent", "SmallEvents").Summary.Attempts, 1, "Thrown: the next library's pair measured")
	errors = records("PreflightThrown", "Error", "DisturbTest", "SmallEvents")
	is(#errors, 1, "PreflightThrown: the pair's error recorded")
	assert(string.find(errors[1].Error, "after ValidateStart", 1, true), `PreflightThrown: the error {errors[1].Error}`)
	tests += 1
	is(#records("PreflightThrown", "Result", "DisturbTest"), 0, "PreflightThrown: no Result for the pair that threw")
	is(
		result("PreflightThrown", "RemoteEvent", "SmallEvents").Summary.Attempts,
		1,
		"PreflightThrown: the next library's pair measured"
	)
end

-- Check both limits for bracket totals, a disturbance on any client and disabling
-- retries.
do
	local s = { Max = 2, Abs = 1, Rel = 0.5, Cells = { Server = { "Booleans" }, Client = { "Burst" } } }
	local function cpu(total: number, floor: number, method: string?): any
		return { SpanCpu = { Method = method or "bracket", MsPerSec = total, NoiseMsPerSec = floor } }
	end
	is(Remeasure.Disturbed(s, "Server", cpu(0.2, 1.0), {}), nil, "criterion: a floor of Abs is not over it")
	is(
		Remeasure.Disturbed(s, "Server", cpu(0.2, 1.01), {}),
		"server floor 1.010 > 1.000 ms/s (total 0.200)",
		"criterion: over Abs"
	)
	is(Remeasure.Disturbed(s, "Server", cpu(4, 1.5), {}), nil, "criterion: over Abs, within Rel x the total")
	is(
		Remeasure.Disturbed(s, "Server", cpu(4, 2.01), {}),
		"server floor 2.010 > 2.000 ms/s (total 4.000)",
		"criterion: over both"
	)
	is(
		Remeasure.Disturbed(s, "Server", cpu(-1, 1.01), {}),
		"server floor 1.010 > 1.000 ms/s (total -1.000)",
		"criterion: a total below 0"
	)
	is(Remeasure.Disturbed(s, "Server", cpu(0.2, 9, "span"), {}), nil, "criterion: a span total never")
	is(
		Remeasure.Disturbed(s, "Client", cpu(0.2, 9), { cpu(0.2, 0.1), cpu(0.3, 1.2) }),
		"client floor 1.200 > 1.000 ms/s (total 0.300)",
		"criterion: any client"
	)
	is(
		Remeasure.Disturbed(s, "Client", cpu(0.2, 9), { cpu(0.2, 0.1), cpu(0.3, 0.2) }),
		nil,
		"criterion: the clients' realm alone"
	)
	is(
		Remeasure.Disturbed(s, "Client", cpu(0.2, 9), { cpu(0.3, 1.2), cpu(0.2, 0.1) }),
		"client floor 1.200 > 1.000 ms/s (total 0.300)",
		"criterion: the first client alone"
	)
	is(
		Remeasure.Disturbed(s, "Server", { SpanCpu = { Method = "bracket", MsPerSec = 0.2 } }, {}),
		nil,
		"criterion: no floor"
	)
	is(Remeasure.Realm(s, "Booleans"), "Server", "realm: the server's cell")
	is(Remeasure.Realm(s, "Burst"), "Client", "realm: the clients' cell")
	is(Remeasure.Realm(s, "MixedStrings"), nil, "realm: none")
	is(Remeasure.Settings({ Remeasure = s }), s, "settings: on")
	is(Remeasure.Settings({ Remeasure = false }), nil, "settings: false")
	is(Remeasure.Settings({ Remeasure = { Max = 0, Abs = 1, Rel = 0.5, Cells = {} } }), nil, "settings: Max = 0")
end

-- Disturb only the first attempt. Keep the clean retry and report the first as an
-- Attempt.
do
	local r = result("Once", "DisturbTest", "SmallEvents")
	is(r.Summary.Attempts, 2, "Once: two attempts")
	is(r.Summary.Attempt, 2, "Once: the second kept")
	is(r.Summary.CliSpanCpuDisturbed, nil, "Once: the kept attempt passed")
	assert(r.Summary.CliSpanCpuNoiseMsPerSec <= ABS, `Once: the kept floor {r.Summary.CliSpanCpuNoiseMsPerSec}`)
	tests += 1
	is(r.Server.Frames.BracketLib, "DisturbTest", "Once: the second attempt's bracket closed at its own foot")
	local tries = records("Once", "Attempt", "DisturbTest")
	is(#tries, 1, "Once: one Attempt record")
	local a = tries[1]
	is(a.Attempt, 1, "Once: of the first attempt")
	is(a.Round, 1, "Once: in round 1")
	is(pairOf(a.Key), "1/DisturbTest/SmallEvents", "Once: its key")
	is(a.Realm, "Client", "Once: the client realm")
	is(a.Again, true, "Once: measured again")
	assert(a.NoiseMsPerSec > ABS and type(a.MsPerSec) == "number", `Once: its floor {a.NoiseMsPerSec}`)
	assert(string.find(a.Disturbed, "client floor", 1, true), `Once: the reason {a.Disturbed}`)
	tests += 2
	local second = result("Once", "DisturbTest", "SmallEvents", 2)
	is(second.Summary.Attempts, 1, "Once: the next round's pair measured once")
	for round = 1, 2 do
		local plain = result("Once", "RemoteEvent", "SmallEvents", round)
		is(plain.Summary.Attempts, 1, `Once: the clean pair measured once (round {round})`)
		is(plain.Summary.Attempt, 1, `Once: and kept (round {round})`)
	end
	is(#records("Once", "Attempt", "RemoteEvent"), 0, "Once: no Attempt record for the clean pair")
	is(a.Pair, "1/DisturbTest/SmallEvents", "Once: the Attempt's pair")
	is(a.Server.Cpu.Method, "bracket", "Once: the server's reading")
	is(a.Clients[1].Cpu.NoiseMsPerSec, a.NoiseMsPerSec, "Once: the client's reading as the rule tested it")
	is(
		type(a.Server.Sent) == "number" and type(a.Clients[1].Received) == "number",
		true,
		"Once: the attempt's counters"
	)
	is(a.LossPct, 0, "Once: the attempt's loss")
	is(pairOf(r.Key), "1/DisturbTest/SmallEvents#2", "Once: the Result names the attempt kept")
	is(
		pairOf(result("Once", "RemoteEvent", "SmallEvents").Key),
		"1/RemoteEvent/SmallEvents",
		"Once: a pair measured once"
	)
	local clientKept = records("Once", "ClientKept", "DisturbTest")
	is(#clientKept, 1, "Once: one ClientKept record")
	is(clientKept[1].Key, r.Key, "Once: the client names the attempt kept")
	is(clientKept[1].Attempt, 2, "Once: and its number")
	is(#records("Once", "ClientKept", "RemoteEvent"), 0, "Once: none for a pair measured once")
	is(merged.kept.attempt, 2, "Once: collect.py keeps the attempt the clients name")
	is(merged.kept.ms[1], merged.lines[r.Key], "Once: with that attempt's reading")
	is(merged.kept.disturbed, nil, "Once: settled")
	is(merged.unsaid.ms[1], merged.lines[a.Key], "Once: without the clients' word, the first attempt")
	is(
		-- The first reading can still be displayed, but only ClientKept identifies the
		-- one to rank.
		merged.unsaid.unranked,
		"the capture does not say which of its 2 attempts was kept",
		"Once: unranked, and why"
	)
	is(merged.unsaid.disturbed, nil, "Once: not a disturbance")
	local run = runs.Once.ByType.Run[1]
	is(type(run.RemeasureMethod), "string", "Once: the Run record's RemeasureMethod")
	is(run.Config.Remeasure.Abs, ABS, "Once: and its thresholds")
	for _, side in { r.Server, r.Clients[1] } do
		local drift = side.Baseline.Drift
		assert(
			drift.Still.Calls > 0 and drift.Still.Calls <= 60 and drift.Alloc.Calls == drift.Still.Calls,
			"Once: drift calls"
		)
		assert(
			drift.Still.AvgUs > 0 and drift.Alloc.AvgUs > 0 and drift.HeapStartKB > 0 and drift.HeapEndKB > 0,
			"Once: drift"
		)
		tests += 2
	end
end

do
	local r = result("Every", "DisturbTest", "SmallEvents")
	local tries = records("Every", "Attempt", "DisturbTest")
	is(r.Summary.Attempts, 3, "Every: 1 + Max attempts")
	is(#tries, 3, "Every: an Attempt record each")
	local narrowest = 1
	for i, a in tries do
		is(a.Attempt, i, `Every: attempt {i} in order`)
		is(a.Again, i < 3, `Every: attempt {i} measured again`)
		if a.NoiseMsPerSec < tries[narrowest].NoiseMsPerSec then
			narrowest = i
		end
	end
	is(r.Summary.Attempt, narrowest, "Every: the narrowest floor kept")
	is(r.Summary.CliSpanCpuNoiseMsPerSec, tries[narrowest].NoiseMsPerSec, "Every: the kept attempt's floor")
	is(type(r.Summary.CliSpanCpuDisturbed), "string", "Every: still disturbed")
	is(r.Summary.SrvSpanCpuDisturbed, nil, "Every: on the client only")
end

for _, case in
	{
		{ "Server", "SmallEvents", "Server" },
		{ "Client", "EntitiesMoving20", "Client" },
		{ "Client", "MixedStrings", "Client" },
	}
do
	local job, scenario, realm = case[1], case[2], case[3]
	local r = result(job, "DisturbTest", scenario)
	local side = if realm == "Server" then r.Server else r.Clients[1]
	assert(
		side.SpanCpu.NoiseMsPerSec > ABS,
		`{job} {scenario}: the {realm}'s floor {side.SpanCpu.NoiseMsPerSec} is wide`
	)
	tests += 1
	is(r.Summary.Attempts, if scenario == "MixedStrings" then nil else 1, `{job} {scenario}: measured once`)
	is(#records(job, "Attempt", nil, scenario), 0, `{job} {scenario}: no Attempt record`)
end

-- With retries off, expect one measurement without an attempt field or Attempt record.
for _, job in { "Off", "Zero" } do
	local r = result(job, "DisturbTest", "SmallEvents")
	assert(r.Clients[1].SpanCpu.NoiseMsPerSec > ABS, `{job}: the planted floor is wide`)
	tests += 1
	is(#records(job, "Result"), 1, `{job}: one Result`)
	is(#records(job, "Attempt"), 0, `{job}: no Attempt record`)
	is(r.Summary.Attempts, nil, `{job}: no Attempts`)
	is(r.Summary.Attempt, nil, `{job}: no Attempt`)
	is(r.Summary.CliSpanCpuDisturbed, nil, `{job}: nothing marked`)
	is(runs[job].ByType.Run[1].RemeasureMethod, nil, `{job}: no RemeasureMethod`)
end

do
	local packet = result("Payload", "Packet", "LargePayload")
	is(packet.Summary.Invalid, true, "Payload: Packet fails S9's payload check")
	is(packet.Summary.Attempts, nil, "Payload: measured once")
	is(#records("Payload", "Attempt", "Packet"), 0, "Payload: no Attempt record")
	is(result("Payload", "RemoteEvent", "LargePayload").Summary.Attempts, 3, "Payload: the valid pair measured again")
end

do
	local r = result("ServerCell", "DisturbTest", "EntitiesMoving20")
	is(r.Summary.Attempts, 3, "ServerCell: 1 + Max attempts")
	is(type(r.Summary.SrvSpanCpuDisturbed), "string", "ServerCell: the server's reading did not settle")
	is(r.Summary.CliSpanCpuDisturbed, nil, "ServerCell: the clients' reading unmarked")
	is(records("ServerCell", "Attempt")[1].Realm, "Server", "ServerCell: the server realm")
end

do
	local first, second =
		result("Settled", "DisturbTest", "SmallEvents", 1), result("Settled", "DisturbTest", "SmallEvents", 2)
	is(first.Summary.Attempts, 3, "Settled: round 1 measured 1 + Max times")
	is(type(first.Summary.CliSpanCpuDisturbed), "string", "Settled: and did not settle")
	is(second.Summary.Attempts, 1, "Settled: round 2 measured once")
	is(second.Summary.CliSpanCpuDisturbed, nil, "Settled: and clean")
	is(#records("Settled", "Result", "DisturbTest", "MixedStrings"), 1, "Settled: MixedStrings in round 1 only")
	is(runs.Settled.ByType.Run[1].Config.LaterRounds[1], "SmallEvents", "Settled: the Run record's LaterRounds")
	is(merged.Settled.rounds, 2, "Settled: the report merges both rounds")
	is(merged.Settled.ms, second.Summary.CliSpanCpuMsPerSec, "Settled: to round 2's reading")
	is(merged.Settled.disturbed, nil, "Settled: which settled")
	is(merged.Settled.instrument, true, "Settled: DisturbTest is an instrument")
	for round = 1, 2 do
		is(
			type(result("Unsettled", "DisturbTest", "SmallEvents", round).Summary.CliSpanCpuDisturbed),
			"string",
			`Unsettled: round {round} did not settle`
		)
	end
	is(type(merged.Unsettled.disturbed), "string", "Unsettled: nor did the merged reading")
end

for _, job in { "Short", "ShortTurn" } do
	local run = runs[job].ByType.Run[1]
	is(run.Rounds, 2, `{job}: the Run record's rounds`)
	is(run.RunInfo.Rounds, 2, `{job}: RunInfo's rounds`)
	is(table.concat(run.LaterRounds, ","), "SmallEvents", `{job}: the later scenarios among the run's`)
	is(
		string.find(
			runs[job].Output,
			"[Bench] 1 client(s), 2 libraries, 3 scenarios, 2 round(s) (after the first: SmallEvents)\n",
			1,
			true
		) ~= nil,
		true,
		`{job}: the start log`
	)
	local regular, lastRegular, firstSecurity = {}, 0, math.huge
	for i, r in runs[job].ByType.Result do
		if r.Scenario == "CraftedValues" then
			is(r.Round, 1, `{job}: {r.Lib}'s security suite in round 1`)
			firstSecurity = math.min(firstSecurity, i)
		else
			lastRegular = i
			local key = `{r.Lib} {r.Round}`
			regular[key] = (if regular[key] then regular[key] .. "," else "") .. r.Scenario
			is(
				r.Server.Frames.BracketLib,
				r.Lib,
				`{job}: {r.Lib} round {r.Round}: the server's bracket at its own foot`
			)
			is(
				r.Clients[1].Frames.BracketLib,
				r.Lib,
				`{job}: {r.Lib} round {r.Round}: the client's bracket at its own foot`
			)
		end
	end
	for _, lib in { "Signet", "RemoteEvent" } do
		is(regular[`{lib} 1`], "SmallEvents,MixedStrings", `{job}: {lib}'s round 1`)
		is(regular[`{lib} 2`], "SmallEvents", `{job}: {lib}'s round 2, the later scenarios alone`)
		is(#records(job, "Result", lib, "CraftedValues"), 1, `{job}: {lib}'s security suite once`)
	end
	is(lastRegular < firstSecurity, true, `{job}: the security suite last`)
end
do
	local progress = runs.Short.Progress
	assert(#progress > 0, "Short: Progress messages traced")
	tests += 1
	local last = progress[#progress]
	is(last.Finished and last.Done, 8, "Short: the last Progress, every test done")
	is(last.SecondsLeft, 0, "Short: and no time left")
	local rate = 0
	for _, m in progress do
		is(m.Total, 8, "Short: the total")
		is(m.Rounds, 2, "Short: the rounds")
		if m.Done == 0 then
			is(m.SecondsLeft, nil, "Short: no estimate before the first test")
		elseif m.Done < m.Total then
			-- Remaining time uses elapsed time per test times tests left. The estimate
			-- per test grows as the clock advances.
			local per = m.SecondsLeft / (m.Total - m.Done) * m.Done
			assert(per >= rate - 1e-9, `Short: the time left at {m.Done} tests`)
			tests += 1
			rate = per
		end
		local later = m.Lib ~= nil and m.Pass == nil and m.Round == 2
		is(m.Resume ~= nil, later, `Short: resume lines in round 2's turns only ({m.Lib}, round {m.Round})`)
		-- Round two runs RemoteEvent before Signet. List them forwards so the resumed
		-- run can reverse them.
		if later and m.Lib == "RemoteEvent" then
			is(
				m.Resume.With,
				'Config.Libraries = { "Signet" }, Config.Rounds = 1, Config.Scenarios = { "SmallEvents" }, '
					.. `Config.Resumes = \{ RunId = "{runs.Short.ByType.Run[1].RunId}", Round = 2 }`,
				"Short: round 2 resumes with the later scenarios, and says what it continues"
			)
			is(m.Resume.SecurityOf, "Signet, RemoteEvent", "Short: and every library's security suite")
		end
	end
end

print(`test_remeasure_sim: {tests} checks passed`)
