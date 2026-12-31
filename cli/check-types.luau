--!strict
-- Checks the types of the CLI under Lune, and of the shared generators under Roblox,
-- with luau-lsp. Run it with `lune run cli/check-types`.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Defs = require("./Defs")
-- The tool finder checks environment overrides, Rokit pins and ~/.rokit/tool-storage at
-- runtime.
local Tools: any = require("../lune/lib/Tools")

local CACHE = ".cache"

local function fail(message: string): never
	print("cli/check-types: " .. message)
	process.exit(1)
	error(message)
end

local cwd = string.lower((string.gsub(process.cwd, "\\", "/")))
if string.sub(cwd, -1) ~= "/" then
	cwd ..= "/"
end

local function relative(path: string): string
	local normalized = string.gsub(path, "\\", "/")
	if string.lower(string.sub(normalized, 1, #cwd)) == cwd then
		return string.sub(normalized, #cwd + 1)
	end
	return normalized
end

local function absolute(path: string): string
	if string.match(path, "^%a:[/\\]") or string.sub(path, 1, 1) == "/" then
		return path
	end
	return process.cwd .. "/" .. path
end

-- Reads where a .luaurc looks for Lune's typedefs. This PC may still have those of an
-- older Lune, which would hide a version left behind.
local function luneAlias(path: string): string
	local luaurc = serde.decode("json", fs.readFile(path))
	local alias: string = luaurc.aliases and luaurc.aliases.lune
	if alias == nil then
		fail(`{path} has no \`lune\` alias`)
	end
	local pinned = Tools.Version("lune")
	if pinned ~= nil and string.find(alias, `/{pinned}/`, 1, true) == nil then
		fail(`{path} names {alias}, but rokit.toml pins Lune {pinned}`)
	end
	return alias
end

local function ensureLuneTypedefs()
	local alias = luneAlias("cli/.luaurc")
	luneAlias("types/test/.luaurc")
	local home = process.env.USERPROFILE or process.env.HOME or ""
	local dir = string.gsub(alias, "^~", home)
	if fs.isDir(dir) then
		return
	end
	print(`cli/check-types: Lune typedefs missing ({alias}); running \`lune setup\``)
	local scratch = CACHE .. "/lune-setup"
	if not fs.isDir(scratch) then
		fs.writeDir(scratch)
	end
	local result = Tools.Run("lune", { "setup" }, { cwd = absolute(scratch) })
	if not result.ok or not fs.isDir(dir) then
		fail(`\`lune setup\` did not create {alias}:\n{result.stdout}{result.stderr}`)
	end
end

local function settingsFile(platform: string): string
	local path = `{CACHE}/luau-lsp.cli-{platform}.settings.json`
	fs.writeFile(
		path,
		serde.encode("json", { ["luau-lsp.fflags.enableNewSolver"] = true, ["luau-lsp.platform.type"] = platform })
	)
	return path
end

type Diagnostic = { File: string, Line: number, Kind: string, Message: string }

-- Runs luau-lsp analyze and returns TypeError and SyntaxError diagnostics with paths
-- relative to the repository.
local function analyze(args: { string }): { Diagnostic }
	local result = Tools.Run("luau-lsp", args)
	if result.code == -1 then
		fail(result.stderr)
	end
	local parsed: { Diagnostic } = {}
	local last: Diagnostic? = nil
	local output = (result.stdout or "") .. "\n" .. (result.stderr or "")
	local reported = false
	for line in string.gmatch(output, "[^\r\n]+") do
		local path, row, kind, message = string.match(line, "^(.-) %[[^%]]*%]%((%d+),%d+%): (%a+): (.*)$")
		if path == nil then
			path, row, kind, message = string.match(line, "^(.-)%((%d+),%d+%): (%a+): (.*)$")
		end
		if path and row and kind and message then
			reported = true
			last = nil
			if kind == "TypeError" or kind == "SyntaxError" then
				local diagnostic: Diagnostic =
					{ File = relative(path), Line = tonumber(row) :: number, Kind = kind, Message = message }
				table.insert(parsed, diagnostic)
				last = diagnostic
			end
		elseif last and string.sub(line, 1, 1) ~= "[" then
			-- A type mismatch can span several lines. The rest belongs to the
			-- diagnostic before it.
			last.Message ..= " " .. (string.gsub(line, "^%s+", ""))
		else
			last = nil
		end
	end
	-- A clean run exits with 0 and diagnostics give 1. Any other code is a failed run
	-- and cannot count as clean.
	if not result.ok and result.code ~= 1 then
		fail(`luau-lsp analyze exited with code {result.code}:\n{string.sub(output, 1, 2000)}`)
	end
	if not result.ok and not reported then
		fail(
			`luau-lsp analyze exited with code {result.code} and reported no diagnostic:\n{string.sub(output, 1, 2000)}`
		)
	end
	-- Several modules can require the same file and get the same diagnostic for it.
	local found: { Diagnostic } = {}
	local seen: { [string]: boolean } = {}
	for _, diagnostic in parsed do
		local key = `{diagnostic.File}:{diagnostic.Line}:{diagnostic.Kind}:{diagnostic.Message}`
		if not seen[key] then
			seen[key] = true
			table.insert(found, diagnostic)
		end
	end
	return found
end

local function report(label: string, diagnostics: { Diagnostic }, inside: { string }): number
	local mine: { Diagnostic } = {}
	local others = 0
	for _, diagnostic in diagnostics do
		local counted = false
		for _, prefix in inside do
			if string.lower(string.sub(diagnostic.File, 1, #prefix)) == prefix then
				counted = true
			end
		end
		if counted then
			table.insert(mine, diagnostic)
		else
			others += 1
		end
	end
	table.sort(mine, function(a: Diagnostic, b: Diagnostic): boolean
		return if a.File == b.File then a.Line < b.Line else a.File < b.File
	end)
	for _, diagnostic in mine do
		print(`  {diagnostic.File}:{diagnostic.Line}: {diagnostic.Kind}: {string.sub(diagnostic.Message, 1, 240)}`)
	end
	local note = if others > 0
		then ` ({others} in required modules outside {table.concat(inside, ", ")}, not counted)`
		else ""
	if #mine > 0 then
		print(`cli/check-types: {label}: {#mine} diagnostic(s){note}`)
	else
		print(`cli/check-types: {label}: clean{note}`)
	end
	return #mine
end

if not fs.isDir(CACHE) then
	fs.writeDir(CACHE)
end
ensureLuneTypedefs()

local failures = 0

-- Check the CLI and the public type fixture under the Lune platform.
failures += report(
	"cli/ (Lune)",
	analyze({
		"analyze",
		"--platform=standard",
		"--settings=" .. absolute(settingsFile("standard")),
		absolute("cli"),
		absolute("types/test/surface.luau"),
	}),
	{ "cli/", "types/test/surface.luau" }
)

-- Check cli/lib under Roblox as the test tree loads it.
local sourcemap = CACHE .. "/sourcemap-cli.json"
local rojo = Tools.Run("rojo", { "sourcemap", "test.project.json", "--output", sourcemap })
if not rojo.ok then
	fail(`rojo sourcemap test.project.json failed:\n{rojo.stdout}{rojo.stderr}`)
end
local okDefs, defs = pcall(Defs.Find, nil, print)
if not okDefs then
	fail(tostring(defs))
end
failures += report(
	"cli/lib (Roblox)",
	analyze({
		"analyze",
		"--platform=roblox",
		"--sourcemap=" .. absolute(sourcemap),
		"--settings=" .. absolute(settingsFile("roblox")),
		"--defs=" .. absolute(defs.Path),
		"--ignore=**/DevPackages/**",
		"--ignore=**/_Index/**",
		absolute("cli/lib"),
	}),
	{ "cli/lib/" }
)

process.exit(if failures > 0 then 1 else 0)
