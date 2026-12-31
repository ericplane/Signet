--!strict
-- Runs Signet's schema tools. Use `signet <command>` from the release built by
-- lune/pack-cli or `lune run cli/signet <command>` from a checkout. The class generator
-- uses the pinned luau-lsp definitions.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local stdio = require("@lune/stdio")
local task = require("@lune/task")

local ByteCost = require("./lib/ByteCost")
local ByteNet = require("./lib/ByteNet")
local Blink = require("./lib/Blink")
local Check = require("./lib/Check")
local ClassGen = require("./lib/ClassGen")
local Emit = require("./lib/Emit")
local Flowchart = require("./lib/Flowchart")
local Fuzz = require("./lib/Fuzz")
local Json = require("./lib/Json")
local Limits = require("./lib/Limits")
local Lock = require("./lib/Lock")
local LuauTypes = require("./lib/LuauTypes")
local Model = require("./lib/Model")
local Packet = require("./lib/Packet")
local Prepass = require("./lib/Prepass")
local QuickNet = require("./lib/QuickNet")
local Scan = require("./lib/Scan")
local TsTypes = require("./lib/TsTypes")
local Zap = require("./lib/Zap")
local Defs = require("./Defs")
local Paths = require("./Paths")
local World = require("./World")
local Version = require("../src/Version")

local USAGE = [[
usage: signet <command> [options]

  signet lock      [--project P] [--defines a,b] [--out signet.lock.json] [--accept]
  signet check     [--project P] [--defines a,b] [--lock signet.lock.json] [--types-dir D]
                   [--growth BYTES] [--fail-on-growth] [--json]
  signet types     --luau [DIR] | --ts [DIR]   [--project P] [--defines a,b]
  signet convert   --from blink <file.blink> | --from packet <module.luau> | --from zap <file.zap>
                   | --from bytenet <module.luau> | --from quicknet <module.luau>
                   [--out DIR] [--scan DIR] [--name NAME] [--struct] [--signet EXPR] [--force]
  signet fuzz      [--project P] [--defines a,b] [--setup MODULE] [--paths a,b] [--cases N] [--seed S]
  signet docs      bytecost | limits | flowchart | all   [--out FILE | --dir DIR] [--verify]
  signet gen       classes   [--defs FILE] [--dir src/Schema] [--check]
  signet version   (or --version)
]]

type Args = { Positional: { string }, Flags: { [string]: string | boolean } }

local VALUE_FLAGS: { [string]: boolean } = {
	project = true,
	defines = true,
	out = true,
	lock = true,
	["types-dir"] = true,
	growth = true,
	from = true,
	scan = true,
	name = true,
	signet = true,
	dir = true,
	defs = true,
	setup = true,
	paths = true,
	cases = true,
	seed = true,
}

-- The options each command takes. Any other option is a usage error, so a misspelling
-- cannot pass unseen.
local COMMAND_FLAGS: { [string]: { string } } = {
	version = {},
	lock = { "project", "defines", "out", "accept" },
	check = { "project", "defines", "lock", "types-dir", "growth", "fail-on-growth", "json" },
	types = { "project", "defines", "luau", "ts" },
	convert = { "from", "out", "scan", "name", "struct", "signet", "force" },
	fuzz = { "project", "defines", "setup", "paths", "cases", "seed" },
	docs = { "project", "out", "dir", "verify" },
	gen = { "defs", "dir", "check" },
}

-- Only these commands take a positional word of their own.
local COMMAND_WORDS: { [string]: number } = { convert = 1, docs = 1, gen = 1 }

local function flagProblem(command: string, args: Args): string?
	local names: { string } = {}
	for flag in args.Flags do
		table.insert(names, flag)
	end
	table.sort(names)
	for _, flag in names do
		if flag == "help" or flag == "version" then
			continue
		elseif table.find(COMMAND_FLAGS[command], flag) == nil then
			return `Signet: signet {command} has no option --{flag}`
		elseif not VALUE_FLAGS[flag] and flag ~= "luau" and flag ~= "ts" and args.Flags[flag] ~= true then
			return `Signet: --{flag} takes no value`
		end
	end
	local extra = args.Positional[(COMMAND_WORDS[command] or 0) + 2]
	if extra ~= nil then
		local rule = if command == "convert" then "converts one file at a time" else "does not take that argument"
		return `Signet: signet {command} {extra}: signet {command} {rule}`
	end
	return nil
end

local function parseArgs(raw: { string }): Args
	local args: Args = { Positional = {}, Flags = {} }
	local i = 1
	while i <= #raw do
		local arg = raw[i]
		if arg == "--" and i == 1 then
			i += 1
			continue
		end
		local flag = string.match(arg, "^%-%-(.+)$")
		if flag then
			local key, inline = string.match(flag, "^([^=]+)=(.*)$")
			if key then
				if inline == "" then
					error(`Signet: --{key} needs a value`, 0)
				end
				args.Flags[key] = inline :: string
			elseif VALUE_FLAGS[flag] then
				local value = raw[i + 1]
				if value == nil or value == "" or string.sub(value, 1, 2) == "--" then
					error(`Signet: --{flag} needs a value`, 0)
				end
				args.Flags[flag] = value
				i += 1
			elseif (flag == "luau" or flag == "ts") and raw[i + 1] and string.sub(raw[i + 1], 1, 2) ~= "--" then
				-- An omitted directory puts output beside the module. An empty string
				-- would start at the root.
				if raw[i + 1] == "" then
					error(`Signet: --{flag} needs a value`, 0)
				end
				args.Flags[flag] = raw[i + 1]
				i += 1
			else
				args.Flags[flag] = true
			end
		else
			table.insert(args.Positional, arg)
		end
		i += 1
	end
	return args
end

local function flagString(args: Args, name: string, default: string?): string?
	local value = args.Flags[name]
	if type(value) == "string" then
		return value
	end
	return default
end

local function flagList(args: Args, name: string): { string }?
	local value = flagString(args, name)
	if value == nil then
		return nil
	end
	local out: { string } = {}
	for item in string.gmatch(value, "[^,]+") do
		table.insert(out, item)
	end
	return out
end

local function say(line: string)
	print(line)
end

local function fail(message: string, code: number?): never
	stdio.ewrite(message .. "\n")
	process.exit(code or 1)
	error(message) -- unreachable after process.exit
end

local function firstLine(value: any): string
	return string.match(tostring(value), "^[^\n]*") or ""
end

local function internalsOf(internal: any): Model.Internals
	local compile: any = internal.Compile
	local cost: ((codec: any, idBytes: number, lane: string) -> number)? = if compile then compile.DatagramCost else nil
	return {
		Canon = internal.Canon,
		DatagramCost = cost,
		Wire = internal.Const.Wire,
		Version = internal.Version,
	}
end

local function projectPath(args: Args): string
	local project = flagString(args, "project", "default.project.json") :: string
	return (string.gsub(project, "\\", "/"))
end

-- The CLI reads the package's internals, so the two must be the same version.
local function failVersion(name: string, found: string?)
	fail(
		if found
			then `Signet: this signet CLI is {Version.Package} and {name} is {found}; set signet = "ericplane/signet@{found}" in rokit.toml and run rokit install, or install Signet {Version.Package}`
			else `Signet: {name} has no readable Version.Package; this signet CLI reads Signet {Version.Package}`,
		2
	)
end

-- Project loading -------------------------------------------------------------

local function openWorld(args: Args)
	local project = projectPath(args)
	local openOptions: World.Options =
		{ Project = project, Defines = flagList(args, "defines"), Package = Version.Package }
	local ok, world = pcall(World.Open, openOptions)
	if not ok then
		fail(tostring(world))
	end
	if #world.Modules == 0 then
		fail(`Signet: no define modules found in {project} (a module calling .Define( outside the Signet package)`)
	end
	return world
end

-- A game module can wait forever for a missing child. Once nothing else can run, Lune
-- exits successfully even with that thread suspended. The watcher runs only while `run`
-- is suspended and stops the command after this many seconds.
local STALL_SECONDS = 10
local function watched<T>(run: () -> T): T
	local watcher = task.spawn(function()
		local stalled = 0
		while stalled < STALL_SECONDS do
			stalled = if task.wait(1) < 1.5 then stalled + 1 else 0
		end
		fail(
			`Signet: stopped after {STALL_SECONDS} s: the game's code is waiting for something that never happens here`
				.. " (a warning above names a WaitForChild, if that is it). If it is not one of your define modules,"
				.. " name yours with --defines a,b."
		)
	end)
	local ok, result = pcall(run)
	task.cancel(watcher)
	if not ok then
		error(result, 0)
	end
	return result
end

local function loadRealm(world: any, realm: "Server" | "Client")
	local loaded = watched(function()
		return world.Load(realm)
	end)
	local mismatch = loaded.Mismatched[1] -- version mismatch in a required package
	if mismatch then
		failVersion(mismatch.Package, mismatch.Version)
	end
	if #loaded.Errors > 0 then
		local lines = { `Signet: {#loaded.Errors} define module(s) failed to load in {realm} mode:` }
		for _, err in loaded.Errors do
			table.insert(lines, "  " .. err)
		end
		if world.Discovered then
			table.insert(
				lines,
				"  (every module that calls .Define( is loaded; if one above is not a define, name yours with"
					.. " --defines a,b)"
			)
		end
		fail(table.concat(lines, "\n"))
	end
	if #loaded.Elsewhere > 0 then
		-- Each Signet copy has a separate registry and the command reads only one.
		local lines = {
			`Signet: the define modules use more than one Signet package of the tree; this run reads {world.Signet:GetFullName()}:`,
		}
		for _, entry in loaded.Elsewhere do
			table.insert(lines, `  {entry.Define} is defined in {entry.Package}`)
		end
		table.insert(lines, "  name the modules of one package with --defines")
		fail(table.concat(lines, "\n"), 2)
	end
	-- No module required the chosen package and its version does not match.
	if loaded.Net == nil then
		failVersion(world.Signet:GetFullName(), world.Version())
	end
	return loaded
end

local function buildLock(loaded: any): Model.LockFile
	local ok, lockOrError = pcall(Lock.Build, loaded.Records, internalsOf(loaded.Internal))
	if not ok then
		fail(`Signet: could not build the lock in {loaded.Realm} mode: {lockOrError}`)
	end
	return lockOrError
end

local function natural(value: any): boolean
	return type(value) == "number" and value >= 0 and value % 1 == 0
end

-- Only a missing file counts as no lock. A file with anything but a lock is an error,
-- JSON null included.
local function readLock(path: string): any?
	if not Paths.IsFile(path) then
		return nil
	end
	local text = fs.readFile(path)
	local ok, value = pcall(serde.decode, "json", text)
	if not ok then
		fail(`Signet: {path} is not valid JSON: {firstLine(value)}`)
	end
	-- Lune drops nulls and decodes [] and {} alike, as empty tables. The original JSON
	-- still shows them once its strings and escaped quotes are hidden.
	local unescaped = string.gsub(text, "\\.", "_")
	local tokens = string.gsub(unescaped, '"[^"]*"', '""')
	local lock = value
	local defines = if type(lock) == "table" then lock.Defines else nil
	local sound = type(defines) == "table"
		and natural(lock.LockVersion)
		and natural(lock.Protocol)
		and type(lock.Signet) == "string"
		and not string.find(tokens, "null", 1, true)
		and not string.find(unescaped, '"Defines"%s*:%s*%[')
		and not string.find(unescaped, '"Entries"%s*:%s*{%s*}')
	for name, define in if sound then defines else {} do
		sound = sound
			and type(name) == "string"
			and type(define) == "table"
			and type(define.Hash) == "string"
			and type(define.Entries) == "table"
		local seen: { [string]: boolean } = {}
		for index, entry in if sound then define.Entries else {} do
			sound = sound
				and type(index) == "number"
				and type(entry) == "table"
				and type(entry.Path) == "string"
				and not seen[entry.Path]
				and type(entry.Kind) == "string"
				and type(entry.Schema) == "string"
				and type(entry.Delivery) == "string"
				and natural(entry.MinBytes)
				and (entry.MaxBytes == nil or (natural(entry.MaxBytes) and entry.MaxBytes >= entry.MinBytes))
				and (entry.C2S == nil or natural(entry.C2S))
				and (entry.S2C == nil or natural(entry.S2C))
				and natural(entry.Refs)
				and natural(entry.MaxRetained)
				and (entry.DatagramFit == nil or type(entry.DatagramFit) == "boolean")
				and (entry.RateLimit == nil or type(entry.RateLimit) == "string")
				and type(entry.Audience) == "string"
			if sound then
				seen[entry.Path] = true
			end
		end
		if sound and next(define.Entries) == nil then
			define.Entries = Json.Array({})
		end
	end
	if not sound then
		fail(`Signet: {path} is not a Signet lockfile; delete it and run \`signet lock\``)
	end
	return lock
end

-- Generated file paths --------------------------------------------------------

local function dirname(path: string): string
	return string.match(path, "^(.*)[/\\][^/\\]+$") or "."
end

local function stem(path: string): string
	local base = string.match(path, "([^/\\]+)$") or path
	return (string.gsub(base, "%.[^%.]+$", ""))
end

-- Names the file when a write fails, because Lune's own errors do not.
local function writeFile(path: string, text: string)
	local dir = dirname(path)
	local ok, problem = pcall(function()
		if dir ~= "" and dir ~= "." and not fs.isDir(dir) then
			fs.writeDir(dir)
		end
		fs.writeFile(path, text)
	end)
	if not ok then
		fail(`Signet: cannot write {path}: {firstLine(problem)}`)
	end
end

local function typesTarget(dir: string | boolean | nil, record: any, module: any?, extension: string): string
	local base: string
	if module and module.SourcePath then
		local source = module.SourcePath
		local fileStem = stem(source)
		if fileStem == "init" then
			local folder = dirname(source)
			base = dirname(folder) .. "/" .. (string.match(folder, "([^/\\]+)$") or record.Name)
		else
			base = dirname(source) .. "/" .. fileStem
		end
		if type(dir) == "string" then
			base = dir .. "/" .. stem(base)
		end
	else
		base = (if type(dir) == "string" then dir else ".") .. "/" .. record.Name
	end
	return base .. extension
end

-- One key for every spelling of a path, because two Rojo paths may name the same output
-- folder differently.
local function targetKey(path: string): string
	local full = string.gsub(path, "\\", "/")
	if process.os == "windows" and string.match(full, "^/[^/]") then
		full = (string.match(process.cwd, "^%a:") or "") .. full
	elseif string.sub(full, 1, 1) ~= "/" and not string.match(full, "^%a:/") then
		full = string.gsub(process.cwd, "\\", "/") .. "/" .. full
	end
	local parts: { string } = {}
	local rootDepth = 0
	if process.os == "windows" then
		rootDepth = if string.sub(full, 1, 2) == "//" then 2 else 1
	end
	for part in string.gmatch(full, "[^/]+") do
		if part == ".." then
			if #parts > rootDepth then
				table.remove(parts)
			end
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return string.lower(table.concat(parts, "/"))
end

-- Generated types are named after their module, unless two records would share a file.
-- With several defines in a module, or modules of one name in the same output folder,
-- the define's name is used.
local function typesTargets(dir: string | boolean | nil, loaded: any, extension: string): ({ [any]: string }, string?)
	local targets: { [any]: string } = {}
	local claims: { [string]: number } = {}
	for _, record in loaded.Records do
		local target = typesTarget(dir, record, loaded.ModuleOf[record.Name], extension)
		targets[record] = target
		local key = targetKey(target)
		claims[key] = (claims[key] or 0) + 1
	end
	local problem: string? = nil
	local owner: { [string]: string } = {}
	for _, record in loaded.Records do
		local target = targets[record]
		local key = targetKey(target)
		if claims[key] > 1 and extension == ".d.ts" then
			problem = problem
				or `Signet: {target} would hold more than one define ({record.Name} among them); signet types --ts`
					.. " writes one file per define module: keep one define per module, in modules of different names"
		elseif claims[key] > 1 then
			target = dirname(target) .. "/" .. record.Name .. extension
			targets[record] = target
			key = targetKey(target)
		end
		local other = owner[key]
		if other ~= nil then
			problem = problem
				or `Signet: the types of {other} and {record.Name} would both be written to {target}; rename one define`
		end
		owner[key] = record.Name
	end
	return targets, problem
end

-- Locks, types and checks -----------------------------------------------------

local function commandLock(args: Args): number
	local out = flagString(args, "out", "signet.lock.json") :: string
	local world = openWorld(args)
	local loaded = loadRealm(world, "Server")
	local lock = buildLock(loaded)
	local previous = readLock(out)
	if previous then
		local breaking = Check.Breaking(previous, lock)
		if #breaking > 0 and not args.Flags.accept then
			for _, line in Check.Format(breaking) do
				say(line)
			end
			say(`Signet: {#breaking} breaking layout change(s); review them, then run \`signet lock --accept\`.`)
			return 1
		end
		for _, line in Check.Format(Check.Diff(previous, lock, nil)) do
			say(line)
		end
	end
	writeFile(out, Lock.Encode(lock))
	local count = 0
	for _ in lock.Defines do
		count += 1
	end
	say(`Signet: wrote {out} ({count} define(s), protocol {lock.Protocol}).`)
	return 0
end

local function paramsOf(module: any?): { [string]: { string } }
	if module == nil then
		return {}
	end
	return Scan.SignatureParams(module.Source)
end

local function commandTypes(args: Args): number
	local luauDir, tsDir = args.Flags.luau, args.Flags.ts
	if luauDir == nil and tsDir == nil then
		say(USAGE)
		return 2
	end
	local world = openWorld(args)
	local loaded = loadRealm(world, "Server")
	local luauTargets: { [any]: string }, tsTargets: { [any]: string } = {}, {}
	local luauProblem: string?, tsProblem: string? = nil, nil
	if luauDir ~= nil then
		luauTargets, luauProblem = typesTargets(luauDir, loaded, ".types.luau")
	end
	if tsDir ~= nil then
		tsTargets, tsProblem = typesTargets(tsDir, loaded, ".d.ts")
	end
	if luauProblem or tsProblem then
		fail((luauProblem or tsProblem) :: string)
	end
	for _, record in loaded.Records do
		local module = loaded.ModuleOf[record.Name]
		local params = paramsOf(module)
		if luauDir ~= nil then
			local target = luauTargets[record]
			local fileStem = stem(target)
			writeFile(
				target,
				LuauTypes.Generate(record, {
					Params = params,
					ModuleName = module and module.FullName,
					FileStem = fileStem,
				})
			)
			say(`Signet: wrote {target}`)
		end
		if tsDir ~= nil then
			local target = tsTargets[record]
			writeFile(target, TsTypes.Generate(record, { Params = params, ModuleName = module and module.FullName }))
			say(`Signet: wrote {target}`)
		end
	end
	return 0
end

local function commandCheck(args: Args): number
	local lockPath = flagString(args, "lock", "signet.lock.json") :: string
	local typesDir = flagString(args, "types-dir")
	local growth = flagString(args, "growth")
	local growthBytes = if growth then tonumber(growth) else nil
	if growth ~= nil and (growthBytes == nil or growthBytes - growthBytes ~= 0 or growthBytes < 1) then
		fail(`Signet: --growth must be a number of bytes >= 1, got {growth}`, 2)
	end
	local world = openWorld(args)
	local server = loadRealm(world, "Server")
	local client = loadRealm(world, "Client")
	local serverLock, clientLock = buildLock(server), buildLock(client)

	local typesFiles: { Check.TypesFile } = {}
	local beside = typesTargets(nil, server, ".types.luau")
	local inDir = if typesDir then typesTargets(typesDir, server, ".types.luau") else {}
	for _, record in server.Records do
		local module = server.ModuleOf[record.Name]
		local candidates = { beside[record], inDir[record] }
		for i, candidate in candidates do
			if i == 2 and targetKey(candidate) == targetKey(beside[record]) then
				continue
			end
			if Paths.IsFile(candidate) then
				local text = fs.readFile(candidate)
				local expected = LuauTypes.Generate(record, {
					Params = paramsOf(module),
					ModuleName = module and module.FullName,
					FileStem = stem(candidate),
				})
				table.insert(typesFiles, {
					Define = record.Name,
					File = candidate,
					Hash = LuauTypes.ReadHash(text),
					Current = string.gsub(text, "\r\n", "\n") == expected,
				})
			end
		end
	end

	local result = Check.Run({
		Server = serverLock,
		Client = clientLock,
		Committed = readLock(lockPath),
		LockPath = lockPath,
		Defines = server.Records,
		Types = typesFiles,
		BudgetUnits = server.Internal.Const.Wire.BudgetUnits,
		Options = {
			GrowthBytes = growthBytes,
			FailOnGrowth = args.Flags["fail-on-growth"] == true,
		},
	})
	if args.Flags.json == true then
		-- CI reads one JSON document with Failed and Findings. Each finding has a
		-- Severity, a Code and a Message, and may name a Define and a Path.
		stdio.write(Json.Encode({ Failed = result.Failed, Findings = Json.Array(result.Findings) }))
		return if result.Failed then 1 else 0
	end
	for _, line in Check.Format(result.Findings) do
		say(line)
	end
	if result.Failed then
		say("Signet: check FAILED.")
		return 1
	end
	say(`Signet: check passed ({#server.Records} define(s), {#typesFiles} generated types file(s)).`)
	return 0
end

-- Fuzzing ---------------------------------------------------------------------

-- Returns the bundles in registration order. A define module can return one bundle or a
-- table with several.
local function bundlesOf(world: any, loaded: any): ({ any }, { string })
	local recordOf = loaded.Internal.BundleRecord
	local byRecord: { [any]: any } = {}
	for _, module in world.Modules do
		local ok, value = pcall(loaded.Require, module.Instance)
		if ok and recordOf(value) ~= nil then
			byRecord[recordOf(value)] = value
		elseif ok and type(value) == "table" then
			for _, item in value do
				local record = recordOf(item)
				if record ~= nil then
					byRecord[record] = item
				end
			end
		end
	end
	local bundles: { any }, missing: { string } = {}, {}
	for _, record in loaded.Records do
		if byRecord[record] ~= nil then
			table.insert(bundles, byRecord[record])
		else
			table.insert(missing, record.Name)
		end
	end
	return bundles, missing
end

local function commandFuzz(args: Args): number
	local casesText, seedText = flagString(args, "cases"), flagString(args, "seed")
	local cases = if casesText then tonumber(casesText) else nil
	if casesText ~= nil and (cases == nil or cases % 1 ~= 0 or cases < 1) then
		fail(`Signet: --cases must be a whole number >= 1, got {casesText}`, 2)
	end
	local seed = if seedText then tonumber(seedText) else nil
	if seedText ~= nil and (seed == nil or seed ~= seed or math.abs(seed) == math.huge) then
		fail(`Signet: --seed must be a finite number, got {seedText}`, 2)
	end
	local world = openWorld(args)
	local loaded = loadRealm(world, "Server")
	local candidates: { string } = {}
	local okTest, signetTest = pcall(watched, function(): any
		local kit, names = world.SignetTest(loaded)
		candidates = names
		return kit
	end)
	if not okTest then
		fail(`Signet: SignetTest failed to load: {signetTest}`)
	elseif signetTest == nil then
		if #candidates == 0 then
			fail(
				`Signet: fuzz runs the game's SignetTest, and {projectPath(args)}'s tree has none: put SignetTest.rbxm from Signet's GitHub release next to Signet in the project you test with (docs/guide/testing.md)`
			)
		end
		local copy, names = world.Signet:GetFullName(), table.concat(candidates, ", ")
		fail(
			`Signet: no SignetTest in the tree uses the Signet copy the defines use ({copy}): {names}. SignetTest requires script.Parent.Signet: put it next to that copy (docs/guide/testing.md)`
		)
	end
	local setup: ((sim: any) -> any)? = nil
	local setupPath = flagString(args, "setup")
	if setupPath ~= nil then
		local instance = world.Find(setupPath)
		if instance == nil then
			fail(`Signet: --setup {setupPath} is not a ModuleScript in {projectPath(args)}'s tree`, 2)
		end
		local ok, value = pcall(watched, function(): any
			return loaded.Require(instance)
		end)
		if not ok then
			fail(`Signet: the --setup module failed to load: {value}`)
		elseif type(value) ~= "function" then
			fail(`Signet: the --setup module must return a function (sim) -> options?, got {typeof(value)}`, 2)
		end
		setup = value
	end
	local missing: { string } = {}
	local bundles = watched(function(): { any }
		local found, names = bundlesOf(world, loaded)
		missing = names
		return found
	end)
	for _, name in missing do
		stdio.ewrite(
			`Signet: {name} is not fuzzed: no define module returns its bundle (the value Net.Define returned)\n`
		)
	end
	if #bundles == 0 then
		fail("Signet: no define module returns a bundle to fuzz")
	end
	local ok, outcome = pcall(watched, function()
		return Fuzz.Run({
			SignetTest = signetTest,
			Net = loaded.Net,
			Bundles = bundles,
			Paths = flagList(args, "paths"),
			Cases = cases,
			Seed = seed,
			Setup = setup,
		})
	end)
	if not ok then
		fail(tostring(outcome))
	end
	if #outcome.Unmatched > 0 then
		fail(`Signet: --paths {table.concat(outcome.Unmatched, ", ")}: no client-to-server member has that name`, 2)
	end
	for _, line in Fuzz.Format(outcome) do
		say(line)
	end
	return if outcome.Failed then 1 else 0
end

local SKIP_SCAN: { [string]: boolean } = {
	node_modules = true,
	Packages = true,
	DevPackages = true,
	ServerPackages = true,
	[".git"] = true,
}

-- Schema conversion -----------------------------------------------------------

local function collectSources(dir: string, out: { string })
	if not Paths.IsDir(dir) then
		return
	end
	local names = fs.readDir(dir)
	table.sort(names)
	for _, name in names do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			if not SKIP_SCAN[name] then
				collectSources(path, out)
			end
		elseif string.match(name, "%.luau?$") then
			table.insert(out, fs.readFile(path))
		end
	end
end

local function loadPacketModule(file: string): (any, any)
	local shim, recorder = Packet.Shim()
	local source = Prepass.Apply(fs.readFile(file))
	-- Behind the shim the module still needs Lune's globals, such as string and table.
	-- selene: allow(global_usage)
	local env = Packet.Environment(shim, _G)
	local chunk = luau.load(source, { debugName = file, environment = env })
	local ok, returned = pcall(chunk)
	if not ok then
		fail(`Signet: running {file} with the Packet recording shim failed: {returned}`)
	end
	return recorder, returned
end

local function commandConvert(args: Args): number
	local from = flagString(args, "from")
	local input = args.Positional[2]
	local runs = from == "bytenet" or from == "quicknet" -- runs with a recording shim
	if (from ~= "blink" and from ~= "packet" and from ~= "zap" and not runs) or input == nil then
		say(USAGE)
		return 2
	end
	if not Paths.IsFile(input) then
		fail(`Signet: {input} not found`)
	end
	local sources: { string } = {}
	collectSources(flagString(args, "scan", if fs.isDir("src") then "src" else ".") :: string, sources)
	local name = flagString(args, "name", stem(input)) :: string
	local module: Emit.Module
	if from == "blink" then
		local blinkOptions: Blink.Options = { File = input, Name = name, Sources = sources }
		local ok, result = pcall(Blink.Parse, fs.readFile(input), blinkOptions)
		if not ok then
			fail(tostring(result))
		end
		module = result
	elseif from == "zap" or runs then
		local ok, result = pcall(function(): Emit.Module
			if from == "zap" then
				return Zap.Parse(fs.readFile(input), { File = input, Name = name, Sources = sources })
			end
			local compile = function(text: string, env: { [string]: any }): () -> any
				return luau.load(text, { debugName = input, environment = env }) :: any
			end
			local convert: typeof(ByteNet.Convert) = if from == "quicknet" then QuickNet.Convert else ByteNet.Convert
			-- selene: allow(global_usage)
			return convert(Prepass.Apply(fs.readFile(input)), compile, _G, {
				Name = name,
				Source = input,
				Sources = sources,
			})
		end)
		if not ok then
			fail(tostring(result))
		end
		module = result
		-- An explicit --name takes precedence over the ByteNet namespace.
		module.Name = flagString(args, "name") or module.Name
	else
		local recorder, returned = loadPacketModule(input)
		module = Packet.Build(recorder, returned, { Name = name, Source = input, Sources = sources })
	end
	local emitOptions: Emit.Options = {
		Struct = args.Flags.struct == true,
		SignetPath = flagString(args, "signet"),
	}
	local ok, output = pcall(Emit.Module, module, emitOptions)
	if not ok then
		fail(tostring(output))
	end
	local outDir = flagString(args, "out", ".") :: string
	local sourcePath = `{outDir}/{name}.luau`
	local reportPath = `{outDir}/{name}.migration.md`
	if Paths.IsFile(sourcePath) and not args.Flags.force then
		fail(`Signet: {sourcePath} exists; pass --force to overwrite it`)
	end
	writeFile(sourcePath, output.Source)
	writeFile(reportPath, output.Report)
	say(`Signet: wrote {sourcePath} ({#module.Members} definition(s)) and {reportPath}.`)
	return 0
end

-- Documentation and class generation ------------------------------------------

local function commandDocs(args: Args): number
	local which = args.Positional[2]
	if which ~= "bytecost" and which ~= "limits" and which ~= "flowchart" and which ~= "all" then
		say(USAGE)
		return 2
	end
	local project = projectPath(args)
	local openOptions: World.Options = { Project = project, Defines = {} }
	local okWorld, world = pcall(World.Open, openOptions)
	if not okWorld then
		fail(tostring(world))
	end
	-- The pages are made from the chosen package itself, so it must have the CLI's
	-- version.
	if world.Version() ~= Version.Package then
		failVersion(world.Signet:GetFullName(), world.Version())
	end
	local status = 0
	local net, internal, scopeRequire, loadError = world.LoadSignet("Server")
	if loadError then
		say(`WARN Signet did not load as a whole ({firstLine(loadError)}); generating from the modules that did.`)
		if args.Flags.verify then
			status = 1
		end
	end
	if internal.Const == nil or internal.Defaults == nil then
		fail("Signet: Core/Const and Core/Defaults are required to generate the docs")
	end
	local T = if net then net.T else internal.T
	local dir = flagString(args, "dir", "docs/guide/reference") :: string
	local single = flagString(args, "out")
	local function write(kind: string, text: string)
		local target = if single and which ~= "all" then single else `{dir}/{kind}.md`
		writeFile(target, text)
		say(`Signet: wrote {target}`)
	end
	if which == "bytecost" or which == "all" then
		local measure: ByteCost.Measure? = nil
		-- Each copy registers its own nodes, so load Size in the same scope as Net.T.
		local okSize, sizeModule = pcall(scopeRequire, world.Signet.Schema.Size)
		local sizeOf: ((node: any, direction: string) -> any)? = if okSize and sizeModule then sizeModule.Of else nil
		if sizeOf then
			local of = sizeOf
			measure = function(node: any, direction: "S2C" | "C2S"): (number, number?)
				local info = of(node, direction)
				return info.MinSize, info.MaxSize
			end
		end
		local text, report = ByteCost.Generate({ T = T, Measure = measure, DefaultMax = internal.Const.DefaultMax })
		write("types-and-byte-costs", text)
		if report.Unmeasured > 0 then
			say(
				`Signet: {report.Unmeasured} codec(s) could not be measured (codec modules unavailable); the page shows promised sizes.`
			)
			if args.Flags.verify then
				status = 1
			end
		end
		for _, mismatch in report.Mismatches do
			say("MISMATCH " .. mismatch)
		end
		if #report.Mismatches > 0 and args.Flags.verify then
			status = 1
		end
	end
	if which == "limits" or which == "all" then
		local missing = Limits.Missing(internal.Defaults)
		for _, path in missing do
			say(`WARN no documented reason for Defaults knob {path}`)
		end
		if #missing > 0 and args.Flags.verify then
			status = 1
		end
		write("limits-and-defaults", Limits.Generate({ Defaults = internal.Defaults }))
	end
	if which == "flowchart" or which == "all" then
		local why = internal.Why
		local hints = if why then why.Hints else nil
		local unplaced = Flowchart.Unplaced(internal.Const.Drop)
		for _, reason in unplaced do
			say(`WARN drop reason {reason} is not placed on the flowchart`)
		end
		local text, report = Flowchart.Generate({
			Drop = internal.Const.Drop,
			DropField = internal.Const.DropField,
			Hints = hints,
		})
		write("my-event-never-arrives", text)
		if #report.MissingHints > 0 then
			say(
				`Signet: {#report.MissingHints} drop reason(s) have no Net.Debug.Why hint yet; the page uses its own short fixes.`
			)
		end
		if (#unplaced > 0 or #report.MissingHints > 0) and args.Flags.verify then
			status = 1
		end
	end
	return status
end

-- Reads the definitions that cli/Defs finds: those of --defs, then of LUAU_DEFS, then
-- the cached ones of the pinned luau-lsp release.
local function readDefinitions(args: Args): (string, string)
	local ok, found = pcall(Defs.Find, flagString(args, "defs"), say)
	if not ok then
		fail(tostring(found))
	end
	return fs.readFile(found.Path), found.Origin
end

local function commandGen(args: Args): number
	if args.Positional[2] ~= "classes" then
		say(USAGE)
		return 2
	end
	local dir = flagString(args, "dir", "src/Schema") :: string
	local current: { [string]: string } = {}
	for _, name in ClassGen.Files do
		local path = `{dir}/{name}`
		if Paths.IsFile(path) then
			current[name] = (string.gsub(fs.readFile(path), "\r\n", "\n"))
		end
	end
	local defs, origin = readDefinitions(args)
	local okParse, names = pcall(ClassGen.Parse, defs)
	if not okParse then
		fail(`{names} ({origin})`)
	end
	local okGen, files = pcall(ClassGen.Generate, names, current)
	if not okGen then
		fail(`{files} ({dir})`)
	end
	local summary = `{#names.Classes} classes, {#names.Enums} enums from {origin}`
	local stale: { string } = {}
	for _, name in ClassGen.Files do
		if current[name] ~= files[name] then
			table.insert(stale, `{dir}/{name}`)
		end
	end
	if args.Flags.check then
		if #stale > 0 then
			say(`Signet: stale generated name tables: {table.concat(stale, ", ")} (run \`signet gen classes\`).`)
			return 1
		end
		say(`Signet: {dir} name tables are up to date ({summary}).`)
		return 0
	end
	for _, name in ClassGen.Files do
		local path = `{dir}/{name}`
		if current[name] ~= files[name] then
			writeFile(path, files[name])
			say(`Signet: wrote {path}`)
		end
	end
	say(`Signet: {#stale} file(s) updated ({summary}).`)
	return 0
end

local function commandVersion(_args: Args): number
	say(`signet {Version.Package} ({_VERSION})`)
	return 0
end

local COMMANDS: { [string]: (Args) -> number } = {
	version = commandVersion,
	lock = commandLock,
	check = commandCheck,
	types = commandTypes,
	convert = commandConvert,
	fuzz = commandFuzz,
	docs = commandDocs,
	gen = commandGen,
}

local function main(): number
	local ok, args = pcall(parseArgs, process.args)
	if not ok then
		stdio.ewrite(tostring(args) .. "\n" .. USAGE)
		return 2
	end
	if args.Flags.version == true and args.Positional[1] == nil then
		return commandVersion(args)
	end
	local command = COMMANDS[args.Positional[1] or ""]
	if command == nil or args.Flags.help then
		print(USAGE)
		return if command == nil and args.Flags.help == nil then 2 else 0
	end
	local problem = flagProblem(args.Positional[1], args)
	if problem then
		stdio.ewrite(problem .. "\n" .. USAGE)
		return 2
	end
	return command(args)
end

process.exit(main())
