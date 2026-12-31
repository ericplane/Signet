--!strict
-- Builds the crowd and keyed-record workloads and scores the state each client actually
-- holds.

local RunService = game:GetService("RunService")

local Latency = require(script.Parent.Latency)
local Payloads = require(script.Parent.Payloads)

local StateSync = {}

export type CrowdState = { id: number, seq: number, pos: Vector3, yaw: number }
export type Record = { id: number, count: number, level: number, equipped: boolean }

StateSync.FIELDS = { "count", "level", "equipped" }
StateSync.WHOLE = "*"
local SEQ_MAX = 65535
local SAMPLES_PER_SECOND = Latency.MAX_CLIENT_FPS
-- Group ages in millisecond bins up to 30 seconds and keep the exact maximum.
local AGE_BINS = 30000
local TWO32 = 4294967296
-- After rejoining, log time and hash for each delivery that leaves the keyed table
-- complete.
local LOG_MAX = 4096

-- The keyed hash ignores record order so one change can update it incrementally.

-- Split the 32-bit multiplication into 16-bit halves so each product stays exact in a
-- double before reduction modulo 2^32.
local function mul32(a: number, k: number): number
	return ((a % 65536) * k + ((a // 65536) * k % 65536) * 65536) % TWO32
end

local function mix(x: number): number
	-- Apply Murmur3's 32-bit finaliser.
	x = bit32.bxor(x, bit32.rshift(x, 16))
	x = mul32(x, 0x85EBCA6B)
	x = bit32.bxor(x, bit32.rshift(x, 13))
	x = mul32(x, 0xC2B2AE35)
	return bit32.bxor(x, bit32.rshift(x, 16))
end

function StateSync.RecordHash(rec: Record): number
	local a = bit32.bor(rec.id, bit32.lshift(rec.count, 16))
	local b = bit32.bor(rec.level, if rec.equipped then 256 else 0, bit32.lshift(rec.id, 9))
	return (mix(a) + mix(bit32.bxor(b, 0x9E3779B9)) * 3) % TWO32
end

-- Preflight uses three fixtures with sequences 251 to 253.

StateSync.FIXTURE_COUNT = 4 -- entities / records per preflight fixture (ids 1..4)

function StateSync.CrowdFixture(sequence: number): { CrowdState }
	local list = table.create(StateSync.FIXTURE_COUNT)
	for id = 1, StateSync.FIXTURE_COUNT do
		list[id] = {
			id = id,
			seq = sequence,
			pos = Vector3.new(
				Payloads.F32(id * 3.25 - sequence / 8),
				Payloads.F32(sequence / 16),
				Payloads.F32(-id * 1.5)
			),
			yaw = ((sequence * 0.37 + id * 1.1) % (2 * math.pi)) - math.pi,
		}
	end
	return list
end

function StateSync.RecordsFixture(sequence: number): ({ Record }, { string })
	local list, fields = table.create(StateSync.FIXTURE_COUNT), table.create(StateSync.FIXTURE_COUNT)
	for id = 1, StateSync.FIXTURE_COUNT do
		list[id] = { id = id, count = sequence, level = (sequence + id) % 100, equipped = (sequence + id) % 2 == 0 }
		fields[id] = StateSync.WHOLE
	end
	return list, fields
end

export type Server = {
	Kind: string,
	Seq: number, -- sends so far this pair (the last seq sent)
	Times: buffer,
	World: Payloads.EntityWorld?,
	Count: number,
	Rng: Random,
	Records: { Record },
	Hash: number,
	Churn: number,
	Joined: boolean, -- the first send joined every client
	RejoinAt: number?,
	RejoinStep: number,
	JoinT: number?,
	HashLog: { number }, -- hash at rejoin and after each churn send
	Offered: number,
}

-- Treat a send every Heartbeat as 60 Hz.
local function hz(rate: number?): number
	return if rate == nil or rate == math.huge or rate <= 0 then 60 else rate
end

local function timesFor(config: any): number
	local seconds = (config.Warmup or 2) + (config.Gap or 1) + (config.Duration or 10) + 2
	local rate = math.max(hz(config.CrowdRate), hz(config.KeyedRate))
	return math.ceil(seconds * rate * 1.25) + 64
end

--- Start the stream at the first warmup send and keep it running through the gap into
--- measurement.
function StateSync.NewServer(kind: string, config: any, seed: number): Server
	local count = if kind == "Crowd" then config.CrowdEntities else config.KeyedRecords
	local st: Server = {
		Kind = kind,
		Seq = 0,
		Times = buffer.create(timesFor(config) * 8),
		World = if kind == "Crowd" then Payloads.NewWorld(seed, count) else nil,
		Count = count,
		Rng = Random.new(seed),
		Records = {},
		Hash = 0,
		Churn = math.max(1, math.floor(count * (config.KeyedChurn or 0.01) + 0.5)),
		Joined = false,
		RejoinAt = nil,
		RejoinStep = 0,
		JoinT = nil,
		HashLog = {},
		Offered = 0,
	}
	if kind == "Records" then
		local rng = st.Rng
		for id = 1, count do
			local rec = {
				id = id,
				count = rng:NextInteger(0, 999),
				level = rng:NextInteger(1, 99),
				equipped = rng:NextNumber() < 0.2,
			}
			st.Records[id] = rec
			st.Hash = (st.Hash + StateSync.RecordHash(rec)) % TWO32
		end
	end
	return st
end

local function stamp(st: Server): number
	local seq = st.Seq + 1
	assert(seq <= SEQ_MAX and seq * 8 <= buffer.len(st.Times), "[Bench] S12: the pair is longer than its send log")
	st.Seq = seq
	buffer.writef64(st.Times, (seq - 1) * 8, Latency.Now())
	return seq
end

--- Use fresh payload tables on each send because a library can retain them until flush.
function StateSync.Next(st: Server, dt: number): (any, any)
	local seq = stamp(st)
	if st.Kind == "Crowd" then
		local world = st.World :: Payloads.EntityWorld
		Payloads.Step(world, dt)
		local count = st.Count
		local list = table.create(count)
		local pos, rot = world.Pos, world.Rot
		for i = 1, count do
			list[i] = { id = i, seq = seq, pos = pos[i], yaw = rot[i].Y }
		end
		return list, nil
	end
	-- Change one field on each of Churn distinct records. If a random ID repeats, take
	-- the next free one.
	local rng, records, count = st.Rng, st.Records, st.Count
	local n = math.min(st.Churn, count)
	local picked: { [number]: boolean } = {}
	local changes, fields = table.create(n), table.create(n)
	local hash = st.Hash
	for k = 1, n do
		local id = rng:NextInteger(1, count)
		while picked[id] do
			id = id % count + 1
		end
		picked[id] = true
		local old = records[id]
		local field = StateSync.FIELDS[rng:NextInteger(1, 3)]
		local rec = { id = id, count = old.count, level = old.level, equipped = old.equipped }
		if field == "count" then
			rec.count = (old.count + rng:NextInteger(1, 50)) % 65536
		elseif field == "level" then
			rec.level = old.level % 99 + 1
		else
			rec.equipped = not old.equipped
		end
		hash = (hash - StateSync.RecordHash(old) + StateSync.RecordHash(rec)) % TWO32
		records[id] = rec
		changes[k], fields[k] = rec, field
	end
	st.Hash = hash
	st.Offered += n
	if st.RejoinStep == 2 then
		table.insert(st.HashLog, hash)
	end
	return changes, fields
end

--- Return a fresh array of current records for JoinRecords.
function StateSync.Snapshot(st: Server): { Record }
	return table.clone(st.Records)
end

--- Join all clients on the first send. For a rejoin, send the control message and leave
--- together, then join again one frame later. Return nil when membership stays
--- unchanged.
function StateSync.Membership(st: Server, now: number): string?
	if st.Kind ~= "Records" then
		return nil
	end
	if not st.Joined then
		st.Joined = true
		st.Offered += st.Count
		return "join"
	end
	if st.RejoinStep == 0 and st.RejoinAt and now >= st.RejoinAt then
		st.RejoinStep = 1
		st.JoinT = Latency.Now()
		return "leave"
	end
	if st.RejoinStep == 1 then
		st.RejoinStep = 2
		st.Offered += st.Count
		table.insert(st.HashLog, st.Hash)
		return "rejoin"
	end
	return nil
end

--- Return the server logs clients need at Collect.
function StateSync.Logs(st: Server, firstSeq: number?): { [string]: any }
	local n = st.Seq
	local times = buffer.create(math.max(n, 1) * 8)
	buffer.copy(times, 0, st.Times, 0, n * 8)
	return {
		Kind = st.Kind,
		LastSeq = n,
		FirstSeq = firstSeq,
		Times = times,
		JoinT = st.JoinT,
		Hashes = st.HashLog,
		FinalHash = st.Hash,
		Count = st.Count,
		Offered = st.Offered,
	}
end

export type Client = {
	Kind: string?,
	Count: number,
	-- Each entity holds a u16 sequence number. Zero means no state has arrived.
	Applied: buffer,
	Pos: { Vector3 },
	Yaw: { number },
	FirstSeq: number,
	Delivered: number,
	Regressions: number,
	Duplicates: number,
	Corrupt: number,
	SampleTimes: buffer,
	Weights: buffer,
	Samples: buffer,
	NSamples: number,
	MaxSamples: number,
	Sampling: boolean,
	Conn: RBXScriptConnection?,
	Table: { [number]: Record },
	Hash: number,
	Size: number,
	JoinT: number?,
	Log: buffer,
	NLog: number,
}

--- Allocate once at client startup for the configured windows.
function StateSync.NewClient(config: any): Client
	local entities = math.max(config.CrowdEntities or 150, StateSync.FIXTURE_COUNT)
	local samples = math.ceil(((config.Duration or 10) + 1) * SAMPLES_PER_SECOND) + 16
	return {
		Kind = nil,
		Count = entities,
		Applied = buffer.create(entities * 2),
		Pos = table.create(entities),
		Yaw = table.create(entities, 0),
		FirstSeq = 1,
		Delivered = 0,
		Regressions = 0,
		Duplicates = 0,
		Corrupt = 0,
		SampleTimes = buffer.create(samples * 8),
		Weights = buffer.create(samples * 8),
		Samples = buffer.create(samples * entities * 2),
		NSamples = 0,
		MaxSamples = samples,
		Sampling = false,
		Conn = nil,
		Table = {},
		Hash = 0,
		Size = 0,
		JoinT = nil,
		Log = buffer.create(LOG_MAX * 16),
		NLog = 0,
	}
end

local function stopSampler(c: Client)
	c.Sampling = false
	if c.Conn then
		c.Conn:Disconnect()
		c.Conn = nil
	end
end

--- Clear state and counts before each pair's warmup.
function StateSync.Reset(c: Client, kind: string, config: any)
	stopSampler(c)
	c.Kind = kind
	c.Count = if kind == "Crowd" then config.CrowdEntities else config.KeyedRecords
	buffer.fill(c.Applied, 0, 0)
	table.clear(c.Pos)
	table.clear(c.Yaw)
	c.FirstSeq = 1
	c.Delivered, c.Regressions, c.Duplicates, c.Corrupt = 0, 0, 0, 0
	c.NSamples = 0
	table.clear(c.Table)
	c.Hash, c.Size, c.JoinT, c.NLog = 0, 0, nil, 0
end

local function grown(b: buffer, size: number): buffer
	local out = buffer.create(size)
	buffer.copy(out, 0, b, 0, buffer.len(b))
	return out
end

-- Sample on every render frame. A periodic sampler could repeatedly catch the same
-- point in an update cycle.
local function sample(c: Client, dt: number)
	if not c.Sampling then
		return
	end
	local n = c.NSamples
	if n > 0 then
		buffer.writef64(c.Weights, (n - 1) * 8, if dt > 0 then dt else 0)
	end
	local width = c.Count * 2
	if n >= c.MaxSamples then
		local max = c.MaxSamples * 2
		c.SampleTimes = grown(c.SampleTimes, max * 8)
		c.Weights = grown(c.Weights, max * 8)
		c.Samples = grown(c.Samples, buffer.len(c.Samples) * 2)
		c.MaxSamples = max
	end
	buffer.writef64(c.SampleTimes, n * 8, Latency.Now())
	buffer.writef64(c.Weights, n * 8, 0)
	buffer.copy(c.Samples, n * width, c.Applied, 0, width)
	c.NSamples = n + 1
end

--- Start sampling at the measured window's first sequence number.
function StateSync.Start(c: Client, firstSeq: number?)
	stopSampler(c)
	c.FirstSeq = firstSeq or 1
	if c.Kind == "Crowd" then
		c.Sampling = true
		c.Conn = RunService.RenderStepped:Connect(function(dt: number)
			sample(c, dt)
		end)
	end
end

function StateSync.Stop(c: Client)
	stopSampler(c)
end

--- Apply a crowd update only if its sequence number advances the entity's state.
function StateSync.Crowd(c: Client, rec: any, counting: boolean): boolean
	if type(rec) ~= "table" then
		c.Corrupt += 1
		return false
	end
	local id, seq, pos, yaw = rec.id, rec.seq, rec.pos, rec.yaw
	if
		type(id) ~= "number"
		or id % 1 ~= 0
		or id < 1
		or id > c.Count
		or type(seq) ~= "number"
		or seq % 1 ~= 0
		or seq < 1
		or seq > SEQ_MAX
		or typeof(pos) ~= "Vector3"
		or type(yaw) ~= "number"
		or yaw ~= yaw
	then
		c.Corrupt += 1
		return false
	end
	local at = (id - 1) * 2
	local held = buffer.readu16(c.Applied, at)
	if seq < held then
		c.Regressions += 1
	elseif seq == held then
		c.Duplicates += 1
	else
		buffer.writeu16(c.Applied, at, seq)
		c.Pos[id] = pos
		c.Yaw[id] = yaw
		-- Count new states from this window. A keyframe that repeats a state is a
		-- duplicate.
		if counting and seq >= c.FirstSeq then
			c.Delivered += 1
		end
	end
	return true
end

--- A nil record removes the key. Return whether the value is well formed.
function StateSync.Record(c: Client, id: any, rec: any): boolean
	if type(id) ~= "number" or id % 1 ~= 0 or id < 1 or id > c.Count then
		c.Corrupt += 1
		return false
	end
	if rec ~= nil then
		local count, level, equipped = rec.count, rec.level, rec.equipped
		if
			type(count) ~= "number"
			or count % 1 ~= 0
			or count < 0
			or count > 65535
			or type(level) ~= "number"
			or level % 1 ~= 0
			or level < 0
			or level > 255
			or type(equipped) ~= "boolean"
			or rec.id ~= id
		then
			c.Corrupt += 1
			return false
		end
	end
	local old = c.Table[id]
	local hash = c.Hash
	if old then
		hash -= StateSync.RecordHash(old)
		c.Size -= 1
	end
	if rec ~= nil then
		local copy = { id = id, count = rec.count, level = rec.level, equipped = rec.equipped }
		c.Table[id] = copy
		hash += StateSync.RecordHash(copy)
		c.Size += 1
	else
		c.Table[id] = nil
	end
	c.Hash = hash % TWO32
	c.Delivered += 1
	if c.JoinT ~= nil and c.Size == c.Count and c.NLog < LOG_MAX then
		local at = c.NLog * 16
		buffer.writef64(c.Log, at, Latency.Now())
		buffer.writef64(c.Log, at + 8, c.Hash)
		c.NLog += 1
	end
	return true
end

--- Leaving the area discards the client's copy and starts the convergence log.
function StateSync.Rejoin(c: Client, joinT: number)
	table.clear(c.Table)
	c.Hash, c.Size = 0, 0
	c.JoinT = joinT
	c.NLog = 0
end

local function ms(x: number): number
	return math.floor(x * 1000 + 0.5) / 1000
end

local function percentile(hist: buffer, total: number, q: number): number
	local want = total * q * (1 - 1e-12)
	local seen = 0
	for bin = 0, AGE_BINS - 1 do
		seen += buffer.readf64(hist, bin * 8)
		if seen > 0 and seen >= want then
			return bin + 1
		end
	end
	return AGE_BINS
end

--- Use server logs at Collect to calculate client results outside measured windows.
function StateSync.Finish(c: Client, logs: any): { [string]: any }
	stopSampler(c)
	local out: { [string]: any } = { Kind = c.Kind, Corrupt = c.Corrupt }
	if type(logs) ~= "table" then
		out.Missing = "the server's state logs did not arrive"
		return out
	end
	if c.Kind == "Crowd" then
		local times: buffer = logs.Times
		local last = logs.LastSeq or 0
		local first = logs.FirstSeq or c.FirstSeq
		out.Applied, out.Regressions, out.Duplicates = c.Delivered, c.Regressions, c.Duplicates
		out.Samples = c.NSamples * c.Count
		out.Frames = c.NSamples
		if c.NSamples == 0 or last == 0 then
			return out
		end
		local hist = buffer.create(AGE_BINS * 8)
		local total, sum, maxAge = 0, 0, 0
		local origin = buffer.readf64(times, 0)
		local width = c.Count * 2
		-- Weight each frame by its time on screen so short frames do not dominate the
		-- age distribution.
		local weighed = 0
		for f = 0, c.NSamples - 1 do
			weighed += buffer.readf64(c.Weights, f * 8)
		end
		for f = 0, c.NSamples - 1 do
			local t = buffer.readf64(c.SampleTimes, f * 8)
			local w = if weighed > 0 then buffer.readf64(c.Weights, f * 8) else 1
			local base = f * width
			for e = 0, c.Count - 1 do
				local s = buffer.readu16(c.Samples, base + e * 2)
				local sent = if s == 0 or s > last then origin else buffer.readf64(times, (s - 1) * 8)
				local age = math.max(0, (t - sent) * 1000)
				if age > maxAge then
					maxAge = age
				end
				if w > 0 then
					local bin = math.min(AGE_BINS - 1, math.floor(age))
					buffer.writef64(hist, bin * 8, buffer.readf64(hist, bin * 8) + w)
					total += w
					sum += age * w
				end
			end
		end
		out.AgeP50Ms = percentile(hist, total, 0.5)
		out.AgeP99Ms = percentile(hist, total, 0.99)
		out.AgeMaxMs = ms(maxAge)
		out.AgeMeanMs = ms(sum / total)
		-- Count entities still missing any update from this window at the final sample.
		local starved = 0
		local lastBase = (c.NSamples - 1) * width
		for e = 0, c.Count - 1 do
			if buffer.readu16(c.Samples, lastBase + e * 2) < first then
				starved += 1
			end
		end
		out.Starved = starved
		return out
	end
	out.Size, out.Delivered, out.Offered = c.Size, c.Delivered, logs.Offered
	out.Match = c.Hash == logs.FinalHash and c.Size == logs.Count
	local joinT = logs.JoinT
	if type(joinT) ~= "number" or c.JoinT == nil then
		out.Converged = false
		out.Why = "no rejoin in the measured window"
		return out
	end
	local held: { [number]: boolean } = {}
	for _, h in logs.Hashes or {} do
		held[h] = true
	end
	for i = 0, c.NLog - 1 do
		local t = buffer.readf64(c.Log, i * 16)
		local h = buffer.readf64(c.Log, i * 16 + 8)
		if held[h] then
			out.Converged = true
			out.ConvergeMs = ms(math.max(0, t - joinT) * 1000)
			return out
		end
	end
	out.Converged = false
	return out
end

local function meanOf(xs: { number }): number?
	if #xs == 0 then
		return nil
	end
	local s = 0
	for _, x in xs do
		s += x
	end
	return ms(s / #xs)
end

local function maxOf(xs: { number }): number?
	if #xs == 0 then
		return nil
	end
	return math.max(table.unpack(xs))
end

--- Combine client State results using the server's measured send count, entity or
--- record count and expected number of clients.
function StateSync.Summarize(
	row: { [string]: any },
	kind: string,
	clients: { any },
	sent: number,
	count: number,
	players: number
)
	row.LossPct, row.LossS2C, row.BytesPerMsg = nil, nil, nil
	local notes = {}
	if kind == "Crowd" then
		local p50, p99, maxes, means, starved, applied, samples = {}, {}, {}, {}, {}, {}, {}
		local regressions = 0
		for _, c in clients do
			local s = c.State
			if type(s) == "table" then
				if s.AgeP50Ms then
					table.insert(p50, s.AgeP50Ms)
					table.insert(p99, s.AgeP99Ms)
					table.insert(maxes, s.AgeMaxMs)
					table.insert(means, s.AgeMeanMs)
					table.insert(samples, s.Samples or 0)
				end
				if s.Starved then
					table.insert(starved, s.Starved)
				end
				regressions += s.Regressions or 0
				if sent > 0 then
					table.insert(applied, (s.Applied or 0) / (sent * count) * 100)
				end
				if s.Missing then
					table.insert(notes, `{c.Name or "client"}: {s.Missing}`)
				end
			end
		end
		row.StateAgeP50Ms = meanOf(p50)
		row.StateAgeP99Ms = maxOf(p99)
		row.StateAgeMaxMs = maxOf(maxes)
		row.StateAgeMeanMs = meanOf(means)
		row.StateSamples = if #samples > 0 then math.min(table.unpack(samples)) else nil
		row.StateStarved = maxOf(starved)
		row.StateStarvedPct = if row.StateStarved then ms(row.StateStarved / count * 100) else nil
		row.StateRegressions = regressions
		row.StateAppliedPct = meanOf(applied)
		-- Report the client that applied the fewest updates so a missed delivery cannot
		-- disappear into the mean.
		row.StateAppliedMinPct = if #applied > 0 then ms(math.min(table.unpack(applied))) else nil
		row.StateEntities = count
		if (row.StateStarved or 0) > 0 then
			table.insert(notes, `{row.StateStarved} of {count} entities never updated in the window`)
		end
		if regressions > 0 then
			table.insert(notes, `{regressions} older states handed to the game`)
		end
	else
		local converge, incorrect, unconverged = {}, 0, 0
		for _, c in clients do
			local s = c.State
			if type(s) == "table" then
				if s.Match ~= true then
					incorrect += 1
				end
				if s.ConvergeMs then
					table.insert(converge, s.ConvergeMs)
				else
					unconverged += 1
				end
				if s.Missing then
					table.insert(notes, `{c.Name or "client"}: {s.Missing}`)
				end
			else
				incorrect += 1
				unconverged += 1
			end
		end
		row.StateRecords = count
		row.StateIncorrect = incorrect
		row.StateMatch = incorrect == 0 and #clients > 0
		row.StateUnconverged = unconverged
		row.StateConvergeMs = if unconverged == 0 then maxOf(converge) else nil
		if row.SrvOutKBps and players > 0 then
			row.StateKBps = ms(row.SrvOutKBps / players)
		end
		if incorrect > 0 then
			table.insert(notes, `incorrect: {incorrect} client(s) ended with records that differ from the server's`)
		end
		if unconverged > 0 then
			table.insert(notes, `{unconverged} client(s) never held a complete server state after the rejoin`)
		end
	end
	return notes
end

return StateSync
