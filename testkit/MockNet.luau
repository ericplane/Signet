--!strict
-- Simulates remote delivery, scheduling and player lifetimes on a shared frame clock.

local FakePlayer = require(script.Parent.FakePlayer)
local Rng = require(script.Parent.Rng)

-- Each clock reading adds about one step of key arithmetic in seconds.
local CPU_STEP = 1e-5

export type Config = {
	Dt: number?, -- seconds per frame, 1/60 by default
	Latency: number?, -- one way, seconds (Loopback default 0)
	Jitter: number?,
	Loss: number?,
	Duplicate: number?,
	Reorder: number?,
	ReorderDelay: number?,
	-- A lost reliable message waits this many seconds for a resend. At zero, the
	-- default, loss affects only unreliable messages.
	Resend: number?,
	C2SRate: number?, -- 500 calls/s
	C2SBurst: number?,
	QueueCap: number?, -- messages per queue, 256 by default
	UreCap: number?, -- 1000 B
	Seed: number?,
	-- Every player this network creates goes in Net._Internal.FakePlayers.
	FakePlayers: { [any]: true }?,
	-- Without this function no runtime has Host.Blake3.
	Blake3: ((buffer) -> buffer)?,
	-- The server has Blake3 by default when supplied. Set this to false to disable it.
	ServerBlake3: boolean?,
	-- SubFrame gives each client Heartbeat its own time and runs them in order. By
	-- default all Heartbeats see the step's time.
	SubFrame: boolean?,
}

export type Conditions = {
	Latency: number?,
	Jitter: number?,
	Loss: number?,
	Duplicate: number?,
	Reorder: number?,
	ReorderDelay: number?,
	Resend: number?,
}

export type PlayerOptions = {
	UserId: number?,
	-- Loopback waits this many seconds before starting the client.
	LoadDelay: number?,
	-- The default is one client Heartbeat per server frame. Fps sets a rate per second.
	Fps: number?,
	AnnounceDelay: number?, -- seconds before PlayerAdded, zero by default
	-- By default the client uses Config.Blake3. Set this to false to disable it.
	Blake3: boolean?,
}

type Msg = { At: number, Lane: string, Args: { any }, N: number, Seq: number }
type Fifo = { Items: { Msg }, Head: number, Tail: number, Last: number }
type Handler = (...any) -> ()
type Slot = { Fn: Handler, Runner: thread?, Connected: boolean }

-- The server and each client have separate endpoints.
type Endpoint = {
	Realm: "Server" | "Client",
	Index: number,
	Alive: boolean,
	Heartbeats: { (dt: number) -> () },
	Closing: { () -> () },
	Stamps: { [string]: string },
	ServerKey: buffer?, -- client's local write to the published server key
	ServerMode: string?, -- client's local write to the published server mode
	Seams: any,
	Rng: Rng.Rng,
	Blake3: ((buffer) -> buffer)?, -- this runtime's Host.Blake3
}

type Conn = {
	Player: any,
	Alive: boolean,
	Removing: boolean?,
	Endpoint: Endpoint,
	-- Other players' sends must never change this player's random draws.
	Rng: Rng.Rng,
	Listeners: { [string]: { Slot } },
	Queues: { [string]: { Msg } },
	S2CRel: Fifo,
	S2CU: { Msg },
	C2SRel: Fifo,
	C2SU: { Msg },
	Throttle: Fifo,
	TokR: number,
	TokU: number,
	Fps: number,
	Frames: number,
	-- The Frames counter uses this rate. In SubFrame the scheduler picks up Fps changes
	-- when it schedules the next Heartbeat.
	Rate: number,
	LoadDelay: number,
	Drops: { [string]: number },
	Corrupt: { [string]: { (frame: buffer) -> () } },
}

type Timer = {
	At: number,
	Seq: number,
	Fn: any, -- function or thread
	Args: { any },
	N: number,
	Owner: Endpoint?,
	Cancelled: boolean,
}

type DeferQueue = {
	Fn: { any },
	Owner: { any },
	N: { number },
	Base: { number },
	Args: { any },
	Head: number,
	Tail: number,
	Top: number,
}

type Watcher = { Endpoint: Endpoint, Callback: (player: any) -> () }

local MockNet = {}

-- Only U and V are unreliable lanes.
local LANES = { H = false, R = false, B = false, U = true, V = true }
-- Roblox drops deeper deferrals. The mock uses the documented limit of 10 even though a
-- staff post gives 80.
local MAX_DEFER_DEPTH = 10
-- SubFrame stops the network if one step needs more than this many client Heartbeats.
local MAX_BEATS_PER_STEP = 100000
-- A sum of delays can round up. In SubFrame a send this many seconds late still arrives
-- at the Heartbeat or step.
local SLACK = 1e-9
-- Allow this relative rounding error in a Heartbeat deadline.
local ROUND = 1e-12

local function fifo(): Fifo
	return { Items = {}, Head = 1, Tail = 0, Last = 0 }
end

local function push(q: Fifo, m: Msg)
	if q.Head > q.Tail and q.Tail > 0 then
		-- Reuse the empty queue's slots so the array cannot grow without bound.
		q.Head, q.Tail = 1, 0
	end
	q.Tail += 1
	q.Items[q.Tail] = m
end

local function fifoCount(q: Fifo): number
	return q.Tail - q.Head + 1
end

local function varintLen(len: number): number
	return if len < 128 then 1 elseif len < 16384 then 2 else 3
end

-- A buffer or string costs one tag byte, a variable-length count and the data itself.
local function argSize(v: any): number
	local t = typeof(v)
	if t == "buffer" then
		local len = buffer.len(v)
		return 1 + varintLen(len) + len
	elseif t == "string" then
		local len = #v
		return 1 + varintLen(len) + len
	elseif t == "number" then
		return 9
	elseif t == "Instance" then
		return 6
	end
	return 1
end

local function argsSize(args: { any }, n: number): number
	local size = 1
	for i = 1, n do
		size += argSize(args[i])
	end
	return size
end

local function bufferBytes(args: { any }, n: number): number
	local bytes = 0
	for i = 1, n do
		local v = args[i]
		if typeof(v) == "buffer" then
			bytes += buffer.len(v)
		end
	end
	return bytes
end

-- Roblox gives the receiver its own buffer, so copy buffers for delivery.
local function copyArgs(args: { any }, n: number): { any }
	local out = table.create(n)
	for i = 1, n do
		local v = args[i]
		if typeof(v) == "buffer" then
			local c = buffer.create(buffer.len(v))
			buffer.copy(c, 0, v, 0, buffer.len(v))
			out[i] = c
		else
			out[i] = v
		end
	end
	return out
end

local function checkLane(lane: any, verb: string): boolean
	local unreliable = LANES[lane]
	if unreliable == nil then
		error(`SignetTest: MockNet.{verb}: unknown lane {tostring(lane)} (expected "H", "R", "B", "U" or "V")`, 3)
	end
	return unreliable
end

local function nonNegative(value: any, default: number, name: string): number
	if value == nil then
		return default
	end
	if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge then
		error(`SignetTest: MockNet: {name} must be a finite number >= 0, got {tostring(value)}`, 3)
	end
	return value
end

local function probability(value: any, name: string): number
	local p = nonNegative(value, 0, name)
	if p > 1 then
		error(`SignetTest: MockNet: {name} must be a probability in 0..1, got {tostring(value)}`, 3)
	end
	return p
end

-- Scheduled work --------------------------------------------------------------

local function recordError(net: any, co: thread, err: any)
	local message = if type(err) == "string" then err else tostring(err)
	table.insert(net.Errors, debug.traceback(co, message))
end

-- Like task.spawn, start a coroutine immediately. Collect any error and end only that
-- thread.
local function spawn(net: any, fnOrThread: any, ...: any): thread
	local co = if type(fnOrThread) == "thread" then fnOrThread else coroutine.create(fnOrThread)
	net.Threads[co] = true
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		recordError(net, co, err)
	end
	return co
end

-- The loopback check sets net.Probe to charge work to its endpoint. Enter(owner, kind)
-- returns the token for Leave. The mock's own work has no owner.
local function spawnAs(net: any, owner: any, kind: string, fnOrThread: any, ...: any): thread
	local probe = net.Probe
	if probe == nil then
		return spawn(net, fnOrThread, ...)
	end
	local co = if type(fnOrThread) == "thread" then fnOrThread else coroutine.create(fnOrThread)
	net.Threads[co] = true
	local token = probe.Enter(owner, kind)
	local ok, err = coroutine.resume(co, ...)
	probe.Leave(token)
	if not ok then
		recordError(net, co, err)
	end
	return co
end

local function ownerAlive(owner: Endpoint?): boolean
	return owner == nil or owner.Alive
end

local function startScheduled(net: any, fn: any, args: { any }, n: number, owner: any, kind: string)
	if type(fn) == "thread" and coroutine.status(fn) == "dead" then
		return
	end
	if net.Probe == nil then
		spawn(net, fn, table.unpack(args, 1, n)) -- no probe overhead
	else
		spawnAs(net, owner, kind, fn, table.unpack(args, 1, n))
	end
end

local function heapLess(a: Timer, b: Timer): boolean
	return a.At < b.At or (a.At == b.At and a.Seq < b.Seq)
end

local function heapPush(heap: { Timer }, t: Timer)
	local i = #heap + 1
	heap[i] = t
	while i > 1 do
		local parent = i // 2
		if heapLess(heap[i], heap[parent]) then
			heap[i], heap[parent] = heap[parent], heap[i]
			i = parent
		else
			break
		end
	end
end

local function heapPop(heap: { Timer }): Timer
	local top = heap[1]
	local n = #heap
	heap[1] = heap[n]
	heap[n] = nil
	n -= 1
	local i = 1
	while true do
		local l, r = 2 * i, 2 * i + 1
		local smallest = i
		if l <= n and heapLess(heap[l], heap[smallest]) then
			smallest = l
		end
		if r <= n and heapLess(heap[r], heap[smallest]) then
			smallest = r
		end
		if smallest == i then
			break
		end
		heap[i], heap[smallest] = heap[smallest], heap[i]
		i = smallest
	end
	return top
end

local function delay(net: any, owner: Endpoint?, seconds: number?, fn: any, ...: any): Timer
	local s = seconds or 0
	if s ~= s or s < 0 then
		s = 0
	end
	net.Seq += 1
	local timer: Timer = {
		At = net.Now + s,
		Seq = net.Seq,
		Fn = fn,
		Args = { ... },
		N = select("#", ...),
		Owner = owner,
		Cancelled = false,
	}
	heapPush(net.Timers, timer)
	return timer
end

local function defer(net: any, owner: Endpoint?, fn: any, ...: any)
	local q: DeferQueue = net.Deferred
	local tail = q.Tail + 1
	local n = select("#", ...)
	local top = q.Top
	q.Tail = tail
	q.Fn[tail] = fn
	q.Owner[tail] = owner or false
	q.N[tail] = n
	q.Base[tail] = top
	local args = q.Args
	for k = 1, n do
		args[top + k] = (select(k, ...))
	end
	q.Top = top + n
end

local function deferQueue(): DeferQueue
	return { Fn = {}, Owner = {}, N = {}, Base = {}, Args = {}, Head = 1, Tail = 0, Top = 0 }
end

local function deferCount(q: DeferQueue): number
	return q.Tail - q.Head + 1
end

local function deferReset(q: DeferQueue)
	local fns, owners, args = q.Fn, q.Owner, q.Args
	for i = 1, q.Tail do
		-- Release references but keep the slots allocated for the next drain.
		fns[i] = false
		owners[i] = false
	end
	for i = 1, q.Top do
		args[i] = false
	end
	q.Head, q.Tail, q.Top = 1, 0, 0
end

-- As with task.defer, work deferred during a drain runs in that same drain.
local function drainDeferred(net: any)
	local q: DeferQueue = net.Deferred
	if q.Tail < q.Head then
		return
	end
	local depth, last = 1, q.Tail
	while q.Head <= q.Tail do
		if q.Head > last then
			depth += 1
			last = q.Tail
			if depth > MAX_DEFER_DEPTH then
				table.insert(
					net.Errors,
					`SignetTest: MockNet: deferred work did not settle within {MAX_DEFER_DEPTH} levels (Roblox drops the rest)`
				)
				deferReset(q)
				return
			end
		end
		local i = q.Head
		q.Head = i + 1
		local fn, owner, n, base = q.Fn[i], q.Owner[i], q.N[i], q.Base[i]
		if owner == false then
			owner = nil
		end
		if ownerAlive(owner) and not (type(fn) == "thread" and coroutine.status(fn) == "dead") then
			if net.Probe ~= nil then
				spawnAs(net, owner, "defer", fn, table.unpack(q.Args, base + 1, base + n))
			elseif n == 0 then
				-- Resuming a parked thread needs neither unpack nor another call.
				spawn(net, fn)
			else
				spawn(net, fn, table.unpack(q.Args, base + 1, base + n))
			end
		end
	end
	deferReset(q)
end

-- Timers scheduled during this phase wait for the next frame, so Wait(0) cannot spin.
local function runTimers(net: any)
	local heap: { Timer } = net.Timers
	local later: { Timer } = if net.StepDepth > 1 then {} else net.LaterScratch
	local serverEndpoint = net.Server
	local stalled = net.StalledNow
	local lastSeq = net.Seq
	while heap[1] ~= nil and heap[1].At <= net.Now do
		local timer = heapPop(heap)
		if timer.Seq > lastSeq then
			table.insert(later, timer)
			continue
		end
		if timer.Cancelled or not ownerAlive(timer.Owner) then
			continue
		end
		if stalled and timer.Owner == serverEndpoint then
			-- A frozen server's timers wait until it resumes.
			table.insert(later, timer)
			continue
		end
		startScheduled(net, timer.Fn, timer.Args, timer.N, timer.Owner, "timer")
	end
	for i, timer in later do
		heapPush(heap, timer)
		later[i] = nil
	end
end

local function cancel(handle: any)
	if type(handle) == "table" and handle.Seq ~= nil then
		handle.Cancelled = true
	elseif type(handle) == "thread" then
		local status = coroutine.status(handle)
		if status == "suspended" then
			coroutine.close(handle)
		elseif status ~= "dead" then
			error("SignetTest: Scheduler.Cancel: cannot cancel a running thread", 3)
		end
	end
end

-- Network setup ---------------------------------------------------------------

local function applyConditions(net: any, c: Conditions)
	net.Latency = nonNegative(c.Latency, net.Latency or 0, "Latency")
	net.Jitter = nonNegative(c.Jitter, net.Jitter or 0, "Jitter")
	net.Loss = if c.Loss == nil then net.Loss or 0 else probability(c.Loss, "Loss")
	net.Duplicate = if c.Duplicate == nil then net.Duplicate or 0 else probability(c.Duplicate, "Duplicate")
	net.Reorder = if c.Reorder == nil then net.Reorder or 0 else probability(c.Reorder, "Reorder")
	net.ReorderDelay = nonNegative(c.ReorderDelay, net.ReorderDelay or 0.1, "ReorderDelay")
	net.Resend = nonNegative(c.Resend, net.Resend or 0, "Resend")
end

local function newEndpoint(net: any, realm: "Server" | "Client", index: number, blake3: boolean?): Endpoint
	return {
		Realm = realm,
		Index = index,
		Alive = true,
		Heartbeats = {},
		Closing = {},
		Stamps = {},
		Seams = nil,
		-- Each runtime needs a separate random stream so changing network conditions
		-- cannot change the simulated keys.
		Rng = Rng.New((net.Seed + index * 1000003) % 4294967296),
		Blake3 = if blake3 == false then nil else net.Blake3,
	}
end

-- Creates a deterministic mock network with zero latency by default.
function MockNet.New(config: Config?): any
	local c: Config = config or {}
	if type(c) ~= "table" then
		error(`SignetTest: MockNet.New: config must be a table, got {typeof(config)}`, 2)
	end
	local seed = c.Seed or 1
	if type(seed) ~= "number" or seed ~= seed or math.abs(seed) == math.huge then
		error(`SignetTest: MockNet.New: Seed must be a finite number, got {tostring(c.Seed)}`, 2)
	end
	if c.Blake3 ~= nil and type(c.Blake3) ~= "function" then
		error(`SignetTest: MockNet.New: Blake3 must be a function or nil, got {typeof(c.Blake3)}`, 2)
	end
	if c.SubFrame ~= nil and type(c.SubFrame) ~= "boolean" then
		error(`SignetTest: MockNet.New: SubFrame must be a boolean or nil, got {typeof(c.SubFrame)}`, 2)
	end
	local dt = nonNegative(c.Dt, 1 / 60, "Dt")
	if dt <= 0 then
		error("SignetTest: MockNet.New: Dt must be > 0", 2)
	end
	local net: any = {
		Dt = dt,
		C2SRate = nonNegative(c.C2SRate, 500, "C2SRate"),
		C2SBurst = nonNegative(c.C2SBurst, 20, "C2SBurst"),
		QueueCap = nonNegative(c.QueueCap, 256, "QueueCap"),
		UreCap = nonNegative(c.UreCap, 1000, "UreCap"),
		Seed = math.floor(seed) % 4294967296,
		FakePlayers = c.FakePlayers,
		Blake3 = c.Blake3,
		ServerKey = nil :: buffer?, -- visible to clients from ServerKeyAt
		ServerKeyAt = 0,
		ServerMode = nil :: string?, -- visible to clients from ServerModeAt
		ServerModeAt = 0,
		Now = 0,
		CpuReads = 0,
		ServerClock = nil :: any, -- clock used by MeasureCpu
		Frame = 0,
		SubFrame = c.SubFrame == true,
		Seq = 0,
		NextId = 0,
		Stalled = 0,
		StalledNow = false,
		Destroyed = false,
		Players = {} :: { any },
		StepDepth = 0,
		DeliverScratch = {} :: { any },
		BeatScratch = {} :: { any },
		LaterScratch = {} :: { Timer },
		Conns = {} :: { [any]: Conn },
		Made = {} :: { any }, -- players to unregister on Destroy
		ServerHandlers = {} :: { [string]: { Slot } },
		ServerQueues = {} :: { [string]: { { Player: any, Msg: Msg } } },
		Added = {} :: { Watcher },
		Removing = {} :: { Watcher },
		Timers = {} :: { Timer },
		Deferred = deferQueue(),
		Errors = {} :: { string },
		-- A test runner must never get stuck in Wait. Only threads the mock starts or
		-- resumes may wait.
		Threads = setmetatable({}, { __mode = "k" }) :: any,
		Stats = {
			QueueExhausted = 0,
			UreOversize = 0,
			UreLost = 0,
			UreDup = 0,
			UreNoListener = 0,
			RateDelayed = 0,
			RateDropped = 0,
			InjectedDrops = 0,
			InjectedCorrupts = 0,
			LostOnLeave = 0,
			DeliveredS2C = 0,
			DeliveredC2S = 0,
			BytesS2C = 0,
			BytesC2S = 0,
			FiresS2C = 0,
			FiresC2S = 0,
		},
	}
	applyConditions(net, {
		Latency = c.Latency,
		Jitter = c.Jitter,
		Loss = c.Loss,
		Duplicate = c.Duplicate,
		Reorder = c.Reorder,
		ReorderDelay = c.ReorderDelay,
		Resend = c.Resend,
	})
	net.Server = newEndpoint(net, "Server", 0, c.ServerBlake3)
	return net
end

local function live(net: any, verb: string)
	if net.Destroyed then
		error(`SignetTest: MockNet.{verb}: this MockNet was destroyed`, 3)
	end
end

local function conditionDelay(net: any, conn: Conn): number
	return net.Latency + Rng.Float(conn.Rng) * net.Jitter
end

local function reliableAt(net: any, conn: Conn, last: number): number
	local at = net.Now + conditionDelay(net, conn)
	if net.Resend > 0 and Rng.Float(conn.Rng) < net.Loss then
		at += net.Resend
	end
	return math.max(at, last)
end

-- Counts the game's handler time on the server's processor clock. Joins still take the
-- same number of frames.
function MockNet.MeasureCpu(net: any): ()
	local clock = net.ServerClock
	if clock ~= nil and clock.Steps == nil then
		local steps, since = clock.Cpu, os.clock()
		clock.Steps = steps
		clock.Cpu = function(): number
			return steps() + os.clock() - since
		end
	end
end

-- Changes conditions for future sends while preserving scheduled delivery times.
function MockNet.SetConditions(net: any, conditions: Conditions): ()
	live(net, "SetConditions")
	applyConditions(net, conditions)
end

-- Sending messages ------------------------------------------------------------

-- Oversize or lost unreliable messages need no delivery. Schedule one copy otherwise,
-- or two on duplication. Scheduling handles reordering separately.
local function unreliableCopies(net: any, conn: Conn, size: number): number
	if size > net.UreCap then
		net.Stats.UreOversize += 1
		return 0
	end
	if Rng.Float(conn.Rng) < net.Loss then
		net.Stats.UreLost += 1
		return 0
	end
	if Rng.Float(conn.Rng) < net.Duplicate then
		net.Stats.UreDup += 1
		return 2
	end
	return 1
end

local function scheduleUnreliable(
	net: any,
	conn: Conn,
	list: { Msg },
	lane: string,
	args: { any },
	n: number,
	copies: number
)
	for _ = 1, copies do
		local at = net.Now + conditionDelay(net, conn)
		if Rng.Float(conn.Rng) < net.Reorder then
			at += Rng.Float(conn.Rng) * net.ReorderDelay
		end
		net.Seq += 1
		table.insert(list, { At = at, Lane = lane, Args = args, N = n, Seq = net.Seq })
	end
end

local function sendS2C(net: any, conn: Conn, lane: string, args: { any }, n: number, size: number)
	if LANES[lane] then
		local copies = unreliableCopies(net, conn, size)
		if copies > 0 then
			scheduleUnreliable(net, conn, conn.S2CU, lane, args, n, copies)
		end
	else
		local q = conn.S2CRel
		local at = reliableAt(net, conn, q.Last)
		q.Last = at
		net.Seq += 1
		push(q, { At = at, Lane = lane, Args = args, N = n, Seq = net.Seq })
	end
end

local function fireClient(net: any, lane: string, player: any, ...: any)
	checkLane(lane, "FireClient")
	if net.Destroyed then
		return
	end
	local conn = net.Conns[player]
	if conn == nil or not conn.Alive then
		-- Roblox refuses sends to departed players. Raise here if the server still
		-- tries to reach one.
		error(`SignetTest: FireClient: {tostring(player)} is not in the game`, 2)
	end
	local n = select("#", ...)
	local args = copyArgs({ ... }, n)
	net.Stats.FiresS2C += 1
	net.Stats.BytesS2C += bufferBytes(args, n)
	sendS2C(net, conn, lane, args, n, if LANES[lane] then argsSize(args, n) else 0)
end

local function fireAllClients(net: any, lane: string, ...: any)
	checkLane(lane, "FireAllClients")
	if net.Destroyed then
		return
	end
	local n = select("#", ...)
	local args = copyArgs({ ... }, n)
	local size = if LANES[lane] then argsSize(args, n) else 0
	local bytes = bufferBytes(args, n)
	net.Stats.FiresS2C += 1
	for _, player in net.Players do
		local conn = net.Conns[player]
		if conn.Alive then
			net.Stats.BytesS2C += bytes
			sendS2C(net, conn, lane, args, n, size)
		end
	end
end

local function fireServer(net: any, conn: Conn, lane: string, ...: any)
	checkLane(lane, "FireServer")
	if net.Destroyed or not conn.Alive then
		return
	end
	local n = select("#", ...)
	local args = copyArgs({ ... }, n)
	net.Stats.FiresC2S += 1
	net.Stats.BytesC2S += bufferBytes(args, n)
	if LANES[lane] then
		if conn.TokU < 1 then
			net.Stats.RateDropped += 1
			return
		end
		conn.TokU -= 1
		local copies = unreliableCopies(net, conn, argsSize(args, n))
		if copies > 0 then
			scheduleUnreliable(net, conn, conn.C2SU, lane, args, n, copies)
		end
		return
	end
	net.Seq += 1
	local m: Msg = { At = 0, Lane = lane, Args = args, N = n, Seq = net.Seq }
	if conn.TokR >= 1 and conn.Throttle.Head > conn.Throttle.Tail then
		conn.TokR -= 1
		local q = conn.C2SRel
		m.At = reliableAt(net, conn, q.Last)
		q.Last = m.At
		push(q, m)
	else
		net.Stats.RateDelayed += 1
		push(conn.Throttle, m) -- excess waits in send order
	end
end

-- Listener threads and delivery -----------------------------------------------

-- A delivery clears Runner before resuming the parked thread. A caller can also pass a
-- captured thread to Spawn, which must not count as a delivery.
local function resumeParked(slot: Slot, co: thread, ...: any)
	if slot.Runner ~= co then
		slot.Fn(...)
	end
end

-- A yielded handler keeps its thread. Later deliveries need another runner until the
-- first returns.
local function runSlot(slot: Slot, ...: any)
	local co = coroutine.running()
	slot.Fn(...)
	while slot.Connected do
		if slot.Runner == nil then
			slot.Runner = co
		elseif slot.Runner ~= co then
			return
		end
		resumeParked(slot, co, coroutine.yield())
	end
end

local function runHandler(net: any, owner: any, kind: string, slot: Slot, ...: any)
	local co = slot.Runner
	slot.Runner = nil
	-- A cancelled runner is closed and needs replacing.
	if co == nil or coroutine.status(co) ~= "suspended" then
		if net.Probe == nil then
			spawn(net, runSlot, slot, ...)
		else
			spawnAs(net, owner, kind, runSlot, slot, ...)
		end
		return
	end
	local probe = net.Probe
	local token = if probe ~= nil then probe.Enter(owner, kind) else nil
	local ok, err = coroutine.resume(co, ...)
	if probe ~= nil then
		probe.Leave(token)
	end
	if not ok then
		recordError(net, co, err)
	end
end

local function callHandlers(net: any, owner: any, list: { Slot }, player: any, args: { any }, n: number)
	-- A handler can disconnect another during delivery. Take a snapshot when there are
	-- several.
	local slots = if #list == 1 then list else table.clone(list)
	for _, slot in slots do
		if player ~= nil then
			runHandler(net, owner, "recv", slot, player, table.unpack(args, 1, n))
		else
			runHandler(net, owner, "recv", slot, table.unpack(args, 1, n))
		end
	end
end

-- Reliable messages wait for the first listener up to QueueCap. Unreliable messages
-- drop immediately.
local function queueIfUnheard(
	net: any,
	queues: { [string]: { any } },
	list: { Slot }?,
	entry: any,
	lane: string
): boolean
	local q = queues[lane]
	if list ~= nil and list[1] ~= nil then
		if q ~= nil and q[1] ~= nil then
			-- A newly connected listener receives its backlog first so messages stay in
			-- order.
			table.insert(q, entry)
			return true
		end
		return false
	end
	if LANES[lane] then
		net.Stats.UreNoListener += 1
		return true
	end
	if q == nil then
		q = {}
		queues[lane] = q
	end
	if #q < net.QueueCap then
		table.insert(q, entry)
	else
		net.Stats.QueueExhausted += 1 -- engine invocation queue exhausted
	end
	return true
end

local function deliverToServer(net: any, player: any, m: Msg)
	local list = net.ServerHandlers[m.Lane]
	if queueIfUnheard(net, net.ServerQueues, list, { Player = player, Msg = m }, m.Lane) then
		return
	end
	net.Stats.DeliveredC2S += 1
	callHandlers(net, net.Server, list :: { Slot }, player, copyArgs(m.Args, m.N), m.N)
end

local function deliverToClient(net: any, conn: Conn, m: Msg)
	local lane = m.Lane
	local drops = conn.Drops[lane]
	if drops ~= nil and drops > 0 then
		conn.Drops[lane] = drops - 1
		net.Stats.InjectedDrops += 1
		return
	end
	local list = conn.Listeners[lane]
	if queueIfUnheard(net, conn.Queues, list, m, lane) then
		return
	end
	net.Stats.DeliveredS2C += 1
	local args = copyArgs(m.Args, m.N)
	local corrupt = conn.Corrupt[lane]
	if corrupt ~= nil and corrupt[1] ~= nil then
		local mutate = table.remove(corrupt, 1) :: (buffer) -> ()
		net.Stats.InjectedCorrupts += 1
		if typeof(args[1]) == "buffer" then
			local ok, err = pcall(mutate, args[1])
			if not ok then
				table.insert(net.Errors, `SignetTest: MockNet.InjectCorrupt: mutate failed: {tostring(err)}`)
			end
		end
	end
	callHandlers(net, conn.Endpoint, list :: { Slot }, nil, args, m.N)
end

local function dueSorted(list: { Msg }, now: number): { Msg }?
	local due: { Msg }? = nil
	local keep = 0
	for _, m in list do
		if m.At <= now then
			if due == nil then
				due = {}
			end
			table.insert(due :: { Msg }, m)
		else
			keep += 1
			list[keep] = m
		end
	end
	if due == nil then
		return nil
	end
	for i = #list, keep + 1, -1 do
		list[i] = nil
	end
	table.sort(due, function(a: Msg, b: Msg): boolean
		if a.At == b.At then
			return a.Seq < b.Seq
		end
		return a.At < b.At
	end)
	return due
end

local function connectList(list: { Handler }, handler: Handler): () -> ()
	table.insert(list, handler)
	return function()
		local i = table.find(list, handler)
		if i then
			table.remove(list, i)
		end
	end
end

-- The connection owns a slot. Its handler thread starts on the first delivery.
local function connectSlot(list: { Slot }, handler: Handler): () -> ()
	local slot: Slot = { Fn = handler, Runner = nil, Connected = true }
	table.insert(list, slot)
	return function()
		slot.Connected = false
		local i = table.find(list, slot)
		if i then
			table.remove(list, i)
		end
	end
end

local function watch(watchers: { Watcher }, endpoint: Endpoint, callback: (player: any) -> ()): () -> ()
	local w: Watcher = { Endpoint = endpoint, Callback = callback }
	table.insert(watchers, w)
	return function()
		local i = table.find(watchers, w)
		if i then
			table.remove(watchers, i)
		end
	end
end

-- Roblox calls the newest listener first, so a game's listener runs before Signet's.
local function notify(net: any, watchers: { Watcher }, player: any)
	local kind = if watchers == net.Added then "added" else "removing"
	local order = table.clone(watchers)
	for i = #order, 1, -1 do
		local w = order[i]
		if w.Endpoint.Alive then
			spawnAs(net, w.Endpoint, kind, w.Callback, player)
		end
	end
end

-- Runtime services ------------------------------------------------------------

local function buildSeams(net: any, endpoint: Endpoint, conn: Conn?): any
	local isServer = endpoint.Realm == "Server"

	local transport = {
		Realm = endpoint.Realm,
		Spares = {},
		FireClient = function(lane: string, player: any, frame: buffer, ...: any)
			if not isServer then
				error("SignetTest: FireClient can only be called from the server", 2)
			end
			fireClient(net, lane, player, frame, ...)
		end,
		FireAllClients = function(lane: string, frame: buffer, ...: any)
			if not isServer then
				error("SignetTest: FireAllClients can only be called from the server", 2)
			end
			fireAllClients(net, lane, frame, ...)
		end,
		FireServer = function(lane: string, frame: buffer, ...: any)
			if conn == nil then
				error("SignetTest: FireServer can only be called from a client", 2)
			end
			fireServer(net, conn, lane, frame, ...)
		end,
		Connect = function(lane: string, handler: Handler): () -> ()
			checkLane(lane, "Connect")
			if type(handler) ~= "function" then
				error("SignetTest: Transport.Connect: handler must be a function", 2)
			end
			local disconnect
			if isServer then
				local list = net.ServerHandlers[lane]
				if list == nil then
					list = {}
					net.ServerHandlers[lane] = list
				end
				disconnect = connectSlot(list, handler)
				local queued = net.ServerQueues[lane]
				if queued ~= nil and queued[1] ~= nil then
					-- The engine delivers queued invocations at the next resumption
					-- point.
					defer(net, endpoint, function()
						local items = net.ServerQueues[lane]
						net.ServerQueues[lane] = nil
						for _, item in items or {} do
							local c = net.Conns[item.Player]
							if c ~= nil and c.Alive then
								deliverToServer(net, item.Player, item.Msg)
							end
						end
					end)
				end
			else
				local c = conn :: Conn
				local list = c.Listeners[lane]
				if list == nil then
					list = {}
					c.Listeners[lane] = list
				end
				disconnect = connectSlot(list, handler)
				local queued = c.Queues[lane]
				if queued ~= nil and queued[1] ~= nil then
					defer(net, endpoint, function()
						local items = c.Queues[lane]
						c.Queues[lane] = nil
						for _, m in items or {} do
							deliverToClient(net, c, m)
						end
					end)
				end
			end
			return disconnect
		end,
		SelfCheck = function(): string?
			return nil
		end,
		Release = function()
			if isServer then
				table.clear(net.ServerHandlers)
			elseif conn ~= nil then
				table.clear(conn.Listeners)
			end
		end,
	}

	-- Key arithmetic is spread over frames. Count steps so a busy machine cannot change
	-- the run for a given seed.
	local function steps(): number
		net.CpuReads += 1
		return net.Now + net.CpuReads * CPU_STEP
	end
	local clock: any = {
		Now = function(): number
			return net.Now
		end,
		ServerTime = function(): number
			return net.Now
		end,
		Cpu = steps,
	}
	if isServer then
		net.ServerClock = clock
	end

	local scheduler = {
		OnHeartbeat = function(callback: (dt: number) -> ()): () -> ()
			if type(callback) ~= "function" then
				error("SignetTest: Scheduler.OnHeartbeat: callback must be a function", 2)
			end
			return connectList(endpoint.Heartbeats :: any, callback :: any)
		end,
		Spawn = function(fnOrThread: any, ...: any): thread
			return spawn(net, fnOrThread, ...)
		end,
		Defer = function(fnOrThread: any, ...: any): thread
			local co = if type(fnOrThread) == "thread" then fnOrThread else coroutine.create(fnOrThread)
			defer(net, endpoint, co, ...)
			return co
		end,
		Delay = function(seconds: number, fn: (...any) -> (), ...: any): any
			return delay(net, endpoint, seconds, fn, ...)
		end,
		Cancel = function(handle: any)
			cancel(handle)
		end,
		Wait = function(seconds: number?): number
			if not net.Threads[coroutine.running()] or not coroutine.isyieldable() then
				error("SignetTest: Scheduler.Wait needs a sim thread (use sim.Spawn or sim.Await)", 2)
			end
			local start = net.Now
			delay(net, endpoint, seconds, coroutine.running())
			coroutine.yield()
			return net.Now - start
		end,
	}

	local entropy = {
		Seed = function(): buffer
			return Rng.Bytes(endpoint.Rng, 64)
		end,
		Jitter = function(): buffer
			return Rng.Bytes(endpoint.Rng, 16)
		end,
	}

	local host = {
		IsStudio = true,
		IsRunning = true,
		IsLive = false,
		GetPlayers = function(): { any }
			return table.clone(net.Players)
		end,
		OnPlayerAdded = function(callback: (player: any) -> ()): () -> ()
			return watch(net.Added, endpoint, callback)
		end,
		OnPlayerRemoving = function(callback: (player: any) -> ()): () -> ()
			return watch(net.Removing, endpoint, callback)
		end,
		IsPlayer = function(value: any): boolean
			return net.Conns[value] ~= nil
		end,
		InPlayers = function(player: any): boolean
			local c = net.Conns[player]
			return c ~= nil and c.Alive
		end,
		UserId = function(player: any): number
			return player.UserId
		end,
		Name = function(player: any): string
			return player.Name
		end,
		Ping = function(_player: any?): number
			return MockNet.Ping(net)
		end,
		RootPosition = function(player: any): Vector3?
			if not FakePlayer.IsFake(player) then
				return nil
			end
			return FakePlayer.Position(player)
		end,
		OwnsInstance = function(player: any, instance: Instance): boolean
			return FakePlayer.Owns(player, instance)
		end,
		Kick = function(player: any, message: string)
			if not isServer then
				error("SignetTest: Kick can only be called from the server", 2)
			end
			if FakePlayer.IsFake(player) then
				FakePlayer.Kicked(player, message)
			end
			-- Roblox removes a kicked player shortly after the call returns.
			defer(net, nil, function()
				MockNet.RemovePlayer(net, player)
			end)
		end,
		LocalPlayer = if conn ~= nil then conn.Player else nil,
		IsResimulating = function(): boolean
			return false
		end,
		NeverResimulates = if isServer then nil else true, -- no server authority
		BindToClose = function(callback: () -> ())
			table.insert(endpoint.Closing, callback)
		end,
		OwnerStamp = function(realm: string, value: string?): string?
			-- Each simulated runtime has its own copy of the package.
			if value ~= nil then
				endpoint.Stamps[realm] = value
			end
			return endpoint.Stamps[realm]
		end,
		ServerKey = function(value: buffer?): buffer?
			-- Server writes reach clients after one-way latency. Client writes stay
			-- local.
			if value ~= nil then
				local copy = buffer.create(buffer.len(value))
				buffer.copy(copy, 0, value)
				if isServer then
					net.ServerKey, net.ServerKeyAt = copy, net.Now + net.Latency
				else
					endpoint.ServerKey = copy
				end
				return value
			end
			local key = endpoint.ServerKey
			if key == nil and (isServer or net.Now >= net.ServerKeyAt) then
				key = net.ServerKey
			end
			if key == nil then
				return nil
			end
			local copy = buffer.create(buffer.len(key))
			buffer.copy(copy, 0, key)
			return copy
		end,
		ServerMode = function(value: string?): string?
			if value ~= nil then
				if isServer then
					net.ServerMode, net.ServerModeAt = value, net.Now + net.Latency
				else
					endpoint.ServerMode = value
				end
				return value
			end
			local mode = endpoint.ServerMode
			if mode == nil and (isServer or net.Now >= net.ServerModeAt) then
				mode = net.ServerMode
			end
			return mode
		end,
		Blake3 = endpoint.Blake3,
	}

	return { Transport = transport, Clock = clock, Scheduler = scheduler, Entropy = entropy, Host = host }
end

-- Returns the mock services bound to the server runtime.
function MockNet.ServerSeams(net: any): any
	live(net, "ServerSeams")
	local endpoint: Endpoint = net.Server
	if endpoint.Seams == nil then
		endpoint.Seams = buildSeams(net, endpoint, nil)
	end
	return endpoint.Seams
end

-- Returns the mock services bound to the player's client runtime.
function MockNet.ClientSeams(net: any, player: any): any
	live(net, "ClientSeams")
	local conn: Conn? = net.Conns[player]
	if conn == nil then
		error(`SignetTest: MockNet.ClientSeams: {tostring(player)} was not added to this MockNet`, 2)
	end
	local endpoint = conn.Endpoint
	if endpoint.Seams == nil then
		endpoint.Seams = buildSeams(net, endpoint, conn)
	end
	return endpoint.Seams
end

-- Returns mean round-trip latency in seconds, including jitter.
function MockNet.Ping(net: any): number
	return 2 * (net.Latency + net.Jitter / 2)
end

local WEAK_VALUES = { __mode = "v" }

-- Player connections ----------------------------------------------------------

-- Includes the rounding allowance for a SubFrame deadline at time t.
local function dueBy(t: number): number
	return t + ROUND * (1 + t)
end

-- Heartbeat f falls at f / fps. Find the last one due by time t.
local function lastDue(t: number, fps: number): number
	local f = math.floor(t * fps)
	if (f + 1) / fps <= dueBy(t) then
		return f + 1
	elseif f > 0 and f / fps > dueBy(t) then
		return f - 1
	end
	return f
end

-- Adds a player immediately and schedules the server's join notification.
function MockNet.AddPlayer(net: any, options: PlayerOptions?): any
	live(net, "AddPlayer")
	local o: PlayerOptions = options or {}
	if type(o) ~= "table" then
		error(`SignetTest: MockNet.AddPlayer: options must be a table, got {typeof(options)}`, 2)
	end
	local fps = o.Fps or (1 / net.Dt)
	if type(fps) ~= "number" or fps ~= fps or fps <= 0 or fps == math.huge then
		error(`SignetTest: MockNet.AddPlayer: Fps must be a finite number > 0, got {tostring(o.Fps)}`, 2)
	end
	local loadDelay = nonNegative(o.LoadDelay, 0, "LoadDelay")
	local announce = nonNegative(o.AnnounceDelay, 0, "AnnounceDelay")
	net.NextId += 1
	local id = net.NextId
	local player = FakePlayer.New(id, o.UserId, net.FakePlayers)
	-- Capture the network weakly because its player registry points back to the fake.
	local held = setmetatable({ Net = net }, WEAK_VALUES)
	FakePlayer.SetPing(player, function(): number
		local current = held.Net
		return if current ~= nil then MockNet.Ping(current) else 0
	end)
	local conn: Conn = {
		Player = player,
		Alive = true,
		Endpoint = newEndpoint(net, "Client", id, o.Blake3),
		Rng = Rng.New(net.Seed + (id - 1) * 15485863),
		Listeners = {},
		Queues = {},
		S2CRel = fifo(),
		S2CU = {},
		C2SRel = fifo(),
		C2SU = {},
		Throttle = fifo(),
		TokR = net.C2SBurst,
		TokU = net.C2SBurst,
		Fps = fps,
		Frames = if net.SubFrame then lastDue(net.Now, fps) else math.floor(net.Now * fps + 1e-6),
		Rate = fps,
		LoadDelay = loadDelay,
		Drops = {},
		Corrupt = {},
	}
	net.Conns[player] = conn
	table.insert(net.Players, player)
	table.insert(net.Made, player)
	local beforeAdded: ((any) -> ())? = net.BeforeAdded
	if beforeAdded then
		beforeAdded(player)
	end
	if announce > 0 then
		delay(net, nil, announce, function()
			if conn.Alive then
				notify(net, net.Added, player)
			end
		end)
	else
		notify(net, net.Added, player)
	end
	return player
end

-- Fires the removal notification before stopping the player's traffic and scheduled
-- work.
function MockNet.RemovePlayer(net: any, player: any): ()
	if net.Destroyed then
		return
	end
	local conn: Conn? = net.Conns[player]
	if conn == nil or not conn.Alive or conn.Removing then
		return
	end
	conn.Removing = true
	notify(net, net.Removing, player)
	conn.Alive = false
	conn.Endpoint.Alive = false
	local lost = fifoCount(conn.S2CRel) + fifoCount(conn.C2SRel) + fifoCount(conn.Throttle) + #conn.S2CU + #conn.C2SU
	net.Stats.LostOnLeave += lost
	conn.S2CRel, conn.C2SRel, conn.Throttle = fifo(), fifo(), fifo()
	table.clear(conn.S2CU)
	table.clear(conn.C2SU)
	table.clear(conn.Queues)
	local i = table.find(net.Players, player)
	if i then
		table.remove(net.Players, i)
	end
	-- Keep the fake registered until teardown so in-flight references decode as
	-- departed players.
	FakePlayer.Detach(player)
	local afterRemoving: ((any) -> ())? = net.AfterRemoving
	if afterRemoving then
		afterRemoving(player)
	end
end

-- Returns present players in join order.
function MockNet.Players(net: any): { any }
	return table.clone(net.Players)
end

-- Returns the configured delay in seconds before the player's client starts.
function MockNet.LoadDelay(net: any, player: any): number
	local conn: Conn? = net.Conns[player]
	return if conn ~= nil then conn.LoadDelay else 0
end

local function connOf(net: any, player: any, verb: string): Conn
	local conn: Conn? = net.Conns[player]
	if conn == nil or not conn.Alive then
		error(`SignetTest: MockNet.{verb}: {tostring(player)} is not in this sim`, 3)
	end
	return conn
end

-- Drops the next matching server messages at delivery time.
function MockNet.InjectDrop(net: any, player: any, lane: string, count: number): ()
	live(net, "InjectDrop")
	checkLane(lane, "InjectDrop")
	local conn = connOf(net, player, "InjectDrop")
	if type(count) ~= "number" or count < 1 or count ~= count // 1 then
		error(`SignetTest: MockNet.InjectDrop: count must be a positive integer, got {tostring(count)}`, 2)
	end
	conn.Drops[lane] = (conn.Drops[lane] or 0) + count
end

-- Applies the mutation to the next matching frame after the delivery copy.
function MockNet.InjectCorrupt(net: any, player: any, lane: string, mutate: (frame: buffer) -> ()): ()
	live(net, "InjectCorrupt")
	checkLane(lane, "InjectCorrupt")
	local conn = connOf(net, player, "InjectCorrupt")
	if type(mutate) ~= "function" then
		error("SignetTest: MockNet.InjectCorrupt: mutate must be a function", 2)
	end
	local list = conn.Corrupt[lane]
	if list == nil then
		list = {}
		conn.Corrupt[lane] = list
	end
	table.insert(list, mutate)
end

-- Pauses server deliveries, timers and Heartbeat for the given number of frames.
function MockNet.Stall(net: any, frames: number): ()
	live(net, "Stall")
	if type(frames) ~= "number" or frames < 0 or frames ~= frames // 1 then
		error(`SignetTest: MockNet.Stall: frames must be an integer >= 0, got {tostring(frames)}`, 2)
	end
	net.Stalled = frames
end

-- Injects raw remote arguments from a player into the server lane.
function MockNet.Deliver(net: any, player: any, lane: string, ...: any): ()
	live(net, "Deliver")
	checkLane(lane, "Deliver")
	connOf(net, player, "Deliver")
	net.Seq += 1
	deliverToServer(net, player, { At = net.Now, Lane = lane, Args = { ... }, N = select("#", ...), Seq = net.Seq })
	drainDeferred(net)
end

-- Frame delivery and Heartbeats -----------------------------------------------

local function releaseThrottled(net: any, conn: Conn)
	conn.TokR = math.min(net.C2SBurst, conn.TokR + net.C2SRate * net.Dt)
	conn.TokU = math.min(net.C2SBurst, conn.TokU + net.C2SRate * net.Dt)
	local t = conn.Throttle
	while t.Head <= t.Tail and conn.TokR >= 1 do
		local m = t.Items[t.Head]
		t.Items[t.Head] = nil :: any
		t.Head += 1
		conn.TokR -= 1
		local q = conn.C2SRel
		m.At = reliableAt(net, conn, q.Last)
		q.Last = m.At
		push(q, m)
	end
end

-- A callback can remove a player mid-phase. Each step needs its own snapshot, even when
-- called from another step.
local function playersSnapshot(net: any, slot: string): { any }
	if net.StepDepth > 1 then
		return table.clone(net.Players)
	end
	local list = net[slot]
	local players = net.Players
	local n = #players
	table.move(players, 1, n, 1, list)
	for i = #list, n + 1, -1 do
		list[i] = nil
	end
	return list
end

local function deliverToServerDue(net: any, player: any, conn: Conn, now: number)
	local q = conn.C2SRel
	while q.Head <= q.Tail and q.Items[q.Head].At <= now and conn.Alive do
		local m = q.Items[q.Head]
		q.Items[q.Head] = nil :: any
		q.Head += 1
		deliverToServer(net, player, m)
	end
	local due = dueSorted(conn.C2SU, now)
	if due ~= nil then
		for _, m in due do
			if conn.Alive then
				deliverToServer(net, player, m)
			end
		end
	end
end

local function deliverToClientDue(net: any, conn: Conn, now: number)
	local q = conn.S2CRel
	while q.Head <= q.Tail and q.Items[q.Head].At <= now and conn.Alive do
		local m = q.Items[q.Head]
		q.Items[q.Head] = nil :: any
		q.Head += 1
		deliverToClient(net, conn, m)
	end
	local due = dueSorted(conn.S2CU, now)
	if due ~= nil then
		for _, m in due do
			if conn.Alive then
				deliverToClient(net, conn, m)
			end
		end
	end
end

local function deliverDue(net: any, serverUp: boolean)
	local now = net.Now
	for _, player in playersSnapshot(net, "DeliverScratch") do
		local conn: Conn = net.Conns[player]
		if not conn.Alive then
			continue
		end
		if serverUp then
			deliverToServerDue(net, player, conn, now)
		end
		deliverToClientDue(net, conn, now)
	end
end

local function runHeartbeats(net: any, endpoint: Endpoint, dt: number)
	local list = endpoint.Heartbeats
	if list[1] == nil then
		return
	end
	for _, fn in if #list == 1 then list else table.clone(list) do
		if endpoint.Alive then
			if net.Probe == nil then
				spawn(net, fn, dt)
			else
				spawnAs(net, endpoint, "beat", fn, dt)
			end
		end
	end
end

-- SubFrame runs client Heartbeats after the previous step through the end of this one.
-- Deliver each client's due sends first and break ties in join order. Deadlines just
-- beyond the step within ROUND count at the step's time. The clock never runs
-- backwards.
local function stepInTime(net: any, serverUp: boolean)
	local now = net.Frame * net.Dt
	local last = dueBy(now)
	local beats, done = 0, false
	for _ = 0, 2 * MAX_BEATS_PER_STEP do
		local next: Conn? = nil
		local at = now
		-- A new rate applies from the time of the change, including changes during
		-- delivery or a Heartbeat.
		for _, player in net.Players do
			local conn: Conn = net.Conns[player]
			if conn.Alive then
				if conn.Fps ~= conn.Rate then
					conn.Rate = conn.Fps
					conn.Frames = lastDue(net.Now, conn.Fps)
				end
				local when = (conn.Frames + 1) / conn.Fps
				if when <= last then
					when = math.min(when, now)
					if next == nil or when < at then
						next, at = conn, when
					end
				end
			end
		end
		if next == nil then
			done = true
			break
		end
		if beats == MAX_BEATS_PER_STEP then
			break
		end
		local conn = next :: Conn
		net.Now = at
		deliverToClientDue(net, conn, at + SLACK)
		drainDeferred(net)
		-- A delivery can remove this player or change the rate. Choose again in either
		-- case.
		if conn.Alive and conn.Fps == conn.Rate then
			conn.Frames += 1
			beats += 1
			runHeartbeats(net, conn.Endpoint, 1 / conn.Fps)
			drainDeferred(net)
		end
	end
	-- More than MAX_BEATS_PER_STEP client Heartbeats in one step stop the network.
	if not done then
		net.Halted =
			`SignetTest: MockNet: more than {MAX_BEATS_PER_STEP} client Heartbeats due in one SubFrame step (an Fps too high); the net is stopped`
		error(net.Halted, 0)
	end
	-- Once the clients finish, deliver to the server, run timers and end the step with
	-- the server Heartbeat.
	net.Now = now
	for _, player in net.Players do
		releaseThrottled(net, net.Conns[player])
	end
	if serverUp then
		for _, player in playersSnapshot(net, "DeliverScratch") do
			local conn: Conn = net.Conns[player]
			if conn.Alive then
				deliverToServerDue(net, player, conn, now + SLACK)
			end
		end
	end
	drainDeferred(net)
	runTimers(net)
	drainDeferred(net)
	if serverUp then
		runHeartbeats(net, net.Server, net.Dt)
		drainDeferred(net)
	end
end

-- Advances one frame. Deliveries precede timers and client Heartbeats precede the
-- server Heartbeat.
function MockNet.Step(net: any): ()
	live(net, "Step")
	if net.Halted ~= nil then
		error(net.Halted, 2)
	end
	if net.SubFrame and net.StepDepth > 0 then
		error("SignetTest: MockNet.Step: a SubFrame step cannot run inside another step", 2)
	end
	net.StepDepth += 1
	drainDeferred(net) -- work deferred by test code between steps
	net.Frame += 1
	local serverUp = net.Stalled <= 0
	if not serverUp then
		net.Stalled -= 1
	end
	net.StalledNow = not serverUp
	if net.SubFrame then
		stepInTime(net, serverUp)
		net.StalledNow = false
		net.StepDepth -= 1
		return
	end
	-- Multiplication avoids the drift of adding Dt over a long run.
	net.Now = net.Frame * net.Dt
	for _, player in net.Players do
		releaseThrottled(net, net.Conns[player])
	end
	deliverDue(net, serverUp)
	drainDeferred(net)
	runTimers(net)
	drainDeferred(net)
	for _, player in playersSnapshot(net, "BeatScratch") do
		local conn: Conn = net.Conns[player]
		if conn.Alive then
			local target = math.floor(net.Now * conn.Fps + 1e-6)
			local dt = 1 / conn.Fps
			local ran = false
			while conn.Frames < target and conn.Alive do
				if ran then
					-- Deferred work such as a Signet flush finishes the previous frame.
					drainDeferred(net)
				end
				ran = true
				conn.Frames += 1
				runHeartbeats(net, conn.Endpoint, dt)
			end
		end
	end
	drainDeferred(net)
	if serverUp then
		runHeartbeats(net, net.Server, net.Dt)
		drainDeferred(net)
	end
	net.StalledNow = false
	net.StepDepth -= 1
end

-- Advances simulated time to the nearest whole frame.
function MockNet.Run(net: any, seconds: number): ()
	live(net, "Run")
	if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 or seconds == math.huge then
		error(`SignetTest: MockNet.Run: seconds must be a finite number >= 0, got {tostring(seconds)}`, 2)
	end
	for _ = 1, math.floor(seconds / net.Dt + 0.5) do
		MockNet.Step(net)
	end
end

-- Runs a callback on a simulated thread and collects any error for later inspection.
function MockNet.Spawn(net: any, fn: any, ...: any): thread
	live(net, "Spawn")
	return spawn(net, fn, ...)
end

-- Counters and shutdown -------------------------------------------------------

-- Counts messages in transit. Messages waiting for a listener are already there.
function MockNet.InFlight(net: any): number
	local n = deferCount(net.Deferred)
	for _, player in net.Players do
		local conn: Conn = net.Conns[player]
		n += fifoCount(conn.S2CRel) + fifoCount(conn.C2SRel) + fifoCount(conn.Throttle) + #conn.S2CU + #conn.C2SU
	end
	return n
end

-- Counts server threads waiting on simulation timers, including handlers whose players
-- left.
function MockNet.Parked(net: any): number
	local count = 0
	local server = net.Server
	for _, timer: Timer in net.Timers do
		local fn = timer.Fn
		if
			timer.Owner == server
			and not timer.Cancelled
			and type(fn) == "thread"
			and coroutine.status(fn) == "suspended"
		then
			count += 1
		end
	end
	return count
end

local NO_ERRORS: { string } = table.freeze({} :: { string })

-- Drains simulated thread errors in the order they occurred.
function MockNet.TakeErrors(net: any): { string }
	local errors = net.Errors
	if errors[1] == nil then
		-- Sharing a read-only result saves a table per frame when nothing fails.
		return NO_ERRORS
	end
	net.Errors = {}
	return errors
end

-- Returns the simulated clock in seconds.
function MockNet.Now(net: any): number
	return net.Now
end

-- Returns the current simulation frame number.
function MockNet.Frame(net: any): number
	return net.Frame
end

-- Returns a copy of the network counters.
function MockNet.Stats(net: any): { [string]: number }
	return table.clone(net.Stats)
end

-- Runs each simulated server shutdown callback on its own thread.
function MockNet.Close(net: any): ()
	live(net, "Close")
	for _, callback in table.clone(net.Server.Closing) do
		spawn(net, callback)
	end
	drainDeferred(net)
end

-- Discards scheduled work, detaches fake players and disables future sends.
function MockNet.Destroy(net: any): ()
	if net.Destroyed then
		return
	end
	net.Destroyed = true
	net.Server.Alive = false
	for _, player in net.Made do
		local conn: Conn = net.Conns[player]
		conn.Alive = false
		conn.Endpoint.Alive = false
		FakePlayer.Detach(player, net.FakePlayers)
	end
	table.clear(net.Players)
	table.clear(net.Conns)
	table.clear(net.Made)
	table.clear(net.ServerHandlers)
	table.clear(net.ServerQueues)
	table.clear(net.Added)
	table.clear(net.Removing)
	table.clear(net.Timers)
	deferReset(net.Deferred)
end

return MockNet
