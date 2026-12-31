--!nonstrict
-- Run Studio specs from the server command bar so Jest can read module source. Pass {
-- Clients = true } to run specs on connected clients.

local CLIENT_OPTIONS = { Clients = true, ClientFilter = true, ClientTimeout = true }

return function(options)
	print("[Signet tests] Preparing Jest Roblox...")
	local RunService = game:GetService("RunService")
	local Players = game:GetService("Players")
	assert(
		RunService:IsRunning() and RunService:IsServer(),
		"Start Run (F8) or a local server, then invoke Signet tests from Studio's SERVER command bar"
	)
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local root = ReplicatedStorage:WaitForChild("SignetDev")
	local probe = Instance.new("ModuleScript")
	local canLoadModule = pcall((debug :: any).loadmodule, probe)
	probe:Destroy()
	if not canLoadModule then
		local canReadSource = pcall(function()
			return root.Test["jest.config"].Source
		end)
		assert(canReadSource, "Jest requires script source access: invoke RunTests from Studio's server command bar")
		local canCompile, chunk = pcall(loadstring, "return true")
		assert(
			canCompile and type(chunk) == "function",
			"Jest requires loadstring: rebuild the test place with ServerScriptService.LoadStringEnabled enabled"
		)
	end

	local Jest = require(ReplicatedStorage.DevPackages.Jest)
	local given = options or {}
	local argv = {}
	for key, value in given do
		if not CLIENT_OPTIONS[key] then
			argv[key] = value
		end
	end
	argv.ci = true
	argv.runInBand = true
	argv.passWithNoTests = false
	argv.config = "jest.config"
	print(`[Signet tests] Running server specs ({#Players:GetPlayers()} client(s) connected).`)
	local results = Jest.runCLI(root.Test, argv, { root.Test.Specs }):expect().results
	if argv.testNamePattern and results.numPassedTests + results.numFailedTests == 0 then
		error("No tests matched testNamePattern", 0)
	end
	local serverOk = results.success and results.numTotalTests > 0
	print(
		`[Signet tests] Server: {results.numPassedTests} passed, {results.numFailedTests} failed, {results.numPendingTests} skipped`
	)

	local clientsOk = true
	local runClients = given.Clients
	if runClients == nil then
		runClients = #Players:GetPlayers() > 0
	end
	if runClients then
		local ClientBridge = require(root.Test.Helpers.ClientBridge)
		local summaries = ClientBridge.RunClientSpecs({
			Filter = given.ClientFilter,
			Timeout = given.ClientTimeout,
		})
		if next(summaries) == nil then
			warn("[Signet tests] Clients = true, but no client agent answered (is a client connected?)")
			clientsOk = false
		end
		for player, summary in summaries do
			print(
				`[Signet tests] Client {player.Name}: {summary.Passed} passed, {summary.Failed} failed, {summary.Skipped} skipped`
			)
			for _, entry in summary.Results do
				if entry.Status == "failed" then
					warn(`[Signet tests]   {player.Name} FAIL {entry.Name}\n{entry.Error}`)
				end
			end
			if summary.Error then
				warn(`[Signet tests]   {player.Name}: {summary.Error}`)
			end
			if summary.Failed > 0 or summary.Error then
				clientsOk = false
			end
		end
	end

	if not serverOk or not clientsOk then
		error(
			`Signet test suite failed: {results.numFailedTests} server test(s) failed of {results.numTotalTests}`
				.. (if clientsOk then "" else "; client specs failed"),
			0
		)
	end
	print(`[Signet tests] PASS: {results.numPassedTests} passed, {results.numPendingTests} skipped`)
	return results
end
