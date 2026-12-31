-- Check ByScenario order and a stall in the last scenario. Resuming must measure every
-- outstanding pair exactly once.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local root = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-byscenario-{os.time()}-{math.random(1e6)}`
fs.writeDir(root)

local LIBS = { "RemoteEvent", "StallTest", "Blink" }
local BASE = {
	"--libs",
	table.concat(LIBS, ","),
	"--set",
	"Remeasure=nil",
	"--set",
	'LaterRounds={"SmallEvents","EntitiesMoving20"}',
	"--set",
	"ByScenario=true",
}
local PLAN =
	{ "--scenarios", "EntitiesMoving20,LargePayload,MixedStrings,SmallEvents,EntitiesStatic", "--set", "Repeat=2" }
local NONE = 'StallTest={Scenario="None",Seconds=0.35}'

local function run(name: string, ...: { string }): any
	local out = `{root}/{name}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--clock", "steps", "--quiet", "--out", out }
	for _, extra in { BASE, ... } do
		table.move(extra, 1, #extra, #argv + 1, argv)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	assert(result.ok, `{name}: the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
	local r = { Results = {}, Output = fs.readFile(`{out}/sim_output.txt`) }
	for line in string.gmatch(fs.readFile(`{out}/sim_bench_lines.txt`), "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local rec = if json then serde.decode("json", json) else nil
		if rec and rec.Type == "Result" then
			table.insert(r.Results, rec)
		elseif rec then
			r[rec.Type] = rec
		end
	end
	return r
end

local function together(jobs: { [any]: () -> any }): { [any]: any }
	local out, left = {}, 0
	for name, job in jobs do
		left += 1
		task.spawn(function()
			out[name] = job()
			left -= 1
		end)
	end
	while left > 0 do
		task.wait(0.05)
	end
	return out
end

local function sets(line: string): { string }
	local out = {}
	for part in string.gmatch(string.gsub(string.gsub(line, "'", '"'), ", Config%.", "\0Config.") .. "\0", "([^%z]+)%z") do
		local k, v = string.match(part, "^Config%.([%w_]+) = (.+)$")
		assert(k, `a key of the resume line: {part}`)
		table.insert(out, "--set")
		table.insert(out, `{k}={v}`)
	end
	return out
end

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local function order(r: any): string
	local out = {}
	for _, rec in r.Results do
		table.insert(out, `{rec.Round}{string.sub(rec.Lib, 1, 1)}:{rec.Scenario}`)
	end
	return table.concat(out, " ")
end

local first = together({
	Plain = function()
		return run("Plain", PLAN, { "--set", NONE })
	end,
	Last = function()
		return run("Last", PLAN, {
			"--set",
			"Stall={Frame=0.25,Hold=1,Frames=3,Continue=true,Settle=0.5,Recover=3}",
			"--set",
			'StallTest={Scenario="LargePayload",Seconds=0.35,Recovers=true}',
		})
	end,
	Early = function()
		return run("Early", PLAN, {
			"--set",
			"Stall={Frame=0.25,Hold=1,Frames=3,Continue=false}",
			"--set",
			'StallTest={Scenario="EntitiesMoving20",Seconds=0.35}',
		})
	end,
})

local all = run(
	"All",
	{ "--scenarios", "SmallEvents,LargePayload", "--set", "Repeat=2", "--set", "LaterRounds=nil", "--set", NONE }
)
is(#all.Results, 12, "nil LaterRounds includes LargePayload in both rounds")
is(
	order(all),
	"1R:SmallEvents 1S:SmallEvents 1B:SmallEvents 2B:SmallEvents 2S:SmallEvents 2R:SmallEvents "
		.. "1R:LargePayload 1S:LargePayload 1B:LargePayload 2B:LargePayload 2S:LargePayload 2R:LargePayload",
	"LargePayload always last"
)
local repeated =
	run("Repeated", PLAN, { "--set", 'LaterRounds={"SmallEvents","SmallEvents","EntitiesMoving20"}', "--set", NONE })
is(order(repeated), order(first.Plain), "repeated IDs schedule one turn")

local want = {}
for _, lib in { "R", "S", "B" } do
	table.insert(want, `1{lib}:MixedStrings 1{lib}:EntitiesStatic`)
end
for round, libs in { { "R", "S", "B" }, { "B", "S", "R" } } do
	for _, scen in { "SmallEvents", "EntitiesMoving20" } do -- LaterRounds order
		for _, lib in libs do
			table.insert(want, `{round}{lib}:{scen}`)
		end
	end
end
table.insert(want, "1R:LargePayload 1S:LargePayload 1B:LargePayload")
is(order(first.Plain), table.concat(want, " "), "the order of the pairs")
is(first.Plain.Done.EndedEarly, nil, "a normal end")

-- A stall in LargePayload must leave the library's other results intact.
for _, rec in first.Last.Results do
	if rec.Lib == "StallTest" then
		is(rec.Stalled ~= nil, rec.Scenario == "LargePayload", `StallTest {rec.Scenario}, round {rec.Round}: stalled`)
		is(rec.NotRun, nil, `StallTest {rec.Scenario}, round {rec.Round}: ran`)
	end
end
is(#first.Last.Results, #first.Plain.Results, "every pair has its result")

local stalled = first.Early.Done.Stalled
is(stalled ~= nil, true, "ended by the stall")
is(stalled.NotRunRounds, nil, "its parts are named, not whole rounds")
is(#stalled.ResumeParts, 2, "round 2's scenarios, and LargePayload of round 1")
is(
	string.find(
		first.Early.Output,
		"not run in this batch: Blink; SmallEvents, EntitiesMoving20 of every library in round 2; "
			.. "LargePayload of every library in round 1",
		1,
		true
	) ~= nil,
	true,
	"the log names what did not run"
)
local lines = table.clone(stalled.ResumeParts)
table.insert(lines, stalled.ResumeWith)
local jobs = {}
for i, line in lines do
	jobs[i] = function()
		return run(`Resume{i}`, { "--set", "Rounds=2", "--set", NONE }, sets(line))
	end
end
local seen: { [string]: number } = {}
local function count(r: any)
	for _, rec in r.Results do
		local from = (r.Run.Resumes or { Round = 1 }).Round
		local key = `{from + rec.Round - 1}{rec.Lib}:{rec.Scenario}`
		seen[key] = (seen[key] or 0) + 1
	end
end
count(first.Early)
for i, r in together(jobs) do
	is(r.Run.Resumes and r.Run.Resumes.RunId, first.Early.Run.RunInfo.RunId, `resume {i}: the run it continues`)
	if r.Run.Resumes.Round == 2 then
		is(r.Results[1].Lib, "Blink", "round 2 resumed runs backwards")
	end
	count(r)
end
local planned = 0
for _, rec in first.Plain.Results do
	planned += 1
	is(seen[`{rec.Round}{rec.Lib}:{rec.Scenario}`], 1, `{rec.Lib} {rec.Scenario}, round {rec.Round}: once in all`)
end
local total = 0
for _, n in seen do
	total += n
end
is(total, planned, "and nothing else")

pcall(fs.removeDir, root)
print(`test_byscenario_sim: {tests} checks passed`)
