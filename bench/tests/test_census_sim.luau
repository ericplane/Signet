-- Checks the frame callback census with the entire field loaded.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local out = `{TMP}/signet-test-census-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)

local SETTINGS = {
	'Libraries="All"',
	"LoadAll=true",
	"Repeat=2",
	'LaterRounds={"EntitiesMoving20","EntitiesMoving60","Booleans","SmallEvents","SmallEventsStress","Burst"}',
	"RelaxLimits=true",
	"Duration=1",
	"Baseline=0.5",
	"Quiet=0.5",
	"Warmup=0.5",
	"Gap=0.2",
	"Drain=0.5",
	"SetupSettle=0.2",
	"KeyedJoinAt=0.5",
	"MaxSimSeconds=20000",
	"Remeasure=nil",
}
local argv = { "run", "bench/tools/sim/sim.luau", place, "--engine-order", "live", "--clock", "steps" }
for _, a in { "--scenarios", "Core,MixedBroadcast60,Workloads,StateSync", "--trace-frames", "--quiet", "--out", out } do
	table.insert(argv, a)
end
for _, s in SETTINGS do
	table.insert(argv, "--set")
	table.insert(argv, s)
end
local started = os.clock()
local result = process.exec(Tools.Path("lune"), argv)
local said = result.stdout .. result.stderr
assert(result.ok and fs.isFile(`{out}/sim_frames.json`), `the simulator failed:\n{string.sub(said, -2000)}`)
local census = serde.decode("json", fs.readFile(`{out}/sim_frames.json`))
pcall(fs.removeDir, out)

local tests = 0
local failures = {}
local function check(ok: boolean, what: string)
	tests += 1
	if not ok then
		table.insert(failures, what)
	end
end
check(string.find(said, " 0 script errors", 1, true) ~= nil, "script errors in the pass")

-- Each census row identifies one entry, realm, phase and signal.
type Row =
	{ Made: number, Live: number, Inside: number, Outside: number, InOther: number, Others: { [string]: boolean } }
local rows: { [string]: Row } = {}
local entries: { [string]: boolean } = {}
for _, c in census.Connections do
	if c.Owner == "marker" then
		continue
	end
	local realm = if c.World == "S" then "server" else "client"
	local phase = if c.Owner ~= "harness"
			and c.PhaseLib
			and c.PhaseLib ~= c.Owner
		then `{c.Phase} ({c.PhaseLib}'s)`
		else c.Phase
	local key = `{c.Owner} | {realm} | {phase} | {c.Signal}`
	local row = rows[key] or { Made = 0, Live = 0, Inside = 0, Outside = 0, InOther = 0, Others = {} }
	rows[key] = row
	row.Made += c.Made
	row.Live += c.Live
	row.Inside += c.Inside
	row.Outside += c.Outside
	row.InOther += c.InOther
	for lib in c.InOtherLibs do
		row.Others[lib] = true
	end
	if c.Owner ~= "harness" then
		entries[c.Owner] = true
		check(c.Outside == 0, `{key}: {c.Outside} calls in its own windows outside its zones`)
	end
	check(c.InOther == 0, `{key}: {c.InOther} calls in another entry's zone`)
end
local keys = {}
for key in rows do
	table.insert(keys, key)
end
table.sort(keys)
print(
	"entry | realm | made in | signal | made | live at the end | calls in its own zones | outside them | in another's zone"
)
for _, key in keys do
	local r = rows[key]
	local others = {}
	for lib in r.Others do
		table.insert(others, lib)
	end
	table.sort(others)
	local whose = if #others > 0 then ` ({table.concat(others, ", ")})` else ""
	print(`{key} | {r.Made} | {r.Live} | {r.Inside} | {r.Outside} | {r.InOther}{whose}`)
end
print("")
print("waking without a connection: entry | realm | call | calls in its own sampled windows | in others'")
table.sort(census.Wakers, function(a, b)
	return `{a.Owner}{a.World}{a.Kind}` < `{b.Owner}{b.World}{b.Kind}`
end)
for _, w in census.Wakers do
	print(`{w.Owner} | {if w.World == "S" then "server" else "client"} | {w.Kind} | {w.Own} | {w.Other}`)
end
local count = 0
for _ in entries do
	count += 1
end
check(count >= 18, `{count} entries made frame connections`)
print("")
print(`census: {count} entries with frame connections, {#keys} rows, {math.floor(os.clock() - started)} s`)
assert(#failures == 0, `{#failures} failed:\n{table.concat(failures, "\n")}`)
print(`test_census_sim: {tests} checks passed`)
