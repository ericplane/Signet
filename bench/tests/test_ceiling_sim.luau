-- Checks how the capture reports dropped lines when a run exceeds its line limit.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local CEILING = 60

local function withCeiling(): string
	local game = roblox.deserializePlace(fs.readFile(place))
	local capture = nil
	for _, inst in game:GetDescendants() do
		if
			inst.ClassName == "ModuleScript"
			and inst.Name == "Capture"
			and inst.Parent
			and inst.Parent.Name == "Shared"
		then
			capture = inst
		end
	end
	assert(capture, "no Shared.Capture in the place")
	local source = (capture :: any).Source
	local line = "Capture.MAX_LINES = 500000\n"
	local at = string.find(source, line, 1, true)
	assert(at, "Capture.MAX_LINES in the module");
	(capture :: any).Source = string.sub(source, 1, at - 1)
		.. `Capture.MAX_LINES = {CEILING}\n`
		.. string.sub(source, at + #line)
	local copy = `{TMP}/signet-test-ceiling-{os.time()}-{math.random(1e6)}.rbxl`
	fs.writeFile(copy, roblox.serializePlace(game))
	return copy
end

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local copy = withCeiling()
local out = `{TMP}/signet-test-ceiling-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)
local argv = { "run", "bench/tools/sim/sim.luau", copy, "--clock", "steps", "--libs", "RemoteEvent,Blink" }
for _, a in { "--scenarios", "SmallEvents,MalformedCalls", "--capture", "--errors-out", "--quiet", "--out", out } do
	table.insert(argv, a)
end
local result = process.exec(Tools.Path("lune"), argv)
assert(result.ok, `the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
local printed = fs.readFile(`{out}/sim_bench_lines.txt`)
local captured = fs.readFile(`{out}/sim_client_log.txt`)
pcall(fs.removeDir, out)
pcall(fs.removeFile, copy)

-- Keep every printed record in order.
local records, done = {}, nil
for line in string.gmatch(printed, "[^\n]+") do
	local json = string.match(line, "@@BENCH (%b{})")
	if json then
		table.insert(records, json)
		local r = serde.decode("json", json)
		if r.Type == "Done" then
			done = r
		end
	end
end
local from = 1
for i, json in records do
	local at = string.find(captured, json, from, true)
	is(at ~= nil, true, `record {i} of {#records} in the capture`)
	from = (at or from) + #json
end
assert(done, "a Done record")
is(done.CaptureDropped > 0, true, `lines past the ceiling dropped ({done.CaptureDropped})`)
-- Both notices must precede the end of Blink's X3 pair, where the capture reaches the
-- limit.
local half = string.find(captured, `[Bench] capture: {CEILING // 2} server lines kept, 50 %`, 1, true)
local full = string.find(captured, `[Bench] capture: the ceiling of {CEILING} server lines`, 1, true)
local blinkX3 = string.find(captured, '"Lib":"Blink","Scenario":"MalformedCalls"', 1, true)
	or string.find(captured, '"Scenario":"MalformedCalls","Lib":"Blink"', 1, true)
is(half ~= nil and full ~= nil, true, "both notices in the capture")
is(half < full, true, "half the ceiling first")
local x3 = string.find(captured, "[Bench] Blink / MalformedCalls", 1, true)
is(x3 ~= nil and full > x3, true, "the ceiling reached in Blink's X3")
is(blinkX3 == nil or full < blinkX3, true, "said before that pair's result")
print(`test_ceiling_sim: {tests} checks passed`)
