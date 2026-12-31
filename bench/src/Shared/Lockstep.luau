--!strict
-- Times library sends in shared frames. Paired samples reduce the effect of differences
-- in CPU speed across sessions.

local Lockstep = {}

Lockstep.METHOD = "lockstep 1: every library set up in one session; per due frame of a case one send per side "
	.. "(libraries, Calib, Chase) in a fresh random order, no two of one code family adjacent; os.clock around "
	.. "pcall(send) as the orchestrator's sendTimed; fresh identical payload per side, built untimed just before its "
	.. "send; per side 10-90 % trimmed means of first-in-frame and later samples, Us = (First + (n-1) Rest) / n, "
	.. "median per-frame ratio to the control timed in the same frames"

export type Settings = {
	Cases: { string },
	Seconds: number, -- per send-call case
	FrameSeconds: number,
	Warmup: number,
	Control: string?,
	Order: string,
	Trim: number,
	Probes: boolean,
}

Lockstep.FRAME = "Frame"
Lockstep.FRAME_SCENARIO = "EntitiesMoving20"
Lockstep.FRAME_METHOD = "lockstep frame 2: every library set up in one session; S1@20's due frames, one side per due "
	.. "frame (libraries, Idle) in a fresh cycle, no two of one code family in a row; the snapshot payload built in "
	.. "every due frame; every library's manual flush in every frame; per side 10-90 % trimmed means of the frame-work "
	.. "span (simulation start to the end of the post-simulation deferred threads) of its due frame and the two frames "
	.. "after it; net of the Idle side's, with the standard error of whole periods' trimmed means"

local DEFAULTS: Settings = {
	Cases = { "EntitiesMoving20", "EntitiesMoving60", "ManyEvents", "Frame" },
	Seconds = 20,
	-- Whole-frame samples need a longer window because they also include engine work.
	FrameSeconds = 180,
	Warmup = 2,
	Control = "RemoteEvent",
	Order = "AllPerFrame",
	Trim = 0.1,
	Probes = true,
}
Lockstep.DEFAULTS = DEFAULTS

-- Each supported server message requires one call per side in a due frame.
Lockstep.KINDS = { Entities = true, Bools = true, Mixed = true, Many = true }

--- Nil or false selects a regular run. True uses lockstep defaults and a table
--- overrides individual defaults.
function Lockstep.Settings(value: any): (Settings?, string?)
	if value == nil or value == false then
		return nil, nil
	end
	local s = table.clone(DEFAULTS)
	if type(value) == "table" then
		for k, v in value do
			if (DEFAULTS :: any)[k] == nil and k ~= "Control" then
				return nil,
					`unknown key Config.Lockstep.{k} (known: Cases, Seconds, FrameSeconds, Warmup, Control, Order, Trim, Probes)`
			end
			(s :: any)[k] = v
		end
	elseif value ~= true then
		return nil, `Config.Lockstep must be nil, true or a table, got {typeof(value)}`
	end
	if type(s.Cases) == "string" then
		s.Cases = { s.Cases :: any }
	end
	if type(s.Cases) ~= "table" or #s.Cases == 0 then
		return nil, "Config.Lockstep.Cases must list at least one scenario id"
	end
	if type(s.Seconds) ~= "number" or not (s.Seconds > 0) then
		return nil, "Config.Lockstep.Seconds must be a number > 0"
	end
	if type(s.FrameSeconds) ~= "number" or not (s.FrameSeconds > 0) then
		return nil, "Config.Lockstep.FrameSeconds must be a number > 0"
	end
	if type(s.Warmup) ~= "number" or not (s.Warmup >= 0) then
		return nil, "Config.Lockstep.Warmup must be a number >= 0"
	end
	if s.Order ~= "AllPerFrame" and s.Order ~= "OnePerFrame" then
		return nil, `Config.Lockstep.Order must be "AllPerFrame" or "OnePerFrame", got {tostring(s.Order)}`
	end
	if type(s.Trim) ~= "number" or not (s.Trim >= 0 and s.Trim < 0.5) then
		return nil, "Config.Lockstep.Trim must be a number in [0, 0.5)"
	end
	if (s :: any).Control == false then
		s.Control = nil -- no paired ratios without a control
	end
	if s.Control ~= nil and type(s.Control) ~= "string" then
		return nil, "Config.Lockstep.Control must be a library name or false"
	end
	return s, nil
end

--- Reject adjacent sides from the same family, including a first side from the family
--- just run.
function Lockstep.Valid(order: { number }, families: { string }, after: string?): boolean
	local previous = after
	for _, i in order do
		local family = families[i]
		if family == previous then
			return false
		end
		previous = family
	end
	return true
end

--- Shuffle within the family constraint so one copy cannot warm the next one's code.
function Lockstep.Order(rng: Random, families: { string }, after: string?): { number }
	local n = #families
	local order = table.create(n, 0)
	for _ = 1, 500 do
		for i = 1, n do
			order[i] = i
		end
		for i = n, 2, -1 do
			local j = rng:NextInteger(1, i)
			order[i], order[j] = order[j], order[i]
		end
		if Lockstep.Valid(order, families, after) then
			break
		end
	end
	return order
end

--- Trim the given fraction from each tail and average the rest. Empty input returns
--- nil.
function Lockstep.TrimMean(xs: { number }, trim: number): number?
	local n = #xs
	if n == 0 then
		return nil
	end
	local s = table.clone(xs)
	table.sort(s)
	local cut = math.floor(n * trim)
	local lo, hi = cut + 1, n - cut
	if hi < lo then
		lo, hi = 1, n
	end
	local sum = 0
	for i = lo, hi do
		sum += s[i]
	end
	return sum / (hi - lo + 1)
end

function Lockstep.Median(xs: { number }): number?
	local n = #xs
	if n == 0 then
		return nil
	end
	local s = table.clone(xs)
	table.sort(s)
	if n % 2 == 1 then
		return s[(n + 1) // 2]
	end
	return (s[n // 2] + s[n // 2 + 1]) / 2
end

--- Estimate the trimmed mean's standard error by Tukey and McLaughlin's method. Divide
--- the winsorised sample deviation by (h / n) sqrt(n), where h samples remain out of n.
--- Fewer than three samples give nil.
function Lockstep.TrimSE(xs: { number }, trim: number): number?
	local n = #xs
	if n < 3 then
		return nil
	end
	local s = table.clone(xs)
	table.sort(s)
	local cut = math.floor(n * trim)
	local lo, hi = cut + 1, n - cut
	if hi < lo then
		lo, hi = 1, n
	end
	local mean = 0
	for i = 1, n do
		mean += s[math.clamp(i, lo, hi)]
	end
	mean /= n
	local ss = 0
	for i = 1, n do
		ss += (s[math.clamp(i, lo, hi)] - mean) ^ 2
	end
	return math.sqrt(ss / (n - 1)) / ((hi - lo + 1) / n * math.sqrt(n))
end

local function mean(xs: { number }): number?
	if #xs == 0 then
		return nil
	end
	local sum = 0
	for _, x in xs do
		sum += x
	end
	return sum / #xs
end

local function round(x: number?, digits: number): number?
	if x == nil then
		return nil
	end
	local m = 10 ^ digits
	return math.floor(x * m + 0.5) / m
end

export type Side = {
	Name: string,
	Family: string,
	Probe: boolean,
	Fn: (...any) -> (),
	Label: string,
	First: { number }, -- microseconds when first in the frame
	Rest: { number }, -- microseconds in later positions
	Ratios: { number }, -- this side's time over the control's in the same frame
	Errors: number,
	LastError: string?,
	Kernel: string?,
	Snap: { number },
	After1: { number },
	After2: { number },
	Send: { number },
	Period: { number }, -- due frame and next two for NetSE and NetMeanUs
	PeriodPart: number,
	PeriodPos: number,
}

function Lockstep.NewSide(name: string, family: string, probe: boolean, fn: (...any) -> (), label: string): Side
	return {
		Name = name,
		Family = family,
		Probe = probe,
		Fn = fn,
		Label = label,
		First = {},
		Rest = {},
		Ratios = {},
		Errors = 0,
		LastError = nil,
		Kernel = nil,
		Snap = {},
		After1 = {},
		After2 = {},
		Send = {},
		Period = {},
		PeriodPart = 0,
		PeriodPos = -1,
	}
end

--- Weight first-in-frame and later samples by an equal share of positions, because the
--- family constraint can change how often a side runs first.
function Lockstep.Row(side: Side, trim: number, n: number, controlUs: number?, order: string): { [string]: any }
	local first = Lockstep.TrimMean(side.First, trim)
	local rest = Lockstep.TrimMean(side.Rest, trim)
	local us: number? = nil
	if order == "OnePerFrame" then
		us = first
	elseif first and rest then
		us = (first + (n - 1) * rest) / n
	else
		us = first or rest
	end
	local all = table.clone(side.First)
	table.move(side.Rest, 1, #side.Rest, #all + 1, all)
	return {
		Name = side.Name,
		Kernel = side.Kernel,
		Family = if side.Family ~= side.Name then side.Family else nil,
		Probe = if side.Probe then true else nil,
		Us = round(us, 3),
		FirstUs = round(first, 3),
		RestUs = round(rest, 3),
		MedianUs = round(Lockstep.Median(all), 3),
		N = #all,
		FirstN = #side.First,
		PairedRatio = round(Lockstep.Median(side.Ratios), 4),
		Ratio = if us and controlUs and controlUs > 0 then round(us / controlUs, 4) else nil,
		Errors = if side.Errors > 0 then side.Errors else nil,
		LastError = side.LastError,
	}
end

-- A fixed native calculation with no memory traffic measures CPU speed this session.
@native
local function burn(n: number): number
	local x = 1
	for _ = 1, n do
		x = (x * 1103515245 + 12345) % 2147483648
	end
	return x
end

-- A random cycle of 4,096 scattered tables measures memory latency. Each call follows a
-- fixed number of dependent links.
type Node = { v: number, next: any }
local chaseHead: Node? = nil
local function buildChase(): { Node }
	local rng = Random.new(12345)
	local n = 4096
	local nodes = table.create(n) :: { Node }
	-- Allocate unused objects between nodes to scatter them across the heap.
	-- selene: allow(unused_variable)
	local junk = {}
	for i = 1, n do
		nodes[i] = { v = i, next = false }
		for _ = 1, 3 do
			table.insert(junk, { i, i, i })
		end
	end
	local order = table.create(n, 0)
	for i = 1, n do
		order[i] = i
	end
	for i = n, 2, -1 do
		local j = rng:NextInteger(1, i)
		order[i], order[j] = order[j], order[i]
	end
	for k = 1, n do
		nodes[order[k]].next = nodes[order[k % n + 1]]
	end
	chaseHead = nodes[1]
	return nodes
end
local chaseNodes: { Node }? = nil

@native
local function chase(hops: number): number
	local node = chaseHead :: Node
	local s = 0
	for _ = 1, hops do
		s += node.v
		node = node.next
	end
	chaseHead = node
	return s
end

local sinkValue = 0

function Lockstep.Probes(kind: string): { { Name: string, Fn: (...any) -> () } }
	if chaseNodes == nil then
		chaseNodes = buildChase()
	end
	local small = kind == "Many"
	local burnN = if small then 2500 else 6000
	local hops = if small then 500 else 1500
	return {
		{
			Name = "Calib",
			Fn = function()
				sinkValue = burn(burnN)
			end,
		},
		{
			Name = "Chase",
			Fn = function()
				sinkValue = chase(hops)
			end,
		},
	}
end

function Lockstep.Sink(): number
	return sinkValue
end

--- Sort each side's Output line by Us and list probes last.
function Lockstep.Lines(caseId: string, rows: { { [string]: any } }, control: string?): { string }
	local sorted = table.clone(rows)
	table.sort(sorted, function(a, b)
		if (a.Probe == true) ~= (b.Probe == true) then
			return b.Probe == true
		end
		return (a.Us or math.huge) < (b.Us or math.huge)
	end)
	local lines = {}
	for _, r in sorted do
		local ratio = if r.PairedRatio
			then string.format(" x%.3f %s", r.PairedRatio, control or "")
			elseif r.Ratio then string.format(" x%.3f %s", r.Ratio, control or "")
			else ""
		table.insert(
			lines,
			string.format(
				"lockstep %s: %-12s %8.2f us (first %s, rest %s, n %d)%s%s%s",
				caseId,
				r.Name,
				r.Us or 0,
				if r.FirstUs then string.format("%.2f", r.FirstUs) else "-",
				if r.RestUs then string.format("%.2f", r.RestUs) else "-",
				r.N or 0,
				ratio,
				if r.Probe then " [probe]" else "",
				if r.Errors then ` errors {r.Errors}: {r.LastError}` else ""
			)
		)
	end
	return lines
end

--- Assign the frame span in microseconds to its side. Position zero is the due frame
--- and later positions count frames since then.
function Lockstep.FrameSample(side: Side, pos: number, us: number): boolean
	local list = if pos == 0 then side.Snap elseif pos == 1 then side.After1 elseif pos == 2 then side.After2 else nil
	if list == nil then
		return false
	end
	table.insert(list, us)
	if pos == 0 then
		side.PeriodPart, side.PeriodPos = us, 0
	elseif pos == side.PeriodPos + 1 then
		side.PeriodPart += us
		side.PeriodPos = pos
		if pos == 2 then
			table.insert(side.Period, side.PeriodPart)
		end
	end
	return true
end

--- Compute the Idle row first with nil as its baseline. Each other row reports trimmed
--- means and differences from Idle.
function Lockstep.FrameRow(side: Side, trim: number, idle: { [string]: any }?): { [string]: any }
	local snap = Lockstep.TrimMean(side.Snap, trim)
	local after1 = Lockstep.TrimMean(side.After1, trim)
	local after2 = Lockstep.TrimMean(side.After2, trim)
	local send = Lockstep.TrimMean(side.Send, trim)
	local period = if snap and after1 and after2 then snap + after1 + after2 else nil
	local function net(value: number?, key: string): number?
		local base = if idle then idle[key] else nil
		return if value and base then value - base else nil
	end
	local netUs = if idle then net(period, "PeriodUs") else nil
	local idleAfter = if idle and idle.After1Us and idle.After2Us then idle.After1Us + idle.After2Us else nil
	local netAfter = if after1 and after2 and idleAfter then after1 + after2 - idleAfter else nil
	-- Treat whole-period trimmed means as independent for the standard error of the
	-- difference. Idle has no difference from itself.
	local periodSE = Lockstep.TrimSE(side.Period, trim)
	local idleSE = if idle and idle.Name ~= side.Name then idle.PeriodSE else nil
	local netSE = if periodSE and idleSE then math.sqrt(periodSE ^ 2 + idleSE ^ 2) else nil
	local periodMean = mean(side.Period)
	return {
		Name = side.Name,
		Kernel = side.Kernel,
		Family = if side.Family ~= side.Name then side.Family else nil,
		Probe = if side.Probe then true else nil,
		Us = round(netUs, 3),
		NetUs = round(netUs, 3),
		NetSnapUs = round(net(snap, "SnapUs"), 3),
		NetAfterUs = round(netAfter, 3),
		PeriodUs = round(period, 3),
		SnapUs = round(snap, 3),
		After1Us = round(after1, 3),
		After2Us = round(after2, 3),
		SendUs = round(send, 3),
		OutsideUs = round(if netUs and send then netUs - send else nil, 3),
		NetSE = round(netSE, 3),
		NetMeanUs = round(if idle then net(periodMean, "PeriodMeanUs") else nil, 3),
		PeriodSE = round(periodSE, 3),
		PeriodMeanUs = round(periodMean, 3),
		N = #side.Snap,
		SnapN = #side.Snap,
		After1N = #side.After1,
		After2N = #side.After2,
		PeriodN = #side.Period,
		Errors = if side.Errors > 0 then side.Errors else nil,
		LastError = side.LastError,
	}
end

--- Sort Frame lines by NetUs with Idle and probes last.
function Lockstep.FrameLines(rows: { { [string]: any } }): { string }
	local sorted = table.clone(rows)
	table.sort(sorted, function(a, b)
		if (a.Probe == true) ~= (b.Probe == true) then
			return b.Probe == true
		end
		return (a.NetUs or math.huge) < (b.NetUs or math.huge)
	end)
	local function f(v: number?): string
		return if v then string.format("%.2f", v) else "-"
	end
	local lines = {}
	for _, r in sorted do
		table.insert(
			lines,
			string.format(
				"lockstep Frame: %-12s net %8s us +- %s per S1@20 period (snapshot frame %s, the 2 after %s; send call "
					.. "%s; span %s + %s + %s, n %d)%s%s%s",
				r.Name,
				f(r.NetUs),
				f(r.NetSE),
				f(r.NetSnapUs),
				f(r.NetAfterUs),
				f(r.SendUs),
				f(r.SnapUs),
				f(r.After1Us),
				f(r.After2Us),
				r.N or 0,
				if r.Kernel and r.Kernel ~= "n/a" then ` kernel {r.Kernel}` else "",
				if r.Probe then " [probe]" else "",
				if r.Errors then ` errors {r.Errors}: {r.LastError}` else ""
			)
		)
	end
	return lines
end

return Lockstep
