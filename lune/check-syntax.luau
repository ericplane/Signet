--!strict
-- Run `lune run lune/check-syntax [dir ...]` to check that the pinned Lune compiler can
-- parse each source file.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local args = require("./lib/Args")()

local roots = if #args > 0 then args else { "src", "testkit", "guards", "test", "scripts", "lune", "bench", "cli" }

local SKIP_DIRS = {
	vendor = true,
	generated = true,
	DevPackages = true,
	Packages = true,
	ServerPackages = true,
	research = true,
	node_modules = true,
	_Index = true,
	[".git"] = true,
	[".cache"] = true,
}

local files: { string } = {}
local function walk(dir: string)
	local names = fs.readDir(dir)
	table.sort(names)
	for _, name in names do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			if not SKIP_DIRS[name] then
				walk(path)
			end
		elseif
			(string.sub(name, -5) == ".luau" or string.sub(name, -4) == ".lua")
			and string.sub(name, -7) ~= ".d.luau"
		then
			table.insert(files, path)
		end
	end
end
for _, root in roots do
	if fs.isDir(root) then
		walk(root)
	elseif fs.isFile(root) then
		table.insert(files, root)
	end
end

local failures = 0
for _, path in files do
	local source = fs.readFile(path)
	local ok, err = pcall(luau.compile, source)
	if not ok then
		failures += 1
		print(`FAIL  {path}: {err}`)
	end
	local lineNumber = 0
	for line in string.gmatch(source .. "\n", "([^\n]*)\n") do
		lineNumber += 1
		if string.match(line, "^%s*local%s+const%s+[%a_]") then
			failures += 1
			print(
				`FAIL  {path}:{lineNumber}: \`local const\` (Roblox's const syntax is \`const x\`; neither belongs here)`
			)
		end
	end
end

if failures > 0 then
	print(`check-syntax: FAIL, {failures} problem(s) in {#files} files`)
	process.exit(1)
end
print(`check-syntax: PASS, {#files} files compile with {_VERSION}`)
