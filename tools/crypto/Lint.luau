--!strict
-- Checks wire and crypto arithmetic for operations whose results vary across platforms.
local fs = require("@lune/fs")

local Lint = {}

local TARGETS = { "src/Security", "src/Wire", "src/Schema/Canon.luau", "src/Session" }

local RULES: { { name: string, pattern: string } } = {
	{ name = "magic-constant", pattern = "%f[%w_%.]3%s*%*%s*2%s*%^" },
	{ name = "magic-constant", pattern = "%f[%w_%.]1%.5%s*%*%s*2%s*%^" },
	{ name = "magic-constant", pattern = "%f[%w_]6755399441055744%f[^%w_]" }, -- 3*2^51
	{ name = "magic-constant", pattern = "%f[%w_]13510798882111488%f[^%w_]" }, -- 3*2^52
	{ name = "magic-constant", pattern = "%f[%w_]4503599627370496%f[^%w_]" }, -- 2^52
	{ name = "magic-constant", pattern = "%f[%w_]2251799813685248%f[^%w_]" }, -- 2^51
	-- Match hexadecimal forms of 2^52 and 3 * 2^51.
	{ name = "magic-constant", pattern = "%f[%w_]0[xX]0*1[08]000000000000%f[^%w_]" },
	-- Match hexadecimal 2^51.
	{ name = "magic-constant", pattern = "%f[%w_]0[xX]0*8000000000000%f[^%w_]" },
	{ name = "magic-2^52", pattern = "%f[%w_%.]2%s*%^%s*%(?%s*5[12]%s*%)?%s*[%+%-]" },
	{ name = "magic-2^52", pattern = "[%+%-]%s*%(?%s*2%s*%^%s*5[12]%f[^%w_]" },
	{ name = "math.lerp", pattern = "%f[%w_]math%s*%.%s*lerp%f[^%w_]" },
	{ name = "vector.*", pattern = "%f[%w_]vector%s*%." },
	{ name = "math.noise", pattern = "%f[%w_]math%s*%.%s*noise%f[^%w_]" },
}

-- Each exception names the file, trimmed source line, rule and reason.
local ALLOW: { { file: string, line: string, rule: string, reason: string } } = {
	{
		file = "src/Security/Select.luau",
		line = "local PROBE_VALUES = { 1, 2 ^ -53, 3 * 2 ^ -54, 2 ^ 60, 3, 2 ^ -1022, 2 ^ 64, 0.5 }",
		rule = "magic-constant",
		reason = "Select.ProbeFloat's operands: the probe exists to observe the rounding mode (telemetry only); "
			.. "no crypto result depends on it",
	},
}

export type Finding = { file: string, line: number, rule: string, text: string }

-- Blank comments and string contents but keep newlines so line numbers stay accurate.
local function codeOnly(src: string): string
	local out = table.create(#src)
	local i, n = 1, #src
	local function blank(from: number, to: number)
		for k = from, to do
			local c = string.sub(src, k, k)
			table.insert(out, if c == "\n" then "\n" else " ")
		end
	end
	while i <= n do
		local c = string.sub(src, i, i)
		if c == "-" and string.sub(src, i, i + 1) == "--" then
			local eqs = string.match(src, "^%[(=*)%[", i + 2)
			local stop: number
			if eqs then
				local close = "]" .. eqs .. "]"
				local e = string.find(src, close, i + 4 + #eqs, true)
				stop = if e then e + #close - 1 else n
			else
				local e = string.find(src, "\n", i, true)
				stop = if e then e - 1 else n
			end
			blank(i, stop)
			i = stop + 1
		elseif c == "[" and string.match(src, "^%[=*%[", i) then
			local eqs = string.match(src, "^%[(=*)%[", i) :: string
			local close = "]" .. eqs .. "]"
			local e = string.find(src, close, i + 2 + #eqs, true)
			local stop = if e then e + #close - 1 else n
			blank(i, stop)
			i = stop + 1
		elseif c == '"' or c == "'" then
			local j = i + 1
			while j <= n do
				local d = string.sub(src, j, j)
				if d == "\\" then
					j += 2
				elseif d == c or d == "\n" then
					break
				else
					j += 1
				end
			end
			blank(i, math.min(j, n))
			i = j + 1
		elseif c == "`" then
			-- Scan code inside interpolation braces and blank the literal text.
			table.insert(out, " ")
			local j = i + 1
			while j <= n do
				local d = string.sub(src, j, j)
				if d == "\\" then
					blank(j, j + 1)
					j += 2
				elseif d == "`" then
					break
				elseif d == "{" then
					local depth = 1
					table.insert(out, " ")
					j += 1
					while j <= n and depth > 0 do
						local e = string.sub(src, j, j)
						if e == "{" then
							depth += 1
						elseif e == "}" then
							depth -= 1
						end
						table.insert(out, if depth == 0 then " " else e)
						j += 1
					end
				else
					table.insert(out, if d == "\n" then "\n" else " ")
					j += 1
				end
			end
			table.insert(out, " ")
			i = j + 1
		else
			table.insert(out, c)
			i += 1
		end
	end
	return table.concat(out)
end
Lint.CodeOnly = codeOnly

local function collect(path: string, files: { string })
	if fs.isFile(path) then
		if string.match(path, "%.luau?$") then
			table.insert(files, path)
		end
	elseif fs.isDir(path) then
		local names = fs.readDir(path)
		table.sort(names)
		for _, name in names do
			collect(path .. "/" .. name, files)
		end
	end
end

local function trim(s: string): string
	return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

--- Checks the supplied paths or TARGETS by default. Returns findings, allowed matches,
--- the file count and missing targets.
function Lint.Run(targets: { string }?): ({ Finding }, { Finding }, number, { string })
	local files: { string } = {}
	local missing: { string } = {}
	for _, target in targets or TARGETS do
		if not fs.isFile(target) and not fs.isDir(target) then
			table.insert(missing, target)
		end
		collect(target, files)
	end
	local findings: { Finding } = {}
	local allowed: { Finding } = {}
	for _, file in files do
		Lint.Source(file, fs.readFile(file), findings, allowed)
	end
	return findings, allowed, #files, missing
end

--- Checks one source under `file` and appends matches to `findings` or `allowed`.
function Lint.Source(file: string, source: string, findings: { Finding }, allowed: { Finding }): ()
	local lines = string.split(source, "\n")
	local lineNo = 0
	for code in string.gmatch(codeOnly(source) .. "\n", "([^\n]*)\n") do
		lineNo += 1
		local seen: { [string]: boolean } = {}
		for _, rule in RULES do
			if not seen[rule.name] and string.find(code, rule.pattern) then
				seen[rule.name] = true
				local text = trim(lines[lineNo] or "")
				local finding = { file = file, line = lineNo, rule = rule.name, text = text }
				local ok = false
				for _, allow in ALLOW do
					if allow.file == file and allow.rule == rule.name and allow.line == text then
						ok = true
					end
				end
				table.insert(if ok then allowed else findings, finding)
			end
		end
	end
end

-- Each example names the rule that must match it. A false entry must pass untouched.
local SELF_TEST: { { string | false } } = {
	{ "local a = (x + 3 * 2 ^ 52) - 3 * 2 ^ 52", "magic-constant" },
	{ "local a = x + 3*2^51", "magic-constant" },
	{ "local m = 6755399441055744", "magic-constant" },
	{ "local m = 0x18000000000000", "magic-constant" },
	{ "local m = 0x10000000000000", "magic-constant" },
	{ "local m = 4503599627370496", "magic-constant" },
	{ "local a = 1.5 * 2 ^ 52", "magic-constant" },
	{ "local f = (y + 2 ^ 52) - 2 ^ 52", "magic-2^52" },
	{ "local f = 2^51 + y", "magic-2^52" },
	{ "local c = math.lerp(a, b, t)", "math.lerp" },
	{ "local v = vector.create(1, 2, 3)", "vector.*" },
	{ "local n = math.noise(x, y)", "math.noise" },
	{ "local h = `{3 * 2 ^ 5}`", "magic-constant" },
	{ "-- (x + 3 * 2 ^ 52) - 3 * 2 ^ 52 in a comment", false },
	{ 'local s = "math.lerp and vector.create in a string"', false },
	{ "local g = 13 * 2 ^ 4", false },
	{ "local i = 2 ^ 53 - 1", false },
	{ "local w = 0.3 * 2 ^ 4", false },
	{ "local myvector = t.vector", false },
}

--- Returns any examples the rules misclassified.
--- An empty list means every example passed.
function Lint.SelfTest(): { string }
	local wrong: { string } = {}
	for _, case in SELF_TEST do
		local line, want = case[1] :: string, case[2]
		local findings, allowed = {}, {}
		Lint.Source("self-test", line, findings, allowed)
		local got: string | false = if findings[1] then findings[1].rule else false
		if got ~= want then
			table.insert(wrong, `{line} -> {tostring(got)} (expected {tostring(want)})`)
		end
	end
	return wrong
end

return Lint
