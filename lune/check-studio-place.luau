--!nonstrict
-- Runs the place built by lune/studio-place under the test host with its own scripts.
-- Run `lune run lune/check-studio-place [--place=x.rbxl] [comma-separated spec paths |
-- --probe | --two]`. The probe also runs the main script over simulated Roblox remotes.
-- Use --two for a second player.
local process = require("@lune/process")
local task = require("@lune/task")
local makeHost = require("./test-host")
local args = require("./lib/Args")()

local place, only, probe, two = ".cache/builds/SignetCheck.rbxl", nil, false, false
for _, arg in args do
	if string.sub(arg, 1, 8) == "--place=" then
		place = string.sub(arg, 9)
	elseif arg == "--probe" or arg == "--two" then
		probe, two = true, arg == "--two"
	else
		only = string.split(arg, ",")
	end
end

local host = makeHost({ Place = place, RequireJest = false })
local H = host.H
-- As in Studio Play, hide the test host and filesystem from the scripts.
H.Globals.__SignetHost, H.Globals._G.__SignetHost = nil, nil
H.ExtraClasses.FileSystemService = nil
local function noSource()
	error("The current thread cannot access 'Source' (lacking capability Plugin)", 3)
end
H.ClassProps.LuaSourceContainer = { Source = H.Getter(noSource, noSource) }
H.ClassProps.ModuleScript, H.ClassProps.Script = nil, nil
for _, node in host.Game:GetDescendants() do
	if node:IsA("LuaSourceContainer") then
		local state = H.StateOf(node)
		state.Code, state.Props.Source = state.Props.Source, nil -- host loader's copy
		if node:IsA("BaseScript") then
			node.Enabled = not node.Disabled
			local suite = node:IsDescendantOf(host.Game:GetService("ReplicatedStorage"))
				and node.Parent.Parent.Name ~= "ReplicatedStorage"
			assert(not (suite and node.Enabled), `{node:GetFullName()} would run in Studio`)
		end
	end
end
H.Realm, H.Studio, H.Running, H.SignalBehavior = "Server", true, true, "Deferred"
H.Output.Echo = process.env.ECHO == "1"
local Game = host.Game
local home = Game:GetService("ServerScriptService").SignetCheck

local function playProbe()
	-- Skip cases that need cleanup of destroyed scripts' threads and connections,
	-- replication or the parallel phase. The host cannot simulate those.
	local NOT_HERE = { "A1", "A2", "C5", "T4", "T6", "H2" }
	H.ClassEvents.TextBox = { Focused = true }
	local ReplicatedStorage = Game:GetService("ReplicatedStorage")
	local RunService = Game:GetService("RunService")
	local mine = {} -- instances created by the client
	local waiting, heard, sent, budget = {}, {}, {}, 0

	local function size(...): number
		local bytes = 1
		for i = 1, select("#", ...) do
			bytes += H.EstimateRemoteBytes((select(i, ...)))
		end
		return bytes
	end
	local function deliver(remote, event: string, ...)
		if H.StateOf(remote).Class.Is.UnreliableRemoteEvent and size(...) > 1000 then
			return
		end
		table.insert(sent, { remote, event, table.pack(...) })
	end
	local function seen(up: boolean, ...)
		local list = table.pack(H.CopyRemoteArgs(...))
		for i = 1, list.n do
			local value = list[i]
			if H.IsInstance(value) and (if up then mine[value] else not value:IsDescendantOf(ReplicatedStorage)) then
				list[i] = nil
			end
		end
		return table.unpack(list, 1, list.n)
	end
	local fires = H.ClassMethods.BaseRemoteEvent
	function fires.FireServer(self, ...)
		deliver(self, "OnServerEvent", H.LocalPlayer, seen(true, ...))
	end
	function fires.FireClient(self, _player, ...)
		deliver(self, "OnClientEvent", seen(false, ...))
	end
	function fires.FireAllClients(self, ...)
		deliver(self, "OnClientEvent", seen(false, ...))
	end
	local function hand(remote, event, list)
		if remote[event]:HasConnections() then
			H.FireEvent(remote, event, table.unpack(list, 1, list.n))
			return
		end
		if not H.StateOf(remote).Class.Is.UnreliableRemoteEvent then
			waiting[remote] = waiting[remote] or { Event = event }
			if #waiting[remote] < 256 then
				table.insert(waiting[remote], list)
			end
		end
	end
	RunService.PreAnimation:Connect(function(dt)
		for remote, list in waiting do
			if remote[list.Event]:HasConnections() then
				waiting[remote] = nil
				for _, entry in ipairs(list) do
					hand(remote, list.Event, entry)
				end
			end
		end
		budget = math.min(budget + 500 * dt, 500)
		local now, up = sent, 0
		sent = {}
		for _, entry in now do
			if entry[2] == "OnServerEvent" and budget - up < 1 then
				table.insert(sent, entry)
				continue
			end
			up += if entry[2] == "OnServerEvent" then 1 else 0
			hand(entry[1], entry[2], entry[3])
		end
		budget -= up
	end)

	local function realm(client: boolean, actor: boolean)
		local run = setmetatable({}, {
			__index = function(_, key)
				if key == "IsServer" or key == "IsClient" then
					return function()
						return (key == "IsClient") == client
					end
				end
				local value = RunService[key]
				return if type(value) == "function"
					then function(_, ...)
						return value(RunService, ...)
					end
					else value
			end,
		})
		local proxy = setmetatable({}, {
			__index = function(_, key)
				local value = Game[key]
				if type(value) ~= "function" then
					return value
				end
				return function(_, ...)
					if key == "GetService" and (...) == "RunService" then
						return run
					end
					return value(Game, ...)
				end
			end,
		})
		local overlay = { game = proxy }
		if client then
			overlay.Instance = {
				new = function(...)
					local made = H.InstanceLib.new(...)
					mine[made] = true
					return made
				end,
			}
		end
		if actor then
			overlay.task = table.clone(task)
			overlay.task.synchronize = coroutine.isyieldable
			overlay.task.desynchronize = function() end
		end
		return H.Loader.NewScope(overlay), proxy
	end
	local clientScope, clientGame = realm(true, false)
	local actorScope, actorGame = realm(false, true)
	local isDescendant = H.ClassMethods.Instance.IsDescendantOf
	function H.ClassMethods.Instance.IsDescendantOf(self, other)
		return isDescendant(self, if other == clientGame or other == actorGame then Game else other)
	end

	local function start(script, scope)
		local default = H.Loader.Default
		H.Loader.Default = scope or default
		H.Loader.RunScript(script)
		H.Loader.Default = default
	end

	local player = H.AddPlayer({ UserId = 1, Name = "Owner" })
	if two then
		H.AddPlayer({ UserId = 2, Name = "Other" })
	end
	local gui = H.InstanceLib.new("Folder")
	gui.Name, gui.Parent = "PlayerGui", player
	home:SetAttribute("Only", if only then table.concat(only, ",") else "smoke/")
	home:SetAttribute("Hang", 1) -- nothing stops a script here
	host.Start()
	start(home.Main)
	local function boot(context, scope)
		for _, node in ReplicatedStorage.Signet:GetChildren() do
			if node:IsA("Script") and node.RunContext == context then
				start(node, scope)
			end
		end
	end
	boot(H.Enum.RunContext.Server)
	task.wait(1.2)
	H.LocalPlayer = player
	boot(H.Enum.RunContext.Client, clientScope)
	start(Game:GetService("StarterPlayer"):FindFirstChild("SignetCheck", true), clientScope)
	local began, short, actor = os.clock(), home.Short, home.Actor.Main
	local text, last = "", ""
	while not string.find(text, "^DONE") and os.clock() - began < 180 do
		task.wait(0.05)
		if short and short.Enabled then
			start(short)
			short = nil
		end
		if actor and actor.Enabled then
			start(actor, actorScope)
			actor = nil
		end
		text = if gui:FindFirstChild("SignetCheck") then gui.SignetCheck:GetChildren()[1].Text else ""
		local first = string.match(text, "^[^\n]*") or ""
		if first ~= last then
			print(`[{math.floor(os.clock() - began)} s] {first}`)
			last = first
		end
	end
	print(text)
	local wrong = 0
	for id in string.gmatch(text, "NO  (%w+)") do
		wrong += if table.find(NOT_HERE, id) then 0 else 1
	end
	local expected = if two then 60 else 58
	local count = tonumber(string.match(text, "ENGINE: %d+ of (%d+)") or "")
	local testsOk = two or string.find(text, "TESTS: %d+ passed, 0 failed,") ~= nil
	local good = string.find(text, "^DONE") ~= nil and count == expected and wrong == 0 and testsOk
	print(
		if good
			then "check-studio-place: ok"
			else `check-studio-place: {wrong} wrong, {count} of {expected} checks, tests ok: {testsOk}`
	)
	return good
end
if probe then
	local ok, good = xpcall(playProbe, debug.traceback)
	if not ok then
		print(good)
	end
	task.wait()
	-- The place's own threads would keep the process alive.
	process.exit(if ok and good then 0 else 1)
end

host.Start()
H.AddPlayer({ UserId = 1, Name = "Owner" })
local Suite = host.Require(home.Suite)
local started = os.clock()
local passed, failed, skipped, longest = 0, 0, 0, 0
local files = Suite.Files(only)
for i, file in files do
	local ran, outcome = pcall(Suite.Run, file)
	if ran then
		passed += outcome.Passed
		failed += outcome.Failed
		skipped += outcome.Skipped
		for _, line in outcome.Lines do
			print(`FAIL {line}`)
		end
	else
		failed += 1
		print(`FAIL {file.Path}: {outcome}`)
	end
	if Suite.Longest > 1 then
		print(`{string.format("%.1f", Suite.Longest)} s without a pause: {file.Path}: {Suite.LongestIn}`)
	end
	longest = math.max(longest, Suite.Longest)
	Suite.Longest = 0
	if i % 20 == 0 then
		print(`{i} of {#files}, {math.floor(os.clock() - started)} s, {math.floor(gcinfo() / 1024)} MB`)
	end
end
print(`{passed} passed, {failed} failed, {skipped} skipped, {#files} files, {math.floor(os.clock() - started)} s`)
print(`longest without a pause: {string.format("%.1f", longest)} s`)
task.wait()
process.exit(if failed == 0 and passed > 0 then 0 else 1)
