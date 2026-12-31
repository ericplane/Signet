-- With two players, count a bystander's normal messages alongside the attacker's first
-- health check. With one player BystanderNormalAfter must be absent.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"

local function run(clients: number, scenarios: string, extra: { string }?): { [string]: any }
	local out = `{TMP}/signet-test-health-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--clock", "steps", "--out", out, "--quiet" }
	for _, a in { "--clients", tostring(clients), "--libs", "RemoteEvent,Signet", "--scenarios", scenarios } do
		table.insert(argv, a)
	end
	for _, a in extra or {} do
		table.insert(argv, a)
	end
	local ok, result = pcall(process.exec, Tools.Path("lune"), argv)
	local said = if ok then result.stdout .. result.stderr else tostring(result)
	local lines = if fs.isFile(`{out}/sim_bench_lines.txt`) then fs.readFile(`{out}/sim_bench_lines.txt`) else ""
	pcall(fs.removeDir, out)
	assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)
	local results = {}
	for line in string.gmatch(lines, "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local rec = if json then serde.decode("json", json) else nil
		if rec and rec.Type == "Result" and rec.Direction == "Attack" then
			results[`{rec.Lib}/{rec.Scenario}`] = rec.Summary
		end
	end
	return results
end

local failures, checks = {}, 0
local function check(cond: boolean, what: string)
	checks += 1
	if not cond then
		table.insert(failures, what)
	end
end

local two, one = run(2, "CraftedValues,RemoteSpyRefire"), run(1, "CraftedValues,RemoteSpyRefire")
for _, lib in { "RemoteEvent", "Signet" } do
	for _, scen in { "CraftedValues", "RemoteSpyRefire" } do
		local key = `{lib}/{scen}`
		local s2, s1 = two[key], one[key]
		check(s2 ~= nil and s1 ~= nil, `{key}: a record in both runs`)
		if s2 and s1 then
			check(
				s2.BystanderNormalAfter == 10,
				`{key}, two players: the other client's 10 (got {s2.BystanderNormalAfter})`
			)
			check(s2.NormalAfter ~= nil, `{key}, two players: the attacking client's own count kept`)
			check(s1.BystanderNormalAfter == nil, `{key}, one player: no other client`)
			check(s1.NormalAfter ~= nil, `{key}, one player: the attacking client's count`)
		end
	end
end
-- Raised limits leave ranked security for a separate run with shipped limits.
local mixed = run(1, "SmallEvents,CraftedValues", { "--set", 'SecurityLimits="shipped"' })
check(mixed["Signet/CraftedValues"] == nil, "raised limits with timed scenarios: no security pair")
local raised = run(1, "SmallEvents,CraftedValues", { "--set", 'SecurityLimits="raised"' })
check(raised["Signet/CraftedValues"] ~= nil, 'SecurityLimits = "raised": the security pair in the run')

if #failures > 0 then
	for _, f in failures do
		print(`FAIL {f}`)
	end
	print(`test_health_sim: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`test_health_sim: {checks} checks passed`)
