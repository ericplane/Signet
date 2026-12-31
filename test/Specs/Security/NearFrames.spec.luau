--!nonstrict
-- Change one or two fields in records from an unmodified client, seal the frames again
-- with its keys and vary delivery time. The server must keep serving the other player,
-- deliver only values of the declared types, raise no errors and release the sender's
-- state on departure.
-- Set SIGNET_NEAR_GAMES to run more games or SIGNET_NEAR_SEED to choose the first seed.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local SessionServer = require(Signet.Session.Server)
local Frame = require(Signet.Security.Frame)
local Records = require(Signet.Wire.Records)
local Registry = require(Signet.Schema.Registry)
local Reader = require(Signet.Codec.Reader)
local Frag = require(Signet.Wire.Frag)
local Ids = require(Signet.Wire.Ids)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Const = Harness.Const
local CTRL = Const.Ctrl
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

-- selene: allow(global_usage) -- the Lune host publishes itself on _G (absent in Studio)
local host = (_G :: any).__SignetHost
local Env = if host ~= nil then host.Env else {}
local GAMES = tonumber(Env.SIGNET_NEAR_GAMES) or 4
local FIRST = tonumber(Env.SIGNET_NEAR_SEED) or 1

local arena = Instance.new("Folder")
arena.Name = "NearFrames"
arena.Parent = game:GetService("Workspace")
local parts = {}
for i = 1, 40 do
	parts[i] = Instance.new("Part")
	parts[i].Name = `N{i}`
	parts[i].Parent = arena
end

local Part = t.Instance.BasePart
local FAST = { PerSecond = 300, Burst = 600 }
local Main = Net.Define("NearFrames", {
	Mark = Net.ToServer({ n = t.U32 }, { RateLimit = FAST }),
	Step = Net.ToServer({ n = t.U32 }, { Delivery = "Unreliable", RateLimit = FAST }),
	Tell = Net.ToClient({ n = t.U32 }),
	News = Net.ToClient({ n = t.U32 }),
	Blip = Net.ToClient({ n = t.U32 }, { Delivery = "Unreliable" }),
	Where = Net.ToClient({ id = t.U8, n = t.U32 }, { Delivery = "Latest", LatestKey = "id" }),
	Echo = Net.Call(t.U32, t.U32, { RateLimit = FAST }),
	Offer = Net.ToClient(t.Ticket("NearFrames")),
	Claim = Net.ToServer({ ticket = t.Ticket("NearFrames"), n = t.U8 }, { RateLimit = FAST }),
	Spot = Net.ToServer({ who = Part, at = t.Vector3() }, { RateLimit = FAST }),
	Spots = Net.ToServer(t.Array(Part, 30)),
	Name = Net.ToServer({ name = t.String(20), tags = t.Set(t.Enum("a", "b", "c"), 3) }),
	Tree = Net.ToServer(t.Variant({
		leaf = t.F32,
		node = t.Array(t.Struct({ k = t.Int(-5, 5), v = t.Optional(t.F32) }), 9),
		dict = t.Map(t.U8, t.String(9), 9),
	})),
	Loose = Net.ToServer(t.Unknown(600), { AllowUnknown = true }),
	Slow = Net.ToServer(t.Buffer(3000), { Priority = "Low" }),
	Race = Net.ToServer({ n = t.U16 }, { Delivery = "Unordered" }),
	Near = Net.ToServer({ id = t.U8, who = Part }, { Delivery = "Latest", LatestKey = "id" }),
	Turn = Net.ToServer(t.F32, { Delivery = "Latest" }),
	Save = Net.Call(t.Buffer(900), t.U8, { Idempotent = true }),
	Ask = Net.Call({ who = Part, n = t.U8 }, t.U16, { CancelOnTimeout = true, Timeout = 0.2 }),
	Which = Net.CallClient(t.U8, t.Array(Part, 30)),
	Gold = Net.Value(t.U32),
})
local Extra = Net.Define("NearFramesExtra", {
	Up = Net.ToServer(t.String(200), { RateLimit = FAST }),
}, { Audience = "Granted" })
local EVENTS = string.split("Claim Spot Spots Name Tree Loose Slow Race Near Turn", " ")

local function dice(seed: number): (number) -> number
	local state = seed * 15485863 % 2147483647 + 1
	return function(n)
		state = state * 48271 % 2147483647
		return state // 7 % n + 1
	end
end

local function varUInt(n: number): string
	local out = ""
	while n >= 128 do
		out ..= string.char(n % 128 + 128)
		n //= 128
	end
	return out .. string.char(n)
end

-- Each record keeps its bytes and references. Each mark gives the offset, length and
-- value of a field the test can change.
type Piece = { Bytes: string, Refs: { any }, Marks: { { number } } }

-- Returns nil for unreadable payloads, such as a frame from a previous session with
-- different ids.
local function take(srt, client, payload: buffer, refs: { any }, refN: number): { Piece }?
	local ids, members = client.Client.IdsC2S, Registry.IdMap(srt, "C2S")
	local stop = buffer.len(payload)
	local r = Reader.New(false)
	Reader.Reset(r, payload, 0, stop, refs, refN, "C2S")
	r.Host, r.Skip = srt.Host, true
	local pieces: { Piece } = {}
	local c, marks = 0, {}
	local function number(groups: number): number?
		local at, value, scale = c, 0, 1
		for _ = 1, groups do
			if c >= stop then
				return nil
			end
			local byte = buffer.readu8(payload, c)
			c += 1
			value += byte % 128 * scale
			scale *= 128
			if byte < 128 then
				table.insert(marks, { at, c - at, value })
				return value
			end
		end
		return nil
	end
	local function fixed(size: number)
		table.insert(marks, { c, 1, if c < stop then buffer.readu8(payload, c) else 0 })
		c += size
	end
	local function body(ms): boolean
		local call = ms.Record.Kind == "Call"
		local codec = (if call then ms.Record.Request else ms.Record.Payload).C2S
		if codec == nil then
			return false
		elseif call then
			if number(4) == nil then
				return false
			elseif ms.Record.Options.Idempotent then
				local len = number(1)
				if len == nil then
					return false
				end
				c += len
			end
		elseif ms.Record.Options.Delivery == "Unordered" then
			fixed(4)
		end
		local at = c
		local ok, _, after = pcall(codec.Decode, r, c, {}, 1)
		if not ok or type(after) ~= "number" or after < at or after > stop then
			return false
		end
		if after > at then
			fixed(0)
		end
		c = after
		return true
	end
	local function record(): boolean
		local id = number(3)
		if id == nil then
			return false
		elseif id ~= 0 then
			local ms = members[Ids.Decode(ids, id)]
			return ms ~= nil and body(ms)
		end
		local kind = number(1)
		if kind == CTRL.Confirm then
			fixed(Const.ConfirmNonceBytes + 1)
		elseif kind == CTRL.RpcRes or kind == CTRL.RpcErr then
			if number(4) == nil then
				return false
			elseif kind == CTRL.RpcErr then
				fixed(1)
			end
			local len = number(4)
			if len == nil then
				return false
			elseif kind == CTRL.RpcRes then
				if len % 2 == 1 then
					local n = number(1)
					r.RefCursor += n or 0
				end
				len //= 2
			end
			c += len
		elseif kind == CTRL.Frag then
			fixed(0)
			local status, _, _, chunkOff, chunkLen, after, n = Frag.ReadRecord(payload, c, stop)
			if status ~= Const.Status.Ok then
				return false
			end
			for at = c + 1, chunkOff - 1 do
				table.insert(marks, { at, 1, buffer.readu8(payload, at) })
			end
			r.RefCursor += n
			c = chunkOff + chunkLen
			assert(after == c, "a FRAG ends with its chunk")
		elseif kind == CTRL.RpcCancel then
			return number(4) ~= nil
		elseif kind == CTRL.DefineAck then
			for _ = 1, number(4) or 0 do
				if number(4) == nil then
					return false
				end
				fixed(1)
			end
		elseif kind == CTRL.Resync then
			fixed(1)
		elseif kind == CTRL.PhaseAsk then
			if client.Profile.Mode == Const.Mode.Off then
				fixed(1)
			end
		elseif kind == CTRL.Batch or kind == CTRL.Run then
			local ms = members[Ids.Decode(ids, number(3) or 0)]
			if ms == nil then
				return false
			elseif kind == CTRL.Run then
				fixed(0)
				c = stop
				return true
			end
			for _ = 1, number(1) or 0 do
				if not body(ms) then
					return false
				end
			end
		else
			return false
		end
		return true
	end
	while c < stop do
		local start, ref = c, r.RefCursor
		marks = {}
		if not record() or c > stop then
			return nil
		end
		for _, mark in marks do
			mark[1] -= start
		end
		table.insert(pieces, {
			Bytes = buffer.readstring(payload, start, c - start),
			Refs = table.move(refs, ref + 1, r.RefCursor, 1, {}),
			Marks = marks,
		})
	end
	return pieces
end

local function splice(s: string, at: number, len: number, with: string): string
	return string.sub(s, 1, at) .. with .. string.sub(s, at + len + 1)
end

-- Count entries by runtime table path. Long strings and non-string keys share a path so
-- their totals can be compared between visits.
local SKIP = {}
for _, name in
	string.split("Record Crypto Faces Transport Clock Scheduler Why Pay Tickets TicketScopes RxMembers LatestRx", " ")
do
	-- Leaks checks player state separately. Rings, scratch lists
	-- and member marks fill once.
	SKIP[name] = true
end
local function shape(root: any): { [string]: number }
	-- Gate.OnR adds one entry per member to _FastEpoch, which also fills just once.
	local out, met = {}, { [root._FastEpoch] = true }
	local function walk(value: any, path: string, depth: number)
		if type(value) ~= "table" or met[value] or depth > 14 then
			return
		end
		met[value] = true
		if getmetatable(value) ~= nil then
			-- Skip tables with metatables because the collector controls the lifetime
			-- of weak entries.
			return
		end
		local n = 0
		for k, v in next, value do
			-- Named record fields can appear and disappear during ordinary play. Count
			-- the other entries.
			if type(k) ~= "string" or string.find(k, "^[%a_]+$") == nil then
				n += 1
			end
			if not SKIP[k] then
				walk(v, `{path}.{if type(k) == "string" and #k < 24 then k else "*"}`, depth + 1)
			end
		end
		out[path] = (out[path] or 0) + n
	end
	walk(root, "rt", 0)
	return out
end

-- Count the operations the games actually exercise.
local seen: { [string]: number } = {}
local function count(what: string)
	seen[what] = (seen[what] or 0) + 1
end

local function play(seed: number, hostile: boolean)
	local roll = dice(seed)
	local function pick(list)
		return list[roll(#list)]
	end
	local mode, tag = pick({ "Off", "Integrity", "Integrity" }), pick({ 4, 8 })
	local policy = pick({ "Report", "Report", "Report", "Quarantine" })
	local sim = track.Loopback(Main, {
		Mode = mode,
		Players = 1,
		Seed = seed,
		Defines = { Extra },
		Conditions = { Latency = pick({ 0, 0.03 }) },
		Config = {
			Profile = {
				TagBytes = tag,
				SaltIds = roll(4) ~= 1,
				Mac = pick({ "Hybrid", "Poly1305", "Blake3" }),
				ServerToClient = pick({ "Signed", "Unsigned" }),
			},
			Server = {
				Policy = policy,
				ClientFlush = pick({ "Phase", "Timer" }),
				-- Allow room for the extra frames alongside the client's own traffic.
				Limits = { RelFps = 240, RelFpsBurst = 1200, RelBps = 500000, RelBpsBurst = 1000000 },
			},
		},
	})
	local srt, server = Harness.Server(sim), sim.Server
	local bob = sim.Players[1]
	local problems: { string } = {}
	local function problem(text: string)
		if #problems < 8 then
			table.insert(problems, text)
		end
	end

	-- The gate reports a parser exception as Malformed. Catch it
	-- here so it fails the spec.
	local parse = Records.Parse
	local function watch(...)
		local ok, status = xpcall(parse, function(err)
			problem(`Records.Parse raised: {err}\n{debug.traceback()}`)
			return err
		end, ...)
		return if ok then status else Const.Status.Malformed
	end

	-- Check the type of every value that reaches the game against
	-- the member's declaration.
	local heard = {}
	for _, name in EVENTS do
		local member = Harness.Internal.BundleRecord(Main).ByPath[name]
		server[name].On(function(_, value)
			heard[name] = (heard[name] or 0) + 1
			local why = member.Payload.C2S.Explain(value)
			if why ~= nil then
				problem(`{name} was handed a wrong value: {why}`)
			end
		end)
	end
	sim.ServerOf(Extra).Up.On(function(_, text)
		if type(text) ~= "string" or #text > 200 then
			problem("Up was handed a wrong value")
		end
	end)
	server.Save.Handle(function(call)
		return if type(call.Key) == "string" then 1 else error("no key")
	end)
	server.Ask.Handle(function(_, ask)
		task.wait(ask.n % 5 / 10)
		return ask.n
	end)

	-- Number Bob's traffic in both directions, including calls. Track sends, deliveries
	-- and the frame of each send.
	local clock = 0
	local lines: { [string]: any } = {}
	local function line(name: string)
		local sent, last, late = {}, 0, 0
		lines[name] = {
			Send = function(): number
				table.insert(sent, clock)
				return #sent
			end,
			Hear = function(n: number)
				if n ~= last + 1 then
					problem(`{name}: {n} came after {last}`)
				end
				last = n
				late = math.max(late, clock - (sent[n] or math.huge))
			end,
			Done = function()
				if last ~= #sent then
					problem(`{name}: {last} of {#sent} came`)
				elseif late > 12 then
					problem(`{name}: one came {late} frames late`)
				end
			end,
		}
		return lines[name]
	end
	local up, fly, down, news, echo = line("Mark"), line("Step"), line("Tell"), line("News"), line("Echo")
	server.Mark.On(function(player, mark)
		if player == bob then
			up.Hear(mark.n)
		end
	end)
	server.Step.On(function(player, step)
		if player == bob then
			fly.Hear(step.n)
		end
	end)
	server.Echo.Handle(function(_, n)
		return n
	end)
	local me = sim.As(bob)
	me.Tell.On(function(tell)
		down.Hear(tell.n)
	end)
	me.News.On(function(item)
		news.Hear(item.n)
	end)
	me.Which.Handle(function(n)
		return table.move(parts, 1, n, 1, {})
	end)
	local gold = 0
	local function serve()
		clock += 1
		me.Mark.Fire({ n = up.Send() })
		me.Step.Fire({ n = fly.Send() })
		server.Tell.Fire(bob, { n = down.Send() })
		server.News.FireAll({ n = news.Send() })
		if clock % 5 == 0 then
			gold += 1
			server.Gold.SetFor(bob, gold)
			local n = echo.Send()
			sim.Spawn(function()
				local back = me.Echo.Try(n)
				if back.Ok and back.Value == n then
					echo.Hear(n)
				else
					problem(`Echo {n} gave {if back.Ok then back.Value else back.Error}`)
				end
			end)
		end
	end

	-- Each delayed send keeps the lane, sealed frame, references,
	-- reference count and sender.
	local late = {}
	-- Keep records across phases and sessions so later frames can reuse them.
	local library: { Piece } = {}

	local function hostileClient(mallory)
		local client = Harness.Client(sim, mallory)
		local transport = client.Transport
		local fire = transport.FireServer
		local function seal(lane: string, payload: string): buffer
			local p = client.Profile
			local tx = if lane == "U" then client.Client.TxU else client.Client.TxR
			local src = buffer.fromstring(payload)
			return Frame.Seal(
				client.Crypto,
				tx,
				{ Mode = p.Mode, TagBytes = p.TagBytes, Blake3 = p.Blake3 },
				lane == "U",
				0,
				0,
				src,
				0,
				#payload
			)
		end
		local function value(old: number): number
			return pick({
				0,
				1,
				2,
				7,
				127,
				128,
				255,
				256,
				16383,
				16384,
				65535,
				2097152,
				old + 1,
				math.max(old - 1, 0),
				old * 2,
			})
		end
		local function mark(piece: Piece): Piece
			local m = piece.Marks[roll(#piece.Marks)]
			if m == nil then
				return piece
			end
			local with = if m[2] == 1 and roll(2) == 1 then string.char(value(m[3]) % 256) else varUInt(value(m[3]))
			if roll(12) == 1 then
				with = string.rep("\128", roll(4)) .. "\0" -- overlong integer encoding
			end
			return { Bytes = splice(piece.Bytes, m[1], m[2], with), Refs = piece.Refs, Marks = {} }
		end
		local function control(): Piece
			local kind = pick({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 14, 15, 16, 17, 18, 19, 20 })
			local corr = varUInt(pick({ 0, 1, 2, 3, roll(60), 16384 }))
			local body = ""
			if kind == CTRL.RpcRes then
				body = corr .. varUInt(pick({ 0, 1, 2, 8 })) .. string.rep("\1", roll(6))
			elseif kind == CTRL.RpcErr then
				body = corr .. string.char(roll(12)) .. varUInt(roll(4)) .. "why?"
			elseif kind == CTRL.RpcCancel then
				body = corr
			elseif kind == CTRL.DefineAck then
				local n = roll(3)
				body = varUInt(n)
				for _ = 1, n do
					body ..= varUInt(roll(4) - 1) .. string.char(pick({ 0, 0, 1, 2, 9 }))
				end
			elseif kind == CTRL.Frag then
				local flags, len = roll(8) - 1, roll(9)
				body = string.char(flags)
				if flags >= 4 then
					body ..= string.char(roll(3))
				end
				if flags % 2 == 1 then
					body ..= varUInt(pick({ len, roll(3000), 65536, 65537, 2097151 }))
				end
				body ..= varUInt(len) .. string.rep("\0", len)
			elseif kind == CTRL.Resync or kind == CTRL.PhaseAsk then
				body = if roll(2) == 1 then string.char(roll(5) - 1) else ""
			else
				body = string.rep(string.char(roll(256) - 1), roll(12) - 1)
			end
			return { Bytes = "\0" .. string.char(kind) .. body, Refs = {}, Marks = {} }
		end
		-- Each choice changes a list of records once.
		local CHANGES: { { any } } = {
			{
				"Mark",
				function(list)
					local i = roll(#list)
					list[i] = mark(list[i])
				end,
			},
			{
				"Mark",
				function(list)
					local i = roll(#list)
					list[i] = mark(list[i])
				end,
			},
			{
				"Byte",
				function(list)
					local piece = table.clone(pick(list))
					piece.Bytes = splice(piece.Bytes, roll(#piece.Bytes) - 1, 1, string.char(roll(256) - 1))
					list[roll(#list)] = piece
				end,
			},
			{
				"Short",
				function(list)
					local piece = table.clone(list[#list])
					piece.Bytes = string.sub(piece.Bytes, 1, roll(#piece.Bytes))
					list[#list] = piece
				end,
			},
			{
				"Drop",
				function(list)
					table.remove(list, roll(#list))
				end,
			},
			{
				"Again",
				function(list)
					table.insert(list, roll(#list), pick(list))
				end,
			},
			{
				"Swap",
				function(list)
					local i, j = roll(#list), roll(#list)
					list[i], list[j] = list[j], list[i]
				end,
			},
			{
				"Old",
				function(list)
					table.insert(list, roll(#list), pick(library))
				end,
			},
			{
				"Control",
				function(list)
					table.insert(list, roll(#list + 1), control())
				end,
			},
			{
				"Many",
				function(list)
					local piece = pick(list)
					for _ = 1, math.min(pick({ 10, 90, 300 }), 12000 // #piece.Bytes) do
						table.insert(list, piece)
					end
				end,
			},
			{
				"Batch",
				function(list)
					-- Repeat the id and body as a BATCH or RUN.
					local piece = pick(list)
					if #piece.Bytes > 1 and string.byte(piece.Bytes) ~= 0 then
						local idLen = if string.byte(piece.Bytes) >= 128 then 2 else 1
						local id, rest, n =
							string.sub(piece.Bytes, 1, idLen), string.sub(piece.Bytes, idLen + 1), roll(12)
						local run = roll(2) == 1
						local refs = {}
						for _ = 1, n do
							table.move(piece.Refs, 1, #piece.Refs, #refs + 1, refs)
						end
						table.insert(list, {
							Bytes = "\0" .. (if run
								then "\19" .. id
								else "\14" .. id .. string.char(pick({ n, n, n + 1 }))) .. string.rep(rest, n),
							Refs = refs,
							Marks = {},
						})
					end
				end,
			},
			{
				"Chunks",
				function(list)
					local i = roll(#list)
					local piece = list[i]
					local cut = roll(#piece.Bytes)
					if #piece.Bytes > cut then
						local total = pick({ #piece.Bytes, #piece.Bytes, #piece.Bytes + 1, #piece.Bytes - 1 })
						list[i] = {
							Bytes = "\0\4\1" .. varUInt(total) .. varUInt(cut) .. string.sub(piece.Bytes, 1, cut),
							Refs = {},
							Marks = {},
						}
						local refN = #piece.Refs
						table.insert(list, i + 1, {
							Bytes = "\0\4" .. (if refN > 0 then "\6" .. string.char(refN) else "\2") .. varUInt(
								#piece.Bytes - cut
							) .. string.sub(piece.Bytes, cut + 1),
							Refs = piece.Refs,
							Marks = {},
						})
						if roll(4) == 1 then
							table.remove(list, i + roll(2) - 1) -- drop one of the pair
						end
					end
				end,
			},
		}
		transport.FireServer = function(lane, frame, ...)
			local tx = if lane == "U" then client.Client.TxU else client.Client.TxR
			if not hostile or tx == nil or (lane ~= "R" and lane ~= "U") then
				return fire(lane, frame, ...)
			end
			local off = client.Profile.Mode == Const.Mode.Off
			local at = if lane == "U" then 2 elseif off then 0 else 1
			local len = buffer.len(frame) - at - (if off then 0 else client.Profile.TagBytes)
			local refs, refN = { ... }, select("#", ...)
			local payload = buffer.create(len)
			buffer.copy(payload, 0, frame, at, len)
			local list = take(srt, client, payload, refs, refN)
			count(if list ~= nil then "Read" else "Unread")
			if list == nil or #list == 0 then
				return fire(lane, frame, ...)
			end
			for _, piece in list do
				if #library < 200 then
					table.insert(library, piece)
				else
					library[roll(200)] = piece
				end
			end
			if roll(3) ~= 1 then
				return fire(lane, frame, ...)
			end
			local to = if roll(20) == 1 then (if lane == "R" then "U" else "R") else lane
			for _ = 1, roll(2) do
				if #list > 0 then
					local change = pick(CHANGES)
					count(change[1])
					change[2](list)
				end
			end
			local text, given, n = {}, {}, 0
			for i, piece in list do
				text[i] = piece.Bytes
				for k = 1, #piece.Refs do
					n += 1
					given[n] = piece.Refs[k]
				end
			end
			if roll(6) == 1 then
				local how = roll(4)
				if how == 1 then
					n = math.max(n - 1, 0)
				elseif how == 2 then
					n += 1
					given[n] = parts[1]
				elseif how == 3 and n > 0 then
					given[roll(n)] = nil
				elseif n > 0 then
					given[roll(n)] = pick({ arena, parts[2], game:GetService("Workspace") })
				end
			end
			if roll(2) == 1 and not (off and lane == "R") then
				-- Reuse the client's sequence to replace its frame. Otherwise send the
				-- original first.
				tx.Seq -= 1
			else
				fire(lane, frame, ...)
			end
			if roll(15) == 1 then
				local side = if to == "U" then client.Client.TxU else client.Client.TxR
				side.Seq += pick({ 1, 5, 100, 300 })
			end
			local body = string.sub(table.concat(text), 1, if to == "U" then 940 else 16000)
			local sealed = seal(to, body)
			if roll(12) == 1 then
				table.insert(late, { to, sealed, given, n, mallory })
				count("Late")
				return
			end
			for _ = 1, if roll(200) == 1 then 1000 elseif roll(20) == 1 then 2 else 1 do
				fire(to, sealed, unpack(given, 1, n))
			end
		end
	end

	local shapes = {}
	-- Each visit takes Mallory through joining, sending, a key change, a grant, a
	-- revoke and departure.
	local function visit()
		local mallory = sim.AddPlayer()
		hostileClient(mallory)
		local his = sim.As(mallory)
		his.Offer.On(function(ticket)
			his.Claim.Fire({ ticket = ticket, n = 1 })
			his.Claim.Fire({ ticket = ticket, n = 2 })
		end)
		his.Which.Handle(function(n)
			return table.move(parts, 1, n, 1, {})
		end)
		local function some(): BasePart
			return parts[roll(#parts)]
		end
		local sends = {
			function()
				for _ = 1, pick({ 1, 9, 30 }) do
					his.Mark.Fire({ n = roll(9) })
				end
			end,
			function()
				his.Step.Fire({ n = roll(9) })
			end,
			function()
				server.Offer.Fire(mallory, sim.ServerNet.Server.Issue(mallory, "NearFrames", 1, { Uses = roll(2) }))
			end,
			function()
				his.Spot.Fire({ who = some(), at = Vector3.one })
			end,
			function()
				his.Spots.Fire(table.move(parts, 1, roll(30), 1, {}))
			end,
			function()
				his.Name.Fire({ name = string.rep("n", roll(20)), tags = { a = true } })
			end,
			function()
				his.Tree.Fire(pick({
					{ Type = "leaf", Value = 1.5 },
					{ Type = "node", Value = { { k = -5 }, { k = 5, v = 1 } } },
					{ Type = "dict", Value = { [1] = "one", [9] = "nine" } },
				}))
			end,
			function()
				his.Loose.Fire({ a = roll(99), b = string.rep("y", roll(90)), c = { "z", true, 1.5 } })
			end,
			function()
				his.Slow.Fire(buffer.create(pick({ 0, 3, 3000 })))
			end,
			function()
				his.Race.Fire({ n = roll(99) })
			end,
			function()
				for id = 1, roll(40) do
					his.Near.Fire({ id = id, who = some() })
				end
			end,
			function()
				his.Turn.Fire(roll(9))
			end,
			function()
				sim.Spawn(his.Save.Try, buffer.create(roll(900)), { Key = string.rep("k", roll(64)) })
			end,
			function()
				sim.Spawn(his.Ask.Try, { who = some(), n = roll(9) })
			end,
			function()
				sim.Spawn(his.Echo.Try, roll(99))
			end,
			function()
				sim.Spawn(server.Which.Try, mallory, roll(30))
			end,
			function()
				sim.ServerNet.Server[pick({ "Grant", "Revoke" })](mallory, "NearFramesExtra")
			end,
			function()
				-- The client may have no grant for this define.
				pcall(sim.AsOf(Extra, mallory).Up.Fire, string.rep("z", roll(200)))
			end,
			function()
				local session = Harness.Session(sim, mallory)
				if roll(6) == 1 and session ~= nil and session.State == "Est" then
					SessionServer.Rehello(srt, session, Const.Rehello.InboundOverflow)
				end
			end,
		}
		for _ = 1, 150 do
			serve()
			for _ = 1, roll(3) do
				pick(sends)()
			end
			if late[1] ~= nil and roll(12) == 1 then
				local old = table.remove(late, roll(#late))
				sim.Inject(mallory, old[1], old[2], unpack(old[3], 1, old[4]))
			end
			Harness.Frames(sim, 1)
		end
		hostile = false
		for _ = 1, 60 do
			serve()
			Harness.Frames(sim, 1)
		end
		hostile = true
		sim.RemovePlayer(mallory)
		for _ = 1, 30 do
			serve()
			Harness.Frames(sim, 1)
		end
		shapes[#shapes + 1] = shape(srt)
		local leaks = Harness.Leaks(srt, mallory)
		if leaks[1] ~= nil then
			problem(`kept of a player who left: {table.concat(leaks, ", ")}`)
		end
	end

	Records.Parse = watch
	local ok, err = pcall(function()
		visit()
		visit()
		visit()
		for path, n in shapes[3] do
			local before = shapes[2][path] or 0
			if n > before then
				problem(`{path} holds {n} entries after a third visit, {before} after the second`)
			end
		end
		for _ = 1, 30 do
			serve()
			Harness.Frames(sim, 1)
		end
	end)
	Records.Parse = parse
	if not ok then
		problem(`the game raised: {err}`)
	end
	clock += 1
	Harness.Frames(sim, 30)
	for _, l in lines do
		l.Done()
	end
	for _, text in MockNet.TakeErrors(sim._MockNet) do
		problem(`raised: {text}`)
	end
	if next(Harness.PlayerState(sim, bob).Strikes) ~= nil then
		problem("Bob was struck")
	end
	if ok and me.Gold.Get() ~= gold then
		problem("Bob's Gold is not what was set")
	end
	return problems
end

describe("frames that are nearly right", function()
	it("raise nowhere, reach the game as declared, and leave the other player alone", function()
		local wrong = {}
		for seed = FIRST, FIRST + GAMES - 1 do
			local problems = play(seed, true)
			track.Cleanup()
			if problems[1] ~= nil then
				table.insert(wrong, `game {seed}: {table.concat(problems, "\n  ")}`)
				if #wrong >= 5 then
					break
				end
			end
		end
		expect(table.concat(wrong, "\n")).toBe("")
		-- Require each change and record kind to occur so idle games cannot pass.
		if GAMES >= 4 then
			for _, name in string.split("Mark Byte Short Drop Again Swap Old Control Many Batch Chunks Late", " ") do
				expect({ name, (seen[name] or 0) > 10 }).toEqual({ name, true })
			end
			expect(seen.Read).toBeGreaterThan(20 * (seen.Unread or 0))
		end
	end)
end)

-- Delay, duplicate and reorder server frames across handshakes, group key changes,
-- grants and revokes.
local function deliver(seed: number): { string }
	local roll = dice(seed)
	local function pick(list)
		return list[roll(#list)]
	end
	local mode = pick({ "Off", "Integrity", "Integrity" })
	local signed = mode ~= "Off" and roll(2) == 1
	-- Roblox preserves reliable delivery order, but the tag must still hold when this
	-- case disturbs reliable frames too.
	local harsh = signed and roll(2) == 1
	local sim = track.Loopback(Main, {
		Mode = mode,
		Players = 1,
		Seed = seed,
		Defines = { Extra },
		Conditions = { Latency = 0.02 },
		Config = {
			Profile = { ServerToClient = if signed then "Signed" else "Unsigned", SaltIds = roll(4) ~= 1 },
			Server = { Policy = "Report" },
		},
	})
	local srt, server, alice = Harness.Server(sim), sim.Server, sim.Players[1]
	local problems: { string } = {}
	local me = sim.As(alice)
	local told, near, stepped = 0, {}, 0
	me.Tell.On(function(tell)
		if tell.n <= told then
			table.insert(problems, `Tell {tell.n} came after {told}`)
		end
		told = tell.n
	end)
	me.News.On(function(item)
		if type(item.n) ~= "number" then
			table.insert(problems, "News was handed a wrong value")
		end
	end)
	me.Where.On(function(where)
		if where.n <= (near[where.id] or 0) then
			table.insert(problems, `Where {where.id} went back from {near[where.id]} to {where.n}`)
		end
		near[where.id] = where.n
	end)
	server.Step.On(function(_, step)
		stepped = math.max(stepped, step.n)
	end)

	local transport, waiting, calm = srt.Transport, {}, false
	local function disturb(send, lane, ...)
		local args, n = { ... }, select("#", ...)
		local loose = lane == "U" or lane == "V"
		if calm or lane == "H" or not (loose or harsh) or roll(if loose then 4 else 25) ~= 1 then
			return send(lane, ...)
		end
		if roll(2) == 1 then
			send(lane, ...) -- send once here and again later
		end
		table.insert(waiting, {
			At = roll(60),
			Send = function()
				send(lane, unpack(args, 1, n))
			end,
		})
	end
	local one, all = transport.FireClient, transport.FireAllClients
	transport.FireClient = function(lane, ...)
		return disturb(one, lane, ...)
	end
	transport.FireAllClients = function(lane, ...)
		return disturb(all, lane, ...)
	end
	local n = 0
	local function frame()
		n += 1
		server.Tell.Fire(alice, { n = n })
		server.News.FireAll({ n = n })
		server.Where.FireAll({ id = n % 5, n = n })
		server.Where.Fire(alice, { id = 9, n = n })
		server.Gold.SetFor(alice, n)
		me.Step.Fire({ n = n })
		for i = #waiting, 1, -1 do
			local item = waiting[i]
			item.At -= 1
			if item.At <= 0 or calm then
				table.remove(waiting, i)
				item.Send()
			end
		end
		Harness.Frames(sim, 1)
	end
	for _ = 1, 300 do
		if roll(25) == 1 then
			local what = roll(4)
			local session = Harness.Session(sim, alice)
			if what == 1 then
				sim.ServerNet.Server.RotateGroupKey()
			elseif what == 2 and session ~= nil and session.State == "Est" and roll(2) == 1 then
				SessionServer.Rehello(srt, session, Const.Rehello.InboundOverflow)
			else
				sim.ServerNet.Server[pick({ "Grant", "Revoke" })](alice, "NearFramesExtra")
			end
		end
		frame()
	end
	calm = true
	-- A client missing a reliable frame can ask for new keys
	-- at most once in 65 seconds.
	for i = 1, 5000 do
		frame()
		local oldest = near[9] or 0
		for id = 0, 4 do
			oldest = math.min(oldest, (near[id] or 0) + 5)
		end
		if told >= n - 3 and oldest >= n - 5 and stepped >= n - 5 and i > 60 then
			break
		end
	end
	for name, last in { Tell = told, ["Where to one"] = near[9] or 0, Step = stepped, Gold = me.Gold.Get() or 0 } do
		if last < n - 6 then
			table.insert(problems, `{name} stopped at {last} of {n}`)
		end
	end
	-- Losing a reliable frame could hide the notice that broadcasts may resume. Roblox
	-- delivers those frames reliably.
	local live = Harness.Client(sim, alice).DefinesByName.NearFrames.Live
	for i = 0, if harsh and not live then -1 else 4 do
		if (near[i] or 0) < n - 12 then
			table.insert(problems, `Where to all stopped at {near[i]} of {n}`)
		end
	end
	for _, text in MockNet.TakeErrors(sim._MockNet) do
		table.insert(problems, `raised: {text}`)
	end
	if next(Harness.PlayerState(sim, alice).Strikes) ~= nil then
		table.insert(problems, "the client was struck")
	end
	return problems
end

-- Give one player a way to renew keys. In Off mode only the sequence
-- number identifies a datagram.
local function renewable(mode: string, serverToClient: string)
	local sim = track.Loopback(Main, {
		Mode = mode,
		Players = 1,
		Conditions = { Latency = 0.02 },
		Config = { Profile = { ServerToClient = serverToClient } },
	})
	local srt, alice = Harness.Server(sim), sim.Players[1]
	local heard = { Blip = 0, Where = 0 }
	sim.As(alice).Blip.On(function()
		heard.Blip += 1
	end)
	sim.As(alice).Where.On(function(where)
		expect(where.n > heard.Where).toBe(true)
		heard.Where = where.n
	end)
	return sim,
		heard,
		function(frame: () -> ())
			local session = Harness.Session(sim, alice)
			local generation = session.Generation
			SessionServer.Rehello(srt, session, Const.Rehello.InboundOverflow)
			for _ = 1, 600 do
				frame()
				if session.Generation > generation and session.State == "Est" then
					break
				end
			end
			expect(session.Generation).toBe(generation + 1)
		end
end

-- Delay a datagram sent after 200 others until the new handshake. Restarting the
-- numbering would make the next 200 frames appear older than the delayed one.
local function lateOfBefore(mode: string, serverToClient: string)
	local sim, heard, renew = renewable(mode, serverToClient)
	local server, alice = sim.Server, sim.Players[1]
	local transport = Harness.Server(sim).Transport
	local one, last = transport.FireClient, nil
	transport.FireClient = function(lane, ...)
		if lane == "U" then
			last = table.pack(...)
		end
		return one(lane, ...)
	end
	local n = 0
	local function frame()
		n += 1
		server.Where.Fire(alice, { id = 9, n = n })
		server.Blip.Fire(alice, { n = n })
		Harness.Frames(sim, 1)
	end
	for _ = 1, 2 do
		for _ = 1, 200 do
			frame()
		end
		local old = last
		renew(frame)
		one("U", unpack(old, 1, old.n))
		for _ = 1, 20 do
			frame()
		end
		expect(heard.Where).toBeGreaterThan(n - 6)
		local before = heard.Blip
		for _ = 1, 20 do
			frame()
		end
		expect(heard.Blip - before).toBe(20)
	end
end

-- Repeat in the client-to-server direction. Only Off mode omits
-- the tag on these datagrams.
local function lateOfClient(mode: string)
	local sim, _, renew = renewable(mode, "Unsigned")
	local me = sim.As(sim.Players[1])
	local transport = Harness.Client(sim, sim.Players[1]).Transport
	local one, last = transport.FireServer, nil
	transport.FireServer = function(lane, ...)
		if lane == "U" then
			last = table.pack(...)
		end
		return one(lane, ...)
	end
	local turns = 0
	sim.Server.Turn.On(function()
		turns += 1
	end)
	local n = 0
	local function frame()
		n += 1
		me.Turn.Fire(n)
		Harness.Frames(sim, 1)
	end
	for _ = 1, 2 do
		for _ = 1, 200 do
			frame()
		end
		local old = last
		renew(frame)
		one("U", unpack(old, 1, old.n))
		for _ = 1, 20 do
			frame()
		end
		local before = turns
		for _ = 1, 20 do
			frame()
		end
		expect(turns - before).toBe(20)
	end
end

-- The client hears nothing for 16 sessions with no sends or 9 sessions with every
-- datagram lost. Leaving gaps for 16 idle sessions would put the two sides over 32,768
-- apart. A seventeenth would wrap the numbers back to the start.
local function silentSessions(mode: string, lost: boolean)
	local sim, heard, renew = renewable(mode, "Unsigned")
	local transport = Harness.Server(sim).Transport
	local one, deaf = transport.FireClient, false
	transport.FireClient = function(lane, ...)
		return if deaf and lane == "U" then nil else one(lane, ...)
	end
	local function blips()
		for n = 1, 20 do
			sim.Server.Blip.Fire(sim.Players[1], { n = n })
			Harness.Frames(sim, 1)
		end
		Harness.Frames(sim, 5)
	end
	blips()
	expect(heard.Blip).toBe(20)
	deaf = lost
	for _ = 1, if lost then 9 else 16 do
		renew(function()
			Harness.Frames(sim, 1)
		end)
		if lost then
			blips()
		end
	end
	deaf = false
	if lost then
		renew(function()
			Harness.Frames(sim, 1)
		end)
	end
	Harness.Frames(sim, 10)
	blips()
	expect(heard.Blip).toBe(40)
end

describe("frames of the server that come late, twice or in another order", function()
	for _, case in { { "Integrity", "Unsigned" }, { "Integrity", "Signed" }, { "Off", "Unsigned" } } do
		it(`a datagram of the session before stops nothing in the new one, {table.concat(case, " ")}`, function()
			lateOfBefore(case[1], case[2])
		end)
	end
	for _, mode in { "Integrity", "Off" } do
		it(`a client's datagram of the session before stops nothing in the new one, Mode {mode}`, function()
			lateOfClient(mode)
		end)
		it(`sessions without a datagram do not stop those of a later one, Mode {mode}`, function()
			silentSessions(mode, false)
		end)
		it(`sessions whose datagrams were all lost do not stop those of a later one, Mode {mode}`, function()
			silentSessions(mode, true)
		end)
	end

	it("break no client: nothing raises or goes back, and all goes on after them", function()
		local wrong = {}
		for seed = FIRST, FIRST + GAMES - 1 do
			local problems = deliver(seed)
			track.Cleanup()
			if problems[1] ~= nil then
				table.insert(wrong, `game {seed}: {table.concat(problems, "\n  ", 1, math.min(#problems, 8))}`)
				if #wrong >= 5 then
					break
				end
			end
		end
		expect(table.concat(wrong, "\n")).toBe("")
	end)
end)
