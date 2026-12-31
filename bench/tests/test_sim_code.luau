-- Checks how the simulator compiles scripts and resolves globals in live code mode.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local LIBS = { "RemoteEvent", "Zap" }

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local function run(live: boolean)
	local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-sim-code-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv =
		{ "run", "bench/tools/sim/sim.luau", place, "--engine-order", "live", "--libs", table.concat(LIBS, ",") }
	for _, a in { "--scenarios", "SmallEvents", "--set", "Duration=1", "--set", "Baseline=1", "--set", "Quiet=1" } do
		table.insert(argv, a)
	end
	if live then
		table.insert(argv, "--code")
		table.insert(argv, "live")
	end
	for _, a in { "--clock", "steps", "--out", out, "--quiet" } do
		table.insert(argv, a)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	local said = result.stdout .. result.stderr
	local records = {}
	local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
	for line in string.gmatch(lines, "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		if json then
			table.insert(records, serde.decode("json", json))
		end
	end
	pcall(fs.removeDir, out)
	return said, records
end

local function pairsOf(records: { any }): { [string]: any }
	local out = {}
	for _, r in records do
		if r.Type == "Result" then
			out[r.Lib] = r
		end
	end
	return out
end

local plainSaid, plainRecords = run(false)
local liveSaid, liveRecords = run(true)
is(string.find(plainSaid, "--code live", 1, true), nil, "without the option the simulator says nothing of it")
local scripts, native, kept = string.match(
	liveSaid,
	"%-%-code live: (%d+) scripts compiled as a live game's %((%d+) with native code, on the server%), (%d+) kept"
)
assert(scripts, `the simulator's --code live line is missing:\n{string.sub(liveSaid, -2000)}`)
tests += 1
assert(tonumber(scripts) :: number >= 100, `the harness and two libraries are over 100 scripts: {scripts}`)
tests += 1
assert(tonumber(native) :: number >= 1, `Zap's generated server module asks for native code: {native}`)
tests += 1
is(tonumber(kept), 0, "no script kept its environment")
for _, said in { plainSaid, liveSaid } do
	assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)
	assert(not string.find(said, "the orchestrator did not finish", 1, true), "the orchestrator finished")
	tests += 2
end

local plain, live = pairsOf(plainRecords), pairsOf(liveRecords)
for _, lib in LIBS do
	local a, b = plain[lib], live[lib]
	assert(a and b, `{lib}: a Result both ways`)
	tests += 1
	is(b.Summary.Invalid, false, `{lib}: the payload check passed`)
	is(b.Summary.LossPct, 0, `{lib}: nothing lost`)
	is(b.Server.ReceivedSmall, a.Server.ReceivedSmall, `{lib}: the server received what it did without the option`)
	assert(b.Server.ReceivedSmall > 0, `{lib}: and that is more than nothing`)
	assert(type(b.Summary.SendUs) == "number" and b.Summary.SendUs > 0, `{lib}: the client's send calls were timed`)
	tests += 2
end
for _, r in liveRecords do
	if r.Type == "SpanProbe" then
		is(r.Server.BracketComplete, true, "the server's bracket calibrated complete under --code live")
		for _, client in r.Clients do
			is(client.BracketComplete, true, "and a client's")
		end
	end
end

print(`test_sim_code: {tests} checks passed`)
