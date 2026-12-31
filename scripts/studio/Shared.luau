--!nonstrict
-- The probe reads these counters after it destroys Short.server.luau
-- to see which callbacks still run.
local Shared = { Beats = 0, Heard = 0, Delayed = false, Deferred = false }

function Shared.Runner()
	return coroutine.create(function()
		while true do
			coroutine.yield()()
		end
	end)
end

function Shared.UseShort(maker, bell)
	Shared.Own, Shared.Late = Shared.Runner(), Shared.Runner()
	coroutine.resume(Shared.Own)
	coroutine.resume(Shared.Late)
	local _, made = coroutine.resume(maker)
	coroutine.resume(made)
	Shared.Made = made
	Shared.Connection = game:GetService("RunService").Heartbeat:Connect(function()
		Shared.Beats += 1
	end)
	bell.Event:Connect(function()
		Shared.Heard += 1
	end)
	task.delay(0.3, function()
		Shared.Delayed = true
	end)
	task.defer(function()
		Shared.Deferred = true
	end)
end

return Shared
