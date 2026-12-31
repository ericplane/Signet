--!nonstrict
-- Compares CPU time across two trees using the same 154 PerfSuite cases in one VM. Run
-- `lune run lune/perf-ab -- <A> <B> [--quick] [--case=S1,flush] [--mode=studio,interp]
-- [--rounds=12] [--target-ms=3] [--subs=3] [--threshold=0.06] [--no-aa] [--no-confirm]
-- [--suite=.] [--ballast=256] [--b-set=Name=value] [--set=Name=value]
-- [--json=out.json]` or list cases with `lune run lune/perf-ab -- --list`.
local process = require("@lune/process")
local PerfSuite = require("./lib/PerfSuite")
local args = require("./lib/Args")()

local DEFAULT_THRESHOLD = 0.06
-- Apply the threshold to the geometric mean of B/A across a mode's cases.
local GEOMEAN_THRESHOLD = PerfSuite.GEOMEAN_THRESHOLD

local trees: { string } = {}
local modes = { "studio", "interp" }
local rounds: number? = nil
local quick = false
local targetMs: number? = nil
local subs: number? = nil
local threshold = DEFAULT_THRESHOLD
local withAA, confirm = true, true
local suite = "."
local ballastMb = 256
local jsonPath: string? = nil
local filters: { string } = {}
local list = false
-- Use --b-set=Name=value for B's _G.SignetBench only. The Off check sets Mode this way.
local bSettings: { [string]: any } = {}
-- Use --set=Name=value on all sides to compare the same mode across trees.
local allSettings: { [string]: any } = {}
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == nil then
		table.insert(trees, arg)
	elseif key == "mode" then
		modes = string.split(value, ",")
	elseif key == "rounds" then
		rounds = assert(tonumber(value), "--rounds must be a number")
	elseif key == "quick" then
		quick = true
	elseif key == "subs" then
		subs = assert(tonumber(value), "--subs must be a number")
	elseif key == "target-ms" then
		targetMs = assert(tonumber(value), "--target-ms must be a number")
	elseif key == "threshold" then
		threshold = assert(tonumber(value), "--threshold must be a fraction (0.06 = 6 %)")
	elseif key == "no-aa" then
		withAA = false
	elseif key == "no-confirm" then
		confirm = false
	elseif key == "suite" then
		suite = value
	elseif key == "ballast" then
		ballastMb = assert(tonumber(value), "--ballast must be a number (MB)")
	elseif key == "json" then
		jsonPath = value
	elseif key == "case" then
		for part in string.gmatch(value, "[^,]+") do
			table.insert(filters, string.lower(part))
		end
	elseif key == "list" then
		list = true
	elseif key == "b-set" or key == "set" then
		local name, setting = string.match(value, "^([%w_]+)=(.*)$")
		assert(name, `--{key} expects Name=value`)
		local into = if key == "set" then allSettings else bSettings
		into[name] = tonumber(setting) or setting
	else
		error(`perf-ab: unknown option --{key} (see the usage at the top of lune/perf-ab.luau)`)
	end
end

local function matches(id: string): boolean
	if #filters == 0 then
		return true
	end
	local lower = string.lower(id)
	for _, part in filters do
		if string.find(lower, part, 1, true) then
			return true
		end
	end
	return false
end

if list then
	for _, entry in PerfSuite.SUITE do
		for _, case in entry.Cases do
			local id = `{entry.Label}: {case.Name}`
			if matches(id) then
				print(`  {id}  ({entry.Bench})`)
			end
		end
	end
	process.exit(0)
end

assert(#trees == 2, "usage: lune run lune/perf-ab -- <A tree> <B tree> [options] (lune/perf-ab.luau's header)")
rounds = rounds or (if quick then 6 else 12)
targetMs = targetMs or (if quick then 2 else 3)
local SUBS = subs or (if quick then 2 else 3)
local roundCount = rounds :: number
assert(roundCount >= 5, "--rounds must be at least 5")

local treeA, treeB = PerfSuite.Abs(trees[1]), PerfSuite.Abs(trees[2])
suite = PerfSuite.Abs(suite)
local started = os.clock()

local sides = {
	{ Label = "A", Tree = treeA },
}
if withAA then
	table.insert(sides, { Label = "A'", Tree = treeA })
end
table.insert(sides, { Label = "B", Tree = treeB })
local A, AA, B = 1, if withAA then 2 else nil, #sides
for _, side in sides do
	side.Host = PerfSuite.Host(side.Tree, suite)
	for name, value in allSettings do
		side.Host.Globals._G.SignetBench[name] = value
	end
	if side.Label == "B" then
		for name, value in bSettings do
			side.Host.Globals._G.SignetBench[name] = value
		end
	end
	side.Source = PerfSuite.TreeHash(side.Tree)
	local _, own = PerfSuite.TestkitOf(side.Tree, suite)
	if not own then
		print(`perf-ab: {side.Label} ({side.Tree}) has no testkit/: it runs with the suite tree's`)
	end
end

-- Give each side every position equally often over a cycle of rounds.
local ORDERS = if #sides == 3
	then { { 1, 2, 3 }, { 3, 1, 2 }, { 2, 3, 1 }, { 3, 2, 1 }, { 1, 3, 2 }, { 2, 1, 3 } }
	else { { 1, 2 }, { 2, 1 }, { 2, 1 }, { 1, 2 } }

print(
	`perf-ab: A {treeA} (src {sides[A].Source}), B {treeB} (src {sides[B].Source}); suite {suite}; {_VERSION} on`
		.. ` {process.os}; modes {table.concat(modes, ",")}; {roundCount} rounds; sample ~{targetMs} ms;`
		.. ` threshold {threshold * 100} %; A/A side {if withAA then "on" else "off"}`
)

local ballast = table.create(ballastMb)
for i = 1, ballastMb do
	ballast[i] = buffer.create(1048576)
end

type Row = {
	Mode: string,
	Group: string,
	Id: string,
	N: number,
	Us: { [string]: number }, -- median microseconds per iteration by side
	BA: number,
	AA: number?,
	Noise: number, -- fraction
	Verdict: string,
	Confirm: { BA: number, Noise: number, Verdict: string }?,
	Error: string?,
	SamplesBA: { number },
	SamplesAA: { number }?,
}

local rows: { Row } = {}
local invalid: { string } = {}

local function logs(values: { number }): { number }
	local out = table.create(#values)
	for i, v in values do
		out[i] = math.log(v)
	end
	return out
end

-- Runs `count` rounds and returns seconds per iteration for each case and side.
local function pass(cases: { any }, sizes: { [any]: number }, count: number): { [any]: { [number]: { number } } }
	local samples = {}
	for _, case in cases do
		samples[case] = {}
		for i in sides do
			samples[case][i] = {}
		end
	end
	for r = 1, count do
		-- Trying to settle the collector can leave a cycle running. Ballast keeps
		-- cycles rare enough for the median to absorb one.
		local order = ORDERS[(r - 1) % #ORDERS + 1]
		for _, case in cases do
			local best = {}
			for _ = 1, case.Subs or SUBS do
				for _, i in order do
					local value = PerfSuite.Sample(case, i, sizes[case])
					if value ~= nil and (best[i] == nil or value < best[i]) then
						best[i] = value
					end
				end
			end
			for i, value in best do
				table.insert(samples[case][i], value)
			end
		end
	end
	return samples
end

local function judge(
	samplesA: { number },
	samplesX: { number },
	samplesAA: { number }?
): (number, number, string, { number }, { number }?)
	local n = math.min(#samplesA, #samplesX)
	local ratios = table.create(n)
	for k = 1, n do
		ratios[k] = samplesX[k] / samplesA[k]
	end
	local medBA = PerfSuite.Median(ratios)
	local noise = PerfSuite.MedianHalfWidth(logs(ratios))
	local aaRatios = nil
	if samplesAA ~= nil then
		local m = math.min(#samplesA, #samplesAA)
		aaRatios = table.create(m)
		for k = 1, m do
			aaRatios[k] = samplesAA[k] / samplesA[k]
		end
		noise = math.max(noise, math.abs(math.log(PerfSuite.Median(aaRatios))))
	end
	local bar = math.max(math.log(1 + threshold), noise)
	local d = math.log(medBA)
	local verdict = if d > bar then "slower" elseif -d > bar then "faster" else "same"
	return medBA, math.exp(noise) - 1, verdict, ratios, aaRatios
end

local kernelsByMode = {}
local measuredCases = 0

-- Measures a group in one mode from setup and warm-up through timed rounds. Recheck
-- suspect cases in a fresh scope before reporting.
local function measure(mode: string, groupLabel: string, filter: (id: string) -> boolean)
	local modeStarted = os.clock()
	local cases, kernels = PerfSuite.Prepare(sides, mode, filter)
	if #cases == 0 then
		return
	end
	measuredCases += #cases
	local preparedAt = os.clock()
	kernelsByMode[mode] = kernelsByMode[mode] or kernels
	for i = 2, #sides do
		if table.concat(kernels[i], ",") ~= table.concat(kernels[1], ",") then
			table.insert(
				invalid,
				`[{mode}] the crypto kernel probe disagreed between sides ({table.concat(kernels[1], ",")} against`
					.. ` {table.concat(kernels[i], ",")}): rerun`
			)
		end
	end

	-- Warm up every side and choose the sample size from A's second run.
	PerfSuite.SamplePhase = "warm-up"
	local sizes = {}
	local runnable = {}
	for _, case in cases do
		local n0 = math.clamp(case.Iterations // 10, math.max(1, case.Min), math.max(case.Iterations, case.Min))
		for i in sides do
			PerfSuite.Sample(case, i, n0)
		end
		local t0 = os.clock()
		PerfSuite.Sample(case, A, n0)
		local wall = os.clock() - t0
		local n = math.max(case.Min, math.floor(n0 * (targetMs :: number) / 1000 / math.max(wall, 1e-6) + 0.5))
		sizes[case] = math.clamp(n, 1, math.max(case.Iterations * 2, case.Min))
		if case.Run[A] ~= nil and case.Run[B] ~= nil and (AA == nil or case.Run[AA] ~= nil) then
			table.insert(runnable, case)
		end
	end

	local warmedAt = os.clock()

	-- Once setup passes, PerfSuite.Classify treats a reference failure as an
	-- intermittent error.
	PerfSuite.SamplePhase = "rounds"
	local samples = pass(runnable, sizes, roundCount)
	local measuredAt = os.clock()
	local suspects = {}
	local byCase = {}
	for _, case in cases do
		local row: Row = {
			Mode = mode,
			Group = groupLabel,
			Id = case.Id,
			N = sizes[case],
			Us = {},
			BA = 0 / 0,
			Noise = 0 / 0,
			Verdict = "-",
			SamplesBA = {},
		}
		byCase[case] = row
		table.insert(rows, row)
		local failed, problem = PerfSuite.Classify(case, A, AA, B)
		if failed ~= nil then
			row.Verdict, row.Error = failed, problem
			continue
		end
		local s = samples[case]
		for i, side in sides do
			row.Us[side.Label] = PerfSuite.Median(s[i]) * 1e6
		end
		local medBA, noise, verdict, ratios, aaRatios = judge(s[A], s[B], if AA then s[AA] else nil)
		row.BA, row.Noise, row.Verdict, row.SamplesBA, row.SamplesAA = medBA, noise, verdict, ratios, aaRatios
		row.AA = if aaRatios then PerfSuite.Median(aaRatios) else nil
		if verdict == "slower" and confirm then
			table.insert(suspects, case)
		end
	end
	if #suspects > 0 then
		print(`  [{mode}] {#suspects} case(s) read slower: measuring them again in fresh scopes`)
		local ids = {}
		for _, case in suspects do
			ids[case.Id] = case
		end
		local fresh = PerfSuite.Prepare(sides, mode, function(id: string): boolean
			return ids[id] ~= nil
		end)
		local freshSizes = {}
		for _, case in fresh do
			freshSizes[case] = sizes[ids[case.Id]]
			for i in sides do
				PerfSuite.Sample(case, i, freshSizes[case])
			end
		end
		local again = pass(fresh, freshSizes, roundCount * 2)
		for _, case in fresh do
			local s = again[case]
			local row = byCase[ids[case.Id]]
			if #s[A] == 0 or #s[B] == 0 then
				row.Confirm = { BA = 0 / 0, Noise = 0 / 0, Verdict = "error" }
				continue
			end
			local medBA, noise, verdict = judge(s[A], s[B], if AA then s[AA] else nil)
			row.Confirm = { BA = medBA, Noise = noise, Verdict = verdict }
			if verdict ~= "slower" then
				row.Verdict = "same?" -- second pass did not reproduce the change
			end
		end
	end

	print(
		string.format(
			"\n[%s%s] kernels %s; %d of %d cases; %.1f s (set-up %.1f, warm-up %.1f, rounds %.1f)",
			mode,
			groupLabel,
			table.concat(kernels[1], ","),
			#runnable,
			#cases,
			os.clock() - modeStarted,
			preparedAt - modeStarted,
			warmedAt - preparedAt,
			measuredAt - warmedAt
		)
	)
	print(
		string.format(
			"  %-62s %9s %9s %7s %7s %7s  %s",
			"case",
			"A us",
			"B us",
			"B/A",
			if AA then "A'/A" else "",
			"noise",
			"verdict"
		)
	)
	for _, row in rows do
		if row.Mode ~= mode or row.Group ~= groupLabel then
			continue
		end
		if row.Error then
			print(
				string.format("  %-62s %s: %s", string.sub(row.Id, 1, 62), row.Verdict, string.sub(row.Error, 1, 160))
			)
			continue
		end
		local extra = ""
		if row.Confirm then
			extra = string.format("  (again: %.3f, %s)", row.Confirm.BA, row.Confirm.Verdict)
		end
		print(
			string.format(
				"  %-62s %9.2f %9.2f %7.3f %7s %6.1f%%  %s%s",
				string.sub(row.Id, 1, 62),
				row.Us.A,
				row.Us.B,
				row.BA,
				if row.AA then string.format("%.3f", row.AA) else "",
				row.Noise * 100,
				row.Verdict,
				extra
			)
		)
	end
end

-- Run startup cases last so their module graphs and native code cannot affect the other
-- timings.
for _, group in { { Label = "", Isolated = false }, { Label = ", start-up", Isolated = true } } do
	for _, mode in modes do
		PerfSuite.SettleCollector()
		measure(mode, group.Label, function(id: string): boolean
			return matches(id) and PerfSuite.IsIsolated(id) == group.Isolated
		end)
	end
end
assert(measuredCases > 0, "--case matched no case of the suite (--list shows them)")

table.clear(ballast)

local counts = {}
local slower, errors, drift = {}, {}, {}
local perMode: { [string]: { PerfSuite.GeomeanRow } } = {}
local maxAA = 0
for _, row in rows do
	counts[row.Verdict] = (counts[row.Verdict] or 0) + 1
	if row.Verdict == "slower" then
		table.insert(slower, `[{row.Mode}] {row.Id}: B/A {string.format("%.3f", row.BA)}`)
	elseif row.Verdict == "error" then
		table.insert(errors, `[{row.Mode}] {row.Id}: {row.Error}`)
	end
	if row.BA == row.BA and row.Error == nil then
		perMode[row.Mode] = perMode[row.Mode] or {}
		table.insert(perMode[row.Mode], { BA = row.BA, RatiosBA = row.SamplesBA, AA = row.AA })
	end
	if row.AA and row.AA == row.AA then
		maxAA = math.max(maxAA, math.abs(row.AA - 1))
	end
end
print("")
local geomeans = {}
for _, mode in modes do
	if perMode[mode] then
		local geomean, aaMean, bar, count, gated, fails = PerfSuite.GeomeanGate(perMode[mode])
		geomeans[mode] = geomean
		print(
			string.format(
				"perf-ab [%s]: geometric mean B/A %.3f over %d cases (A'/A %s; %s)",
				mode,
				geomean,
				count,
				if aaMean then string.format("%.3f", aaMean) else "-",
				if gated
					then string.format(
						"the gate: %.3f, the larger of %.2f and this run's noise",
						bar,
						1 + GEOMEAN_THRESHOLD
					)
					else `not gated: fewer than {PerfSuite.GEOMEAN_MIN_CASES} cases`
			)
		)
		if fails then
			table.insert(
				drift,
				`[{mode}] the geometric mean B/A {string.format("%.3f", geomean)} over {count} cases (bar {string.format(
					"%.3f",
					bar
				)})`
			)
		end
	end
end
local parts = {}
for _, verdict in { "faster", "same", "same?", "slower", "skipped", "error" } do
	if counts[verdict] then
		table.insert(parts, `{counts[verdict]} {verdict}`)
	end
end
print(
	`perf-ab: {table.concat(parts, ", ")}; largest |A'/A - 1| {string.format("%.1f", maxAA * 100)} %; {math.floor(
		(os.clock() - started) * 10
	) / 10} s`
)

if jsonPath then
	local out = {
		Tool = "lune/perf-ab",
		A = { Tree = treeA, Source = sides[A].Source },
		B = { Tree = treeB, Source = sides[B].Source },
		Suite = suite,
		Lune = _VERSION,
		OS = process.os,
		Modes = modes,
		Rounds = roundCount,
		TargetMs = targetMs,
		Threshold = threshold,
		AA = withAA,
		Kernels = kernelsByMode,
		Geomeans = geomeans,
		GeomeanThreshold = GEOMEAN_THRESHOLD,
		Invalid = invalid,
		Rows = {},
	}
	for _, row in rows do
		table.insert(out.Rows, {
			Mode = row.Mode,
			Id = row.Id,
			N = row.N,
			Us = row.Us,
			BA = if row.BA == row.BA then row.BA else nil,
			AA = row.AA,
			Noise = if row.Noise == row.Noise then row.Noise else nil,
			Verdict = row.Verdict,
			Confirm = row.Confirm,
			Error = row.Error,
			RatiosBA = row.SamplesBA,
			RatiosAA = row.SamplesAA,
		})
	end
	PerfSuite.WriteJson(jsonPath, out)
	print(`perf-ab: wrote {jsonPath}`)
end

for _, problem in invalid do
	print("  INVALID " .. problem)
end
for _, problem in errors do
	print("  ERROR " .. problem)
end
for _, problem in slower do
	print("  SLOWER " .. problem)
end
for _, problem in drift do
	print("  SLOWER " .. problem)
end
if #errors > 0 or #invalid > 0 then
	print("perf-ab: FAIL (a case failed on B, or on the reference while the rounds ran: the run is invalid)")
	process.exit(2)
end
if #slower > 0 or #drift > 0 then
	local why = {}
	if #slower > 0 then
		table.insert(why, "a case slower beyond the threshold and its noise, in both passes")
	end
	if #drift > 0 then
		table.insert(why, "a mode's geometric mean beyond its bar")
	end
	print(`perf-ab: FAIL ({table.concat(why, "; ")}; bench/gates/README.md)`)
	process.exit(1)
end
print("perf-ab: PASS (no case slower)")
