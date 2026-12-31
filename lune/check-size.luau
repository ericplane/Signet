--!strict
-- Checks source and compiled sizes against module and package budgets. Run
-- `lune run lune/check-size [--list]`.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local args = require("./lib/Args")()

local BUDGET = {
	Runtime = 54250,
	Module = 1700, -- code lines of any one runtime or devtools module
	Crypto = 5090, -- code lines of the crypto modules of src/Security (CRYPTO)
	Devtools = 790, -- code lines of src/Debug (loaded when asked)
	-- Every player downloads compressed bytecode for all of src and retains what loads.
	-- The budget is in KB.
	Compiled = 1950,
}

local GENERATED = { ["src/Schema/ClassTypes.luau"] = true, ["src/Schema/EnumTypes.luau"] = true }
local CRYPTO: { [string]: boolean } = {}
for _, name in
	{
		"Blake2sLazy",
		"Blake3Mac",
		"ChaChaBor",
		"ChaChaLazy",
		"Drbg",
		"Frame",
		"KeySchedule",
		"Poly1305",
		"Select",
		"X25519",
	}
do
	CRYPTO[`src/Security/{name}.luau`] = true
end

local list = false
for _, arg in args do
	if arg == "--list" then
		list = true
	else
		error("unknown argument " .. arg .. " (use --list)")
	end
end

local function codeLines(source: string): (number, number)
	local raw, code = 0, 0
	local closer: string? = nil -- closing delimiter of the current block comment
	for line in string.gmatch(string.gsub(source, "\r\n", "\n") .. "\n", "([^\n]*)\n") do
		raw += 1
		local rest = line
		local hasCode = false
		while rest ~= "" do
			if closer ~= nil then
				local stop = string.find(rest, closer, 1, true)
				if stop == nil then
					rest = ""
				else
					rest = string.sub(rest, stop + #closer)
					closer = nil
				end
			else
				local trimmed = string.match(rest, "^%s*(.-)%s*$") :: string
				if trimmed == "" then
					break
				end
				local level = string.match(trimmed, "^%-%-%[(=*)%[")
				if level ~= nil then
					closer = "]" .. level .. "]"
					rest = string.sub(trimmed, 5 + #level)
				elseif string.sub(trimmed, 1, 2) == "--" then
					break
				else
					hasCode = true
					break
				end
			end
		end
		if hasCode then
			code += 1
		end
	end
	return raw, code
end

type Group = "Runtime" | "Crypto" | "Devtools" | "Generated"
type Entry = { Path: string, Raw: number, Code: number, Compiled: number, Group: Group }
local entries: { Entry } = {}
local compiled, download = 0, 0
local function walk(dir: string)
	local names = fs.readDir(dir)
	table.sort(names)
	for _, name in names do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif string.sub(name, -5) == ".luau" then
			local source = fs.readFile(path)
			local raw, code = codeLines(source)
			-- Match the compiler settings of a live game.
			local bytecode = luau.compile(source, { optimizationLevel = 2, debugLevel = 1 })
			compiled += #bytecode
			download += #serde.compress("zlib", bytecode)
			local group: Group = if GENERATED[path]
				then "Generated"
				elseif CRYPTO[path] then "Crypto"
				elseif string.sub(path, 1, 10) == "src/Debug/" then "Devtools"
				else "Runtime"
			table.insert(entries, { Path = path, Raw = raw, Code = code, Compiled = #bytecode, Group = group })
		end
	end
end
walk("src")

local totals = {
	Runtime = { Raw = 0, Code = 0 },
	Crypto = { Raw = 0, Code = 0 },
	Devtools = { Raw = 0, Code = 0 },
	Generated = { Raw = 0, Code = 0 },
}
for _, entry in entries do
	totals[entry.Group].Raw += entry.Raw
	totals[entry.Group].Code += entry.Code
end

table.sort(entries, function(a, b)
	return a.Code > b.Code
end)
if list then
	for _, entry in entries do
		print(
			string.format(
				"  %6d code %6d raw %7d compiled  %-9s %s",
				entry.Code,
				entry.Raw,
				entry.Compiled,
				entry.Group,
				entry.Path
			)
		)
	end
end

local problems: { string } = {}
if compiled > BUDGET.Compiled * 1000 then
	table.insert(problems, `src compiles to {compiled // 1000} KB (budget {BUDGET.Compiled} KB)`)
end
if totals.Runtime.Code > BUDGET.Runtime then
	table.insert(problems, `runtime source has {totals.Runtime.Code} code lines (budget {BUDGET.Runtime})`)
end
if totals.Crypto.Code > BUDGET.Crypto then
	table.insert(problems, `src/Security's crypto has {totals.Crypto.Code} code lines (budget {BUDGET.Crypto})`)
end
if totals.Devtools.Code > BUDGET.Devtools then
	table.insert(problems, `src/Debug has {totals.Devtools.Code} code lines (budget {BUDGET.Devtools})`)
end
for _, entry in entries do
	if (entry.Group == "Runtime" or entry.Group == "Devtools") and entry.Code > BUDGET.Module then
		table.insert(problems, `{entry.Path} has {entry.Code} code lines (module ceiling {BUDGET.Module}): split it`)
	end
end

print(
	string.format(
		"check-size: runtime %d / %d code lines (%d raw), crypto %d / %d, devtools %d / %d, generated %d (not budgeted)",
		totals.Runtime.Code,
		BUDGET.Runtime,
		totals.Runtime.Raw,
		totals.Crypto.Code,
		BUDGET.Crypto,
		totals.Devtools.Code,
		BUDGET.Devtools,
		totals.Generated.Code
	)
)
print(
	string.format(
		"check-size: compiled %d / %d KB, %d KB compressed",
		compiled // 1000,
		BUDGET.Compiled,
		download // 1000
	)
)
if #problems > 0 then
	for _, problem in problems do
		print("  " .. problem)
	end
	print("check-size: FAIL")
	process.exit(1)
end
print("check-size: PASS")
