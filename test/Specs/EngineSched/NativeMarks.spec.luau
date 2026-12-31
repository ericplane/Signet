--!nonstrict
-- Native annotations do not propagate to nested functions. Each hot closure needs its
-- own annotation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, expect = JestGlobals.describe, JestGlobals.expect
local itLune = if TestHost.IsLune then JestGlobals.it else JestGlobals.it.skip

local Signet = ReplicatedStorage.Packages.Signet

-- These modules annotate individual functions.
local MODULES = {
	{ "Sched", "Hold" },
	{ "Sched", "Dispatch" },
	{ "Sched", "Fanout" },
	{ "Sched", "Flush" },
	{ "Gate", "Gate" },
	{ "Codec", "Quant" },
	{ "Security", "Decoy" },
	{ "Security", "GroupKeys" },
}

-- The trimmed source line identifies each exception to the annotation check. Most run
-- only at setup, on a handshake or when a listener disconnects. Each entry gives its
-- own reason.
local COLD: { [string]: { [string]: string } } = {
	["Sched/Hold"] = {
		["split(rt, cs.Hold, cs.Rel, function(ms: MemberState): boolean"] = "ClientRelease's predicate (per define)",
		["local function old(s: Stream, k: number): boolean"] = "expireHeld's filter of a client's old sends",
	},
	["Sched/Dispatch"] = {
		["local connection = Signal.Connection.New(function()"] = "Connect's disconnect",
		["return Signal.Connection.New(function()"] = "Guard's disconnect",
		['return rt.Watched(ms.FullName .. ".Wait", function()'] = "SignetTest's sims only",
	},
	["Sched/Flush"] = {
		["S.Conn = rt.Scheduler.OnHeartbeat(function(dt: number)"] = "one call a frame: native code is dearer to fetch cold",
	},
	["Gate/Gate"] = {
		["local function connect(name: Shapes.Lane, handler: (...any) -> ())"] = "connects the five lanes at start",
		['connect("H", function(player: any, ...: any)'] = "the Hello handler: one call per handshake",
		["CryptoLink.On(function()"] = "links Security/Decoy once per VM, when the crypto modules load",
	},
}

-- Hide comments and strings so the patterns see only code. Preserve line breaks and
-- scan interpolated expressions as code.
local function codeOnly(source: string): string
	local out = table.create(#source)
	local n = #source
	local i = 1
	local braces: { number } = {} -- open brace depth in each interpolated string
	local function blank(from: number, to: number)
		for k = from, math.min(to, n) do
			out[k] = if string.byte(source, k) == 10 then "\n" else " "
		end
	end
	-- Resume after the closing backtick or the brace that starts an expression.
	local function backtick(j: number): number
		while j <= n do
			local c = string.sub(source, j, j)
			if c == "\\" then
				blank(j, j + 1)
				j += 2
			elseif c == "`" then
				blank(j, j)
				return j + 1
			elseif c == "{" then
				blank(j, j)
				table.insert(braces, 0)
				return j + 1
			else
				blank(j, j)
				j += 1
			end
		end
		return j
	end
	while i <= n do
		local c = string.sub(source, i, i)
		if c == "-" and string.sub(source, i, i + 1) == "--" then
			local eq = string.match(source, "^%[(=*)%[", i + 2)
			local stop = n
			if eq ~= nil then
				local _, e = string.find(source, "]" .. eq .. "]", i + 4, true)
				stop = e or n
			else
				stop = (string.find(source, "\n", i, true) or (n + 1)) - 1
			end
			blank(i, stop)
			i = stop + 1
		elseif c == "[" and string.match(source, "^%[=*%[", i) then
			local eq = string.match(source, "^%[(=*)%[", i) :: string
			local _, e = string.find(source, "]" .. eq .. "]", i + 2, true)
			blank(i, e or n)
			i = (e or n) + 1
		elseif c == '"' or c == "'" then
			local j = i + 1
			while j <= n do
				local d = string.sub(source, j, j)
				if d == "\\" then
					j += 2
				elseif d == c or d == "\n" then
					break
				else
					j += 1
				end
			end
			blank(i, j)
			i = j + 1
		elseif c == "`" then
			blank(i, i)
			i = backtick(i + 1)
		elseif c == "{" and #braces > 0 then
			braces[#braces] += 1
			out[i] = c
			i += 1
		elseif c == "}" and #braces > 0 and braces[#braces] == 0 then
			table.remove(braces)
			blank(i, i)
			i = backtick(i + 1)
		else
			if c == "}" and #braces > 0 then
				braces[#braces] -= 1
			end
			out[i] = c
			i += 1
		end
	end
	return table.concat(out)
end

type Nested = { Line: number, Text: string, Native: boolean }

-- Find anonymous closures and indented named functions and record whether each has
-- @native.
local function nestedFunctions(source: string): { Nested }
	local code = codeOnly(source)
	local lines = string.split(source, "\n")
	local codeLines = string.split(code, "\n")
	local found: { Nested } = {}
	for index, line in codeLines do
		local from = 1
		while true do
			local s, e = string.find(line, "function", from, true)
			if s == nil then
				break
			end
			local before = string.sub(line, 1, s - 1)
			local after = string.sub(line, e + 1)
			local boundary = not string.match(string.sub(before, -1), "[%w_]") and not string.match(after, "^[%w_]")
			if boundary then
				local anonymous = string.match(after, "^%s*[%(<]") ~= nil
				local nested = string.match(before, "^%s+") ~= nil
				if anonymous or nested then
					local native = string.match(before, "@native%s*$") ~= nil
						or string.match(before, "@native%s+local%s*$") ~= nil
					if not native and index > 1 and string.match(before, "^%s*$") then
						native = string.match(codeLines[index - 1], "^%s*@native%s*$") ~= nil
					end
					-- Exclude any trailing comment from the key.
					local last = string.find(line, "%S%s*$") or #line
					local text = string.gsub(string.sub(lines[index], 1, last), "^%s+", "")
					table.insert(found, { Line = index, Text = text, Native = native })
				end
			end
			from = (e :: number) + 1
		end
	end
	return found
end

describe("native annotations of the selective modules", function()
	itLune("the source scanner sees only code", function()
		local sample = table.concat({
			"-- function() in a comment",
			"--[[ function() ]] local a = 1",
			"local s = \"function()\" .. 'function()'",
			"local t = `{f(function() end)} function() {`x`}`",
			"local u = [==[ function() ]==]",
			"local v = @native function() end",
			"local function top() end",
			"\tlocal function inner() end",
		}, "\n")
		local found = nestedFunctions(sample)
		local seen = {}
		for _, f in found do
			table.insert(seen, `{f.Line}:{f.Native}`)
		end
		expect(table.concat(seen, " ")).toBe("4:false 6:true 8:false")
		expect(nestedFunctions('\tf("H", function() -- a note\n\tend)')[1].Text).toBe('f("H", function()')
	end)

	itLune("every nested function is @native or on the cold list", function()
		local unmarked = {}
		local missing = {}
		for _, path in MODULES do
			local name = `{path[1]}/{path[2]}`
			local source = Signet[path[1]][path[2]].Source
			expect(`{name}: {string.match(source, "^%-%-!native") ~= nil}`).toBe(`{name}: false`)
			local cold = COLD[name] or {}
			local used = {}
			for _, f in nestedFunctions(source) do
				if not f.Native then
					if cold[f.Text] ~= nil then
						used[f.Text] = true
					else
						table.insert(unmarked, `{name}:{f.Line}: {f.Text}`)
					end
				end
			end
			for text in cold do
				if not used[text] then
					table.insert(missing, `{name}: {text}`)
				end
			end
		end
		expect(table.concat(unmarked, "\n")).toBe("")
		-- A missing closure means the cold list needs updating.
		expect(table.concat(missing, "\n")).toBe("")
	end)

	-- Check listener assignments separately because native code must store the correct
	-- module in each slot.
	itLune("every CryptoLink.On listener assigns one upvalue per statement", function()
		local offenders = {}
		local listeners = 0
		for _, module in Signet:GetDescendants() do
			if not module:IsA("ModuleScript") then
				continue
			end
			local lines = string.split(codeOnly(module.Source), "\n")
			local inside = false
			for index, line in lines do
				if string.find(line, "^CryptoLink%.On%(") then
					inside = true
					listeners += 1
				elseif inside and string.find(line, "^end%)") then
					inside = false
				elseif inside and not string.find(line, "^%s*local%s") then
					-- Match multiple targets such as names, fields or indices. Exclude
					-- equality comparisons.
					local targets = string.match(line, "^%s*([%a_][%w_%.%[%]\"']*%s*,[%w_%.%[%]\"'%s,]*)=[^=]")
					if targets ~= nil then
						table.insert(offenders, `{module:GetFullName()}:{index}: {string.gsub(line, "^%s+", "")}`)
					end
				end
			end
		end
		-- Expect at least Wire/Ids, Gate/Gate, Session/Server and Security/Tickets.
		expect(listeners >= 4).toBe(true)
		expect(table.concat(offenders, "\n")).toBe("")
	end)

	itLune("Net.Iter's iterator is @native (it runs once per drained record)", function()
		local source = Signet.Sched.Dispatch.Source
		local iter = string.match(source, "\nfunction Dispatch%.Iter%(.-\nend\n")
		expect(iter).never.toBeNil()
		local closures = nestedFunctions(iter :: string)
		expect(#closures).toBe(1)
		expect(closures[1].Native).toBe(true)
	end)
end)
