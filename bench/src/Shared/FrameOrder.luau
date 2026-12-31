--!strict
-- Probes the order of frame signals and their callbacks so the harness can place sends
-- relative to library flushes.

local RunService = game:GetService("RunService")

local FrameOrder = {}

export type Order = {
	Signal: string,
	NewestFirst: boolean?, -- nil if callback order is unknown
	PostSimulationFirst: boolean?, -- nil if signal order is unknown
	Sequence: string, -- one probed frame in firing order
	Short: string,
	Text: string,
}

export type Tick = {
	Order: Order?,
	Rebind: (self: Tick) -> (),
	Await: (self: Tick, timeout: number) -> Order?,
}

local PROBE_FRAMES = 8
local TAGS_PER_FRAME = 7
-- Each tag maps to the previous connection on the same signal.
local PREVIOUS = { H2 = "H1", H3 = "H2", P2 = "P1", P3 = "P2" }

--- PreSimulation (S) fires before both post-physics signals. The probe connects
--- Heartbeat handlers H1 to H3 and PostSimulation handlers P1 to P3 in index order.
function FrameOrder.Analyze(seq: { string }): Order
	local newest, oldest, heartbeatFirst, postFirst = 0, 0, 0, 0
	for i = 1, #seq - 1 do
		local a, b = seq[i], seq[i + 1]
		if PREVIOUS[a] == b then
			newest += 1
		elseif PREVIOUS[b] == a then
			oldest += 1
		end
		if a == "S" then
			local signal = string.sub(b, 1, 1)
			if signal == "H" then
				heartbeatFirst += 1
			elseif signal == "P" then
				postFirst += 1
			end
		end
	end
	local newestFirst: boolean? = if newest > 0 and oldest == 0
		then true
		elseif oldest > 0 and newest == 0 then false
		else nil
	local postSimulationFirst: boolean? = if postFirst > 0 and heartbeatFirst == 0
		then true
		elseif heartbeatFirst > 0 and postFirst == 0 then false
		else nil
	local signal = if postSimulationFirst == true then "PostSimulation" else "Heartbeat"

	local frame = {}
	local start = table.find(seq, "S")
	if start then
		for i = start, math.min(#seq, start + TAGS_PER_FRAME - 1) do
			table.insert(frame, seq[i])
		end
	end
	local sequence = table.concat(frame, " ")
	local probed = if sequence ~= "" then sequence else "no PreSimulation handler fired"

	local connections = if newestFirst == true
		then "connections fire newest first, so the tick is reconnected before every Warmup and Measure"
		elseif
			newestFirst == false
		then "connections fire oldest first, so the tick, connected before any library, stays first"
		else "connection order not determined; the tick is reconnected before every window (Studio's newest-first order)"
	local signals = if postSimulationFirst == true
		then "PostSimulation fires before Heartbeat"
		elseif postSimulationFirst == false then "Heartbeat fires before PostSimulation"
		else "Heartbeat / PostSimulation order not determined"
	-- Only a fully determined order guarantees placement.
	local placed = if newestFirst ~= nil and postSimulationFirst ~= nil
		then ", before every library's own flush"
		else ""
	return {
		Signal = signal,
		NewestFirst = newestFirst,
		PostSimulationFirst = postSimulationFirst,
		Sequence = sequence,
		Short = `{signal}, {if newestFirst == false then "connected first" else "reconnected per window"}`,
		Text = `tick on {signal}{placed}: {connections}; {signals} (probed frame: {probed})`,
	}
end

--- Observe tagged callbacks for about PROBE_FRAMES frames to determine firing order.
function FrameOrder.Probe(): Order
	local seq: { string } = {}
	local limit = PROBE_FRAMES * TAGS_PER_FRAME
	local function tag(name: string): (...any) -> ()
		return function()
			if #seq < limit then
				table.insert(seq, name)
			end
		end
	end
	local conns: { RBXScriptConnection } = { RunService.PreSimulation:Connect(tag("S")) }
	for i = 1, 3 do
		table.insert(conns, RunService.Heartbeat:Connect(tag(`H{i}`)))
	end
	for i = 1, 3 do
		table.insert(conns, RunService.PostSimulation:Connect(tag(`P{i}`)))
	end
	local started = os.clock()
	while #seq < limit and os.clock() - started < 2 do
		task.wait()
	end
	for _, conn in conns do
		conn:Disconnect()
	end
	return FrameOrder.Analyze(seq)
end

--- Send on the earlier signal, ahead of the library's flush. A send that misses the
--- flush waits an extra frame.
function FrameOrder.Tick(fn: (number) -> (), other: ((number) -> ())?): Tick
	local active = "Heartbeat"
	local function on(signal: string): (number) -> ()
		return function(dt: number)
			if active == signal then
				fn(dt)
			elseif other then
				other(dt)
			end
		end
	end
	local conns: { [string]: RBXScriptConnection } = {
		Heartbeat = RunService.Heartbeat:Connect(on("Heartbeat")),
		PostSimulation = RunService.PostSimulation:Connect(on("PostSimulation")),
	}
	local tick = {} :: Tick
	tick.Order = nil
	function tick.Rebind(self: Tick)
		local order = self.Order
		if order == nil or order.NewestFirst == false then
			return
		end
		-- Reconnect both signals when newest-first dispatch puts the new callback ahead
		-- of the library's flush.
		for _, signal in { "Heartbeat", "PostSimulation" } do
			conns[signal]:Disconnect()
			conns[signal] = ((RunService :: any)[signal] :: RBXScriptSignal):Connect(on(signal))
		end
	end
	function tick.Await(self: Tick, timeout: number): Order?
		local waited = 0
		while self.Order == nil and waited < timeout do
			waited += task.wait()
		end
		return self.Order
	end
	task.spawn(function()
		local order = FrameOrder.Probe()
		active = order.Signal
		tick.Order = order
	end)
	return tick
end

return FrameOrder
