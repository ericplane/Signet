--!nonstrict
-- Checks performance verdicts, budget comparisons and hot-path coverage. Run `lune run
-- lune/check-perfgate [--only=rules|shield|coverage] [--tree=.] [--verbose]`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local PerfSuite = require("./lib/PerfSuite")
local Ledger = require("./lib/Ledger")
local args = require("./lib/Args")()

local only: string? = nil
local tree = "."
local verbose = false
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "only" then
		assert(value == "rules" or value == "shield" or value == "coverage", "--only must be rules, shield or coverage")
		only = value
	elseif key == "tree" then
		tree = value
	elseif key == "verbose" then
		verbose = true
	else
		error(`unknown argument {arg} (use --only= --tree= --verbose)`)
	end
end

local started = os.clock()
local failures: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failures, what)
	end
	if verbose or not ok then
		print(`  {if ok then "ok  " else "FAIL"} {what}`)
	end
end

local function rows(count: number, ba: number, aa: number?, spread: number?): { PerfSuite.GeomeanRow }
	local out = {}
	for k = 1, count do
		local ratios = {}
		for r = 1, 12 do
			-- A symmetric spread keeps the median at the case's B/A ratio.
			ratios[r] = ba * (1 + (spread or 0.02) * (if r % 2 == 0 then 1 else -1) * ((r % 5) / 4))
		end
		out[k] = { BA = ba, RatiosBA = ratios, AA = aa }
	end
	return out
end

local function rules()
	print("check-perfgate: rules")
	-- Two runs against the same source gave ratios of 1.031 and 1.037 while the
	-- references differed by factors of 1.059 and 0.943.
	local _, _, _, count, gated, fails = PerfSuite.GeomeanGate(rows(2, 1.031, 1.059))
	check(count == 2 and not gated and not fails, "geometric mean: 2 cases at 1.031 are not gated (a --case filter)")
	_, _, _, _, gated, fails = PerfSuite.GeomeanGate(rows(2, 1.037, 0.943))
	check(not gated and not fails, "geometric mean: 2 cases at 1.037 are not gated")
	local geomean
	geomean, _, _, count, gated, fails = PerfSuite.GeomeanGate(rows(70, 1.05, 1.0, 0.03))
	check(gated and fails and math.abs(geomean - 1.05) < 1e-9, "geometric mean: 70 cases at 1.05 (A'/A 1.00) fail")
	_, _, _, _, gated, fails = PerfSuite.GeomeanGate(rows(70, 1.02, 1.0))
	check(gated and not fails, "geometric mean: 70 cases at 1.02 pass")
	_, _, _, _, gated, fails = PerfSuite.GeomeanGate(rows(12, 1.04, 1.05))
	check(gated and not fails, "geometric mean: 12 cases at 1.04 with the run's A'/A at 1.05 pass (its own noise)")
	_, _, _, _, gated, fails = PerfSuite.GeomeanGate(rows(12, 1.04, 1.0, 0.01))
	check(gated and fails, "geometric mean: 12 cases at 1.04, quiet, A'/A 1.00 fail")

	local function case(errorA: string?, phaseA: string?, errorB: string?, errorAA: string?): any
		return { Error = { errorA, errorAA, errorB }, Phase = { phaseA, if errorAA then "rounds" else nil, nil } }
	end
	local verdict = PerfSuite.Classify(case("run failed", "rounds"), 1, 2, 3)
	check(verdict == "error", "classify: the reference failing while the rounds ran is an error (the run is invalid)")
	verdict = PerfSuite.Classify(case("run failed", "warm-up"), 1, 2, 3)
	check(verdict == "skipped", "classify: the reference failing to warm a case up lacks it (skipped)")
	verdict = PerfSuite.Classify(case("set-up failed", "set-up"), 1, 2, 3)
	check(verdict == "skipped", "classify: the reference failing to set a case up lacks it (skipped)")
	verdict = PerfSuite.Classify(case(nil, nil, "run failed"), 1, 2, 3)
	check(verdict == "error", "classify: B failing is an error")
	verdict = PerfSuite.Classify(case(nil, nil, nil, "run failed"), 1, 2, 3)
	check(verdict == "error", "classify: A' failing is an error")
	verdict = PerfSuite.Classify(case(nil, nil, nil, nil), 1, 2, 3)
	check(verdict == nil, "classify: no side failing compares")

	-- The budgets must catch 20,008 extra bytes per player or three extra native units
	-- in one module.
	check(Ledger.MemoryLimit(565742) < 565742 + 20008, "memory: + 20,008 B per player is over budget")
	check(Ledger.MemoryLimit(565742) < 565742 + 1200, "memory: + 1.2 KB per player is over budget")
	check(Ledger.MemoryLimit(13117) >= 13119, "memory: + 2 B per definition (three processes' noise) is inside")
	check(Ledger.MemoryLimit(13117) < 13117 + 655, "memory: + 655 B per definition is over budget")
	check(Ledger.NativeLimit(128) < 131, "native: + 3 units in a module is over budget")
	check(Ledger.NativeLimit(1655) < 1656, "native: + 1 unit in total is over budget")
	check(Ledger.WireLimit(13.075, true) >= 13.142, "wire: a row with drops tolerates the load's 13.142 against 13.075")
	check(Ledger.WireLimit(13.075, true) < 13.075 + 1, "wire: a row with drops still fails at + 1 B per message")
	check(Ledger.WireLimit(10.339, false) < 10.34, "wire: a loss-free row is exact")

	local suiteCases = 0
	for _, entry in PerfSuite.SUITE do
		suiteCases += #entry.Cases
	end
	local root = PerfSuite.Abs(tree)
	local readme, header = fs.readFile(root .. "/bench/gates/README.md"), fs.readFile(root .. "/lune/perf-ab.luau")
	local statements = {
		{ "bench/gates/README.md", readme, "| (%d+) cases: the hot paths" },
		{ "bench/gates/README.md", readme, "CPU on (%d+) cases" },
		{ "bench/gates/README.md", readme, "PerfSuite%.luau`, (%d+) cases" },
		{ "lune/perf-ab.luau", header, "same (%d+) PerfSuite cases" },
	}
	for _, stated in statements do
		local file, found = stated[1], 0
		for count in string.gmatch(stated[2], stated[3]) do
			found += 1
			check(tonumber(count) == suiteCases, `suite size: {file} says {count} cases, the suite has {suiteCases}`)
		end
		check(found > 0, `suite size: no "{stated[3]}" in {file} (update lune/check-perfgate.luau)`)
	end
end

local function shield()
	print("check-perfgate: shield (Hot.bench's S7 burst receive with a 20 ms stall inside the burst)")
	local host = PerfSuite.Host(tree, ".")
	local scope = PerfSuite.Scope(host, "interp")
	local module = PerfSuite.BenchModule(host, "test/Specs/Perf/Hot.bench.luau")
	local spec = scope.Require(module)
	local st = spec.Setup(function(target)
		if type(target) == "string" then
			target = host.H.Loader.Resolve(module, target)
		end
		return scope.Require(target)
	end, "interp")
	local burst
	for _, c in spec.Cases do
		if c.Name == "S7 burst: server OnR of the burst (per event)" then
			burst = c
		end
	end
	assert(burst and st.Sim, "Hot.bench has no S7 burst receive case or no st.Sim")
	local sim = st.Sim
	local stall = false
	sim.Server.Small.On(function()
		if stall then
			stall = false
			local t0 = os.clock()
			while os.clock() - t0 < 0.02 do
			end
		end
	end)
	stall = true
	local ok, problem = pcall(burst.Run, st, 1)
	check(ok, `the burst receive survives a 20 ms stall inside the burst{if ok then "" else ": " .. tostring(problem)}`)
	-- At the default 8 ms per Heartbeat, the same stall must defer the burst.
	sim.ServerNet.Configure({ Server = { ShieldCpu = 0.008 } })
	stall = true
	local okShield, why = pcall(burst.Run, st, 1)
	check(
		not okShield and string.find(tostring(why), "burst events", 1, true) ~= nil,
		"control: with the shield at 8 ms the same stall defers the burst (so the first check is real)"
	)
	sim.Destroy()
end

-- Each probe names the file, the first line of the function or branch and a label. The
-- timed suite must reach all of them.
local PROBES = {
	{ "src/Sched/Fanout.luau", "function Fanout.FireAll(", "server FireAll" },
	{ "src/Sched/Fanout.luau", "function Fanout.Fire(", "server Fire (unicast)" },
	{ "src/Sched/Datagram.luau", "function Datagram.WriteStructB(", "Latest send (LatestKey slots)" },
	{ "src/Sched/Datagram.luau", "function Datagram.Pack(", "datagram packing (Latest, Unreliable)" },
	{ "src/Sched/LatestRx.luau", "function LatestRx.AcceptLatest(", "Latest receive" },
	{ "src/Rpc/Rpc.luau", "function Rpc.Invoke(", "Net.Call: the client's call" },
	{ "src/Rpc/Rpc.luau", "function Rpc.OnRequest(", "Net.Call: the server's request" },
	{ "src/Rpc/Rpc.luau", "function Rpc.OnResponse(", "Net.Call: the client's response" },
	{ "src/Gate/Gate.luau", "function Gate.OnR(", "server receive, reliable" },
	{ "src/Gate/Gate.luau", "function Gate.OnU(", "server receive, unreliable" },
	{ "src/Session/Client.luau", "function Client.OnR(", "client receive, reliable" },
	{ "src/Session/Client.luau", "function Client.OnB(", "client receive, broadcast" },
	{ "src/Session/Client.luau", "function Client.OnV(", "client receive, unreliable broadcast" },
	{ "src/Sched/Flush.luau", "function Flush.Heartbeat(", "the flush" },
	{ "src/Features/Values.luau", "function Values.Set(", "Net.Value Set" },
	{ "src/Codec/Delta.luau", "function Delta.Encode(", "delta encode" },
	{ "src/Schema/Define.luau", "function Define.Define(", "start-up: Net.Define" },
	{ "src/Runtime.luau", "function Runtime.Start(", "start-up: a runtime's start" },
	{ "src/Wire/Handshake.luau", "function Handshake.HelloShape(", "the handshake" },
	{
		"src/Sched/Stream.luau",
		"\tif not checked and not plainStruct(codec, v, left) then",
		"struct send, protected path",
	},
	{ "src/Codec/Writer.luau", "local function writeDatatype(", "datatype encode (Color3, UDim2, ...)" },
	{ "src/Codec/Reader.luau", "local function readDatatype(", "datatype decode (Color3, UDim2, ...)" },
	{ "src/Codec/Writer.luau", "local function writeCFrame(", "CFrame encode" },
	{ "src/Codec/Reader.luau", "local function readCFrame(", "CFrame decode" },
	{ "src/Codec/Writer.luau", "\telseif op == NUMSEQ or op == COLSEQ then", "sequence encode" },
	{ "src/Codec/Reader.luau", "\t\tlocal list = kps :: { { number } }", "sequence decode" },
	{ "src/Codec/Writer.luau", "\tif tag ~= nil then", "CFrame encode, aligned tag" },
	{ "src/Codec/Reader.luau", "\t\tif tag < 24 then", "CFrame decode, aligned tag" },
	{ "src/Codec/Writer.luau", "\t\tlocal bits = p.QuatBits", "CFrame encode, Quat" },
	{ "src/Codec/Reader.luau", '\tif mode == "Quat" then', "CFrame decode, Quat" },
}

-- Inserts `statement` after the signature starting at `anchor`. Matching parentheses
-- locate its last line.
local function probeAfter(text: string, anchor: string, statement: string): string?
	local lines = string.split(text, "\n")
	for i, line in lines do
		if string.sub(line, 1, #anchor) == anchor then
			local depth = 0
			for j = i, math.min(#lines, i + 40) do
				for char in string.gmatch(lines[j], "[%(%)]") do
					depth += if char == "(" then 1 else -1
				end
				if depth == 0 then
					table.insert(lines, j + 1, statement)
					return table.concat(lines, "\n")
				end
			end
			return nil
		end
	end
	return nil
end

local function copyTree(from: string, to: string)
	if not fs.isDir(to) then
		fs.writeDir(to)
	end
	for _, name in fs.readDir(from) do
		local source, target = from .. "/" .. name, to .. "/" .. name
		if fs.isDir(source) then
			copyTree(source, target)
		else
			fs.writeFile(target, fs.readFile(source))
		end
	end
end

local function coverage()
	print("check-perfgate: coverage (every probed hot entry point reached by a timed suite case, interp)")
	local root = PerfSuite.Abs(tree)
	local probeTree = PerfSuite.Abs(".cache/perfgate/coverage")
	if fs.isDir(probeTree) then
		fs.removeDir(probeTree)
	end
	fs.writeDir(probeTree)
	copyTree(root .. "/src", probeTree .. "/src")
	fs.writeFile(probeTree .. "/default.project.json", fs.readFile(root .. "/default.project.json"))
	local byFile = {}
	for index, probe in PROBES do
		byFile[probe[1]] = byFile[probe[1]] or {}
		table.insert(byFile[probe[1]], index)
	end
	for file, indexes in byFile do
		local path = probeTree .. "/" .. file
		local text = fs.readFile(path)
		for _, index in indexes do
			local probe = PROBES[index]
			local statement =
				`do local __pg = _G.__SignetPerfCoverage if __pg then __pg[{index}] = (__pg[{index}] or 0) + 1 end end`
			local probed = probeAfter(text, probe[2], statement)
			if probed == nil then
				check(
					false,
					`probe {probe[3]}: no line starting "{probe[2]}" in {file} (update PROBES in lune/check-perfgate.luau)`
				)
			else
				text = probed
			end
		end
		fs.writeFile(path, text)
	end
	local host = PerfSuite.Host(probeTree, root)
	local counters = {}
	host.Globals._G.__SignetPerfCoverage = counters
	local cases = PerfSuite.Prepare({ { Host = host } }, "interp")
	local reached: { [number]: { string } } = {}
	for _, case in cases do
		table.clear(counters)
		if case.Run[1] == nil then
			check(false, `case {case.Id} did not set up on the probe tree: {case.Error[1]}`)
			continue
		end
		local value = PerfSuite.Sample(case, 1, math.max(1, case.Min))
		if value == nil then
			check(false, `case {case.Id} failed on the probe tree: {case.Error[1]}`)
			continue
		end
		for index in counters do
			reached[index] = reached[index] or {}
			table.insert(reached[index], case.Id)
		end
	end
	host.Globals._G.__SignetPerfCoverage = nil
	for index, probe in PROBES do
		local list = reached[index] or {}
		check(#list > 0, `{probe[3]} ({probe[2]}...): reached by {#list} timed case(s)`)
		if verbose and #list > 0 then
			print(`        e.g. {table.concat(list, "; ", 1, math.min(3, #list))}`)
		end
	end
	print(`  {#cases} cases, {#PROBES} probes`)
end

if only == nil or only == "rules" then
	rules()
end
if only == nil or only == "shield" then
	shield()
end
if only == nil or only == "coverage" then
	coverage()
end

local seconds = math.floor((os.clock() - started) * 10) / 10
if #failures > 0 then
	print(`check-perfgate: FAIL ({#failures} of the checks; {seconds} s; bench/gates/README.md)`)
	process.exit(1)
end
print(`check-perfgate: PASS ({seconds} s)`)
