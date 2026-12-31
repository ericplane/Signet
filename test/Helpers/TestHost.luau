--!strict
-- The same specs drive virtual frames in Lune and engine frames in Studio.
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

-- selene: allow(global_usage) -- the Lune host publishes itself on _G (absent in Studio)
local host: any = (_G :: any).__SignetHost

local TestHost = {}

TestHost.IsLune = host ~= nil

-- Only Lune exposes the host controls. Studio leaves Raw nil.
TestHost.Raw = host

local function luneOnly(name: string)
	if host == nil then
		error(`TestHost.{name} needs the Lune host (lune/run-tests); guard the spec with TestHost.IsLune`, 3)
	end
	return host
end

function TestHost.Step(frames: number?)
	if host then
		host.Clock.Step(frames)
		return
	end
	for _ = 1, frames or 1 do
		RunService.Heartbeat:Wait()
	end
end

--- Runs frames until the given number of seconds has passed. Lune uses virtual time.
function TestHost.Advance(seconds: number)
	if host then
		host.Clock.Advance(seconds)
		return
	end
	-- SignetGuards reads the server clock, which can run up to 0.6% apart from the
	-- local clock. Wait for both.
	local deadline, serverDeadline = os.clock() + seconds, workspace:GetServerTimeNow() + seconds
	repeat
		RunService.Heartbeat:Wait()
	until os.clock() >= deadline and workspace:GetServerTimeNow() >= serverDeadline
end

--- Pauses automatic frames in Lune. Studio cannot pause its frames.
function TestHost.Pause()
	if host then
		host.Clock.Pause()
	end
end

function TestHost.Resume()
	if host then
		host.Clock.Resume()
	end
end

--- Returns virtual time in Lune and time() in Studio.
function TestHost.Now(): number
	if host then
		return host.Clock.Now()
	end
	return time()
end

--- In Lune, parents the player to Players before firing PlayerAdded.
function TestHost.AddPlayer(options: { UserId: number?, Name: string?, DisplayName: string?, Ping: number? }?): Player
	return luneOnly("AddPlayer").Players.Add(options)
end

--- In Lune, fires PlayerRemoving before unparenting the player.
function TestHost.RemovePlayer(player: Player)
	luneOnly("RemovePlayer").Players.Remove(player)
end

function TestHost.Players(): { Player }
	return Players:GetPlayers()
end

--- Sets the Lune realm to Server or Client. On the client, localPlayer becomes
--- Players.LocalPlayer.
function TestHost.SetRealm(realm: "Server" | "Client", localPlayer: Player?)
	luneOnly("SetRealm").SetRealm(realm, localPlayer)
end

--- Returns Lune's log of remote calls. Each entry includes Remote, Name, Method,
--- Player, Args and Bytes.
function TestHost.RemoteLog(): { any }
	return luneOnly("RemoteLog").Remotes.Log()
end

--- Returns the Type, Message and Time of each print or warn call captured in Lune.
function TestHost.Output(): { any }
	return luneOnly("Output").Output.Entries()
end

--- Controls whether Lune echoes print and warn during noisy specs.
--- Studio ignores this setting.
function TestHost.SetEcho(value: boolean)
	if host then
		host.Output.SetEcho(value)
	end
end

--- Runs all queued deferred event handlers in Lune. Studio drains its queue at its own
--- resumption points.
function TestHost.FlushDeferred()
	if host then
		host.FlushDeferred()
	else
		task.wait()
	end
end

--- Returns the process environment in Lune. Studio has no environment variables and
--- returns an empty table.
function TestHost.Env(): { [string]: string }
	if host then
		return host.Env
	end
	return {}
end

return table.freeze(TestHost)
