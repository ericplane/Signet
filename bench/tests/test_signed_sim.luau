-- Exercises Signet's signed profile and the call-probe variants in the simulator.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")
local Version = require("../../src/Version")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-signed-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)
local argv = { "run", "bench/tools/sim/sim.luau", place, "--engine-order", "live", "--libs", "Signet,SignetSigned" }
for _, a in
	{
		"--scenarios",
		"EntitiesMoving20,Booleans,SmallEvents",
		"--set",
		"Duration=2",
		"--set",
		"Baseline=1",
		"--set",
		"Quiet=1",
		"--set",
		"CallProbe=1",
		"--out",
		out,
		"--quiet",
	}
do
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

assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)
tests += 1
local setups, results, probe = {}, {}, nil
for _, r in records do
	if r.Type == "Setup" then
		setups[r.Lib] = r
	elseif r.Type == "Result" then
		results[`{r.Lib}/{r.Scenario}`] = r
	elseif r.Type == "CallProbe" then
		probe = r
	end
end

is(setups.Signet.Kernel, "Blake3", "Signet signs with the BLAKE3 kernel in the simulator")
is(setups.SignetSigned.Kernel, "Blake3", "so does the signed entry's copy")
is(setups.Signet.Version, `{Version.Package} Integrity`, "the Signet entry names its package's version")
is(setups.SignetSigned.Version, `{Version.Package} Integrity signed S2C`, "so does the signed entry's copy")
is(string.find(setups.SignetSigned.Notes, "ServerToClient", 1, true) ~= nil, true, "its notes say what it is")
is(string.find(setups.Signet.Notes, "ServerToClient", 1, true), nil, "the Signet entry's do not")
is(
	string.find(setups.Signet.Notes, "server-to-client frames unsigned (the default", 1, true) ~= nil,
	true,
	"the Signet entry's notes say it runs the default"
)

-- Divide lane bytes per second by frames per second on the same peer.
local function perFrame(frames: any, lane: string, dir: string): number
	local n = frames[lane .. dir]
	assert(type(n) == "number" and n > 0, `{lane}{dir} frames: {n}`)
	return frames[`{lane}Bytes{dir}`] / n
end
local function near(a: number, b: number, what: string)
	if math.abs(a - b) > 0.05 then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end
for _, scenario in { "EntitiesMoving20", "Booleans" } do
	local default, signed = results[`Signet/{scenario}`], results[`SignetSigned/{scenario}`]
	local d, s = perFrame(default.Server.LibFrames, "B", "Out"), perFrame(signed.Server.LibFrames, "B", "Out")
	near(s - d, 5, `{scenario}: a signed broadcast frame is 5 bytes longer (a sequence number and a tag)`)
	near(
		perFrame(signed.Clients[1].LibFrames, "B", "In"),
		s,
		`{scenario}: the client reads the signed frames the server sent`
	)
end
local default, signed = results["Signet/SmallEvents"], results["SignetSigned/SmallEvents"]
near(
	perFrame(signed.Clients[1].LibFrames, "R", "Out"),
	perFrame(default.Clients[1].LibFrames, "R", "Out"),
	"SmallEvents: client-to-server frames are signed in both, as long as the Signet entry's"
)
near(signed.Summary.BytesPerMsg, default.Summary.BytesPerMsg, "SmallEvents: the same bytes per message")

assert(probe, "a CallProbe record")
tests += 1
local client = select(2, next(probe.Clients))
for realm, variants in { server = probe.Server, client = client } do
	for _, name in { "Hash2048", "Hash147", "Hash73", "Sign147", "Sign2048", "Defer" } do
		local v = variants[name]
		is(v.Absent, nil, `{realm} {name}: the simulator has a BLAKE3 hash to time`)
		is(v.Call.N, 20, `{realm} {name}: timed 20 times (20 a second, 1 s)`)
	end
	is(variants.Defer.Xpcall.N, 20, `{realm} Defer: the xpcall alone too`)
	is(variants.Hash73.Make.N, 20, `{realm} Hash73: the buffer timed apart`)
end

print(`test_signed_sim: {tests} checks passed`)
