-- Checks that Signet group-key rotation stays idle during other libraries'
-- measurements.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local LIBS = { "Signet", "RemoteEvent", "SignetOff", "Zap", "SignetSigned", "Blink" }
local SIGNET = { Signet = true, SignetOff = true, SignetSigned = true }
local SCENARIOS = {
	"SmallEvents",
	"EntitiesMoving20",
	"EntitiesMoving60",
	"EntitiesStatic",
	"Booleans",
	"MixedStrings",
	"InstanceRefs",
	"ManyEvents",
	"RpcRoundTrip",
	"SmallEventsStress",
}

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

for _, relax in { true, false } do
	for _, mode in { "Integrity", "Off" } do
		local bench = { RelaxLimits = relax, SignetMode = mode }
		local services = {}
		function services.WaitForChild(self)
			return self
		end
		-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_order.luau
		local env = setmetatable({
			game = {
				GetService = function()
					return services
				end,
			},
			require = function()
				return bench
			end,
		}, { __index = _G })
		local config = luau.load(fs.readFile("bench/src/Server/SignetConfig.luau"), { environment = env :: any })()
		local every = config.Server and config.Server.RotateEvery
		is(
			type(every) == "number" and every >= 7 * 24 * 3600,
			true,
			`RelaxLimits {relax}, mode {mode}: no rotation ({every} s)`
		)
	end
end

local out = `{TMP}/signet-test-rotation-{os.time()}-{math.random(1e6)}`
fs.writeDir(out)
local argv = { "run", "bench/tools/sim/sim.luau", place, "--libs", table.concat(LIBS, ",") }
for _, a in { "--scenarios", table.concat(SCENARIOS, ","), "--trace-sends", "--quiet", "--out", out } do
	table.insert(argv, a)
end
local result = process.exec(Tools.Path("lune"), argv)
assert(result.ok, `the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
local sends = serde.decode("json", fs.readFile(`{out}/sim_sends.json`))
local said = result.stdout .. result.stderr
pcall(fs.removeDir, out)
local virtual = tonumber(string.match(said, "virtual (%d+) s"))
-- Signet first broadcasts in its first pair during the first minute of the pass.
is(virtual ~= nil and virtual > 300 + 100, true, `the pass runs past a shipped rotation period ({virtual} s)`)

local own = {}
for _, row in sends do
	if SIGNET[row.Lib] then
		-- A nil pair marks setup before the first measurement.
		if row.Pair ~= nil and row.Pair ~= row.Lib then
			error(
				`{row.Lib} fired in {row.Pair}'s pair ({row.Scenario} {row.Phase}, {row.Class}: {row.Calls} calls, {row.Bytes} B)`
			)
		end
		tests += 1
		if row.Pair == row.Lib then
			own[row.Lib] = true
		end
	end
end
for lib in SIGNET do
	is(own[lib], true, `{lib} fires in its own pairs`)
end
print(`test_rotation_sim: {tests} checks passed`)
