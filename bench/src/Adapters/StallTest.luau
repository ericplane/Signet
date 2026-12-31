--!nonstrict
-- Adds a busy loop to RemoteEvent's server frame callback so the harness can attribute
-- a stall and exercise recovery.

local RunService = game:GetService("RunService")

local RemoteEvent = require(script.Parent.RemoteEvent)

local function startStall(ctx)
	local settings = ctx.Config.StallTest or {}
	local scenario = settings.Scenario
	local seconds = if type(settings.Seconds) == "number" then settings.Seconds else 15
	local stalling, dropped = scenario == "Setup" or scenario == "Load", false
	local signal = if settings.Signal == "PreSimulation" then RunService.PreSimulation else RunService.Heartbeat
	signal:Connect(function()
		if dropped then
			return
		end
		if not stalling then
			stalling = scenario ~= nil and ctx.Scenario() == scenario
			if not stalling then
				return
			end
		end
		-- The stall continues every frame even when another library takes its turn.
		local stop, spins = os.clock() + seconds, 0
		while os.clock() < stop do
			spins += 1
		end
	end)
	return function()
		dropped = settings.Recovers == true
	end
end

return {
	Name = "StallTest",
	Version = "RemoteEvent + server stall",
	Kind = "StallTest",
	-- The bench excludes the stall check from All and from the rankings.
	StallTest = true,
	Source = "bench/src/Adapters/StallTest.luau (the bench's own)",
	Remotes = "ReplicatedStorage.Bench.Remotes_StallTest (created by the adapter, as RemoteEvent's)",
	Notes = "Not a library: the stall guard's proof. RemoteEvent plus a busy loop of Config.StallTest.Seconds in its own "
		.. "server Heartbeat callback in every frame from the start of Config.StallTest.Scenario on. Never in All, never "
		.. "ranked.",
	LoadAtTurn = function(config)
		return if (config.StallTest or {}).Scenario == "Setup"
			then "it stalls the server from its setup on (Config.StallTest.Scenario = 'Setup'), which the stall guard "
				.. "sees only in its turn"
			else nil
	end,

	Server = function(ctx)
		local api = RemoteEvent.Server(ctx)
		api.DropQueued = startStall(ctx)
		return api
	end,

	Client = function(ctx)
		return RemoteEvent.Client(ctx)
	end,
}
