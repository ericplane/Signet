--!nonstrict
-- Runs a benchmark module under Lune with fastcalls enabled. Use
-- `lune run lune/bench-run -- <module> [--mode=interp|native|studio|both|all]
-- [--rounds=5] [--project=test.project.json] [--json=bench-results/name.json]
-- [--case=substring] [--native-on=Sched.Fanout,Runtime]
-- [--native-off=Security.X25519] [--set=Name=value]`.
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local makeHost = require("./test-host")
local Bundle = require("./bundle")
local Provenance = require("./lib/BenchProvenance")
local PerfSuite = require("./lib/PerfSuite")
local args = require("./lib/Args")()

-- In Studio mode, --native-on and --native-off override the modules' own directives.
local override: { [string]: boolean } = {}

local function parseOverride(value: string, on: boolean, into: { [string]: boolean })
	for name in string.gmatch(value, "[^,]+") do
		into[(string.gsub(name, "/", "."))] = on
	end
end

-- The benchmark reads --set=Name=value through _G.SignetBench.Name.
local settings: { [string]: any } = {}
local target = nil
local mode = "both"
local rounds = 5
local project = "test.project.json"
local jsonPath = nil
local caseFilter = nil
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=(.*)$")
	if key == "native-on" or key == "native-off" then
		parseOverride(value, key == "native-on", override)
	elseif key == "set" then
		local name, setting = string.match(value, "^([%w_]+)=(.*)$")
		assert(name, "--set expects Name=value")
		settings[name] = tonumber(setting) or setting
	elseif key == "mode" then
		mode = value
	elseif key == "rounds" then
		rounds = assert(tonumber(value), "--rounds must be a number")
	elseif key == "project" then
		project = value
	elseif key == "json" then
		jsonPath = value
	elseif key == "case" then
		caseFilter = value
	elseif key == nil then
		target = arg
	else
		error("unknown option --" .. key)
	end
end
assert(target, "usage: lune run lune/bench-run -- <module path> [--mode=interp|native|studio|both|all] [--rounds=5]")

local host = makeHost({ Project = project })
host.Globals._G.SignetBench = settings
host.H.Output.Echo = true

local function findModule(spec: string)
	local normalized = string.gsub(spec, "\\", "/")
	if fs.isFile(normalized) then
		for instance, path in host.H.SourcePaths do
			if string.gsub(path, "\\", "/") == normalized then
				return instance
			end
		end
		error(`{spec} is not part of {project}'s tree (pass --project=<the project that syncs it>)`)
	end
	local node = host.Game
	for part in string.gmatch(spec, "[^%.]+") do
		local nextNode = if node == host.Game
			then host.H.FindService(part) or node:FindFirstChild(part)
			else node:FindFirstChild(part)
		assert(nextNode, `no instance {part} under {node:GetFullName()}`)
		node = nextNode
	end
	return node
end

local module = findModule(target)

local modes = if mode == "both"
	then { "interp", "native" }
	elseif mode == "all" then { "interp", "native", "studio" }
	else { mode }

local function median(list)
	local sorted = table.clone(list)
	table.sort(sorted)
	local n = #sorted
	if n % 2 == 1 then
		return sorted[(n + 1) // 2]
	end
	return (sorted[n // 2] + sorted[n // 2 + 1]) / 2
end

local results = {
	FormatVersion = 2,
	Module = target,
	Rounds = rounds,
	Provenance = Provenance.Begin(host, project, {
		Arguments = args,
		Settings = settings,
		NativeOverrides = override,
		CaseFilter = caseFilter,
		Samples = "each sample is one benchmark round; CallPath excludes frame/setup and uses a trimmed mean",
	}),
	Modes = {},
}
print(Provenance.Line(results.Provenance, modes, rounds))
for _, currentMode in modes do
	assert(
		currentMode == "interp" or currentMode == "native" or currentMode == "studio",
		"--mode must be interp, native, studio, both or all"
	)
	local scope = Bundle.Scope(host, {
		Native = if currentMode == "studio" then "Directive" else currentMode == "native",
		Override = if next(override) ~= nil then override else nil,
	})
	PerfSuite.Live(host, scope)
	local spec = scope.Require(module)
	assert(type(spec) == "table" and type(spec.Cases) == "table", "bench module must return { Cases = { ... } }")
	local cases = {}
	for _, case in spec.Cases do
		if not caseFilter or string.find(case.Name, caseFilter, 1, true) then
			table.insert(cases, case)
		end
	end
	assert(#cases > 0, "--case did not match any benchmark case")
	local requireFn = function(target)
		if type(target) == "string" then
			target = host.H.Loader.Resolve(module, target)
		end
		return scope.Require(target)
	end
	local state = if spec.Setup then spec.Setup(requireFn, currentMode) else nil
	local samples = {}
	for _, case in cases do
		samples[case.Name] = { ns = {}, kb = {} }
		case.Run(state, math.max(1, (case.Iterations or 1000) // 10)) -- warm-up
	end
	for _ = 1, rounds do
		for _, case in cases do
			local iterations = case.Iterations or 1000
			local before = collectgarbage("count")
			local started = os.clock()
			local reported = case.Run(state, iterations)
			local elapsed = if type(reported) == "number" then reported else os.clock() - started
			local allocated = collectgarbage("count") - before
			table.insert(samples[case.Name].ns, elapsed / iterations * 1e9)
			table.insert(samples[case.Name].kb, math.max(0, allocated) / iterations * 1000)
		end
	end
	local rows = {}
	print(`\n{spec.Name or target} [{currentMode}]  ({rounds} rounds)`)
	print(string.format("  %-40s %14s %14s %16s", "case", "min ns/iter", "median ns/iter", "KB / 1k iter"))
	for _, case in cases do
		local data = samples[case.Name]
		local row = {
			Name = case.Name,
			Iterations = case.Iterations or 1000,
			MinNs = math.min(table.unpack(data.ns)),
			MedianNs = median(data.ns),
			KbPer1k = median(data.kb),
			SamplesNs = data.ns,
			SamplesKbPer1k = data.kb,
		}
		table.insert(rows, row)
		print(string.format("  %-40s %14.1f %14.1f %16.2f", case.Name, row.MinNs, row.MedianNs, row.KbPer1k))
	end
	results.Modes[currentMode] = rows
end

Provenance.Finish(host, results.Provenance)

if jsonPath then
	local dir = string.match(jsonPath, "^(.*)/[^/]+$")
	if dir and not fs.isDir(dir) then
		fs.writeDir(dir)
	end
	fs.writeFile(jsonPath, serde.encode("json", results, true))
	print("\nwrote " .. jsonPath)
end
assert(results.Provenance.Stable, "benchmark inputs changed during the run; results are not comparable")
