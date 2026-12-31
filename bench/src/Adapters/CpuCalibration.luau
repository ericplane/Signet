--!nonstrict
-- Adds a known amount of CPU work to RemoteEvent. The callback and its deferred thread
-- run only in this entry's measured window so the idle subtraction preserves their
-- cost.

local RunService = game:GetService("RunService")

local RemoteEvent = require(script.Parent.RemoteEvent)

-- The callback and its deferred thread each burn this many ms per 1/60 s of frame time.
local BURN_MS = 0.5
-- Each remote handler adds this many microseconds per delivery to the receive span.
local RECV_BURN_US = 50

local function burnUntil(stop: number): number
	local spins = 0
	while os.clock() < stop do
		spins += 1
	end
	return spins
end

-- Scale the burn by frame time so the injected CPU cost per second holds across frame
-- rates.
local function startBurn(ctx)
	local measuring = ctx.Measuring
	local pending = 0
	local deferred = coroutine.create(function()
		while true do
			burnUntil(os.clock() + pending / 1000)
			coroutine.yield()
		end
	end)
	RunService.Heartbeat:Connect(function(dt: number)
		if measuring and measuring() then
			local start = os.clock()
			local ms = BURN_MS * dt * 60
			pending = ms
			task.defer(deferred)
			burnUntil(start + ms / 1000)
		end
	end)
end

-- Start the timer inside the receive handler so the receive span includes the injected
-- work.
local RECEIVES =
	{ "OnSmall", "OnMixed", "OnUpload", "OnHit", "OnMany", "OnEntities", "OnBools", "OnInventory", "OnTargets" }

local function withReceiveBurn(api: any, ctx: any): any
	local measuring = ctx.Measuring
	for _, name in RECEIVES do
		local inner = api[name]
		if type(inner) == "function" then
			api[name] = function(cb)
				return inner(function(...)
					local start = os.clock()
					if measuring and measuring() then
						burnUntil(start + RECV_BURN_US / 1e6)
					end
					return cb(...)
				end)
			end
		end
	end
	return api
end

return {
	Name = "CpuCalibration",
	Version = "RemoteEvent + 60 ms/s + 50 us/delivery",
	Kind = "Calibration",
	-- The bench excludes the calibration entry from All and from the rankings.
	Calibration = true,
	Source = "bench/src/Adapters/CpuCalibration.luau (the bench's own)",
	Remotes = "ReplicatedStorage.Bench.Remotes_CpuCalibration (created by the adapter, as RemoteEvent's)",
	Notes = "Not a library: the CPU summary's known answer. RemoteEvent plus 60 ms/s of burn during the measured "
		.. "window (0.5 ms per 1/60 s of frame time in its Heartbeat callback and as much in a thread it defers); its "
		.. "span CPU should exceed RemoteEvent's by about 60 ms/s in every realm. Plus 50 us per delivery in its "
		.. "remote-event handlers: its receive term should exceed RemoteEvent's by 0.05 ms per delivery per second. "
		.. "Never in All, never ranked.",

	Server = function(ctx)
		local api = withReceiveBurn(RemoteEvent.Server(ctx), ctx)
		startBurn(ctx)
		return api
	end,

	Client = function(ctx)
		local api = withReceiveBurn(RemoteEvent.Client(ctx), ctx)
		startBurn(ctx)
		return api
	end,
}
