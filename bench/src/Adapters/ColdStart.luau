--!nonstrict
-- With LoadAll and ColdStart, this entry connects last so its callbacks run first. They
-- pay the cost of starting the engine threads and interpreter each frame. Otherwise the
-- last library loaded pays it. The bench never measures this entry.

local RunService = game:GetService("RunService")

local SIGNALS = { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat" }

local function empty() end

local Queue = {}
Queue.__index = Queue

function Queue.Waiting(self): boolean
	return self.Used > 0
end

-- This callback works on its own data without allocating or calling the engine. It
-- exercises fields, arrays, a map, a buffer, arithmetic, closures and method calls.
-- Each built-in occurs in the frame code of at least six of the 20 other libraries.
local function ordinary(): () -> number
	local queue = setmetatable({ Used = 0, Due = 0, Bytes = buffer.create(32) }, Queue)
	local list = table.create(8)
	local peers = {}
	for i = 1, 6 do
		peers[`Peer{i}`] = { Queued = 0, Ready = i % 2 == 0 }
	end
	local frames, mean = 0, 1 / 60
	local function smooth(dt: number): number
		mean += (dt - mean) * 0.05
		return mean
	end
	return function(): number
		local now = os.clock()
		frames += 1
		local sum = math.max(smooth(1 / 60), 0)
		if now >= queue.Due or frames % 30 == 0 then
			queue.Due = now + 0.5
		end
		local bytes = queue.Bytes
		for i = 1, 6 do
			table.insert(list, i * 3 // 2)
			buffer.writeu16(bytes, 2 * i, list[i])
		end
		for i, v in list do
			sum += v - buffer.readu16(bytes, 2 * i)
		end
		for _, peer in peers do
			if peer.Ready and peer.Queued == 0 then
				sum += 1
			end
		end
		if not queue:Waiting() and next(peers) ~= nil and type(sum) == "number" and typeof(bytes) == "buffer" then
			buffer.copy(bytes, 16, bytes, 0, math.floor(buffer.len(bytes) / 2))
			local first, second = table.unpack(list, 1, 2)
			sum += buffer.readu8(bytes, 18) + first + second
		end
		pcall(smooth, 1 / 60)
		table.clear(list)
		return if coroutine.running() == nil then 0 else sum
	end
end

local function start()
	for _, signal in SIGNALS do
		local ran = true
		local function body()
			while true do
				pcall(empty)
				ran = true
				coroutine.yield()
			end
		end
		local thread = coroutine.create(body)
		local steps = ordinary()
		local event: RBXScriptSignal = (RunService :: any)[signal]
		event:Connect(function()
			-- A script timeout can end threads due to resume after a stall. The flag
			-- detects a missed turn without a thread status call.
			if not ran then
				thread = coroutine.create(body)
			end
			ran = false
			task.defer(thread)
			steps()
		end)
	end
end

return {
	Name = "ColdStart",
	Version = "ordinary Luau steps, a deferred thread and a protected call a frame on each frame signal",
	Kind = "ColdStart",
	Source = "bench/src/Adapters/ColdStart.luau (the bench's own)",
	Remotes = "none",
	Notes = "Not a library: set up last under Config.LoadAll, after every library, so its callbacks on PreSimulation, "
		.. "Stepped, PostSimulation and Heartbeat run ahead of those the libraries connected at set-up and take the "
		.. "frame's cold start that would otherwise fall on the last library loaded: a thread deferred and resumed and "
		.. "a protected call, and the ordinary steps of a frame callback on data of its own. A thread that "
		.. "has not run since its last deferral is replaced: a stall that runs out the script timeout ends the threads "
		.. "resumed after it. Never run, never measured, never ranked.",

	Server = function(_ctx)
		start()
		return {}
	end,

	Client = function(_ctx)
		start()
		return {}
	end,
}
