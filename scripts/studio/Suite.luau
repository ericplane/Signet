--!nonstrict
--# selene: allow(global_usage) -- `shared` reaches every module of the place
-- Runs the suite from an ordinary server script, one spec file at a time. The place
-- builder wraps each module so require returns a function. Jest can then run the code
-- without reading Source or calling loadstring.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- Studio stops a script after ten seconds without a pause, and with it whatever else is
-- due in that frame. The suite pauses after this many seconds of work. A pause inside a
-- test can disturb what it measures.
local BREATH, BREATH_IN_TEST = 0.25, 1
local TEST_SECONDS = 40 -- what a test may take in Studio

local wait, clock = task.wait, os.clock -- specs may replace them

export type File = { Path: string, Module: ModuleScript }
export type Outcome = { Passed: number, Failed: number, Skipped: number, Lines: { string } }

local Suite = {
	At = "", -- the test that runs
	Beat = clock(), -- when the suite last paused or began something
	Longest = 0, -- seconds without a pause
	LongestIn = "",
}

local rested = clock() -- when the last frame began, or this file
local own: thread? = nil -- loads the file or runs its test
local testing = false
local others: { [thread]: true } = setmetatable({}, { __mode = "k" }) :: any -- of this test
local outer: thread? = nil

-- Every frame is a pause, also one that a test waits for. Before the first file the
-- place lets scripts hang on purpose.
RunService.Heartbeat:Connect(function()
	local now = clock()
	if Suite.At ~= "" and now - rested > Suite.Longest then
		Suite.Longest, Suite.LongestIn = now - rested, Suite.At
	end
	rested = now
end)

local function rest()
	wait()
	Suite.Beat = clock()
end

-- A thread of the simulation can resume the test in the middle of its work. A pause
-- would let that thread go on before the test's own call returns.
local function nested(): boolean
	if outer ~= nil and coroutine.status(outer) == "normal" then
		return true
	end
	outer = nil
	for co in others do
		if coroutine.status(co) == "normal" then
			outer = co
			return true
		end
	end
	return false
end

-- The builder puts a call of this into the loops of the specs. In a test only its own
-- thread may pause: the others belong to the simulation.
local function breathe()
	local co = coroutine.running()
	if own ~= nil and own ~= co then
		others[co] = true
	elseif clock() - rested > (if testing then BREATH_IN_TEST else BREATH) and coroutine.isyieldable() then
		if not nested() then
			rest()
		end
	end
end

local function resolve(from: Instance, path: string): any
	local at: any = from
	for index, part in string.split(path, "/") do
		if part == "@self" then
			at = from
		elseif part == "." then
			at = from.Parent
		elseif part == ".." then
			at = if index == 1 then (from.Parent :: any).Parent else at.Parent
		elseif part == "@game" then
			at = game
		else
			at = at[part]
		end
	end
	return at
end

-- Each module runs as a function without arguments and reads
-- script and require from its environment.
local codes: { [ModuleScript]: () -> any } = {}
local function codeOf(module: ModuleScript, environment: any)
	local code: any = codes[module]
	if code == nil then
		code = require(module) :: any
		codes[module] = code
	end
	return setfenv(function()
		local env, outermost = getfenv(1), own == nil
		breathe()
		if outermost then
			own = coroutine.running()
		end
		local value = code(env.script, env.require)
		if outermost then
			own = nil
			table.clear(others)
		end
		return value
	end, environment)
end

-- Jest itself needs a separate module cache.
local loaded: { [ModuleScript]: any } = {}
local requireFor
local function load(module: ModuleScript): any
	local entry = loaded[module]
	if entry == nil then
		entry = {
			codeOf(module, setmetatable({ script = module, require = requireFor(module) }, { __index = getfenv(0) }))(),
		}
		loaded[module] = entry
	end
	return entry[1]
end
function requireFor(from: Instance)
	return function(target: any)
		return load(if type(target) == "string" then resolve(from, target) else target)
	end
end

local function firstLines(message: any): string
	local kept = {}
	for line in string.gmatch(string.gsub(tostring(message), "\27%[[%d;]*m", ""), "[^\n]+") do
		local text = string.gsub(line, "^%s+", "")
		-- Each Jest layer can prefix the error with its own location.
		repeat
			local n
			text, n = string.gsub(text, "^[^%s:]*jest%-[^%s:]*:%d+: ", "")
		until n == 0
		if text ~= "" then
			table.insert(kept, string.sub(text, 1, 160))
		end
		if #kept == 3 then
			break
		end
	end
	return table.concat(kept, " / ")
end

local function root(): any
	return ReplicatedStorage:WaitForChild("SignetDev"):WaitForChild("Test")
end

--- Lists the specs whose path holds one of the fragments in `only`, or all of them.
function Suite.Files(only: { string }?): { File }
	local specs = root().Specs
	local files = {}
	for _, module in specs:GetDescendants() do
		if string.sub(module.Name, -5) == ".spec" then
			local path = string.gsub(string.sub(module:GetFullName(), #specs:GetFullName() + 2), "%.spec$", "")
			path = string.gsub(path, "%.", "/") .. ".spec"
			local wanted = only == nil
			for _, part in only or {} do
				wanted = wanted or string.find(path, part, 1, true) ~= nil
			end
			if wanted then
				table.insert(files, { Path = path, Module = module })
			end
		end
	end
	table.sort(files, function(a, b)
		return a.Path < b.Path
	end)
	return files
end

--- Runs one spec file. It pauses, so call it from a thread of its own.
function Suite.Run(file: File): Outcome
	rested = clock()
	own, testing, Suite.At, Suite.Beat = nil, false, file.Path, rested
	table.clear(others)
	local test = root()
	local folder = file.Module.Parent
	local config: any = load(test["jest.config"])
	-- Jest matches every module below rootDir. The file's own folder keeps that short.
	config.rootDir, config.roots = folder, { folder }
	config.testMatch = { `**/{file.Module.Name}` }
	config.testTimeout = TEST_SECONDS * 1000
	config.reporters = {}
	config.setupFilesAfterEnv = { script.Parent.SuiteSetup, test.JestSetup }
	local Jest = load(ReplicatedStorage.DevPackages.Jest)
	local results = Jest.runCLI(test, {
		config = "jest.config",
		ci = true,
		runInBand = true,
		passWithNoTests = false,
	}, { test.Specs })
		:expect().results
	local lines = {}
	for _, suite in results.testResults do
		if suite.testExecError then
			local err = suite.testExecError
			table.insert(lines, `{file.Path}: did not load: {firstLines(err.stack or err.message or err)}`)
		end
		for _, case in suite.testResults do
			if case.status == "failed" then
				table.insert(lines, `{file.Path}: {case.fullName}: {firstLines((case.failureMessages or {})[1])}`)
			end
		end
	end
	return {
		Passed = results.numPassedTests,
		Failed = results.numFailedTests + results.numRuntimeErrorTestSuites,
		Skipped = results.numPendingTests,
		Lines = lines,
	}
end

shared.__SignetCode = true
shared.__SignetBreathe = breathe
shared.__SignetChunk = function(module: ModuleScript)
	return codeOf(module, setmetatable({ script = module, require = requireFor(module) }, { __index = getfenv(0) }))
end
-- Jest calls each test and each hook through this.
shared.__SignetCall = function(fn: (any) -> any, context: any)
	own = nil
	table.clear(others)
	breathe()
	own, testing = coroutine.running(), true
	local ok, result = pcall(fn, context)
	own, testing = nil, false
	table.clear(others)
	return ok, result
end
shared.__SignetTest = function(name: string?)
	Suite.At, Suite.Beat = name or Suite.At, clock()
end

return Suite
