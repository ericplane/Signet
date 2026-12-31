--!strict
-- Matches send and arrival timestamps on the shared server clock to estimate one-way
-- event latency.

local Workspace = game:GetService("Workspace")

local Measure = require(script.Parent.Measure)

local Latency = {}

Latency.CHUNK = 2048 -- times per control message (8 KB of f32 offsets)
local MAX_TIMES = 2 ^ 22
Latency.METHOD = "one-way: workspace:GetServerTimeNow() at the send call and at the handler, paired by arrival "
	.. "order on reliable ordered channels (receivers with any loss are not paired); sends run before every library's "
	.. "own end-of-frame flush (TickOrder); client clocks carry the engine's clock-sync error, the same for every "
	.. "library in a run; S2C p50 = mean of the clients' medians, p95/p99 = worst client's; C2S pooled over senders; "
	.. "both-ways scenarios also per direction (LatS2C*, LatC2S*), combined p50 = mean of the two directions"
Latency.MAX_CLIENT_FPS = 240
local SERVER_HZ = 60

export type Log = { Buf: buffer, N: number }

-- Each receiver reports latency in milliseconds or the reason pairing failed.
export type Result = {
	N: number?,
	Mean: number?,
	Min: number?,
	P50: number?,
	P95: number?,
	P99: number?,
	Max: number?,
	Unpaired: boolean?,
	Reason: string?,
	Sent: number?,
	Arrived: number?,
}

-- Advance the cached server time with the local clock between resyncs to keep engine
-- calls out of the hot path.
local RESYNC = 0.05
local syncServer, syncClock = 0, -math.huge
function Latency.Now(): number
	local c = os.clock()
	if c - syncClock >= RESYNC then
		syncServer = Workspace:GetServerTimeNow()
		syncClock = c
		return syncServer
	end
	return syncServer + (c - syncClock)
end

--- Clear the log and reserve space for want times. Replace a missing or undersized log.
function Latency.Ready(log: Log?, want: number): Log
	local bytes = math.max(64, math.ceil(want)) * 8
	if log == nil then
		return { Buf = buffer.create(bytes), N = 0 }
	end
	if buffer.len(log.Buf) < bytes then
		log.Buf = buffer.create(bytes)
	end
	log.N = 0
	return log
end

function Latency.Add(log: Log, t: number)
	local n = log.N + 1
	local buf = log.Buf
	if n * 8 > buffer.len(buf) then
		local grown = buffer.create(buffer.len(buf) * 2)
		buffer.copy(grown, 0, buf, 0, buffer.len(buf))
		log.Buf = grown
		buf = grown
	end
	buffer.writef64(buf, (n - 1) * 8, t)
	log.N = n
end

local function get(log: Log, i: number): number
	return buffer.readf64(log.Buf, (i - 1) * 8)
end

local function perSecond(rate: number?, perFrame: number?, frameHz: number): number
	local r = rate or 0
	return (if r == math.huge then frameHz else r) * (perFrame or 1)
end

--- Reserve room for one sender's messages over the given seconds with some headroom.
function Latency.Expected(scen: any, side: string, seconds: number): number
	if scen == nil then
		return 0
	end
	local rate = 0
	if side == "Server" then
		if scen.ServerMessage then
			rate = perSecond(scen.ServerRate, scen.ServerPerFrame, SERVER_HZ)
		end
	elseif scen.ClientMessage then
		rate = if scen.BurstSize
			then scen.BurstSize / math.max(scen.BurstInterval or 1, 1e-3)
			else perSecond(scen.ClientRate, scen.ClientPerFrame, Latency.MAX_CLIENT_FPS)
	end
	if rate <= 0 then
		return 0
	end
	return math.ceil(rate * (seconds + 1) * 1.25) + 64
end

--- Size logs once before the run using the largest expected count over each scenario's
--- own window.
function Latency.Largest(scens: { any }, side: string, secondsOf: (scen: any) -> number): number
	local most = 0
	for _, scen in scens do
		most = math.max(most, Latency.Expected(scen, side, secondsOf(scen)))
	end
	return most
end

--- Pairing by position requires ordered delivery. Skip a stream whose adapter or
--- scenario cannot guarantee it.
function Latency.Unordered(adapter: any, scen: any, kind: string?): string?
	if type(scen) == "table" and type(scen.Unordered) == "string" then
		return scen.Unordered
	end
	local declared = if type(adapter) == "table" then adapter.Unordered else nil
	if type(declared) == "table" and kind and type(declared[kind]) == "string" then
		return declared[kind]
	end
	return nil
end

-- Send timestamps over the control remote only during Collect.

export type Chunk = { Seq: number, Total: number, Count: number, Base: number, Data: buffer }

--- Always send a chunk so the receiver knows even an empty log is complete.
function Latency.Pack(log: Log): { Chunk }
	local n = log.N
	local base = if n > 0 then get(log, 1) else 0
	local size = Latency.CHUNK
	local total = math.max(1, math.ceil(n / size))
	local out = table.create(total)
	for seq = 1, total do
		local first = (seq - 1) * size + 1
		local last = math.min(n, seq * size)
		local count = math.max(0, last - first + 1)
		local data = buffer.create(count * 4)
		for i = first, last do
			buffer.writef32(data, (i - first) * 4, (get(log, i) - base) * 1000)
		end
		out[seq] = { Seq = seq, Total = total, Count = n, Base = base, Data = data }
	end
	return out
end

export type Inbox = { Key: string?, Log: Log, Got: { [number]: boolean }, Chunks: number, Total: number? }

--- Prepare an inbox for this key with room for want timestamps.
function Latency.Open(box: Inbox?, key: string, want: number): Inbox
	if box == nil then
		return { Key = key, Log = Latency.Ready(nil, want), Got = {}, Chunks = 0, Total = nil }
	end
	box.Key = key
	box.Log = Latency.Ready(box.Log, want)
	box.Got = {}
	box.Chunks = 0
	box.Total = nil
	return box
end

--- Ignore malformed chunks and chunks for a different key.
function Latency.Put(box: Inbox?, msg: any)
	if box == nil or type(msg) ~= "table" or msg.Key ~= box.Key then
		return
	end
	local seq, total, count, base, data = msg.Seq, msg.Total, msg.Count, msg.Base, msg.Data
	if
		type(seq) ~= "number"
		or type(total) ~= "number"
		or type(count) ~= "number"
		or type(base) ~= "number"
		or typeof(data) ~= "buffer"
		or count < 0
		or count > MAX_TIMES
		or count % 1 ~= 0
		or total ~= math.max(1, math.ceil(count / Latency.CHUNK))
		or seq % 1 ~= 0
		or seq < 1
		or seq > total
		or box.Got[seq]
	then
		return
	end
	local log = box.Log
	local need = math.max(64, count) * 8
	if buffer.len(log.Buf) < need then
		local grown = buffer.create(need)
		buffer.copy(grown, 0, log.Buf, 0, buffer.len(log.Buf))
		log.Buf = grown
	end
	local first = (seq - 1) * Latency.CHUNK
	for j = 0, buffer.len(data) // 4 - 1 do
		local i = first + j
		if i >= count then
			break
		end
		buffer.writef64(log.Buf, i * 8, base + buffer.readf32(data, j * 4) / 1000)
	end
	box.Got[seq] = true
	box.Chunks += 1
	box.Total = total
	if box.Chunks >= total then
		log.N = count
	end
end

function Latency.Complete(box: Inbox?): boolean
	return box ~= nil and box.Total ~= nil and box.Chunks >= box.Total
end

function Latency.Unpaired(reason: string, sent: number?, arrived: number?): Result
	return { Unpaired = true, Reason = reason, Sent = sent, Arrived = arrived }
end

--- Pair by index only when both logs have the same count. With loss or duplicates, an
--- index can refer to the wrong send.
function Latency.Samples(sends: Log, arrivals: Log): ({ number }?, string?)
	local n = sends.N
	if n == 0 then
		return nil, "nothing was sent in the measured window"
	end
	if arrivals.N ~= n then
		return nil, `{arrivals.N} arrivals for {n} sends: pairing by arrival order needs every message`
	end
	local out = table.create(n)
	for i = 1, n do
		out[i] = (get(arrivals, i) - get(sends, i)) * 1000
	end
	return out, nil
end

function Latency.Summary(samples: { number }): Result
	local s = Measure.Summarize(samples, 3)
	return { N = s.N, Mean = s.Mean, Min = s.Min, P50 = s.P50, P95 = s.P95, P99 = s.P99, Max = s.Max }
end

--- Match one receiver's arrivals against the sender's log or report why pairing fails.
function Latency.Pair(sends: Log, arrivals: Log): (Result, { number }?)
	local samples, reason = Latency.Samples(sends, arrivals)
	if samples == nil then
		return Latency.Unpaired(reason or "not paired", sends.N, arrivals.N), nil
	end
	return Latency.Summary(samples), samples
end

--- As for RPC, average receiver medians for P50 and take the worst receiver for each of
--- P95 and P99.
function Latency.Combine(results: { Result? }): (number?, number?, number?, number, number)
	local p50, p95, p99 = {}, nil :: number?, nil :: number?
	local n, unpaired = 0, 0
	for _, r in results do
		if r == nil then
			continue
		end
		if r.Unpaired or r.P50 == nil then
			unpaired += 1
			continue
		end
		table.insert(p50, r.P50 :: number)
		p95 = math.max(p95 or -math.huge, r.P95 or -math.huge)
		p99 = math.max(p99 or -math.huge, r.P99 or -math.huge)
		n += r.N or 0
	end
	if #p50 == 0 then
		return nil, nil, nil, 0, unpaired
	end
	local sum = 0
	for _, v in p50 do
		sum += v
	end
	return Measure.Round(sum / #p50, 3), p95, p99, n, unpaired
end

return Latency
