-- Checks which frame callbacks fall inside each library's CPU bracket across turns and
-- rounds.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
-- Each entry adds a known number of milliseconds per frame. Connect callbacks during
-- setup, on first use, during the first measured window and on listener registration. A
-- missing client bracket would lose TurnD's work.
local ENTRIES =
	{ TurnA = { 0.2, 0, 0, 0 }, TurnB = { 0, 0.3, 0.15, 0 }, TurnC = { 0.4, 0, 0, 0 }, TurnD = { 0, 0, 0, 0.25 } }
local KNOWN = { TurnA = 12, TurnB = 27, TurnC = 24, TurnD = 15 }
local BAND = 1
local LIBS = { "RemoteEvent", "TurnA", "TurnB", "TurnC", "TurnD" }
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"

local ADAPTER = [[
local RunService = game:GetService("RunService")
local RemoteEvent = require(script.Parent.RemoteEvent)
local SETUP_MS, LAZY_MS, WINDOW_MS, HOOK_MS = %s, %s, %s, %s

local function burn(ms: number)
	local stop = os.clock() + ms / 1000
	while os.clock() < stop do
	end
end

local function anyMeasuring(): boolean
	for _, measuring in shared.Turns148 do
		if measuring() then
			return true
		end
	end
	return false
end

local function onFrame(ms: number, measuring: (() -> boolean)?): (number) -> ()
	return function(dt: number)
		if if measuring then measuring() else anyMeasuring() then
			burn(ms * dt * 60)
		end
	end
end

local function make(ctx: any, api: any): any
	shared.Turns148 = shared.Turns148 or {}
	table.insert(shared.Turns148, ctx.Measuring)
	if SETUP_MS > 0 then
		RunService.Heartbeat:Connect(onFrame(SETUP_MS, ctx.Measuring))
	end
	local lazy, windowed, hooked = false, false, false
	local function touch()
		if LAZY_MS > 0 and not lazy then
			lazy = true
			RunService.Heartbeat:Connect(onFrame(LAZY_MS))
		end
		if WINDOW_MS > 0 and not windowed and ctx.Measuring() then
			windowed = true
			RunService.Heartbeat:Connect(onFrame(WINDOW_MS))
		end
	end
	for name, fn in table.clone(api) do
		if type(fn) == "function" and string.sub(name, 1, 4) == "Send" then
			api[name] = function(...)
				touch()
				return fn(...)
			end
		elseif type(fn) == "function" and string.sub(name, 1, 2) == "On" then
			api[name] = function(cb)
				if HOOK_MS > 0 and not hooked then
					hooked = true
					RunService.Heartbeat:Connect(onFrame(HOOK_MS, ctx.Measuring))
				end
				return fn(function(...)
					touch()
					return cb(...)
				end)
			end
		end
	end
	return api
end

return {
	Name = "%s",
	Version = "RemoteEvent + bracket known answer",
	Kind = "Calibration",
	Calibration = true,
	Source = "bench/tests/test_bracket_sim.luau",%s
	Server = function(ctx)
		return make(ctx, RemoteEvent.Server(ctx))
	end,
	Client = function(ctx)
		return make(ctx, RemoteEvent.Client(ctx))
	end,
}
]]

local function withEntries(atTurn: string?): string
	local game = roblox.deserializePlace(fs.readFile(place))
	local adapters = nil
	for _, inst in game:GetDescendants() do
		if
			inst.ClassName == "Folder" and inst.Name == "Adapters"
			or inst.ClassName == "ModuleScript" and inst.Name == "Adapters"
		then
			adapters = inst
		end
	end
	assert(adapters, "no Adapters in the place")
	for name, ms in ENTRIES do
		local module = roblox.Instance.new("ModuleScript")
		module.Name = name
		local field = if name == atTurn then '\n\tLoadAtTurn = function()\n\t\treturn "a test fixture"\n\tend,' else ""
		module.Source = string.format(ADAPTER, ms[1], ms[2], ms[3], ms[4], name, field)
		module.Parent = adapters
	end
	local copy = `{TMP}/signet-test-bracket-{os.time()}-{math.random(1e6)}.rbxl`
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

local function run(from: string, loadAll: boolean, rounds: number): (string, { any })
	local out = `{TMP}/signet-test-bracket-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", from, "--engine-order", "live", "--clock", "steps", "--libs" }
	for _, a in
		{
			table.concat(LIBS, ","),
			"--scenarios",
			"SmallEvents,EntitiesMoving20",
			"--set",
			`Repeat={rounds}`,
			"--set",
			`ByScenario={rounds == 1}`,
			"--set",
			"Duration=2",
			"--set",
			"Baseline=1",
			"--set",
			"Quiet=1",
			"--set",
			`LoadAll={loadAll}`,
			"--set",
			"Remeasure=nil",
			"--out",
			out,
			"--quiet",
		}
	do
		table.insert(argv, a)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	local records = {}
	local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
	for line in string.gmatch(lines, "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		if json then
			table.insert(records, serde.decode("json", json))
		end
	end
	pcall(fs.removeDir, out)
	return result.stdout .. result.stderr, records
end

local copy, mixed = withEntries(), withEntries("TurnA")
for _, case in
	{
		{ "LoadAll", copy, true, 2 },
		{ "at its turn", copy, false, 2 },
		{ "TurnA at its turn", mixed, true, 2 },
		-- The second turn in a round must still time callbacks from the first.
		{ "by scenario", copy, true, 1 },
	}
do
	local mode, loadAll, rounds = case[1], case[3], case[4]
	local said, records = run(case[2], loadAll, rounds)
	assert(string.find(said, " 0 script errors", 1, true), `{mode}: script errors:\n{string.sub(said, -2000)}`)
	tests += 1
	local loaded = {}
	for _, r in records do
		if r.Type == "Setup" and r.Realm ~= "Client" then
			loaded[r.Lib] = r.Loaded
		end
	end
	if mode == "TurnA at its turn" then
		is(loaded.TurnA, "turn", `{mode}: TurnA set up at its turn`)
		is(loaded.TurnB, "first", `{mode}: TurnB set up first`)
	end
	-- Group each library's results by round in arrival order.
	local results: { [number]: { [string]: { any } } } = { {}, {} }
	for _, r in records do
		if r.Type == "Result" and r.Supported then
			local byLib = results[r.Round]
			byLib[r.Lib] = byLib[r.Lib] or {}
			table.insert(byLib[r.Lib], r)
		end
	end
	for round = 1, rounds do
		local reference = {}
		for _, r in results[round].RemoteEvent do
			reference[r.Scenario] = r.Summary
		end
		for lib, known in KNOWN do
			local list = results[round][lib]
			is(#list, 2, `{mode}: {lib}'s two pairs in round {round}`)
			-- TurnB connects after the first window's head marker. Check from pair two
			-- in round one.
			for i = if round == 1 then 2 else 1, #list do
				local r = list[i]
				is(r.Server.Frames.BracketLib, lib, `{mode}: {lib} round {round}: the server's window at its own foot`)
				for _, c in r.Clients do
					is(c.Frames.BracketLib, lib, `{mode}: {lib} round {round}: {c.Name}'s window at its own foot`)
				end
				for _, p in { "Srv", "Cli" } do
					local excess = r.Summary[p .. "SpanCpuBracketMsPerSec"]
						- reference[r.Scenario][p .. "SpanCpuBracketMsPerSec"]
					assert(
						math.abs(excess - known) <= BAND,
						`{mode}: {lib} {r.Scenario} round {round} {p}: {excess} over RemoteEvent, not {known} +- {BAND}`
					)
					tests += 1
				end
			end
		end
	end
end
pcall(fs.removeFile, copy)
pcall(fs.removeFile, mixed)

print(`test_bracket_sim: {tests} checks passed`)
