--!nonstrict
-- Run the local checks with
-- `lune run lune/test-all -- [--only=specs,types] [--skip=format,lint] [--fail-fast]`.
-- The luau-lsp checks cover runtime fixtures with -- ERR markers and shared CLI modules
-- under Lune and Roblox. Class generation uses the same tool's definitions.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("./lib/Tools")
local args = require("./lib/Args")()

local only, skip = nil, {}
local failFast = false
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "only" then
		only = {}
		for name in string.gmatch(value, "[^,]+") do
			only[name] = true
		end
	elseif key == "skip" then
		for name in string.gmatch(value, "[^,]+") do
			skip[name] = true
		end
	elseif key == "fail-fast" then
		failFast = true
	else
		error("unknown argument " .. arg .. " (use --only=a,b --skip=a,b --fail-fast)")
	end
end

local function existing(dirs: { string }): { string }
	local out = {}
	for _, dir in dirs do
		if fs.isDir(dir) or fs.isFile(dir) then
			table.insert(out, dir)
		end
	end
	return out
end

local function lune(script: string, args: { string }?)
	local argv = { "run", script }
	if args and #args > 0 then
		table.insert(argv, "--")
		for _, arg in args do
			table.insert(argv, arg)
		end
	end
	local result = Tools.Run("lune", argv, { inherit = true })
	return result.ok, if result.ok then nil else `exit code {result.code}`
end

local function tool(name: string, args: { string })
	local result = Tools.Run(name, args, { inherit = true })
	if result.code == -1 then
		return false, `{name} is not installed (rokit install)`
	end
	return result.ok, if result.ok then nil else `exit code {result.code}`
end

local SKIP_DIRS = {
	research = true,
	DevPackages = true,
	Packages = true,
	ServerPackages = true,
	node_modules = true,
	vendor = true,
	[".git"] = true,
	[".cache"] = true,
	[".scratch"] = true,
	["test-results"] = true,
}

local function findProjects(): { string }
	local found = {}
	local function walk(dir: string, depth: number)
		local names = fs.readDir(dir)
		table.sort(names)
		for _, name in names do
			local path = if dir == "." then name else dir .. "/" .. name
			if fs.isDir(path) then
				if not SKIP_DIRS[name] and depth < 4 and not fs.isFile(path .. "/package.json") then
					walk(path, depth + 1)
				end
			elseif string.sub(name, -13) == ".project.json" then
				table.insert(found, path)
			end
		end
	end
	walk(".", 0)
	return found
end

local function rojoBuilds()
	local projects = findProjects()
	if #projects == 0 then
		return nil, "no *.project.json"
	end
	local outDir = ".cache/builds"
	if not fs.isDir(outDir) then
		fs.writeDir(outDir)
	end
	local failures = {}
	for _, project in projects do
		local ok, decoded = pcall(serde.decode, "json", fs.readFile(project))
		if not ok then
			table.insert(failures, project .. " (invalid JSON)")
			continue
		end
		local isPlace = decoded.tree and decoded.tree["$className"] == "DataModel"
		local outName = string.gsub(string.gsub(project, "%.project%.json$", ""), "[/\\]", "_")
		local output = `{outDir}/{outName}{if isPlace then ".rbxl" else ".rbxm"}`
		local result = Tools.Run("rojo", { "build", project, "-o", output })
		if result.ok then
			print(`  built {project} -> {output}`)
		else
			print(`  FAILED {project}\n{result.stdout}{result.stderr}`)
			table.insert(failures, project)
		end
	end
	if #failures > 0 then
		return false, table.concat(failures, ", ")
	end
	return true, `{#projects} project(s)`
end

-- Match the release channels in scripts/release/versions.py even without Python. When
-- Python is available, the release check also runs that script.
local SNIPPET_FILES = {
	"README.md",
	"docs/guide/getting-started.md",
	"docs/guide/guards.md",
	"docs/guide/cli.md",
}
local SNIPPET_PACKAGES = { signet = true, ["signet-guards"] = true }
local function versionSync()
	if not fs.isFile("src/Version.luau") then
		return nil, "no src/Version.luau"
	end
	local expected = string.match(fs.readFile("src/Version.luau"), 'Package%s*=%s*"([^"]+)"')
	if expected == nil then
		return false, "no Package version in src/Version.luau"
	end
	local sources: { { label: string, value: string? } } = {}
	local function decode(path: string, format: "toml" | "json"): any
		if not fs.isFile(path) then
			return nil
		end
		return serde.decode(format, fs.readFile(path))
	end
	for _, path in { "wally.toml", "guards/wally.toml" } do
		local wally = decode(path, "toml")
		table.insert(sources, { label = `{path} version`, value = wally and wally.package and wally.package.version })
	end
	for _, path in { "types/package.json", "types/guards/package.json" } do
		local npm = decode(path, "json")
		table.insert(sources, { label = `{path} version`, value = npm and npm.version })
	end
	local testkit = "testkit/init.luau"
	table.insert(sources, {
		label = `{testkit} VERSION`,
		value = if fs.isFile(testkit) then string.match(fs.readFile(testkit), 'VERSION%s*=%s*"([^"]+)"') else nil,
	})
	for _, path in SNIPPET_FILES do
		if fs.isFile(path) then
			local lineNumber = 0
			for line in string.gmatch(fs.readFile(path) .. "\n", "([^\n]*)\n") do
				lineNumber += 1
				for package, version in string.gmatch(line, "ericplane/(signet[%-%w]*)@([%w%.%+%-]*%w)") do
					if SNIPPET_PACKAGES[package] then
						table.insert(sources, { label = `{path}:{lineNumber} ericplane/{package}@`, value = version })
					end
				end
			end
		end
	end
	local problems = {}
	for _, source in sources do
		if source.value == nil then
			table.insert(problems, `{source.label} missing`)
		elseif source.value ~= expected then
			table.insert(problems, `{source.label} says {source.value}`)
		end
	end
	if #problems > 0 then
		return false, `src/Version.luau says {expected}; {table.concat(problems, "; ")}`
	end
	return true, `{expected} ({#sources + 1} sources)`
end

-- Check versions across all channels and run the release scripts' unit tests.
local function releaseScripts()
	local python, prefix, version = Tools.Python(11)
	if python == nil then
		local message = `Python 3.11+ not found (tried {version}; set PYTHON)`
		if process.env.SIGNET_REQUIRE_PYTHON == "1" then
			return false, message
		end
		return nil, message
	end
	local env = { PYTHONDONTWRITEBYTECODE = "1", PYTHONIOENCODING = "utf-8" }
	local runs = {
		{ "scripts/release/versions.py" },
		{ "-m", "unittest", "discover", "-s", "scripts/release", "-p", "test_*.py" },
	}
	for _, run in runs do
		local argv = table.clone(prefix)
		for _, arg in run do
			table.insert(argv, arg)
		end
		local ok, result = pcall(process.exec, python, argv, { env = env, stdio = "inherit" })
		if not ok or not result.ok then
			return false, `{table.concat(run, " ")} failed`
		end
	end
	return true, version
end

local function docsUpToDate()
	local scratch = ".cache/docs-check"
	if fs.isDir(scratch) then
		fs.removeDir(scratch)
	end
	local ok = lune("cli/signet", { "docs", "all", "--verify", "--dir", scratch })
	if not ok then
		return false, "signet docs all --verify failed"
	end
	local stale = {}
	for _, name in fs.readDir(scratch) do
		local committed = "docs/guide/reference/" .. name
		if not fs.isFile(committed) or fs.readFile(committed) ~= fs.readFile(scratch .. "/" .. name) then
			table.insert(stale, name)
		end
	end
	fs.removeDir(scratch)
	if #stale > 0 then
		return false, `stale: {table.concat(stale, ", ")} (lune run cli/signet docs all)`
	end
	return true, "reference pages up to date"
end

local formatDirs = existing({
	"src",
	"testkit",
	"guards",
	"test",
	"scripts",
	"lune",
	"bench",
	"cli",
	"tools",
})
local lintDirs = existing({ "src", "testkit", "guards", "test", "scripts", "bench" })

local STEPS = {
	{
		name = "syntax",
		run = function()
			return lune("lune/check-syntax")
		end,
	},
	{
		name = "tree",
		run = function()
			-- Include every place project at the root, such as test.project.json and
			-- bench.project.json.
			local failed = {}
			local count = 0
			for _, name in fs.readDir(".") do
				if string.sub(name, -13) == ".project.json" then
					local ok, decoded = pcall(serde.decode, "json", fs.readFile(name))
					if ok and decoded.tree and decoded.tree["$className"] == "DataModel" then
						count += 1
						if not lune("lune/check-tree", { name }) then
							table.insert(failed, name)
						end
					end
				end
			end
			if count == 0 then
				return nil, "no place project"
			end
			if #failed > 0 then
				return false, table.concat(failed, ", ")
			end
			return true, `{count} place project(s)`
		end,
	},
	{
		name = "specs",
		run = function()
			return lune("lune/run-tests")
		end,
	},
	{
		name = "types",
		run = function()
			return lune("lune/check-types")
		end,
	},
	{
		name = "cli-types",
		run = function()
			return lune("cli/check-types")
		end,
	},
	{
		name = "snippets",
		run = function()
			return lune("lune/check-snippets")
		end,
	},
	{
		name = "home",
		run = function()
			return lune("docgen/record-home", { "--check" })
		end,
	},
	{
		name = "size",
		run = function()
			return lune("lune/check-size")
		end,
	},
	{
		name = "format",
		run = function()
			local args = { "--check" }
			for _, dir in formatDirs do
				table.insert(args, dir)
			end
			return tool("stylua", args)
		end,
	},
	{
		name = "lint",
		run = function()
			local args = { "--display-style=quiet" }
			for _, dir in lintDirs do
				table.insert(args, dir)
			end
			return tool("selene", args)
		end,
	},
	{ name = "rojo", run = rojoBuilds },
	{ name = "version", run = versionSync },
	{ name = "docs", run = docsUpToDate },
	{
		name = "classes",
		run = function()
			return lune("cli/signet", { "gen", "classes", "--check" })
		end,
	},
	{
		-- Check package selection, version matching and the release binary in a scratch
		-- game.
		name = "cli",
		run = function()
			return lune("lune/check-cli")
		end,
	},
	{
		name = "crypto",
		run = function()
			return lune("lune/check-crypto")
		end,
	},
	{ name = "release", run = releaseScripts },
	{
		-- The module loaders of the specs and the benchmarks pick native code as asked
		-- and keep Luau's fastcalls.
		name = "fastcall",
		run = function()
			local ok, detail = lune("lune/test-bundle")
			if not ok then
				return ok, detail
			end
			return lune("lune/bench-fastcall")
		end,
	},
	{
		name = "bench",
		run = function()
			return lune("lune/bench-run", { "test/Helpers/Benchmarks/Smoke.luau", "--rounds=1", "--mode=interp" })
		end,
	},
	{
		name = "perf", -- allocation and startup budgets in bench/gates/README.md
		run = function()
			return lune("lune/check-perf")
		end,
	},
	{
		name = "wire", -- bytes per message by entry and scenario
		run = function()
			return lune("lune/check-wire")
		end,
	},
	{
		name = "loopback", -- delivery frames and memory per player and define
		run = function()
			return lune("lune/check-loopback")
		end,
	},
	{
		name = "off", -- Off costs at most as much as Integrity
		run = function()
			return lune("lune/check-off")
		end,
	},
	{
		name = "native", -- ladder2 native units per module and in total
		run = function()
			return lune("lune/check-native")
		end,
	},
	{
		name = "ledger", -- baseline hashes in bench/gates/LEDGER.md
		run = function()
			return lune("lune/check-ledger")
		end,
	},
	{
		name = "perfgate", -- checks for the performance rules themselves
		run = function()
			return lune("lune/check-perfgate")
		end,
	},
}

local stepNames, known = {}, {}
for _, step in STEPS do
	table.insert(stepNames, step.name)
	known[step.name] = true
end
for _, names in { only or {}, skip } do
	for name in names do
		if not known[name] then
			error(`unknown step {name} (steps: {table.concat(stepNames, ", ")})`)
		end
	end
end

local results = {}
local anyFailed = false
for _, step in STEPS do
	if (only and not only[step.name]) or skip[step.name] then
		continue
	end
	print(`\n==> {step.name}`)
	local started = os.clock()
	local okCall, ok, detail = pcall(step.run)
	if not okCall then
		ok, detail = false, tostring(ok)
	end
	local status = if ok == nil then "SKIP" elseif ok then "PASS" else "FAIL"
	if status == "FAIL" then
		anyFailed = true
	end
	table.insert(results, { name = step.name, status = status, detail = detail, seconds = os.clock() - started })
	if failFast and status == "FAIL" then
		break
	end
end

if #results == 0 then
	error("no steps selected (check --only and --skip)")
end
print("\nSignet test-all")
for _, entry in results do
	print(
		string.format(
			"  %-9s %-4s %7.1fs  %s",
			entry.name,
			entry.status,
			entry.seconds,
			if entry.detail then tostring(entry.detail) else ""
		)
	)
end
process.exit(if anyFailed then 1 else 0)
