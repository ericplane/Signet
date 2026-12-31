--!nocheck
-- Run a built place on a virtual clock to check setup, delivery and reporting.
--
-- lune run bench/tools/sim/sim.luau bench.rbxl [--clients N] [--only library]
-- [--scenarios ids]

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local Scheduler = require("./Scheduler")
local World = require("./World")
local Net = require("./Net")
local Signal = require("./Signal")
local Impairment = require("../../src/Shared/Impairment")

local args = process.args
local placePath = nil
local nClients = 1
local outDir = "bench/tools/sim/out"
local quiet = false
local overrides: { [string]: string } = {
	Baseline = "0.2",
	Warmup = "0.2",
	Gap = "0.1",
	Duration = "0.6",
	Drain = "0.4",
	Quiet = "0.1",
	SetupSettle = "0.4",
	SetupTimeout = "30",
	ResultTimeout = "5",
	StartDelay = "0.2",
	ShowGui = "false",
	PrintClientLines = "false",
	StaticFiresPerFrame = "3",
	StressRate = "300", -- five stress sends per 60 Hz frame
	BurstSize = "200",
	BurstInterval = "0.3",
	BurstCount = "2",
	PlayerWaitTimeout = "10",
	Remeasure = "false",
	-- The simulator lacks GetLogHistory. Enable live capture explicitly with --capture.
	Capture = "false",
	-- Tests combine attacks and timed scenarios, so include security under raised
	-- limits.
	SecurityLimits = '"raised"',
}
local named: { [string]: boolean } = {}
local PRESET_KEEPS = {
	"Baseline",
	"Warmup",
	"Gap",
	"Duration",
	"Drain",
	"Quiet",
	"SetupSettle",
	"StartDelay",
	"ResultTimeout",
	"Remeasure",
	"StaticFiresPerFrame",
	"StressRate",
	"BurstSize",
	"BurstInterval",
	"BurstCount",
}
local renderEvery, renderFrom, renderUntil = 1, 0, math.huge
local renderClients: { [number]: boolean }? = nil
local faultLib, faultScenario = nil :: string?, nil :: string?
local faultNative: { [string]: { server: boolean, client: boolean } } = {}
local faultBlake3 = false
local liveOrder = false
local liveCode = false
local captureOn, stallKillsWaits, studioFrame = false, false, false
local errorsOut = false
local traceProgress = false
local traceLabels = false
local traceSends = false
local traceFrames = false
local traceControl = false
local scriptTimeout: number? = nil
local noStepShare, noStepServer = 0, false
local netSpec: string? = nil
local reorder: { Pct: number, Hold: number }? = nil
local leakCheck = false
local statsAlpha: number? = nil
local serverRecvZero = false
local leakCycles = 3
local onlyName: string? = nil
local i = 1
while i <= #args do
	local a = args[i]
	if a == "--render-every" then
		renderEvery = math.max(1, math.floor(tonumber(args[i + 1]) or 1))
		i += 1
	elseif a == "--render-from" then
		renderFrom = tonumber(args[i + 1]) or 0
		i += 1
	elseif a == "--render-until" then
		renderUntil = tonumber(args[i + 1]) or math.huge
		i += 1
	elseif a == "--render-clients" then
		renderClients = {}
		for _, n in string.split(args[i + 1], ",") do
			(renderClients :: any)[tonumber(n) or 0] = true
		end
		i += 1
	elseif a == "--code" then
		assert(args[i + 1] == "live" or args[i + 1] == "sim", "--code takes live or sim")
		liveCode = args[i + 1] == "live"
		i += 1
	elseif a == "--engine-order" then
		local order = args[i + 1]
		assert(order == "live" or order == "sim", "--engine-order takes live or sim")
		liveOrder = order == "live"
		i += 1
	elseif a == "--clock" then
		assert(args[i + 1] == "steps" or args[i + 1] == "real", "--clock takes steps or real")
		Scheduler.steps = args[i + 1] == "steps"
		i += 1
	elseif a == "--fault-errors" then
		faultLib, faultScenario = string.match(args[i + 1], "^([^@]+)@(.+)$")
		assert(faultLib, "--fault-errors takes Lib@ScenarioId")
		i += 1
	elseif a == "--fault-native" then
		assert(args[i + 1], "--fault-native takes Lib[@server|@client|@both],...")
		for _, item in string.split(args[i + 1], ",") do
			local lib, realm = string.match(item, "^([%w_]+)@?(%a*)$")
			assert(lib and (realm == "" or realm == "server" or realm == "client" or realm == "both"), item)
			faultNative[lib] = { server = realm ~= "client", client = realm == "client" or realm == "both" }
		end
		i += 1
	elseif a == "--fault-blake3" then
		faultBlake3 = true
	elseif a == "--capture" then
		captureOn = true
		overrides.Capture = "true"
		overrides.CaptureSink = "nil"
	elseif a == "--errors-out" then
		errorsOut = true
	elseif a == "--stall-kills-waits" then
		stallKillsWaits = true
	elseif a == "--trace-progress" then
		traceProgress = true
	elseif a == "--trace-labels" then
		traceLabels = true
	elseif a == "--trace-sends" then
		traceSends = true
	elseif a == "--trace-frames" then
		traceFrames = true
	elseif a == "--trace-control" then
		traceControl = true
	elseif a == "--studio-frame" then
		studioFrame = true
	elseif a == "--script-timeout" then
		scriptTimeout = tonumber(args[i + 1])
		assert(scriptTimeout and scriptTimeout > 0, "--script-timeout takes seconds")
		i += 1
	elseif a == "--no-step-share" then
		noStepShare = tonumber(args[i + 1]) or 0
		assert(noStepShare >= 0 and noStepShare < 1, "--no-step-share takes a share from 0 to below 1")
		i += 1
	elseif a == "--no-step-server" then
		noStepServer = true
	elseif a == "--net" then
		netSpec = args[i + 1]
		assert(netSpec, "--net takes a preset name or delay=ms,jitter=ms,loss=percent,...")
		i += 1
	elseif a == "--reorder" then
		local pct, hold = string.match(args[i + 1] or "", "^([%d%.]+),([%d%.]+)$")
		reorder = { Pct = tonumber(pct) :: number, Hold = tonumber(hold) :: number }
		assert(pct and reorder.Pct <= 100 and reorder.Hold > 0, "--reorder takes PCT,SECONDS (0-100, over 0)")
		i += 1
	elseif a == "--stats-alpha" then
		statsAlpha = tonumber(args[i + 1])
		assert(statsAlpha and statsAlpha > 0 and statsAlpha <= 1, "--stats-alpha takes a share from above 0 to 1")
		i += 1
	elseif a == "--server-recv-zero" then
		serverRecvZero = true
	elseif a == "--leak-check" then
		leakCheck = true
	elseif a == "--leak-cycles" then
		leakCycles = tonumber(args[i + 1]) or -1
		assert(leakCycles >= 0 and leakCycles % 1 == 0, "--leak-cycles takes a whole number from 0")
		i += 1
	elseif a == "--clients" then
		nClients = tonumber(args[i + 1]) or 1
		i += 1
	elseif a == "--only" then
		overrides.Only = string.format("%q", args[i + 1])
		onlyName = args[i + 1]
		i += 1
	elseif a == "--libs" then
		local names = {}
		for _, n in string.split(args[i + 1], ",") do
			table.insert(names, string.format("%q", n))
		end
		overrides.Libraries = "{ " .. table.concat(names, ", ") .. " }"
		i += 1
	elseif a == "--scenarios" then
		local names = {}
		for _, n in string.split(args[i + 1], ",") do
			table.insert(names, string.format("%q", n))
		end
		overrides.Scenarios = "{ " .. table.concat(names, ", ") .. " }"
		i += 1
	elseif a == "--set" then
		local k, v = string.match(args[i + 1], "^([%w_]+)=(.+)$")
		if k then
			overrides[k] = v
			named[k] = true
		end
		i += 1
	elseif a == "--out" then
		outDir = args[i + 1]
		i += 1
	elseif a == "--quiet" then
		quiet = true
	else
		placePath = a
	end
	i += 1
end
assert(placePath, "usage: lune run bench/tools/sim/sim.luau <place.rbxl> [options]")

local LEAK_CYCLES = leakCycles
local LEAK_CHURNER = 2
local LEAK_REJOIN_AFTER = 0.25 -- seconds from a leave to the rejoin
local LEAK_ALL_LEAVE_AFTER = 1 -- seconds from Done until all clients leave
local LEAK_SETTLE = 30 -- seconds from Done to the leak check
local LEAK_SAMPLES = 9
local leak: any = nil
if leakCheck then
	assert(onlyName, "--leak-check runs one library alone: name it with --only")
	assert(not captureOn, "--leak-check does not combine with --capture")
	nClients = math.max(nClients, LEAK_CHURNER)
	overrides.AdmitRejoins = "true"
	leak = {
		Leaves = 0, -- the churning client's leaves so far
		Rejoins = 0,
		Admitted = 0,
		Refused = 0,
		RejoinErrors = {},
		LeaveAt = nil :: number?,
		RejoinAt = nil :: number?,
		AllLeft = false,
		Incarnation = 1,
		Departed = setmetatable({}, { __mode = "k" }),
		Worlds = setmetatable({}, { __mode = "k" }),
		WorldsGone = 0,
	}
end
assert(captureOn or not errorsOut, "--errors-out needs --capture")
overrides.MinPlayers = tostring(nClients)

local lines: { string } = {}
local benchLines: { string } = {}
local done = false
local counts = { warn = 0 }
local fault = { Active = false, Errors = 0 }
local function watchFault(text: string)
	if faultLib == nil or not string.find(text, '"Type":"Result"', 1, true) then
		return
	end
	local lib = string.match(text, '"Lib":"([^"]+)"')
	local scen = string.match(text, '"Scenario":"([^"]+)"')
	if lib == faultLib and scen == faultScenario then
		fault.Active = true
	elseif fault.Active and (lib ~= faultLib or scen == "NestedBombs") then
		fault.Active = false
	end
end
-- Repeated errors containing X4's 512 KB payload could exceed Luau's string limit.
-- Truncate ordinary lines in sim_output.txt but keep @@BENCH records intact.
local MAX_LINE = 2000
local function clip(line: string): string
	if #line <= MAX_LINE then
		return line
	end
	return `{string.sub(line, 1, MAX_LINE)} ... ({#line} characters)`
end

local function watchLeak(text: string)
	if leak == nil then
		return
	end
	local kind = string.match(text, '"Type":"(%w+)"')
	if kind ~= "Setup" and kind ~= "SetupFailed" and kind ~= "Rejoin" then
		return
	end
	local at = string.find(text, "@@BENCH ", 1, true)
	local ok, rec = pcall(serde.decode, "json", string.sub(text, (at :: number) + 8))
	if not ok or type(rec) ~= "table" or rec.Lib ~= onlyName then
		return
	end
	if kind == "Setup" then
		leak.Version, leak.Kind = rec.Version, rec.Kind
	elseif kind == "SetupFailed" then
		leak.SetupFailed = tostring(rec.Error)
	elseif rec.Ok == true then
		leak.Admitted += 1
	else
		leak.Refused += 1
		table.insert(leak.RejoinErrors, string.sub(tostring(rec.Error), 1, 200))
	end
end

-- With --capture, index MessageOut handlers by world label after setup.
local messageOut: { [string]: (string, any) -> () } = {}
-- With --studio-frame and --capture, queue Output by world until MessageOut fires.
local lateOutput: { [string]: { { signal: any, text: string, kind: any } } } = {}
-- The --stall-kills-waits option needs the frame that prints the guard's message.
local stallLineAt: number? = nil
local currentFrame = 0

-- With --fault-native, inject warnings as each library starts on the server.
local watchNativeFault: ((label: string, text: string) -> ())? = nil
-- With --trace-frames, use server lines to identify the current phase.
local frameText: ((label: string, text: string) -> ())? = nil
local nativeFaults = 0

local function sink(label: string)
	return function(kind: string, text: string)
		if watchNativeFault then
			watchNativeFault(label, text)
		end
		if frameText then
			frameText(label, text)
		end
		local fire = messageOut[label]
		if fire then
			fire(
				text,
				if kind == "warn" then roblox.Enum.MessageType.MessageWarning else roblox.Enum.MessageType.MessageOutput
			)
		end
		if stallKillsWaits and label == "S" and string.find(text, "[Bench] stall guard:", 1, true) then
			if string.find(text, "the server recovered", 1, true) then
				stallLineAt = nil
				Scheduler.dropTimers.S = nil
			elseif stallLineAt == nil and string.find(text, "frames on end", 1, true) then
				stallLineAt = currentFrame
				Scheduler.dropTimers.S = true
			end
		end
		local line = `[{label}] {text}`
		if kind == "warn" then
			counts.warn += 1
			line = `[{label}] WARN {text}`
		end
		local at = string.find(text, "@@BENCH ", 1, true)
		table.insert(lines, if at then line else clip(line))
		if at then
			table.insert(benchLines, line)
			watchFault(text)
			watchLeak(text)
			if string.find(text, '"Type":"Done"', 1, true) then
				done = true
				fault.Active = false
			end
			if not quiet then
				local t = string.match(text, '"Type":"(%w+)"') or "?"
				local lib = string.match(text, '"Lib":"([^"]+)"') or ""
				local scen = string.match(text, '"Scenario":"([^"]+)"') or ""
				local note = ""
				if t == "Result" then
					local loss = string.match(text, '"LossPct":([%d%.%-e]+)')
					local supported = not string.find(text, '"Supported":false', 1, true)
					note = if supported
						then ("loss% " .. tostring(loss))
						elseif string.find(text, '"NotAdapted":true', 1, true) then "not adapted yet"
						else "unsupported"
					local snote = string.match(text, '"Note":"([^"]*)"')
					if snote and snote ~= "" then
						note ..= " | " .. snote
					end
				elseif t == "SetupFailed" then
					note = string.sub(string.match(text, '"Error":"([^"]*)"') or "", 1, 200)
				end
				print(`  {t} {lib} {scen} {note}`)
			end
		elseif not quiet and (kind == "warn" or string.find(text, "[Bench]", 1, true)) then
			print(line)
		end
	end
end

Scheduler.onError = function(msg)
	table.insert(lines, clip("[ERROR] " .. msg))
	if not quiet then
		print("[sim] script error: " .. string.sub(msg, 1, 600))
	end
end

local place = roblox.deserializePlace(fs.readFile(placePath))

local netValues: { [string]: number }? = nil
if netSpec then
	local spec = netSpec :: string
	local values: { [string]: number } = {}
	for _, key in Impairment.KEYS do
		values[key] = 0
	end
	local preset = Impairment.PRESETS[spec]
	if preset then
		for key, v in preset do
			values[key] = v
		end
	else
		local both = { delay = "MinDelayMs", jitter = "JitterMs", loss = "LossPercent" }
		for _, part in string.split(spec, ",") do
			local k, v = string.match(part, "^%s*(%a+)%s*=%s*([%d%.]+)%s*$")
			local n = tonumber(v)
			assert(k and n, `--net: '{part}' is not key=number (keys: delay, jitter, loss, in*, out*, lag)`)
			local lower = string.lower(k :: string)
			if lower == "lag" then
				values.IncomingReplicationLag = n :: number
			elseif both[lower] then
				values["InboundNetwork" .. both[lower]] = n :: number
				values["OutboundNetwork" .. both[lower]] = n :: number
			elseif string.sub(lower, 1, 2) == "in" and both[string.sub(lower, 3)] then
				values["InboundNetwork" .. both[string.sub(lower, 3)]] = n :: number
			elseif string.sub(lower, 1, 3) == "out" and both[string.sub(lower, 4)] then
				values["OutboundNetwork" .. both[string.sub(lower, 4)]] = n :: number
			else
				error(
					`--net: unknown key '{k}' (delay, jitter, loss, indelay, injitter, inloss, outdelay, outjitter, `
						.. "outloss, lag)"
				)
			end
		end
	end
	local clamped = {}
	for _, key in Impairment.KEYS do
		local v = math.clamp(values[key], 0, Impairment.RANGES[key])
		if v ~= values[key] then
			table.insert(clamped, `{key} {values[key]} -> {v}`)
		end
		values[key] = v
	end
	netValues = values
	local bench = place:GetService("ReplicatedStorage"):FindFirstChild("Bench")
	assert(bench, "--net: the place has no ReplicatedStorage.Bench")
	bench:SetAttribute(
		Impairment.ATTRIBUTE,
		serde.encode("json", { Values = values, Name = if preset then spec else "custom", By = "sim --net " .. spec })
	)
	print(
		`[sim] --net {spec}: {Impairment.Describe(values)}`
			.. (if #clamped > 0 then ` (clamped as the engine does: {table.concat(clamped, ", ")})` else "")
	)
end

local function patchConfig(source: string): string
	-- Config applies its preset at load time. Override Preset and Rounds before that
	-- block.
	for _, key in { "Preset", "Rounds" } do
		local v = overrides[key]
		if v then
			local n
			source, n = string.gsub(source, `\n\t{key} = nil,`, `\n\t{key} = {v},`)
			assert(n == 1, `could not set Config.{key}`)
		end
	end
	local extra = {}
	for k, v in overrides do
		local presetOwn = overrides.Preset ~= nil and table.find(PRESET_KEEPS, k) ~= nil and not named[k]
		if k ~= "Preset" and k ~= "Rounds" and not presetOwn then
			table.insert(extra, `Config.{k} = {v}`)
		end
	end
	table.sort(extra)
	local patched, n = string.gsub(
		source,
		"\nreturn Config%s*$",
		"\n-- [sim overrides]\n" .. table.concat(extra, "\n") .. "\nreturn Config\n"
	)
	assert(n == 1, "could not patch Config")
	return patched
end

local server =
	World.new({ label = "S", isServer = true, out = sink("S"), liveCode = liveCode, traceLabels = traceLabels })
server.blake3Fault = faultBlake3
local net = Net.new(server)
-- Time each server resumption for --script-timeout. Loading has a separate allowance of
-- several seconds.
local resumedAt = math.huge
local timeouts = 0
if scriptTimeout then
	local lib = table.clone(buffer)
	lib.create = function(size: number): buffer
		if Scheduler.clock() - resumedAt > scriptTimeout then
			timeouts += 1
			error("Script timeout: exhausted allowed execution time", 2)
		end
		return buffer.create(size)
	end
	server.globals.buffer = lib
	for _, name in { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat" } do
		-- Preserve Signal.Fire order up to the timeout.
		server.signal(server.runService, name).Fire = function(self, ...)
			resumedAt = Scheduler.clock()
			local conns = table.clone(self._conns)
			for k = 1, #conns do
				if Scheduler.clock() - resumedAt > scriptTimeout then
					timeouts += #conns - k + 1
					break
				end
				local conn = conns[if self._newestFirst then #conns - k + 1 else k]
				if conn.Connected then
					Scheduler.spawn(conn._fn, ...)
				end
			end
		end
	end
end
net.liveOrder = liveOrder
if netValues then
	net:setConditions({
		S2C = {
			Delay = netValues.InboundNetworkMinDelayMs,
			Jitter = netValues.InboundNetworkJitterMs,
			Loss = netValues.InboundNetworkLossPercent,
		},
		C2S = {
			Delay = netValues.OutboundNetworkMinDelayMs,
			Jitter = netValues.OutboundNetworkJitterMs,
			Loss = netValues.OutboundNetworkLossPercent,
		},
		Lag = netValues.IncomingReplicationLag,
	})
end
if reorder then
	if not net.conditions then
		local none = { Delay = 0, Jitter = 0, Loss = 0 }
		net:setConditions({ S2C = none, C2S = none, Lag = 0 })
	end
	net.reorder = reorder
end
net.statsAlpha = statsAlpha or net.statsAlpha
net.serverRecvZero = serverRecvZero
local clients = {}
for c = 1, nClients do
	local w = World.new({
		label = "C" .. c,
		isServer = false,
		out = sink("C" .. c),
		liveCode = liveCode,
		traceLabels = traceLabels,
	})
	net:addClient(w)
	net:pair(w, server.game, w.game, true)
	table.insert(clients, w)
end

local heldSegments: { [number]: { parts: { [number]: any }, total: number, packed: boolean } } = {}
local firstEarlyEnd: number? = nil -- first EarlyEnd segment sent to client one
if captureOn then
	for _, w in { server, table.unpack(clients) } do
		local signal = w.signal(w.getService("LogService"), "MessageOut")
		messageOut[w.label] = function(text: string, kind: any)
			if studioFrame then
				-- Flush this world's Output after its Heartbeat.
				local queue = lateOutput[w.label] or {}
				lateOutput[w.label] = queue
				table.insert(queue, { signal = signal, text = text, kind = kind })
				return
			end
			Scheduler.defer(function()
				signal:Fire(text, kind)
			end)
		end
	end
	local fireClient = server.net.fireClient
	server.net.fireClient = function(world, remote, player, fired)
		local msg = fired[2]
		if fired[1] == "LogSegment" and type(msg) == "table" and net.clientOfPlayer[player] == clients[1] then
			if msg.EarlyEnd == true and firstEarlyEnd == nil then
				firstEarlyEnd = msg.Seq
			end
			local seg = heldSegments[msg.Seq] or { parts = {}, total = msg.Parts, packed = msg.Packed == true }
			seg.parts[msg.Part] = msg.Data
			heldSegments[msg.Seq] = seg
		end
		return fireClient(world, remote, player, fired)
	end
end

if errorsOut then
	local reportError = Scheduler.onError
	Scheduler.onError = function(msg: string)
		if reportError then
			reportError(msg)
		end
		local CHUNK = '%[string "([SC]%d*):(.-)"%]:(%d+)'
		local label = string.match(msg, CHUNK)
		local fire = label and messageOut[label]
		if not fire then
			return
		end
		local first = string.gsub(string.match(msg, "^[^\n]*") or msg, "^runtime error: ", "")
		fire((string.gsub(first, CHUNK, "%2:%3")), roblox.Enum.MessageType.MessageError)
		fire("Stack Begin", roblox.Enum.MessageType.MessageInfo)
		local frames = 0
		for line in string.gmatch(string.sub(msg, #first + 1), "[^\n]+") do
			local _, path, at = string.match(line, "^%s*" .. CHUNK)
			if path and frames < 20 then
				frames += 1
				fire(`Script '{path}', Line {at}`, roblox.Enum.MessageType.MessageInfo)
			end
		end
		fire("Stack End", roblox.Enum.MessageType.MessageInfo)
	end
end

if leak and LEAK_CYCLES > 0 then
	local fireClient = server.net.fireClient
	local window = tonumber(overrides.Duration) or 0.6
	server.net.fireClient = function(world, remote, player, fired)
		if
			fired[1] == "Measure"
			and leak.LeaveAt == nil
			and leak.RejoinAt == nil
			and leak.Leaves < LEAK_CYCLES
			and clients[LEAK_CHURNER] ~= nil
			and player == net.playerOf[clients[LEAK_CHURNER]]
			and world.fullName(remote) == "ReplicatedStorage.BenchControl.Control"
		then
			leak.LeaveAt = Scheduler.now + window / 2
		end
		return fireClient(world, remote, player, fired)
	end
end

local progressLines: { string } = {}
if traceProgress then
	local fireClient = server.net.fireClient
	server.net.fireClient = function(world, remote, player, fired)
		if fired[1] == "Progress" and net.clientOfPlayer[player] == clients[1] then
			table.insert(progressLines, serde.encode("json", { At = Scheduler.now, Msg = fired[2] }))
		end
		return fireClient(world, remote, player, fired)
	end
end

local sendRows: { [string]: { [string]: any } } = {}
local clientSendRows: { [string]: { [string]: any } } = {}
if traceSends then
	local PHASE_OF = {
		Setup = "setup",
		Turn = "setup",
		ValidateStart = "preflight",
		Pair = "idle",
		Settle = "idle",
		Baseline = "idle",
		Warmup = "warmup",
		Pause = "gap",
		Measure = "measure",
		Stop = "drain",
		Collect = "collect",
		QuietSettle = "quiet",
		Attack = "security",
	}
	local scenario, phase, pair = "Setup", "setup", nil
	local function note(world: any, remote: any, fired: any, copies: number, rows: { [string]: { [string]: any } })
		local msg = fired[2]
		if type(fired[1]) == "string" and world.fullName(remote) == "ReplicatedStorage.BenchControl.Control" then
			if rows ~= sendRows then
				-- A client reply names no phase.
				return
			end
			if type(msg) == "table" and type(msg.Scenario) == "string" then
				scenario = msg.Scenario
			end
			if fired[1] == "Pair" and type(msg) == "table" then
				pair = msg.Lib
			end
			phase = PHASE_OF[fired[1]] or phase
			return
		end
		local s = world.state[remote]
		local lib = s and s.attrs.BenchLib
		if lib == nil or copies == 0 then
			return
		end
		local bytes = 0
		for at = 1, fired.n or #fired do
			bytes += Net.sizeOf(fired[at])
		end
		local key = `{lib}\t{scenario}\t{phase}\t{s.ClassName}\t{pair}`
		local row = rows[key]
		if row == nil then
			row = {
				Lib = lib,
				Pair = pair,
				Scenario = scenario,
				Phase = phase,
				Class = s.ClassName,
				Calls = 0,
				Copies = 0,
				Bytes = 0,
				MaxBytes = 0,
				First = {},
			}
			rows[key] = row
		end
		row.Calls += 1
		row.Copies += copies
		row.Bytes += bytes * copies
		row.MaxBytes = math.max(row.MaxBytes, bytes)
		if row.Calls <= 20 then
			table.insert(row.First, bytes)
		end
	end
	local fireClient, fireAllClients = server.net.fireClient, server.net.fireAllClients
	server.net.fireClient = function(world, remote, player, fired)
		note(world, remote, fired, if net.clientOfPlayer[player] then 1 else 0, sendRows)
		return fireClient(world, remote, player, fired)
	end
	server.net.fireAllClients = function(world, remote, fired)
		note(world, remote, fired, #net.clients, sendRows)
		return fireAllClients(world, remote, fired)
	end
	for _, w in clients do
		local fireServer = w.net.fireServer
		w.net.fireServer = function(world, remote, fired)
			note(world, remote, fired, 1, clientSendRows)
			return fireServer(world, remote, fired)
		end
	end
end

local controlLines: { string } = {}
if traceControl then
	local function note(world: any, remote: any, fired: any, copies: number)
		if type(fired[1]) ~= "string" or world.fullName(remote) ~= "ReplicatedStorage.BenchControl.Control" then
			return
		end
		local bytes = 0
		for at = 1, fired.n or #fired do
			bytes += Net.sizeOf(fired[at])
		end
		local msg = if type(fired[2]) == "table" then fired[2] else {}
		local row = { At = Scheduler.now, Op = fired[1], Bytes = bytes, Copies = copies }
		for _, field in { "Lib", "Scenario", "Key" } do
			if type(msg[field]) == "string" then
				row[field] = msg[field]
			end
		end
		table.insert(controlLines, serde.encode("json", row))
	end
	local fireClient, fireAllClients = server.net.fireClient, server.net.fireAllClients
	server.net.fireClient = function(world, remote, player, fired)
		note(world, remote, fired, if net.clientOfPlayer[player] then 1 else 0)
		return fireClient(world, remote, player, fired)
	end
	server.net.fireAllClients = function(world, remote, fired)
		note(world, remote, fired, #net.clients)
		return fireAllClients(world, remote, fired)
	end
end

local frameRows: { [string]: any } = {}
local wakeRows: { [string]: any } = {}
local measuredFrames: { [string]: { [string]: number } } = {}
if traceFrames then
	local SIGNALS = { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat", "RenderStepped", "PreRender" }
	local PHASES = {
		Turn = "turn start",
		ValidateStart = "preflight",
		ValidateSend = "preflight",
		ValidateCollect = "preflight",
		Pair = "settle",
		Settle = "settle",
		Baseline = "window",
		Warmup = "window",
		Pause = "window",
		Measure = "window",
		Stop = "window",
		Collect = "window",
		QuietSettle = "window",
		Quiet = "window",
		QuietCollect = "window",
		Attack = "security",
		Done = "end",
		SpanCalibrate = "probe",
		CallProbe = "probe",
		LabelProbe = "probe",
	}
	local SAMPLED = { Baseline = true, Measure = true, Stop = true, Quiet = true }
	local MARKERS = { BracketTurn = true, BracketRebind = true, around = true, after = true }
	local state: { [string]: { phase: string, lib: string?, op: string?, probe: any } } = {}
	local function ownerOf(path: string): string
		for _, folder in { "Adapters", "Vendor", "Generated" } do
			local lib = string.match(path, "%.Bench%." .. folder .. "%.([%w_]+)")
			if lib then
				return lib
			end
		end
		return string.match(path, "^ReplicatedStorage%.Packages%.([%w_]+)") or "harness"
	end
	-- Find the innermost script's owner. Use "marker" for the bracket's own callbacks.
	local function caller(): string
		local seen = 0
		local owner = nil
		for level = 2, 60 do
			local source, name = debug.info(level, "sn")
			if source == nil then
				break
			end
			local path = string.match(source, '^%[string "[SC]%d*:(.-)"%]$')
			if path then
				owner = owner or ownerOf(path)
				if owner ~= "harness" then
					return owner
				end
				seen += 1
				if path == "ReplicatedStorage.Bench.Shared.Measure" and MARKERS[name] then
					return "marker"
				end
				if seen >= 3 then
					break
				end
			end
		end
		return owner or "harness"
	end
	local function setPhase(label: string, op: string, msg: any)
		local s = state[label]
		local phase = PHASES[op]
		if phase == nil and op ~= "Setup" then
			return
		end
		s.op = op
		s.phase = if op == "Setup" then (if type(msg) == "table" and msg.First then "load" else "setup") else phase
		if type(msg) == "table" and type(msg.Lib) == "string" then
			s.lib = msg.Lib
		end
	end
	local function probeOf(w: any): any
		local s = state[w.label]
		if s.probe == nil then
			local rs = w.getService("ReplicatedStorage")
			local bench = w.methods.FindFirstChild(rs, "Bench")
			local shared = bench and w.methods.FindFirstChild(bench, "Shared")
			local module = shared and w.methods.FindFirstChild(shared, "Measure")
			local ok, m = pcall(w.require, module)
			s.probe = if ok and type(m) == "table" then m else false
		end
		return s.probe
	end
	local function wake(w: any, kind: string)
		local s = state[w.label]
		if not SAMPLED[s.op or ""] then
			return
		end
		local owner = caller()
		local key = `{w.label}\t{owner}\t{kind}`
		local row = wakeRows[key]
		if row == nil then
			row = { World = w.label, Owner = owner, Kind = kind, Own = 0, Other = 0 }
			wakeRows[key] = row
		end
		if s.lib == owner then
			row.Own += 1
		else
			row.Other += 1
		end
	end
	local function watch(w: any)
		state[w.label] = { phase = "start", lib = nil, op = nil, probe = nil }
		measuredFrames[w.label] = {}
		for _, name in SIGNALS do
			local sig = w.signal(w.runService, name)
			sig.Connect = function(self, fn)
				local how = debug.info(2, "n")
				if how == "Wait" then
					wake(w, `{name}:Wait`)
					return Signal.Connect(self, fn)
				end
				local s = state[w.label]
				local owner = caller()
				local key = `{w.label}\t{name}\t{owner}\t{s.phase}\t{s.lib}`
				local row = frameRows[key]
				if row == nil then
					row = {
						World = w.label,
						Signal = name,
						Owner = owner,
						Phase = s.phase,
						PhaseLib = s.lib,
						Made = 0,
						Live = 0,
						Inside = 0,
						Outside = 0,
						InOther = 0,
						InOtherLibs = {},
						Once = if how == "Once" then true else nil,
					}
					frameRows[key] = row
				end
				row.Made += 1
				row.Live += 1
				local conn = Signal.Connect(self, function(...)
					local now = state[w.label]
					if SAMPLED[now.op or ""] then
						local probe = probeOf(w)
						local open = if probe then probe.BracketOpen(name) else nil
						local active = if probe then probe.BracketLib() else nil
						if active == owner then
							if open == owner then
								row.Inside += 1
							else
								row.Outside += 1
							end
						elseif open ~= nil and owner ~= "marker" then
							row.InOther += 1
							row.InOtherLibs[open] = (row.InOtherLibs[open] or 0) + 1
						end
					end
					return fn(...)
				end)
				local disconnect = conn.Disconnect
				conn.Disconnect = function(c)
					if c.Connected then
						row.Live -= 1
					end
					return disconnect(c)
				end
				return conn
			end
		end
		local heartbeat = w.signal(w.runService, "Heartbeat")
		local fire = heartbeat.Fire
		heartbeat.Fire = function(self, ...)
			local s = state[w.label]
			if SAMPLED[s.op or ""] and s.lib then
				measuredFrames[w.label][s.lib] = (measuredFrames[w.label][s.lib] or 0) + 1
			end
			return fire(self, ...)
		end
		local taskLib = table.clone(w.globals.task)
		for _, kind in { "wait", "defer", "delay" } do
			local inner = taskLib[kind]
			taskLib[kind] = function(...)
				wake(w, `task.{kind}`)
				return inner(...)
			end
		end
		w.globals.task = table.freeze(taskLib)
		w.globals.wait = taskLib.wait
	end
	for _, w in { server, table.unpack(clients) } do
		watch(w)
	end
	frameText = function(label: string, text: string)
		if label ~= "S" then
			return
		end
		local s = state.S
		local loading = string.match(text, "^%[Bench%] loading %d+ / %d+: ([%w_]+)")
		local setting = string.match(text, "^%[Bench%] Setting up ([%w_]+) ")
		local turn, pass = string.match(text, "^%[Bench%] library %d+ / %d+ %(([^)]*)%): ([%w_]+)")
		if loading then
			s.phase, s.lib, s.op = "load", loading, nil
		elseif setting and not (s.phase == "load" and s.lib == setting) then
			s.phase, s.lib, s.op = "setup", setting, nil
		elseif turn then
			s.phase = if string.find(turn, "security", 1, true) then "security" else "turn start"
			s.lib, s.op = pass, nil
		end
	end
	local function noteOp(world: any, remote: any, label: string, fired: any)
		if type(fired[1]) == "string" and world.fullName(remote) == "ReplicatedStorage.BenchControl.Control" then
			setPhase(label, fired[1], fired[2])
		end
	end
	local fireClient, fireAllClients = server.net.fireClient, server.net.fireAllClients
	server.net.fireClient = function(world, remote, player, fired)
		local client = net.clientOfPlayer[player]
		if client then
			noteOp(world, remote, "S", fired)
			noteOp(world, remote, client.label, fired)
		end
		return fireClient(world, remote, player, fired)
	end
	server.net.fireAllClients = function(world, remote, fired)
		noteOp(world, remote, "S", fired)
		for _, client in net.clients do
			noteOp(world, remote, client.label, fired)
		end
		return fireAllClients(world, remote, fired)
	end
end

-- Copies one place subtree into the server and (for replicated services) every client,
-- pairing the copies for the network layer.
local function copyNode(luneInst, serverParent, clientParents: { any }?)
	local isLua = luneInst:IsA("LuaSourceContainer")
	local source = if isLua then luneInst.Source else nil
	if isLua and luneInst.Name == "Config" and luneInst.Parent and luneInst.Parent.Name == "Bench" then
		source = patchConfig(source)
	end
	local attrs = luneInst:GetAttributes()
	local tags = luneInst:GetTags()
	local value = nil
	if luneInst:IsA("ValueBase") then
		value = luneInst.Value
	end
	local function make(W)
		local inst = W.new(luneInst.ClassName)
		local s = W.state[inst]
		s.Name = luneInst.Name
		for k, v in attrs do
			s.attrs[k] = v
		end
		for _, t in tags do
			s.tags[t] = true
			W.tagged[t] = W.tagged[t] or {}
			table.insert(W.tagged[t], inst)
		end
		if source then
			s.props.Source = source
		end
		if value ~= nil then
			s.props.Value = value
		end
		return inst
	end
	local sInst = make(server)
	local cInsts = nil
	if clientParents then
		cInsts = {}
		for ci, w in clients do
			local cInst = make(w)
			net:pair(w, sInst, cInst)
			cInsts[ci] = cInst
		end
	end
	for _, child in luneInst:GetChildren() do
		copyNode(child, sInst, cInsts)
	end
	server.rawSetParent(sInst, serverParent)
	if cInsts then
		for ci, w in clients do
			w.rawSetParent(cInsts[ci], clientParents[ci])
		end
	end
end

for _, svc in place:GetChildren() do
	local name = svc.Name
	local sSvc = server.getService(name)
	local replicated = World.REPLICATED[name] == true
	local cSvcs = nil
	if replicated then
		cSvcs = {}
		for ci, w in clients do
			cSvcs[ci] = w.getService(name)
			net:pair(w, sSvc, cSvcs[ci], true)
		end
	end
	for _, child in svc:GetChildren() do
		if not (name == "Workspace" and (child.ClassName == "Camera" or child.ClassName == "Terrain")) then
			copyNode(child, sSvc, cSvcs)
		end
	end
end
for _, w in clients do
	net:pair(w, server.getService("Players"), w.getService("Players"), true)
	net:pair(w, server.getService("Workspace"), w.getService("Workspace"), true)
	net:pair(w, server.getService("ReplicatedStorage"), w.getService("ReplicatedStorage"), true)
end

for _, s in server.methods.GetDescendants(server.getService("ServerScriptService")) do
	local st = server.state[s]
	if st.ClassName == "Script" then
		print(`[sim] running server script {server.fullName(s)}`)
		server.runScript(s)
	end
end

local joined: { { server: any, world: any, name: string, userId: number } } = {}
local function replicatePlayer(w, sp, name: string, userId: number)
	local rp = w.new("Player")
	w.state[rp].Name = name
	w.state[rp].props.UserId = userId
	w.state[rp].props.DisplayName = name
	net:pair(w, sp, rp, true)
	w.rawSetParent(rp, w.getService("Players"))
	w.signal(w.getService("Players"), "PlayerAdded"):Fire(rp)
end

local function join(ci: number, w)
	local name = "Player" .. ci
	local sp = server.new("Player")
	server.state[sp].Name = name
	server.state[sp].props.UserId = 1000 + ci
	server.state[sp].props.DisplayName = name
	local cp = w.new("Player")
	w.state[cp].Name = name
	w.state[cp].props.UserId = 1000 + ci
	w.state[cp].props.DisplayName = name
	local gui = w.new("PlayerGui")
	w.state[gui].Name = "PlayerGui"
	w.rawSetParent(gui, cp)
	local ps = w.new("PlayerScripts")
	w.state[ps].Name = "PlayerScripts"
	w.rawSetParent(ps, cp)
	w.localPlayer = cp
	net:bindPlayer(w, sp, cp)
	w.rawSetParent(cp, w.getService("Players"))
	server.rawSetParent(sp, server.getService("Players"))
	server.signal(server.getService("Players"), "PlayerAdded"):Fire(sp)
	w.signal(w.getService("Players"), "PlayerAdded"):Fire(cp)
	for _, other in joined do
		replicatePlayer(other.world, sp, name, 1000 + ci)
		replicatePlayer(w, other.server, other.name, other.userId)
	end
	table.insert(joined, { server = sp, world = w, name = name, userId = 1000 + ci })
	local sps = w.methods.FindFirstChild(w.getService("StarterPlayer"), "StarterPlayerScripts")
	if sps then
		for _, child in w.methods.GetChildren(sps) do
			local copy = w.methods.Clone(child)
			w.rawSetParent(copy, ps)
			if w.state[copy].ClassName == "LocalScript" then
				print(`[sim] running {name} local script {w.fullName(copy)}`)
				w.runScript(copy)
			end
		end
	end
end

-- Frame loop ------------------------------------------------------------------
local DT = 1 / 60
local maxSeconds = tonumber(overrides.MaxSimSeconds or "") or 3600
local wallStart = os.clock()
local doneAt = nil
local worlds = { server }

local GENERATED_LIBS = { Blink = true, Zap = true, BlinkBlox = true, NetRayCompile = true, Courier = true }
local PACKAGE_LIBS = { Signet = true, SignetOff = true, SignetSigned = true, SignetBlake3 = true }
if next(faultNative) then
	watchNativeFault = function(label: string, text: string)
		if label ~= "S" then
			return
		end
		local lib = string.match(text, "^%[Bench%] Setting up ([%w_]+) ")
		local realms = lib and faultNative[lib]
		if not realms then
			return
		end
		local path = if PACKAGE_LIBS[lib]
			then `ReplicatedStorage.Packages.{lib}.Codec.Delta`
			elseif GENERATED_LIBS[lib] then `ReplicatedStorage.Bench.Generated.{lib}.Server`
			else `ReplicatedStorage.Bench.Vendor.{lib}.{lib}`
		local warning = `Native code generation of script ={path} failed:  Memory allocation limit reached for native `
			.. "code generation.  Script will be interpreted."
		local targets = {}
		if realms.server then
			table.insert(targets, server)
		end
		if realms.client then
			for _, w in clients do
				table.insert(targets, w)
			end
		end
		for _, w in targets do
			nativeFaults += 1
			local signal = w.signal(w.getService("LogService"), "MessageOut")
			Scheduler.defer(function()
				signal:Fire(warning, roblox.Enum.MessageType.MessageWarning)
			end)
		end
	end
end
for _, w in clients do
	table.insert(worlds, w)
end
local function liveSignals(w: any)
	for _, name in { "PreSimulation", "Stepped", "PostSimulation", "Heartbeat", "RenderStepped", "PreRender" } do
		w.signal(w.runService, name)._newestFirst = true
	end
end
if liveOrder then
	for _, w in worlds do
		liveSignals(w)
	end
	print("[sim] --engine-order live: frame signals fire newest first, PostSimulation before Heartbeat")
end

local function notServer(owner: string?): boolean
	return owner ~= "S"
end
local function onlyServer(owner: string?): boolean
	return owner == "S"
end
local function afterPreSimulation(w: any)
	if studioFrame and w == server then
		Scheduler.runTimers(onlyServer)
		Scheduler.runDeferred()
	end
end
local function flushOutput(w: any)
	local queue = lateOutput[w.label]
	if queue == nil or #queue == 0 then
		return
	end
	lateOutput[w.label] = {}
	for _, item in queue do
		item.signal:Fire(item.text, item.kind)
	end
	Scheduler.runDeferred()
end

local noStepSeeds: { [any]: number } = {}
local noStepFrames, stepFrames = 0, 0
local function skipsStep(w: any): boolean
	if noStepShare <= 0 or (w == server and not noStepServer) then
		return false
	end
	local seed = noStepSeeds[w] or (20261019 + #w.label * 7919 + string.byte(w.label, -1))
	seed = seed * 16807 % 2147483647
	noStepSeeds[w] = seed
	local skip = seed / 2147483647 < noStepShare
	if skip then
		noStepFrames += 1
	else
		stepFrames += 1
	end
	return skip
end

local lastRender: { [any]: number } = {}
local function leave(ci: number)
	local w = clients[ci]
	local sp = net.playerOf[w]
	if sp then
		server.signal(server.getService("Players"), "PlayerRemoving"):Fire(sp)
		for _, other in joined do
			local ow = other.world
			local copy = if ow ~= w and net.toClient[ow] then net.toClient[ow][sp] else nil
			if copy then
				ow.signal(ow.getService("Players"), "PlayerRemoving"):Fire(copy)
				ow.methods.Destroy(copy)
			end
		end
	end
	net:removeClient(w)
	if sp then
		server.methods.Destroy(sp)
	end
	Scheduler.dropOwner(w.label)
	for k = #joined, 1, -1 do
		if joined[k].world == w then
			table.remove(joined, k)
		end
	end
	table.remove(worlds, table.find(worlds, w) :: number)
	clients[ci] = nil
	lastRender[w] = nil
	noStepSeeds[w] = nil
	lateOutput[w.label] = nil
	leak.Worlds[w] = true
	leak.WorldsGone += 1
end

local function rejoin(ci: number)
	leak.Incarnation += 1
	local label = `C{ci}.{leak.Incarnation}`
	local w = World.new({
		label = label,
		isServer = false,
		out = sink(label),
		liveCode = liveCode,
		traceLabels = traceLabels,
	})
	net:addClient(w)
	net:pair(w, server.game, w.game, true)
	net:mirrorClient(w)
	clients[ci] = w
	table.insert(worlds, w)
	if liveOrder then
		liveSignals(w)
	end
	join(ci, w)
	leak.Rejoins += 1
end

-- Change leak check membership before any delivery in the frame.
local function leakStep()
	if leak.LeaveAt and Scheduler.now >= leak.LeaveAt then
		leak.LeaveAt = nil
		leak.Leaves += 1
		local sp = net.playerOf[clients[LEAK_CHURNER]]
		if sp then
			leak.Departed[sp] = leak.Leaves
		end
		leave(LEAK_CHURNER)
		leak.RejoinAt = Scheduler.now + LEAK_REJOIN_AFTER
		print(`[sim] --leak-check: client {LEAK_CHURNER} left ({leak.Leaves} / {LEAK_CYCLES}) at {Scheduler.now} s`)
	elseif leak.RejoinAt and Scheduler.now >= leak.RejoinAt then
		leak.RejoinAt = nil
		rejoin(LEAK_CHURNER)
		print(`[sim] --leak-check: client {LEAK_CHURNER} rejoined at {Scheduler.now} s`)
	end
end
local function leakAllLeave()
	leak.AllLeft = true
	for ci = 1, nClients do
		if clients[ci] then
			leave(ci)
		end
	end
	print(`[sim] --leak-check: every client left at {Scheduler.now} s`)
end

local frame = 0
local renderedFrames, skippedRenders = 0, 0
local MessageError = roblox.Enum.MessageType.MessageError
while true do
	frame += 1
	currentFrame = frame
	Scheduler.frame = frame
	Scheduler.step(DT)
	if frame == 3 then
		for ci, w in clients do
			join(ci, w)
		end
	end
	if leak then
		leakStep()
		if doneAt and not leak.AllLeft and frame - doneAt >= LEAK_ALL_LEAVE_AFTER * 60 then
			leakAllLeave()
		end
	end
	resumedAt = Scheduler.clock()
	net:deliver()
	Scheduler.runDeferred()
	-- Studio frame order resumes server timers after PreSimulation.
	resumedAt = Scheduler.clock()
	Scheduler.runTimers(if studioFrame then notServer else nil)
	Scheduler.runDeferred()
	local throttling = renderEvery > 1 and Scheduler.now >= renderFrom and Scheduler.now < renderUntil
	for ci, w in clients do
		if throttling and (renderClients == nil or renderClients[ci]) and frame % renderEvery ~= 0 then
			skippedRenders += 1
			continue
		end
		local dt = Scheduler.now - (lastRender[w] or (Scheduler.now - DT))
		lastRender[w] = Scheduler.now
		renderedFrames += 1
		w.signal(w.runService, "RenderStepped"):Fire(dt)
		if liveOrder then
			Scheduler.runDeferred()
		end
		w.signal(w.runService, "PreRender"):Fire(dt)
		if liveOrder then
			Scheduler.runDeferred()
		end
	end
	-- The server logs one injected error per active frame.
	if fault.Active then
		fault.Errors += 1
		server
			.signal(server.getService("LogService"), "MessageOut")
			:Fire("[sim fault] injected server error", MessageError)
	end
	Scheduler.runDeferred()
	for _, w in worlds do
		if skipsStep(w) then
			-- Only Heartbeat fires in a frame without a simulation step.
			w.signal(w.runService, "Heartbeat"):Fire(DT)
			Scheduler.runDeferred()
			flushOutput(w)
			continue
		end
		if liveOrder then
			-- Live order runs deferred work before the next signal.
			w.signal(w.runService, "PreSimulation"):Fire(DT)
			Scheduler.runDeferred()
			afterPreSimulation(w)
			w.signal(w.runService, "Stepped"):Fire(Scheduler.now, DT)
			Scheduler.runDeferred()
			w.signal(w.runService, "PostSimulation"):Fire(DT)
			Scheduler.runDeferred()
			w.signal(w.runService, "Heartbeat"):Fire(DT)
			Scheduler.runDeferred()
			flushOutput(w)
			continue
		end
		w.signal(w.runService, "PreSimulation"):Fire(DT)
		if studioFrame then
			Scheduler.runDeferred()
			afterPreSimulation(w)
		end
		w.signal(w.runService, "Stepped"):Fire(Scheduler.now, DT)
		w.signal(w.runService, "Heartbeat"):Fire(DT)
		w.signal(w.runService, "PostSimulation"):Fire(DT)
		Scheduler.runDeferred()
		flushOutput(w)
	end
	net:endFrame(DT)
	if done and not doneAt then
		doneAt = frame
		-- After the run, record every remote that still fires to detect idle traffic.
		net.idleProbe = true
	end
	if doneAt and frame - doneAt > (if leak then LEAK_SETTLE * 60 else 180) then
		break
	end
	if Scheduler.now > maxSeconds then
		print("[sim] stopping: MaxSimSeconds reached")
		break
	end
	if stallLineAt and not doneAt and frame - stallLineAt > 120 then
		print("[sim] stopping: 120 frames after the stall guard's line without a Done record (--stall-kills-waits)")
		break
	end
end

local idle = {}
for key, n in net.idleFires do
	table.insert(idle, `{key}: {n} fires in 3 s after the run`)
end
table.sort(idle)
if #idle > 0 then
	print("[sim] idle traffic after the run (libraries that keep sending once loaded):")
	for _, line in idle do
		print("    " .. line)
	end
end
fs.writeDir(outDir)
fs.writeFile(outDir .. "/sim_bench_lines.txt", table.concat(benchLines, "\n") .. "\n")
fs.writeFile(outDir .. "/sim_output.txt", table.concat(lines, "\n") .. "\n")
if traceProgress then
	fs.writeFile(outDir .. "/sim_progress.txt", table.concat(progressLines, "\n") .. "\n")
end
if traceControl then
	fs.writeFile(outDir .. "/sim_control.txt", table.concat(controlLines, "\n") .. "\n")
end
if traceLabels then
	local byWorld = {}
	for _, w in worlds do
		byWorld[w.label] = w.labels
	end
	fs.writeFile(outDir .. "/sim_labels.json", serde.encode("json", byWorld, false) .. "\n")
end
if traceSends then
	local list = {}
	for _, row in sendRows do
		table.insert(list, row)
	end
	fs.writeFile(outDir .. "/sim_sends.json", serde.encode("json", list, false) .. "\n")
	local clientList = {}
	for _, row in clientSendRows do
		table.insert(clientList, row)
	end
	fs.writeFile(outDir .. "/sim_client_sends.json", serde.encode("json", clientList, false) .. "\n")
end
if traceFrames then
	local connections, wakers = {}, {}
	for _, row in frameRows do
		table.insert(connections, row)
	end
	for _, row in wakeRows do
		table.insert(wakers, row)
	end
	fs.writeFile(
		outDir .. "/sim_frames.json",
		serde.encode("json", { Connections = connections, Wakers = wakers, Frames = measuredFrames }, false) .. "\n"
	)
end
local errorLog = table.create(#Scheduler.errorLog)
for k, msg in Scheduler.errorLog do
	errorLog[k] = clip(msg)
end
fs.writeFile(outDir .. "/sim_errors.txt", table.concat(errorLog, "\n\n") .. "\n")
if captureOn then
	-- Restore the server log from client one's complete segments in order and mark any
	-- gaps.
	local last = 0
	for seq in heldSegments do
		last = math.max(last, seq)
	end
	local out, held = {}, 0
	for seq = 1, last do
		local seg = heldSegments[seq]
		local complete = seg ~= nil
		if seg then
			for part = 1, seg.total do
				complete = complete and seg.parts[part] ~= nil
			end
		end
		if not complete then
			table.insert(out, `[sim] segment {seq} did not arrive whole\n`)
			continue
		end
		held += 1
		local pieces = {}
		for part = 1, seg.total do
			local data = seg.parts[part]
			table.insert(pieces, if type(data) == "buffer" then buffer.tostring(data) else tostring(data))
		end
		local text = table.concat(pieces)
		table.insert(out, if seg.packed then serde.decompress("zstd", text) else text)
	end
	fs.writeFile(outDir .. "/sim_client_log.txt", table.concat(out))
	print(`[sim] --capture: client 1 holds {held} of {last} log segments ({outDir}/sim_client_log.txt)`)
	if firstEarlyEnd then
		-- The Log button can use only segments through the first EarlyEnd when the run
		-- stops.
		local upTo = table.concat(out, "", 1, math.min(firstEarlyEnd, #out))
		local function has(needle: string): string
			return if string.find(upTo, needle, 1, true) then "yes" else "no"
		end
		print(
			`[sim] --capture: up to the first segment marked EarlyEnd ({firstEarlyEnd}): EndedEarly record `
				.. `{has('"Type":"EndedEarly"')}, Done record {has('"Type":"Done"')}, stall guard lines `
				.. has("[Bench] stall guard:")
		)
	end
end
if stallKillsWaits then
	print(
		`[sim] --stall-kills-waits: {Scheduler.droppedTimers} server timer resumptions dropped after the stall guard's line`
	)
end
if scriptTimeout then
	print(`[sim] --script-timeout {scriptTimeout}: {timeouts} server calls cut off (buffer.create, later callbacks)`)
end
if liveCode then
	local count =
		{ scripts = server.liveCode.scripts, native = server.liveCode.native, fallback = server.liveCode.fallback }
	for _, w in clients do
		count.scripts += w.liveCode.scripts
		count.fallback += w.liveCode.fallback
	end
	print(
		`[sim] --code live: {count.scripts} scripts compiled as a live game's ({count.native} with native code, on the `
			.. `server), {count.fallback} kept their environment`
	)
end
print(
	`[sim] virtual {math.floor(Scheduler.now)} s in {math.floor((os.clock() - wallStart) * 10) / 10} s wall, {frame} frames, `
		.. `{Scheduler.errors} script errors, {counts.warn} warnings, {#benchLines} @@BENCH lines, {net.dropped} dropped events`
)
print(`[sim] wrote {outDir}/sim_output.txt, sim_bench_lines.txt, sim_errors.txt`)
if renderEvery > 1 then
	print(`[sim] --render-every {renderEvery}: {renderedFrames} client renders, {skippedRenders} skipped`)
end
if faultLib then
	print(`[sim] --fault-errors {faultLib}@{faultScenario}: {fault.Errors} injected server errors`)
end
if next(faultNative) then
	print(`[sim] --fault-native: {nativeFaults} native code failure warnings injected`)
end
if net.netStats then
	local n = net.netStats
	print(
		`[sim] --net {netSpec}: {n.Batches} frame sends, {n.Packets} packets; reliable packets lost and resent: `
			.. `{n.LostReliable}; unreliable packets lost: {n.LostUnreliable} ({n.DroppedItems} items dropped)`
	)
end
if reorder then
	print(`[sim] --reorder {reorder.Pct},{reorder.Hold}: {net.netStats.Reordered} unreliable items held`)
end
if noStepShare > 0 then
	print(
		`[sim] --no-step-share {noStepShare}: {noStepFrames} frames without a simulation step, {stepFrames} with one `
			.. `({if noStepServer then "server and clients" else "clients"})`
	)
end
if not done then
	print("[sim] the orchestrator did not finish")
	process.exit(1)
end

if leak then
	local leakState = leak
	local keepAlive = { server, net }
	local logs = { lines = lines, bench = benchLines }
	local scenarioList = overrides.Scenarios
	local function settledKB(): number
		local low = math.huge
		for round = 0, 3 do
			local sentinel = setmetatable({ {} }, { __mode = "v" })
			while sentinel[1] ~= nil do
				local _junk = table.create(16, 0)
				if round > 0 then
					local c = collectgarbage("count")
					if c < low then
						low = c
					end
				end
			end
		end
		return low
	end
	local function logKB(): number
		local bytes = 0
		for _, line in logs.lines do
			bytes += #line + 48
		end
		bytes += #logs.bench * 16
		for _, msg in Scheduler.errorLog do
			bytes += #msg + 48
		end
		return bytes / 1024
	end
	local function departed(): (number, { number })
		local n, cycles = 0, {}
		for _, cycle in leakState.Departed do
			n += 1
			table.insert(cycles, cycle)
		end
		table.sort(cycles)
		return n, cycles
	end
	local function worldsKept(): number
		local n = 0
		for _ in leakState.Worlds do
			n += 1
		end
		return n
	end
	local function round1(x: number): number
		return math.floor(x * 10 + 0.5) / 10
	end
	local function median(xs: { number }): number
		local sorted = table.clone(xs)
		table.sort(sorted)
		local n = #sorted
		return if n % 2 == 1 then sorted[(n + 1) // 2] else (sorted[n // 2] + sorted[n // 2 + 1]) / 2
	end
	local function measure()
		local samples = table.create(LEAK_SAMPLES)
		for k = 1, LEAK_SAMPLES do
			samples[k] = settledKB()
		end
		local mid = median(samples)
		local deviations = table.create(LEAK_SAMPLES)
		for k, x in samples do
			deviations[k] = math.abs(x - mid)
		end
		local spread = 1.4826 * median(deviations)
		local own = logKB()
		local retained, cycles = departed()
		local kept = worldsKept()
		for k, x in samples do
			samples[k] = round1(x - own)
		end
		local rec = {
			Type = "LeakSim",
			Lib = onlyName,
			Version = leakState.Version,
			Kind = leakState.Kind,
			Cycles = LEAK_CYCLES,
			Departed = leakState.Leaves,
			Retained = retained,
			RetainedCycles = cycles,
			Rejoins = leakState.Rejoins,
			RejoinsAdmitted = leakState.Admitted,
			RejoinErrors = if #leakState.RejoinErrors > 0 then leakState.RejoinErrors else nil,
			SetupFailed = leakState.SetupFailed,
			WorldsGone = leakState.WorldsGone,
			WorldsKept = kept,
			HeapKB = round1(mid - own),
			HeapSpreadKB = round1(spread),
			HeapSamplesKB = samples,
			LogKB = round1(own),
			SettleSeconds = LEAK_SETTLE,
			Scenarios = scenarioList,
		}
		local json = serde.encode("json", rec, false)
		fs.writeFile(outDir .. "/sim_leak.json", json .. "\n")
		local line = "[sim] @@BENCH " .. json
		table.insert(benchLines, line)
		table.insert(lines, line)
		fs.writeFile(outDir .. "/sim_bench_lines.txt", table.concat(benchLines, "\n") .. "\n")
		fs.writeFile(outDir .. "/sim_output.txt", table.concat(lines, "\n") .. "\n")
		print(
			`[sim] --leak-check: {onlyName}: {retained} of {leakState.Leaves} departed players still held, {kept} of `
				.. `{leakState.WorldsGone} departed client worlds kept, settled heap {rec.HeapKB} KB (spread `
				.. `{rec.HeapSpreadKB}; this script's logs {rec.LogKB} KB taken out), rejoins admitted `
				.. `{leakState.Admitted} of {leakState.Rejoins}`
		)
		local _ = keepAlive
	end
	require("@lune/task").defer(measure)
end
