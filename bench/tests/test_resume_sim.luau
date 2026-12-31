-- Checks that resuming after a stall continues the correct round with the original
-- library load.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local root = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-resume-{os.time()}-{math.random(1e6)}`
fs.writeDir(root)

local LIBS = { "RemoteEvent", "StallTest", "Blink" }
local BASE = {
	"--libs",
	table.concat(LIBS, ","),
	"--scenarios",
	"EntitiesMoving20,InstanceRefs,CraftedValues",
	"--set",
	"Stall={Frame=0.25,Hold=1,Frames=3,Continue=false}",
	"--set",
	'StallTest={Scenario="InstanceRefs",Seconds=0.35}',
}

local function run(name: string, extra: { string }, base: { string }?): any
	local out = `{root}/{name}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--clock", "steps", "--quiet", "--out", out }
	table.move(base or BASE, 1, #(base or BASE), #argv + 1, argv)
	table.move(extra, 1, #extra, #argv + 1, argv)
	local result = process.exec(Tools.Path("lune"), argv)
	assert(result.ok, `{name}: the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
	local r = { ByType = {} }
	for line in string.gmatch(fs.readFile(`{out}/sim_bench_lines.txt`), "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local rec = if json then serde.decode("json", json) else nil
		if rec then
			r.ByType[rec.Type] = r.ByType[rec.Type] or {}
			table.insert(r.ByType[rec.Type], rec)
		end
	end
	return r
end

local function sets(line: string): { string }
	local out = {}
	for part in string.gmatch(string.gsub(line, ", Config%.", "\0Config.") .. "\0", "([^%z]+)%z") do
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
local function one(r: any, kind: string): any
	return (r.ByType[kind] or {})[1] or {}
end

local A, C, D, E
local ROUNDS = { "--libs", "RemoteEvent", "--scenarios", "MixedStrings" }
local running = 4
task.spawn(function()
	A = run("A", {})
	running -= 1
end)
task.spawn(function()
	C = run("C", { "--set", 'Resumes={RunId="the-main-run",Round=2,Loaded={"RemoteEvent","StallTest","Blink"}}' })
	running -= 1
end)
task.spawn(function()
	D = run("D", { "--set", "Rounds=2" }, ROUNDS)
	running -= 1
end)
task.spawn(function()
	E = run("E", { "--set", 'Resumes={RunId="the-main-run",Round=2}' }, ROUNDS)
	running -= 1
end)
while running > 0 do
	task.wait(0.05)
end

local stalled = one(A, "Done").Stalled
is(stalled ~= nil, true, "A: ended by the stall")
local runA = one(A, "Run")
is(runA.Resumes, nil, "A: a run of its own")
local function printed(text: string): string
	return (string.gsub(text, "'", '"'))
end
local line = printed(stalled.ResumeWith)
local loaded = '{ "RemoteEvent", "StallTest", "Blink" }'
is(
	line,
	`Config.StartAfter = "StallTest", Config.Resumes = \{ RunId = "{runA.RunId}", Round = 1, After = "StallTest", `
		.. `Loaded = {loaded} }`,
	"A: the resume line"
)
is(
	printed(stalled.ResumeSecurity),
	'Config.Libraries = { "RemoteEvent", "StallTest" }, Config.Scenarios = { "CraftedValues" }, Config.Resumes = '
		.. `\{ RunId = "{runA.RunId}", Round = 1, Pass = "security suite", Loaded = {loaded} }`,
	"A: the security line"
)

local B = run("B", sets(line))
local runB = one(B, "Run")
is(runB.Resumes and runB.Resumes.RunId, runA.RunId, "B: the run it continues")
is(runB.Resumes and runB.Resumes.Round, 1, "B: the round it finishes")
local setups = {}
for _, s in B.ByType.Setup or {} do
	setups[s.Lib] = s
end
for _, lib in LIBS do
	is(setups[lib] ~= nil and setups[lib].Loaded, "first", `B: {lib} loaded before the first pair, as in A`)
end
is(setups.RemoteEvent.Ballast, true, "B: RemoteEvent loaded, not measured")
is(setups.StallTest.Ballast, true, "B: StallTest loaded, not measured")
is(setups.Blink.Ballast, nil, "B: Blink measured")
local results = B.ByType.Result or {}
is(#results, 3, "B: Blink's three pairs")
for _, rec in results do
	is(rec.Lib, "Blink", "B: only the libraries after the stalled one")
	is(rec.RunInfo.Resumes.RunId, runA.RunId, `B: {rec.Scenario}'s record carries the run it continues`)
	is(rec.RunInfo.Resumes.Round, 1, `B: and the round`)
end
is(one(B, "Done").EndedEarly, nil, "B: a normal end")

-- A stall while resuming round two must keep the original run and round. List the
-- remaining libraries forwards so reversal restores the right order.
local lineC = printed(one(C, "Done").Stalled.ResumeWith)
is(
	lineC,
	'Config.Libraries = { "RemoteEvent" }, Config.Resumes = { RunId = "the-main-run", Round = 2, '
		.. 'Loaded = { "RemoteEvent", "StallTest", "Blink" } }',
	"C: its line continues the main run's round 2"
)
is(one(C, "Result").Lib, "Blink", "C: round 2 backwards, Blink first")
is(one(C, "Run").Resumes.Round, 2, "C: the Run record's round")

local function figures(r: any): string
	return `{r.Summary.BytesPerMsg} / {r.Summary.BytesPerMsgUp}`
end
local rounds = {}
for _, rec in D.ByType.Result or {} do
	rounds[rec.Round] = rec
end
is(rounds[1] ~= nil and rounds[2] ~= nil, true, "D: two rounds")
is(rounds[2].Summary.BytesPerMsg ~= rounds[1].Summary.BytesPerMsg, true, "D: round 2's server values its own")
is(rounds[2].Summary.BytesPerMsgUp ~= rounds[1].Summary.BytesPerMsgUp, true, "D: round 2's client values its own")
local resumed = (E.ByType.Result or {})[1]
is(resumed ~= nil and figures(resumed), figures(rounds[2]), "E: round 2's figures, as in D")

pcall(fs.removeDir, root)
print(`test_resume_sim: {tests} checks passed`)
