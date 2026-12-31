--!nonstrict
-- Compares the require graph, CPU cost and resource use of Off and Integrity modes. Run
-- `lune run lune/check-off [--only=graph,cpu,exact] [--rounds=6] [--keep=<dir>]
-- [--json=out.json]`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Tools = require("./lib/Tools")
local PerfSuite = require("./lib/PerfSuite")
local Ledger = require("./lib/Ledger")
local Bundle = require("./bundle")
local args = require("./lib/Args")()

local parts = { graph = true, cpu = true, exact = true }
local rounds = 6
local keep: string? = nil
local jsonPath: string? = nil
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "only" then
		parts = {}
		for name in string.gmatch(value, "[^,]+") do
			assert(name == "graph" or name == "cpu" or name == "exact", "--only takes graph, cpu and exact")
			parts[name] = true
		end
	elseif key == "rounds" then
		rounds = assert(tonumber(value), "--rounds must be a number")
	elseif key == "keep" then
		keep = value
	elseif key == "json" then
		jsonPath = value
	else
		error(`unknown argument {arg} (use --only=graph,cpu,exact --rounds= --keep= --json=)`)
	end
end

-- Include startup cases and benchmarks that read _G.SignetBench.Mode for their
-- simulations.
local CPU_CASES = "Hot:,Startup:,CallPath:,Receive:,Scaling:,DrainRun:,SendStruct:,FlushAfterSend:"
local MUST_BE_FASTER = {
	{
		What = "server flush with records",
		Cases = {
			"CallPath: server flush, one S1 snapshot, cold, signed S2C",
			"FlushAfterSend: server Net.Flush after one FireAll: S1 100 entities (B), cold, signed S2C",
			"FlushAfterSend: server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), cold, signed S2C",
		},
		Filter = { "one S1 snapshot", "S1 100 entities (B)", "S11 one of 100 events (unicast copy)" },
	},
	{
		What = "client receive",
		Cases = { "CallPath: client receive S1 (OnB), cold, signed S2C" },
		Filter = { "client receive S1" },
	},
	{
		What = "server receive",
		Cases = {
			"Receive: OnR: 1 small record (u8, f32)",
			"Receive: OnR: 8 movement structs",
			"Receive: OnR: 20 small records",
			"Hot: S7 burst: server OnR of the burst (per event)",
		},
		Filter = { "Receive: OnR", "server OnR of the burst" },
	},
	{
		What = "client flush",
		Cases = {
			"DrainRun: burst 1000, 1-byte id: client flush per burst",
			"DrainRun: frame of 20, 1-byte id: client flush per frame",
			"DrainRun: burst 1000, t.Unknown (generic charge): client flush per burst",
		},
		Filter = { "1-byte id: client flush", "t.Unknown (generic charge)" },
	},
	{
		What = "join",
		Cases = { "Startup: join: AddPlayer to Ready in a running server" },
		Filter = { "AddPlayer to Ready" },
	},
}
local CPU_MODES = { "studio", "interp" }
local STARTUP_COUNTS = { "ReadyFrames", "HandshakeBytes", "FirstEventFrames" }
local SECURITY_FOLDERS = { "Security", "Crypto" } -- security folder names

local started = os.clock()
local source = PerfSuite.TreeHash(".")
local runDir = keep or `.cache/perfgate/off/{os.time()}-{math.random(1, 999999)}`
for _, dir in { ".cache", ".cache/perfgate", ".cache/perfgate/off", runDir } do
	if not fs.isDir(dir) then
		fs.writeDir(dir)
	end
end

type Row = { Part: string, Name: string, Off: any, Integrity: any, Ok: boolean, Note: string? }
local rows: { Row } = {}
local broken: { string } = {} -- parts that could not run

local function row(part: string, name: string, off: any, integrity: any, ok: boolean, note: string?)
	table.insert(rows, { Part = part, Name = name, Off = off, Integrity = integrity, Ok = ok, Note = note })
end

local lune = Tools.Path("lune")
type Job = { Name: string, Done: boolean, Code: number, Log: string }
local jobs: { [string]: Job } = {}

local function spawnTool(name: string, script: string, toolArgs: { string })
	local job: Job = { Name = name, Done = false, Code = -1, Log = "" }
	jobs[name] = job
	task.spawn(function()
		local argv = { "run", script, "--" }
		for _, a in toolArgs do
			table.insert(argv, a)
		end
		local ok, result = pcall(process.exec, lune, argv)
		if ok then
			job.Code = result.code
			job.Log = (result.stdout or "") .. (result.stderr or "")
		else
			job.Log = tostring(result)
		end
		fs.writeFile(`{runDir}/{name}.log`, job.Log)
		job.Done = true
	end)
end

local function await(name: string): Job
	local job = jobs[name]
	while not job.Done do
		task.wait(0.1)
	end
	return job
end

local function readJson(name: string, path: string): any
	local job = await(name)
	if not fs.isFile(path) then
		table.insert(
			broken,
			`{name}: exit code {job.Code} and no {path} (its output: {runDir}/{name}.log):\n{string.sub(job.Log, -1200)}`
		)
		return nil
	end
	return serde.decode("json", fs.readFile(path))
end

local host = PerfSuite.Host(".", ".")

if parts.graph then
	spawnTool("native", "lune/check-native", { `--json={runDir}/native.json` })
end
if parts.cpu then
	for i, mode in CPU_MODES do
		if i > 1 then
			-- Give the first run time to prepare its hosts and project files.
			task.wait(2)
		end
		spawnTool(`cpu-{mode}`, "lune/perf-ab", {
			".",
			".",
			"--b-set=Mode=Off",
			`--mode={mode}`,
			`--rounds={rounds}`,
			"--subs=2",
			"--target-ms=2",
			`--case={CPU_CASES}`,
			`--json={runDir}/cpu-{mode}.json`,
		})
	end
end
if parts.exact then
	spawnTool("loopback", "lune/check-loopback", { `--json={runDir}/loopback.json` })
	spawnTool("perf", "lune/check-perf", { "--only=startup", "--rounds=1", `--json={runDir}/perf.json` })
	spawnTool(
		"wire",
		"lune/check-wire",
		{ "--libs=Signet,SignetOff,SignetSigned", "--alone", "--no-check", `--json={runDir}/wire.json` }
	)
end

local PHASES = { "require", "define", "start", "preload", "join", "traffic", "hostile", "leave", "stop" }

local function defineGraph(Net)
	local t = Net.T
	return Net.Define("OffGraph", {
		Up = Net.ToServer(t.Struct({ a = t.U8, b = t.F32 })),
		UpU = Net.ToServer(t.U16, { Delivery = "Unreliable" }),
		Down = Net.ToClient(t.Struct({ a = t.U8, b = t.F32 })),
		DownU = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
		Pos = Net.ToClient(t.U16, { Delivery = "Latest" }),
		Snap = Net.ToClient(t.Struct({ a = t.U8 }), { Broadcast = "Always" }),
		Drift = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
		Ask = Net.Call(t.U8, t.U8),
		Level = Net.Value(t.U8, { Default = 3 }),
	}, { Audience = "Everyone" })
end

-- Records the cumulative set of modules loaded in one profile mode by side and phase.
local function graphOf(profileMode: string): { [string]: { [string]: { [string]: boolean } } }
	local pkg = host.Game.ReplicatedStorage.Packages.Signet
	local testkit = host.Game.ReplicatedStorage.DevPackages.SignetTest
	local prefix = pkg:GetFullName() .. "."
	local profiles = { server = {}, client = {} }
	local marks = { server = {}, client = {} }
	local function mark(side: string, phase: string)
		marks[side][phase] = #profiles[side]
	end

	local serverScope = Bundle.Scope(host, { Native = "Directive", Profile = profiles.server })
	local NetA = serverScope.Require(pkg)
	mark("server", "require")
	local SignetTest = serverScope.Require(testkit)
	local MockNet = serverScope.Require(testkit.MockNet)
	local bundleA = defineGraph(NetA)
	local _ = bundleA.Server
	mark("server", "define")
	local sim = SignetTest.Loopback(
		bundleA,
		{ Mode = profileMode, Players = 0, Manual = true, Conditions = { Latency = 0.05 } }
	)
	local mock = sim._MockNet
	local srt = sim._ServerRuntime
	srt.Studio = false
	local function step()
		MockNet.Step(mock)
		local errors = MockNet.TakeErrors(mock)
		if errors[1] ~= nil then
			error(`check-off: graph ({profileMode}): a sim thread errored: {errors[1]}`, 0)
		end
	end
	for _ = 1, 5 do
		step()
	end
	mark("server", "start")
	mark("server", "preload")

	local clientScope = Bundle.Scope(host, { Native = "Directive", Profile = profiles.client })
	local NetB = clientScope.Require(pkg)
	mark("client", "require")
	local RuntimeB = NetB._Internal.Runtime
	local recordB = NetB._Internal.BundleRecord(defineGraph(NetB))
	mark("client", "define")
	local player = MockNet.AddPlayer(mock, { LoadDelay = 0 })
	local seams = MockNet.ClientSeams(mock, player)
	local crt = RuntimeB.New({
		Realm = "Client",
		Name = "C",
		Default = false,
		Transport = seams.Transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	})
	RuntimeB.Register(crt, recordB)
	crt.Studio = false
	local faces = NetB._Internal.Faces.Build(crt, recordB, "Client")
	mark("client", "start")
	local got = {}
	for _, name in { "Down", "DownU", "Pos", "Snap", "Drift" } do
		faces[name].On(function()
			got[name] = true
		end)
	end
	faces.Level.Observe(function(v)
		if v == 9 then
			got.Level = true
		end
	end)
	sim.Server.Up.On(function()
		got.Up = true
	end)
	sim.Server.UpU.On(function()
		got.UpU = true
	end)
	sim.Server.Ask.Handle(function(_, v)
		return v + 1
	end)
	local clientStarted = false
	MockNet.Spawn(mock, function()
		RuntimeB.Preload(crt, function()
			return true
		end)
		mark("client", "preload")
		RuntimeB.Start(crt)
		clientStarted = true
	end)
	local ready = false
	for _ = 1, 900 do
		step()
		if
			clientStarted
			and crt.State == "Started"
			and RuntimeB.IsReady(crt, nil)
			and NetA._Internal.Runtime.IsReady(srt, player)
		then
			ready = true
			break
		end
	end
	assert(ready, `check-off: graph ({profileMode}): not Ready in 900 frames`)
	mark("client", "join")
	mark("server", "join")
	local answer = nil
	MockNet.Spawn(mock, function()
		answer = faces.Ask.Invoke(41)
	end)
	faces.Up.Fire({ a = 1, b = 2 })
	faces.UpU.Fire(7)
	sim.Server.Down.Fire(player, { a = 1, b = 2 })
	sim.Server.DownU.Fire(player, 3)
	sim.Server.Pos.Fire(player, 4)
	sim.Server.Snap.FireAll({ a = 1 })
	sim.Server.Drift.FireAll(5)
	sim.Server.Level.Set(9)
	for _ = 1, 30 do
		step()
	end
	for _, name in { "Up", "UpU", "Down", "DownU", "Pos", "Snap", "Drift", "Level" } do
		assert(got[name], `check-off: graph ({profileMode}): {name} was not delivered`)
	end
	assert(answer == 42, `check-off: graph ({profileMode}): the call returned {answer}`)
	mark("client", "traffic")
	mark("server", "traffic")
	-- Neither side should raise on input from a client or a corrupted frame.
	for _, lane in { "H", "R", "B", "U", "V" } do
		for _, size in { 0, 1, 7, 64, 300 } do
			local junk = buffer.create(size)
			for i = 0, size - 1 do
				buffer.writeu8(junk, i, (i * 37 + size) % 256)
			end
			MockNet.Deliver(mock, player, lane, junk) -- same path as sim.Inject
		end
		MockNet.Deliver(mock, player, lane, "not a buffer", 1, nil)
	end
	step()
	for _, name in { "Up", "UpU", "Ask" } do
		local member = recordB.ByPath[name]
		local ms = RuntimeB.Member(crt, member)
		local body = buffer.create(1)
		buffer.writeu8(body, 0, 0xFF)
		if name == "Ask" then
			RuntimeB.AppendRawCall(crt, ms, body, 1, nil, nil)
		else
			RuntimeB.AppendRaw(crt, ms, body, 1, nil, if name == "Up" then "R" else "U")
		end
	end
	MockNet.InjectCorrupt(mock, player, "R", function(frame: buffer)
		for i = 0, buffer.len(frame) - 1 do
			buffer.writeu8(frame, i, bit32.bxor(buffer.readu8(frame, i), 0x5A))
		end
	end)
	sim.Server.Down.Fire(player, { a = 2, b = 3 })
	for _ = 1, 10 do
		step()
	end
	mark("client", "hostile")
	mark("server", "hostile")
	MockNet.RemovePlayer(mock, player)
	for _ = 1, 30 do
		step()
	end
	mark("client", "leave")
	mark("server", "leave")
	MockNet.Close(mock) -- game:BindToClose
	RuntimeB.Stop(crt)
	sim.Destroy()
	mark("client", "stop")
	mark("server", "stop")

	local out = {}
	for side, profile in profiles do
		out[side] = {}
		local set = {}
		local from = 0
		for _, phase in PHASES do
			local to = marks[side][phase] or from
			for i = from + 1, to do
				local name = profile[i].Name
				if string.sub(name, 1, #prefix) == prefix then
					set[string.sub(name, #prefix + 1)] = true
				elseif name == pkg:GetFullName() then
					set["(init)"] = true
				end
			end
			from = to
			out[side][phase] = table.clone(set)
		end
	end
	return out
end

-- Converts a package name such as Codec.Reader to a source path such as
-- src/Codec/Reader.luau.
local function srcPath(name: string, units: { [string]: number }): string
	if name == "(init)" then
		return "src/init.luau"
	end
	local base = "src/" .. string.gsub(name, "%.", "/")
	if units[base .. ".luau"] == nil and units[base .. "/init.luau"] ~= nil then
		return base .. "/init.luau"
	end
	return base .. ".luau"
end

local function inSecurity(name: string): boolean
	for _, folder in SECURITY_FOLDERS do
		-- Match the folder's init module as well as modules inside it.
		if name == folder or string.sub(name, 1, #folder + 1) == folder .. "." then
			return true
		end
	end
	return false
end

local function sortedKeys(set: { [string]: any }): { string }
	local out = {}
	for key in set do
		table.insert(out, key)
	end
	table.sort(out)
	return out
end

if parts.graph then
	local okGraph, graphs = pcall(function()
		return { Integrity = graphOf("Integrity"), Off = graphOf("Off") }
	end)
	local native = readJson("native", `{runDir}/native.json`)
	if not okGraph then
		table.insert(broken, `graph: {graphs}`)
	elseif native ~= nil then
		local units = native.Units or {}
		local function unitsOf(set: { [string]: boolean }): number
			local sum = 0
			for name in set do
				sum += units[srcPath(name, units)] or 0
			end
			return sum
		end
		for _, side in { "server", "client" } do
			for _, phase in PHASES do
				local off, integrity = graphs.Off[side][phase], graphs.Integrity[side][phase]
				local security, extra = {}, {}
				for name in off do
					if inSecurity(name) then
						table.insert(security, name)
					end
					if not integrity[name] then
						table.insert(extra, name)
					end
				end
				table.sort(security)
				table.sort(extra)
				local offCount, intCount = #sortedKeys(off), #sortedKeys(integrity)
				row(
					"graph",
					`{side} by {phase}: Off requires no security module`,
					#security,
					"-",
					#security == 0,
					if #security > 0 then table.concat(security, ", ") else nil
				)
				row(
					"graph",
					`{side} by {phase}: modules (Off's within Integrity's)`,
					offCount,
					intCount,
					#extra == 0,
					if #extra > 0 then "Off only: " .. table.concat(extra, ", ") else nil
				)
				local offUnits, intUnits = unitsOf(off), unitsOf(integrity)
				row("graph", `{side} by {phase}: native code units`, offUnits, intUnits, offUnits <= intUnits)
			end
		end
	end
end

local function frameList(text: string): { number }
	local out = {}
	for n in string.gmatch(text, "-?%d+") do
		table.insert(out, tonumber(n) :: number)
	end
	return out
end

if parts.exact then
	local loopback = readJson("loopback", `{runDir}/loopback.json`)
	if loopback ~= nil then
		local frames = loopback.Measured.Frames or {}
		local memory = loopback.Measured.Memory or {}
		local frameRows, memoryRows = 0, 0
		for _, key in sortedKeys(frames) do
			local case = string.match(key, "^Integrity: (.+)$")
			if case == nil then
				continue
			end
			frameRows += 1
			local off = frames["Off: " .. case]
			if off == nil then
				row("frames", case, "-", frames[key], false, "no Off row")
				continue
			end
			local a, b = frameList(off), frameList(frames[key])
			local ok = #a == #b
			for i, n in a do
				if n < 0 or b[i] == nil or (b[i] >= 0 and n > b[i]) then
					ok = false
				end
			end
			row("frames", case, off, frames[key], ok)
		end
		for _, key in sortedKeys(memory) do
			if string.sub(key, 1, 5) == "Off: " then
				continue
			end
			memoryRows += 1
			local off, integrity = memory["Off: " .. key], memory[key]
			if off == nil then
				row("memory", key, "-", integrity, false, "no Off row")
				continue
			end
			-- Per-define and per-server-face figures use two simulations and divide by
			-- 90, so allow for noise. Compare single-simulation player costs without
			-- that allowance.
			local perDefinition = string.find(key, "per definition", 1, true) ~= nil
				or string.find(key, "per server face", 1, true) ~= nil
			local limit = if perDefinition then Ledger.MemoryLimit(integrity) else integrity
			row("memory", key, off, integrity, off <= limit, if perDefinition then `limit {limit}` else nil)
		end
		if frameRows == 0 or memoryRows == 0 then
			table.insert(broken, `loopback: {frameRows} frame rows and {memoryRows} memory rows measured`)
		end
	end

	local perf = readJson("perf", `{runDir}/perf.json`)
	if perf ~= nil then
		local startup = perf.Measured.Startup or {}
		for _, name in STARTUP_COUNTS do
			local off, integrity = startup["off." .. name], startup[name]
			if off == nil or integrity == nil then
				table.insert(broken, `perf: no {name} for both modes`)
				continue
			end
			row("startup", name, off, integrity, off <= integrity)
		end
		local offModules = startup["off.CryptoModules"] or startup["off.SecurityModules"]
		local intModules = startup.CryptoModules or startup.SecurityModules
		if offModules == nil then
			table.insert(broken, "perf: no CryptoModules count for Mode Off")
		else
			row("startup", "security modules required (Off: none)", offModules, intModules or "-", offModules == 0)
		end
	end

	local WIRE_DIRECTION = {
		EntitiesMoving20 = "S2C",
		EntitiesMoving60 = "S2C",
		EntitiesStatic = "S2C",
		Booleans = "S2C",
		StateCrowd = "S2C",
		StateKeyed = "S2C",
		MixedStrings = "Both",
		InstanceRefs = "Both",
		ManyEvents = "Both",
		LargePayload = "Both",
		SmallEvents = "C2S",
		SmallEventsStress = "C2S",
		Burst = "C2S",
		RpcRoundTrip = "RPC",
	}
	local wire = readJson("wire", `{runDir}/wire.json`)
	if wire ~= nil then
		local bytes, lossy = wire.Bytes or {}, wire.Lossy or {}
		-- Treat a drop in any figure as a drop for the scenario.
		local function dropped(run: string, lib: string, scenario: string): boolean
			for _, field in { "BytesPerMsg", "BytesPerMsgUp" } do
				if lossy[`{run} | {lib} | {scenario} | {field}`] then
					return true
				end
			end
			return false
		end
		-- Include every measured figure and every baseline figure, even if both runs
		-- lack a reading.
		local keys = {}
		local baselineWire = if fs.isFile(Ledger.FILES.wire)
			then serde.decode("json", fs.readFile(Ledger.FILES.wire)).Bytes or {}
			else {}
		for _, source in { bytes, baselineWire } do
			for key in source do
				local run, lib, rest = string.match(key, "^(%w+) | (%w+) | (.+)$")
				if lib == "Signet" or lib == "SignetOff" then
					keys[`{run} | {rest}`] = true
				end
			end
		end
		local count = 0
		for _, name in sortedKeys(keys) do
			local run, rest = string.match(name, "^(%w+) | (.+)$")
			local scenario, field = string.match(rest, "^(.-) | (.+)$")
			count += 1
			local direction = WIRE_DIRECTION[scenario]
			if direction == nil then
				table.insert(broken, `wire: {scenario} has no direction in WIRE_DIRECTION`)
				continue
			end
			local s2c = field ~= "BytesPerMsgUp" and (direction == "S2C" or direction == "Both")
			local against = if s2c then "SignetSigned" else "Signet"
			local off, integrity = bytes[`{run} | SignetOff | {rest}`], bytes[`{run} | {against} | {rest}`]
			local drops = dropped(run, against, scenario) or dropped(run, "SignetOff", scenario)
			if off == nil or integrity == nil then
				-- If every message in a direction drops during the window, that
				-- direction may have no figure.
				row(
					"wire",
					name,
					off or "-",
					integrity or "-",
					drops,
					if drops then "not comparable: drops" else "missing"
				)
				continue
			end
			local limit, notes = integrity, {}
			if s2c then
				local default = bytes[`{run} | Signet | {rest}`]
				table.insert(notes, `SignetSigned; Signet {if default then string.format("%.3f", default) else "-"}`)
			end
			if drops or string.find(rest, "KBps", 1, true) ~= nil then
				limit = Ledger.WireLimit(integrity, true)
				table.insert(notes, if drops then "drops: + 3 %" else "KB/s: + 3 %")
			end
			local note = if #notes > 0 then table.concat(notes, "; ") else nil
			row("wire", name, off, integrity, off <= limit + 1e-9, note)
		end
		if count == 0 then
			table.insert(broken, "wire: no Signet figures measured")
		end
	end
end

local cpuSummary: { string } = {}
-- Returns the first listed case perf-ab found faster, all the readings and each case's
-- B/A ratio.
local function fasterIn(verdicts: { [string]: any }, need: any): (any, { string }, { [string]: number })
	local hit, seen, ratios = nil, {}, {}
	for _, id in need.Cases do
		local r = verdicts[id]
		if r ~= nil and r.BA ~= nil then
			table.insert(seen, string.format("%.3f %s", r.BA, r.Verdict))
			ratios[id] = r.BA
			if r.Verdict == "faster" and hit == nil then
				hit = r
			end
		end
	end
	return hit, seen, ratios
end
-- Use perf-ab's default threshold until the run supplies its own in JSON.
local bar = 0.06
-- Remeasure categories with no faster case on the first pass.
local misses = {}
-- Remeasure slower cases before failing them.
local slows: { { Mode: string, Row: any } } = {}
if parts.cpu then
	for _, mode in CPU_MODES do
		local name = `cpu-{mode}`
		local result = readJson(name, `{runDir}/{name}.json`)
		if result == nil then
			continue
		end
		local job = jobs[name]
		if #(result.Invalid or {}) > 0 or job.Code == 2 then
			table.insert(
				broken,
				`{name}: perf-ab's run is invalid (exit {job.Code}): {table.concat(result.Invalid or {}, "; ")}`
			)
		end
		local verdicts: { [string]: any } = {}
		local counts = {}
		for _, r in result.Rows do
			verdicts[r.Id] = r
			counts[r.Verdict] = (counts[r.Verdict] or 0) + 1
			if r.Verdict == "slower" then
				table.insert(slows, { Mode = mode, Row = r })
			elseif r.Verdict == "error" then
				table.insert(broken, `{name}: {r.Id}: {r.Error}`)
			end
		end
		bar = result.Threshold or bar
		local geomean = result.Geomeans and result.Geomeans[mode]
		local geomeanFailed = string.find(job.Log, "geometric mean beyond its bar", 1, true) ~= nil
		if job.Code == 1 and (geomeanFailed or (counts.slower or 0) == 0) then
			-- The mode's geometric mean B/A exceeds the limit from
			-- PerfSuite.GeomeanGate.
			row(
				"cpu",
				`[{mode}] geometric mean B/A`,
				string.format("%.3f", geomean or 0 / 0),
				"1",
				false,
				"over its bar"
			)
		end
		for _, need in MUST_BE_FASTER do
			local hit, seen, ratios = fasterIn(verdicts, need)
			if hit == nil then
				table.insert(misses, { Mode = mode, Need = need, Seen = seen, Ratios = ratios })
			else
				row("cpu", `[{mode}] Off faster: {need.What}`, string.format("%.3f", hit.BA), "1", true, hit.Id)
			end
		end
		local tally = {}
		for _, verdict in { "faster", "same", "same?", "slower", "skipped", "error" } do
			if counts[verdict] then
				table.insert(tally, `{counts[verdict]} {verdict}`)
			end
		end
		table.insert(
			cpuSummary,
			`[{mode}] {table.concat(tally, ", ")}; geometric mean B/A {string.format("%.3f", geomean or 0 / 0)}`
		)
	end
	local again: { [string]: { string } } = {}
	for _, miss in misses do
		again[miss.Mode] = again[miss.Mode] or {}
		for _, filter in miss.Need.Filter do
			table.insert(again[miss.Mode], filter)
		end
	end
	for mode, filters in again do
		spawnTool(`cpu-{mode}-again`, "lune/perf-ab", {
			".",
			".",
			"--b-set=Mode=Off",
			`--mode={mode}`,
			`--rounds={rounds * 2}`,
			"--subs=2",
			"--target-ms=2",
			`--case={table.concat(filters, ",")}`,
			`--json={runDir}/cpu-{mode}-again.json`,
		})
	end
	local slowFilters: { [string]: { string } } = {}
	for _, slow in slows do
		slowFilters[slow.Mode] = slowFilters[slow.Mode] or {}
		-- The --case filter splits at commas, so use the part of the id before the
		-- first comma.
		table.insert(slowFilters[slow.Mode], string.match(slow.Row.Id, "^[^,]+") :: string)
	end
	for mode, filters in slowFilters do
		spawnTool(`cpu-{mode}-slow`, "lune/perf-ab", {
			".",
			".",
			"--b-set=Mode=Off",
			`--mode={mode}`,
			`--rounds={rounds * 3}`,
			"--subs=2",
			"--target-ms=2",
			`--case={table.concat(filters, ",")}`,
			`--json={runDir}/cpu-{mode}-slow.json`,
		})
	end
	for _, slow in slows do
		local r = slow.Row
		local name = `cpu-{slow.Mode}-slow`
		local result = readJson(name, `{runDir}/{name}.json`)
		local second = nil
		for _, s in (if result then result.Rows else {}) do
			if s.Id == r.Id then
				second = s
			end
		end
		local first = string.format("%.3f", r.BA)
			.. (if r.Confirm then string.format(", again %.3f", r.Confirm.BA) else "")
		local ok = second ~= nil and second.Verdict ~= "slower" and second.Verdict ~= "error"
		row(
			"cpu",
			`[{slow.Mode}] {r.Id}`,
			if second and second.BA then string.format("%.3f", second.BA) else string.format("%.3f", r.BA),
			"1",
			ok,
			if second == nil
				then `slower ({first}); not measured again`
				else `slower in the first pass ({first}); {second.Verdict} over {rounds * 3} rounds{if second.Noise
					then string.format(" (noise %.1f %%)", second.Noise * 100)
					else ""}`
		)
	end
	local reported: { [string]: boolean } = {} -- slower cases already reported
	for _, miss in misses do
		local name = `cpu-{miss.Mode}-again`
		local result = readJson(name, `{runDir}/{name}.json`)
		local verdicts = {}
		for _, r in (if result then result.Rows else {}) do
			verdicts[r.Id] = r
			if r.Verdict == "slower" and not reported[name] then
				local again = if r.Confirm then string.format(", again %.3f", r.Confirm.BA) else ""
				row(
					"cpu",
					`[{miss.Mode}] {r.Id}`,
					string.format("%.3f", r.BA),
					"1",
					false,
					`slower, second pass{again}`
				)
			end
		end
		reported[name] = true
		local hit, seen, ratios = fasterIn(verdicts, miss.Need)
		-- Without a faster verdict, a median B/A below the threshold on both passes
		-- still shows a gain.
		local both = nil
		if hit == nil then
			for _, id in miss.Need.Cases do
				local a, b = miss.Ratios[id], ratios[id]
				if a ~= nil and b ~= nil and a < 1 - bar and b < 1 - bar and (both == nil or b < both.BA) then
					both = { Id = id, BA = b }
				end
			end
		end
		local first, again = table.concat(miss.Seen, "; "), table.concat(seen, "; ")
		local found = hit or both
		local note = if hit
			then `{hit.Id}, in the second pass (first: {first})`
			elseif
				both
			then `{both.Id}: below 1 - {bar} in both passes, noise hid the verdict ({first}; again: {again})`
			else `none faster in two passes ({first}; again: {again})`
		row(
			"cpu",
			`[{miss.Mode}] Off faster: {miss.Need.What}`,
			if found then string.format("%.3f", found.BA) else "-",
			"1",
			found ~= nil,
			note
		)
	end
end

local function show(value: any): string
	if type(value) == "number" then
		if value == math.floor(value) then
			return tostring(value)
		end
		return string.format("%.3f", value)
	end
	return tostring(value)
end

print(
	`check-off: Off <= Integrity on this tree, server-to-client wire bytes against SignetSigned (source {source}); `
		.. "B/A = Off / Integrity"
)
print(string.format("  %-7s %-68s %10s %10s  %s", "part", "row", "Off", "Integrity", "status"))
local failed = 0
for _, r in rows do
	if not r.Ok then
		failed += 1
	end
	print(
		string.format(
			"  %-7s %-68s %10s %10s  %s%s",
			r.Part,
			string.sub(r.Name, 1, 68),
			show(r.Off),
			show(r.Integrity),
			if r.Ok then "ok" else "FAIL",
			if r.Note then "  (" .. r.Note .. ")" else ""
		)
	)
end
for _, line in cpuSummary do
	print("  cpu " .. line)
end

if jsonPath then
	PerfSuite.WriteJson(jsonPath, { Source = source, Rows = rows, Broken = broken, Cpu = cpuSummary })
end
local seconds = math.floor((os.clock() - started) * 10) / 10
if keep == nil and #broken == 0 and failed == 0 then
	fs.removeDir(runDir)
end
for _, problem in broken do
	print("  COULD NOT RUN " .. problem)
end
for _, r in rows do
	if not r.Ok then
		local note = if r.Note then " (" .. r.Note .. ")" else ""
		print(`  FAIL {r.Part}: {r.Name}: Off {show(r.Off)}, Integrity {show(r.Integrity)}{note}`)
	end
end
if #broken > 0 then
	print(`check-off: FAIL (a part could not run; output in {runDir}; {seconds} s)`)
	process.exit(2)
end
if failed > 0 then
	print(`check-off: FAIL ({failed} of {#rows} rows: Off costs more than Integrity; output in {runDir}; {seconds} s)`)
	process.exit(1)
end
print(`check-off: PASS ({#rows} rows, Off <= Integrity; server-to-client wire bytes <= SignetSigned; {seconds} s)`)
