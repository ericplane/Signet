--!nonstrict
-- Run Jest Roblox under Lune with `wally install` followed by `lune run
-- lune/run-tests`. Configure the run with SIGNET_SPECS, SIGNET_TEST_NAME,
-- SIGNET_TEST_TIMEOUT, SIGNET_TEST_VERBOSE, SIGNET_UPDATE_SNAPSHOTS,
-- SIGNET_TEST_REPORT_DIR, SIGNET_TEST_PROJECT and SIGNET_TEST_SEED.
local process = require("@lune/process")
local makeHost = require("./test-host")
local writeReport = require("./test-report")

local started = os.clock()
local report = { success = false, suites = {}, numTotalTests = 0, numFailedTests = 0, numPassedTests = 0 }
local host
local ok, err = xpcall(function()
	assert(#process.args == 0, "Use SIGNET_SPECS for file selection or SIGNET_TEST_NAME for a Jest name pattern")
	local timeout = if process.env.SIGNET_TEST_TIMEOUT then tonumber(process.env.SIGNET_TEST_TIMEOUT) else 10
	assert(
		timeout and timeout > 0 and timeout < math.huge,
		"SIGNET_TEST_TIMEOUT must be a positive finite number of seconds"
	)
	local updateSnapshots = process.env.SIGNET_UPDATE_SNAPSHOTS == "1"
	assert(
		not updateSnapshots or not process.env.CI or process.env.CI == "false" or process.env.CI == "0",
		"Snapshot updates are forbidden in CI"
	)
	host = makeHost()
	local testRoot = host.TestRoot
	assert(testRoot, "test.project.json has no ReplicatedStorage.SignetDev.Test")
	local selected = testRoot:FindFirstChild("Specs")
	assert(selected, "No test/Specs folder")
	local paths = {}
	local function collect(folder, prefix)
		for _, child in folder:GetChildren() do
			local path = prefix .. child.Name
			if child:IsA("ModuleScript") and string.sub(child.Name, -5) == ".spec" then
				table.insert(paths, path)
			end
			collect(child, path .. "/")
		end
	end
	collect(selected, "")
	table.sort(paths)
	local filter = process.env.SIGNET_SPECS
	local kept = {}
	for _, path in paths do
		local include = filter == nil or filter == ""
		for fragment in string.gmatch(filter or "", "[^,]+") do
			if string.find(path, fragment, 1, true) then
				include = true
			end
		end
		if include then
			table.insert(kept, path)
		end
	end
	assert(#kept > 0, "No tests selected: check SIGNET_SPECS")
	report.selectedSpecFiles = kept
	report.discoveredSpecFiles = #paths
	local config = host.Require(testRoot["jest.config"])
	-- Jest Roblox searches all of rootDir even when roots names a smaller set.
	config.rootDir = selected
	config.roots = { selected }
	if filter and filter ~= "" then
		config.testMatch = {}
		for _, path in kept do
			table.insert(config.testMatch, "**/" .. path)
		end
	end
	local Jest = host.Require(host.Game:GetService("ReplicatedStorage").DevPackages.Jest)
	host.Start()
	local outcome = Jest.runCLI(testRoot, {
		config = "jest.config",
		ci = true,
		runInBand = true,
		verbose = process.env.SIGNET_TEST_VERBOSE == "1",
		testTimeout = timeout * 1000,
		testNamePattern = process.env.SIGNET_TEST_NAME,
		passWithNoTests = false,
		updateSnapshot = updateSnapshots,
	}, { selected }):expect()
	local results = outcome.results
	for _, field in
		{
			"numPassedTests",
			"numFailedTests",
			"numTotalTests",
			"numTotalTestSuites",
			"numPassedTestSuites",
			"numFailedTestSuites",
			"numRuntimeErrorTestSuites",
			"numPendingTests",
			"numPendingTestSuites",
			"numTodoTests",
		}
	do
		report[field] = results[field]
	end
	for _, suite in results.testResults do
		local entry = { path = tostring(suite.testFilePath), failureMessage = suite.failureMessage, tests = {} }
		if suite.testExecError then
			entry.runtimeError = suite.testExecError.stack
				or suite.testExecError.message
				or tostring(suite.testExecError)
		end
		for _, test in suite.testResults do
			table.insert(entry.tests, {
				name = test.fullName,
				status = test.status,
				duration = test.duration,
				failureMessages = test.failureMessages,
			})
		end
		table.insert(report.suites, entry)
	end
	assert(
		results.numTotalTestSuites == #kept,
		string.format(
			"Discovery mismatch: selected %d spec files but Jest reported %d",
			#kept,
			results.numTotalTestSuites
		)
	)
	assert(results.numTotalTests > 0 or results.numRuntimeErrorTestSuites > 0, "No tests ran")
	if process.env.SIGNET_TEST_NAME then
		assert(results.numPassedTests + results.numFailedTests > 0, "No tests matched SIGNET_TEST_NAME")
	end
	report.success = results.success
end, function(message)
	return debug.traceback(tostring(message), 2)
end)

if host then
	host.Stop()
end
if not ok then
	report.infrastructureError = err
	report.success = false
	print(err)
end
report.durationSeconds = os.clock() - started
writeReport(process.env.SIGNET_TEST_REPORT_DIR or "test-results", report)
print(
	string.format(
		"Signet Jest %s: %d passed, %d failed, %d skipped; %d failed suites in %.2fs",
		if report.success then "PASS" else "FAIL",
		report.numPassedTests or 0,
		report.numFailedTests or 0,
		report.numPendingTests or 0,
		report.numFailedTestSuites or 0,
		report.durationSeconds
	)
)
process.exit(if report.success then 0 else 1)
