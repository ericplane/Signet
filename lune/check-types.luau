--!nonstrict
-- Run `lune run lune/check-types [--src-only | --fixtures-only] [--report-src]` to
-- check runtime types with luau-lsp's new solver. A fixture's `-- ERR` requires a
-- diagnostic and `-- ERR?` permits one. LUAU_DEFS overrides the definitions. The buffer
-- declarations supply missing functions.
local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("./lib/Tools")
local args = require("./lib/Args")()

local options = {}
for _, arg in args do
	options[string.gsub(arg, "^%-%-", "")] = true
end

local CACHE = ".cache"
if not fs.isDir(CACHE) then
	fs.writeDir(CACHE)
end

local function fail(message: string)
	print("check-types: " .. message)
	process.exit(1)
end

local function ensureDefs(): string
	local override = process.env.LUAU_DEFS
	if override and override ~= "" then
		return override
	end
	local path = CACHE .. "/globalTypes.d.luau"
	if fs.isFile(path) then
		return path
	end
	local version = Tools.Version("luau-lsp") or "main"
	local url = `https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/{version}/scripts/globalTypes.d.luau`
	print("check-types: downloading " .. url)
	local ok, response = pcall(net.request, url)
	if not ok or not response.ok then
		fail("could not download Roblox definitions; set LUAU_DEFS to a globalTypes.d.luau")
	end
	fs.writeFile(path, response.body)
	return path
end

-- Skip the stripped mounts so luau-lsp resolves shared files through the full package
-- with its Security folder.
local SECOND_MOUNTS: { [string]: string } = { Packages = "SignetStripped", DevPackages = "Stripped" }
local function sourcemap(project: string, out: string)
	local result = Tools.Run("rojo", { "sourcemap", project, "--output", out })
	if not result.ok then
		fail(`rojo sourcemap {project} failed:\n{result.stdout}{result.stderr}`)
	end
	local map = serde.decode("json", fs.readFile(out))
	local dropped = false
	for _, service in map.children or {} do
		for _, folder in (if service.name == "ReplicatedStorage" then service.children else nil) or {} do
			local second = SECOND_MOUNTS[folder.name]
			for i = #(folder.children or {}), 1, -1 do
				if folder.children[i].name == second then
					table.remove(folder.children, i)
					dropped = true
				end
			end
		end
	end
	if dropped then
		fs.writeFile(out, serde.encode("json", map))
	end
end

local displayNames: { [string]: string } = {}
local cwd = string.gsub(string.lower(process.cwd), "\\", "/")
if string.sub(cwd, -1) ~= "/" then
	cwd ..= "/"
end
local function normalizePath(path: string): string
	path = string.lower(string.gsub(path, "\\", "/"))
	if string.sub(path, 1, #cwd) == cwd then
		path = string.sub(path, #cwd + 1)
	end
	return path
end

local root = string.gsub(process.cwd, "\\", "/")
if string.sub(root, -1) ~= "/" then
	root ..= "/"
end
local function absolute(path: string): string
	if string.match(path, "^%a:[/\\]") or string.sub(path, 1, 1) == "/" then
		return path
	end
	return root .. path
end

-- Runs luau-lsp analyze and returns the raw output and messages by normalised path and
-- line. Run from `workdir` because sourcemap paths are relative to the project folder.
local function analyze(
	files: { string },
	settings: string,
	sourcemapPath: string,
	extraDefs: { string },
	workdir: string?
)
	local args = {
		"analyze",
		"--platform=roblox",
		"--sourcemap=" .. absolute(sourcemapPath),
		"--settings=" .. absolute(settings),
	}
	table.insert(args, "--defs=" .. absolute(ensureDefs()))
	table.insert(args, "--defs=" .. absolute("lune/buffer.d.luau"))
	for _, defs in extraDefs do
		table.insert(args, "--defs=" .. absolute(defs))
	end
	table.insert(args, "--ignore=**/DevPackages/**")
	table.insert(args, "--ignore=**/_Index/**")
	for _, file in files do
		table.insert(args, absolute(file))
	end
	local result = Tools.Run("luau-lsp", args, { cwd = if workdir then absolute(workdir) else nil })
	if result.code == -1 then
		fail(result.stderr)
	end
	local output = (result.stdout or "") .. "\n" .. (result.stderr or "")
	local diagnostics = {}
	local last = nil
	local reported = false
	for line in string.gmatch(output, "([^\n]*)\n?") do
		reported = reported or string.match(line, "%(%d+,%d+%): %a+") ~= nil
		local path, row, kind, message = string.match(line, "^(.-) %[[^%]]*%]%((%d+),%d+%): (%a+Error): (.*)$")
		if path == nil then
			path, row, kind, message = string.match(line, "^(.-)%((%d+),%d+%): (%a+Error): (.*)$")
		end
		if path and (kind == "TypeError" or kind == "SyntaxError") then
			local key = normalizePath(path)
			if diagnostics[key] == nil then
				-- Preserve the path's spelling in messages and ignore case in lookup
				-- keys.
				local display = string.gsub(path, "\\", "/")
				if string.lower(string.sub(display, 1, #cwd)) == cwd then
					display = string.sub(display, #cwd + 1)
				end
				displayNames[key] = display
			end
			diagnostics[key] = diagnostics[key] or {}
			local rowNumber = tonumber(row) :: number
			diagnostics[key][rowNumber] = diagnostics[key][rowNumber] or {}
			last = { kind = kind, message = message }
			table.insert(diagnostics[key][rowNumber], last)
		elseif
			last
			and (string.sub(line, 1, 1) == "\t" or string.match(line, "^but got") or string.match(line, "^Expected"))
		then
			last.message ..= " " .. string.gsub(line, "^%s+", "")
		elseif not string.match(line, "^%[") then
			last = nil
		end
	end
	-- A clean run exits with zero and diagnostics give one. Other failures cannot count
	-- as a clean analysis.
	if not result.ok and result.code ~= 1 then
		fail(`luau-lsp analyze exited with code {result.code}:\n{string.sub(output, 1, 2000)}`)
	end
	if not result.ok and not reported then
		fail(
			`luau-lsp analyze exited with code {result.code} and reported no diagnostic:\n{string.sub(output, 1, 2000)}`
		)
	end
	return diagnostics, output
end

local function newSolverSettings(): string
	local path = CACHE .. "/luau-lsp.settings.json"
	fs.writeFile(
		path,
		serde.encode("json", { ["luau-lsp.fflags.enableNewSolver"] = true, ["luau-lsp.platform.type"] = "roblox" })
	)
	return path
end

local failures = 0

-- Returns the diagnostic count for one pass and prints at most 60 entries.
local function report(diagnostics: { [string]: { [number]: { any } } }): number
	local count = 0
	local keys = {}
	for path in diagnostics do
		table.insert(keys, path)
	end
	table.sort(keys)
	for _, path in keys do
		local rows = {}
		for row in diagnostics[path] do
			table.insert(rows, row)
		end
		table.sort(rows)
		for _, row in rows do
			for _, diagnostic in diagnostics[path][row] do
				count += 1
				if count <= 60 then
					print(
						`  {displayNames[path] or path}:{row}: {diagnostic.kind}: {string.sub(
							diagnostic.message,
							1,
							240
						)}`
					)
				end
			end
		end
	end
	return count
end

if not options["fixtures-only"] then
	local targets = {}
	for _, dir in
		{
			"src",
			"testkit",
			"guards",
			"test/Helpers",
			"scripts",
			"test/Specs/Tooling/ConvertFixtures/generated",
		}
	do
		if fs.isDir(dir) then
			table.insert(targets, dir)
		end
	end
	if #targets == 0 then
		print("check-types: no src/ or testkit/ yet, skipping")
	else
		local map = CACHE .. "/sourcemap-test.json"
		sourcemap("test.project.json", map)
		local count = report(analyze(targets, newSolverSettings(), map, {}))
		if count > 0 then
			print(`check-types: {count} diagnostic(s) in {table.concat(targets, " + ")}`)
			if not options["report-src"] then
				failures += 1
			end
		else
			print(`check-types: {table.concat(targets, " + ")} clean`)
		end
	end
end

local FIXTURES = "test/TypeFixtures"
if not options["src-only"] and fs.isDir(FIXTURES) then
	local fixtureProject = FIXTURES .. "/fixtures.project.json"
	local map
	local files = {}
	if fs.isFile(fixtureProject) then
		map = CACHE .. "/sourcemap-fixtures.json"
		sourcemap(fixtureProject, map)
		-- Sourcemap file paths are relative to the project file's folder.
		local function resolve(relative: string): string
			local parts = string.split(FIXTURES, "/")
			for part in string.gmatch(string.gsub(relative, "\\", "/"), "[^/]+") do
				if part == ".." then
					table.remove(parts)
				elseif part ~= "." then
					table.insert(parts, part)
				end
			end
			return table.concat(parts, "/")
		end
		local function collect(node)
			for _, filePath in node.filePaths or {} do
				local path = resolve(filePath)
				if
					string.sub(path, 1, #FIXTURES + 1) == FIXTURES .. "/"
					and string.sub(path, -5) == ".luau"
					and string.sub(path, -7) ~= ".d.luau"
				then
					table.insert(files, path)
				end
			end
			for _, child in node.children or {} do
				collect(child)
			end
		end
		collect(serde.decode("json", fs.readFile(map)))
	else
		map = CACHE .. "/sourcemap-test.json"
		sourcemap("test.project.json", map)
		local function walk(dir)
			for _, name in fs.readDir(dir) do
				local path = dir .. "/" .. name
				if fs.isDir(path) then
					walk(path)
				elseif string.sub(name, -5) == ".luau" and string.sub(name, -7) ~= ".d.luau" then
					table.insert(files, path)
				end
			end
		end
		walk(FIXTURES)
	end
	table.sort(files)
	local newSettings = if fs.isFile(FIXTURES .. "/settings.json")
		then FIXTURES .. "/settings.json"
		else newSolverSettings()
	local oldSettings = FIXTURES .. "/settings-oldsolver.json"
	local extraDefs = {}
	if fs.isFile(FIXTURES .. "/stubs.d.luau") then
		table.insert(extraDefs, FIXTURES .. "/stubs.d.luau")
	end
	local groups = { [newSettings] = {} }
	for _, file in files do
		if string.find(file, "/OldSolver/", 1, true) and fs.isFile(oldSettings) then
			groups[oldSettings] = groups[oldSettings] or {}
			table.insert(groups[oldSettings], file)
		else
			table.insert(groups[newSettings], file)
		end
	end
	local checked, bad = 0, 0
	for settings, group in groups do
		if #group == 0 then
			continue
		end
		local workdir = if fs.isFile(fixtureProject) then FIXTURES else nil
		local diagnostics = analyze(group, settings, map, extraDefs, workdir)
		for _, file in group do
			checked += 1
			local found = diagnostics[normalizePath(file)] or {}
			local must, optional = {}, {}
			local lineNumber = 0
			local lines = {}
			for line in string.gmatch(fs.readFile(file) .. "\n", "([^\n]*)\n") do
				lineNumber += 1
				lines[lineNumber] = line
				if not string.match(line, "^%s*%-%-") then
					if string.match(line, "%-%-%s*ERR%?") then
						optional[lineNumber] = true
					elseif string.match(line, "%-%-%s*ERR%f[^%w]") or string.match(line, "%-%-%s*ERR$") then
						must[lineNumber] = true
					end
				end
			end
			local problems = {}
			for row in must do
				if found[row] == nil then
					table.insert(
						problems,
						`   {row} [MISSED] {string.sub(string.gsub(lines[row] or "", "^%s+", ""), 1, 100)}`
					)
				end
			end
			for row, list in found do
				if not must[row] and not optional[row] then
					table.insert(problems, `   {row} [UNEXPECTED] {string.sub(list[1].message, 1, 200)}`)
				end
			end
			if #problems > 0 then
				bad += 1
				table.sort(problems)
				print(`FAIL {file}`)
				for _, problem in problems do
					print(problem)
				end
			end
		end
	end
	if bad > 0 then
		failures += 1
		print(`check-types: {bad} of {checked} type fixture(s) failed`)
	else
		print(`check-types: {checked} type fixture(s) pass (line-precise)`)
	end
end

if failures > 0 then
	print("check-types: FAIL")
	process.exit(1)
end
print("check-types: PASS")
