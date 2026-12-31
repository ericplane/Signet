--!nonstrict
-- Fake runtimes, players and codecs isolate the API from its engine dependencies.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signet = ReplicatedStorage.Packages.Signet
local Signal = require(Signet.Core.Signal)
local Const = require(Signet.Core.Const)
local Options = require(Signet.Schema.Options)
local Stats = require(Signet.Features.Stats)
local Groups = require(Signet.Features.Groups)
local Values = require(Signet.Features.Values)
local Use = require(Signet.Features.Use)
local Near = require(Signet.Features.Near)
local Node = require(Signet.Schema.Node)
local Compile = require(Signet.Schema.Compile)
local Canon = require(Signet.Schema.Canon)
local Validate = require(Signet.Codec.Validate)
local Zero = require(Signet.Codec.Zero)

local Fakes = {}

local patches = {}

function Fakes.Patch(module: any, key: string, value: any)
	assert(not table.isfrozen(module), `Fakes.Patch: the module table holding {key} is frozen`)
	table.insert(patches, { Module = module, Key = key, Value = rawget(module, key) })
	module[key] = value
end

function Fakes.RestoreAll()
	for index = #patches, 1, -1 do
		local patch = patches[index]
		patch.Module[patch.Key] = patch.Value
	end
	table.clear(patches)
end

local PLAYERS = { Name = "Players" }

function Fakes.Player(userId: number): any
	return {
		ClassName = "Player",
		Name = `Player{userId}`,
		DisplayName = `Player{userId}`,
		UserId = userId,
		Parent = PLAYERS,
	}
end

function Fakes.Stream(cap: number?): any
	local size = cap or 64
	return {
		Buf = buffer.create(size),
		Cap = size,
		N = 0,
		Refs = {},
		RefN = 0,
		RefCommitted = 0,
		Count = 0,
		Ends = {},
		RefEnds = {},
		Prio = {},
		Born = {},
		Member = {},
		Head = 1,
		HeadOff = 0,
		HeadRef = 0,
		Gen = {},
		GenericLeft = 4096,
		Heap = 0,
		Hwm = 0,
		HwmAt = 0,
	}
end

--- Accepts numbers in range and reports the same failures
--- as the engine for other values.
function Fakes.NumberCodec(max: number?): any
	local limit = max or 100
	local function valid(value: any): boolean
		return type(value) == "number" and value >= 0 and value <= limit and value % 1 == 0
	end
	return {
		Path = "fake",
		Direction = "S2C",
		Tuple = false,
		Arity = 1,
		Size = {
			MinSize = 8,
			MaxSize = 8,
			Fixed = 8,
			MinElemBits = 64,
			Refs = 0,
			MaxRetained = 0,
			Amp = 0,
			Generic = false,
			VarInts = false,
		},
		HeapCharge = 0,
		Private = {},
		Encode = function(_stream: any, b: buffer, c: number, value: any)
			if value == nil then
				error("attempt to perform arithmetic on a nil value")
			end
			if not valid(value) then
				return b, c, Const.Status.EncodeFail
			end
			buffer.writef64(b, c, value)
			return b, c + 8, nil
		end,
		Decode = function()
			return Const.Status.Ok, 0
		end,
		Explain = function(value: any): string?
			if valid(value) then
				return nil
			end
			return `data: expected integer 0..{limit} (t.Int), got {tostring(value)}`
		end,
		ExplainNoValue = function(value: any): string?
			if valid(value) then
				return nil
			end
			return `data: expected integer 0..{limit} (t.Int)`
		end,
	}
end

--- Installs a codec stub for numeric fields, struct shorthand and deterministic hashes.

function Fakes.InstallCodec(): { Compiled: { string }, Checked: { string } }
	local compiled, checked = {}, {}
	Fakes.Patch(Node, "Normalize", function(value, path)
		if Node.IsNode(value) then
			return value
		elseif type(value) == "table" then
			local fields, order = {}, {}
			for key, item in value do
				fields[key] = Node.Normalize(item, `{path}.{key}`)
				table.insert(order, key)
			end
			table.sort(order)
			return Node.Leaf("Struct", { Fields = fields, FieldOrder = order })
		end
		error(`Signet: {path}: expected a codec (t.*) or a table of codecs, got {typeof(value)}`, 0)
	end)
	Fakes.Patch(Node, "Describe", function(node)
		return `t.{node.Kind}`
	end)
	local function fakeCodec(options, arity)
		local codec = Fakes.NumberCodec(255)
		codec.Direction = options.Direction
		codec.Path = options.Path
		codec.Arity = arity
		table.insert(compiled, `{options.Path} {options.Direction}`)
		return codec
	end
	Fakes.Patch(Compile, "Payload", function(node, options)
		return fakeCodec(options, if node.Kind == "None" then 0 else 1)
	end)
	Fakes.Patch(Compile, "Args", function(nodes, options)
		return fakeCodec(options, #nodes)
	end)
	Fakes.Patch(Compile, "CheckMember", function(member)
		table.insert(checked, member.FullName)
	end)
	Fakes.Patch(Canon, "MemberHash", function(member)
		return #member.FullName, 1
	end)
	Fakes.Patch(Canon, "DefineHash", function(_, members)
		return #members, 2
	end)
	Fakes.Patch(Canon, "HashString", function(s)
		return #s, 3
	end)
	Fakes.Patch(Canon, "Hex", function(h0, h1)
		return string.format("%08x%08x", h0, h1)
	end)
	Fakes.Patch(Validate, "Default", function(node, value, root)
		if node.Kind == "U8" and (type(value) ~= "number" or value < 0 or value > 255) then
			return `{root}: expected integer 0..255 (t.U8), got {tostring(value)}`
		end
		return nil
	end)
	Fakes.Patch(Zero, "Of", function(node)
		if node.Kind == "Instance" then
			return false, nil
		elseif node.Kind == "Struct" then
			return true, { n = 0 }
		end
		return true, 0
	end)
	return { Compiled = compiled, Checked = checked }
end

export type FakeRuntime = any

--- Creates a runtime to hold the API state. Options override its realm, host and clock.
function Fakes.Runtime(options: { [string]: any }?): FakeRuntime
	local opts = options or {}
	local clock = { Now = 0, ServerTime = 1000 }
	local heartbeats = {}
	local players = opts.Players or {}
	local rt
	rt = {
		Id = 1,
		Name = opts.Name or "Fake",
		Realm = opts.Realm or "Server",
		Default = opts.Default == true,
		Studio = if opts.Studio == nil then true else opts.Studio,
		EditMode = opts.EditMode == true,
		State = "Created",
		Frame = 0,
		Heartbeats = 0,
		FrameNow = 0,
		ServerTimeNow = 0,
		Defines = {},
		DefineList = {},
		DefinesByName = {},
		Members = {},
		Faces = {},
		Api = nil,
		Config = Options.Config({}),
		Profile = { Byte = 0, Mode = Const.Mode.Integrity, TagBytes = 4, Blake3 = false },
		PlayerStates = {},
		Sessions = {},
		Debug = { Tap = nil },
		Crypto = { Kernel = "Lazy", Ratio = 1 },
		Signals = {
			Ready = Signal.New(),
			HandshakeFailed = Signal.New(),
			Violation = Signal.New(),
			Backlog = Signal.New(),
			ResyncNeeded = Signal.New(),
			Rejected = Signal.New(),
			Quarantined = Signal.New(),
			Stopped = Signal.New(),
		},
		Clock = {
			Now = function()
				return clock.Now
			end,
			ServerTime = function()
				return clock.ServerTime
			end,
			Cpu = os.clock,
		},
		Scheduler = {
			OnHeartbeat = function(callback)
				table.insert(heartbeats, callback)
				return function()
					local index = table.find(heartbeats, callback)
					if index then
						table.remove(heartbeats, index)
					end
				end
			end,
			Spawn = task.spawn,
			Defer = task.defer,
			Delay = task.delay,
			Cancel = task.cancel,
			Wait = task.wait,
		},
		Host = {
			IsStudio = true,
			IsRunning = true,
			IsLive = false,
			GetPlayers = function()
				return table.clone(players)
			end,
			IsPlayer = function(value)
				return type(value) == "table" and value.ClassName == "Player"
			end,
			InPlayers = function(player)
				return player.Parent ~= nil
			end,
			UserId = function(player)
				return player.UserId
			end,
			Name = function(player)
				return player.Name
			end,
			Ping = function(player)
				return if player == nil then 0.05 else player.Ping or 0.1
			end,
			RootPosition = function(player)
				return player.Position
			end,
			LocalPlayer = opts.LocalPlayer,
		},
		-- These test controls are outside Shapes.Runtime.
		_Clock = clock,
		_Heartbeat = function(dt: number)
			for _, callback in table.clone(heartbeats) do
				callback(dt)
			end
		end,
		_HeartbeatCount = function()
			return #heartbeats
		end,
	}
	Stats.Init(rt)
	Groups.Init(rt)
	Values.Init(rt)
	Use.Init(rt)
	Near.Init(rt)
	return rt
end

--- Builds the parts of a MemberRecord that Values, Faces, Stats and Use need. Returns
--- the record and its MemberState on rt.
function Fakes.Member(rt: FakeRuntime, fields: { [string]: any }): (any, any)
	local defineName = fields.DefineName or "Fake"
	local path = fields.Path or "Thing"
	local fullName = `{defineName}.{path}`
	local kind = fields.Kind or "ToServer"
	local record = {
		Name = path,
		Path = path,
		FullName = fullName,
		Kind = kind,
		Tuple = fields.Tuple == true,
		Arity = fields.Arity or 1,
		C2S = kind == "ToServer" or kind == "Duplex" or kind == "Call",
		S2C = kind ~= "ToServer" and kind ~= "Call",
		Options = fields.Options or {
			Delivery = "Reliable",
			Priority = "Normal",
			Cost = 1,
			QueueBeforeReady = true,
			Hot = false,
			Broadcast = "Auto",
			Chunk = false,
			OnInvalid = fields.OnInvalid,
			AllowUnknown = false,
			AllowCustom = false,
			Timeout = 10,
			InFlight = 4,
			Idempotent = false,
			CancelOnTimeout = false,
			RateLimit = { PerSecond = 10, Burst = 20 },
		},
		Payload = { S2C = fields.Codec, C2S = fields.Codec },
		Request = {},
		Response = {},
		Default = fields.Default,
		Hash0 = 0,
		Hash1 = 0,
		Label = `Signet:on:{fullName}`,
	}
	local ds = fields.DefineState or { Record = nil, Mismatch = false, Runtime = rt }
	local ms = {
		Record = record,
		Define = ds,
		Runtime = rt,
		FullName = fullName,
		Listeners = {},
		Guards = {},
		Subscribed = false,
		Yielded = false,
		Waiters = {},
		Warned = {},
	}
	ms.Stats = Stats.Member(rt, ms)
	rt.Members[record] = ms
	return record, ms
end

return Fakes
