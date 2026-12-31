--!nonstrict
-- Runs the hot-path benchmarks used by the timing and coverage checks.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local makeHost = require("../test-host")
local Bundle = require("../bundle")
local PerfStartup = require("./PerfStartup")

local PerfSuite = {}

-- These cases need a fresh scope per iteration, so the suite runs them directly.
local BUILTINS = {
	Startup = PerfStartup.Spec,
}

-- Each entry names a module under test/Specs, its short label and the exact case names.
PerfSuite.SUITE = {
	{
		Label = "Hot",
		Bench = "test/Specs/Perf/Hot.bench.luau",
		Cases = {
			{ Name = "S1@60 FireAll 100 entities (send)", Min = 40 },
			{ Name = "S1@20 FireAll 100 entities (send, every 3rd frame)", Min = 30 },
			{ Name = "S1 FireAll 60 entities (send)", Min = 40 },
			{ Name = "S1 FireAll 20 entities (send)", Min = 40 },
			{ Name = "S1@60 server flush of the snapshot", Min = 40 },
			{ Name = "S11 server FireAll, 2 of 100 events per frame (per call)", Min = 50 },
			{ Name = "S11 client Fire, 2 of 100 events per frame (per call)", Min = 50 },
			{ Name = "S11 server FireAll, 20 of 100 events per frame (per call)", Min = 30 },
			{ Name = "S7 burst: client Fire x1000 in one frame (per call)", Min = 3 },
			{ Name = "S7 burst: server OnR of the burst (per event)", Min = 3 },
			-- Measure the client Heartbeat with the server paused. An idle client skips
			-- the flush. The other cases send 1, 20 and 1,000 events.
			{ Name = "idle frame, server paused (client)", Min = 50 },
			{ Name = "client flush: Heartbeat with 1 Small event", Min = 40 },
			{ Name = "client flush: Heartbeat with 20 Small events", Min = 40 },
			{ Name = "S7 burst: client flush of the burst (its Heartbeats)", Min = 3 },
			{ Name = "S12 keyed delta value: Set, 20 of 2000 changed", Min = 10 },
			{ Name = "S12 keyed delta value: Patch, 20 of 2000 changed", Min = 10 },
			{ Name = "S12 keyed delta value: server flush (delta encode)", Min = 10 },
			{ Name = "S12 keyed delta value: client receive (delta apply)", Min = 10 },
			{ Name = "idle frame, 1 player (server + client)", Min = 50 },
			{ Name = "S12 crowd: Latest FireAll x150, LatestKey (per call)", Min = 20 },
			{ Name = "S12 crowd: Latest FireAllEach of 150, LatestKey (per value)", Min = 20 },
			{ Name = "S12 crowd: server flush of the Latest slots", Min = 10 },
			{ Name = "S12 crowd: client receive of the Latest records", Min = 10 },
			{ Name = "Unreliable FireAll { u16, f32 }, 20 per frame (per call)", Min = 30 },
			{ Name = "client Unreliable Fire { u16, f32 }, 20 per frame (per call)", Min = 30 },
			{ Name = "S6 Call round trip, 4 callers (per call, frames included)", Min = 10 },
		},
	},
	{
		Label = "Startup",
		-- PerfStartup creates a fresh scope for each iteration.
		Builtin = "Startup",
		Bench = "lune/lib/PerfStartup.luau",
		-- A run takes 2 to 500 ms, well above clock and scheduler noise. One run
		-- suffices per sample.
		Subs = 1,
		Isolated = true,
		Cases = {
			{ Name = "require(Signet), fresh scope" },
			{ Name = "Net.Define of the bench's definitions, fresh scope" },
			{ Name = "Loopback start: runtimes to Ready, 1 player, fresh scope" },
			-- A join takes 2 to 30 ms. Keep the fastest of three.
			{ Name = "join: AddPlayer to Ready in a running server", Subs = 3 },
		},
	},
	{
		Label = "CallPath",
		Bench = "test/Specs/Integration/CallPath.bench.luau",
		Cases = {
			{ Name = "S1 FireAll 100 entities, cold", Min = 12 },
			{ Name = "S1 FireAll 100 entities, warm", Min = 40 },
			{ Name = "S4 FireAll 1000 bools, cold", Min = 12 },
			{ Name = "S5 FireAll mixed, warm", Min = 40 },
			{ Name = "FireAll small Auto copies, warm", Min = 40 },
			{ Name = "unicast MixedDown.Fire, warm", Min = 40 },
			{ Name = "flat struct FireAll (broadcast), warm", Min = 40 },
			{ Name = "flat struct unicast Fire, warm", Min = 40 },
			{ Name = "flat struct client Fire, warm", Min = 40 },
			{ Name = "client S3 Small.Fire, warm (2nd-20th)", Min = 30 },
			{ Name = "client S5 MixedUp.Fire, warm", Min = 40 },
			{ Name = "server flush, idle, warm", Min = 40 },
			{ Name = "server flush, one S1 snapshot, warm", Min = 40 },
			{ Name = "server flush, one S1 snapshot, cold", Min = 12 },
			{ Name = "client receive S1 (OnB), warm", Min = 40 },
			{ Name = "client receive S1 (OnB), cold", Min = 12 },
			-- Measure signed server-to-client traffic in a separate simulation.
			{ Name = "server flush, one S1 snapshot, cold, signed S2C", Min = 12 },
			{ Name = "client receive S1 (OnB), cold, signed S2C", Min = 12 },
		},
	},
	{
		Label = "Receive",
		Bench = "test/Specs/Integration/Receive.bench.luau",
		Cases = {
			{ Name = "OnR: 1 small record (u8, f32)", Min = 20 },
			{ Name = "OnR: 20 small records", Min = 10 },
			{ Name = "OnR: 8 movement structs", Min = 10 },
		},
	},
	{
		Label = "Scaling",
		Bench = "test/Specs/Integration/Scaling.bench.luau",
		Cases = {
			{ Name = "P=10 idle", Min = 30 },
			{ Name = "P=10 S1 FireAll 2.2 KB", Min = 30 },
			{ Name = "P=10 FireAll (u8,f32) x20, Auto copies", Min = 30 },
			{ Name = "P=10 Fire Mixed to every player", Min = 30 },
		},
	},
	{
		Label = "GateCost",
		Bench = "test/Specs/EngineSession/GateCost.bench.luau",
		Cases = {
			{ Name = "OnR accept, started runtime" },
			{ Name = "OnR quarantined drop" },
		},
	},
	{
		Label = "Sched",
		Bench = "test/Specs/EngineSched/Sched.bench.luau",
		Cases = {
			{ Name = "runner (64/frame)" },
			{ Name = "Stream.Append u8" },
			{ Name = "Fanout.Fire u8 (ready)" },
			{ Name = "Heartbeat 100 players + 100 Fire", Min = 5 },
		},
	},
	{
		Label = "Wire",
		-- Engine benchmarks share one scope per side. They have no defines or wrapped
		-- entry points.
		Share = "engine",
		Bench = "test/Specs/EngineWire/Wire.bench.luau",
		Cases = {
			{ Name = "Ids.Encode memoised (per record, wall clock)" },
			{ Name = "Ids.Decode memoised (per record, wall clock)" },
			{ Name = "Handshake.HelloShape, honest key" },
			{ Name = "FRAG 64 KB: split into 16 KB frames + reassemble (per KB)", Min = 2 },
			{ Name = "Records.BroadcastWrap, 64 B record" },
		},
	},
	{
		Label = "Codec",
		Share = "engine",
		Bench = "test/Specs/Codec/Codec.bench.luau",
		Cases = {
			{ Name = "snapshot encode, validated (2151 B)" },
			{ Name = "snapshot decode, inbound checks" },
			{ Name = "t.Array(t.U32, 300) decode" },
			{ Name = "(u8, f32) C2S encode (codec Encode)" },
			{ Name = "Hit S2C encode (ref, IsA, no tag)" },
			{ Name = "hostile: 2^27-element count bomb refused" },
		},
	},
	{
		Label = "Datatypes",
		Share = "engine",
		Bench = "test/Specs/Codec/Datatypes.bench.luau",
		-- These cases cover the Roblox datatype and CFrame paths in Codec/Writer and
		-- Codec/Reader.
		Cases = {
			{ Name = "datatype struct encode (Color3, UDim2, NumberRange, BrickColor, UDim)" },
			{ Name = "datatype struct decode (Color3, UDim2, NumberRange, BrickColor, UDim)" },
			{ Name = "CFrame struct encode (Exact + Auto)" },
			{ Name = "CFrame struct decode (Exact + Auto)" },
			{ Name = "sequence struct encode (NumberSequence, ColorSequence, DateTime, Color3Hdr, Ticket)" },
			{ Name = "sequence struct decode (NumberSequence, ColorSequence, DateTime, Color3Hdr, Ticket)" },
			{ Name = "CFrame struct encode (aligned Auto + Quat with an F16 position)" },
			{ Name = "CFrame struct decode (aligned Auto + Quat with an F16 position)" },
		},
	},
	{
		Label = "DeltaSteady",
		Share = "engine",
		Bench = "test/Specs/Codec/DeltaSteady.bench.luau",
		Cases = {
			{ Name = "S12 Set + delta (1 % step)", Min = 2 },
			{ Name = "S12 client: delta apply", Min = 2 },
			{ Name = "KeyedInv Set + delta (1 % step)", Min = 2 },
			{ Name = "KeyedInv client: delta apply", Min = 2 },
			{ Name = "S1 Set + delta (1 % step)", Min = 2 },
			{ Name = "Shots Set + delta (1 % step)", Min = 2 },
		},
	},
	{
		Label = "Crypto",
		Share = "engine",
		Bench = "test/Specs/Crypto/Crypto.bench.luau",
		Cases = {
			{ Name = "Frame.Seal 2.2 KB B (Bor)" },
			{ Name = "Frame.Seal 2.2 KB B (Lazy)" },
			{ Name = "Frame.Check+Open 2.2 KB B (Bor)" },
			{ Name = "Frame.Check+Open 2.2 KB B (Lazy)" },
			{ Name = "Frame.Seal 64 B R (Bor)" },
			{ Name = "Frame.Check replay reject (before MAC)" },
		},
	},
	{
		Label = "DrainRun",
		Bench = "test/Specs/Integration/DrainRun.bench.luau",
		Cases = {
			{ Name = "burst 1000, 1-byte id: client flush per burst", Min = 3 },
			{ Name = "burst 1000, 2-byte id: client flush per burst", Min = 3 },
			{ Name = "burst 1000, string (heap charge): client flush per burst", Min = 3 },
			{ Name = "burst 1000, runs of 2: client flush per burst", Min = 3 },
			{ Name = "burst 1000, two members in turn: client flush per burst", Min = 3 },
			{ Name = "frame of 20, 1-byte id: client flush per frame", Min = 20 },
			{ Name = "burst 200, Instance ref each: client flush per burst", Min = 3 },
			{ Name = "burst 1000, t.Unknown (generic charge): client flush per burst", Min = 3 },
			{
				Name = "heap-limited: 600 strings queued, about one leaves a Heartbeat: client flush per 20 frames",
				Min = 3,
			},
		},
	},
	{
		Label = "RpcLean",
		Bench = "test/Specs/Integration/RpcLean.bench.luau",
		Cases = {
			{ Name = "Echo x5/frame, 1 player: Rpc.OnRequest per call", Min = 40 },
			{ Name = "Echo x5/frame each, 10 players: Rpc.OnRequest per call", Min = 20 },
			{ Name = "U16 reply x5/frame, 1 player: Rpc.OnRequest per call", Min = 40 },
			{ Name = "{ U16, F32 } struct reply x5/frame, 1 player: Rpc.OnRequest per call", Min = 40 },
			{ Name = "Echo x5/frame, 1 player: server receive per call", Min = 40 },
			{ Name = "Echo x5/frame each, 10 players: server receive per call", Min = 20 },
			{ Name = "Rpc.Sweep, 200 idle players: the once-a-second pass", Min = 100 },
			{ Name = "Rpc.Sweep, 200 idle players: a deadline due, nothing in flight", Min = 100 },
			{ Name = "Rpc.Sweep, 200 players with a call in flight each: a deadline due", Min = 30 },
		},
	},
	{
		Label = "SendStruct",
		Bench = "test/Specs/Integration/SendStruct.bench.luau",
		Cases = {
			{ Name = "S5-like struct with strings, FireAll broadcast", Min = 100 },
			{ Name = "S11 server FireAll struct with a metatable (protected path)", Min = 200 },
		},
	},
	{
		Label = "LargeFrames",
		Bench = "test/Specs/Integration/LargeFrames.bench.luau",
		Cases = {
			{ Name = "server Heartbeats of a 128 KB Fire, to its delivery", Min = 3 },
			{ Name = "server Heartbeats of three 30 KB Fires, to their delivery", Min = 3 },
		},
	},
	{
		Label = "IdleWalk",
		Bench = "test/Specs/Integration/IdleWalk.bench.luau",
		Cases = {
			{ Name = "idle server Heartbeat, 100 players (sum over the run)", Min = 120 },
			{ Name = "idle server Heartbeat, 200 players (sum over the run)", Min = 120 },
		},
	},
	{
		Label = "FlushAfterSend",
		Bench = "test/Specs/Perf/FlushAfterSend.bench.luau",
		Cases = {
			{ Name = "server Net.Flush after one FireAll: S1 100 entities (B), cold", Min = 30 },
			{ Name = "server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), cold", Min = 30 },
			{ Name = "server Net.Flush after one FireAll: S5 mixed struct (B), cold", Min = 30 },
			{ Name = "server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), warm", Min = 40 },
			{ Name = "server Net.Flush, idle (the second in a frame)", Min = 40 },
			{ Name = "server Net.Flush after one FireAll: S1 100 entities (B), cold, signed S2C", Min = 30 },
			{
				Name = "server Net.Flush after one FireAll: S11 one of 100 events (unicast copy), cold, signed S2C",
				Min = 30,
			},
		},
	},
	{
		Label = "Arrays",
		Share = "engine",
		Bench = "test/Specs/Perf/Arrays.bench.luau",
		Cases = {
			{ Name = "S8 Inventory 1000 items encode (Items.Writer)", Min = 10 },
			{ Name = "S8 Inventory 1000 items decode (Items.Reader)", Min = 10 },
			{ Name = "S9 Targets 30 refs encode (Items.Writer)", Min = 20 },
			{ Name = "S9 Targets 30 refs decode (Items.Reader)", Min = 20 },
			{ Name = "S9 Hit C2S tuple decode (ref + CheckInbound + BindTag)", Min = 40 },
			{ Name = "t.Array(t.U32, 300) encode", Min = 40 },
			{ Name = "t.Array(t.U16, 300) encode", Min = 40 },
			{ Name = "t.Array(t.F32, 300) decode", Min = 40 },
			{ Name = "t.Array(t.Vector3, 100) encode", Min = 40 },
			{ Name = "t.Array(t.Vector3, 100) decode", Min = 40 },
		},
	},
	{
		Label = "Busy",
		Bench = "test/Specs/Perf/Busy.bench.luau",
		Cases = {
			{ Name = "S5 MixedDown strings: client OnB receive", Min = 10 },
			{ Name = "S2C CallClient round trip, 4 callers (per call)", Min = 8 },
		},
	},
	{
		Label = "StateCosts",
		Bench = "test/Specs/Integration/StateCosts.bench.luau",
		Cases = {
			{ Name = "Keyed N=2000 P=1 (away): Patch warm", Min = 15 },
			{ Name = "Keyed N=2000 P=1 (away): Patch cold", Min = 6 },
			{ Name = "Keyed N=2000 P=1 (away): Flush warm", Min = 15 },
			{ Name = "Keyed N=2000 P=1: JoinNoop Patch(all)", Min = 4 },
			{ Name = "Keyed N=2000: Keyframe Delta.Encode", Min = 4 },
			{ Name = "Keyed N=10000 +String P=1: Patch warm", Min = 10 },
			{ Name = "Keyed N=10000 +String P=1: Patch cold", Min = 5 },
			{ Name = "Keyed N=10000 +1rm/1ins P=1: Patch warm", Min = 6 },
			{ Name = "Keyed N=2000 P=50 (away): Patch warm", Min = 10 },
			{ Name = "Keyed N=2000 P=50 (away): Flush warm", Min = 8 },
			{ Name = "Keyed N=2000 P=50: 1-of-50 (last visited) PatchFor Flush", Min = 10 },
			{ Name = "Crowd E=150 P=1 relax: FireAllEach warm", Min = 12 },
			{ Name = "Crowd E=150 P=1 relax: FireAllEach cold", Min = 6 },
			{ Name = "Crowd E=150 P=1 relax: Flush warm", Min = 12 },
			{ Name = "Crowd E=500 P=50 relax: FireAllEach warm", Min = 6 },
			{ Name = "Crowd E=500 P=50 relax: Flush warm", Min = 8 },
			{ Name = "Crowd E=500 P=10 shipped 32KB: Flush warm", Min = 8 },
			{ Name = "Crowd E=150 Unicast Fire(p1) x150", Min = 8 },
			{ Name = "Crowd E=150 FireGroup(5) x150", Min = 6 },
		},
	},
}

-- All benchmarks read _G.SignetBench. Run Scaling with ten players only.
PerfSuite.SETTINGS = { Players = "10" }

-- Source trees and hosts ------------------------------------------------------

local function normal(path: string): string
	return (string.gsub(path, "\\", "/"))
end

--- Reports whether a case identified by "<label>: <case name>" belongs to the separate
--- group lune/perf-ab runs for isolated entries.
function PerfSuite.IsIsolated(id: string): boolean
	for _, entry in PerfSuite.SUITE do
		if entry.Isolated and string.sub(id, 1, #entry.Label + 2) == entry.Label .. ": " then
			return true
		end
	end
	return false
end

--- Returns an absolute path with forward slashes. Relative paths start at the working
--- directory.
function PerfSuite.Abs(path: string): string
	path = normal(path)
	if string.match(path, "^%a:/") or string.sub(path, 1, 1) == "/" then
		return (string.gsub(path, "/+$", ""))
	end
	local cwd = normal(process.cwd)
	cwd = string.gsub(cwd, "/+$", "")
	path = string.gsub(path, "^%./", "")
	if path == "." or path == "" then
		return cwd
	end
	return cwd .. "/" .. string.gsub(path, "/+$", "")
end

--- Asserts that `tree` holds a Signet source tree (src/ and its project file).
function PerfSuite.CheckTree(tree: string)
	for _, need in { "src/init.luau", "default.project.json" } do
		assert(fs.isFile(tree .. "/" .. need), `{tree} is not a Signet tree (no {need})`)
	end
end

function PerfSuite.TestkitOf(tree: string, suite: string): (string, boolean)
	if fs.isFile(tree .. "/testkit.project.json") and fs.isFile(tree .. "/testkit/Loopback.luau") then
		return tree .. "/testkit.project.json", true
	end
	return suite .. "/testkit.project.json", false
end

--- Builds a Lune host with Packages.Signet and DevPackages.SignetTest from `tree` and
--- SignetDev.Test from `suite`.
function PerfSuite.Host(tree: string, suite: string): any
	tree, suite = PerfSuite.Abs(tree), PerfSuite.Abs(suite)
	PerfSuite.CheckTree(tree)
	local link = if fs.isFile(tree .. "/scripts/Links/Signet.luau")
		then tree .. "/scripts/Links/Signet.luau"
		else suite .. "/scripts/Links/Signet.luau"
	local project = {
		name = "SignetPerf",
		-- Match test.project.json by excluding type fixtures. They are not modules and
		-- one folder contains a separate project.
		globIgnorePaths = { suite .. "/test/TypeFixtures/**" },
		tree = {
			["$className"] = "DataModel",
			Players = { ["$className"] = "Players", ["$properties"] = { CharacterAutoLoads = false } },
			Workspace = { ["$className"] = "Workspace" },
			ReplicatedStorage = {
				["$className"] = "ReplicatedStorage",
				Packages = {
					["$className"] = "Folder",
					Signet = { ["$path"] = tree .. "/default.project.json" },
				},
				DevPackages = {
					["$className"] = "Folder",
					SignetTest = { ["$path"] = (PerfSuite.TestkitOf(tree, suite)) },
					Signet = { ["$path"] = link },
				},
				SignetDev = {
					["$className"] = "Folder",
					Test = { ["$path"] = suite .. "/test" },
				},
			},
		},
	}
	local dir = ".cache/perfgate/projects"
	if not fs.isDir(dir) then
		fs.writeDir(dir)
	end
	local path = `{dir}/{string.sub(serde.hash("sha1", tree .. "|" .. suite), 1, 12)}.project.json`
	local text = serde.encode("json", project, true)
	if not (fs.isFile(path) and fs.readFile(path) == text) then
		fs.writeFile(path, text)
	end
	local host = makeHost({ Project = path })
	host.H.Output.Echo = false
	host.Globals._G.SignetBench = table.clone(PerfSuite.SETTINGS)
	return host
end

function PerfSuite.TreeHash(tree: string): string
	tree = PerfSuite.Abs(tree)
	local names = {}
	local function walk(rel: string)
		local full = tree .. "/" .. rel
		if fs.isDir(full) then
			for _, name in fs.readDir(full) do
				walk(rel .. "/" .. name)
			end
		elseif fs.isFile(full) then
			table.insert(names, rel)
		end
	end
	walk("src")
	table.insert(names, "default.project.json")
	table.sort(names)
	local lines = table.create(#names)
	for i, name in names do
		lines[i] = serde.hash("sha1", fs.readFile(tree .. "/" .. name)) .. "  " .. name .. string.char(10)
	end
	return string.sub(serde.hash("sha1", table.concat(lines)), 1, 12)
end

function PerfSuite.SettleCollector(streak: number?)
	local need = streak or 64
	local swept, steady = false, 0
	local before = collectgarbage("count")
	for _ = 1, 16384 do
		local _junk = buffer.create(1048576)
		local now = collectgarbage("count")
		local grew = (now - before) * 1024
		before = now
		if grew < 1048576 then
			swept, steady = true, 0
		elseif swept then
			steady += 1
			if steady >= need then
				return
			end
		end
	end
end

--- Finds the entry's benchmark ModuleScript by its test path in the host.
function PerfSuite.BenchModule(host: any, bench: string): any
	local rel = assert(string.match(normal(bench), "^test/(.+)%.luau$"), `{bench}: not a test/... .luau path`)
	local node = host.Game.ReplicatedStorage.SignetDev.Test
	local parts = string.split(rel, "/")
	for i, part in parts do
		local child = node:FindFirstChild(part)
		assert(child, `{bench}: no {part} under {node:GetFullName()} ({i} of {#parts})`)
		node = child
	end
	return node
end

--- Runs the simulated runtimes with live server settings so Studio's extra checks do
--- not affect timings, as in lune/check-perf.
function PerfSuite.Live(host: any, scope: any)
	local dev = host.Game.ReplicatedStorage:FindFirstChild("DevPackages")
	local testkit = dev and dev:FindFirstChild("SignetTest")
	local module = testkit and testkit:FindFirstChild("MockNet")
	if module == nil then
		return
	end
	local MockNet = scope.Require(module)
	for _, name in { "ServerSeams", "ClientSeams" } do
		local make = MockNet[name]
		MockNet[name] = function(...)
			local seams = make(...)
			seams.Host.IsStudio = false
			return seams
		end
	end
end

--- Creates a Bundle scope for one side and mode and runs the crypto kernel probe on the
--- real clock first.
function PerfSuite.Scope(host: any, mode: string): (any, string)
	assert(mode == "interp" or mode == "studio" or mode == "native", `unknown mode {mode}`)
	local scope = Bundle.Scope(host, { Native = if mode == "studio" then "Directive" else mode == "native" })
	local kernel = "?"
	local signet = host.Game.ReplicatedStorage.Packages.Signet
	local crypto = (signet:FindFirstChild("Security") or signet:FindFirstChild("Crypto"))
	local select = crypto and crypto:FindFirstChild("Select")
	if select == nil and ((host.Globals._G :: any).SignetBench or {}).Mode ~= "Off" then
		-- A skipped probe could give both sides "?" and let perf-ab accept an unknown
		-- kernel pair.
		error(
			`PerfSuite.Scope: no Select module under Security or Crypto in {signet:GetFullName()}: the kernel probe`,
			0
		)
	end
	if select then
		local ok, result = pcall(function()
			return scope.Require(select).Detect(os.clock)
		end)
		if ok and type(result) == "table" then
			kernel = tostring(result.Kernel)
		end
	end
	PerfSuite.Live(host, scope)
	return scope, kernel
end

-- Case preparation and sampling -----------------------------------------------

export type Case = {
	Id: string, -- "<label>: <case name>"
	Label: string,
	Name: string,
	Iterations: number,
	Min: number,
	Subs: number?, -- runs per sample, defaulting to --subs
	Run: { (n: number) -> number }, -- seconds per iteration for n runs per side
	Error: { string? }, -- setup or run error for each side
	-- Each side records "set-up" or the phase in which PerfSuite.Sample failed.
	Phase: { string? },
}

PerfSuite.SamplePhase = "warm-up"

function PerfSuite.Prepare(sides: { any }, mode: string, filter: ((id: string) -> boolean)?): ({ Case }, { { string } })
	local cases: { Case } = {}
	local kernels: { { string } } = {}
	local shared = {} -- [side][Share key] = scope
	for i in sides do
		kernels[i] = {}
		shared[i] = {}
	end
	for _, entry in PerfSuite.SUITE do
		local wanted = {}
		for _, spec in entry.Cases do
			local id = `{entry.Label}: {spec.Name}`
			if filter == nil or filter(id) then
				table.insert(wanted, spec)
			end
		end
		if #wanted == 0 then
			continue
		end
		local perSide = {}
		for i, side in sides do
			local ok, result = pcall(function()
				local spec, requireFn
				if entry.Builtin then
					spec = BUILTINS[entry.Builtin](side.Host, mode)
				else
					local scope = entry.Share and shared[i][entry.Share]
					if scope == nil then
						local kernel
						scope, kernel = PerfSuite.Scope(side.Host, mode)
						table.insert(kernels[i], kernel)
						if entry.Share then
							shared[i][entry.Share] = scope
						end
					end
					local module = PerfSuite.BenchModule(side.Host, entry.Bench)
					spec = scope.Require(module)
					requireFn = function(target)
						if type(target) == "string" then
							target = side.Host.H.Loader.Resolve(module, target)
						end
						return scope.Require(target)
					end
				end
				local state = if spec.Setup then spec.Setup(requireFn, mode) else nil
				local byName = {}
				for _, case in spec.Cases do
					byName[case.Name] = case
				end
				return { State = state, ByName = byName }
			end)
			perSide[i] = if ok then result else { Error = tostring(result) }
		end
		for _, spec in wanted do
			local case: Case = {
				Id = `{entry.Label}: {spec.Name}`,
				Label = entry.Label,
				Name = spec.Name,
				Iterations = 1000,
				Min = spec.Min or 1,
				Subs = spec.Subs or entry.Subs,
				Run = {},
				Error = {},
				Phase = {},
			}
			for i in sides do
				local setup = perSide[i]
				local benchCase = setup.ByName and setup.ByName[spec.Name]
				if setup.Error then
					case.Error[i], case.Phase[i] = `set-up failed: {setup.Error}`, "set-up"
				elseif benchCase == nil then
					case.Error[i], case.Phase[i] = `no case "{spec.Name}" in {entry.Bench}`, "set-up"
				else
					case.Iterations = benchCase.Iterations or 1000
					local state = setup.State
					case.Run[i] = function(n: number): number
						local t0 = os.clock()
						local reported = benchCase.Run(state, n)
						local elapsed = if type(reported) == "number" then reported else os.clock() - t0
						return elapsed / n
					end
				end
			end
			table.insert(cases, case)
		end
	end
	return cases, kernels
end

--- Runs the case on one side and returns seconds per iteration. On failure, records the
--- error and returns nil.
function PerfSuite.Sample(case: Case, side: number, n: number): number?
	local run = case.Run[side]
	if run == nil then
		return nil
	end
	local ok, result = pcall(run, n)
	if not ok then
		case.Error[side] = `run failed ({PerfSuite.SamplePhase}): {result}`
		case.Phase[side] = PerfSuite.SamplePhase
		case.Run[side] = nil
		return nil
	end
	return result
end

--- A candidate error invalidates the run. A case missing during reference setup can be
--- skipped.
function PerfSuite.Classify(case: Case, a: number, aa: number?, b: number): (string?, string?)
	if case.Error[b] ~= nil then
		return "error", `B: {case.Error[b]}`
	end
	for _, i in { a, aa } do
		local problem = case.Error[i]
		if problem ~= nil then
			local label = if i == a then "A" else "A'"
			if i == a and case.Phase[i] ~= "rounds" then
				return "skipped", `{label}: {problem}`
			end
			return "error", `{label}: {problem}`
		end
	end
	return nil, nil
end

-- A mode fails when its geometric mean B/A exceeds both 1.03 and the noise allowance.
PerfSuite.GEOMEAN_THRESHOLD = 0.03
-- With fewer cases, as with a --case filter, only print the geometric mean.
PerfSuite.GEOMEAN_MIN_CASES = 10

-- Timing statistics -----------------------------------------------------------

export type GeomeanRow = { BA: number, RatiosBA: { number }?, AA: number? }

--- Use the largest of the fixed threshold, reference drift and combined timing
--- uncertainty.
function PerfSuite.GeomeanGate(rows: { GeomeanRow }): (number, number?, number, number, boolean, boolean)
	local sum, count, aaSum, aaCount, squares = 0, 0, 0, 0, 0
	for _, row in rows do
		if row.BA == row.BA and row.BA > 0 then
			sum += math.log(row.BA)
			count += 1
			if row.RatiosBA and #row.RatiosBA > 1 then
				local logs = table.create(#row.RatiosBA)
				for k, ratio in row.RatiosBA do
					logs[k] = math.log(ratio)
				end
				squares += PerfSuite.MedianHalfWidth(logs) ^ 2
			end
			if row.AA and row.AA == row.AA and row.AA > 0 then
				aaSum += math.log(row.AA)
				aaCount += 1
			end
		end
	end
	if count == 0 then
		return 0 / 0, nil, 0 / 0, 0, false, false
	end
	local logMean = sum / count
	local aaMean = if aaCount > 0 then aaSum / aaCount else nil
	local bar = math.max(math.log(1 + PerfSuite.GEOMEAN_THRESHOLD), math.sqrt(squares) / count)
	if aaMean ~= nil then
		bar = math.max(bar, math.abs(aaMean))
	end
	local gated = count >= PerfSuite.GEOMEAN_MIN_CASES
	return math.exp(logMean),
		if aaMean ~= nil then math.exp(aaMean) else nil,
		math.exp(bar),
		count,
		gated,
		gated and logMean > bar
end

function PerfSuite.Quantile(values: { number }, q: number): number
	local sorted = table.clone(values)
	table.sort(sorted)
	local n = #sorted
	if n == 0 then
		return 0 / 0
	end
	local position = 1 + (n - 1) * q
	local lo = math.floor(position)
	local hi = math.min(n, lo + 1)
	return sorted[lo] + (sorted[hi] - sorted[lo]) * (position - lo)
end

function PerfSuite.Median(values: { number }): number
	return PerfSuite.Quantile(values, 0.5)
end

--- Returns the median absolute deviation from the median.
function PerfSuite.Mad(values: { number }): number
	local m = PerfSuite.Median(values)
	local deviations = table.create(#values)
	for i, v in values do
		deviations[i] = math.abs(v - m)
	end
	return PerfSuite.Median(deviations)
end

function PerfSuite.MedianHalfWidth(logs: { number }): number
	if #logs < 2 then
		return math.huge
	end
	return 1.96 * 1.2533 * 1.4826 * PerfSuite.Mad(logs) / math.sqrt(#logs)
end

--- Matches lune/check-perf's sorted keys and two-space indentation to keep JSON
--- baseline changes small.
function PerfSuite.Encode(value: any, indent: string?): string
	indent = indent or ""
	if type(value) == "table" then
		local inner = indent .. "  "
		if value[1] ~= nil then
			local items = {}
			for _, item in value do
				table.insert(items, inner .. PerfSuite.Encode(item, inner))
			end
			return "[\n" .. table.concat(items, ",\n") .. "\n" .. indent .. "]"
		end
		local keys = {}
		for key in value do
			table.insert(keys, key)
		end
		table.sort(keys)
		if #keys == 0 then
			return "{}"
		end
		local items = {}
		for _, key in keys do
			table.insert(items, `{inner}{serde.encode("json", key)}: {PerfSuite.Encode(value[key], inner)}`)
		end
		return "{\n" .. table.concat(items, ",\n") .. "\n" .. indent .. "}"
	elseif type(value) == "number" then
		if value == math.floor(value) and math.abs(value) < 2 ^ 53 then
			return string.format("%d", value)
		end
		return (string.gsub(string.gsub(string.format("%.4f", value), "0+$", ""), "%.$", ""))
	end
	return serde.encode("json", value)
end

function PerfSuite.WriteJson(path: string, value: any)
	local dir = string.match(normal(path), "^(.*)/[^/]+$")
	if dir ~= nil and not fs.isDir(dir) then
		fs.writeDir(dir)
	end
	fs.writeFile(path, PerfSuite.Encode(value) .. "\n")
end

return PerfSuite
