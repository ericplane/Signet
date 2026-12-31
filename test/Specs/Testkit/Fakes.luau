--!nonstrict
-- A fake Net._Internal isolates the test kit from the networking engine.

local Fakes = {}

local function fnv16(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = (h * 16777619) % 4294967296
	end
	return bit32.bxor(bit32.rshift(h, 16), bit32.band(h, 0xFFFF))
end

function Fakes.Codec()
	local Writer = {}
	function Writer.VarUInt(b, c, n)
		while n >= 128 do
			buffer.writeu8(b, c, n % 128 + 128)
			n = n // 128
			c += 1
		end
		buffer.writeu8(b, c, n)
		return c + 1
	end
	function Writer.VarInt(b, c, n)
		return Writer.VarUInt(b, c, if n >= 0 then n * 2 else -n * 2 - 1)
	end
	function Writer.Header(b, c, bytes, bits)
		for i = 0, bytes - 1 do
			buffer.writeu8(b, c + i, (bits // 2 ^ (8 * i)) % 256)
		end
		return c + bytes
	end

	local Quant = {}
	function Quant.F16Bits(x)
		local sign = 0
		if x < 0 or (x == 0 and 1 / x < 0) then
			sign = 0x8000
			x = -x
		end
		if x >= 65504 then
			return sign + 0x7BFF
		end
		if x < 6.103515625e-05 then
			return sign + math.floor(x * 16777216 + 0.5)
		end
		local m, e = math.frexp(x)
		local mant = math.floor((m * 2 - 1) * 1024 + 0.5)
		if mant == 1024 then
			mant = 0
			e += 1
		end
		return sign + (e + 14) * 1024 + mant
	end
	function Quant.F24Bits(_x)
		return 0x123456
	end
	function Quant.FloatSteps(min, max, step)
		return math.ceil((max - min) / step)
	end
	function Quant.FloatIndex(v, min, step)
		return math.floor((v - min) / step + 0.5)
	end
	function Quant.AngleIndex(v)
		return math.floor(((v % (2 * math.pi)) / (2 * math.pi)) * 65536 + 0.5) % 65536
	end
	function Quant.TimestampEncode(t)
		return math.floor(t * 1000) % 16777216
	end
	function Quant.AlignedTag(_cf)
		return 0
	end
	function Quant.QuatEncode(_cf, _bits)
		return 1, 2, 3, 4
	end

	local Refs = {}
	function Refs.BindTag(instance)
		local parent = instance.Parent
		return fnv16(instance.ClassName .. "\0" .. instance.Name .. "\0" .. (if parent then parent.Name else ""))
	end

	return { Quant = Quant, Refs = Refs, Writer = Writer }
end

-- Only Connect, Fire and Disconnect are needed from Core/Signal.
local function signal()
	local sig = { Handlers = {} }
	function sig.Connect(_, fn)
		table.insert(sig.Handlers, fn)
		return {
			Disconnect = function()
				local i = table.find(sig.Handlers, fn)
				if i then
					table.remove(sig.Handlers, i)
				end
			end,
		}
	end
	function sig.Fire(_, ...)
		for _, fn in table.clone(sig.Handlers) do
			fn(...)
		end
	end
	return sig
end

--- Creates a fake network with a configurable delay in frames before
--- the server answers Hello.
function Fakes.Net(options: any?)
	local o = options or {}
	local log = {}
	local runtimes = {}
	local Runtime = {}

	local function configure(rt, given)
		rt.Config.Profile = given.Profile or rt.Config.Profile
		for key, value in given.Server or {} do
			rt.Config.Server[key] = value
		end
	end

	function Runtime.New(opts)
		local rt = {
			Options = opts,
			Realm = opts.Realm,
			Name = opts.Name,
			Config = { Server = { ShieldCpu = 0.004, HandlerCpu = { PerSecond = 0.1, Burst = 0.25 } } } :: any,
			DefineList = {},
			State = "Created",
			Studio = opts.Host.IsStudio,
			Registered = {},
			Ready = false,
			ReadyPlayers = {},
			Received = {},
			Outbox = {},
			Disconnects = {},
			Signals = { Violation = signal() },
			Sched = { Air = { [6] = true } }, -- slot 6 marks the scheduler as resting
			Emitted = {},
		}
		configure(rt, opts.Config or {})
		table.insert(log, "New " .. opts.Name)
		table.insert(runtimes, rt)
		return rt
	end

	function Runtime.Configure(rt, config)
		rt.Configured = config
		configure(rt, config)
		table.insert(log, "Configure " .. rt.Name)
	end

	function Runtime.Register(rt, record)
		table.insert(rt.Registered, record)
		table.insert(log, "Register " .. rt.Name .. " " .. record.Name)
		return {}
	end

	function Runtime.Start(rt)
		table.insert(log, "Start " .. rt.Name)
		rt.State = "Started"
		local t = rt.Options.Transport
		local s = rt.Options.Scheduler
		if rt.Realm == "Server" then
			table.insert(
				rt.Disconnects,
				t.Connect("H", function(player, _frame)
					if o.NeverAnswer then
						return
					end
					s.Delay((o.HandshakeFrames or 0) / 60, function()
						rt.ReadyPlayers[player] = true
						t.FireClient("H", player, buffer.fromstring("welcome"))
					end)
				end)
			)
			table.insert(
				rt.Disconnects,
				t.Connect("R", function(player, frame, ...)
					table.insert(rt.Received, { Player = player, Frame = buffer.tostring(frame), Refs = { ... } })
				end)
			)
		else
			table.insert(
				rt.Disconnects,
				t.Connect("H", function(_frame)
					rt.Ready = true
				end)
			)
			table.insert(
				rt.Disconnects,
				s.OnHeartbeat(function()
					local outbox = rt.Outbox
					rt.Outbox = {}
					for _, item in outbox do
						t.FireServer(item.Lane, item.Frame, table.unpack(item.Refs))
					end
				end)
			)
			t.FireServer("H", buffer.fromstring("hello"))
		end
	end

	function Runtime.Stop(rt)
		table.insert(log, "Stop " .. rt.Name)
		rt.State = "Stopped"
		for _, disconnect in rt.Disconnects do
			disconnect()
		end
		table.clear(rt.Disconnects)
	end

	function Runtime.IsReady(rt, player)
		if rt.Realm == "Server" then
			return rt.ReadyPlayers[player] == true
		end
		return rt.Ready
	end

	function Runtime.Pending(rt)
		return #rt.Outbox > 0
	end

	function Runtime.Member(rt, member)
		return { Record = member, Runtime = rt, FullName = member.FullName }
	end

	function Runtime.AppendRaw(rt, ms, body, len, refs, lane)
		local frame = buffer.create(len)
		buffer.copy(frame, 0, body, 0, len)
		table.insert(rt.Outbox, { Lane = lane, Frame = frame, Refs = refs or {}, Member = ms })
	end

	function Runtime.Stats(rt)
		return { Runtime = rt.Name }
	end

	function Runtime.Emit(rt, ms, player, ...)
		table.insert(rt.Emitted, { Member = ms, Player = player, Args = table.pack(...) })
	end

	local faceInfo = setmetatable({}, { __mode = "k" })
	local Faces = {}
	function Faces.Build(rt, record, side)
		return { Runtime = rt, Record = record, Side = side }
	end

	local Api = {}
	function Api.Build(rt)
		return { ApiOf = rt }
	end

	local fakePlayers = setmetatable({}, { __mode = "k" })

	local failureMeta = {
		__tostring = function(self)
			return `Signet: {self.Call} failed: {self.Error}`
		end,
	}

	local internal = {
		Runtime = Runtime,
		Faces = Faces,
		Api = Api,
		FakePlayers = fakePlayers,
		Env = { Sims = 0 },
		Codec = Fakes.Codec(),
		Platform = {
			Roblox = {
				Blake3 = function(): any
					return nil
				end,
			},
		},
		BundleRecord = function(bundle)
			return if type(bundle) == "table" then bundle.Record else nil
		end,
		FaceInfo = function(face)
			local info = faceInfo[face]
			if info == nil then
				return nil
			end
			return info.Runtime, info.Member, info.Side
		end,
		Failure = function(callError, callName, detail)
			return table.freeze(setmetatable({ Error = callError, Call = callName, Detail = detail }, failureMeta))
		end,
	}

	-- Mock and Emit ask FaceInfo about the face, so register it before either runs.
	local function registerFace(face, rt, member, side)
		faceInfo[face] = { Runtime = rt, Member = member, Side = side }
		return face
	end

	return { _Internal = internal }, { Log = log, Runtimes = runtimes, RegisterFace = registerFace }
end

--- Builds a minimal DefineRecord from members keyed by path. Each member supplies Kind
--- and can include Schema, Args and Tuple. Delivery defaults to Reliable.
function Fakes.Bundle(name: string, members: { [string]: any })
	local byPath = {}
	for path, m in members do
		byPath[path] = {
			Name = path,
			Path = path,
			FullName = name .. "." .. path,
			Kind = m.Kind,
			Tuple = m.Tuple == true,
			Schema = m.Schema,
			Args = m.Args,
			C2S = m.Kind == "ToServer" or m.Kind == "Duplex" or m.Kind == "Call",
			S2C = m.Kind == "ToClient" or m.Kind == "Duplex" or m.Kind == "Value" or m.Kind == "CallClient",
			Options = { Delivery = m.Delivery or "Reliable" },
			Payload = m.Payload or {},
		}
	end
	local record = { Name = name, ByPath = byPath }
	return { Record = record }, record
end

return Fakes
