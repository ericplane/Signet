--!strict
-- A server frame includes the Heartbeat callback and the flush it requests. An idle
-- server finishes the frame in the callback.
local Beat = {}

--- Passes the simulated endpoint's Heartbeat callbacks to timed, which calls run(dt).
function Beat.Wrap(endpoint: any, timed: (run: (dt: number) -> (), dt: number) -> ()): ()
	local beats = endpoint.Heartbeats
	for i, run in beats do
		beats[i] = function(dt)
			timed(run, dt)
		end
	end
end

return Beat
