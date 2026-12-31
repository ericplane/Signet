-- Checks that each library receives identical payloads for a round and scenario across
-- different run orders.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local ENTRIES = { "RemoteEvent", "NetRay" }
-- Move RemoteEvent from first to third and NetRay from second to first.
local ORDERS = { "RemoteEvent,NetRay", "NetRay,Zap,RemoteEvent" }
local SCENARIOS = { "MixedStrings", "EntitiesMoving20", "LargePayload", "InstanceRefs", "Booleans", "SmallEvents" }

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

-- Record fires by peer, scenario and phase along with scenario results and first send
-- sizes.
local function run(libs: string): ({ [string]: string }, { [string]: string }, { [string]: string })
	local out = `{TMP}/signet-test-payloads-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--libs", libs }
	for _, a in { "--scenarios", table.concat(SCENARIOS, ","), "--trace-sends", "--quiet", "--out", out } do
		table.insert(argv, a)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	assert(result.ok, `the simulator failed ({libs}):\n{string.sub(result.stdout .. result.stderr, -2000)}`)
	local fires, first = {}, {}
	for _, side in { "Server", "Client" } do
		local file = if side == "Server" then "sim_sends.json" else "sim_client_sends.json"
		for _, row in serde.decode("json", fs.readFile(`{out}/{file}`)) do
			if table.find(ENTRIES, row.Lib) and row.Phase ~= "setup" then
				local key = `{row.Lib} {side} {row.Scenario} {row.Phase} {row.Class}`
				fires[key] = `{row.Calls} calls, {row.Copies} copies, {row.Bytes} B`
				first[key] = table.concat(row.First, " ")
			end
			-- Only the next entry's preflight may overlap the previous Pair
			-- announcement.
			if row.Phase ~= "setup" and row.Phase ~= "preflight" then
				is(row.Pair, row.Lib, `{libs}: {row.Lib}'s {side} fires in {row.Scenario} {row.Phase}, in the pair of`)
			end
		end
	end
	local printed = fs.readFile(`{out}/sim_bench_lines.txt`)
	pcall(fs.removeDir, out)
	local figures = {}
	for line in string.gmatch(printed, "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local r = if json then serde.decode("json", json) else nil
		if r and r.Type == "Result" and table.find(ENTRIES, r.Lib) then
			figures[`{r.Lib} {r.Scenario}`] = `{r.Summary.BytesPerMsg} / {r.Summary.BytesPerMsgUp}`
		end
	end
	return fires, figures, first
end

local aFires, aFigures, aFirst = run(ORDERS[1])
local bFires, bFigures = run(ORDERS[2])
for _, lib in ENTRIES do
	for _, s in SCENARIOS do
		local cell = `{lib} {s}`
		is(aFigures[cell] ~= nil, true, `{cell}: a Result in {ORDERS[1]}`)
		is(bFigures[cell], aFigures[cell], `{cell}: BytesPerMsg / BytesPerMsgUp in {ORDERS[2]}, as in {ORDERS[1]}`)
	end
	for _, phase in { "warmup", "measure" } do
		local key = `{lib} Server MixedStrings {phase} RemoteEvent`
		is(aFires[key] ~= nil, true, `{key}: fires`)
	end
	-- Warmup must use different initial values from Measure.
	for _, side in { "Server", "Client" } do
		local key = `{lib} {side} MixedStrings %s RemoteEvent`
		local warm, measure = aFirst[string.format(key, "warmup")], aFirst[string.format(key, "measure")]
		is(warm ~= nil and measure ~= nil, true, `{lib} {side} MixedStrings: fires in its warm-up and window`)
		is(warm ~= string.sub(measure, 1, #warm), true, `{lib} {side} MixedStrings: the warm-up's own values ({warm})`)
	end
end
for key, fires in aFires do
	is(bFires[key], fires, `{key}: fires in {ORDERS[2]}, as in {ORDERS[1]}`)
end
for key in bFires do
	is(aFires[key] ~= nil, true, `{key}: fires in {ORDERS[2]} that it did not make in {ORDERS[1]}`)
end
print(`test_payloads_sim: {tests} checks passed`)
