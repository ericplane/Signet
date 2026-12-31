--!nonstrict
-- Play starts the questions to the engine. In Studio with one player the test suite
-- follows.
local home = script.Parent
local Probe = require(home.Probe)
Probe.First()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local studio = RunService:IsStudio()
local remote = game:GetService("ReplicatedStorage").SignetProbe.One

local DONE = "DONE. Click into this box and press Ctrl+C to copy the result."
local STUCK = 60 -- seconds without a sign of life before a job is given up
local MOST_FAILURES = 100

-- selene: allow(undefined_variable) -- a Roblox global missing from selene's std
local head = `Signet check, {if studio then "Studio" else "live server"}, engine {version()}`
local done: { string } = {}

local function show(status: string)
	remote:FireAllClients("show", `{status}\n\n{table.concat(done, "\n")}`)
end

local ready = {}
game:GetService("ReplicatedStorage").SignetProbe.Report.OnServerEvent:Connect(function(player, what)
	if what == "hello" then
		ready[player] = true
	end
end)
local first: Player? = nil
repeat
	task.wait(0.2)
	first = next(ready)
until first
local player = first :: Player
task.wait(2) -- seconds for a second local client to join

type Line = { Id: string, What: string, Ok: boolean?, Saw: string, Want: string }

local players = #Players:GetPlayers()
local asked, no = 0, {}
local function answers(lines: { Line }, facts: { string })
	for _, line in lines do
		asked += 1
		if not line.Ok then
			table.insert(no, line.Id)
		end
		table.insert(
			done,
			if line.Ok
				then `yes {line.Id} {line.What}`
				else `NO  {line.Id} {line.What}: saw "{string.sub(line.Saw, 1, 160)}", expected "{line.Want}"`
		)
	end
	for _, fact in facts do
		table.insert(done, `also: {fact}`)
	end
end

local began = os.clock()
show("Signet check: step 1, the engine. About a minute; please leave it alone.")
local lines, facts = Probe.Run(player, function(what)
	show(`Signet check: step 1, the engine ({what}). About a minute; please leave it alone.`)
end)
table.insert(done, `{head}, {players} player(s), {math.floor(os.clock() - began)} s`)
answers(lines, facts)

local function finish(tests: string?)
	table.insert(
		done,
		`ENGINE: {asked - #no} of {asked} as believed{if #no > 0 then `; not: {table.concat(no, " ")}` else ""}`
	)
	table.insert(done, tests)
	show(DONE)
	print(table.concat(done, "\n"))
	-- Show the result to players who join later too.
	Players.PlayerAdded:Connect(function()
		task.wait(5)
		show(DONE)
	end)
end
if not studio then
	finish()
	return
end

local Suite = require(home.Suite)

type Job = { Says: string?, Run: () -> any, Ended: (ok: boolean, result: any) -> () }

-- Runs one job after another, each in a thread of its own. When Studio stops a script
-- it also stops what else is due in that frame, a loop that waits here included. A
-- handler starts afresh every frame.
local function inTurn(jobs: { Job }, after: () -> ())
	local at, worker, ended = 0, nil :: thread?, nil :: any
	local looks
	looks = RunService.Heartbeat:Connect(function()
		local job = jobs[at]
		if job ~= nil then
			if ended == nil then
				if coroutine.status(worker :: thread) ~= "dead" and os.clock() - Suite.Beat < STUCK then
					return
				end
				pcall(task.cancel, worker :: thread)
				ended = { false, `stopped in "{Suite.At}", see the Output window` }
			end
			job.Ended(ended[1], ended[2])
		end
		at += 1
		ended = nil
		job = jobs[at]
		if job == nil then
			looks:Disconnect()
			after()
			return
		end
		if job.Says ~= nil then
			show(job.Says)
		end
		Suite.Beat = os.clock()
		-- Deferred, so that this handler has noted the thread before it begins.
		worker = task.defer(function()
			ended = { pcall(job.Run) }
		end)
	end)
end

local jobs: { Job } = {
	{
		Says = "Signet check: step 2, scripts that hang. Studio stands still for ten seconds, twice.",
		Run = function()
			return { Probe.Hang(player) }
		end,
		Ended = function(ok, result)
			if ok then
				answers(result[1], result[2])
			else
				answers({ { Id = "K", What = "scripts that hang", Saw = tostring(result), Want = "no error" } }, {})
			end
		end,
	},
}

local only = home:GetAttribute("Only") -- spec path fragments to select a subset
local files = if players == 1 then Suite.Files(only and string.split(only, ",")) else {}
local passed, failed, skipped, noted, started = 0, 0, 0, 0, 0
for i, file in files do
	table.insert(jobs, {
		Run = function()
			started = if i == 1 then os.clock() else started
			if i % 5 == 1 then
				show(
					`Signet check: step 3, the tests, file {i} of {#files}, {failed} failed. It takes about five minutes, and Studio may be slow meanwhile.`
				)
			end
			return Suite.Run(file)
		end,
		Ended = function(ok, result)
			local outcome = if ok
				then result
				else { Passed = 0, Failed = 1, Skipped = 0, Lines = { `{file.Path}: {result}` } }
			passed += outcome.Passed
			failed += outcome.Failed
			skipped += outcome.Skipped
			for _, line in outcome.Lines do
				noted += 1
				if noted <= MOST_FAILURES then
					table.insert(done, `FAIL {line}`)
				end
			end
		end,
	})
end

inTurn(jobs, function()
	if #files == 0 then
		finish(if players > 1 then "TESTS: not run with more than one player" else `TESTS: no file matches "{only}"`)
		return
	end
	if noted > MOST_FAILURES then
		table.insert(done, `and {noted - MOST_FAILURES} more failures`)
	end
	local pause = `longest without a pause {string.format("%.1f", Suite.Longest)} s, in "{Suite.LongestIn}"`
	finish(
		`TESTS: {passed} passed, {failed} failed, {skipped} skipped (they need the test host), {#files} files, {math.floor(
			os.clock() - started
		)} s; {pause}`
	)
end)
