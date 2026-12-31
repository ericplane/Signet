-- Exercises stall detection, exclusion and recovery through the server orchestrator.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local root = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-stall-sim-{os.time()}-{math.random(1e6)}`

local RULE = "Stall={Frame=0.25,Hold=1,Frames=3,Settle=0.5,Recover=3}"
local SHORT = "Stall={Frame=0.1,Hold=0.4,Frames=3,Settle=0.3,Recover=1}"
local STOPS = 'StallTest={Scenario="InstanceRefs",Seconds=0.35,Recovers=true}'
local THREE = "RemoteEvent,StallTest,Blink"
local JOBS: { [string]: { string } } = {
	Stops = { "--libs", THREE, "--scenarios", "EntitiesMoving20,LargePayload,InstanceRefs,ManyEvents", "--set", RULE },
	Reference = { "--libs", THREE, "--scenarios", "EntitiesMoving20,LargePayload,InstanceRefs,ManyEvents" },
	Never = { "--libs", THREE, "--scenarios", "EntitiesMoving20,LargePayload,InstanceRefs", "--set", SHORT },
	Off = { "--libs", THREE, "--scenarios", "EntitiesMoving20,LargePayload,InstanceRefs" },
	Setup = { "--libs", THREE, "--scenarios", "EntitiesMoving20,CraftedValues", "--set", RULE, "--set", "Repeat=2" },
	Security = { "--libs", THREE, "--scenarios", "EntitiesMoving20,CraftedValues,MalformedCalls,OversizedCalls" },
	Heartbeat = { "--libs", THREE, "--scenarios", "EntitiesMoving20,InstanceRefs", "--set", RULE },
	Two = { "--libs", "RemoteEvent,StallTest,Warp10,Blink", "--set", RULE, "--set", STOPS, "--set", "Repeat=2" },
	Exclude = { "--libs", "RemoteEvent,Warp10,Blink", "--scenarios", "EntitiesMoving20,LargePayload,CraftedValues" },
	Load = { "--libs", THREE, "--scenarios", "EntitiesMoving20", "--set", RULE },
	Call = { "--libs", "RemoteEvent,StallTest", "--scenarios", "EntitiesMoving20", "--set", RULE },
	Label = { "--libs", "RemoteEvent,StallTest", "--scenarios", "EntitiesMoving20", "--set", RULE },
}
local function add(job: string, ...: string)
	for _, arg in { ... } do
		table.insert(JOBS[job], arg)
	end
end
add("Stops", "--set", STOPS, "--capture", "--stall-kills-waits")
add("Reference", "--set", 'StallTest={Scenario="None",Seconds=0.35}')
add("Never", "--set", 'StallTest={Scenario="InstanceRefs",Seconds=0.14}')
add("Off", "--set", "Stall={Frame=0.1,Hold=0.4,Frames=3,Continue=false}")
add("Off", "--set", 'StallTest={Scenario="InstanceRefs",Seconds=0.14,Recovers=true}')
add("Setup", "--set", 'StallTest={Scenario="Setup",Seconds=0.35,Recovers=true}')
add("Security", "--set", RULE, "--set", 'StallTest={Scenario="MalformedCalls",Seconds=0.35,Recovers=true}')
add("Heartbeat", "--set", 'StallTest={Scenario="InstanceRefs",Seconds=0.35,Recovers=true,Signal="PreSimulation"}')
add("Heartbeat", "--engine-order", "live", "--script-timeout", "0.3", "--stall-kills-waits")
-- Use real seconds and leave room for a busy machine. Warp packing alone takes several
-- seconds.
add("Two", "--scenarios", "EntitiesMoving20,InstanceRefs,LargePayload,CraftedValues", "--script-timeout", "2")
add("Exclude", "--set", 'Exclude={warp10={"LargePayload","Security"},Blink="largepayload",Nope={"X"}}')
add("Exclude", "--set", "Repeat=2")
add("Load", "--set", 'StallTest={Scenario="Load",Seconds=0.35}')
add("Call", "--set", 'StallTest={Scenario="CallProbe",Seconds=0.35}')
add("Label", "--set", 'StallTest={Scenario="LabelProbe",Seconds=0.35}')

local runs: { [string]: any } = {}
local running = 0
for name, args in JOBS do
	running += 1
	task.spawn(function()
		local out = `{root}/{name}`
		fs.writeDir(out)
		local argv = { "run", "bench/tools/sim/sim.luau", place, "--out", out, "--quiet" }
		-- Warp spends time packing data independently of the clock.
		if name ~= "Two" then
			table.insert(argv, "--clock")
			table.insert(argv, "steps")
		end
		table.move(args, 1, #args, #argv + 1, argv)
		local ok, result = pcall(process.exec, Tools.Path("lune"), argv)
		local run = {
			Code = if ok then result.code else -1,
			Said = if ok then result.stdout .. result.stderr else tostring(result),
		}
		run.Records, run.Results, run.ByType = {}, {}, {}
		local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
		for line in string.gmatch(lines, "[^\n]+") do
			local json = string.match(line, "@@BENCH (%b{})")
			local rec = if json then serde.decode("json", json) else nil
			if rec then
				table.insert(run.Records, rec)
				run.ByType[rec.Type] = run.ByType[rec.Type] or {}
				table.insert(run.ByType[rec.Type], rec)
				if rec.Type == "Result" then
					run.Results[`{rec.Lib}/{rec.Scenario}/{rec.Round}`] = rec
				end
			end
		end
		run.Output = if fs.isFile(`{out}/sim_output.txt`) then fs.readFile(`{out}/sim_output.txt`) else ""
		run.ClientLog = if fs.isFile(`{out}/sim_client_log.txt`) then fs.readFile(`{out}/sim_client_log.txt`) else ""
		runs[name] = run
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.05)
end

local tests = 0
local now = "?"
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{now}: {what}: {a} ~= {b}\n--- simulator output (tail) ---\n{string.sub(runs[now].Said, -2500)}`, 2)
	end
	tests += 1
end
local function says(text: string, what: string)
	is(string.find(runs[now].Output, text, 1, true) ~= nil, true, what)
end
local function state(lib: string, scenario: string, round: number?): string
	local rec = runs[now].Results[`{lib}/{scenario}/{round or 1}`]
	if rec == nil then
		return "none"
	elseif rec.Excluded then
		return "excluded"
	elseif type(rec.Stalled) == "table" then
		return "stalled"
	elseif rec.NotRun then
		return "not run"
	elseif rec.Supported == false then
		return "unsupported"
	elseif rec.Direction == "Attack" then
		return "security"
	end
	local summary = rec.Summary
	return if summary.LossPct == 0 and not summary.Invalid and rec.Validation.Ok then "ok" else "failed"
end
local function stalled(lib: string, scenario: string): any
	return runs[now].Results[`{lib}/{scenario}/1`].Stalled
end
local function count(kind: string): number
	return #(runs[now].ByType[kind] or {})
end
local function done(): any
	return (runs[now].ByType.Done or {})[1] or {}
end

-- If cleanup stops the stalled entry, the run continues without it.
now = "Stops"
is(runs.Stops.Code, 0, "the simulator ran")
for _, scenario in { "EntitiesMoving20", "InstanceRefs", "ManyEvents", "LargePayload" } do
	is(state("RemoteEvent", scenario), "ok", `RemoteEvent {scenario}, before the stall`)
	is(state("Blink", scenario), "ok", `Blink {scenario}, after the stall`)
	is(runs.Stops.Results[`RemoteEvent/{scenario}/1`].RunInfo.Stalls, nil, "a record before the stall carries none")
	local after = runs.Stops.Results[`Blink/{scenario}/1`].RunInfo.Stalls
	is(after and #after, 1, "a record after the stall carries it")
	is(after[1].Lib .. " in " .. after[1].Where, "StallTest in InstanceRefs", "which library, and where")
end
is(state("StallTest", "EntitiesMoving20"), "ok", "its pair before the stall")
is(state("StallTest", "InstanceRefs"), "stalled", "the stalled pair")
is(state("StallTest", "ManyEvents"), "not run", "its next scenario")
is(state("StallTest", "LargePayload"), "not run", "its last scenario")
local stops = stalled("StallTest", "InstanceRefs")
is(stops.Recovered, true, "the server recovered")
is(stops.Hook, "DropQueued", "its DropQueued was called")
is(stops.Guard, "PreSimulation", "the guard that tripped")
is(stops.RecoverS >= 0.5 and stops.RecoverS < 3, true, `recovered after Settle, within Recover ({stops.RecoverS} s)`)
is(stops.RecoverLongFrames, 0, "no long frame after the hook")
is(stops.ResumeWith, nil, "no resume line: the libraries after it ran")
is(stops.NotRunLibs, nil, "no library left unrun")
is(runs.Stops.Results["StallTest/ManyEvents/1"].StalledIn, "InstanceRefs", "why it did not run")
is(count("EndedEarly"), 0, "the run did not end early")
is(done().EndedEarly, nil, "Done: a normal end")
is(done().OpenReplies, 0, "Done: no reply bucket left open after the stalled pair")
is(done().LateReplies ~= nil, true, "Done: the late replies counted")
is(done().Stalls and #done().Stalls, 1, "Done: the stall the run went on after")
is(done().Stalls[1].RecoverS, stops.RecoverS, "and how long the server took to recover")
says("stall guard: the server recovered", "the guard's line")
is(
	string.find(runs.Stops.Said, "%-%-stall%-kills%-waits: %d+ server timer") ~= nil,
	true,
	"waits were dropped in the stall"
)
is(
	string.find(runs.Stops.ClientLog, '"Recovered":true', 1, true) ~= nil,
	true,
	"client 1's log holds the stall's record"
)
is(string.find(runs.Stops.ClientLog, '"Type":"Done"', 1, true) ~= nil, true, "and the run's end")
-- Later libraries must match a run without a stall to rule out work left by the
-- abandoned pair.
is(runs.Reference.Code, 0, "Reference: the simulator ran")
for _, scenario in { "EntitiesMoving20", "InstanceRefs", "ManyEvents" } do
	local a, b = runs.Stops.Results[`Blink/{scenario}/1`], runs.Reference.Results[`Blink/{scenario}/1`]
	is(a.Server.Sent, b.Server.Sent, `Blink {scenario}: sent`)
	is(a.Clients[1].Received, b.Clients[1].Received, `Blink {scenario}: received`)
	is(a.Clients[1].Sent, b.Clients[1].Sent, `Blink {scenario}: the client's sends`)
	is(a.Server.Late + a.Server.Other, b.Server.Late + b.Server.Other, `Blink {scenario}: nothing from another pair`)
	is(a.Summary.BytesPerMsg, b.Summary.BytesPerMsg, `Blink {scenario}: bytes per message`)
end

-- A persistent stall must end the batch and print resume instructions.
for _, name in { "Never", "Off" } do
	now = name
	is(runs[name].Code, 0, "the simulator ran")
	is(state("StallTest", "InstanceRefs"), "stalled", "the stalled pair")
	is(state("StallTest", "LargePayload"), "not run", "its last scenario")
	is(state("Blink", "EntitiesMoving20"), "none", "the library after it did not run")
	local info = stalled("StallTest", "InstanceRefs")
	is(
		info.ResumeWith,
		`Config.StartAfter = 'StallTest', Config.Resumes = \{ RunId = '{done().RunId}', Round = 1, After = 'StallTest', `
			.. "Loaded = { 'RemoteEvent', 'StallTest', 'Blink' } }",
		"the resume line, with what it continues"
	)
	is(info.NotRunLibs[1], "Blink", "the library left unrun")
	is(count("EndedEarly") >= 1, true, "an EndedEarly record")
	is(done().EndedEarly, "StallTest stalled the server (frame 0.1 s) in InstanceRefs", "Done: ended early")
	is(done().OpenReplies, 0, "the early Done: its figures, no reply bucket open")
	is(done().LateReplies ~= nil, true, "the early Done: the late replies counted")
	is(done().Stalled.ResumeWith, info.ResumeWith, "Done: the resume line")
	says("The batch ends here: the stalling library keeps running every frame", "the guard's warning")
	says('resume with Config.StartAfter = "StallTest"', "the resume line in the Output")
end
now = "Never"
is(stalled("StallTest", "InstanceRefs").Recovered, false, "it did not recover")
is(stalled("StallTest", "InstanceRefs").Hook, "DropQueued", "though its DropQueued was called")
is(stalled("StallTest", "InstanceRefs").RecoverS >= 1, true, "after the whole Recover window")
says("stall guard: the server did not recover", "the guard says so")
now = "Off"
is(stalled("StallTest", "InstanceRefs").Hook, nil, "Continue = false: no hook")
is(stalled("StallTest", "InstanceRefs").Recovered, nil, "and no wait")
is(string.find(runs.Off.Output, "the run goes on without it", 1, true), nil, "the batch ends at once")

now = "Setup"
is(runs.Setup.Code, 0, "the simulator ran")
local failed = (runs.Setup.ByType.SetupFailed or {})[1] or {}
is(failed.Lib, "StallTest", "a SetupFailed record")
is(
	string.find(tostring(failed.Error), "^stalled the server %(frame [%d%.]+ s%) in its setup$") ~= nil,
	true,
	"its words"
)
is(failed.Stalled.Recovered, true, "the server recovered")
for round = 1, 2 do
	is(state("RemoteEvent", "EntitiesMoving20", round), "ok", `RemoteEvent, round {round}`)
	is(state("StallTest", "EntitiesMoving20", round), "not run", `StallTest, round {round}`)
	is(state("Blink", "EntitiesMoving20", round), "ok", `Blink, round {round}`)
end
is(state("RemoteEvent", "CraftedValues"), "security", "RemoteEvent's security suite")
is(state("StallTest", "CraftedValues"), "not run", "StallTest's security suite")
is(state("Blink", "CraftedValues"), "security", "Blink's security suite")
is(done().EndedEarly, nil, "a normal end")

-- Later libraries must still run their suite after a recoverable security stall.
now = "Security"
is(runs.Security.Code, 0, "the simulator ran")
is(state("StallTest", "CraftedValues"), "security", "its test before the stall")
is(state("StallTest", "MalformedCalls"), "stalled", "the stalled test")
is(state("StallTest", "OversizedCalls"), "not run", "its next test")
is(stalled("StallTest", "MalformedCalls").Pass, "security suite", "the pass")
for _, scenario in { "CraftedValues", "MalformedCalls", "OversizedCalls" } do
	is(state("Blink", scenario), "security", `Blink {scenario}`)
	is(string.find(runs.Security.Results[`Blink/{scenario}/1`].Summary.Note, "skipped", 1, true), nil, "not skipped")
end
is(done().EndedEarly, nil, "a normal end")

-- Cut off PreSimulation on every stalled frame. Heartbeat must detect the stall and
-- time recovery.
now = "Heartbeat"
is(runs.Heartbeat.Code, 0, "the simulator ran")
is(stalled("StallTest", "InstanceRefs").Guard, "Heartbeat", "the guard that tripped")
is(stalled("StallTest", "InstanceRefs").Recovered, true, "the server recovered")
is(state("Blink", "EntitiesMoving20"), "ok", "the library after it")
is(state("Blink", "InstanceRefs"), "ok", "and its next scenario")
is(done().EndedEarly, nil, "a normal end")

-- Trigger two stalls in one run. After StallTest, the script timeout interrupts Warp
-- 1.0.14 packing every frame.
now = "Two"
is(runs.Two.Code, 0, "the simulator ran")
is(state("StallTest", "InstanceRefs"), "stalled", "the first stall")
is(state("Warp10", "EntitiesMoving20"), "ok", "Warp10's pairs before its own")
is(state("Warp10", "InstanceRefs"), "ok", "and the next")
is(state("Warp10", "LargePayload"), "stalled", "the second stall")
local warp = stalled("Warp10", "LargePayload")
is(warp.Recovered, true, "the server recovered from Warp10's")
is(warp.Hook, "DropQueued", "Warp10's DropQueued was called")
is(warp.RecoverLongFrames < 3, true, `and no stall's worth of long frames after it ({warp.RecoverLongFrames})`)
for _, scenario in { "EntitiesMoving20", "InstanceRefs", "LargePayload" } do
	is(state("Blink", scenario), "ok", `Blink {scenario}, after both`)
	is(state("RemoteEvent", scenario, 2), "ok", `RemoteEvent {scenario}, round 2`)
	is(state("StallTest", scenario, 2), "not run", `StallTest {scenario}, round 2`)
	is(state("Warp10", scenario, 2), "not run", `Warp10 {scenario}, round 2`)
	is(state("Blink", scenario, 2), "ok", `Blink {scenario}, round 2`)
end
is(runs.Two.Results["Warp10/LargePayload/2"].StalledIn, "LargePayload", "why Warp10's round 2 did not run")
is(state("StallTest", "CraftedValues"), "not run", "StallTest's security suite")
is(state("Warp10", "CraftedValues"), "not run", "Warp10's security suite")
is(state("Blink", "CraftedValues"), "security", "Blink's security suite")
is(#runs.Two.Results["Blink/LargePayload/1"].RunInfo.Stalls, 2, "a record after both carries both")
is(#done().Stalls, 2, "Done: both stalls")
is(done().EndedEarly, nil, "a normal end")

-- Exclusions by library, scenario ID and group must ignore case and apply in every
-- round and pass.
now = "Exclude"
is(runs.Exclude.Code, 0, "the simulator ran")
for round = 1, 2 do
	is(state("RemoteEvent", "EntitiesMoving20", round), "ok", `RemoteEvent S1, round {round}`)
	is(state("RemoteEvent", "LargePayload", round), "ok", `RemoteEvent S9, round {round}`)
	is(state("Warp10", "EntitiesMoving20", round), "ok", `Warp10 S1, round {round}`)
	is(state("Warp10", "LargePayload", round), "excluded", `Warp10 S9, round {round}`)
	is(state("Blink", "EntitiesMoving20", round), "ok", `Blink S1, round {round}`)
	is(state("Blink", "LargePayload", round), "excluded", `Blink S9, round {round}`)
end
is(state("RemoteEvent", "CraftedValues"), "security", "RemoteEvent's security test")
is(state("Warp10", "CraftedValues"), "excluded", "Warp10's, by group")
is(state("Blink", "CraftedValues"), "security", "Blink's")
local left = runs.Exclude.Results["Warp10/LargePayload/1"]
is(left.Supported, false, "an excluded pair has no measurement")
is(left.Summary, nil, "and no summary")
is(left.Validation, nil, "nor a preflight")
is(count("Result"), 15, "every pair has its record")
says("unknown library 'Nope' in Config.Exclude", "an unknown library is warned about")
is(done().EndedEarly, nil, "a normal end")

now = "Load"
is(runs.Load.Code, 0, "the simulator ran")
says("[Bench] loading 2 / 4: StallTest", "the start log names each entry as it loads")
local loadFailed = (runs.Load.ByType.SetupFailed or {})[1] or {}
is(loadFailed.Lib, "StallTest", "SetupFailed: the entry being set up")
is(loadFailed.Error, "stalled the server (frame 0.4 s) in its load before the first pair", "SetupFailed: why")
is(loadFailed.Stalled.Outside, "its load before the first pair", "SetupFailed: where")
is(count("Result"), 0, "no pair ran")
is(
	done().EndedEarly,
	"StallTest stalled the server (frame 0.4 s) in its load before the first pair",
	"Done: ended early"
)
is(#done().Stalled.NotRunLibs, 3, "Done: every entry not run")
is(done().OpenReplies, 0, "Done: no reply bucket open")
now = "Call"
is(runs.Call.Code, 0, "the simulator ran")
is(count("CallProbe"), 0, "the call probe did not end")
is(count("Result"), 0, "no pair ran")
is(count("SetupFailed"), 0, "no entry charged")
is(done().EndedEarly, "the server stalled (frame 0.4 s) in the call probe before the first pair", "Done: ended early")
is(done().Stalled.Outside, "the call probe before the first pair", "Done: where")
is(#done().Stalled.NotRunLibs, 2, "Done: every entry not run")
now = "Label"
is(runs.Label.Code, 0, "the simulator ran")
is(state("RemoteEvent", "EntitiesMoving20"), "ok", "RemoteEvent S1, before the probe")
is(state("StallTest", "EntitiesMoving20"), "ok", "StallTest S1, before the probe")
is(count("LabelProbe"), 0, "the label probe did not end")
is(count("SetupFailed"), 0, "no entry charged")
is(done().EndedEarly, "the server stalled (frame 0.4 s) in the label probe after the last turn", "Done: ended early")
is(done().Stalled.Outside, "the label probe after the last turn", "Done: where")
is(#done().Stalled.NotRunLibs, 0, "Done: every turn ran")

pcall(fs.removeDir, root)
print(`test_stall_sim: {tests} checks passed`)
