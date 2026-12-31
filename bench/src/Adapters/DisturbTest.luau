--!nonstrict
-- Adds a single Heartbeat hitch to selected RemoteEvent measurement windows. The
-- widened CPU noise floor exercises the harness's retry rule.

local RunService = game:GetService("RunService")

local RemoteEvent = require(script.Parent.RemoteEvent)

local function startDisturb(ctx, realm: string)
	local settings = ctx.Config.DisturbTest
	if type(settings) ~= "table" or settings.Realm ~= realm then
		return
	end
	local windows, was = 0, false
	RunService.Heartbeat:Connect(function()
		local measuring = ctx.Measuring()
		if measuring and not was then
			windows += 1
			if settings.Windows == "all" or table.find(settings.Windows, windows) then
				local stop, spins = os.clock() + (settings.Ms or 30) / 1000, 0
				while os.clock() < stop do
					spins += 1
				end
			end
		end
		was = measuring
	end)
end

return {
	Name = "DisturbTest",
	Version = "RemoteEvent + chosen windows' burn",
	Kind = "DisturbTest",
	Source = "bench/src/Adapters/DisturbTest.luau (the bench's own)",
	Remotes = "ReplicatedStorage.Bench.Remotes_DisturbTest (created by the adapter, as RemoteEvent's)",
	Notes = "Not a library: the proof of measuring a pair again. RemoteEvent plus one burn at the first frame of "
		.. "chosen measured windows (Config.DisturbTest). Never in All.",

	Server = function(ctx)
		local api = RemoteEvent.Server(ctx)
		startDisturb(ctx, "Server")
		return api
	end,

	Client = function(ctx)
		local api = RemoteEvent.Client(ctx)
		startDisturb(ctx, "Client")
		return api
	end,
}
