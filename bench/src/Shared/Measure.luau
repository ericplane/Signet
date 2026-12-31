--!strict
-- Samples frame times, CPU, bandwidth and memory for each measurement window. Roblox's
-- DataSendKbps and DataReceiveKbps report kilobytes per second.

local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local Measure = {}

export type Summary = {
	N: number,
	Mean: number,
	Min: number,
	P50: number,
	P95: number,
	P99: number,
	Max: number,
}

local function round(x: number, places: number?): number
	local m = 10 ^ (places or 3)
	return math.round(x * m) / m
end
Measure.Round = round

function Measure.Summarize(samples: { number }, places: number?): Summary
	local n = #samples
	if n == 0 then
		return { N = 0, Mean = 0, Min = 0, P50 = 0, P95 = 0, P99 = 0, Max = 0 }
	end
	local sorted = table.clone(samples)
	table.sort(sorted)
	local sum = 0
	for _, v in sorted do
		sum += v
	end
	local function pct(p: number): number
		local idx = math.clamp(math.ceil(n * p), 1, n)
		return sorted[idx]
	end
	return {
		N = n,
		Mean = round(sum / n, places),
		Min = round(sorted[1], places),
		P50 = round(pct(0.5), places),
		P95 = round(pct(0.95), places),
		P99 = round(pct(0.99), places),
		Max = round(sorted[n], places),
	}
end

-- Clients count Heartbeats and read HeartbeatTime separately from rendered frames.

-- Studio can throttle rendering while Heartbeat keeps running. Such a client's render
-- intervals cannot measure the library's frame cost.
local THROTTLE_SLACK = 2
local THROTTLE_SHARE = 0.01

function Measure.Throttled(renders: number, heartbeats: number): boolean
	return heartbeats - renders > THROTTLE_SLACK + THROTTLE_SHARE * heartbeats
end

-- Block means account for correlation between adjacent frames when estimating the
-- standard error.
local BLOCK_FRAMES = 30

-- The next frame closes the previous span for every sampler active when that span
-- opened.
type SpanState = {
	Started: boolean,
	NewestFirst: boolean?,
	Frame: number, -- frames opened so far (the frame in progress)
	OpenAt: number,
	CloseAt: number,
	Closed: boolean, -- a close ran since the frame opened
	-- PreSimulation or Stepped since the last Heartbeat indicates a simulation step.
	StepSeen: boolean,
	NoStep: boolean,
	Sinks: { any },
	Calib: any?,
	Conns: { RBXScriptConnection },
	Hooks: { [string]: (...any) -> () },
	-- When frame order is known, only the later signal runs the close chain.
	ChainOn: { [string]: boolean },
	Taken: number,
	Flush: number,
	Recv: number,
	Bracket: number,
}
local Span: SpanState = {
	Started = false,
	NewestFirst = nil,
	Frame = 0,
	OpenAt = 0,
	CloseAt = 0,
	Closed = true,
	StepSeen = false,
	NoStep = false,
	Sinks = {},
	Calib = nil,
	Conns = {},
	Hooks = {},
	ChainOn = { PostSimulation = true, Heartbeat = true },
	Taken = 0,
	Flush = 0,
	Recv = 0,
	Bracket = 0,
}

-- Receive counters accumulate across frames. Each sampler takes the difference over its
-- own window.
type RecvTotals = {
	Batches: number,
	Calls: number,
	RawMs: number,
	ListenerMs: number,
	HarnessMs: number,
	InFrameBatches: number,
	InFrameMs: number,
	InRecv: number,
	InFrame: number,
	InTimed: number,
	Outside: number,
}
local function newRecvTotals(): RecvTotals
	return {
		Batches = 0,
		Calls = 0,
		RawMs = 0,
		ListenerMs = 0,
		HarnessMs = 0,
		InFrameBatches = 0,
		InFrameMs = 0,
		InRecv = 0,
		InFrame = 0,
		InTimed = 0,
		Outside = 0,
	}
end
type RecvState = {
	Conns: { RBXScriptConnection },
	Open: boolean, -- between the first listener and chain closure
	OpenAt: number,
	InFrame: boolean, -- batch time inside the frame span
	Calls: number, -- one call per remote event
	Taken: number, -- the game listener's ms inside the open batch
	Burns: number,
	ChainRun: boolean, -- first link ran after arming
	Late: boolean, -- later arrival restarts the chain
	-- Calibration estimates the harness cost per batch and per call in milliseconds.
	PerBatchMs: number,
	PerCallMs: number,
	Log: { { number } }?, -- ms, calls, burns and listener ms per batch
	Totals: RecvTotals,
}
local Recv: RecvState = {
	Conns = {},
	Open = false,
	OpenAt = 0,
	InFrame = false,
	Calls = 0,
	Taken = 0,
	Burns = 0,
	ChainRun = false,
	Late = false,
	PerBatchMs = 0,
	PerCallMs = 0,
	Log = nil,
	Totals = newRecvTotals(),
}

-- Keep frame totals and the count, sum and squared sum of complete block means. Acc and
-- K track the unfinished block of BLOCK_FRAMES frames.
type BlockSum = {
	N: number,
	Ms: number,
	Sq: number,
	Acc: number,
	K: number,
	Blocks: number,
	BlockMs: number,
	BlockMsSq: number,
}

local function newBlockSum(): BlockSum
	return { N = 0, Ms = 0, Sq = 0, Acc = 0, K = 0, Blocks = 0, BlockMs = 0, BlockMsSq = 0 }
end

local function addBlock(b: BlockSum, ms: number)
	b.N += 1
	b.Ms += ms
	local acc, k = b.Acc + ms, b.K + 1
	if k >= BLOCK_FRAMES then
		local m = acc / k
		b.Blocks += 1
		b.BlockMs += m
		b.BlockMsSq += m * m
		acc, k = 0, 0
	end
	b.Acc, b.K = acc, k
end

-- Keep block means separate by phase and remove the harness's timed sends. Otherwise
-- the change in work when Drain begins would count as noise.
local function addSpan(
	s: any,
	frame: number,
	ms: number,
	taken: number,
	flush: number,
	noStep: boolean,
	recv: number,
	bracket: number
)
	s._spanN += 1
	s._spanMs += ms
	s._spanSq += ms * ms
	if noStep then
		s._spanNoStepN += 1
		s._spanNoStepMs += ms
	end
	local acc, k = s._spanAcc + ms, s._spanK + 1
	if k >= BLOCK_FRAMES then
		local m = acc / k
		s._spanBlocks += 1
		s._spanBlockMs += m
		s._spanBlockSq += m * m
		acc, k = 0, 0
	end
	s._spanAcc, s._spanK = acc, k
	local mark = s._spanMark
	local part = if mark ~= nil and frame > mark then 2 else 1
	addBlock(s._res[part], ms - taken)
	addBlock(s._flush[part], flush)
	addBlock(s._recv[part], recv)
	local lib = s._lib[part]
	addBlock(lib, bracket)
	lib.Sq += bracket * bracket
end

-- Each frame of Baseline and Measure samples readable CPU counters from Stats
-- properties or StatsItem.GetValue.
export type StatSource = { Name: string, Property: string?, Item: Instance?, Scale: number }

export type FrameSampler = {
	Stop: (self: FrameSampler) -> { [string]: any },
	MarkMeasureEnd: (self: FrameSampler) -> (),
	_conn: RBXScriptConnection?,
	_beatConn: RBXScriptConnection?,
	_beats: number?,
	_dts: { number },
	_hb: { number },
	_ft: { number },
	_t0: number,
	_measureN: number?,
	_sources: { StatSource },
	_sums: { number },
	_counts: { number },
	-- Count spans only for frames opened while this sampler runs.
	_spanOn: boolean,
	_spanFrom: number,
	_spanN: number,
	_spanMs: number,
	_spanSq: number,
	_spanAcc: number,
	_spanK: number,
	_spanBlocks: number,
	_spanBlockMs: number,
	_spanBlockSq: number,
	_spanNoStepN: number,
	_spanNoStepMs: number,
	-- MarkMeasureEnd records the current frame to split residual and flush samples.
	_spanMark: number?,
	_res: { BlockSum },
	_flush: { BlockSum },
	_recv: { BlockSum },
	_recv0: RecvTotals,
	_deliveriesMark: number?,
	_lib: { BlockSum },
	_libOn: boolean,
}

local FrameSamplerMT = {}
FrameSamplerMT.__index = FrameSamplerMT

local function readStat(name: string): number?
	local ok, v = pcall(function()
		return (Stats :: any)[name]
	end)
	if ok and type(v) == "number" then
		return v
	end
	return nil
end

-- Reuse pcall targets to avoid allocating a closure every frame.
local function getProperty(name: string): any
	return (Stats :: any)[name]
end
local function getItemValue(item: any): any
	return item:GetValue()
end

--- Sample the optional engine counters from ProbeStats every frame. Skip failed reads
--- silently to avoid a warning on every frame.
function Measure.StartFrames(sources: { StatSource }?): FrameSampler
	local list = sources or {}
	local client = RunService:IsClient()
	local self = setmetatable({
		_conn = nil :: RBXScriptConnection?,
		_beatConn = nil :: RBXScriptConnection?,
		_beats = if client then 0 else nil,
		_dts = {} :: { number },
		_hb = {} :: { number },
		_ft = {} :: { number },
		_t0 = os.clock(),
		_measureN = nil :: number?,
		_sources = list,
		_sums = table.create(#list, 0),
		_counts = table.create(#list, 0),
		_spanOn = Span.Started,
		_spanFrom = Span.Frame + 1, -- skip the frame already open
		_spanN = 0,
		_spanMs = 0,
		_spanSq = 0,
		_spanAcc = 0,
		_spanK = 0,
		_spanBlocks = 0,
		_spanBlockMs = 0,
		_spanBlockSq = 0,
		_spanNoStepN = 0,
		_spanNoStepMs = 0,
		_spanMark = nil :: number?,
		_res = { newBlockSum(), newBlockSum() },
		_flush = { newBlockSum(), newBlockSum() },
		_recv = { newBlockSum(), newBlockSum() },
		_recv0 = table.clone(Recv.Totals),
		_deliveriesMark = nil :: number?,
		_lib = { newBlockSum(), newBlockSum() },
		_libOn = Measure.BracketOn(),
	}, FrameSamplerMT) :: any
	if Span.Started then
		table.insert(Span.Sinks, self)
	end
	if client then
		self._beatConn = RunService.Heartbeat:Connect(function()
			self._beats += 1
			local hb = readStat("HeartbeatTime")
			if hb then
				table.insert(self._hb, hb)
			end
		end)
	end
	local signal: RBXScriptSignal = if client then RunService.RenderStepped else RunService.Heartbeat
	self._conn = signal:Connect(function(dt: number)
		table.insert(self._dts, dt * 1000)
		if not client then
			local hb = readStat("HeartbeatTime")
			if hb then
				table.insert(self._hb, hb)
			end
		end
		local ft = readStat("FrameTime")
		if ft then
			table.insert(self._ft, ft)
		end
		local sums, counts = self._sums, self._counts
		for i, source in list do
			local ok, v
			if source.Item then
				ok, v = pcall(getItemValue, source.Item)
			else
				ok, v = pcall(getProperty, source.Property)
			end
			if ok and type(v) == "number" and v == v then
				sums[i] += v
				counts[i] += 1
			end
		end
	end)
	return self :: FrameSampler
end

--- The sampler stays open through Drain. Mark the boundary so frame cost uses only the
--- measured frames.
function FrameSamplerMT.MarkMeasureEnd(self: FrameSampler)
	if self._measureN == nil then
		self._measureN = #self._dts
	end
	if self._spanMark == nil then
		self._spanMark = Span.Frame
	end
	if self._deliveriesMark == nil then
		local t, t0 = Recv.Totals, self._recv0
		self._deliveriesMark = (t.InRecv - t0.InRecv)
			+ (t.InFrame - t0.InFrame)
			+ (t.InTimed - t0.InTimed)
			+ (t.Outside - t0.Outside)
	end
end

local function sumOf(xs: { number }, first: number, last: number, scale: number): (number, number)
	local s, sq = 0, 0
	for i = first, last do
		local v = xs[i] * scale
		s += v
		sq += v * v
	end
	return s, sq
end

-- Return the count, sum and squared sum of complete block means in the range. Ignore a
-- final partial block.
local function blocksOf(xs: { number }, first: number, last: number): (number, number, number)
	local blocks, bsum, bsq = 0, 0, 0
	local acc, k = 0, 0
	for i = first, last do
		acc += xs[i]
		k += 1
		if k == BLOCK_FRAMES then
			local m = acc / k
			blocks += 1
			bsum += m
			bsq += m * m
			acc, k = 0, 0
		end
	end
	return blocks, bsum, bsq
end

function FrameSamplerMT.Stop(self: FrameSampler): { [string]: any }
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
	if self._beatConn then
		self._beatConn:Disconnect()
		self._beatConn = nil
	end
	local at = table.find(Span.Sinks, self)
	if at then
		table.remove(Span.Sinks, at)
	end
	local frames = Measure.Summarize(self._dts, 3)
	local fps = {}
	for i, ms in self._dts do
		fps[i] = if ms > 0 then 1000 / ms else 0
	end
	local fpsSummary = Measure.Summarize(fps, 1)
	local totalMs = 0
	for _, ms in self._dts do
		totalMs += ms
	end
	local function inMs(samples: { number }): Summary?
		if #samples == 0 then
			return nil
		end
		local ms = table.create(#samples)
		for i, v in samples do
			ms[i] = v * 1000
		end
		return Measure.Summarize(ms, 3)
	end
	-- Keep Heartbeat sums for the whole window and frame times for Measure alone. Noise
	-- estimates need both sums of squares before Report.Clean rounds them.
	local hbSum, hbSq = sumOf(self._hb, 1, #self._hb, 1000)
	local measureN = math.min(self._measureN or #self._dts, #self._dts)
	local frameSum, frameSq = sumOf(self._dts, 1, measureN, 1)
	local frameBlocks, frameBlockMs, frameBlockSq = blocksOf(self._dts, 1, measureN)
	local spanOn = self._spanOn
	local stats = nil
	if #self._sources > 0 then
		stats = {}
		for i, source in self._sources do
			local n = self._counts[i]
			stats[source.Name] = { Mean = if n > 0 then self._sums[i] / n * source.Scale else nil, N = n }
		end
	end
	local sums: { [string]: any } = {
		HeartbeatN = #self._hb,
		HeartbeatMs = hbSum,
		HeartbeatMsSq = hbSq,
		MeasureN = measureN,
		FrameMs = frameSum,
		FrameMsSq = frameSq,
		-- The frame cost estimate uses block means from Measure alone.
		FrameBlocks = frameBlocks,
		FrameBlockMs = frameBlockMs,
		FrameBlockMsSq = frameBlockSq,
		SpanN = if spanOn then self._spanN else nil,
		SpanMs = if spanOn then self._spanMs else nil,
		SpanMsSq = if spanOn then self._spanSq else nil,
		SpanBlocks = if spanOn then self._spanBlocks else nil,
		SpanBlockMs = if spanOn then self._spanBlockMs else nil,
		SpanBlockMsSq = if spanOn then self._spanBlockSq else nil,
		SpanNoStepN = if spanOn then self._spanNoStepN else nil,
		SpanNoStepMs = if spanOn then self._spanNoStepMs else nil,
		BlockFrames = BLOCK_FRAMES,
	}
	if spanOn then
		local libOn = self._libOn and Measure.BracketOn()
		local function put(prefix: string, res: BlockSum, flush: BlockSum, recv: BlockSum, lib: BlockSum)
			sums[prefix .. "ResN"] = res.N
			sums[prefix .. "ResMs"] = res.Ms
			sums[prefix .. "ResBlocks"] = res.Blocks
			sums[prefix .. "ResBlockMs"] = res.BlockMs
			sums[prefix .. "ResBlockMsSq"] = res.BlockMsSq
			sums[prefix .. "FlushMs"] = flush.Ms
			sums[prefix .. "FlushBlocks"] = flush.Blocks
			sums[prefix .. "FlushBlockMs"] = flush.BlockMs
			sums[prefix .. "FlushBlockMsSq"] = flush.BlockMsSq
			sums[prefix .. "RecvMs"] = recv.Ms
			sums[prefix .. "RecvBlocks"] = recv.Blocks
			sums[prefix .. "RecvBlockMs"] = recv.BlockMs
			sums[prefix .. "RecvBlockMsSq"] = recv.BlockMsSq
			if libOn then
				sums[prefix .. "LibMs"] = lib.Ms
				sums[prefix .. "LibMsSq"] = lib.Sq
				sums[prefix .. "LibBlocks"] = lib.Blocks
				sums[prefix .. "LibBlockMs"] = lib.BlockMs
				sums[prefix .. "LibBlockMsSq"] = lib.BlockMsSq
			end
		end
		put("", self._res[1], self._flush[1], self._recv[1], self._lib[1])
		if self._spanMark ~= nil then
			put("Drain", self._res[2], self._flush[2], self._recv[2], self._lib[2])
		end
		local t, t0 = Recv.Totals, self._recv0
		sums.RecvBatches = t.Batches - t0.Batches
		sums.RecvCalls = t.Calls - t0.Calls
		sums.RecvRawMs = t.RawMs - t0.RawMs
		sums.RecvListenerMs = t.ListenerMs - t0.ListenerMs
		sums.RecvHarnessMs = t.HarnessMs - t0.HarnessMs
		sums.RecvInFrameBatches = t.InFrameBatches - t0.InFrameBatches
		sums.RecvInFrameMs = t.InFrameMs - t0.InFrameMs
		sums.DeliveriesRecv = t.InRecv - t0.InRecv
		sums.DeliveriesFrame = t.InFrame - t0.InFrame
		sums.DeliveriesTimed = t.InTimed - t0.InTimed
		sums.DeliveriesOutside = t.Outside - t0.Outside
		sums.DeliveriesMeasure = self._deliveriesMark
		sums.RecvRemotes = #Recv.Conns
	end
	return {
		-- P95 and P99 frame times give the 5% and 1% low frame rates respectively.
		FrameMs = frames,
		Fps = {
			Mean = if totalMs > 0 then round(#self._dts * 1000 / totalMs, 1) else 0,
			P50 = fpsSummary.P50,
			Low5 = if frames.P95 > 0 then round(1000 / frames.P95, 1) else 0,
			Low1 = if frames.P99 > 0 then round(1000 / frames.P99, 1) else 0,
		},
		StatsHeartbeatTime = if #self._hb > 0 then Measure.Summarize(self._hb, 4) else nil,
		StatsFrameTime = if #self._ft > 0 then Measure.Summarize(self._ft, 4) else nil,
		-- These fields express the engine readings in milliseconds.
		StatsHeartbeatMs = inMs(self._hb),
		StatsFrameMs = inMs(self._ft),
		Seconds = round(totalMs / 1000, 3),
		Sums = sums,
		-- Average readable CPU counters per frame.
		Stats = stats,
		Heartbeats = self._beats,
		Throttled = if self._beats and Measure.Throttled(#self._dts, self._beats) then true else nil,
		BracketLib = if self._libOn and Measure.BracketOn() then Measure.BracketLib() else nil,
	}
end

export type Baseline = { Send: number, Recv: number, SendSd: number, RecvSd: number, Seconds: number }

local function sd(xs: { number }, mu: number): number
	if #xs < 2 then
		return 0
	end
	local s = 0
	for _, x in xs do
		s += (x - mu) * (x - mu)
	end
	return math.sqrt(s / (#xs - 1))
end

-- Read each idle rate once per Heartbeat.
export type NetReads = {
	Send: { number },
	Recv: { number },
	Seconds: number,
	Open: boolean,
	Hold: boolean,
	SettleS: number?,
}

function Measure.NetReads(): NetReads
	return { Send = {}, Recv = {}, Seconds = 0, Open = true, Hold = false }
end

--- Return the mean and sample standard deviation. Without readings the window reports
--- zero seconds.
function Measure.BaselineOf(reads: NetReads): Baseline
	local ss, rr = reads.Send, reads.Recv
	local ms, mr = 0, 0
	for i = 1, #ss do
		ms += ss[i]
		mr += rr[i]
	end
	ms /= math.max(1, #ss)
	mr /= math.max(1, #rr)
	return {
		Send = ms,
		Recv = mr,
		SendSd = sd(ss, ms),
		RecvSd = sd(rr, mr),
		Seconds = if #ss > 0 then reads.Seconds else 0,
	}
end

--- Sample for the requested seconds or until Open clears. Held frames consume time
--- without contributing readings.
function Measure.Baseline(seconds: number, reads: NetReads?): Baseline
	local rd = reads or Measure.NetReads()
	local elapsed = 0
	while rd.Open and elapsed < seconds do
		local dt = RunService.Heartbeat:Wait()
		if not rd.Open then
			break
		end
		elapsed += dt
		if not rd.Hold then
			rd.Seconds += dt
			table.insert(rd.Send, Stats.DataSendKbps)
			table.insert(rd.Recv, Stats.DataReceiveKbps)
		end
	end
	rd.Open = false
	return Measure.BaselineOf(rd)
end

-- Wait for the smoothed rates to stop falling so traffic from the previous pair cannot
-- inflate this idle baseline.
local SETTLE_WINDOW = 0.5
local SETTLE_FLAT = 2
local SETTLE_DROP_KBPS = 0.5
local SETTLE_DROP_SHARE = 0.1

local function falling(before: number, now: number): boolean
	return before - now > math.max(SETTLE_DROP_KBPS, SETTLE_DROP_SHARE * before)
end

function Measure.Settle(maxSeconds: number, stop: (() -> boolean)?): number
	local t = 0
	local prevS: number?, prevR: number? = nil, nil
	local flat = 0
	while flat < SETTLE_FLAT and (prevS == nil or t < maxSeconds) do
		local sumS, sumR, n, tw = 0, 0, 0, 0
		while tw < SETTLE_WINDOW do
			tw += RunService.Heartbeat:Wait()
			if stop and stop() then
				return t + tw
			end
			sumS += Stats.DataSendKbps
			sumR += Stats.DataReceiveKbps
			n += 1
		end
		t += tw
		local s, r = sumS / n, sumR / n
		if prevS ~= nil and prevR ~= nil then
			flat = if falling(prevS, s) or falling(prevR, r) then 0 else flat + 1
		end
		prevS, prevR = s, r
	end
	return t
end

export type NetMeter = {
	MarkMeasureEnd: (self: NetMeter) -> (),
	Stop: (self: NetMeter) -> { [string]: any },
	Idle: (self: NetMeter, record: { [string]: any }, quiet: Baseline, minSeconds: number?) -> (),
	_conn: RBXScriptConnection?,
	_base: Baseline,
	_measureOnly: boolean,
	_areaS: number,
	_areaR: number,
	_secs: number,
	_measuring: boolean,
	_sumS: number,
	_sumR: number,
	_measSecs: number,
	_peakS: number,
	_peakR: number,
}

local NetMeterMT = {}
NetMeterMT.__index = NetMeterMT

--- S12 streams through the gap, so rates already reflect the stream when Measure opens.
--- Drain captures the tail of the whole stream. With measureOnly, integrate SendKB and
--- RecvKB over Measure alone.
function Measure.StartNet(base: Baseline, measureOnly: boolean?): NetMeter
	local self = setmetatable({
		_conn = nil :: RBXScriptConnection?,
		_base = base,
		_measureOnly = measureOnly == true,
		_areaS = 0,
		_areaR = 0,
		_secs = 0,
		_measuring = true,
		_sumS = 0,
		_sumR = 0,
		_measSecs = 0,
		_peakS = 0,
		_peakR = 0,
	}, NetMeterMT) :: any
	self._conn = RunService.Heartbeat:Connect(function(dt: number)
		local s, r = Stats.DataSendKbps, Stats.DataReceiveKbps
		self._areaS += s * dt
		self._areaR += r * dt
		self._secs += dt
		if self._measuring then
			self._sumS += s * dt
			self._sumR += r * dt
			self._measSecs += dt
		end
		if s > self._peakS then
			self._peakS = s
		end
		if r > self._peakR then
			self._peakR = r
		end
	end)
	return self :: NetMeter
end

function NetMeterMT.MarkMeasureEnd(self: NetMeter)
	self._measuring = false
end

-- Return the integrated send and receive rates and elapsed seconds. Only continuous
-- streams exclude Drain.
local function areas(self: NetMeter): (number, number, number)
	if self._measureOnly then
		return self._sumS, self._sumR, self._measSecs
	end
	return self._areaS, self._areaR, self._secs
end

function NetMeterMT.Stop(self: NetMeter): { [string]: any }
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
	local b = self._base
	local measSecs = math.max(self._measSecs, 1e-6)
	local areaS, areaR, areaSecs = areas(self)
	return {
		SendKBps = round(self._sumS / measSecs - b.Send, 3),
		RecvKBps = round(self._sumR / measSecs - b.Recv, 3),
		SendKB = round(areaS - b.Send * areaSecs, 3),
		RecvKB = round(areaR - b.Recv * areaSecs, 3),
		MeasureOnly = if self._measureOnly then true else nil,
		PeakSendKBps = round(self._peakS, 3),
		PeakRecvKBps = round(self._peakR, 3),
		BaseSendKBps = round(b.Send, 3),
		BaseRecvKBps = round(b.Recv, 3),
		BaseSendSd = round(b.SendSd, 3),
		BaseRecvSd = round(b.RecvSd, 3),
		BaseSeconds = round(b.Seconds, 3),
		Seconds = round(self._secs, 3),
		MeasureSeconds = round(self._measSecs, 3),
	}
end

-- Give the idle windows on either side of the pair equal weight to account for drift.
local function idleSd(a: number, b: number, sa: number, sb: number): number
	return math.max(math.sqrt((sa * sa + sb * sb) / 2), math.abs(a - b) / 2)
end

--- Require half a second of Quiet or half the configured duration if shorter.
function Measure.QuietMin(configured: number): number
	return math.min(0.5, configured / 2)
end

--- A few Quiet frames would weigh as much as the entire Baseline. Record a short Quiet
--- window but use Baseline alone and mark NetIdleFallback.
function NetMeterMT.Idle(self: NetMeter, record: { [string]: any }, quiet: Baseline, minSeconds: number?)
	if not (quiet.Seconds > 0) then
		return
	end
	record.QuietSendKBps = round(quiet.Send, 3)
	record.QuietRecvKBps = round(quiet.Recv, 3)
	record.QuietSendSd = round(quiet.SendSd, 3)
	record.QuietRecvSd = round(quiet.RecvSd, 3)
	record.QuietSeconds = round(quiet.Seconds, 3)
	local b = self._base
	if not (b.Seconds > 0) or quiet.Seconds < (minSeconds or 0) then
		return
	end
	local idleS, idleR = (b.Send + quiet.Send) / 2, (b.Recv + quiet.Recv) / 2
	local measSecs = math.max(self._measSecs, 1e-6)
	record.SendKBps = round(self._sumS / measSecs - idleS, 3)
	record.RecvKBps = round(self._sumR / measSecs - idleR, 3)
	local areaS, areaR, areaSecs = areas(self)
	record.SendKB = round(areaS - idleS * areaSecs, 3)
	record.RecvKB = round(areaR - idleR * areaSecs, 3)
	record.IdleSendKBps = round(idleS, 3)
	record.IdleRecvKBps = round(idleR, 3)
	record.IdleSendSd = round(idleSd(b.Send, quiet.Send, b.SendSd, quiet.SendSd), 3)
	record.IdleRecvSd = round(idleSd(b.Recv, quiet.Recv, b.RecvSd, quiet.RecvSd), 3)
end

--- Deliveries with a literal zero receive reading indicate an unavailable meter.
function Measure.CheckReceive(net, received: number)
	if net.PeakRecvKBps > 0 or net.BaseRecvKBps > 0 then
		net.RecvAvailable = true
	elseif received > 0 then
		net.RecvAvailable = false
	end
end

export type MemorySnapshot = { LuaKB: number, TotalMB: number?, LuaHeapMB: number? }

-- Live clients cannot enable Stats memory tracking. Skip those calls when disabled to
-- avoid a warning on every sample. gcinfo still works.
local function memoryTracking(): boolean
	local ok, enabled = pcall(function(): boolean
		return Stats.MemoryTrackingEnabled
	end)
	return ok and enabled == true
end

function Measure.Memory(): MemorySnapshot
	local total, heap = nil, nil
	if memoryTracking() then
		pcall(function()
			total = Stats:GetTotalMemoryUsageMb()
		end)
		pcall(function()
			heap = Stats:GetMemoryUsageMbForTag(Enum.DeveloperMemoryTag.LuaHeap)
		end)
	end
	return { LuaKB = gcinfo(), TotalMB = total, LuaHeapMB = heap }
end

function Measure.MemoryDelta(a: MemorySnapshot, b: MemorySnapshot, peakLuaKB: number?): { [string]: number }
	return {
		LuaKBDelta = round(b.LuaKB - a.LuaKB, 1),
		LuaKBPeak = round(peakLuaKB or math.max(a.LuaKB, b.LuaKB), 1),
		TotalMBDelta = if a.TotalMB and b.TotalMB then round(b.TotalMB - a.TotalMB, 2) else nil,
		LuaHeapMBDelta = if a.LuaHeapMB and b.LuaHeapMB then round(b.LuaHeapMB - a.LuaHeapMB, 2) else nil,
		LuaKBEnd = round(b.LuaKB, 1),
	}
end

function Measure.Counters(adapter: any): { [string]: number }?
	local read = if type(adapter) == "table" then adapter.Frames else nil
	if type(read) ~= "function" then
		return nil
	end
	local ok, value = pcall(read)
	return if ok and type(value) == "table" then value else nil
end

function Measure.LibClock(adapter: any): { [string]: number }?
	local read = if type(adapter) == "table" then adapter.Clock else nil
	if type(read) ~= "function" then
		return nil
	end
	local ok, value = pcall(read)
	if not ok or type(value) ~= "table" then
		return nil
	end
	local out = {}
	for key, v in value do
		if type(key) == "string" and type(v) == "number" and v == v and math.abs(v) < math.huge then
			out[key] = round(v, 2)
		end
	end
	return if next(out) ~= nil then out else nil
end

function Measure.ClockFresh(window: number, loadedFirst: boolean): true?
	return if window == 1 and not loadedFirst then true else nil
end

function Measure.LibClockRow(row: { [string]: any }, server: any, clients: { any })
	local clock = server.LibClock
	if type(clock) == "table" then
		row.SrvLibClockWindow = clock.Window
		row.SrvLibFlushP50Us = if clock.Fresh then clock.FlushP50Us else nil
	end
	local sum, fresh, clocked = 0, 0, 0
	for _, c in clients do
		if type(c.LibClock) == "table" then
			clocked += 1
			row.CliLibClockWindow = math.max(row.CliLibClockWindow or 0, c.LibClock.Window or 0)
			if c.LibClock.Fresh and type(c.LibClock.FlushP50Us) == "number" then
				sum += c.LibClock.FlushP50Us
				fresh += 1
			end
		end
	end
	row.CliLibFlushP50Us = if fresh > 0 and fresh == clocked then round(sum / fresh, 2) else nil
end

--- Return each counter's increase per second or nil without both readings.
function Measure.CounterRates(
	a: { [string]: number }?,
	b: { [string]: number }?,
	seconds: number
): { [string]: number }?
	if type(a) ~= "table" or type(b) ~= "table" or seconds <= 0 then
		return nil
	end
	local out = {}
	for key, after in b do
		local before = a[key]
		if type(after) == "number" and type(before) == "number" then
			out[key] = round((after - before) / seconds, 2)
		end
	end
	return out
end

-- Sample gcinfo every Heartbeat to track peak memory.
export type PeakTracker = { Stop: (self: PeakTracker) -> number, _conn: RBXScriptConnection?, _peak: number }
local PeakMT = {}
PeakMT.__index = PeakMT
function Measure.StartPeak(): PeakTracker
	local self = setmetatable({ _conn = nil :: RBXScriptConnection?, _peak = gcinfo() }, PeakMT) :: any
	self._conn = RunService.Heartbeat:Connect(function()
		local kb = gcinfo()
		if kb > self._peak then
			self._peak = kb
		end
	end)
	return self :: PeakTracker
end
function PeakMT.Stop(self: PeakTracker): number
	if self._conn then
		self._conn:Disconnect()
		self._conn = nil
	end
	return self._peak
end

-- The flush noise estimate needs the sum of squared call times. Without Sq the calls
-- count as having no spread.
export type Cpu = { Calls: number, Total: number, Max: number, Sq: number? }

function Measure.NewCpu(): Cpu
	return { Calls = 0, Total = 0, Max = 0, Sq = 0 }
end

function Measure.AddCpu(cpu: Cpu, seconds: number)
	cpu.Calls += 1
	cpu.Total += seconds
	cpu.Sq = (cpu.Sq or 0) + seconds * seconds
	if seconds > cpu.Max then
		cpu.Max = seconds
	end
end

function Measure.CpuReport(cpu: Cpu, windowSeconds: number?): { [string]: number }
	local us = cpu.Total * 1e6
	return {
		Calls = cpu.Calls,
		TotalMs = round(cpu.Total * 1000, 3),
		AvgUs = if cpu.Calls > 0 then round(us / cpu.Calls, 3) else 0,
		MaxUs = round(cpu.Max * 1e6, 1),
		MsPerSecond = if windowSeconds and windowSeconds > 0 then round(cpu.Total * 1000 / windowSeconds, 3) else 0,
	}
end

-- Engine counters -------------------------------------------------------------

-- Probe numeric Stats properties once before the first server pair or the client's
-- Hello.
local STATS_PROPERTIES = {
	"ContactsCount",
	"DataReceiveKbps",
	"DataSendKbps",
	"FrameTime",
	"HeartbeatTime",
	"InstanceCount",
	"MovingPrimitivesCount",
	"PhysicsReceiveKbps",
	"PhysicsSendKbps",
	"PhysicsStepTime",
	"PrimitivesCount",
	"RenderCPUFrameTime",
	"RenderGPUFrameTime",
	"SceneDrawcallCount",
	"SceneTriangleCount",
	"ShadowsDrawcallCount",
	"ShadowsTriangleCount",
	"UI2DDrawcallCount",
	"UI2DTriangleCount",
	"UI3DDrawcallCount",
	"UI3DTriangleCount",
}
local CPU_PROPERTIES = { "HeartbeatTime", "FrameTime", "PhysicsStepTime", "RenderCPUFrameTime" }
local SAMPLED_ALWAYS = { HeartbeatTime = true, FrameTime = true }
-- Match CPU work by path under Stats and exclude GPU readings.
local CPU_ITEM_WORDS = { "cpu", "time", "job", "step", "thread", "heartbeat", "frame" }
local ITEM_WALK_LIMIT = 400
local ITEM_DEPTH = 5
local ITEM_RECORD_LIMIT = 80
local ITEM_SAMPLE_LIMIT = 12 -- CPU-relevant items sampled every frame

-- Compare idle frames with BURN_MS of work in Heartbeat, PostSimulation and a thread
-- deferred from Heartbeat as Signet and Packet defer their flush.
local BURN_MS = 2
local PHASE_FRAMES = 20
local PHASE_SKIP = 3
local PHASES = { "Idle", "Heartbeat", "PostSimulation", "Deferred" }

local function burn(): number
	local stop = os.clock() + BURN_MS / 1000
	local spins = 0
	while os.clock() < stop do
		spins += 1
	end
	return spins
end

local function median(xs: { number }): number?
	if #xs == 0 then
		return nil
	end
	local s = table.clone(xs)
	table.sort(s)
	local n = #s
	return if n % 2 == 1 then s[(n + 1) // 2] else (s[n // 2] + s[n // 2 + 1]) / 2
end

-- Remove the source and line prefix and keep at most 120 characters.
local function short(text: any): string
	local s = string.gsub(tostring(text), "^.-:%d+: ", "")
	return if #s > 120 then string.sub(s, 1, 117) .. "..." else s
end

local function coverage(): { [string]: any }?
	if readStat("HeartbeatTime") == nil then
		return nil
	end
	local samples: { { number } } = { {}, {}, {}, {} }
	local phase, frame = 1, 0
	local hb = RunService.Heartbeat:Connect(function()
		local name = PHASES[phase]
		if name == nil then
			return
		end
		frame += 1
		if frame > PHASE_SKIP then
			local v = readStat("HeartbeatTime")
			if v then
				table.insert(samples[phase], v * 1000)
			end
		end
		if name == "Heartbeat" then
			burn()
		elseif name == "Deferred" then
			task.defer(burn)
		end
		if frame >= PHASE_SKIP + PHASE_FRAMES then
			phase += 1
			frame = 0
		end
	end)
	local ps = RunService.PostSimulation:Connect(function()
		if PHASES[phase] == "PostSimulation" then
			burn()
		end
	end)
	local started = os.clock()
	while PHASES[phase] ~= nil and os.clock() - started < 10 do
		task.wait()
	end
	hb:Disconnect()
	ps:Disconnect()
	local idle = median(samples[1])
	if idle == nil then
		return nil
	end
	local out: { [string]: any } = { BurnMs = BURN_MS, IdleMs = round(idle, 3) }
	for i = 2, #PHASES do
		local m = median(samples[i])
		out[PHASES[i]] = if m
			then { DeltaMs = round(m - idle, 3), Covered = m - idle >= BURN_MS / 2 }
			else { Covered = nil }
	end
	return out
end

--- Record the realm and test coverage on the frame signal chosen for its tick.
function Measure.ProbeStats(side: string, tickSignal: string): ({ [string]: any }, { StatSource })
	local probe: { [string]: any } = { Side = side, TickSignal = tickSignal }
	local properties, unreadable = {}, {}
	for _, name in STATS_PROPERTIES do
		local ok, v = pcall(getProperty, name)
		if ok and type(v) == "number" then
			properties[name] = v
		else
			unreadable[name] = short(if ok then `not a number ({typeof(v)})` else v)
		end
	end
	probe.Properties = properties
	probe.Unreadable = if next(unreadable) then unreadable else nil
	local sources: { StatSource } = {}
	local cpu = {}
	for _, name in CPU_PROPERTIES do
		if properties[name] ~= nil then
			table.insert(cpu, name)
			if not SAMPLED_ALWAYS[name] then
				table.insert(sources, { Name = name, Property = name, Scale = 1000 })
			end
		end
	end

	local items, errors = {}, {}
	local seen, statsItems, readable = 0, 0, 0
	local cpuItems = {}
	local function walk(inst: Instance, path: string, depth: number)
		if depth > ITEM_DEPTH then
			return
		end
		local okChildren, children = pcall(inst.GetChildren, inst)
		if not okChildren then
			return
		end
		for _, child in children do
			if seen >= ITEM_WALK_LIMIT then
				return
			end
			seen += 1
			local p = if path == "" then child.Name else path .. "/" .. child.Name
			local okIsA, isItem = pcall(child.IsA, child, "StatsItem")
			if okIsA and isItem then
				statsItems += 1
				local ok, v = pcall(getItemValue, child)
				if ok and type(v) == "number" then
					readable += 1
					if #items < ITEM_RECORD_LIMIT then
						table.insert(items, { Path = p, Class = child.ClassName, Value = v })
					end
					local lower = string.lower(p)
					local relevant = false
					for _, word in CPU_ITEM_WORDS do
						if string.find(lower, word, 1, true) then
							relevant = true
							break
						end
					end
					if relevant and not string.find(lower, "gpu", 1, true) then
						table.insert(cpuItems, { Path = p, Item = child })
					end
				else
					local why = short(if ok then `not a number ({typeof(v)})` else v)
					errors[why] = (errors[why] or 0) + 1
				end
			end
			walk(child, p, depth + 1)
		end
	end
	walk(Stats, "", 1)
	table.sort(cpuItems, function(a, b)
		return a.Path < b.Path
	end)
	for i, entry in cpuItems do
		if i > ITEM_SAMPLE_LIMIT then
			break
		end
		table.insert(sources, { Name = entry.Path, Item = entry.Item, Scale = 1 })
		table.insert(cpu, entry.Path)
	end
	probe.Descendants = seen
	probe.ItemsSeen = statsItems
	probe.ItemsReadable = readable
	probe.Items = if #items > 0 then items else nil
	probe.ItemErrors = if next(errors) then errors else nil
	probe.CpuSources = cpu

	-- Use the client's frame rate cap when the LocalScript can read it.
	if RunService:IsClient() then
		pcall(function()
			-- selene: allow(undefined_variable) -- Roblox global; not in the pinned lint standard
			local settings = (UserSettings() :: any):GetService("UserGameSettings")
			local cap = settings.FramerateCap
			if type(cap) == "number" then
				probe.FramerateCap = cap
			end
		end)
	end

	probe.HeartbeatCovers = coverage()
	return probe, sources
end

export type Covers = { Tick: boolean?, Other: boolean?, Deferred: boolean? }

function Measure.Covers(probe: { [string]: any }?, tickSignal: string?): Covers
	local c = probe and probe.HeartbeatCovers
	if type(c) ~= "table" then
		return {}
	end
	local signal = tickSignal or "Heartbeat"
	local function covered(name: string): boolean?
		local entry = c[name]
		return if type(entry) == "table" then entry.Covered else nil
	end
	return {
		Tick = covered(signal),
		Other = covered(if signal == "Heartbeat" then "PostSimulation" else "Heartbeat"),
		Deferred = covered("Deferred"),
	}
end

-- Listener timing -------------------------------------------------------------

-- Track frame callbacks and their deferred work separately so listener time can be
-- assigned to the span that contains it.
export type Step = { Phase: string?, Timing: boolean, Nested: number }
export type HandlerIn = { Tick: Cpu, TickDeferred: Cpu, Other: Cpu, OtherDeferred: Cpu }

function Measure.NewHandlerIn(): HandlerIn
	return {
		Tick = Measure.NewCpu(),
		TickDeferred = Measure.NewCpu(),
		Other = Measure.NewCpu(),
		OtherDeferred = Measure.NewCpu(),
	}
end

--- Return the tracker and its begin function. Pass "Tick" at tick entry and "Other"
--- from FrameOrder's other callback.
function Measure.NewStep(): (Step, (part: string) -> ())
	local step: Step = { Phase = nil, Timing = false, Nested = 0 }
	local markers: { [string]: () -> () } = {}
	for _, name in { "Tick", "Other" } do
		local deferredName = name .. "Deferred"
		local armed = false
		-- Alternate threads so each can yield after one step without deferring itself.
		local last = coroutine.create(function()
			while true do
				if step.Phase == deferredName then
					step.Phase = nil
				end
				armed = false
				coroutine.yield()
			end
		end)
		local first = coroutine.create(function()
			while true do
				if step.Phase == name then
					step.Phase = deferredName
				end
				task.defer(last)
				coroutine.yield()
			end
		end)
		markers[name] = function()
			step.Phase = name
			if not armed then
				armed = true
				task.defer(first)
			end
		end
	end
	return step, function(part: string)
		markers[part]()
	end
end

function Measure.AddListener(total: Cpu, parts: HandlerIn, step: Step, handler: number?, whole: number)
	if handler then
		Measure.AddCpu(total, handler)
	end
	local where = Recv.Totals
	if step.Timing then
		step.Nested += whole
		where.InTimed += 1
		return
	end
	local phase = step.Phase
	if Recv.Open and not Recv.InFrame then
		Recv.Taken += whole * 1000
		where.InRecv += 1
	elseif phase then
		Measure.AddCpu((parts :: any)[phase], whole)
		Span.Taken += whole * 1000
		Span.Bracket -= whole * 1000
		where.InFrame += 1
	elseif Span.Started and not Span.Closed then
		where.InFrame += 1
	else
		where.Outside += 1
	end
end

-- Frame spans -----------------------------------------------------------------

-- Time from simulation start through deferred post-simulation work because the engine's
-- Heartbeat counter alone cannot account for all script CPU.
local SPAN_OPEN = { "PreSimulation", "Stepped" }
local SPAN_CLOSE = { "PostSimulation", "Heartbeat" }
local SPAN_CLOSE_DEPTH = 3

local SpanWatch: ((frame: number, ms: number) -> ())? = nil

-- Finish the preceding frame and open the next. Heartbeat sets noStep when simulation
-- skips a frame.
local function openFrame(noStep: boolean)
	local now = os.clock()
	local frame = Span.Frame
	if frame > 0 then
		local ms = (Span.CloseAt - Span.OpenAt) * 1000
		local taken, flush, prevNoStep, recv, bracket = Span.Taken, Span.Flush, Span.NoStep, Span.Recv, Span.Bracket
		for _, sink in Span.Sinks do
			if frame >= sink._spanFrom then
				addSpan(sink, frame, ms, taken, flush, prevNoStep, recv, bracket)
			end
		end
		local calib = Span.Calib
		if calib then
			calib.Spans[frame] = ms
			calib.Brackets[frame] = bracket
		end
		local watch = SpanWatch
		if watch then
			watch(frame, ms)
		end
	end
	Span.Taken, Span.Flush, Span.Recv, Span.Bracket = 0, 0, 0, 0
	Span.Frame = frame + 1
	Span.OpenAt = now
	Span.Closed = false
	Span.NoStep = noStep
end

-- The first of PreSimulation and Stepped opens a frame with a simulation step.
local function spanOpen()
	Span.StepSeen = true
	if Span.Closed then
		openFrame(false)
	end
end

-- The last deferred link reads the clock after the signal's handlers and their deferred
-- work have run.
local function closeChain(): () -> ()
	local armed = false
	local chain: { thread } = {}
	chain[SPAN_CLOSE_DEPTH] = coroutine.create(function()
		while true do
			Span.CloseAt = os.clock()
			Span.Closed = true
			armed = false
			coroutine.yield()
		end
	end)
	for depth = SPAN_CLOSE_DEPTH - 1, 1, -1 do
		local after = chain[depth + 1]
		chain[depth] = coroutine.create(function()
			while true do
				task.defer(after)
				coroutine.yield()
			end
		end)
	end
	local first = chain[1]
	return function()
		if not armed then
			armed = true
			task.defer(first)
		end
	end
end

-- Connect both signals at startup to keep the close callbacks in place.
local function closeHooks(): { [string]: (...any) -> () }
	local armPost, armBeat = closeChain(), closeChain()
	local on = Span.ChainOn
	return {
		PostSimulation = function()
			if on.PostSimulation then
				armPost()
			end
		end,
		Heartbeat = function()
			if not Span.StepSeen then
				if Span.Closed then
					openFrame(true)
				end
				armBeat()
			elseif on.Heartbeat then
				armBeat()
			end
			Span.StepSeen = false
		end,
	}
end

local function connectSpan()
	local conns = {}
	for _, name in SPAN_OPEN do
		table.insert(conns, ((RunService :: any)[name] :: RBXScriptSignal):Connect(spanOpen))
	end
	for _, name in SPAN_CLOSE do
		table.insert(conns, ((RunService :: any)[name] :: RBXScriptSignal):Connect(Span.Hooks[name]))
	end
	Span.Conns = conns
end

--- Start the span once while loading the harness, before requiring any library.
function Measure.StartSpan()
	if Span.Started then
		return
	end
	Span.Started = true
	Span.Hooks = closeHooks()
	connectSpan()
end

--- A frame without a simulation step closes from Heartbeat in every case.
function Measure.SpanOrder(newestFirst: boolean?, postSimulationFirst: boolean?)
	Span.NewestFirst = newestFirst
	Span.ChainOn.PostSimulation = postSimulationFirst ~= true
	Span.ChainOn.Heartbeat = postSimulationFirst ~= false
end

function Measure.SpanRebind()
	if not Span.Started or Span.NewestFirst == false then
		return
	end
	for _, conn in Span.Conns do
		conn:Disconnect()
	end
	connectSpan()
end

--- Count every frame opened so far, including those without a simulation step.
function Measure.SpanFrame(): number
	return Span.Frame
end

function Measure.SpanWatch(watch: ((frame: number, ms: number) -> ())?)
	SpanWatch = watch
end

--- The summary removes the exact tick cost. Form blocks from the remaining span and use
--- the same frame groups for the flush standard error.
function Measure.SpanTick(seconds: number, flush: number?)
	Span.Taken += seconds * 1000
	if flush then
		Span.Flush += flush * 1000
	end
end

-- Still uses locals and a reusable buffer without allocating. Each Alloc call creates
-- four small tables and one 2,048-byte buffer.
local DRIFT_CALLS = 60
local DRIFT_SECONDS = 1
local DriftBuffer = buffer.create(256)

export type Drift = { Still: Cpu, Alloc: Cpu, HeapStartKB: number, HeapEndKB: number?, Until: number }

function Measure.NewDrift(): Drift
	return {
		Still = Measure.NewCpu(),
		Alloc = Measure.NewCpu(),
		HeapStartKB = gcinfo(),
		Until = os.clock() + DRIFT_SECONDS,
	}
end

--- Run both workloads once per step until the call or time limit is reached.
function Measure.DriftWork(d: Drift)
	if d.Still.Calls >= DRIFT_CALLS or os.clock() >= d.Until then
		d.HeapEndKB = d.HeapEndKB or gcinfo()
		return
	end
	local t0 = os.clock()
	local x = d.Still.Calls + 1
	for i = 0, 63 do
		x = (x * 1664525 + 1013904223) % 4294967296
		buffer.writeu32(DriftBuffer, i * 4, x)
	end
	local t1 = os.clock()
	local made = table.create(5)
	for i = 1, 4 do
		made[i] = { i, x }
	end
	made[5] = buffer.create(2048)
	local t2 = os.clock()
	Measure.AddCpu(d.Still, t1 - t0)
	Measure.AddCpu(d.Alloc, t2 - t1)
end

function Measure.DriftRecord(d: Drift): { [string]: any }
	return {
		HeapStartKB = round(d.HeapStartKB, 1),
		HeapEndKB = round(d.HeapEndKB or gcinfo(), 1),
		Still = Measure.CpuReport(d.Still),
		Alloc = Measure.CpuReport(d.Alloc),
	}
end

-- Time only callbacks between the active library's markers. A whole-frame measurement
-- also includes physics and every loaded library's idle callbacks.
local BRACKET_SIGNALS = { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat" }
local BRACKET_DEPTH = SPAN_CLOSE_DEPTH

-- At records the upper marker's time and Deferred records each depth of its chain. Zero
-- means unread this frame. ArmUpper and ArmLower start the two chains.
type Zone = { At: number, Deferred: { number }, ArmUpper: () -> (), ArmLower: () -> () }

local function newZone(): Zone
	local zone = { At = 0, Deferred = table.create(BRACKET_DEPTH, 0) } :: any
	local function chain(lower: boolean): () -> ()
		local armed = false
		local links: { thread } = {}
		for depth = BRACKET_DEPTH, 1, -1 do
			local after = links[depth + 1]
			links[depth] = coroutine.create(function()
				local deferred = zone.Deferred
				while true do
					if lower then
						local from = deferred[depth]
						if from > 0 then
							Span.Bracket += (os.clock() - from) * 1000
							deferred[depth] = 0
						end
					end
					if after then
						task.defer(after)
					else
						armed = false
					end
					if not lower then
						deferred[depth] = os.clock()
					end
					coroutine.yield()
				end
			end)
		end
		local first = links[1]
		return function()
			if not armed then
				armed = true
				task.defer(first)
			end
		end
	end
	zone.ArmUpper, zone.ArmLower = chain(false), chain(true)
	return zone :: Zone
end

-- Each signal has its own zone. Read Below every frame so a marker can leave the
-- middle. First marks a "*" placed on the library's first turn.
type Zones = {
	Lib: string,
	Zones: { [string]: Zone },
	Conns: { RBXScriptConnection },
	Below: Zones?,
	First: boolean?,
}

type BracketState = {
	Lib: string?,
	Markers: { Zones }, -- newest last, opened by the head
	Dead: Zones?, -- previous turn's temporary boundary
	Arounds: { Zones },
	Heads: { RBXScriptConnection },
	Tops: { RBXScriptConnection },
}
local Bracket: BracketState = { Lib = nil, Markers = {}, Arounds = {}, Heads = {}, Tops = {} }

function Measure.BracketOn(): boolean
	return Span.Started and Span.NewestFirst == true
end

function Measure.BracketLib(): string?
	return Bracket.Lib
end

local function connectOn(signal: string, fn: () -> ()): RBXScriptConnection
	return ((RunService :: any)[signal] :: RBXScriptSignal):Connect(fn)
end

local function dropMarkers()
	for _, marker in Bracket.Markers do
		for _, conn in marker.Conns do
			conn:Disconnect()
		end
	end
	table.clear(Bracket.Markers)
	Bracket.Dead = nil
end

-- Removing a marker lets its upper neighbour open the zone below it.
local function dropMarker(marker: Zones)
	for _, conn in marker.Conns do
		conn:Disconnect()
	end
	local at = table.find(Bracket.Markers, marker)
	if at then
		local above = Bracket.Markers[at + 1]
		if above then
			above.Below = marker.Below
		end
		table.remove(Bracket.Markers, at)
	end
end

-- The active library owns the top zone marked "*". DEAD separates zones without
-- charging any library.
local DEAD = "\0"
local function placeMarker(lib: string): Zones
	local marker: Zones = { Lib = lib, Zones = {}, Conns = {}, Below = Bracket.Markers[#Bracket.Markers] }
	for _, signal in BRACKET_SIGNALS do
		local zone = newZone()
		marker.Zones[signal] = zone
		table.insert(
			marker.Conns,
			connectOn(signal, function()
				local active = Bracket.Lib
				local own = marker.Lib
				if active == own or (own == "*" and active ~= nil) then
					local at = zone.At
					if at > 0 then
						Span.Bracket += (os.clock() - at) * 1000
						zone.At = 0
					end
					zone.ArmLower()
				end
				local below = marker.Below
				if below and active == below.Lib then
					local upper = below.Zones[signal]
					upper.ArmUpper()
					upper.At = os.clock()
				end
			end)
		)
	end
	table.insert(Bracket.Markers, marker)
	return marker
end

--- Repeated rounds must time the same three zones for each library. Keep its setup and
--- first-turn markers and move "*" to the top for this turn's callbacks and deferred
--- tick work. Consecutive turns of the same library keep their markers.
---
--- Removing a first turn's "*" leaves its callbacks in the first-turn zone. Otherwise
--- keep the previous "*" as an uncharged boundary for one turn so the next library
--- cannot inherit that work.
function Measure.BracketTurn(lib: string, keep: boolean?)
	if not Measure.BracketOn() then
		return
	end
	if not keep then
		Bracket.Lib = lib
		dropMarkers()
		placeMarker(lib)
		return
	end
	if Bracket.Lib == lib and #Bracket.Markers > 0 then
		return
	end
	Bracket.Lib = lib
	local dead = Bracket.Dead
	if dead then
		Bracket.Dead = nil
		dropMarker(dead)
	end
	local top = Bracket.Markers[#Bracket.Markers]
	if top and top.Lib == "*" then
		if top.First then
			dropMarker(top)
		else
			top.Lib = DEAD
			Bracket.Dead = top
		end
	end
	local placed = false
	for _, marker in Bracket.Markers do
		placed = placed or marker.Lib == lib
	end
	if not placed then
		placeMarker(lib)
	end
	placeMarker("*").First = not placed
end

--- Place Head and Top on either side of the harness callbacks so their cost can be
--- excluded.
function Measure.BracketRebind(stage: string)
	local newest = Bracket.Markers[#Bracket.Markers]
	if not (Measure.BracketOn() and newest) then
		return
	end
	local old = if stage == "Head" then Bracket.Heads else Bracket.Tops
	for _, conn in old do
		conn:Disconnect()
	end
	local conns = {}
	for _, signal in BRACKET_SIGNALS do
		local zone = newest.Zones[signal]
		if stage == "Head" then
			table.insert(
				conns,
				connectOn(signal, function()
					zone.At = os.clock()
				end)
			)
		else
			table.insert(
				conns,
				connectOn(signal, function()
					zone.At = 0
					zone.ArmUpper()
				end)
			)
		end
	end
	if stage == "Head" then
		Bracket.Heads = conns
	else
		Bracket.Tops = conns
	end
end

-- Enclose fn in a zone charged only while lib is active. Save its markers in conns.
local function around(lib: string, fn: () -> ...any, conns: { RBXScriptConnection }): (Zones, ...any)
	local zones: { [string]: Zone } = {}
	for _, signal in BRACKET_SIGNALS do
		local zone = newZone()
		zones[signal] = zone
		table.insert(
			conns,
			connectOn(signal, function()
				if Bracket.Lib ~= lib then
					return
				end
				local at = zone.At
				if at > 0 then
					Span.Bracket += (os.clock() - at) * 1000
					zone.At = 0
				end
				zone.ArmLower()
			end)
		)
	end
	local function after()
		for _, signal in BRACKET_SIGNALS do
			local zone = zones[signal]
			table.insert(
				conns,
				connectOn(signal, function()
					if Bracket.Lib ~= lib then
						return
					end
					zone.ArmUpper()
					zone.At = os.clock()
				end)
			)
		end
	end
	local results = table.pack(pcall(fn))
	after()
	if not results[1] then
		error(results[2], 0)
	end
	return { Lib = lib, Zones = zones, Conns = conns }, table.unpack(results, 2, results.n)
end

function Measure.BracketAround(lib: string, fn: () -> ...any): ...any
	local results = table.pack(around(lib, fn, {}))
	table.insert(Bracket.Arounds, results[1])
	return table.unpack(results, 2, results.n)
end

--- Return the active library between its upper and lower markers on this signal. Return
--- nil outside its zone or on a signal without markers.
function Measure.BracketOpen(signal: string): string?
	local lib = Bracket.Lib
	for _, list in { Bracket.Markers, Bracket.Arounds } do
		for _, zones in list do
			local zone = zones.Zones[signal]
			if lib and (zones.Lib == lib or zones.Lib == "*") and zone and zone.At > 0 then
				return lib
			end
		end
	end
	return nil
end

-- Remote dispatch can run between frame spans. Time its handlers in a separate batch
-- and subtract the game listeners' work.
local RECV_DEPTH = SPAN_CLOSE_DEPTH

-- The last link adds batch time to both the running totals and the frame's receive
-- span.
local function recvClose()
	local now = os.clock()
	local r = Recv
	local ms = (now - r.OpenAt) * 1000
	local harness = r.PerBatchMs + r.PerCallMs * r.Calls
	local net = ms - r.Taken - harness
	local t = r.Totals
	t.Batches += 1
	t.Calls += r.Calls
	t.RawMs += ms
	t.ListenerMs += r.Taken
	t.HarnessMs += harness
	if r.InFrame then
		t.InFrameBatches += 1
		t.InFrameMs += net
	else
		Span.Recv += net
	end
	local log = r.Log
	if log then
		table.insert(log, { ms, r.Calls, r.Burns, r.Taken })
	end
	r.Open = false
end

-- A late begin restarts the close chain so the batch includes the remaining handlers.
local recvLinks: { thread } = {}
recvLinks[RECV_DEPTH] = coroutine.create(function()
	while true do
		if Recv.Late then
			task.defer(recvLinks[1])
		else
			recvClose()
		end
		coroutine.yield()
	end
end)
for depth = RECV_DEPTH - 1, 2, -1 do
	local after = recvLinks[depth + 1]
	recvLinks[depth] = coroutine.create(function()
		while true do
			task.defer(after)
			coroutine.yield()
		end
	end)
end
recvLinks[1] = coroutine.create(function()
	while true do
		Recv.ChainRun = true
		Recv.Late = false
		task.defer(recvLinks[2])
		coroutine.yield()
	end
end)

local function recvBegin()
	local r = Recv
	if r.Open then
		r.Calls += 1
		if r.ChainRun then
			r.Late = true
		end
		return
	end
	r.Open = true
	r.Calls = 1
	r.Taken = 0
	r.Burns = 0
	r.ChainRun = false
	r.Late = false
	r.InFrame = Span.Started and not Span.Closed
	task.defer(recvLinks[1])
	r.OpenAt = os.clock()
end

local function isEventRemote(inst: Instance): boolean
	return inst:IsA("RemoteEvent") or inst:IsA("UnreliableRemoteEvent")
end

local function eventOf(remote: Instance): RBXScriptSignal?
	local ok, signal = pcall(function()
		return if RunService:IsClient() then (remote :: any).OnClientEvent else (remote :: any).OnServerEvent
	end)
	return if ok then signal else nil
end

--- RemoteFunction invocations run in separate threads. Leave them out so the S6 check
--- counts them as outside the span.
function Measure.RecvRemotes(lib: string): { Instance }
	if type(lib) ~= "string" then
		return {}
	end
	local ok, list = pcall(game.GetDescendants, game)
	if not ok then
		list = {}
		for _, name in { "ReplicatedStorage", "Workspace" } do
			local okRoot, root = pcall(game.GetService, game, name)
			if okRoot and root then
				for _, inst in root:GetDescendants() do
					table.insert(list, inst)
				end
			end
		end
	end
	local out = {}
	for _, inst in list do
		local okA, tagged = pcall(function()
			return isEventRemote(inst) and inst:GetAttribute("BenchLib") == lib
		end)
		if okA and tagged then
			table.insert(out, inst)
		end
	end
	return out
end

--- Disconnect the listeners after Quiet. Any open batch can still close on its own.
function Measure.RecvUnbind()
	for _, conn in Recv.Conns do
		conn:Disconnect()
	end
	Recv.Conns = {}
end

--- Replace the begin listeners at each window's start after the library connects its
--- own handlers.
function Measure.RecvBind(remotes: { Instance })
	local old = Recv.Conns
	Recv.Conns = {}
	for _, remote in remotes do
		local signal = eventOf(remote)
		if signal then
			table.insert(Recv.Conns, signal:Connect(recvBegin))
		end
	end
	if #old > 0 then
		task.defer(function()
			for _, conn in old do
				conn:Disconnect()
			end
		end)
	end
end

--- Subtract the calibrated harness cost per batch and per call in milliseconds.
function Measure.RecvHarness(perBatchMs: number, perCallMs: number)
	Recv.PerBatchMs = perBatchMs
	Recv.PerCallMs = perCallMs
end

--- Fit a fixed cost per batch and an additional cost per call from single-call and
--- multi-call batches on an empty remote.
function Measure.RecvHarnessFit(log: { { number } }): (number?, number?, number, number)
	local singles, slopes = {}, {}
	for _, b in log do
		if b[2] == 1 then
			table.insert(singles, b[1])
		end
	end
	local m1 = median(singles)
	if m1 == nil then
		return nil, nil, 0, 0
	end
	for _, b in log do
		if b[2] >= 2 then
			table.insert(slopes, (b[1] - m1) / (b[2] - 1))
		end
	end
	local c = median(slopes)
	if c == nil then
		return nil, nil, #singles, 0
	end
	return m1 - c, c, #singles, #slopes
end

--- For each batch with burns, subtract listener time and the fixed and per-call costs.
--- Return the median remaining milliseconds per burn or nil below minBatches.
function Measure.RecvReading(
	log: { { number } },
	perBatchMs: number,
	perCallMs: number,
	minBatches: number
): (number?, number)
	local reads = {}
	for _, b in log do
		local burns = b[3] or 0
		if burns > 0 then
			table.insert(reads, (b[1] - (b[4] or 0) - perBatchMs - perCallMs * b[2]) / burns)
		end
	end
	return if #reads >= minBatches then median(reads) else nil, #reads
end

-- Alternate a known burn with idle frames at each callback position. Subtract the
-- preceding idle frame to reduce drift.
local SPAN_BURN_MS = 2
local SPAN_REPEATS = 3
local SPAN_PAIRS = 16
local SPAN_MIN_PAIRS = 6
local SPAN_REPEAT_SECONDS = 6
local SPAN_COVER_LOW = 0.75
local SPAN_COVER_HIGH = 1.25
Measure.SPAN_PING_RATE = 30
local SPAN_POSITIONS = { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice", "Wait", "Remote" }
Measure.SPAN_POSITIONS = SPAN_POSITIONS
local SPAN_FRAME_POSITIONS = { "PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice" }

Measure.BRACKET_METHOD = "os.clock() between two markers on PreSimulation, Stepped, PostSimulation and Heartbeat: a "
	.. "marker connected at the start of the library's first turn before its setup and preflight (with several rounds, "
	.. "kept, and one more above every library's moved to the top at each turn), its zone up to the next marker, the "
	.. "top one from a head connected at the start of every window before the harness's tick, and at each of "
	.. `{BRACKET_DEPTH} depths of deferred threads between a chain a marker ahead of the tick arms and one the `
	.. "lower marker arms; per frame, without the game listener's time in the frame parts the harness tracks, over the idle "
	.. "windows' level, each window's taken at the measured window's speed (x the rest of the frame there over the rest "
	.. "in the idle window, held to 1.25 either way), with block-mean standard errors as the span's (its frames' where a "
	.. "window has under two blocks); in the total in place of the span term where the realm's calibration "
	.. `read a {SPAN_BURN_MS} ms burn at {SPAN_COVER_LOW}-{SPAN_COVER_HIGH}x through it at every frame position, `
	.. "and only where connections fire newest first"

Measure.SPAN_METHOD = `os.clock() from the first PreSimulation / Stepped callback of a frame to a thread deferred `
	.. `{SPAN_CLOSE_DEPTH} times from the first callback of the later post-simulation signal, per frame of every window `
	.. `(a frame without a simulation step: from its first Heartbeat callback to a thread deferred {SPAN_CLOSE_DEPTH} `
	.. "times from it, so the span closes in every frame); "
	.. `coverage from a {SPAN_BURN_MS} ms burn per position (paired burn / idle frames, {SPAN_REPEATS} repeats, `
	.. `covered at {SPAN_COVER_LOW}-{SPAN_COVER_HIGH}x the burn in every repeat); standard errors from {BLOCK_FRAMES}-frame `
	.. "block means of the span's residual (without the harness's tick) and of the flush, the Measure and Drain parts "
	.. "apart; the idle level is the mean of the baseline window's and the Quiet window's, its error at least half "
	.. "their gap"

local CALIBRATION_LIB = "(calibration)"
local CALIBRATION_MIDDLE = "(calibration, middle)"
local CALIBRATION_NEIGHBOURS = { "(calibration, before)", "(calibration, after)" }

local function burnFor(ms: number): number
	local stop = os.clock() + ms / 1000
	local spins = 0
	while os.clock() < stop do
		spins += 1
	end
	return spins
end

--- List required frame positions outside calibration coverage. An empty list means the
--- span is complete.
function Measure.SpanMissing(positions: { [string]: any }): { string }
	local missing = {}
	for _, position in SPAN_FRAME_POSITIONS do
		local entry = positions[position]
		if type(entry) ~= "table" or entry.Covered ~= true then
			table.insert(missing, position)
		end
	end
	return missing
end

--- List positions that miss the burn in the newest zone or the middle zone when tested.
--- An empty list means bracket coverage is complete.
function Measure.BracketMissing(positions: { [string]: any }): { string }
	local missing = {}
	for _, position in SPAN_FRAME_POSITIONS do
		local entry = positions[position]
		if type(entry) ~= "table" or entry.BracketCovered ~= true then
			table.insert(missing, position)
		elseif entry.MiddleReadingsMs ~= nil and entry.MiddleCovered ~= true then
			table.insert(missing, `{position} (middle zone)`)
		end
	end
	return missing
end

--- Use burns immediately following idle frames. Subtract the preceding span and divide
--- by the burn count. Return median milliseconds per burn or nil below SPAN_MIN_PAIRS.
function Measure.SpanReading(
	spans: { [number]: number },
	burns: { [number]: number },
	first: number,
	last: number
): (number?, number, number?)
	local diffs, idle = {}, {}
	for f = first + 1, last do
		local b, s = burns[f] or 0, spans[f]
		if s == nil then
			continue
		end
		if b == 0 then
			table.insert(idle, s)
		elseif (burns[f - 1] or 0) == 0 and spans[f - 1] ~= nil then
			table.insert(diffs, (s - spans[f - 1]) / b)
		end
	end
	local reading = if #diffs >= SPAN_MIN_PAIRS then median(diffs) else nil
	return reading, #diffs, median(idle)
end

function Measure.SpanCovered(readings: { number | false }, burnMs: number?): boolean?
	local burnAmount = burnMs or SPAN_BURN_MS
	local known = #readings >= SPAN_REPEATS
	for _, r in readings do
		if r == false then
			known = false
		elseif r < burnAmount * SPAN_COVER_LOW or r > burnAmount * SPAN_COVER_HIGH then
			return false
		end
	end
	return if known then true else nil
end

local function calibrateOne(position: string, middle: boolean?): { [string]: any }
	local calib = { Spans = {}, Brackets = {}, Burns = {}, Position = position, Active = false, Done = false }
	local first = Span.Frame
	local function isBurn(frame: number): boolean
		return frame > first and (frame - first) % 2 == 1
	end
	local function burnAt(frame: number)
		burnFor(SPAN_BURN_MS)
		calib.Burns[frame] = (calib.Burns[frame] or 0) + 1
	end
	local function neighbourAt(_frame: number)
		burnFor(SPAN_BURN_MS)
	end
	local conns: { RBXScriptConnection } = {}
	local function onSignal(signal: string, defers: number, burnOne: (number) -> ())
		table.insert(
			conns,
			((RunService :: any)[signal] :: RBXScriptSignal):Connect(function()
				local frame = Span.Frame
				if not (calib.Active and isBurn(frame)) then
					return
				end
				if defers == 0 then
					burnOne(frame)
				elseif defers == 1 then
					task.defer(burnOne, frame)
				else
					task.defer(function()
						task.defer(burnOne, frame)
					end)
				end
			end)
		)
	end
	local function atPosition(burnOne: (number) -> ())
		if position == "PreSimulation" or position == "PostSimulation" or position == "Heartbeat" then
			onSignal(position, 0, burnOne)
		elseif position == "Deferred" then
			onSignal("Heartbeat", 1, burnOne)
		elseif position == "DeferredTwice" then
			onSignal("Heartbeat", 2, burnOne)
		end
	end
	if middle then
		-- Reproduce LoadAll setup with three zones followed by a turn marker.
		around(CALIBRATION_NEIGHBOURS[1], function()
			atPosition(neighbourAt)
		end, conns)
		around(CALIBRATION_MIDDLE, function()
			atPosition(burnAt)
		end, conns)
		around(CALIBRATION_NEIGHBOURS[2], function()
			atPosition(neighbourAt)
		end, conns)
		Measure.BracketTurn(CALIBRATION_MIDDLE)
	else
		Measure.BracketTurn(CALIBRATION_LIB)
		atPosition(burnAt)
	end
	if position == "Wait" then
		task.spawn(function()
			while not calib.Done do
				task.wait()
				local frame = Span.Frame
				if calib.Active and isBurn(frame) then
					burnAt(frame)
				end
			end
		end)
	end
	Measure.BracketRebind("Head")
	Measure.SpanRebind()
	Measure.BracketRebind("Top")
	first = Span.Frame
	Span.Calib = calib
	calib.Active = true
	local started = os.clock()
	local target = first + 2 * SPAN_PAIRS
	while os.clock() - started < SPAN_REPEAT_SECONDS do
		if position == "Remote" then
			local _, pairs = Measure.SpanReading(calib.Spans, calib.Burns, first, Span.Frame - 1)
			if pairs >= SPAN_PAIRS then
				break
			end
		elseif Span.Frame > target then
			break
		end
		task.wait()
	end
	calib.Active = false
	calib.Done = true
	Span.Calib = nil
	for _, conn in conns do
		conn:Disconnect()
	end
	dropMarkers()
	local reading, pairs, idle = Measure.SpanReading(calib.Spans, calib.Burns, first, Span.Frame - 1)
	local bracket = if Measure.BracketOn()
		then (Measure.SpanReading(calib.Brackets, calib.Burns, first, Span.Frame - 1))
		else nil
	return { ReadingMs = reading, Pairs = pairs, IdleMs = idle, BracketMs = bracket }
end

function Measure.SpanRemoteBurn()
	local calib = Span.Calib
	if calib and calib.Active and calib.Position == "Remote" then
		local frame = Span.Frame
		burnFor(SPAN_BURN_MS)
		calib.Burns[frame] = (calib.Burns[frame] or 0) + 1
		if Recv.Open then
			Recv.Burns += 1
		end
	end
end

Measure.RECV_BURSTS = { 1, 8 }

--- Ping from Heartbeat at roughly rate Hz for the other realm's Remote probe. Cycle
--- through burst sizes when supplied. Call the returned function to stop.
function Measure.StartPinger(fire: () -> (), rate: number, bursts: { number }?): () -> ()
	local period = 1 / rate
	local nextAt = os.clock()
	local k = 0
	local conn = RunService.Heartbeat:Connect(function()
		local now = os.clock()
		if now >= nextAt then
			local n = if bursts and #bursts > 0 then bursts[k % #bursts + 1] else 1
			k += 1
			for _ = 1, n do
				fire()
			end
			nextAt += period
			if nextAt < now then
				nextAt = now + period
			end
		end
	end)
	return function()
		conn:Disconnect()
	end
end

-- The receive probe checks listener order before fitting harness overhead. Its known
-- burn checks how much handler time the batch captures.
local RECV_ORDER_SECONDS = 0.5
local RECV_REPEATS = 3
local RECV_REPEAT_SECONDS = 2
-- Keep the listener connected while outstanding pings arrive.
local RECV_SETTLE_SECONDS = 0.5
local RECV_MIN_BATCHES = SPAN_MIN_PAIRS

Measure.RECV_METHOD = "os.clock() from the first begin listener of a receive batch (connected newest on every remote the "
	.. `library owns, at the start of every window) to a thread deferred {RECV_DEPTH} times from it, run again after a `
	.. "late event; minus the game listener's time inside the batch and the harness's own cost per batch and per call "
	.. "(fitted on the RecvProbe remote from bursts of "
	.. table.concat(Measure.RECV_BURSTS, " and ")
	.. " pings); per frame, over the idle windows' level, with block-mean standard errors as the span's; shown beside "
	.. "the span CPU total, never in it and never ranked (the engine's own decode of the arguments is outside it and "
	.. "differs by library); complete only where the realm's receive calibration was (newest first, harness fitted, the "
	.. `Remote position's burn read at {SPAN_COVER_LOW}-{SPAN_COVER_HIGH}x in every repeat) and no game delivery ran `
	.. "outside every term"

local function waitSeconds(seconds: number)
	local started = os.clock()
	while os.clock() - started < seconds do
		task.wait()
	end
end

local function calibrateRecv(probe: Instance, ping: (on: boolean, probe: boolean?) -> ()): { [string]: any }
	local out: { [string]: any } = { Bursts = Measure.RECV_BURSTS }
	local signal = eventOf(probe)
	if signal == nil then
		out.Why = "the probe remote has no event on this realm"
		return out
	end
	local seenOpen, seenClosed = 0, 0
	local older = signal:Connect(function()
		if Recv.Open then
			seenOpen += 1
		else
			seenClosed += 1
		end
	end)
	Measure.RecvBind({ probe })
	ping(true, true)
	waitSeconds(RECV_ORDER_SECONDS)
	older:Disconnect()
	RunService.Heartbeat:Wait()
	out.OrderEvents = seenOpen + seenClosed
	out.NewestFirst = if seenOpen + seenClosed > 0 then seenClosed == 0 else nil
	local perBatch, perCall, repeats = {}, {}, {}
	for _ = 1, RECV_REPEATS do
		local log = {}
		Recv.Log = log
		waitSeconds(RECV_REPEAT_SECONDS)
		Recv.Log = nil
		local a, c, singles, multis = Measure.RecvHarnessFit(log)
		table.insert(repeats, {
			PerBatchUs = if a then round(a * 1000, 2) else false,
			PerCallUs = if c then round(c * 1000, 2) else false,
			Singles = singles,
			Multis = multis,
		})
		if a and c then
			table.insert(perBatch, a)
			table.insert(perCall, c)
		end
	end
	ping(false, true)
	waitSeconds(RECV_SETTLE_SECONDS)
	Measure.RecvUnbind()
	out.HarnessRepeats = repeats
	if #perCall == RECV_REPEATS then
		local a, c = median(perBatch) :: number, median(perCall) :: number
		Measure.RecvHarness(a, c)
		out.PerBatchUs = round(a * 1000, 2)
		out.PerCallUs = round(c * 1000, 2)
	end
	return out
end

function Measure.RecvVerdict(recv: { [string]: any }): (boolean, string?)
	local why = {}
	if recv.NewestFirst ~= true then
		table.insert(
			why,
			if recv.NewestFirst == false
				then "remote-event connections fire oldest first: the begin listener cannot run first"
				else "the order of remote-event connections is not known"
		)
	end
	if recv.PerCallUs == nil then
		table.insert(why, "the harness's own cost could not be fitted")
	end
	if recv.Covered ~= true then
		table.insert(
			why,
			if recv.Covered == false
				then "the receive span missed the Remote position's burn"
				else "the Remote position's burn was not read through it"
		)
	end
	if recv.Why then
		table.insert(why, 1, recv.Why)
	end
	return #why == 0, if #why > 0 then table.concat(why, "; ") else nil
end

function Measure.CalibrateSpan(opts: {
	Side: string,
	TickSignal: string?,
	Ping: ((on: boolean, probe: boolean?) -> ())?,
	RecvProbe: Instance?,
	Control: Instance?,
	Middle: boolean?,
}): {
	[string]: any,
}
	local out: { [string]: any } = {
		Side = opts.Side,
		TickSignal = opts.TickSignal,
		BurnMs = SPAN_BURN_MS,
		Repeats = SPAN_REPEATS,
		Pairs = SPAN_PAIRS,
		Band = { SPAN_COVER_LOW, SPAN_COVER_HIGH },
		CloseDepth = SPAN_CLOSE_DEPTH,
		BlockFrames = BLOCK_FRAMES,
	}
	if not Span.Started then
		out.Error = "the frame span is not running (Measure.StartSpan)"
		return out
	end
	local started = os.clock()
	local positions, idle = {}, {}
	local ping = opts.Ping
	local bracketOn = Measure.BracketOn()
	local recv: { [string]: any }? = nil
	local recvReadings: { number | false }, recvRounded, recvBatches = {}, {}, {}
	for _, position in SPAN_POSITIONS do
		if position == "Remote" then
			if ping == nil then
				positions[position] = { Why = "no other realm pings this one" }
				continue
			end
			if opts.RecvProbe then
				local okRecv, got = pcall(calibrateRecv, opts.RecvProbe, ping)
				recv = if okRecv then got else { Why = short(got) }
				Measure.RecvUnbind()
				Recv.Log = nil
			end
			if recv and opts.Control then
				Measure.RecvBind({ opts.Control })
			end
			ping(true)
		end
		local readings: { number | false } = {}
		local rounded, pairs = {}, {}
		local bracketReadings: { number | false }, bracketRounded = {}, {}
		for _ = 1, SPAN_REPEATS do
			local log = if position == "Remote" and recv and opts.Control then {} else nil
			Recv.Log = log
			local one = calibrateOne(position)
			Recv.Log = nil
			table.insert(readings, if one.ReadingMs ~= nil then one.ReadingMs else false)
			table.insert(rounded, if one.ReadingMs ~= nil then round(one.ReadingMs, 3) else false)
			table.insert(pairs, one.Pairs)
			table.insert(bracketReadings, if one.BracketMs ~= nil then one.BracketMs else false)
			table.insert(bracketRounded, if one.BracketMs ~= nil then round(one.BracketMs, 3) else false)
			if one.IdleMs and position ~= "Remote" then
				table.insert(idle, one.IdleMs)
			end
			if log then
				local reading, n = Measure.RecvReading(log, Recv.PerBatchMs, Recv.PerCallMs, RECV_MIN_BATCHES)
				table.insert(recvReadings, if reading ~= nil then reading else false)
				table.insert(recvRounded, if reading ~= nil then round(reading, 3) else false)
				table.insert(recvBatches, n)
			end
			RunService.Heartbeat:Wait()
		end
		if position == "Remote" and ping then
			ping(false)
			Measure.RecvUnbind()
		end
		positions[position] = {
			ReadingsMs = rounded,
			PairsPerRepeat = pairs,
			Covered = Measure.SpanCovered(readings),
			BracketReadingsMs = if bracketOn then bracketRounded else nil,
			BracketCovered = if bracketOn then Measure.SpanCovered(bracketReadings) else nil,
		}
		if bracketOn and opts.Middle and table.find(SPAN_FRAME_POSITIONS, position) then
			local middleReadings: { number | false }, middleRounded = {}, {}
			for _ = 1, SPAN_REPEATS do
				local one = calibrateOne(position, true)
				table.insert(middleReadings, if one.BracketMs ~= nil then one.BracketMs else false)
				table.insert(middleRounded, if one.BracketMs ~= nil then round(one.BracketMs, 3) else false)
				RunService.Heartbeat:Wait()
			end
			positions[position].MiddleReadingsMs = middleRounded
			positions[position].MiddleCovered = Measure.SpanCovered(middleReadings)
		end
	end
	if recv then
		recv.ReadingsMs = recvRounded
		recv.BatchesPerRepeat = recvBatches
		recv.Covered = if #recvReadings > 0 then Measure.SpanCovered(recvReadings) else nil
		recv.Complete, recv.Why = Measure.RecvVerdict(recv)
		out.Recv = recv
	end
	out.Positions = positions
	out.IdleSpanMs = if #idle > 0 then round(median(idle) :: number, 3) else nil
	out.Seconds = round(os.clock() - started, 2)
	local missing = Measure.SpanMissing(positions)
	out.Complete = #missing == 0
	out.Missing = if #missing > 0 then table.concat(missing, ", ") else nil
	if bracketOn then
		local outside = Measure.BracketMissing(positions)
		out.BracketComplete = #outside == 0
		out.BracketMissing = if #outside > 0 then table.concat(outside, ", ") else nil
		out.BracketDepth = BRACKET_DEPTH
		-- Always test the newest zone. Middle also tests a library between others.
		out.BracketZones = if opts.Middle then "newest, middle" else "newest"
	else
		out.BracketComplete = false
		out.BracketWhy = if Span.NewestFirst == false
			then "connections fire oldest first: a marker connected before a library cannot run after it"
			else "the order of connections is not known"
	end
	return out
end

export type SpanCovers = {
	Pre: boolean?,
	Tick: boolean?,
	Other: boolean?,
	Deferred: boolean?,
	DeferredTwice: boolean?,
	Wait: boolean?,
	Remote: boolean?,
	Recv: boolean?,
	RecvWhy: string?,
	Bracket: boolean?,
	BracketWhy: string?,
}

function Measure.SpanCovers(probe: { [string]: any }?, tickSignal: string?): SpanCovers
	local positions = probe and probe.Positions
	if type(positions) ~= "table" then
		return {}
	end
	local function covered(name: string): boolean?
		local entry = positions[name]
		return if type(entry) == "table" then entry.Covered else nil
	end
	local signal = tickSignal or "Heartbeat"
	local recv = probe and probe.Recv
	local recvOk: boolean? = if type(recv) == "table" then recv.Complete == true else nil
	return {
		Pre = covered("PreSimulation"),
		Tick = covered(signal),
		Other = covered(if signal == "Heartbeat" then "PostSimulation" else "Heartbeat"),
		Deferred = covered("Deferred"),
		DeferredTwice = covered("DeferredTwice"),
		Wait = covered("Wait"),
		Remote = covered("Remote"),
		Recv = recvOk,
		RecvWhy = if recvOk == false then (if type(recv.Why) == "string" then recv.Why else "not complete") else nil,
		Bracket = if type((probe :: any).BracketComplete) == "boolean" then (probe :: any).BracketComplete else nil,
		BracketWhy = if (probe :: any).BracketComplete == false
			then (probe :: any).BracketWhy
				or `the bracket missed the burn at {(probe :: any).BracketMissing or "a position"}`
			else nil,
	}
end

export type Window = { Frames: { [string]: any }, Tick: Cpu?, Flush: Cpu?, Drift: { [string]: any }? }

--- Record idle window means and the raw sums behind the CPU summaries.
function Measure.WindowRecord(w: Window): { [string]: any }
	local f = w.Frames
	local sums = f.Sums
	return {
		Seconds = f.Seconds,
		Frames = f.FrameMs and f.FrameMs.N,
		FrameMs = f.FrameMs and f.FrameMs.Mean,
		FpsP50 = f.Fps and f.Fps.P50,
		FpsMean = f.Fps and f.Fps.Mean,
		SpanMs = if sums and type(sums.SpanN) == "number" and sums.SpanN > 0 then sums.SpanMs / sums.SpanN else nil,
		HeartbeatMs = f.StatsHeartbeatMs and f.StatsHeartbeatMs.Mean,
		FrameTimeMs = f.StatsFrameMs and f.StatsFrameMs.Mean,
		Tick = if w.Tick then Measure.CpuReport(w.Tick) else nil,
		Flush = if w.Flush and w.Flush.Calls > 0 then Measure.CpuReport(w.Flush) else nil,
		Drift = w.Drift,
		Sums = f.Sums,
		Stats = f.Stats,
		Heartbeats = f.Heartbeats,
		Throttled = f.Throttled,
	}
end

--- Return each CPU counter's per-frame means for Baseline and Measure and their
--- difference.
function Measure.StatsDeltas(base: Window?, window: Window): { [string]: any }?
	if not base then
		return nil
	end
	local out = {}
	local function add(name: string, b: number?, m: number?)
		if type(b) == "number" and type(m) == "number" then
			out[name] = { Baseline = b, Measure = m, Delta = m - b }
		end
	end
	local bf, wf = base.Frames, window.Frames
	add(
		"HeartbeatTime",
		bf.StatsHeartbeatMs and bf.StatsHeartbeatMs.Mean,
		wf.StatsHeartbeatMs and wf.StatsHeartbeatMs.Mean
	)
	add("FrameTime", bf.StatsFrameMs and bf.StatsFrameMs.Mean, wf.StatsFrameMs and wf.StatsFrameMs.Mean)
	for name, entry in (wf.Stats or {}) :: { [string]: any } do
		local b = (bf.Stats or {})[name]
		add(name, b and b.Mean, entry.Mean)
	end
	return if next(out) then out else nil
end

-- Check both median and mean idle FPS. A frame cap can pace individual frames or
-- maintain only their average rate.
local CAP_RATES = { 60, 75, 120, 144, 165, 240 }
local CAP_TOLERANCE = 1
local CAP_MEAN_BELOW = 0.02
local CAP_MEAN_ABOVE = 0.005
local FRAME_60_MS = 1000 / 60

local function capFits(fps: number?, mean: number?, rate: number): boolean
	if fps and math.abs(fps - rate) <= CAP_TOLERANCE then
		return true
	end
	return mean ~= nil and mean >= rate * (1 - CAP_MEAN_BELOW) and mean <= rate * (1 + CAP_MEAN_ABOVE)
end

-- Both rates come from idle frames. The optional mean divides frames by seconds.
local function cappedAt(fps: any, cap: number?, mean: any?): number?
	local p50: number? = if type(fps) == "number" and fps > 0 then fps else nil
	local avg: number? = if type(mean) == "number" and mean > 0 then mean else nil
	if p50 == nil and avg == nil then
		return nil
	end
	local known = type(cap) == "number" and cap > 0 and cap < 1000
	if known and capFits(p50, avg, cap :: number) then
		return cap
	end
	for _, rate in CAP_RATES do
		if (not known or rate < (cap :: number)) and capFits(p50, avg, rate) then
			return rate
		end
	end
	return nil
end
Measure.CappedAt = cappedAt

-- Keep small positive costs so a library with a real cost cannot rank as free.
local NOISE_SDS = 3

local function spread(sum: number, sq: number, n: number): number
	if n < 2 then
		return 0
	end
	local mean = sum / n
	return math.sqrt(math.max(0, (sq - n * mean * mean) / (n - 1)))
end

-- Use both sample spreads to estimate the standard error of the window sum minus nw
-- times the baseline mean.
local function sumError(sw: number, nw: number, sb: number, nb: number): number
	return math.sqrt(nw * sw * sw + nw * nw * sb * sb / nb)
end

--- Report milliseconds per measured second. Listener time nested in a send or flush
--- must be counted only once.
function Measure.CpuSummary(o: {
	Duration: number,
	Send: Cpu?,
	SendNested: number?,
	Flush: Cpu?,
	Handler: Cpu?,
	HandlerIn: HandlerIn?,
	Window: Window,
	Baseline: Window?,
	Covers: Covers?,
	Client: boolean?,
	FramerateCap: number?,
}): { [string]: any }
	local secs = math.max(o.Duration, 1e-6)
	local function perSec(cpu: Cpu?): number
		return if cpu then cpu.Total * 1000 / secs else 0
	end
	local out: { [string]: any } = {
		SendMsPerSec = math.max(0, perSec(o.Send) - (o.SendNested or 0) * 1000 / secs),
		HandlerMsPerSec = perSec(o.Handler),
	}
	local covers: Covers = o.Covers or {}
	out.HeartbeatCovered = covers.Tick
	out.OtherCovered = covers.Other
	out.DeferredCovered = covers.Deferred
	local noise, noisy = {}, {}
	local function rule(name: string, value: number, floor: number): number
		if value < 0 then
			if value >= -floor then
				table.insert(noise, name)
				return 0
			end
			table.insert(noisy, name)
		end
		return value
	end

	-- Subtract the baseline mean per manual flush to remove idle cost.
	local flush = o.Flush
	local baseFlush = o.Baseline and o.Baseline.Flush
	if flush and flush.Calls > 0 and baseFlush and baseFlush.Calls > 0 then
		local baseMean = baseFlush.Total / baseFlush.Calls
		local idle = baseMean * flush.Calls
		out.FlushIdleMsPerSec = idle * 1000 / secs
		local sw = spread(flush.Total, flush.Sq or 0, flush.Calls)
		local sb = spread(baseFlush.Total, baseFlush.Sq or 0, baseFlush.Calls)
		out.FlushNoiseMsPerSec = NOISE_SDS * sumError(sw, flush.Calls, sb, baseFlush.Calls) * 1000 / secs
		out.FlushMsPerSec = rule("Flush", (flush.Total - idle) * 1000 / secs, out.FlushNoiseMsPerSec)
	else
		out.FlushMsPerSec = perSec(flush)
	end

	local w = o.Window.Frames.Sums
	local b = o.Baseline and o.Baseline.Frames.Sums
	local heartbeat: number? = nil
	local missing = {}
	if w and b and w.HeartbeatN > 0 and b.HeartbeatN > 0 then
		local baseMean = b.HeartbeatMs / b.HeartbeatN
		local extra = w.HeartbeatMs - baseMean * w.HeartbeatN
		out.HeartbeatDeltaMs = w.HeartbeatMs / w.HeartbeatN - baseMean
		local wt, bt = o.Window.Tick, o.Baseline and o.Baseline.Tick
		if covers.Tick == true and wt and bt and bt.Calls > 0 then
			local tickExtra = wt.Total * 1000 - bt.Total * 1000 / bt.Calls * wt.Calls
			out.TickMsPerSec = tickExtra / secs
			extra -= tickExtra
		end
		local parts = o.HandlerIn
		if parts then
			local inside = 0
			local partCovers: { [string]: boolean? } = {
				Tick = covers.Tick,
				TickDeferred = covers.Deferred,
				Other = covers.Other,
				OtherDeferred = covers.Deferred,
			}
			for part, isCovered in partCovers do
				if isCovered == true then
					inside += (parts :: any)[part].Total * 1000
				end
			end
			out.ListenerInHeartbeatMsPerSec = inside / secs
			extra -= inside
		end
		local sw = spread(w.HeartbeatMs, w.HeartbeatMsSq, w.HeartbeatN)
		local sb = spread(b.HeartbeatMs, b.HeartbeatMsSq, b.HeartbeatN)
		out.HeartbeatNoiseMsPerSec = NOISE_SDS * sumError(sw, w.HeartbeatN, sb, b.HeartbeatN) / secs
		local value = rule("Heartbeat", extra / secs, out.HeartbeatNoiseMsPerSec)
		if covers.Tick == nil then
			out.HeartbeatUnusedMsPerSec = value
			out.Without =
				"Heartbeat (the stats probe could not tell whether Stats.HeartbeatTime covers the harness's tick)"
		else
			heartbeat = value
		end
		local seconds = o.Window.Frames.Seconds
		out.HeartbeatsPerSec = if type(seconds) == "number" and seconds > 0 then w.HeartbeatN / seconds else nil
		local function need(part: boolean?, what: string)
			if part ~= true then
				table.insert(
					missing,
					`Stats.HeartbeatTime {if part == false then "misses" else "not known to cover"} {what}`
				)
			end
		end
		need(covers.Tick, "callbacks on the tick's signal")
		need(covers.Other, "callbacks on the other post-simulation signal")
		need(covers.Deferred, "deferred threads")
	else
		out.Without = "Heartbeat (Stats.HeartbeatTime not readable)"
		table.insert(missing, "Stats.HeartbeatTime not readable")
	end
	out.HeartbeatMsPerSec = heartbeat
	out.MsPerSec = math.max(0, out.SendMsPerSec + out.FlushMsPerSec + (heartbeat or 0) + out.HandlerMsPerSec)
	out.Complete = #missing == 0
	out.Partial = if #missing > 0 then table.concat(missing, "; ") else nil
	if o.Client then
		local wf, bf = o.Window.Frames, o.Baseline and o.Baseline.Frames
		out.FpsP50 = wf.Fps and wf.Fps.P50
		out.BaselineFpsP50 = bf and bf.Fps and bf.Fps.P50
		out.BaselineFpsMean = bf and bf.Fps and bf.Fps.Mean
		local cap = cappedAt(out.BaselineFpsP50, o.FramerateCap, out.BaselineFpsMean)
		-- Throttling in either window rules out a frame cost estimate.
		local throttled = wf.Throttled == true or (bf ~= nil and bf.Throttled == true)
		out.Throttled = if throttled then true else nil
		if w and b and w.MeasureN > 0 and b.MeasureN > 0 then
			local wm, bm = w.FrameMs / w.MeasureN, b.FrameMs / b.MeasureN
			local sw = spread(w.FrameMs, w.FrameMsSq, w.MeasureN)
			local sb = spread(b.FrameMs, b.FrameMsSq, b.MeasureN)
			local floor = NOISE_SDS * math.sqrt(sw * sw / w.MeasureN + sb * sb / b.MeasureN)
			out.FrameMs = wm
			out.BaselineFrameMs = bm
			out.FrameCostNoiseMs = floor
			if throttled then
				out.ThrottledCostMs = wm - bm -- reflects throttling
			elseif cap then
				out.Capped = cap
				out.CappedCostMs = wm - bm -- reflects the frame cap
			else
				local cost = rule("FrameCost", wm - bm, floor)
				out.FrameCostMs = cost
				out.FrameCostPct = cost / FRAME_60_MS * 100
			end
		end
	end
	out.Noise = if #noise > 0 then table.concat(noise, ",") else nil
	out.Noisy = if #noisy > 0 then table.concat(noisy, ",") else nil
	return out
end

type Stat = { N: number, Mean: number, BlockVar: number?, BlockDof: number, FrameSd: number?, Rest: number? }

local function statOf(n: number?, total: number?, sq: number?, blocks: number?, bsum: number?, bsq: number?): Stat?
	if type(n) ~= "number" or n <= 0 or type(total) ~= "number" then
		return nil
	end
	local blockVar, dof = nil, 0
	if type(blocks) == "number" and blocks >= 2 and type(bsum) == "number" and type(bsq) == "number" then
		local m = bsum / blocks
		blockVar = math.max(0, (bsq - blocks * m * m) / (blocks - 1))
		dof = blocks - 1
	end
	return {
		N = n,
		Mean = total / n,
		BlockVar = blockVar,
		BlockDof = dof,
		FrameSd = if type(sq) == "number" then spread(total, sq, n) else nil,
	}
end

-- Estimate the mean's standard error from block means and return true. With fewer than
-- two blocks, assume independent frames and return false.
local function errorOf(s: Stat): (number, boolean)
	if s.BlockVar then
		return math.sqrt(s.BlockVar * BLOCK_FRAMES / s.N), true
	end
	return (s.FrameSd or 0) / math.sqrt(s.N), false
end

local function sumVarOf(parts: { Stat }): number?
	local pooled, dof = 0, 0
	for _, p in parts do
		if p.BlockVar then
			pooled += p.BlockVar * p.BlockDof
			dof += p.BlockDof
		end
	end
	if dof == 0 then
		return nil
	end
	local var = 0
	for _, p in parts do
		var += p.N * BLOCK_FRAMES * (p.BlockVar or pooled / dof)
	end
	return var
end

-- Give the leading and trailing idle means equal weight to cancel linear drift. Their
-- spread contributes to the uncertainty of the baseline.
local function idleOf(stats: { Stat }): (number, number, boolean, number?)
	local m = #stats
	local level, pooled, dof = 0, 0, 0
	for _, s in stats do
		level += s.Mean
		if s.BlockVar then
			pooled += s.BlockVar * s.BlockDof
			dof += s.BlockDof
		end
	end
	level /= m
	local errSq = 0
	for _, s in stats do
		if dof > 0 then
			errSq += pooled / dof * BLOCK_FRAMES / s.N
		else
			errSq += (s.FrameSd or 0) ^ 2 / s.N
		end
	end
	local var = errSq / (m * m)
	local gap = nil
	if m == 2 then
		gap = math.abs(stats[1].Mean - stats[2].Mean)
		var = math.max(var, gap * gap / 4)
	end
	return level, var, dof > 0, gap
end

local function spanStat(w: Window?): Stat?
	local sums = w and w.Frames.Sums
	if not sums then
		return nil
	end
	return statOf(sums.SpanN, sums.SpanMs, sums.SpanMsSq, sums.SpanBlocks, sums.SpanBlockMs, sums.SpanBlockMsSq)
end

local function residualParts(w: Window?): { Stat }
	local sums = w and w.Frames.Sums
	local parts = {}
	if not sums then
		return parts
	end
	if type(sums.ResN) ~= "number" then
		local whole = spanStat(w)
		if whole then
			table.insert(parts, whole)
		end
		return parts
	end
	for _, prefix in { "", "Drain" } do
		local part = statOf(
			sums[prefix .. "ResN"],
			sums[prefix .. "ResMs"],
			nil,
			sums[prefix .. "ResBlocks"],
			sums[prefix .. "ResBlockMs"],
			sums[prefix .. "ResBlockMsSq"]
		)
		if part then
			table.insert(parts, part)
		end
	end
	return parts
end

-- The flush error estimate uses separate per-frame times for Measure and Drain in
-- milliseconds.
local function flushParts(w: Window?): { Stat }
	local sums = w and w.Frames.Sums
	local parts = {}
	if not (sums and type(sums.ResN) == "number") then
		return parts
	end
	for _, prefix in { "", "Drain" } do
		local part = statOf(
			sums[prefix .. "ResN"],
			sums[prefix .. "FlushMs"],
			nil,
			sums[prefix .. "FlushBlocks"],
			sums[prefix .. "FlushBlockMs"],
			sums[prefix .. "FlushBlockMsSq"]
		)
		if part then
			table.insert(parts, part)
		end
	end
	return parts
end

local function recvParts(w: Window?): { Stat }
	local sums = w and w.Frames.Sums
	local parts = {}
	if not (sums and type(sums.ResN) == "number" and type(sums.RecvMs) == "number") then
		return parts
	end
	for _, prefix in { "", "Drain" } do
		local part = statOf(
			sums[prefix .. "ResN"],
			sums[prefix .. "RecvMs"],
			nil,
			sums[prefix .. "RecvBlocks"],
			sums[prefix .. "RecvBlockMs"],
			sums[prefix .. "RecvBlockMsSq"]
		)
		if part then
			table.insert(parts, part)
		end
	end
	return parts
end

local function bracketParts(w: Window?): { Stat }
	local sums = w and w.Frames.Sums
	local parts = {}
	if not (sums and type(sums.ResN) == "number" and type(sums.LibMs) == "number") then
		return parts
	end
	for _, prefix in { "", "Drain" } do
		local part = statOf(
			sums[prefix .. "ResN"],
			sums[prefix .. "LibMs"],
			sums[prefix .. "LibMsSq"],
			sums[prefix .. "LibBlocks"],
			sums[prefix .. "LibBlockMs"],
			sums[prefix .. "LibBlockMsSq"]
		)
		if part then
			local rest = (tonumber(sums[prefix .. "ResMs"]) or 0) - sums[prefix .. "LibMs"]
			part.Rest = if rest > 0 then rest / part.N else nil
			table.insert(parts, part)
		end
	end
	return parts
end

-- CPU speed can drift during a pair. Scale idle cost by the measured to idle time ratio
-- for work outside the bracket. Cap the adjustment so slowing the rest of the frame
-- cannot keep improving a library's result.
Measure.SPEED_CAP = 1.25
local function atSpeedOf(window: { Stat }, idle: { Stat }): ({ Stat }?, { number })
	local rest, frames = 0, 0
	for _, part in window do
		if part.Rest == nil then
			return nil, {}
		end
		rest += part.Rest * part.N
		frames += part.N
	end
	local scaled: { Stat }, factors = {}, {}
	for _, s in idle do
		if s.Rest == nil then
			return nil, {}
		end
		local f = math.clamp(rest / frames / s.Rest, 1 / Measure.SPEED_CAP, Measure.SPEED_CAP)
		table.insert(factors, f)
		table.insert(scaled, {
			N = s.N,
			Mean = s.Mean * f,
			BlockVar = if s.BlockVar then s.BlockVar * f * f else nil,
			BlockDof = s.BlockDof,
			FrameSd = if s.FrameSd then s.FrameSd * f else nil,
		})
	end
	return scaled, factors
end

local function frameStat(w: Window?): Stat?
	local sums = w and w.Frames.Sums
	if not sums then
		return nil
	end
	return statOf(sums.MeasureN, sums.FrameMs, sums.FrameMsSq, sums.FrameBlocks, sums.FrameBlockMs, sums.FrameBlockMsSq)
end

--- Use the active library's calibrated bracket when available. Subtract harness work
--- and idle cost before combining it with the timed calls.
function Measure.SpanCpuSummary(o: {
	Duration: number,
	Send: Cpu?,
	SendNested: number?,
	Flush: Cpu?,
	Handler: Cpu?,
	HandlerIn: HandlerIn?,
	Window: Window,
	Baseline: Window?,
	Quiet: Window?,
	Covers: SpanCovers?,
	Client: boolean?,
	FramerateCap: number?,
}): { [string]: any }
	local secs = math.max(o.Duration, 1e-6)
	local function perSec(cpu: Cpu?): number
		return if cpu then cpu.Total * 1000 / secs else 0
	end
	local out: { [string]: any } = {
		SendMsPerSec = math.max(0, perSec(o.Send) - (o.SendNested or 0) * 1000 / secs),
		HandlerMsPerSec = perSec(o.Handler),
	}
	local covers: SpanCovers = o.Covers or {}
	out.PreCovered = covers.Pre
	out.TickCovered = covers.Tick
	out.OtherCovered = covers.Other
	out.DeferredCovered = covers.Deferred
	out.DeferredTwiceCovered = covers.DeferredTwice
	out.WaitCovered = covers.Wait
	out.RemoteCovered = covers.Remote
	local idle: { Window } = {}
	if o.Baseline then
		table.insert(idle, o.Baseline)
	end
	if o.Quiet then
		table.insert(idle, o.Quiet)
	end
	local noise, noisy = {}, {}
	local function rule(name: string, value: number, floor: number): number
		if value < 0 then
			if value >= -floor then
				table.insert(noise, name)
				return 0
			end
			table.insert(noisy, name)
		end
		return value
	end

	local flush = o.Flush
	local flushIdle: { Stat } = {}
	for _, w in idle do
		local f = w.Flush
		if f and f.Calls > 0 then
			local frame = flushParts(w)[1]
			table.insert(flushIdle, {
				N = f.Calls,
				Mean = f.Total * 1000 / f.Calls,
				BlockVar = frame and frame.BlockVar,
				BlockDof = if frame then frame.BlockDof else 0,
				FrameSd = spread(f.Total, f.Sq or 0, f.Calls) * 1000,
			})
		end
	end
	if flush and flush.Calls > 0 and #flushIdle > 0 then
		local level, idleVar, idleBlocks, gap = idleOf(flushIdle)
		local idleTotal = level * flush.Calls
		out.FlushIdleMsPerSec = idleTotal / secs
		out.FlushIdleSpreadMs = gap
		local windowVar = sumVarOf(flushParts(o.Window))
		local fromBlocks = windowVar ~= nil and idleBlocks
		if windowVar == nil then
			-- With fewer than two blocks, estimate spread as if calls were independent.
			local sw = spread(flush.Total, flush.Sq or 0, flush.Calls) * 1000
			windowVar = flush.Calls * sw * sw
		end
		out.FlushNoiseMsPerSec = NOISE_SDS * math.sqrt(windowVar + flush.Calls * flush.Calls * idleVar) / secs
		out.FlushNoiseFrom = if fromBlocks then "blocks" else "calls"
		out.FlushMsPerSec = rule("Flush", (flush.Total * 1000 - idleTotal) / secs, out.FlushNoiseMsPerSec)
	else
		out.FlushMsPerSec = perSec(flush)
	end

	local missing = {}
	local spanTerm: number? = nil
	local ws = spanStat(o.Window)
	local idleSpans: { Stat } = {}
	for _, w in idle do
		local s = spanStat(w)
		if s then
			table.insert(idleSpans, s)
		end
	end
	local bs, qs = spanStat(o.Baseline), spanStat(o.Quiet)
	out.SpanBaselineMs = bs and bs.Mean
	out.SpanQuietMs = qs and qs.Mean
	out.Baselines = #idleSpans
	if ws and #idleSpans > 0 then
		local level = idleOf(idleSpans)
		local extra = (ws.Mean - level) * ws.N
		out.SpanFrameMs = ws.Mean
		out.SpanIdleMs = level
		out.SpanDeltaMs = ws.Mean - level
		local wt = o.Window.Tick
		local tickLevels = {}
		for _, w in idle do
			local t = w.Tick
			if t and t.Calls > 0 then
				table.insert(tickLevels, t.Total * 1000 / t.Calls)
			end
		end
		if covers.Tick == true and wt and #tickLevels > 0 then
			local tickLevel = 0
			for _, v in tickLevels do
				tickLevel += v
			end
			tickLevel /= #tickLevels
			local tickExtra = wt.Total * 1000 - tickLevel * wt.Calls
			out.TickMsPerSec = tickExtra / secs
			extra -= tickExtra
		end
		local parts = o.HandlerIn
		if parts then
			local inside = 0
			local partCovers: { [string]: boolean? } = {
				Tick = covers.Tick,
				TickDeferred = covers.Deferred,
				Other = covers.Other,
				OtherDeferred = covers.Deferred,
			}
			for part, isCovered in partCovers do
				if isCovered == true then
					inside += (parts :: any)[part].Total * 1000
				end
			end
			out.ListenerInSpanMsPerSec = inside / secs
			extra -= inside
		end
		local windowVar = sumVarOf(residualParts(o.Window))
		local idleRes: { Stat } = {}
		for _, w in idle do
			local r = residualParts(w)[1]
			if r then
				table.insert(idleRes, r)
			end
		end
		local _, idleVar, idleBlocks, gap = idleOf(if #idleRes == #idleSpans then idleRes else idleSpans)
		if not idleBlocks then
			_, idleVar, idleBlocks, gap = idleOf(idleSpans)
		end
		local fromBlocks = windowVar ~= nil and idleBlocks
		if windowVar == nil then
			windowVar = ws.N * (ws.FrameSd or 0) ^ 2
		end
		out.SpanNoiseMsPerSec = NOISE_SDS * math.sqrt(windowVar + ws.N * ws.N * idleVar) / secs
		out.SpanNoiseFrom = if fromBlocks then "blocks" else "frames"
		out.SpanIdleSpreadMs = gap
		local value = rule("Span", extra / secs, out.SpanNoiseMsPerSec)
		if covers.Tick == nil then
			out.SpanUnusedMsPerSec = value
			out.Without = "Span (the span calibration could not tell whether the span holds the harness's tick)"
		else
			spanTerm = value
		end
		local seconds = o.Window.Frames.Seconds
		out.SpanFramesPerSec = if type(seconds) == "number" and seconds > 0 then ws.N / seconds else nil
		local function need(part: boolean?, what: string)
			if part ~= true then
				table.insert(
					missing,
					`the frame span {if part == false then "misses" else "is not known to hold"} {what}`
				)
			end
		end
		need(covers.Pre, "PreSimulation / Stepped callbacks")
		need(covers.Tick, "callbacks on the tick's signal")
		need(covers.Other, "callbacks on the other post-simulation signal")
		need(covers.Deferred, "threads deferred from them")
		need(covers.DeferredTwice, "threads deferred twice")
	else
		out.Without = if ws then "Span (no idle window with span samples)" else "Span (no span samples)"
		table.insert(missing, "no frame-span samples")
	end
	out.SpanMsPerSec = spanTerm

	local bracketTerm: number? = nil
	local widened = {}
	local wb = bracketParts(o.Window)
	if #wb > 0 then
		local sum, frames = 0, 0
		for _, part in wb do
			sum += part.Mean * part.N
			frames += part.N
		end
		local idleBracket: { Stat } = {}
		for _, w in idle do
			local b = bracketParts(w)[1]
			if b then
				table.insert(idleBracket, b)
			end
		end
		if #idleBracket > 0 then
			local level, idleVar, idleBlocks, gap = idleOf(idleBracket)
			out.BracketIdleMs = level
			out.BracketIdleSpreadMs = gap
			local scaled, factors = atSpeedOf(wb, idleBracket)
			if scaled then
				-- Save the reading before scaling the idle level.
				out.BracketAsReadMsPerSec = math.max(0, (sum - level * frames) / secs)
				level, idleVar, idleBlocks = idleOf(scaled)
				out.BracketIdleScaledMs = level
				out.BracketIdleFactors = factors
			end
			local windowVar = sumVarOf(wb)
			out.BracketNoiseFrom = if windowVar ~= nil and idleBlocks then "blocks" else "frames"
			if windowVar == nil then
				-- Without two blocks in any part, assume independent frames as for the
				-- span.
				windowVar = 0
				for _, part in wb do
					windowVar += part.N * (part.FrameSd or 0) ^ 2
				end
			end
			local value = (sum - level * frames) / secs
			out.BracketFrameMs = sum / frames
			out.BracketNoiseMsPerSec = NOISE_SDS * math.sqrt(windowVar + frames * frames * idleVar) / secs
			if covers.Bracket == true then
				if value < -out.BracketNoiseMsPerSec then
					out.BracketNoiseMsPerSec = -value
					table.insert(widened, "Bracket")
					value = 0
				end
				bracketTerm = math.max(0, value)
				out.BracketMsPerSec = bracketTerm
			else
				out.BracketUnusedMsPerSec = value
				out.BracketWhy = covers.BracketWhy or "no bracket calibration"
			end
		end
	end
	local outside = {}
	if covers.Wait ~= true then
		table.insert(
			outside,
			if covers.Wait == false then "task.wait resumptions" else "task.wait resumptions (not known)"
		)
	end
	if covers.Remote ~= true then
		table.insert(
			outside,
			if covers.Remote == false then "remote-event handlers" else "remote-event handlers (not known)"
		)
	end
	out.Outside = if #outside > 0 then table.concat(outside, "; ") else nil
	if bracketTerm ~= nil then
		local flushFloor = out.FlushNoiseMsPerSec or 0
		local at = table.find(noisy, "Flush")
		if at then
			table.remove(noisy, at)
			flushFloor = -out.FlushMsPerSec
			out.FlushNoiseMsPerSec = flushFloor
			table.insert(widened, "Flush")
		end
		for _, list in { noise, noisy } do
			local found = table.find(list, "Span")
			if found then
				table.remove(list, found)
			end
		end
		out.Method = "bracket"
		out.MsPerSec = out.SendMsPerSec + math.max(0, out.FlushMsPerSec) + bracketTerm + out.HandlerMsPerSec
		out.NoiseMsPerSec = math.sqrt(out.BracketNoiseMsPerSec ^ 2 + flushFloor ^ 2)
		out.Widened = if #widened > 0 then table.concat(widened, ",") else nil
		out.SpanRestMsPerSec = if spanTerm ~= nil then spanTerm - bracketTerm else nil
		-- A calibrated bracket can give complete coverage even with a partial frame
		-- span.
		out.Complete = true
		out.Partial = nil
	else
		out.Method = "span"
		out.MsPerSec = out.SendMsPerSec
			+ math.max(0, out.FlushMsPerSec)
			+ math.max(0, spanTerm or 0)
			+ out.HandlerMsPerSec
		out.NoiseMsPerSec = out.SpanNoiseMsPerSec
		out.Complete = #missing == 0
		out.Partial = if #missing > 0 then table.concat(missing, "; ") else nil
	end

	local wr = recvParts(o.Window)
	if #wr > 0 then
		local sum, frames = 0, 0
		for _, p in wr do
			sum += p.Mean * p.N
			frames += p.N
		end
		local idleRecv: { Stat } = {}
		for _, w in idle do
			local r = recvParts(w)[1]
			if r then
				table.insert(idleRecv, r)
			end
		end
		local level, idleVar = 0, 0
		if #idleRecv > 0 then
			level, idleVar = idleOf(idleRecv)
		end
		local windowVar = sumVarOf(wr) or 0
		out.RecvIdleMsPerSec = level * frames / secs
		out.RecvNoiseMsPerSec = NOISE_SDS * math.sqrt(windowVar + frames * frames * idleVar) / secs
		local value = (sum - level * frames) / secs
		local sums = o.Window.Frames.Sums
		local function count(key: string): number
			local v = sums[key]
			return if type(v) == "number" then v else 0
		end
		out.RecvBatchesPerSec = count("RecvBatches") / secs
		out.RecvCallsPerSec = count("RecvCalls") / secs
		out.RecvHarnessMsPerSec = count("RecvHarnessMs") / secs
		out.RecvListenerMsPerSec = count("RecvListenerMs") / secs
		out.RecvInFrameMsPerSec = count("RecvInFrameMs") / secs
		out.RecvDeliveriesPerSec = if type(sums.DeliveriesMeasure) == "number"
			then sums.DeliveriesMeasure / secs
			else nil
		out.DeliveriesOutside = count("DeliveriesOutside")
		local why = {}
		if covers.Recv ~= true then
			table.insert(
				why,
				if covers.Recv == false
					then "the receive calibration: " .. (covers.RecvWhy or "not complete")
					else "no receive calibration"
			)
		end
		if out.DeliveriesOutside > 0 then
			table.insert(
				why,
				`{out.DeliveriesOutside} game deliveries ran outside the receive span, the frame span and the timed calls`
			)
		end
		if #why == 0 then
			out.RecvComplete = true
		else
			out.RecvPartial = table.concat(why, "; ")
		end
		if value < 0 then
			if value >= -out.RecvNoiseMsPerSec then
				value = 0
			else
				out.RecvNoisy = true
			end
		end
		out.RecvMsPerSec = value
	end

	if o.Client then
		local wf = o.Window.Frames
		local bf = o.Baseline and o.Baseline.Frames
		local qf = o.Quiet and o.Quiet.Frames
		out.FpsP50 = wf.Fps and wf.Fps.P50
		out.BaselineFpsP50 = bf and bf.Fps and bf.Fps.P50
		out.BaselineFpsMean = bf and bf.Fps and bf.Fps.Mean
		out.QuietFpsP50 = qf and qf.Fps and qf.Fps.P50
		out.QuietFpsMean = qf and qf.Fps and qf.Fps.Mean
		local cap = cappedAt(out.BaselineFpsP50, o.FramerateCap, out.BaselineFpsMean)
		if cap == nil and qf and (qf.FrameMs and qf.FrameMs.N or 0) > 0 then
			cap = cappedAt(out.QuietFpsP50, o.FramerateCap, out.QuietFpsMean)
		end
		local throttled = wf.Throttled == true
			or (bf ~= nil and bf.Throttled == true)
			or (qf ~= nil and qf.Throttled == true)
		out.Throttled = if throttled then true else nil
		local fw = frameStat(o.Window)
		local idleFrames: { Stat } = {}
		for _, w in idle do
			local s = frameStat(w)
			if s then
				table.insert(idleFrames, s)
			end
		end
		if fw and #idleFrames > 0 then
			local level, idleVar = idleOf(idleFrames)
			local windowErr = errorOf(fw)
			local floor = NOISE_SDS * math.sqrt(windowErr * windowErr + idleVar)
			out.FrameMs = fw.Mean
			out.IdleFrameMs = level
			out.FrameCostNoiseMs = floor
			if throttled then
				out.ThrottledCostMs = fw.Mean - level -- reflects throttling
			elseif cap then
				out.Capped = cap
				out.CappedCostMs = fw.Mean - level -- reflects the frame cap
			else
				local cost = rule("FrameCost", fw.Mean - level, floor)
				out.FrameCostMs = cost
				out.FrameCostPct = cost / FRAME_60_MS * 100
			end
		elseif cap then
			out.Capped = cap
		end
	end
	out.Noise = if #noise > 0 then table.concat(noise, ",") else nil
	out.Noisy = if #noisy > 0 then table.concat(noisy, ",") else nil
	return out
end

return Measure
