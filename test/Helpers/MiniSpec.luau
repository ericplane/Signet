--!nonstrict
-- Studio clients cannot load Jest. MiniSpec runs their describe and it blocks locally.
local MiniSpec = {}

local TEST_TIMEOUT = 30
local collector = nil

local function newSuite(name: string, parent)
	return {
		Name = name,
		Parent = parent,
		Children = {},
		BeforeAll = {},
		AfterAll = {},
		BeforeEach = {},
		AfterEach = {},
	}
end

local function current()
	if collector == nil then
		error("MiniSpec: describe/it must run while MiniSpec.RunModule loads the spec", 3)
	end
	return collector
end

function MiniSpec.describe(name: string, body: () -> ())
	local parent = current()
	local suite = newSuite(name, parent)
	table.insert(parent.Children, { Kind = "suite", Suite = suite })
	collector = suite
	local ok, err = pcall(body)
	collector = parent
	if not ok then
		table.insert(parent.Children, { Kind = "error", Name = name, Error = tostring(err) })
	end
end

local function addTest(name: string, fn, skip: boolean)
	table.insert(current().Children, { Kind = "test", Name = name, Fn = fn, Skip = skip })
end

MiniSpec.it = setmetatable({
	skip = function(name: string, fn)
		addTest(name, fn, true)
	end,
}, {
	__call = function(_self, name: string, fn)
		addTest(name, fn, false)
	end,
})
MiniSpec.test = MiniSpec.it
MiniSpec.xit = MiniSpec.it.skip

for _, hook in { "beforeAll", "afterAll", "beforeEach", "afterEach" } do
	local field = string.upper(string.sub(hook, 1, 1)) .. string.sub(hook, 2)
	MiniSpec[hook] = function(fn)
		table.insert(current()[field], fn)
	end
end

local function show(value): string
	if type(value) == "string" then
		return string.format("%q", value)
	elseif type(value) == "buffer" then
		return `buffer({buffer.len(value)})`
	end
	return tostring(value)
end

local function deepEqual(a, b, seen): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		if type(a) == "buffer" and type(b) == "buffer" then
			return buffer.tostring(a :: any) == buffer.tostring(b :: any)
		end
		return false
	end
	seen = seen or {}
	if seen[a] == b then
		return true
	end
	seen[a] = b
	for key, value in a do
		if not deepEqual(value, b[key], seen) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local matchers = {}
function matchers.toBe(received, expected)
	return rawequal(received, expected) or received == expected, `{show(received)} to be {show(expected)}`
end
function matchers.toEqual(received, expected)
	return deepEqual(received, expected), `{show(received)} to equal {show(expected)}`
end
function matchers.toBeNil(received)
	return received == nil, `{show(received)} to be nil`
end
function matchers.toBeTruthy(received)
	return not not received, `{show(received)} to be truthy`
end
function matchers.toBeFalsy(received)
	return not received, `{show(received)} to be falsy`
end
function matchers.toBeGreaterThan(received, expected)
	return received > expected, `{show(received)} > {show(expected)}`
end
function matchers.toBeGreaterThanOrEqual(received, expected)
	return received >= expected, `{show(received)} >= {show(expected)}`
end
function matchers.toBeLessThan(received, expected)
	return received < expected, `{show(received)} < {show(expected)}`
end
function matchers.toBeLessThanOrEqual(received, expected)
	return received <= expected, `{show(received)} <= {show(expected)}`
end
function matchers.toBeCloseTo(received, expected, digits)
	local limit = 10 ^ -(digits or 2) / 2
	return math.abs(received - expected) < limit, `{show(received)} to be close to {show(expected)}`
end
function matchers.toBeWithin(received, expected, tolerance)
	return math.abs(received - expected) <= (tolerance or 1e-7),
		`{show(received)} to be within {show(tolerance)} of {show(expected)}`
end
function matchers.toContain(received, expected)
	if type(received) == "string" then
		return string.find(received :: any, expected, 1, true) ~= nil, `{show(received)} to contain {show(expected)}`
	end
	return table.find(received, expected) ~= nil, `table to contain {show(expected)}`
end
function matchers.toHaveLength(received, expected)
	local length = if type(received) == "buffer" then buffer.len(received) else #received
	return length == expected, `length {length} to be {expected}`
end
function matchers.toMatch(received, pattern)
	return string.match(received, pattern) ~= nil, `{show(received)} to match {show(pattern)}`
end
function matchers.toEqualBuffer(received, expected)
	return type(received) == "buffer" and type(expected) == "buffer" and buffer.tostring(received) == buffer.tostring(
		expected
	),
		`{show(received)} to equal {show(expected)} byte for byte`
end
function matchers.toThrow(received, expected)
	local ok, err = pcall(received)
	if ok then
		return false, "function to throw"
	end
	if expected ~= nil then
		return string.find(tostring(err), expected, 1, true) ~= nil,
			`error {show(tostring(err))} to contain {show(expected)}`
	end
	return true, "function to throw"
end

function MiniSpec.expect(received)
	local function build(negate: boolean)
		local api = {}
		for name, matcher in matchers do
			api[name] = function(...)
				local pass, description = matcher(received, ...)
				if pass == negate then
					error(`expected {if negate then "not " else ""}{description}`, 2)
				end
			end
		end
		return api
	end
	local api = build(false)
	api.never = build(true)
	return api
end

local function runWithTimeout(fn): (boolean, string?)
	local done, ok, err = false, false, nil
	local thread = task.spawn(function()
		ok, err = xpcall(fn, function(message)
			return debug.traceback(tostring(message), 2)
		end)
		done = true
	end)
	local deadline = os.clock() + TEST_TIMEOUT
	while not done and os.clock() < deadline do
		task.wait()
	end
	if not done then
		pcall(task.cancel, thread)
		return false, `timed out after {TEST_TIMEOUT} s`
	end
	return ok, err
end

local function hooksFor(suite, field: string, outerFirst: boolean)
	local chain = {}
	local node = suite
	while node do
		table.insert(chain, 1, node)
		node = node.Parent
	end
	if not outerFirst then
		local reversed = {}
		for i = #chain, 1, -1 do
			table.insert(reversed, chain[i])
		end
		chain = reversed
	end
	local out = {}
	for _, s in chain do
		for _, fn in s[field] do
			table.insert(out, fn)
		end
	end
	return out
end

local function runSuite(suite, prefix: string, results)
	for _, fn in suite.BeforeAll do
		local ok, err = runWithTimeout(fn)
		if not ok then
			table.insert(results, { Name = prefix .. "(beforeAll)", Status = "failed", Error = err, Duration = 0 })
			return
		end
	end
	for _, child in suite.Children do
		if child.Kind == "suite" then
			runSuite(child.Suite, prefix .. child.Suite.Name .. " > ", results)
		elseif child.Kind == "error" then
			table.insert(results, { Name = prefix .. child.Name, Status = "failed", Error = child.Error, Duration = 0 })
		elseif child.Skip then
			table.insert(results, { Name = prefix .. child.Name, Status = "skipped", Duration = 0 })
		else
			local started = os.clock()
			local ok, err = true, nil
			for _, fn in hooksFor(suite, "BeforeEach", true) do
				ok, err = runWithTimeout(fn)
				if not ok then
					break
				end
			end
			if ok then
				ok, err = runWithTimeout(child.Fn)
			end
			for _, fn in hooksFor(suite, "AfterEach", false) do
				local hookOk, hookErr = runWithTimeout(fn)
				if ok and not hookOk then
					ok, err = false, hookErr
				end
			end
			table.insert(results, {
				Name = prefix .. child.Name,
				Status = if ok then "passed" else "failed",
				Error = err,
				Duration = os.clock() - started,
			})
		end
	end
	for _, fn in suite.AfterAll do
		local ok, err = runWithTimeout(fn)
		if not ok then
			table.insert(results, { Name = prefix .. "(afterAll)", Status = "failed", Error = err, Duration = 0 })
		end
	end
end

--- Clones the module beside the original so relative requires work in the fresh copy.
function MiniSpec.RunModule(module: ModuleScript)
	local root = newSuite(module.Name, nil)
	local clone = module:Clone()
	clone.Name = module.Name .. "_run_" .. tostring(math.random(1, 2 ^ 30))
	clone.Parent = module.Parent
	collector = root
	local ok, err = pcall(require, clone)
	collector = nil
	clone:Destroy()
	local results = {}
	if not ok then
		table.insert(results, { Name = module:GetFullName(), Status = "failed", Error = tostring(err), Duration = 0 })
	else
		runSuite(root, module.Name .. " > ", results)
	end
	local summary = { Passed = 0, Failed = 0, Skipped = 0, Results = results }
	for _, entry in results do
		if entry.Status == "passed" then
			summary.Passed += 1
		elseif entry.Status == "failed" then
			summary.Failed += 1
		else
			summary.Skipped += 1
		end
	end
	return summary
end

return MiniSpec
