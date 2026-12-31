-- Checks crowd and keyed-state delivery for each registered library through the
-- simulator.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)

local UNRELIABLE = {
	"Signet",
	"Lync",
	"Satset",
	"BlinkBlox",
	"Blink",
	"Zap",
	"NetRayCompile",
	"Courier",
	"BitNet",
	"RemoteEvent",
	"Warp10",
	"Red",
	"Comm",
	"Remo",
	"NetRay",
}
local RELIABLE = { "QuickNet", "ByteNet", "ByteNetMax", "Jolt", "Packet", "BridgeNet2", "RbxNet" }
local SEQUENCED = { "Signet", "Lync", "BlinkBlox" }
local EXCEPT: { [string]: { [string]: string } } = {}
local CLIENTS = 3
local APPLIED = 95
local RESENT = 5
local CONVERGE_MS = 100 -- one churn period at the KeyedRate of 10 Hz

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end
local function holds(ok: boolean, what: string)
	if not ok then
		error(what, 2)
	end
	tests += 1
end
local function excused(lib: string, line: string): boolean
	return EXCEPT[lib] ~= nil and EXCEPT[lib][line] ~= nil
end

-- Use the registry order unless the command line selects entries.
local function field(): { string }
	if process.args[2] then
		return string.split(process.args[2], ",")
	end
	local source = fs.readFile("bench/src/Adapters/init.luau")
	local body = assert(string.match(source, "\nlocal ORDER = (%b{})"), "ORDER not found")
	local out = {}
	for entry in string.gmatch(body, '\n\t"(%w+)",') do
		table.insert(out, entry)
	end
	return out
end
local LIBS = field()
for _, lib in LIBS do
	is(
		table.find(UNRELIABLE, lib) ~= nil or table.find(RELIABLE, lib) ~= nil,
		true,
		`{lib}: its crowd's class declared`
	)
end
if not process.args[2] then
	for _, list in { UNRELIABLE, RELIABLE } do
		for _, lib in list do
			is(table.find(LIBS, lib) ~= nil, true, `{lib}: declared, and in the field`)
		end
	end
end

local function run(libs: { string }, extra: { string }, scenarios: string?): ({ any }, { any }, string)
	local out = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-state-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = {
		"run",
		"bench/tools/sim/sim.luau",
		place,
		"--clock",
		"steps",
		"--clients",
		tostring(CLIENTS),
		"--libs",
		table.concat(libs, ","),
		"--scenarios",
		scenarios or "StateSync",
		"--trace-sends",
		"--quiet",
		"--out",
		out,
	}
	for _, kv in { "Warmup=2", "Gap=1", "Duration=10", "Drain=2", "KeyedJoinAt=5", "MaxSimSeconds=7200" } do
		table.insert(argv, "--set")
		table.insert(argv, kv)
	end
	table.move(extra, 1, #extra, #argv + 1, argv)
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
	local sends = if fs.isFile(`{out}/sim_sends.json`)
		then serde.decode("json", fs.readFile(`{out}/sim_sends.json`))
		else {}
	pcall(fs.removeDir, out)
	holds(result.ok, `the simulator failed:\n{string.sub(said, -2000)}`)
	return records, sends, said
end

local function crowdBytes(sends: { any }, lib: string): (number, number)
	local unreliable, reliable = 0, 0
	for _, row in sends do
		if row.Lib == lib and row.Scenario == "StateCrowd" and row.Phase == "measure" then
			if row.Class == "UnreliableRemoteEvent" then
				unreliable += row.Bytes
			else
				reliable += row.Bytes
			end
		end
	end
	return unreliable, reliable
end

local function check(records: { any }, sends: { any }, libs: { string }, relaxed: boolean)
	local results: { [string]: { [string]: any } } = {}
	for _, r in records do
		if r.Type == "Error" then
			error(`an Error record: {serde.encode("json", r)}`)
		elseif r.Type == "Result" then
			results[r.Lib] = results[r.Lib] or {}
			is(results[r.Lib][r.Scenario], nil, `{r.Lib} {r.Scenario}: one Result`)
			results[r.Lib][r.Scenario] = r
		end
	end
	-- Require valid results from every expected client before checking delivery.
	for _, lib in libs do
		for scenario, kind in { StateCrowd = "Crowd", StateKeyed = "Records" } do
			local r = results[lib] and results[lib][scenario]
			holds(r ~= nil, `{lib} {scenario}: no Result`)
			is(r.Note, nil, `{lib} {scenario}: measured`)
			holds(r.Summary.Invalid ~= true, `{lib} {scenario}: the payload check failed`)
			is(#r.Clients, CLIENTS, `{lib} {scenario}: every client's result`)
			local names = {}
			for _, c in r.Clients do
				names[c.Name] = true
			end
			for i = 1, CLIENTS do
				is(names[`Player{i}`], true, `{lib} {scenario}: Player{i}'s result`)
			end
			for _, c in r.Clients do
				holds(type(c.State) == "table", `{lib} {scenario} {c.Name}: no State record`)
				is(c.State.Kind, kind, `{lib} {scenario} {c.Name}: the State record's kind`)
				is(c.State.Corrupt, 0, `{lib} {scenario} {c.Name}: corrupt states`)
			end
		end
	end
	for _, lib in libs do
		local crowd = results[lib].StateCrowd
		for _, c in crowd.Clients do
			if not excused(lib, "starved") then
				is(c.State.Starved, 0, `{lib} crowd {c.Name}: entities starved`)
			end
			if not excused(lib, "regressions") then
				is(c.State.Regressions, 0, `{lib} crowd {c.Name}: states regressed`)
			end
			if not excused(lib, "resent") then
				holds(
					c.State.Duplicates <= c.State.Applied * RESENT / 100,
					`{lib} crowd {c.Name}: {c.State.Duplicates} states handed over again, of {c.State.Applied}`
				)
			end
		end
		if not excused(lib, "applied") then
			holds(
				crowd.Summary.StateAppliedMinPct >= APPLIED,
				`{lib} crowd: {crowd.Summary.StateAppliedMinPct} % of the states applied on a client, under {APPLIED}`
			)
		end
		if not excused(lib, "class") then
			local unreliable, reliable = crowdBytes(sends, lib)
			local declared = if table.find(RELIABLE, lib) or (lib == "NetRay" and not relaxed)
				then "RemoteEvent"
				else "UnreliableRemoteEvent"
			holds(unreliable + reliable > 0, `{lib} crowd: no send traced on its remotes`)
			if declared == "RemoteEvent" then
				is(unreliable, 0, `{lib} crowd: bytes on an UnreliableRemoteEvent, declared reliable`)
			else
				is(reliable, 0, `{lib} crowd: bytes on a RemoteEvent ({unreliable} B unreliable), declared unreliable`)
			end
		end
		local keyed = results[lib].StateKeyed
		for _, c in keyed.Clients do
			if not excused(lib, "match") then
				is(c.State.Match, true, `{lib} records {c.Name}: the table at the end equals the server's`)
			end
			if not excused(lib, "converged") then
				is(c.State.Converged, true, `{lib} records {c.Name}: converged after its rejoin`)
				holds(
					c.State.ConvergeMs <= CONVERGE_MS,
					`{lib} records {c.Name}: converged {c.State.ConvergeMs} ms after its rejoin, over {CONVERGE_MS}`
				)
			end
			if not excused(lib, "offered") then
				holds(
					c.State.Delivered <= c.State.Offered + c.State.Size,
					`{lib} records {c.Name}: {c.State.Delivered} records handed over, {c.State.Offered} offered`
				)
			end
		end
	end
end

local function reordered(records: { any }, libs: { string }, late: boolean)
	local mode = if late then "held 100 ms" else "held 1 ms"
	local crowds = {}
	for _, r in records do
		if r.Type == "Error" then
			error(`{mode}: an Error record: {serde.encode("json", r)}`)
		elseif r.Type == "Result" and r.Scenario == "StateCrowd" then
			crowds[r.Lib] = r
		end
	end
	for _, lib in libs do
		local crowd = crowds[lib]
		holds(crowd ~= nil and #crowd.Clients == CLIENTS, `{lib} crowd, {mode}: every client's result`)
		if not late then
			holds(
				crowd.Summary.StateAppliedMinPct >= APPLIED,
				`{lib} crowd, {mode}: {crowd.Summary.StateAppliedMinPct} % of the states applied on a client`
			)
		elseif table.find(SEQUENCED, lib) then
			for _, c in crowd.Clients do
				is(c.State.Regressions, 0, `{lib} crowd {c.Name}, {mode}: older states handed to the game`)
			end
		else
			local older = 0
			for _, c in crowd.Clients do
				older += c.State.Regressions
			end
			holds(older > 0, `{lib} crowd, {mode}: no older state handed over, but not declared in SEQUENCED`)
		end
	end
end

-- Corrupt one line in a copy of the records or sends to make sure the check fails.
local function rejects(records: { any }, sends: { any }, lib: string, what: string, broken: (any, any, any) -> ())
	local copy = serde.decode("json", serde.encode("json", { records, sends }))
	local crowd, keyed
	for _, rec in copy[1] do
		if rec.Type == "Result" and rec.Lib == lib and rec.Scenario == "StateCrowd" then
			crowd = rec
		elseif rec.Type == "Result" and rec.Lib == lib and rec.Scenario == "StateKeyed" then
			keyed = rec
		end
	end
	broken(crowd, copy[2], keyed)
	local counted = tests
	holds(not pcall(check, copy[1], copy[2], { lib }, true), `the check passed {lib}'s crowd with {what}`)
	tests = counted + 1
end

local started = os.clock()
local unreliable = {}
for _, lib in LIBS do
	if table.find(UNRELIABLE, lib) then
		table.insert(unreliable, lib)
	end
end
local jobs = {
	main = { LIBS, {} },
	soon = { unreliable, { "--reorder", "20,0.001" }, "StateCrowd" },
	late = { unreliable, { "--reorder", "20,0.1" }, "StateCrowd" },
	shipped = { { "NetRay" }, { "--set", "RelaxLimits=false" } },
}
if #unreliable == 0 then
	jobs.soon, jobs.late = nil, nil
end
if not table.find(LIBS, "NetRay") then
	jobs.shipped = nil
end
local done, running = {}, 0
for name, job in jobs do
	running += 1
	task.spawn(function()
		done[name] = table.pack(pcall(run, job[1], job[2], job[3]))
		running -= 1
	end)
end
while running > 0 do
	task.wait(0.2)
end
for name, result in done do
	if not result[1] then
		error(`{name}: {result[2]}`)
	end
end
local records, sends, said = done.main[2], done.main[3], done.main[4]
check(records, sends, LIBS, true)
assert(string.find(said, " 0 script errors", 1, true), `script errors:\n{string.sub(said, -2000)}`)
tests += 1
for _, name in { "soon", "late" } do
	if done[name] then
		reordered(done[name][2], unreliable, name == "late")
		holds(
			string.find(done[name][4], " 0 script errors", 1, true) ~= nil,
			`{name}: script errors:\n{string.sub(done[name][4], -2000)}`
		)
	end
end
if done.shipped then
	local shipped, shippedSends, shippedSaid = done.shipped[2], done.shipped[3], done.shipped[4]
	check(shipped, shippedSends, { "NetRay" }, false)
	holds(
		string.find(shippedSaid, " 0 script errors", 1, true) ~= nil,
		`NetRay, shipped limits: script errors:\n{string.sub(shippedSaid, -2000)}`
	)
end
local probe = nil
for _, lib in LIBS do
	if table.find(UNRELIABLE, lib) and not excused(lib, "applied") and not excused(lib, "class") then
		probe = lib
		break
	end
end
if probe then
	rejects(records, sends, probe, "one client of three applying 90 %", function(crowd)
		crowd.Summary.StateAppliedMinPct = 90
		crowd.Summary.StateAppliedPct = (90 + 100 + 100) / 3
	end)
	rejects(records, sends, probe, "one entity starved on one client", function(crowd)
		crowd.Clients[1].State.Starved = 1
	end)
	rejects(records, sends, probe, "one reliable send in its window", function(_, rows)
		table.insert(
			rows,
			{ Lib = probe, Scenario = "StateCrowd", Phase = "measure", Class = "RemoteEvent", Bytes = 1 }
		)
	end)
	rejects(records, sends, probe, "two clients alike", function(crowd)
		crowd.Clients[3] = crowd.Clients[1]
	end)
	rejects(records, sends, probe, "every state handed over twice", function(crowd)
		crowd.Clients[1].State.Duplicates = crowd.Clients[1].State.Applied
	end)
	rejects(records, sends, probe, "a convergence of 183 ms", function(_, _, keyed)
		keyed.Clients[1].State.ConvergeMs = 183.333
	end)
	rejects(records, sends, probe, "one table too many", function(_, _, keyed)
		local c = keyed.Clients[1].State
		c.Delivered = c.Offered + 2 * c.Size
	end)
end
print(`test_state_field_sim: {tests} checks passed ({#LIBS} entries, {math.floor(os.clock() - started)} s)`)
