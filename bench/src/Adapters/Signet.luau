--!nonstrict
-- Runs each workload through Signet's public API. Each profile variant uses its own
-- package copy because the first handshake fixes the profile for that runtime.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = script.Parent.Parent.Shared
local Kit = require(Shared.AdapterKit)
local Validate = require(Shared.Validate)

local MODES = { Integrity = true, Off = true }

-- Reading only the bench Config keeps registry loading from starting Signet.
local function benchMode(): string
	local bench = ReplicatedStorage:FindFirstChild("Bench")
	local config = bench and bench:FindFirstChild("Config")
	if config then
		local ok, cfg = pcall(require, config)
		if ok and type(cfg) == "table" and MODES[cfg.SignetMode] then
			return cfg.SignetMode
		end
	end
	return "Integrity"
end

local function package(name: string): ModuleScript
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	local module = packages and packages:FindFirstChild(name)
	assert(module, `ReplicatedStorage.Packages.{name} is missing (bench.project.json maps it from src/)`)
	return module :: ModuleScript
end

-- Reads the version of a package copy without starting it: this module holds numbers
-- only. A place without the copy still lists the entry, and its setup says what is
-- missing.
local function release(name: string): string
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	local copy = packages and packages:FindFirstChild(name)
	local module = copy and copy:FindFirstChild("Version")
	return if module then require(module).Package else "unknown"
end

-- Signet ships its remotes in the package. Tag them explicitly so Packet Profiler can
-- attribute their traffic.
local function tagRemotes(name: string, lib: string)
	local folder = package(name):FindFirstChild("Remotes")
	if folder == nil then
		return
	end
	for _, remote in folder:GetChildren() do
		if remote:IsA("RemoteEvent") or remote:IsA("UnreliableRemoteEvent") then
			remote:SetAttribute("BenchLib", lib)
		end
	end
end

local function schemas(t, packed)
	local Entity = t.Struct({
		id = t.U16,
		pos = t.Vector3(), -- 3 x f32
		rot = t.Vector3(t.Angle), -- three quantised u16 Euler angles in radians
		hp = t.U8,
		alive = t.Bool,
		crouching = t.Bool,
		sprinting = t.Bool,
		grounded = t.Bool,
	})
	local Mixed = t.Struct({
		name = t.String(32, packed),
		title = t.Optional(t.String(32, packed)),
		level = t.U16,
		guild = t.Optional(t.Struct({
			name = t.String(32),
			rank = t.U8,
			motto = t.Optional(t.String(64)),
		})),
		settings = t.Struct({
			volume = t.U8,
			sensitivity = t.F32,
			language = t.Optional(t.String(16)),
		}),
		lastMessage = t.Optional(t.String(128)),
	})
	return Entity, Mixed
end

-- Send whole snapshots reliably to match the workload on every adapter. Broadcast seals
-- one copy for the group, including small messages that Auto would unicast.
local function defineBench(Net, relax: boolean, packed)
	local t = Net.T
	local Entity, Mixed = schemas(t, packed)

	local snapshot = { Broadcast = "Always" }
	-- The event limit must match the raised global limit in the handshake.
	local raised = { PerSecond = 65535, Burst = 65535 }
	local mixedUp = if relax then { RateLimit = raised } else nil
	local small = if relax then { Hot = true, RateLimit = raised } else { Hot = true }
	local echo = if relax then { RateLimit = raised, InFlight = 16 } else nil

	return Net.Define("Bench", {
		Entities = Net.ToClient(t.Array(Entity, 128), snapshot),
		Bools = Net.ToClient(t.Array(t.Bool, 1024), snapshot),
		MixedDown = Net.ToClient(Mixed, snapshot),
		MixedUp = Net.ToServer(Mixed, mixedUp),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
		Small = Net.ToServerArgs(function(code: number, value: number) end, small)(t.U8, t.F32),
		Echo = Net.Call(t.U32, t.U32, echo),
	}, { Audience = "Everyone" })
end

-- The upload uses a buffer because a decoded list of this size exceeds Signet's
-- retained-memory cap.
local function defineWork(Net)
	local t = Net.T
	local snapshot = { Broadcast = "Always" }
	local Item = t.Struct({ id = t.U16, count = t.U16, name = t.String(16), rarity = t.U8, equipped = t.Bool })
	local function inventory(max: number)
		return t.Struct({ rev = t.U16, gold = t.U32, items = t.Array(Item, max) })
	end
	return Net.Define("BenchWork", {
		Inventory = Net.ToClient(inventory(4096), snapshot),
		Upload = Net.ToServer(t.Buffer(Kit.InventoryBytesMax(Validate.UPLOAD_MAX)), { RateLimit = "Upload" }),
		Targets = Net.ToClient(
			t.Array(t.Struct({ target = t.AnyInstance, hp = t.U8, pos = t.Vector3() }), 32),
			snapshot
		),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
		Hit = Net.ToServerArgs(function(target: Instance, pos: Vector3, normal: Vector3, weapon: number) end)(
			t.AnyInstance,
			t.Vector3(),
			t.Vector3(),
			t.U8
		),
	}, { Audience = "Everyone" })
end

local function defineMany(Net, count: number)
	local t = Net.T
	local manyDefs = {}
	for i = 1, count do
		manyDefs[string.format("Event%03d", i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	return Net.Define("BenchMany", manyDefs, { Audience = "Everyone" })
end

local function defineState(Net)
	local t = Net.T
	return Net.Define("BenchState", {
		Crowd = Net.ToClient(
			t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }),
			{ Delivery = "Latest", LatestKey = "id" }
		),
		Records = Net.Value(
			t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool }), 4096),
			{ Delta = true }
		),
	}, { Audience = "Everyone" })
end

-- Both realms build the same definitions from the same Config, so the define hashes
-- always agree.
local function define(variant, ctx)
	local Net = require(package(variant.Package))
	local packed = { Compact = true }
	-- Earlier packages without this option send plain text.
	if variant.Earlier and not pcall(Net.T.String, 32, packed) then
		packed = nil
	end
	local bench = defineBench(Net, ctx.Relax == true, packed)
	local work = defineWork(Net)
	local many = defineMany(Net, ctx.Config.ManyEvents)
	local state = defineState(Net)
	return Net, bench, work, many, state, packed
end

-- S11 indexes events in name order, starting at Event001.
local function manyFaces(face, count: number)
	local list = table.create(count)
	for i = 1, count do
		list[i] = face[string.format("Event%03d", i)]
	end
	return list
end

local mode = benchMode()

local TEXT_NOTE = "Packed texts: name and title as t.String(n, { Compact = true }), six bits a character"
-- Server adds the effect of the shipped outbound budget on S9 to the result notes.
local UPLOAD_NOTE =
	"upload sent as t.Buffer (bench layout, decoded and validated by hand): Net.Define refuses a client->server t.Array(Item, 1024) (decoded client data capped at 256 KB)"

-- The server publishes the copy's mode on its Remotes folder when startup begins.
local MODE_ATTRIBUTE = "SignetServerMode"
local MODE_WAIT = 10

-- Net.Stats().Kernel names the suite selected by Profile.Mac.
local MAC_KERNEL = { Blake3 = "Blake3All" }

-- Configure this copy before its first handshake fixes the profile.
local function ownProfile(variant)
	if variant.ServerToClient or variant.Mac then
		if mode ~= "Integrity" then
			local what = if variant.Mac
				then `Profile.Mac "{variant.Mac}"`
				else `ServerToClient "{variant.ServerToClient}"`
			error(
				`{variant.Name} measures Mode Integrity with {what}, and Config.SignetMode = "{mode}" signs no frame on this server: leave {variant.Name} out of this run`,
				0
			)
		end
		local Net = require(package(variant.Package))
		Net.Configure({ Profile = { ServerToClient = variant.ServerToClient, Mac = variant.Mac } })
		return
	end
	if mode == variant.Mode then
		error(
			`{variant.Name} measures Mode {variant.Mode} next to the Signet entry, and Config.SignetMode = "{mode}" already runs the Signet entry in that mode on this server: leave {variant.Name} out of this run`,
			0
		)
	end
	local Net = require(package(variant.Package))
	Net.Configure({ Profile = { Mode = variant.Mode, AllowOffLive = if variant.Mode == "Off" then true else nil } })
end

-- Either peer can fall back if Blake3 is unavailable. Fail setup if the negotiated
-- suite differs from the one the entry claims.
local function checkKernel(variant, Net, side: string)
	local want = MAC_KERNEL[variant.Mac]
	if want == nil then
		return
	end
	local kernel = Net.Stats().Kernel
	if kernel ~= want then
		error(
			`{variant.Name}: the {side} of Packages.{variant.Package} runs the {kernel} MAC suite, not {want} (Profile.Mac "{variant.Mac}"): its Blake3 is missing or failed its self-test`,
			0
		)
	end
end

-- Wait for the published mode before the handshake so a mislabelled copy fails setup.
local function awaitMode(variant, want: string)
	local remotes = package(variant.Package):FindFirstChild("Remotes")
	local deadline = os.clock() + MODE_WAIT
	local published = remotes and remotes:GetAttribute(MODE_ATTRIBUTE)
	while published == nil and os.clock() < deadline do
		task.wait()
		published = remotes and remotes:GetAttribute(MODE_ATTRIBUTE)
	end
	if published ~= want then
		error(
			`{variant.Name}: Packages.{variant.Package} runs Mode {published or "(not published)"}, not {want}; ServerScriptService.SignetConfig must not set Profile.Mode for this run`,
			0
		)
	end
end

local function build(variant)
	local entryMode = variant.Mode or mode
	local version = `{release(variant.Package)} {entryMode}`
	local ownMode = variant.Mode or variant.ServerToClient or variant.Mac
	local scenarioNotes = { LargePayload = UPLOAD_NOTE, MixedStrings = TEXT_NOTE, MixedBroadcast60 = TEXT_NOTE }
	local modeNote = if variant.Mode
		then `Profile.Mode = {entryMode} on this entry's own package copy (Net.Configure before it starts; the Signet entry on this server runs Config.SignetMode)`
		elseif
			variant.ServerToClient
		then `Profile.Mode = {mode} (Config.SignetMode) with Profile.ServerToClient = "{variant.ServerToClient}" on this entry's own package copy (Net.Configure before it starts: server-to-client frames carry a tag and the reliable lanes a sequence number, as client-to-server frames do)`
		elseif
			variant.Mac
		then `Profile.Mode = {mode} (Config.SignetMode) with Profile.Mac = "{variant.Mac}" on this entry's own package copy (Net.Configure before it starts: every signed frame takes the engine's Blake3 tag, not only broadcasts and frames of 512 B or more; server-to-client frames unsigned, the default)`
		elseif
			mode == "Integrity"
		then `Profile.Mode = {mode} (Config.SignetMode), server-to-client frames unsigned (the default)`
		else `Profile.Mode = {mode} (Config.SignetMode)`
	local texts = if variant.Earlier then "" else " User name and title packed (Compact)."
	local notes =
		`Public API only; {modeNote}. FireAll snapshots on the broadcast lane, tuple + Hot small events.{texts} S9 upload as a t.Buffer in a bench-written layout (Net.Define refuses a client->server t.Array(Item, 1024)).`
	return {
		Name = variant.Name,
		Version = if variant.Version then `{version} {variant.Version}` else version,
		Kind = "Signet",
		Family = "Signet",
		Source = "this repository (src/)",
		Remotes = `Packages.{variant.Package}.Remotes H/R/B (RemoteEvent) + U/V (UnreliableRemoteEvent), pre-authored in the package; tagged BenchLib at setup`,
		Notes = if variant.Notes then `{notes} {variant.Notes}` else notes,
		-- The inventory upload uses a hand-packed buffer. Its figures include that
		-- layout and Signet's framing.
		ScenarioNotes = scenarioNotes,

		Server = function(ctx)
			if not ctx.Relax then
				scenarioNotes.LargePayload = UPLOAD_NOTE
					.. "; with shipped limits the ~64 KB/s inventory download is twice Signet's "
					.. "shipped outbound budget (32,768 B/s per player, burst 65,536): Signet paces the broadcast, so "
					.. "latency grows and fewer arrive in the window"
			end
			if ownMode then
				ownProfile(variant)
			end
			local Net, bundle, work, manyBundle, stateBundle, packed = define(variant, ctx)
			if packed == nil then
				scenarioNotes.MixedStrings, scenarioNotes.MixedBroadcast60 = nil, nil
			end
			local S = bundle.Server
			local W = work.Server
			local Z = stateBundle.Server
			local many = manyFaces(manyBundle.Server, ctx.Config.ManyEvents)
			tagRemotes(variant.Package, variant.Name)
			-- Players outside the S12 area see an empty map.
			local away = Net.Group("BenchStateAway")
			Z.Records.SetForGroup(away, {})
			return {
				SendEntities = function(list)
					S.Entities.FireAll(list)
				end,
				SendBools = function(list)
					S.Bools.FireAll(list)
				end,
				SendMixed = function(value)
					S.MixedDown.FireAll(value)
				end,
				OnSmall = function(cb)
					S.Small.On(cb)
				end,
				OnMixed = function(cb)
					S.MixedUp.On(cb)
				end,
				HandleEcho = function(handler)
					S.Echo.Handle(function(player, n)
						return handler(player, n)
					end)
				end,
				SendInventory = function(value)
					W.Inventory.FireAll(value)
				end,
				OnUpload = function(cb)
					W.Upload.On(function(player, payload)
						local ok, value = pcall(Kit.DecodeInventory, payload, Validate.UPLOAD_MAX)
						if ok and Validate.Upload(value) then
							cb(player, value)
						end
					end)
				end,
				SendTargets = function(list)
					W.Targets.FireAll(list)
				end,
				OnHit = function(cb)
					W.Hit.On(cb)
				end,
				SendMany = function(index, a, b)
					many[index].FireAll({ a = a, b = b })
				end,
				OnMany = function(cb)
					for index, event in many do
						event.On(function(player, value)
							cb(player, index, value.a, value.b)
						end)
					end
				end,
				-- Latest coalesces crowd state by entity ID. Rejoining the records
				-- group delivers the current map as a keyframe.
				SendCrowd = function(list)
					Z.Crowd.FireAllEach(list)
				end,
				SendRecords = function(changes)
					local patch = {}
					for _, rec in changes do
						patch[rec.id] = { count = rec.count, level = rec.level, equipped = rec.equipped }
					end
					Z.Records.Patch(patch)
				end,
				JoinRecords = function(player, all)
					local patch = {}
					for _, rec in all do
						patch[rec.id] = { count = rec.count, level = rec.level, equipped = rec.equipped }
					end
					-- Patching unchanged records sends nothing.
					Z.Records.Patch(patch)
					away:Remove(player)
				end,
				LeaveRecords = function(player)
					away:Add(player)
				end,
				EndRecords = function()
					Z.Records.Set({})
					away:Clear()
				end,
				ResetClient = function(player)
					local quarantined = Net.Server.IsQuarantined(player)
					Net.Server.Unquarantine(player)
					if quarantined then
						Net.Server.WaitReady(player, 10)
					end
				end,
			}
		end,

		-- Start the server explicitly because the place mounts Signet without its Boot
		-- scripts.
		ServerReady = function(_ctx)
			local Net = require(package(variant.Package)) :: any
			Net._Start()
			if ownMode then
				awaitMode(variant, entryMode)
			end
			checkKernel(variant, Net, "server")
		end,

		-- Record the negotiated MAC implementation after client setup.
		Kernel = function(_ctx)
			local Net = require(package(variant.Package)) :: any
			return Net.Stats().Kernel
		end,

		-- Lane counters accumulate, so subtract the readings at the window boundaries.
		-- Clients prefix phase flush counters with Phase.
		Frames = function()
			local Net = require(package(variant.Package)) :: any
			local stats = Net.Stats()
			local lanes = stats.Lanes
			local out = {
				RBytesOut = lanes.R.BytesOut,
				RBytesIn = lanes.R.BytesIn,
				BBytesOut = lanes.B.BytesOut,
				BBytesIn = lanes.B.BytesIn,
			}
			for _, lane in { "R", "U", "B", "V" } do
				out[lane .. "Out"], out[lane .. "In"] = lanes[lane].FramesOut, lanes[lane].FramesIn
			end
			for name, n in stats.Phase or {} do
				if name ~= "AimMs" and name ~= "LoMs" then
					out["Phase" .. name] = n
				end
			end
			return out
		end,

		-- The flush sample ring never resets, so percentiles can include earlier
		-- windows. Clients also report the current phase flush Aim and Lo in
		-- microseconds.
		Clock = function()
			local Net = require(package(variant.Package)) :: any
			local stats = Net.Stats()
			local f, phase = stats.Frames, stats.Phase
			return {
				FlushP50Us = f.FlushP50 * 1000,
				FlushP95Us = f.FlushP95 * 1000,
				FlushP99Us = f.FlushP99 * 1000,
				PhaseAimUs = if phase and phase.AimMs then phase.AimMs * 1000 else nil,
				PhaseLoUs = if phase and phase.LoMs then phase.LoMs * 1000 else nil,
			}
		end,

		Client = function(ctx)
			local Net, bundle, work, manyBundle, stateBundle = define(variant, ctx)
			local C = bundle.Client
			local W = work.Client
			local Z = stateBundle.Client
			local many = manyFaces(manyBundle.Client, ctx.Config.ManyEvents)
			-- Setup completes once the client's handshake seals the session.
			local ready, failure = Net.Client.WaitReady(math.max(5, (ctx.Config.SetupTimeout or 30) - 5))
			if not ready then
				error(`Signet handshake did not complete: {failure}`)
			end
			checkKernel(variant, Net, "client")
			return {
				OnEntities = function(cb)
					C.Entities.On(cb)
				end,
				OnBools = function(cb)
					C.Bools.On(cb)
				end,
				OnMixed = function(cb)
					C.MixedDown.On(cb)
				end,
				SendSmall = function(code, value)
					C.Small.Fire(code, value)
				end,
				SendMixed = function(value)
					C.MixedUp.Fire(value)
				end,
				Echo = function(n)
					local result = C.Echo.Try(n)
					if result.Ok then
						return true, result.Value
					end
					return false, result.Error
				end,
				OnInventory = function(cb)
					W.Inventory.On(cb)
				end,
				SendUpload = function(value)
					W.Upload.Fire(Kit.EncodeInventory(value))
				end,
				OnTargets = function(cb)
					W.Targets.On(cb)
				end,
				SendHit = function(target, pos, normal, weapon)
					W.Hit.Fire(target, pos, normal, weapon)
				end,
				OnMany = function(cb)
					for index, event in many do
						event.On(function(value)
							cb(index, value.a, value.b)
						end)
					end
				end,
				SendMany = function(index, a, b)
					many[index].Fire({ a = a, b = b })
				end,
				OnCrowd = function(cb)
					Z.Crowd.On(cb)
				end,
				OnRecords = function(cb)
					local held: { [number]: any } = {}
					local function tell(id: number, rec: any)
						cb(
							id,
							if rec == nil
								then nil
								else { id = id, count = rec.count, level = rec.level, equipped = rec.equipped }
						)
					end
					Z.Records.Observe(function(value, _, changed)
						local map, before = value or {}, held
						held = map
						if changed ~= nil then
							for _, id in changed do
								tell(id, map[id])
							end
							return
						end
						-- Signet delivers the whole map but reuses the table for each
						-- unchanged entry.
						for id, rec in map do
							if before[id] ~= rec then
								tell(id, rec)
							end
						end
						for id in before do
							if map[id] == nil then
								tell(id, nil)
							end
						end
					end)
				end,
			}
		end,
	}
end

local Signet = build({ Name = "Signet", Package = "Signet" })
-- SignetOff, SignetSigned, SignetBlake3 and SignetPrev share this adapter.
Signet.Variant = build
return Signet
