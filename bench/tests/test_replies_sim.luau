-- Checks that keyed replies are consumed only by the request that owns them.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local OPS = { "ValidationReady", "ValidationResult", "Result", "SpanResult" }
-- Enable retries without CPU cells so only late replies can trigger another attempt.
local MAX = 2
local RULE = "Remeasure={Max=" .. MAX .. ",Abs=1,Rel=0.5,Cells={}}"
local SCENARIOS = { "SmallEvents", "EntitiesMoving20" }

-- Wrap Control to repeat each keyed reply two seconds later.
local LATE = [[
local Control = setmetatable({
	FireServer = function(_self, op, msg, ...)
		local real = ControlModule.Get()
		real:FireServer(op, msg, ...)
		if table.find({ %s }, op) then
			task.delay(15, function()
				real:FireServer(op, msg)
			end)
		end
	end,
}, { __index = function(_, k)
	local real = ControlModule.Get()
	local v = real[k]
	return if type(v) == "function" then function(_self, ...) return v(real, ...) end else v
end })
]]

-- Delay the first SpanResult until the next Measure broadcast.
local HELD = [[
local heldReply = nil
local Control = setmetatable({
	FireServer = function(_self, op, msg, ...)
		if op == "SpanResult" and heldReply == nil then
			heldReply = msg
			return
		end
		ControlModule.Get():FireServer(op, msg, ...)
	end,
}, { __index = function(_, k)
	local real = ControlModule.Get()
	local v = real[k]
	return if type(v) == "function" then function(_self, ...) return v(real, ...) end else v
end })
]]
local HELD_SEND = [[
function Handlers.Measure(msg)
	if heldReply then
		ControlModule.Get():FireServer("SpanResult", heldReply)
		heldReply = false
	end
]]

local OWN = string.gsub(HELD, '"SpanResult"', '"Result"')
local OWN_SEND = [[
function Handlers.Quiet(msg)
	if heldReply then
		ControlModule.Get():FireServer("Result", heldReply)
		heldReply = false
	end
]]
local AFTER = [[
local heldReply = nil
local Control = setmetatable({
	FireServer = function(_self, op, msg, ...)
		if op == "SpanResult" and heldReply == nil then
			heldReply = msg
			return
		end
		ControlModule.Get():FireServer(op, msg, ...)
		if op == "SpanResult" and heldReply then
			ControlModule.Get():FireServer("SpanResult", heldReply)
			heldReply = false
		end
	end,
}, { __index = function(_, k)
	local real = ControlModule.Get()
	local v = real[k]
	return if type(v) == "function" then function(_self, ...) return v(real, ...) end else v
end })
]]

-- Suppress the first Result to model a frozen or departed client.
local GONE = [[
local sent = 0
local Control = setmetatable({
	FireServer = function(_self, op, msg, ...)
		if op == "Result" then
			sent += 1
			if sent == 1 then
				return
			end
		end
		ControlModule.Get():FireServer(op, msg, ...)
	end,
}, { __index = function(_, k)
	local real = ControlModule.Get()
	local v = real[k]
	return if type(v) == "function" then function(_self, ...) return v(real, ...) end else v
end })
]]

local function withRunner(control: string, measure: string?, quiet: string?, server: { string }?): string
	local game = roblox.deserializePlace(fs.readFile(place))
	local runner = nil
	for _, inst in game:GetDescendants() do
		if inst.ClassName == "LocalScript" and inst.Name == "BenchRunner" then
			runner = inst
		end
	end
	assert(runner, "no BenchRunner in the place")
	if server then
		local orchestrator = game:GetService("ServerScriptService"):FindFirstChild("BenchOrchestrator", true)
		local text = (orchestrator :: any).Source
		local at = string.find(text, server[1], 1, true)
		assert(at, `the orchestrator's line {server[1]}`)
		orchestrator.Source = string.sub(text, 1, at - 1) .. server[2] .. string.sub(text, at + #server[1])
	end
	local source = (runner :: any).Source
	local swaps = {
		{ "local Control = ControlModule.Get()\n", control },
		{ "function Handlers.Measure(msg)\n", measure },
		{ "function Handlers.Quiet(msg)\n", quiet },
	}
	for _, swap in swaps do
		if swap[2] then
			local at = string.find(source, swap[1], 1, true)
			assert(at, `the runner's line {swap[1]}`)
			source = string.sub(source, 1, at - 1) .. swap[2] .. string.sub(source, at + #swap[1])
		end
	end
	(runner :: any).Source = source
	local copy = `{TMP}/signet-test-replies-{os.time()}-{math.random(1e6)}.rbxl`
	fs.writeFile(copy, roblox.serializePlace(game))
	return copy
end

local function run(
	from: string,
	sets: { string }?,
	libs: string?,
	scenarios: { string }?,
	more: { string }?
): ({ any }, string)
	local out = `{TMP}/signet-test-replies-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", from, "--clock", "steps", "--libs", libs or "RemoteEvent,Blink" }
	for _, a in { "--scenarios", table.concat(scenarios or SCENARIOS, ","), "--quiet", "--out", out } do
		table.insert(argv, a)
	end
	for _, set in sets or { RULE } do
		table.insert(argv, "--set")
		table.insert(argv, set)
	end
	table.move(more or {}, 1, #(more or {}), #argv + 1, argv)
	local result = process.exec(Tools.Path("lune"), argv)
	local records = {}
	if fs.isFile(`{out}/sim_bench_lines.txt`) then
		for line in string.gmatch(fs.readFile(`{out}/sim_bench_lines.txt`), "[^\n]+") do
			local json = string.match(line, "@@BENCH (%b{})")
			if json then
				table.insert(records, serde.decode("json", json))
			end
		end
	end
	pcall(fs.removeDir, out)
	return records, result.stdout .. result.stderr
end

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local function byType(records: { any }, kind: string): { any }
	local list = {}
	for _, r in records do
		if r.Type == kind then
			table.insert(list, r)
		end
	end
	return list
end

local plain = run(place)
is(byType(plain, "Done")[1].LateReplies, 0, "none without the late copies")
local plainResults = byType(plain, "Result")
for _, op in OPS do
	local copy = withRunner(string.format(LATE, `"{op}"`))
	local late, said = run(copy)
	pcall(fs.removeFile, copy)
	is(string.find(said, " 0 script errors", 1, true) ~= nil, true, `{op}: no script error`)
	local done = byType(late, "Done")
	is(#done, 1, `{op}: one Done record`)
	is(done[1].OpenReplies, 0, `{op}: no bucket left open`)
	-- Copies from earlier pairs arrive during later phases.
	is(done[1].LateReplies >= 1, true, `{op}: late copies dropped and counted ({done[1].LateReplies})`)
	local results = byType(late, "Result")
	is(#results, #plainResults, `{op}: every pair has its result`)
	local named = 0
	for i, r in results do
		local p = plainResults[i]
		is(`{r.Lib}/{r.Scenario}`, `{p.Lib}/{p.Scenario}`, `{op}: the same pairs in order`)
		is(r.Validation.Ok, true, `{op}: {r.Lib}/{r.Scenario}: its payload check`)
		is(r.Summary.LossPct, p.Summary.LossPct, `{op}: {r.Lib}/{r.Scenario}: loss`)
		is(r.Summary.Delivered, p.Summary.Delivered, `{op}: {r.Lib}/{r.Scenario}: delivered`)
		is(p.Summary.LateReplies, nil, `{p.Lib}/{p.Scenario}: no late reply without the late copies`)
		if r.Server.Net.RecvKB ~= p.Server.Net.RecvKB then
			is(
				(r.Summary.LateReplies or 0) >= 1,
				true,
				`{op}: {r.Lib}/{r.Scenario}: received {r.Server.Net.RecvKB} KB, {p.Server.Net.RecvKB} without the late copies; late replies named`
			)
		end
		named += r.Summary.LateReplies or 0
		if r.Summary.LateReplies then
			local lateAttempts = 0
			for _, a in byType(late, "Attempt") do
				if a.Pair == `{r.Round}/{r.Lib}/{r.Scenario}` and a.LateReplies then
					lateAttempts += 1
				end
			end
			is(r.Summary.Attempts, MAX + 1, `{op}: {r.Lib}/{r.Scenario}: measured again up to Max`)
			is(lateAttempts, MAX + 1, `{op}: {r.Lib}/{r.Scenario}: late replies in every attempt`)
		end
	end
	is(named <= done[1].LateReplies, true, `{op}: rows name {named} of the {done[1].LateReplies} late replies at most`)
end

for _, remeasure in { true, false } do
	local copy = withRunner(HELD, HELD_SEND)
	local held, said = run(copy, { if remeasure then RULE else "Remeasure=false", "ResultTimeout=1" })
	pcall(fs.removeFile, copy)
	local how = if remeasure then "held" else "held, Remeasure = false"
	is(string.find(said, " 0 script errors", 1, true) ~= nil, true, `{how}: no script error`)
	is(byType(held, "Done")[1].LateReplies, 1, `{how}: the reply dropped and counted`)
	local results = byType(held, "Result")
	is(#results, #plainResults, `{how}: every pair has its result`)
	local attempts = byType(held, "Attempt")
	for i, r in results do
		local what = `{how}: {r.Lib}/{r.Scenario}, pair {i}`
		local named = if i == 2 and not remeasure then 1 else nil
		is(r.Summary.LateReplies, named, `{what}: the late replies its row names`)
		if named then
			is(string.find(r.Summary.Note, "1 late reply of an earlier pair", 1, true) ~= nil, true, `{what}: its note`)
		end
		if i == 2 and remeasure then
			is(`{r.Summary.Attempts} {r.Summary.Attempt}`, "2 2", `{what}: measured again, the second attempt kept`)
		end
	end
	is(#attempts, if remeasure then 1 else 0, `{how}: Attempt records`)
	if remeasure then
		local a, r = attempts[1], results[2]
		is(a.Pair, `{r.Round}/{r.Lib}/{r.Scenario}`, `{how}: the Attempt record's pair`)
		is(
			`{a.Attempt} {a.LateReplies} {a.Again}`,
			"1 1 true",
			`{how}: the Attempt record's attempt, late replies, again`
		)
		is(string.find(a.Disturbed, "1 late reply of an earlier pair", 1, true) ~= nil, true, `{how}: its reason`)
	end
end

for _, remeasure in { true, false } do
	local copy = withRunner(OWN, nil, OWN_SEND)
	local own, said = run(copy, { if remeasure then RULE else "Remeasure=false", "ResultTimeout=1" })
	pcall(fs.removeFile, copy)
	local how = if remeasure then "own" else "own, Remeasure = false"
	is(string.find(said, " 0 script errors", 1, true) ~= nil, true, `{how}: no script error`)
	is(byType(own, "Done")[1].LateReplies, 1, `{how}: the Result dropped and counted`)
	local results = byType(own, "Result")
	is(#results, #plainResults, `{how}: every pair has its result`)
	local r, attempts = results[1], byType(own, "Attempt")
	is(#attempts, if remeasure then 1 else 0, `{how}: Attempt records`)
	if remeasure then
		is(`{r.Summary.Attempts} {r.Summary.Attempt} {#r.Clients}`, "2 2 1", `{how}: the second attempt kept`)
		local a = attempts[1]
		is(`{a.Pair} {a.Attempt} {a.LateReplies}`, `{r.Round}/{r.Lib}/{r.Scenario} 1 1`, `{how}: the Attempt record`)
		is(string.find(a.Disturbed, "1 late reply of this pair", 1, true) ~= nil, true, `{how}: its reason`)
	else
		is(`{r.Summary.LateReplies} {#r.Clients}`, "1 0", `{how}: counted on its row, its figures without it`)
		is(string.find(r.Summary.Note, "1 late reply of this pair", 1, true) ~= nil, true, `{how}: its note`)
	end
	for i = 2, #results do
		is(results[i].Summary.LateReplies, nil, `{how}: pair {i} names no late reply`)
	end
end

-- What a client without a report received is unknown, so its pair runs again before it
-- counts as lost messages.
for _, remeasure in { true, false } do
	local copy = withRunner(GONE)
	local lost, said = run(copy, { if remeasure then RULE else "Remeasure=false", "ResultTimeout=1" })
	pcall(fs.removeFile, copy)
	local how = if remeasure then "gone" else "gone, Remeasure = false"
	is(string.find(said, " 0 script errors", 1, true) ~= nil, true, `{how}: no script error`)
	local results, attempts = byType(lost, "Result"), byType(lost, "Attempt")
	is(#results, #plainResults, `{how}: every pair has its result`)
	is(#attempts, if remeasure then 1 else 0, `{how}: Attempt records`)
	local r, p = results[1], plainResults[1]
	if remeasure then
		is(`{r.Summary.Attempts} {r.Summary.Attempt} {#r.Clients}`, "2 2 1", `{how}: the second attempt kept`)
		is(
			`{r.Summary.LossPct} {r.Summary.ClientsMissing}`,
			`{p.Summary.LossPct} nil`,
			`{how}: nothing counted as lost`
		)
		local a = attempts[1]
		is(
			`{a.Pair} {a.Attempt} {a.ClientsMissing} {a.Again}`,
			`{r.Round}/{r.Lib}/{r.Scenario} 1 1 true`,
			`{how}: its record`
		)
		is(string.find(a.Disturbed, "no report from 1 client(s)", 1, true) ~= nil, true, `{how}: its reason`)
	else
		is(`{r.Summary.ClientsMissing} {#r.Clients}`, "1 0", `{how}: counted on its row`)
	end
	for i = 2, #results do
		is(`{results[i].Summary.ClientsMissing} {results[i].Summary.Attempts}`, "nil nil", `{how}: pair {i} untouched`)
	end
end

-- If the final client leaves during the first attempt, an empty attempt must never
-- replace it.
do
	local line = "\t\trecord.ClientsMissing = gone\n"
	local copy = withRunner(GONE, nil, nil, { line, line .. "\t\ttable.clear(st.OkPlayers)\n" })
	local lost = run(copy, { RULE, "ResultTimeout=1" })
	pcall(fs.removeFile, copy)
	local s = byType(lost, "Result")[1].Summary
	is(`{s.ClientsMissing} {s.Attempts}`, "1 nil", "nobody left: the measured attempt kept")
end

do
	local copy = withRunner(AFTER)
	local after, said = run(copy, { RULE, "ResultTimeout=1" })
	pcall(fs.removeFile, copy)
	is(string.find(said, " 0 script errors", 1, true) ~= nil, true, "after: no script error")
	is(byType(after, "Done")[1].LateReplies, 1, "after: the reply dropped and counted")
	is(#byType(after, "Attempt"), 0, "after: no pair measured again")
	for i, r in byType(after, "Result") do
		is(`{r.Summary.LateReplies} {r.Summary.Attempts}`, "nil nil", `after: pair {i} names no late reply`)
	end
end

-- When all attempts are disturbed, prefer one without late replies.
do
	local copy = withRunner(HELD, HELD_SEND)
	local sets = {
		"Remeasure={Max=" .. MAX .. ",Abs=10,Rel=0.5,Cells={Client={'SmallEvents'}}}",
		"DisturbTest={Realm='Client',Windows={2,3},Ms=60}",
		"ResultTimeout=1",
		-- Match test_remeasure_sim's windows and engine order so a 60 ms burn exceeds
		-- Abs = 10.
		"Duration=2",
		"Baseline=1",
		"Quiet=1",
		"CallProbe=0",
	}
	local mixed, said = run(copy, sets, "RemoteEvent,DisturbTest", { "SmallEvents" }, { "--engine-order", "live" })
	pcall(fs.removeFile, copy)
	is(string.find(said, " 0 script errors", 1, true) ~= nil, true, "mixed: no script error")
	local r = byType(mixed, "Result")[2]
	is(r.Lib, "DisturbTest", "mixed: the second pair")
	local late = {}
	for _, a in byType(mixed, "Attempt") do
		late[a.Attempt] = a.LateReplies or 0
	end
	is(`{late[1]} {late[2]} {late[3]}`, "1 0 0", "mixed: the late reply in attempt 1 only")
	is(r.Summary.Attempts, MAX + 1, "mixed: measured again up to Max")
	is(r.Summary.Attempt ~= 1, true, `mixed: an attempt without the late reply kept ({r.Summary.Attempt})`)
	is(r.Summary.LateReplies, nil, "mixed: no late reply on the row")
	is(r.Summary.CliSpanCpuDisturbed ~= nil, true, "mixed: still disturbed on the client")
end

-- A complete attempt with a server burn beats a missing report even with a wider floor.
-- Try both orders.
for _, missing in { 1, 2 } do
	local copy = withRunner((string.gsub(GONE, "sent == 1", `sent == {missing}`)))
	local sets = {
		"Remeasure={Max=1,Abs=10,Rel=0.5,Cells={Server={'SmallEvents'}}}",
		`DisturbTest=\{Realm='Server',Windows=\{{3 - missing}},Ms=60}`,
		"ResultTimeout=1",
		"Duration=2",
		"Baseline=1",
		"Quiet=1",
		"CallProbe=0",
	}
	local both = run(copy, sets, "DisturbTest", { "SmallEvents" }, { "--engine-order", "live" })
	pcall(fs.removeFile, copy)
	local how = `report {missing} missing, the other attempt burnt`
	local floors = {}
	for _, a in byType(both, "Attempt") do
		floors[a.Attempt] = a.NoiseMsPerSec
	end
	is(#floors, 2, `{how}: both attempts disturbed`)
	is(floors[missing] < floors[3 - missing], true, `{how}: the burnt floor is the wider`)
	local s = byType(both, "Result")[1].Summary
	is(`{s.Attempt} {s.ClientsMissing}`, `{3 - missing} nil`, `{how}: the complete attempt kept`)
end

-- The first attempt has a late reply from the previous pair. The second lacks a client
-- report, so keep the first.
do
	local gone = [[
		if op == "Result" then
			sent += 1
			if sent == 3 then
				return
			end
		end
		if op == "SpanResult"]]
	local swap = function(_)
		return gone
	end
	local copy = withRunner("local sent = 0\n" .. string.gsub(HELD, '\t\tif op == "SpanResult"', swap), HELD_SEND)
	local both = run(copy, { "Remeasure={Max=1,Abs=1,Rel=0.5,Cells={}}", "ResultTimeout=1" }, "RemoteEvent")
	pcall(fs.removeFile, copy)
	local tried = {}
	for _, a in byType(both, "Attempt") do
		tried[a.Attempt] = `{a.Pair} {a.LateReplies} {a.ClientsMissing}`
	end
	local r = byType(both, "Result")[2]
	local pair = `{r.Round}/{r.Lib}/{r.Scenario}`
	is(`{tried[1]}, {tried[2]}`, `{pair} 1 nil, {pair} nil 1`, "late, then missing: what disturbed each attempt")
	is(`{r.Summary.Attempt} {#r.Clients}`, "1 1", "late, then missing: the attempt with a report kept")
end
print(`test_replies_sim: {tests} checks passed`)
