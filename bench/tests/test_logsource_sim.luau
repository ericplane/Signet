-- Checks that a security result counts errors from the active entry when other
-- libraries also log errors.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
-- Follow the library that raises an error with another entry.
local PAIRS = { { "ByteNetMax", "BitNet" }, { "Red", "Comm" } }

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local function run(libs: string, scenarios: string?): { [string]: any }
	local out = `{TMP}/signet-test-logsource-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--clock", "steps", "--libs", libs }
	for _, a in { "--scenarios", scenarios or "CraftedValues", "--capture", "--errors-out", "--quiet", "--out", out } do
		table.insert(argv, a)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	assert(result.ok, `{libs}: the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
	local byLib = {}
	for line in string.gmatch(fs.readFile(`{out}/sim_bench_lines.txt`), "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local r = if json then serde.decode("json", json) else nil
		if r and r.Type == "Result" and r.Scenario == "CraftedValues" then
			byLib[r.Lib] = r
		end
	end
	pcall(fs.removeDir, out)
	return byLib
end

for _, pair in PAIRS do
	local broken, later = pair[1], pair[2]
	local after = assert(run(`{broken},{later}`)[later], `{later}'s X1 after {broken}`)
	local alone = assert(run(later)[later], `{later}'s X1 alone`)
	local cases, aloneCases = after.Security.Cases, alone.Security.Cases
	is(#cases, #aloneCases, `{later}: values sent`)
	local moved = 0
	for i, case in cases do
		is(case.Outcome, aloneCases[i].Outcome, `{later} value {i} ({case.Name}) after {broken}: outcome`)
		is(case.ClientErrors, aloneCases[i].ClientErrors, `{later} value {i} after {broken}: client errors`)
		moved += case.OtherClientErrors or 0
	end
	assert(moved > 0, `{later} after {broken}: none of {broken}'s client errors reached the count of others`)
	is(after.Summary.OtherClientErrors, moved, `{later}: the row's OtherClientErrors`)
	for _, key in { "Rejected", "NotDelivered", "HandChecked", "AsSent", "Sanitized", "InvalidValues" } do
		is(after.Summary[key], alone.Summary[key], `{later} after {broken}: {key}`)
	end
end

local jolt = assert(run("Warp10,Jolt", "CraftedValues,MalformedCalls").Jolt, "Jolt's X1 after Warp10")
local s = jolt.Summary
assert((s.IdleErrors or 0) > 0, "Warp10's server logged nothing in Jolt's Idle window")
assert((s.ServerErrorsOfOthers or 0) > 0, "none of Warp10's server errors reached the count of others")
assert(
	s.ServerErrorsOfOthers <= s.ServerErrors,
	`ServerErrorsOfOthers {s.ServerErrorsOfOthers} > ServerErrors {s.ServerErrors}`
)
is(s.ServerErrorsCaused, 0, "Jolt after Warp10: ServerErrorsCaused")
tests += 3

print(`test_logsource_sim: {tests} checks passed`)
