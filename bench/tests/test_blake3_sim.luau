-- Compare SignetBlake3 and Signet in S3 and its stress case. Repeat S3 on a server
-- where the Blake3 self-test fails.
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

-- Select both entries by name with --libs and collect the records and Output.
local function simulate(scenarios: string, extra: { string }?): ({ any }, string)
	local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-blake3-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--engine-order", "live", "--libs", "Signet,SignetBlake3" }
	for _, a in
		{
			"--scenarios",
			scenarios,
			"--set",
			"Duration=2",
			"--set",
			"Baseline=1",
			"--set",
			"Quiet=1",
			"--out",
			out,
			"--quiet",
		}
	do
		table.insert(argv, a)
	end
	table.move(extra or {}, 1, #(extra or {}), #argv + 1, argv)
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
	assert(result.ok, `the simulator failed (exit {result.code}):\n{string.sub(said, -2000)}`)
	tests += 1
	return records, said
end

local records, said = simulate("SmallEvents,SmallEventsStress")
assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)
tests += 1
local setups, results = {}, {}
for _, r in records do
	if r.Type == "Setup" then
		setups[r.Lib] = r
	elseif r.Type == "Result" then
		results[`{r.Lib}/{r.Scenario}`] = r
	end
end

local setUp = {}
for name in setups do
	table.insert(setUp, name)
end
table.sort(setUp)
is(table.concat(setUp, ","), "ColdStart,Signet,SignetBlake3", "the two entries named and the do-nothing one")
is(setups.Signet.Kernel, "Blake3", "Signet runs the hybrid suite")
is(setups.SignetBlake3.Kernel, "Blake3All", "SignetBlake3's copy tags every frame with Blake3")
is(setups.SignetBlake3.Version, `{Version.Package} Integrity Blake3 MAC`, "its Version")
is(
	string.find(setups.SignetBlake3.Notes, "Every signed frame takes the Blake3 tag", 1, true) ~= nil,
	true,
	"its notes say what it is"
)
is(string.find(setups.Signet.Notes, "Profile.Mac", 1, true), nil, "the Signet entry's do not")

-- Divide the lane's bytes per second by frames per second on the same peer.
local function perFrame(frames: any, lane: string, dir: string): number
	local n = frames[lane .. dir]
	assert(type(n) == "number" and n > 0, `{lane}{dir} frames: {n}`)
	return frames[`{lane}Bytes{dir}`] / n
end
for _, scenario in { "SmallEvents", "SmallEventsStress" } do
	local default, blake3 = results[`Signet/{scenario}`], results[`SignetBlake3/{scenario}`]
	assert(default and blake3, `{scenario}: both entries have a result`)
	is(blake3.Summary.LossPct, 0, `{scenario}: SignetBlake3 loses nothing`)
	is(type(blake3.Summary.BytesPerMsg) == "number" and blake3.Summary.BytesPerMsg > 0, true, `{scenario}: it sends`)
	is(
		math.abs(blake3.Summary.BytesPerMsg - default.Summary.BytesPerMsg) < 0.05,
		true,
		`{scenario}: the same bytes per message (the tag has the same size)`
	)
	is(
		math.abs(perFrame(blake3.Clients[1].LibFrames, "R", "Out") - perFrame(default.Clients[1].LibFrames, "R", "Out"))
			< 0.05,
		true,
		`{scenario}: client-to-server frames the same length`
	)
end

-- Signet can fall back to Poly1305. SignetBlake3 must explain the failure at setup and
-- measure nothing.
do
	local faulted, faultSaid = simulate("SmallEvents", { "--fault-blake3" })
	local setup, failed, measured = {}, nil, {}
	for _, r in faulted do
		if r.Type == "Setup" then
			setup[r.Lib] = r
		elseif r.Type == "SetupFailed" and r.Lib == "SignetBlake3" then
			failed = r
		elseif r.Type == "Result" then
			measured[r.Lib] = true
		end
	end
	assert(setup.Signet, `--fault-blake3: the Signet entry set up\n{string.sub(faultSaid, -2000)}`)
	is(setup.Signet.Kernel, "Poly1305", "--fault-blake3: the Signet entry runs Poly1305")
	is(measured.Signet, true, "--fault-blake3: the Signet entry measured")
	assert(failed, `--fault-blake3: SignetBlake3's setup failed\n{string.sub(faultSaid, -2000)}`)
	is(failed.Side, "Server", "--fault-blake3: on the server")
	is(
		string.find(failed.Error, "runs the Poly1305 MAC suite, not Blake3All", 1, true) ~= nil,
		true,
		`--fault-blake3: the reason ({failed.Error})`
	)
	is(measured.SignetBlake3, nil, "--fault-blake3: SignetBlake3 measured nothing")
end

print(`test_blake3_sim: {tests} checks passed`)
