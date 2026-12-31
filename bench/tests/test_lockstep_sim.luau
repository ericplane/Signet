-- Exercises lockstep timing and library order through the server orchestrator in the
-- simulator.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local LIBS = { "RemoteEvent", "Blink", "Signet", "SignetOff" }
local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-lockstep-sim-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)

local result = process.exec(Tools.Path("lune"), {
	"run",
	"bench/tools/sim/sim.luau",
	place,
	"--engine-order",
	"live",
	"--libs",
	table.concat(LIBS, ","),
	"--set",
	'Lockstep={Seconds=1,Warmup=0.2,FrameSeconds=3,Cases={"EntitiesMoving60","Frame"}}',
	"--out",
	out,
	"--quiet",
})
local said = result.stdout .. result.stderr

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}\n--- simulator output (tail) ---\n{string.sub(said, -3000)}`, 2)
	end
	tests += 1
end

local records = {}
local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
for line in string.gmatch(lines, "[^\n]+") do
	local json = string.match(line, "@@BENCH (%b{})")
	if json then
		table.insert(records, serde.decode("json", json))
	end
end
local setups, cases = {}, {}
for _, r in records do
	if r.Type == "Setup" then
		setups[r.Lib] = r
	elseif r.Type == "Lockstep" then
		cases[r.Case] = r
	end
end
is(result.code, 0, "the simulator ran")

for _, lib in LIBS do
	is(setups[lib] ~= nil, true, `{lib} set up`)
end
is(setups.SignetOff.Kernel, "None", "SignetOff: Mode Off signs nothing")
is(setups.RemoteEvent.Kernel, "n/a", "RemoteEvent: no kernel to report")
is(setups.Blink.Kernel, "n/a", "Blink: no kernel to report")
is(
	setups.Signet.Kernel == "Blake3" or setups.Signet.Kernel == "Poly1305",
	true,
	`Signet: a suite ({setups.Signet.Kernel})`
)

local call = cases.EntitiesMoving60
is(call ~= nil and call.Error == nil, true, "the send-call case ran")
is(call.TickLate, 0, "send-call case: the tick ran before every library's own end-of-frame callback in every frame")
local callSides = {}
for _, row in call.Sides do
	callSides[row.Name] = row
end
for _, name in { "RemoteEvent", "Blink", "Signet", "SignetOff", "Calib", "Chase" } do
	local row = callSides[name]
	is(row ~= nil and (row.N or 0) > 0, true, `send-call case: {name} timed`)
	is(row.Errors, nil, `send-call case: {name} without errors ({row.LastError})`)
end
is(callSides.SignetOff.Kernel, "None", "the rows carry the kernel")

local frame = cases.Frame
is(frame ~= nil and frame.Error == nil and frame.Class == "Frame", true, "the Frame class ran")
is(frame.TickLate, 0, "Frame class: the tick ran before every library's own end-of-frame callback in every frame")
local sides, minN, maxN = {}, math.huge, 0
for _, row in frame.Sides do
	sides[row.Name] = row
	minN, maxN = math.min(minN, row.N), math.max(maxN, row.N)
end
is(sides.Calib == nil and sides.Chase == nil, true, "no probes in the Frame class")
for _, name in { "RemoteEvent", "Blink", "Signet", "SignetOff", "Idle" } do
	local row = sides[name]
	is(row ~= nil, true, `Frame class: {name} has a row`)
	is(row.Errors, nil, `Frame class: {name} without errors ({row.LastError})`)
	is(
		row.SnapN > 0 and row.After1N > 0 and row.After2N > 0,
		true,
		`Frame class: {name}'s due frame and the two after filed`
	)
	is(row.PeriodN > 0 and row.PeriodUs ~= nil, true, `Frame class: {name} has whole periods`)
	is(row.SendUs ~= nil, true, `Frame class: {name}'s call timed`)
end
is(minN >= 2, true, `Frame class: every side has periods ({minN})`)
is(maxN - minN <= 2, true, `Frame class: due frames shared out by whole cycles ({minN}-{maxN})`)
is(sides.Idle.NetUs, 0, "Frame class: Idle nets to exactly 0")
is(sides.Idle.NetSE, nil, "Frame class: Idle's net has no error")
for _, name in { "RemoteEvent", "Blink", "Signet", "SignetOff" } do
	is(sides[name].NetUs ~= nil and sides[name].NetSE ~= nil, true, `Frame class: {name}'s net and its error`)
end
is(sides.SignetOff.Kernel, "None", "Frame class: the rows carry the kernel")
is(frame.Seconds, 3, "the Frame class records FrameSeconds")
-- Three FrameSeconds at 20 Hz give 60 periods. Using Seconds would give only 20.
is(
	frame.Frames >= 50 and frame.Frames <= 61,
	true,
	`the Frame class ran FrameSeconds, not Seconds ({frame.Frames} periods)`
)

pcall(fs.removeDir, out)
print(`test_lockstep_sim: {tests} checks passed`)
