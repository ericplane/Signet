-- Checks that a preset selected on the simulator command line takes effect when Config
-- loads, and that LiveShort plays its rounds in order with the leaderboard on screen.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local SIM = process.args[2] or "bench/tools/sim/sim.luau"
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local function run(preset: string, libs: string, scenarios: string, extra: { string }): ({ any }, any)
	local out = `{TMP}/signet-test-preset-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", SIM, place, "--clock", "steps", "--libs", libs }
	for _, a in { "--scenarios", scenarios, "--set", `Preset="{preset}"`, "--set", "Duration=1" } do
		table.insert(argv, a)
	end
	for _, a in extra do
		table.insert(argv, a)
	end
	for _, a in { "--quiet", "--out", out } do
		table.insert(argv, a)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	local said = result.stdout .. result.stderr
	assert(result.ok, `the simulator failed:\n{string.sub(said, -2000)}`)
	assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)
	local printed = fs.readFile(`{out}/sim_bench_lines.txt`)
	pcall(fs.removeDir, out)
	local results, runRec = {}, nil
	for line in string.gmatch(printed, "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local r = if json then serde.decode("json", json) else nil
		if r and r.Type == "Result" then
			table.insert(results, r)
		elseif r and r.Type == "Run" then
			runRec = r
		end
	end
	assert(runRec, "no Run record")
	return results, runRec
end

local results, runRec = run("LiveAll", "RemoteEvent", "SmallEvents", {})
local cfg = runRec.Config
is(cfg.Preset, "LiveAll", "the preset named")
is(cfg.Repeat, 2, "the preset's rounds")
is(cfg.Baseline, 2, "the preset's Baseline, not the simulator's 0.2")
is(cfg.Quiet, 3, "the preset's Quiet")
is(type(cfg.Remeasure), "table", "the preset's Remeasure")
is(cfg.Duration, 1, "the window --set names")
is(cfg.RelaxLimits, true, "the preset's limits")
local rounds = {}
for _, r in results do
	if r.Lib == "RemoteEvent" and r.Scenario == "SmallEvents" and r.Direction ~= "Attack" then
		rounds[r.Round] = true
	end
end
is(rounds[1] and rounds[2], true, "SmallEvents in both rounds")

local _, again = run("LiveAll", "RemoteEvent", "SmallEvents", { "--set", "Rounds=3" })
is(again.Config.Repeat, 3, "Rounds over the preset")

-- Loading the field as ballast would take minutes. test_loadall_sim covers it.
local short, shortRec = run("LiveShort", "RemoteEvent,Courier,Signet", "EntitiesMoving20,Booleans,LargePayload", {
	"--set",
	"Ballast=nil",
	"--set",
	"ShowGui=true",
})
is(shortRec.Config.ShowGui, true, "LiveShort: the leaderboard on screen")
local plan = {}
for _, r in short do
	table.insert(plan, `{r.Round} {r.Lib} {r.Scenario}`)
end
is(
	table.concat(plan, ", "),
	table.concat({
		"1 RemoteEvent EntitiesMoving20",
		"1 RemoteEvent Booleans",
		"1 RemoteEvent LargePayload",
		"1 Courier EntitiesMoving20",
		"1 Courier Booleans",
		"1 Courier LargePayload",
		"1 Signet EntitiesMoving20",
		"1 Signet Booleans",
		"1 Signet LargePayload",
		"2 Signet EntitiesMoving20",
		"2 Signet Booleans",
		"2 Courier EntitiesMoving20",
		"2 Courier Booleans",
		"2 RemoteEvent EntitiesMoving20",
		"2 RemoteEvent Booleans",
	}, ", "),
	"LiveShort: round 2 backwards, without LargePayload"
)

print(`test_preset_sim: {tests} checks passed`)
