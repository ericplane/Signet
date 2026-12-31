--!nonstrict
-- Each random game runs against GameModel. Its config, defines and actions by frame are
-- plain data, so a failure can shrink to a small repeatable test.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)
local SessionServer = require(ReplicatedStorage.Packages.Signet.Session.Server)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)
local Harness = require(script.Parent.Harness)
local Model = require(script.Parent.GameModel)

local Net, MockNet, Internal = Harness.Net, Harness.MockNet, Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Games = {}

local DT = 1 / 60
local SLOTS, GROUPS = 5, { "Red", "Blue", "Green" }
local DEFINES = { "Main", "Extra", "Late" }
-- Sixty blobs in 40-byte frames can take over 90 seconds to arrive. Allow up to 600
-- seconds at 60 frames per second for the game to settle.
local QUIET_LIMIT = 600 * 60

-- Make builds the payload for send n and Read recovers n from it. Size estimates the
-- bytes it takes.

local function filled(n: number, size: number): buffer
	local b = buffer.create(size)
	for i = 4, size - 1 do
		buffer.writeu8(b, i, (i * 7 + n) % 256)
	end
	buffer.writeu32(b, 0, n)
	return b
end
local function sized(sizes: { number })
	return {
		Make = function(n)
			return filled(n, sizes[n % #sizes + 1])
		end,
		Read = function(b)
			return buffer.readu32(b, 0)
		end,
		Size = function(n)
			return sizes[n % #sizes + 1]
		end,
	}
end
local function field(v)
	return v.n
end
local function shape(schema, max: number, make, read, more)
	local out = if type(make) == "table" then table.clone(make) else { Make = make, Read = read }
	out.Schema, out.Max = schema, max
	for k, v in more or {} do
		out[k] = v
	end
	return out
end
local during = nil -- game action inside a t.Wrap writer
local world: { any } = {} -- reusable slots for the game's Instances
local folk: { any } = {} -- players in this game
local PARTS = 5
local tickets: { [number]: string } = {} -- ticket by send number
-- The game supplies its own variable-size codec.
local MARK = t.Custom({
	Id = "GamesMark",
	MinSize = 1,
	MaxSize = 11,
	Write = function(b, offset, value)
		if during ~= nil then
			during()
		end
		buffer.writeu8(b, offset, #value[1])
		buffer.writestring(b, offset + 1, value[1])
		return 1 + #value[1]
	end,
	Read = function(b, offset)
		local n = buffer.readu8(b, offset)
		return { buffer.readstring(b, offset + 1, n) }, 1 + n
	end,
	Validate = function(value)
		return type(value) == "table" and type(value[1]) == "string" and #value[1] <= 10
	end,
})
local SHAPES = {
	ticket = shape(
		{ n = t.U32, ticket = t.Ticket("Door") },
		12,
		function(n)
			return { n = n, ticket = tickets[n] }
		end,
		field,
		{
			Size = function()
				return 12
			end,
		}
	),
	num = shape(t.U32, 4, function(n)
		return n
	end, function(v)
		return v
	end),
	flat = shape({ n = t.U32, x = t.F32, on = t.Bool }, 9, function(n)
		return { n = n, x = n / 2, on = n % 2 == 0 }
	end, field),
	rec = shape({ n = t.U32, s = t.String(30), list = t.Array(t.U8, 8), o = t.Optional(t.U8) }, 45, function(n)
		local list = {}
		for i = 1, n % 9 do
			list[i] = (n + i) % 256
		end
		return { n = n, s = string.rep("s", n % 31), list = list, o = if n % 3 == 0 then n % 256 else nil }
	end, field),
	text = shape(t.String(60), 61, function(n)
		return `{n} {string.rep("x", n % 50)}`
	end, function(v)
		return tonumber(string.match(v, "^%d+"))
	end),
	args = shape({ t.U32, t.String(12) }, 17, function(n)
		return { n, string.rep("a", n % 13) }
	end, function(v)
		return v[1]
	end, { Tuple = true }),
	variant = shape(t.Variant({ Go = { n = t.U32 }, Stop = { n = t.U32, why = t.String(20) } }), 26, function(n)
		return if n % 2 == 0
			then { Type = "Go", Value = { n = n } }
			else { Type = "Stop", Value = { n = n, why = string.rep("w", n % 21) } }
	end, function(v)
		return v.Value.n
	end),
	wrap = shape(
		t.Wrap({ n = t.U32 }, function(v)
			if during ~= nil then
				during()
			end
			return { n = v.Name }
		end, function(w)
			return { Name = w.n }
		end),
		4,
		function(n)
			return { Name = n }
		end,
		function(v)
			return v.Name
		end
	),
	custom = shape({ n = t.U32, list = t.Array(MARK, 4), o = t.Optional(MARK) }, 60, function(n)
		local list = {}
		for i = 1, n % 5 do
			list[i] = { string.rep("m", (n + i) % 10) }
		end
		return { n = n, list = list, o = if n % 3 == 0 then { `{n % 1000}` } else nil }
	end, field),
	map = shape({ n = t.U32, m = t.Map(t.U8, t.U16, 20) }, 70, function(n)
		local m = {}
		for i = 1, n % 15 do
			m[i * 3] = n + i
		end
		return { n = n, m = m }
	end, field),
	unknown = shape(t.Unknown(200), 200, function(n)
		return { n = n, list = { "a", n % 2 == 0, n / 4 } }
	end, field, { Unknown = true }),
	list = shape({ n = t.U32, list = t.Array(t.U16, 300) }, 606, function(n)
		local list = {}
		for i = 1, n * 7 % 301 do
			list[i] = (n + i) % 65536
		end
		return { n = n, list = list }
	end, field),
	blob = shape(t.Buffer(3000), 3002, sized({ 4, 10, 200, 1000, 3000, 250 })),
	huge = shape(t.Buffer(40000), 40003, sized({ 20, 20000, 400, 40000 })),
	part = shape(
		{ n = t.U32, part = t.Instance.Part },
		6,
		function(n)
			return { n = n, part = world[n % PARTS + 1] }
		end,
		field,
		{
			Needs = function(v)
				return { v.part }
			end,
		}
	),
	parts = shape(
		{ n = t.U32, list = t.Array(t.Instance.Part, 4), s = t.String(200) },
		214,
		function(n)
			local list = {}
			for i = 1, n % 5 do
				list[i] = world[(n + i) % PARTS + 1]
			end
			return { n = n, list = list, s = string.rep("p", n * 11 % 201) }
		end,
		field,
		{
			Needs = function(v)
				return v.list
			end,
		}
	),
	maybe = shape(
		{
			n = t.U32,
			part = t.Optional(t.Instance.Part),
			who = t.Optional(t.Player),
		},
		9,
		function(n)
			return { n = n, part = if n % 3 > 0 then world[n % PARTS + 1] else nil, who = folk[n % 4 + 1] }
		end,
		field,
		{
			Needs = function()
				return {}
			end,
		}
	),
	-- The array crosses several datagrams, so each listener call gets only a piece.
	pieces = shape(t.Array({ n = t.U32, i = t.U16 }, 700), 4202, function(n)
		local list = {}
		for i = 1, ({ 3, 150, 700, 330 })[n % 4 + 1] do
			list[i] = { n = n, i = i }
		end
		return list
	end, function(v)
		return v[1].n
	end, {
		Size = function(n)
			return ({ 3, 150, 700, 330 })[n % 4 + 1] * 6
		end,
	}),
}
for name, one in SHAPES do
	one.Name = name
	one.Size = one.Size or function()
		return one.Max
	end
end
-- Taking n modulo the key count makes Latest reuse ids.
local function keyed(keys: number)
	return shape(
		{ id = t.U16, n = t.U32 },
		6,
		function(n)
			return { id = n % keys, n = n }
		end,
		field,
		{
			Name = "keyed",
			Size = function()
				return 6
			end,
		}
	)
end

-- Make gives the value for k. For a map, Change also gives the entries to patch and the
-- keys to remove.
local function entry(k: number)
	return { x = k % 7, name = string.rep("n", k % 4) }
end
local function entries(k: number)
	local out = {}
	for i = 1, k % 6 do
		out[(k + i * 5) % 9] = entry(k + i)
	end
	return out
end
local MAP = t.Map(t.U8, { x = t.U16, name = t.String(10) }, 20)
local function change(k: number)
	local removed = {}
	for i = 1, k % 3 do
		removed[i] = (k * 3 + i) % 9
	end
	local out = entries(k * 5 + 1)
	return if k % 4 == 0 then {} else out, removed
end
local VALUES = {
	num = {
		Schema = t.U16,
		Make = function(k)
			return k % 5
		end,
	},
	text = {
		Schema = t.String(40),
		Make = function(k)
			return string.rep("v", k % 30)
		end,
	},
	rec = {
		Schema = { a = t.U8, s = t.String(20), n = t.U32, o = t.Optional(t.U8) },
		Make = function(k)
			return { a = k % 3, s = string.rep("r", k // 3 % 3), n = k // 9 % 4, o = if k % 2 == 0 then 1 else nil }
		end,
	},
	map = { Schema = MAP, Make = entries, Change = change },
	list = {
		Schema = t.Array({ x = t.U16, y = t.U16 }, 20),
		Make = function(k)
			local out = {}
			for i = 1, k % 7 do
				out[i] = { x = k // 7 % 3 + i, y = i }
			end
			return out
		end,
	},
	part = {
		Schema = { k = t.U8, part = t.Optional(t.Instance.Part), who = t.Optional(t.Player) },
		Make = function(k)
			return { k = k % 5, part = if k % 4 > 0 then world[k % PARTS + 1] else nil, who = folk[k % 3 + 1] }
		end,
		Default = { k = 0 },
	},
	big = {
		Schema = t.Buffer(4000),
		Make = function(k)
			return filled(k, 4 + k % 4 * 1300)
		end,
	},
}

export type Game = { [string]: any }

-- Game generator --------------------------------------------------------------

local function dice(seed: number)
	local rng = Rng.New(seed * 2654435761)
	local function roll(n: number): number
		return Rng.Int(rng, 1, n)
	end
	local function pick(list)
		return list[roll(#list)]
	end
	return roll, pick
end

local EVENT_SHAPES = {
	"num",
	"num",
	"flat",
	"rec",
	"text",
	"args",
	"variant",
	"wrap",
	"custom",
	"map",
	"unknown",
	"list",
	"blob",
	"huge",
}
local SMALL_SHAPES = { "num", "flat", "rec", "text", "variant", "wrap", "custom", "map" }
local PART_SHAPES = { "part", "parts", "maybe" }

local function makeConfig(roll, pick): any
	local mode = pick({ "Off", "Integrity", "Integrity" })
	local limits = {}
	if roll(3) == 1 then
		limits.MaxRelFrame = pick({ 40, 100, 300, 5000 })
	end
	if roll(3) == 1 then
		limits.EventsPerFrame = pick({ 1, 3, 20 })
	end
	if roll(4) == 1 then
		limits.RelBps, limits.RelBpsBurst = pick({ 3000, 8000 }), pick({ 100, 2000, 20000 })
	end
	if roll(6) == 1 then
		-- Leave room for one datagram.
		limits.UnrelBps, limits.UnrelBpsBurst = 2000, pick({ 300, 1000 })
	end
	if roll(4) == 1 then
		limits.FlushHz = pick({ 10, 30, 120 })
		if limits.FlushHz == 120 then
			limits.RelFps, limits.UnrelFps, limits.UnrelBps = 120, 120, nil
		end
	end
	if roll(8) == 1 then
		limits.EventsPerSecond, limits.EventsBurst = 60, pick({ 5, 40 })
	end
	if roll(8) == 1 then
		limits.RpcInFlightTotal = pick({ 1, 3 })
	end
	local server = {
		Limits = limits,
		ClientFlush = pick({ "Phase", "Phase", "Timer" }),
		Policy = "Report",
	}
	if roll(4) == 1 then
		server.OutboundBytesPerSecond, server.OutboundBurst = pick({ 2000, 8000 }), pick({ 1000, 4000, 20000 })
	end
	if roll(8) == 1 then
		server.MemoryCeiling = pick({ 4000, 30000, 200000 })
	end
	if roll(8) == 1 then
		server.BacklogSoft, server.BacklogHard = pick({ 2000, 50000 }), pick({ 60000, 300000 })
	end
	if roll(6) == 1 then
		server.LowMaxAge = 0.1
	end
	if roll(6) == 1 then
		server.RotateEvery = pick({ 1, 2 })
	end
	return {
		Profile = {
			Mode = mode,
			TagBytes = pick({ 4, 8 }),
			SaltIds = roll(2) == 1,
			Mac = pick({ "Hybrid", "Hybrid", "Poly1305", "Blake3" }),
			ServerToClient = pick({ "Signed", "Unsigned" }),
		},
		Server = server,
		Client = { KeyExchange = if roll(12) == 1 then "X25519" else "ServerRandom" },
	}
end

local function makeMember(define: string, name: string, roll, pick): any
	local kind = pick({
		"ToServer",
		"ToServer",
		"ToClient",
		"ToClient",
		"ToClient",
		"Duplex",
		"Value",
		"Value",
		"Call",
		"CallClient",
	})
	local m: any = { Define = define, Name = name, Kind = kind }
	if kind == "Value" then
		m.Shape = pick({ "num", "text", "rec", "map", "map", "list", "big", "part" })
		m.Delta = m.Shape == "map" or ((m.Shape == "rec" or m.Shape == "list") and roll(2) == 1) or nil
		return m
	end
	if roll(6) == 1 then
		m.Deaf = true -- listener or handler attached later
	end
	if kind == "Call" or kind == "CallClient" then
		m.Shape, m.Reply = pick({ "num", "rec", "blob" }), pick({ "num", "text", "blob" })
		if kind == "Call" and roll(5) == 1 then
			m.Shape = "ticket"
		elseif roll(5) == 1 then
			m.Shape, m.Reply = pick(PART_SHAPES), "maybe"
		end
		m.Timeout = pick({ 0.3, 1, 3 })
		m.InFlight = pick({ 1, 4, 16 })
		m.Idempotent = kind == "Call" and roll(3) == 1 or nil
		m.CancelOnTimeout = not m.Idempotent and roll(4) == 1 or nil
		m.Burst = if kind == "Call" and roll(3) == 1 then pick({ 1, 3 }) else nil
		return m
	end
	if kind == "ToServer" and roll(5) == 1 then
		m.Shape, m.Delivery, m.QueueBeforeReady = "ticket", pick({ "Reliable", "Reliable", "Unordered" }), true
		m.Burst = pick({ 2, 200 })
		return m
	end
	m.Delivery = pick({ "Reliable", "Reliable", "Reliable", "Unordered", "Unreliable", "Latest" })
	m.Shape = pick(if m.Delivery == "Reliable" then EVENT_SHAPES else SMALL_SHAPES)
	if roll(5) == 1 then
		m.Shape = pick(PART_SHAPES)
	end
	if m.Shape == "args" and kind == "Duplex" then
		m.Shape = "num"
	elseif m.Shape == "huge" and kind ~= "ToClient" then
		m.Shape = "blob"
	end
	if kind ~= "ToClient" then
		m.Burst = pick({ 2, 20, 200, 200 })
	end
	if m.Delivery == "Latest" then
		m.Keys = pick({ 1, 3, 40 })
		if roll(3) == 1 then
			m.Keys = nil
		end
		m.Refresh = if kind == "ToClient" and roll(3) == 1 then 0.2 else nil
	end
	m.Way = pick({ false, false, false, "Once", "Iter", "Wait" }) or nil
	m.Max = m.Way == "Iter" and roll(2) == 1 and 8 or nil
	m.Priority = pick({ "Normal", "Normal", "Normal", "Low" })
	if (m.Delivery == "Unreliable" or m.Delivery == "Latest") and roll(4) == 1 then
		m.Priority = "High"
	elseif m.Delivery == "Reliable" and kind == "ToClient" and roll(4) == 1 then
		m.Priority = "Bulk"
	end
	if kind ~= "ToServer" and m.Delivery == "Reliable" and m.Priority ~= "Bulk" then
		m.Broadcast = pick({ "Auto", "Auto", "Always", "Never" })
	end
	if m.Delivery == "Reliable" or m.Delivery == "Unordered" then
		m.QueueBeforeReady = pick({ true, true, true, false })
	end
	if kind == "ToClient" and m.Delivery == "Unreliable" and roll(2) == 1 then
		m.Shape, m.Chunk = "pieces", true
	end
	return m
end

-- The weights set how often the generator picks each action available in a game.
local WHAT: { [string]: number } = {
	fire = 10,
	up = 10,
	ask = 5,
	set = 5,
	group = 4,
	grant = 3,
	hearing = 2,
	mood = 2,
	guard = 1,
	hook = 1,
	rekey = 1,
	rotate = 1,
	stall = 1,
	budget = 1,
	flush = 2,
	line = 1,
	fps = 1,
	hide = 1,
	leave = 1,
	join = 3,
	require = 1,
	look = 2,
	observe = 1,
	void = 1,
	vanish = 2,
	walk = 3,
	reload = 4,
}
local WHATS = {}
for what in WHAT do
	table.insert(WHATS, what)
end
table.sort(WHATS)

local VERBS = {
	"Fire",
	"Fire",
	"FireAll",
	"FireAll",
	"FireList",
	"FireExcept",
	"FireFilter",
	"FireGroup",
	"FireAllEach",
	"FireNear",
}
local LINES = {
	{ Latency = 0 },
	{ Latency = 0.02 },
	{ Latency = 0.05, Jitter = 0.03, Loss = 0.05, Resend = 0.2 },
	{ Latency = 0.08, Jitter = 0.04, Loss = 0.2, Duplicate = 0.2, Reorder = 0.2 },
	{ Latency = 0.3, Jitter = 0.1, Loss = 0.1, Duplicate = 0.05, Reorder = 0.1, Resend = 0.3 },
}

local function makeOp(what: string, game: Game, roll, pick): any
	local members = game.Members
	local function of(...)
		local kinds, found = { ... }, {}
		for i, m in members do
			if table.find(kinds, m.Kind) then
				table.insert(found, i)
			end
		end
		return if #found > 0 then pick(found) else nil
	end
	local slot = roll(SLOTS)
	-- A send can use a recent ticket from the same player or request a new one.
	local function ticket(m: number?): any
		if m == nil or members[m].Shape ~= "ticket" then
			return nil
		end
		return { Old = pick({ false, 1, 1, 2 }) or nil, Uses = pick({ 1, 1, 2, 5 }), Expires = pick({ 0.2, 2, 60 }) }
	end
	if what == "fire" then
		local m = of("ToClient", "Duplex")
		local verb = pick(VERBS)
		if m ~= nil and verb == "FireAllEach" and members[m].Shape == "args" then
			verb = "FireAll"
		end
		local to = nil
		if verb == "FireList" or verb == "FireExcept" or verb == "FireFilter" then
			to = {}
			for i = 1, roll(3) do
				to[i] = roll(SLOTS)
			end
		end
		return m
			and {
				Do = "fire",
				M = m,
				V = verb,
				P = if verb == "Fire" then slot else nil,
				To = to,
				G = if verb == "FireGroup" then pick(GROUPS) else nil,
				X = if verb == "FireNear" then roll(9) else nil,
				R = if verb == "FireNear" then roll(4) - 1 else nil,
				C = pick({ 1, 1, 2, 5, 30 }),
			}
	elseif what == "up" then
		local m = of("ToServer", "Duplex")
		return m and { Do = "up", M = m, P = slot, C = pick({ 1, 1, 2, 5, 30 }), Ticket = ticket(m) }
	elseif what == "ask" then
		local m = of("Call", "CallClient")
		return m
			and {
				Do = "ask",
				M = m,
				P = slot,
				C = pick({ 1, 1, 1, 2, 6 }),
				B = pick({ "now", "now", "now", "wait", "wait", "throw", "never" }),
				W = pick({ 1, 5, 30 }), -- wait in frames
				T = pick({ false, false, 0.1, 0.5 }) or nil,
				X = pick({ false, false, false, 1, 4 }) or nil, -- frames until cancellation
				K = if members[m].Idempotent then roll(4) else nil,
				Ticket = ticket(m),
			}
	elseif what == "set" then
		local m = of("Value")
		if m == nil then
			return nil
		end
		local verbs = { "Set", "Set", "SetFor", "ClearFor", "SetForGroup", "ClearForGroup" }
		if members[m].Shape == "map" then
			local patches =
				{ "Patch", "Patch", "Patch", "PatchFor", "PatchFor", "PatchFor", "PatchForGroup", "PatchForGroup" }
			table.move(patches, 1, #patches, #verbs + 1, verbs)
		end
		local verb = pick(verbs)
		return {
			Do = "set",
			M = m,
			V = verb,
			K = roll(200),
			P = if string.find(verb, "For$") then slot else nil,
			G = if string.find(verb, "Group$") then pick(GROUPS) else nil,
		}
	elseif what == "group" then
		local verb = pick({ "Add", "Add", "Add", "Add", "Remove", "Clear", "Destroy" })
		return { Do = "group", V = verb, G = pick(GROUPS), P = if verb == "Add" or verb == "Remove" then slot else nil }
	elseif what == "grant" then
		return { Do = "grant", V = pick({ "Grant", "Grant", "Revoke" }), P = slot }
	elseif what == "hearing" then
		local m = of("ToServer", "Duplex", "ToClient", "Call", "CallClient")
		return m and { Do = "hearing", M = m, P = slot, V = pick({ "On", "Off" }), Up = roll(2) == 1 }
	elseif what == "mood" then
		return { Do = "mood", P = if roll(2) == 1 then slot else nil, V = pick({ "throw", "yield" }) }
	elseif what == "guard" then
		local m = of("ToServer", "Duplex", "Call")
		return m and { Do = "guard", M = m }
	elseif what == "hook" then
		return {
			Do = "hook",
			P = if roll(2) == 1 then slot else nil,
			V = pick({ "In", "Out" }),
			B = pick({ "veto", "send", "throw" }),
		}
	elseif what == "budget" then
		return { Do = "budget", P = slot, N = pick({ 500, 4000, 32768, 1000000 }) }
	elseif what == "stall" then
		return { Do = "stall", N = pick({ 2, 10, 60 }) }
	elseif what == "line" then
		return { Do = "line", N = roll(#LINES) }
	elseif what == "fps" then
		return { Do = "fps", P = slot, N = pick({ 15, 30, 60, 75, 144, 240 }) }
	elseif what == "hide" then
		return { Do = "hide", P = slot, N = pick({ 10, 60, 60, 1200 }) }
	elseif what == "look" or what == "observe" then
		local m = of("Value")
		return m and { Do = what, M = m, P = slot }
	elseif what == "flush" then
		return { Do = "flush", P = if roll(2) == 1 then slot else nil }
	elseif what == "rotate" then
		return { Do = "rotate" }
	elseif what == "vanish" then
		return { Do = "vanish", K = roll(PARTS), V = pick({ "Destroy", "Remove", "Rename" }) }
	elseif what == "reload" then
		return game.Reload and { Do = "reload", P = pick({ false, slot }) or nil, New = roll(3) > 1 }
	elseif what == "walk" then
		return { Do = "walk", P = slot, X = pick({ false, roll(9), roll(9), roll(9) }) or nil }
	elseif what == "void" then
		return { Do = "void", P = slot, K = roll(3) }
	end
	return { Do = what, P = slot } -- rekey, leave, join, require
end

-- Each reload step lists the members whose types change. False removes a member and an
-- empty step reloads the same module.
local function makeReload(members: { any }, roll, pick): any
	local define, steps = pick(members).Define, {}
	for r = 1, roll(3) do
		steps[r] = {}
		if roll(3) > 1 then
			for _, m in members do
				local plain = m.Kind ~= "Value" and not m.Chunk and m.Shape ~= "ticket" and m.Keys == nil
				if m.Define == define and plain and roll(2) == 1 then
					steps[r][m.Name] = if m.Way == nil and roll(4) == 1
						then false
						else pick({ "num", "flat", "rec", "text", "maybe", "map" })
				end
			end
		end
	end
	return { Define = define, Steps = steps }
end

--- Builds a repeatable game from a seed.
function Games.Make(seed: number): Game
	local roll, pick = dice(seed)
	local game: Game = {
		Seed = seed,
		Line = roll(#LINES),
		Config = makeConfig(roll, pick),
		Members = {},
		Ops = {},
		Frames = pick({ 60, 150, 300 }),
	}
	local names = { "A", "B", "C", "D", "E", "F", "G", "H" }
	for i = 1, 1 + roll(7) do
		game.Members[i] = makeMember(pick({ "Main", "Main", "Main", "Extra", "Late" }), names[i], roll, pick)
	end
	if roll(6) == 1 then
		game.Reload = makeReload(game.Members, roll, pick)
	end
	local start = roll(3)
	for slot = 1, start do
		table.insert(game.Ops, { At = if roll(3) == 1 then roll(20) else 1, Do = "join", P = slot })
	end
	for slot = 1, start do
		if roll(2) == 1 then
			table.insert(game.Ops, { At = roll(40), Do = "require", P = slot })
			table.insert(game.Ops, { At = roll(40), Do = "grant", V = "Grant", P = slot })
		end
	end
	-- Each action type has a one-in-two chance of inclusion. A smaller mix gives rare
	-- actions more chances to recur together.
	local bag = {}
	for _, what in WHATS do
		if roll(2) == 1 then
			for _ = 1, WHAT[what] do
				table.insert(bag, what)
			end
		end
	end
	if #bag == 0 then
		bag = { "fire", "up", "set" }
	end
	if game.Reload ~= nil and not table.find(bag, "reload") then
		table.insert(bag, "reload")
	end
	for _ = 1, pick({ 10, 30, 80 }) do
		local op = makeOp(pick(bag), game, roll, pick)
		if op then
			op.At = roll(game.Frames)
			if roll(4) == 1 then
				-- The next listener on this side or a t.Wrap writer runs the action.
				op.In = pick({ "S", "S", "C", "W" })
			end
			table.insert(game.Ops, op)
		end
	end
	table.sort(game.Ops, function(a, b)
		return a.At < b.At
	end)
	return game
end

-- Playing a game --------------------------------------------------------------

local NOTHING = { Disconnect = function() end }

local made = 0

local function options(m: any): any
	if m.Kind == "Value" then
		return { Delta = m.Delta, Default = VALUES[m.Shape].Default or VALUES[m.Shape].Make(0) }
	end
	local rate = if m.Burst ~= nil then { PerSecond = 60, Burst = m.Burst } else nil
	if m.Kind == "Call" or m.Kind == "CallClient" then
		return {
			Timeout = m.Timeout,
			InFlight = m.InFlight,
			Idempotent = m.Idempotent,
			CancelOnTimeout = m.CancelOnTimeout,
			RateLimit = rate,
		}
	end
	return {
		Delivery = m.Delivery,
		Priority = m.Priority,
		LatestKey = if m.Keys ~= nil then "id" else nil,
		Refresh = m.Refresh,
		RateLimit = rate,
		Broadcast = m.Broadcast,
		QueueBeforeReady = m.QueueBeforeReady,
		AllowUnknown = if m.Shape == "unknown" and m.Kind ~= "ToClient" then true else nil,
		AllowCustom = if m.Shape == "custom" and m.Kind ~= "ToClient" then true else nil,
		Chunk = m.Chunk,
	}
end

local function schemaOf(m: any): any
	return if m.Keys ~= nil then keyed(m.Keys) else SHAPES[m.Shape]
end

-- With only set, build one define using the shapes for this reload step.
local function define(game: Game, only: string?, shapes: { [string]: any }?): { [string]: any }
	made += if only == nil then 1 else 0
	local trees =
		{ Main = { _ = Net.ToServer(t.U8) }, Extra = { _ = Net.ToServer(t.U8) }, Late = { _ = Net.ToServer(t.U8) } }
	for _, m in game.Members do
		local shape_ = if shapes ~= nil then shapes[m.Name] else nil
		if (only ~= nil and m.Define ~= only) or shape_ == false then
			continue
		elseif shape_ ~= nil then
			m = table.clone(m)
			m.Shape = shape_
		end
		local opts, one = options(m), nil
		if m.Kind == "Value" then
			one = Net.Value(VALUES[m.Shape].Schema, opts)
		elseif m.Kind == "Call" or m.Kind == "CallClient" then
			one = Net[m.Kind](SHAPES[m.Shape].Schema, SHAPES[m.Reply].Schema, opts)
		elseif m.Shape == "args" and m.Keys == nil then
			one = Net[`{m.Kind}Args`](function(_n: number, _s: string) end, opts)(table.unpack(SHAPES.args.Schema))
		else
			one = Net[m.Kind](schemaOf(m).Schema, opts)
		end
		trees[m.Define][m.Name] = one
	end
	local out = {}
	for _, name in if only ~= nil then { only } else DEFINES do
		trees[name]._ = nil
		if next(trees[name]) == nil then
			trees[name].Spare = Net.ToServer(t.U8)
		end
		out[name] = Net.Define(
			`Game{made}{name}`,
			trees[name],
			{ Audience = if name == "Extra" then "Granted" else "Everyone" }
		)
	end
	return out
end

local function zero()
	return 0
end

-- The simulator passes the sender's Instance through. Substitute nil for a destroyed
-- Instance as the engine does.
local destroyed: { [any]: boolean } = {}
local function overTheWire(handler)
	return function(...)
		if next(destroyed) == nil then
			return handler(...)
		end
		local args = table.pack(...)
		for i = 1, args.n do
			if destroyed[args[i]] then
				args[i] = nil
			end
		end
		return handler(table.unpack(args, 1, args.n))
	end
end

local function newPart(k: number, of: any)
	of.Parts += 1
	local part = Instance.new("Part")
	part.Name = `Part{of.Parts}`
	part.Parent = of.Folder
	world[k] = part
end

--- Plays a game and returns the broken promises, action counts and elapsed time.
function Games.Play(game: Game): { Broken: { any }, Counts: { [string]: number }, Seconds: number }
	-- Handshake work runs in slices measured by CPU time. A fixed clock gives each run
	-- the same slices.
	local clientSeams, serverSeams = MockNet.ClientSeams, MockNet.ServerSeams
	local function still(seams)
		if seams.Clock.Cpu ~= zero then
			seams.Clock.Cpu = zero
			local connect = seams.Transport.Connect
			seams.Transport.Connect = function(lane, handler)
				return connect(lane, overTheWire(handler))
			end
		end
		return seams
	end
	MockNet.ClientSeams = function(...)
		return still(clientSeams(...))
	end
	MockNet.ServerSeams = function(...)
		return still(serverSeams(...))
	end
	local sink = nil
	local sim: any = nil
	local model: any = nil
	local things = { Parts = 0, Folder = Instance.new("Folder") }
	things.Folder.Parent = workspace
	for k = 1, PARTS do
		newPart(k, things)
	end
	local function finish()
		during = nil
		things.Folder:Destroy()
		table.clear(world)
		table.clear(folk)
		table.clear(destroyed)
		table.clear(Model.Gone)
		table.clear(tickets)
		MockNet.ClientSeams, MockNet.ServerSeams = clientSeams, serverSeams
		if sink ~= nil then
			sink:Disconnect()
		end
		if sim ~= nil then
			pcall(sim.Destroy)
		end
	end

	local function play()
		local bundles = define(game)
		sim = Harness.SignetTest.Loopback(bundles.Main, {
			Players = 0,
			Manual = true,
			Seed = game.Seed,
			Defines = { bundles.Extra, bundles.Late },
			Conditions = LINES[game.Line],
			Config = game.Config,
		})
		local mock = sim._MockNet
		local function now(): number
			return MockNet.Now(mock)
		end
		model = Model.New(now)
		sink = Net.OnLog(function(record)
			if game.Print then
				print(record.Level, record.Code, record.Message)
			end
			if
				record.Level == "Error"
				and record.Code ~= "LISTENER_ERROR"
				and record.Code ~= "HANDLER_ERROR"
				and not (record.Code == "SCHEMA_MISMATCH" and next(model.Loose) ~= nil)
			then
				model:Break("nothing of Signet's own fails", `{record.Code}: {record.Message}`)
			end
		end, { Replace = true })
		local limits = game.Config.Server.Limits
		model.EventsBurst = limits.EventsBurst or 1200
		model.InFlightTotal = limits.RpcInFlightTotal or 16
		model.Crowded = game.Config.Server.MemoryCeiling ~= nil or game.Config.Server.BacklogSoft ~= nil
		-- A fragmented record may run out of space.
		model.Tight = game.Config.Server.MemoryCeiling == 4000
		-- An event limit can defer received records to a later frame.
		model.Slow = limits.EventsPerFrame ~= nil
		-- A rekey can discard records still waiting at the server.
		model.Queues = limits.RelBps ~= nil
		model.Resyncs = {}
		model:Defines({ Main = false, Extra = true, Late = false })
		for _, name in DEFINES do
			model:ServerRequires(name)
		end

		local server, net = sim._ServerRuntime, sim.ServerNet
		-- Track successive modules for the reloaded define and the
		-- version each side holds.
		local reload = game.Reload
		local modules: { any } = { if reload ~= nil then bundles[reload.Define] else nil }
		local has_: { [any]: number } = {} -- module index by player or server
		local function module(define_: string, player: any?): (any, number)
			if reload == nil or reload.Define ~= define_ then
				return bundles[define_], 1
			end
			local at = has_[player or "S"] or 1
			return modules[at], at
		end
		local function newest(define_: string): any
			local bundle = if reload ~= nil and reload.Define == define_ then modules[#modules] else bundles[define_]
			return Internal.BundleRecord(bundle)
		end
		local slots: { [number]: any } = {} -- player by slot
		local slotOf: { [any]: number } = {}
		local hidden: { [any]: number } = {} -- frame each client resumes
		local required: { [any]: boolean } = {}
		local n, frame, stopped = 0, 0, 0
		local sent: { [number]: any } = {} -- value by send number
		local memberOf: { [number]: any } = {}
		local replies: { [number]: any } = {}
		local asks: { [number]: any } = {} -- operation by call number
		local later: { { At: number, Run: () -> () } } = {}
		local inside = { S = {}, W = {} } -- actions waiting for a callback
		local moods = {}
		local volume = 0
		local walked: { [any]: { X: number?, Frame: number } } = {}
		local purse: { [any]: { string } } = {} -- tickets issued to each player
		local run

		-- Give the model the member descriptions it needs to check deliveries.
		local members = {}
		for i, m in game.Members do
			local one = if m.Kind == "Value" then VALUES[m.Shape] else schemaOf(m)
			members[i] = {
				Path = `{m.Define}.{m.Name}`,
				FullName = `{Internal.BundleRecord(bundles[m.Define]).Name}.{m.Name}`,
				Spec = m,
				Shape = one,
				Define = m.Define,
				Kind = m.Kind,
				Delivery = m.Delivery or "Reliable",
				Priority = m.Priority or "Normal",
				Small = (one.Max or 0) <= 256,
				Broadcast = m.Broadcast or "Auto",
				Granted = m.Define == "Extra",
				Late = m.Define == "Late",
				Queue = m.QueueBeforeReady == true,
				Large = m.Shape == "huge",
				Burst = m.Burst or (if m.Kind == "Call" then 40 else 120),
				Refresh = m.Refresh ~= nil,
				Keys = m.Keys or 0,
				InFlight = m.InFlight or 4,
				Timeout = m.Timeout,
				Idempotent = m.Idempotent == true,
				Polled = m.Way == "Iter",
				Max = m.Max,
			}
			if m.Kind == "Value" then
				model:Value(members[i], one.Default or one.Make(0))
			end
		end
		local byName = {}
		for _, member in members do
			byName[member.FullName] = member
		end
		local faces: { [any]: { [any]: any } } = {} -- faces by side and module
		local function faceOf(member, player: any?)
			local bundle, at = module(member.Define, player)
			if at == 1 then
				return (if player == nil then sim.ServerOf(bundle) else sim.AsOf(bundle, player))[member.Spec.Name]
			end
			local mine = faces[player or "S"] or {}
			faces[player or "S"] = mine
			if mine[at] == nil then
				local rt = if player == nil then server else sim._ClientRuntime(player)
				mine[at] = Internal.Faces.Build(
					rt,
					Internal.BundleRecord(bundle),
					if player == nil then "Server" else "Client"
				)
			end
			return mine[at][member.Spec.Name]
		end
		-- Both sides share one table per member and shape. A missing member resolves to
		-- nil on that side.
		local versions: { [any]: { [any]: any } } = {}
		local shapesAt: { any } = { {} }
		local function as(member, player: any?): any
			local _, at = module(member.Define, player)
			local name = if at > 1 then shapesAt[at][member.Spec.Name] else nil
			if name == nil or name == member.Spec.Shape then
				return member
			elseif name == false then
				return nil
			end
			versions[member] = versions[member] or {}
			local one = versions[member][name]
			if one == nil then
				one = table.clone(member)
				one.Shape, one.Small, one.Large = SHAPES[name], SHAPES[name].Max <= 256, false
				versions[member][name] = one
			end
			return one
		end
		local function has(player, member): boolean
			return member.Define ~= "Late" or required[player] == true
		end

		-- Attach a ticket only when the member's shape calls for one.
		local function carry(member, player, id: number, op)
			if member.Spec.Shape ~= "ticket" then
				return
			end
			local how = op.Ticket or { Uses = 1, Expires = 60 }
			local mine = purse[player]
			local ticket = if how.Old ~= nil then mine[#mine + 1 - how.Old] else nil
			if ticket == nil then
				ticket = net.Server.Issue(player, "Door", #mine + 1, { Uses = how.Uses, Expires = how.Expires })
				table.insert(mine, ticket)
				model:Issued(ticket, how.Uses, how.Expires)
			end
			tickets[id] = ticket
			model:Shows(id, ticket)
		end
		local function opened(from, member, value)
			if member.Spec.Shape == "ticket" and model.Players[from].Here then
				local at = table.find(purse[from], value.ticket)
				if at == nil or net.Server.TicketData(value.ticket) ~= at then
					model:Break("TicketData is what was bound to it", member.Path)
				end
			end
		end

		-- A listener runs the next queued action for its side before
		-- it waits or throws.
		local emptying = {}
		local function react(player: any?)
			if next(emptying) ~= nil then
				-- A reaction during Clear would depend on which members
				-- remain to be removed.
				return
			end
			local list = if player == nil then inside.S else inside[player]
			local op = if list ~= nil then table.remove(list, 1) else nil
			if op ~= nil then
				run(op)
			end
			local mood = moods[player or "S"]
			if mood ~= nil then
				moods[player or "S"] = nil
				if mood == "throw" then
					error("a listener of the game failed")
				end
				sim.Wait(0.1)
			end
		end
		during = function()
			local op = table.remove(inside.W, 1)
			if op ~= nil then
				run(op)
			end
		end

		-- Expect deliberate game errors and mismatched layouts.
		local function expected(err: string): boolean
			return string.find(err, "of the game failed", 1, true) ~= nil
				or next(model.Loose) ~= nil
					and (
						string.find(err, "schema differs from the server's", 1, true) ~= nil
						or string.find(err, ": expected ", 1, true) ~= nil -- reload during send
						or string.find(err, "yielded inside its encode", 1, true) ~= nil
					)
		end
		local function failures()
			for _, err in MockNet.TakeErrors(mock) do
				if not expected(err) then
					model:Break("no thread fails", err)
				end
			end
		end

		-- Check earlier failures first because sim.Spawn can raise
		-- another thread's error.
		local function spawn(...)
			failures()
			local ok, err = pcall(sim.Spawn, ...)
			if not ok and not expected(tostring(err)) then
				model:Break("no thread fails", tostring(err))
			end
		end

		-- Read the send number from the payload. A different layout just after a reload
		-- can leave it unreadable.
		local function read(member, value): number?
			local fine, id = pcall(member.Shape.Read, value)
			if (not fine or type(id) ~= "number") and model.Loose[member.Define] then
				return nil
			end
			return id
		end

		-- Listeners and handlers ------------------------------------------------------
		local pollers = {}
		local hearing = {} -- connections by member and side
		local function subscribe(member, player: any?)
			local by = hearing[member.Path] or {}
			hearing[member.Path] = by
			-- A queued event can run its first listener inside this call and request
			-- another subscription.
			if by[player or "S"] ~= nil or (player ~= nil and not has(player, member)) or as(member, player) == nil then
				return
			end
			local first = member
			member = as(first, player)
			local up = player == nil
			local call = member.Kind == "Call" or member.Kind == "CallClient"
			by[player or "S"] = true
			if call then
				local function handle(from, request, context)
					-- A handler can outlive a reload.
					local version = as(first, player)
					local id = read(version, request)
					if id == nil then
						-- The caller has a different layout, so any reply suffices.
						return request
					end
					model:Ran(from, version, id, context)
					opened(from, version, request)
					local op = asks[id]
					local fine, err = pcall(react, player)
					if not fine then
						model:RanTo(id, "threw")
						error(err, 0)
					end
					if op.B == "wait" then
						sim.Wait(op.W * DT)
					elseif op.B == "never" then
						sim.Wait(100000)
					elseif op.B == "throw" then
						model:RanTo(id, "threw")
						error("a handler of the game failed")
					end
					model:RanTo(id, "ok")
					model:Answers(id)
					replies[id] = SHAPES[version.Spec.Reply].Make(id)
					return replies[id], context
				end
				by[player or "S"] = faceOf(member, player).Handle(if up
					then function(from, request, context)
						return (handle(from, request, context))
					end
					else function(request, context)
						return (handle(player, request, context))
					end)
				model:Handles(member, player, true)
				return
			end
			local function hear(from, ...)
				local version = as(first, player)
				if version == nil then
					-- A reload can remove the member while the record is on its way to
					-- the listener.
					return
				end
				local value = if version.Shape.Tuple then { ... } else ...
				local id = read(version, value)
				if id == nil then
					return
				elseif version.Spec.Chunk then
					model:Piece(from, version, id, value, #sent[id])
				else
					model:Heard(from, version, if up then "Up" else "Down", id, value, sent[id])
				end
				if version.Shape.Name == "part" and value.part == nil then
					model:Break("a required Instance is there", `{version.Path} #{id}`)
				end
				opened(from, version, value)
				react(player)
			end
			model:Listens(member, if up then "Up" else "Down", player)
			local face = faceOf(member, player)
			local way = member.Spec.Way
			if way == "Iter" then
				local poll = Net.Iter(face, if member.Max ~= nil then { Max = member.Max } else nil)
				local poller = {
					Player = player,
					Poll = function()
						for _, a, b, c in poll do
							if up then
								pcall(hear, a, b, c)
							else
								pcall(hear, player, a, b)
							end
						end
					end,
				}
				table.insert(pollers, poller)
				by[player or "S"] = {
					Disconnect = function()
						table.remove(pollers, table.find(pollers, poller))
					end,
				}
				poller.Poll()
			elseif way == "Wait" then
				spawn(function()
					while player == nil or model.Players[player].Here do
						local got = table.pack(pcall(face.Wait))
						if not got[1] then
							-- A mismatch with the server leaves this side
							-- without a listener.
							by[player or "S"] = nil
							error(got[2], 0)
						end
						spawn(pcall, hear, if up then got[2] else player, table.unpack(got, if up then 3 else 2, got.n))
					end
				end)
			elseif way == "Once" then
				-- The one-shot listener asks for the next event as soon as it runs.
				local asked = {}
				local function once()
					if player ~= nil and not model.Players[player].Here then
						return
					end
					local at = #asked + 1
					-- A queued event can ask again before this call returns. Reserve
					-- the slot first.
					asked[at] = NOTHING
					asked[at] = face.Once(function(...)
						once()
						if up then
							hear(...)
						else
							hear(player, ...)
						end
					end)
				end
				by[player or "S"] = {
					Disconnect = function()
						for _, connection in asked do
							connection:Disconnect()
						end
					end,
				}
				once()
			else
				by[player or "S"] = face.On(if up
					then hear
					else function(...)
						hear(player, ...)
					end)
			end
		end
		local function listen(member, player: any?)
			local ok, err = pcall(subscribe, member, player)
			if not ok then
				-- A mismatch with the server leaves this side without a listener.
				hearing[member.Path][player or "S"] = nil
				error(err, 0)
			end
		end
		local function deafen(member, player: any?)
			local by = hearing[member.Path]
			local connection = if by ~= nil then by[player or "S"] else nil
			if connection == nil or connection == true then
				-- True stands for a waiting thread with no connection to disconnect.
				return
			end
			by[player or "S"] = nil
			if member.Kind == "Call" or member.Kind == "CallClient" then
				model:Handles(member, player, false)
			else
				model:Gap(member, if player == nil then "Up" else "Down", player, true)
			end
			connection:Disconnect()
		end
		-- Record the interval before the first listener or handler connects.
		local function deaf(member, player: any?)
			if member.Kind == "Call" or member.Kind == "CallClient" then
				model:Handles(member, player, false)
			elseif member.Kind ~= "Value" then
				model:Gap(member, if player == nil then "Up" else "Down", player, false)
			end
		end
		local watching = {} -- observed members by player
		local function observe(member, player)
			if watching[player][member] or not has(player, member) then
				return
			end
			watching[player][member] = true
			local first = true
			faceOf(member, player).Observe(function(value, previous, changed)
				local was = first
				first = false
				model:Observed(player, member.Path, value, previous, changed, was)
				react(player)
			end)
		end
		local function require_(player)
			if player == nil or required[player] then
				return
			end
			required[player] = true
			if reload ~= nil and reload.Define == "Late" then
				has_[player] = #modules
			end
			Runtime.Register(sim._ClientRuntime(player), newest("Late"))
			model:Requires(player, "Late")
			for _, member in members do
				if not model.Players[player].Here then
					-- The first delivery made the player leave.
					return
				elseif member.Late and not member.Spec.Deaf then
					if member.Kind == "Value" then
						observe(member, player)
					elseif member.Kind == "ToClient" or member.Kind == "Duplex" or member.Kind == "CallClient" then
						listen(member, player)
					end
				end
			end
		end
		for _, member in members do
			if member.Kind == "ToServer" or member.Kind == "Duplex" or member.Kind == "Call" then
				deaf(member, nil)
				if not member.Spec.Deaf then
					listen(member, nil)
				end
			end
		end
		net.Server.OnResyncNeeded(function(player)
			model.Resyncs[player] = true
		end)
		net.Server.OnReady(function(player)
			model:Ready(player)
			react(nil)
		end)
		-- Track the membership changes each group reports through its callbacks.
		local groups, told = {}, {}
		local function groupOf(name: string)
			local group = net.Group(name)
			if groups[name] ~= group then
				groups[name], told[name] = group, {}
				local inIt = told[name]
				group:OnAdded(function(player)
					if inIt[player] then
						model:Break("OnAdded once a join", name)
					end
					inIt[player] = true
					react(nil)
				end)
				group:OnRemoved(function(player)
					if not inIt[player] then
						model:Break("OnRemoved for who was in", name)
					end
					inIt[player] = nil
					react(nil)
				end)
			end
			return group
		end

		-- Game actions ----------------------------------------------------------------
		local acts = {}
		function acts.join(op)
			if slots[op.P] ~= nil then
				return
			end
			table.clear(sim._Records)
			table.insert(sim._Records, newest("Main"))
			table.insert(sim._Records, newest("Extra"))
			local add = sim.AddPlayer
			local who = { UserId = 1000 + op.P }
			local player = if game.Seed % 4 == 0 then Harness.Resimulating(add, who) else add(who)
			has_[player] = #modules
			slots[op.P], slotOf[player], folk[op.P] = player, op.P, player
			inside[player], watching[player], purse[player] = {}, {}, {}
			model:Join(player, `P{op.P}`)
			model:Requires(player, "Main")
			model:Requires(player, "Extra")
			model:_Waiting(model.Players[player], "Late")
			for _, member in members do
				if member.Kind == "ToClient" or member.Kind == "Duplex" or member.Kind == "CallClient" then
					deaf(member, player)
				end
				if member.Late or member.Spec.Deaf then
					continue
				elseif member.Kind == "Value" then
					observe(member, player)
				elseif member.Kind == "ToClient" or member.Kind == "Duplex" or member.Kind == "CallClient" then
					listen(member, player)
				end
			end
		end
		function acts.leave(op)
			local player = slots[op.P]
			if player == nil then
				return
			end
			model:Leave(player)
			slots[op.P], hidden[player], folk[op.P] = nil, nil, nil
			Model.Gone[player] = true
			sim.RemovePlayer(player)
		end
		acts["require"] = function(op)
			require_(slots[op.P])
		end
		function acts.fire(op)
			local member = as(members[op.M])
			if member == nil then
				return
			end
			local face, one = faceOf(member), member.Shape
			local function send(count: number)
				local list = {}
				local to, unready, bytes = {}, {}, 0
				for i = 1, count do
					n += 1
					sent[n], memberOf[n] = one.Make(n), member
					volume += one.Size(n) * #sim.Players
					bytes += one.Size(n) + 20
					list[i] = n
				end
				local id = list[1]
				local value = sent[id]
				for _, player in sim.Players do
					if not net.Server.IsReady(player) then
						unready[player] = true
					end
				end
				local function call(verb, ...)
					local args = table.pack(...)
					if one.Tuple then
						args[args.n + 1], args[args.n + 2] = value[1], value[2]
						face[verb](table.unpack(args, 1, args.n + 2))
					else
						args[args.n + 1] = value
						face[verb](table.unpack(args, 1, args.n + 1))
					end
				end
				local listed = {}
				for _, slot in op.To or {} do
					if slots[slot] ~= nil then
						table.insert(listed, slots[slot])
					end
				end
				local kind, around = op.V, nil
				if op.V == "Fire" then
					if slots[op.P] == nil then
						return
					end
					to = { slots[op.P] }
					call("Fire", slots[op.P])
				elseif op.V == "FireAll" then
					to = table.clone(sim.Players)
					call("FireAll")
				elseif op.V == "FireAllEach" then
					to, kind = table.clone(sim.Players), "FireAll"
					local values = {}
					for i, m in list do
						values[i] = sent[m]
					end
					local outer = model.Around
					model.Around = { Outer = outer }
					local fine, err = pcall(face.FireAllEach, values)
					around, model.Around = model.Around, outer
					if not fine then
						error(err, 0)
					end
				elseif op.V == "FireList" then
					to = listed
					call("FireList", listed)
				elseif op.V == "FireExcept" then
					for _, player in sim.Players do
						if not table.find(listed, player) then
							table.insert(to, player)
						end
					end
					call("FireExcept", listed)
				elseif op.V == "FireFilter" then
					to = listed
					call("FireFilter", function(player)
						return table.find(listed, player) ~= nil
					end)
				elseif op.V == "FireNear" then
					-- A player who moves in this frame may still be judged by the
					-- previous position.
					kind = "FireFilter"
					local except = sim.Players[2]
					for _, player in sim.Players do
						local x = walked[player]
						if player == except then
							continue
						elseif x ~= nil and x.Frame == frame then
							table.insert(to, player)
							unready[player] = "came"
						elseif x ~= nil and x.X ~= nil and math.abs(x.X - op.X) <= op.R then
							table.insert(to, player)
						end
					end
					call("FireFilter", net.Near(Vector3.new(op.X, 0, 0), op.R, except))
				elseif op.V == "FireGroup" then
					for player in model.Groups[op.G] or {} do
						table.insert(to, player)
					end
					call("FireGroup", groupOf(op.G))
				end
				if kind == "FireAll" or kind == "FireExcept" then
					for _, player in sim.Players do
						if not table.find(to, player) and not table.find(listed, player) then
							table.insert(to, player) -- joined during encoding
							unready[player] = "came"
						end
					end
				end
				for _, player in to do
					local p = model.Players[player]
					if p ~= nil and (not model:_Open(p, member.Define) or model:_Since(p, member.Define) < 2) then
						-- Until the client requires a define, the server holds up to
						-- 256 records or 64 KB for it.
						p.HeldBytes, p.HeldCount = (p.HeldBytes or 0) + bytes, (p.HeldCount or 0) + count
						p.Overheld = p.Overheld or p.HeldBytes > 60000 or p.HeldCount > 250
					end
				end
				for _, m in list do
					model:Down(member, m, kind, to, unready, around)
				end
			end
			if op.V == "FireAllEach" then
				send(op.C)
			else
				for _ = 1, op.C do
					send(1)
				end
			end
			if volume > 200000 then
				model.Crowded = true
			end
		end
		function acts.up(op)
			local member, player = members[op.M], slots[op.P]
			member = if player ~= nil and has(player, member) then as(member, player) else nil
			if member == nil then
				return
			end
			local face, one = faceOf(member, player), member.Shape
			local client = sim.ClientNet(player).Client
			local p = model.Players[player]
			for _ = 1, op.C do
				n += 1
				local id = n
				carry(member, player, id, op)
				sent[id], memberOf[id] = one.Make(id), member
				local ready = client.IsReady()
				if not ready or not model:_Open(p, member.Define) or model:_Since(p, member.Define) < 2 then
					p.EarlyBytes = (p.EarlyBytes or 0) + one.Size(id) + 20
					p.EarlyCount = (p.EarlyCount or 0) + 1
					p.Flooded = p.Flooded or p.EarlyBytes > 12000 or p.EarlyCount > 100
				end
				local ok, err
				if one.Tuple then
					ok, err = pcall(face.Fire, table.unpack(sent[id]))
				else
					ok, err = pcall(face.Fire, sent[id])
				end
				if not model.Players[player].Here then
					-- A nested send made the player leave.
					return
				end
				model:Up(player, member, id, ready)
				if not ok then
					local c = model.Sends[id][player]
					c.Must, c.Never = false, "it raised"
					if not member.Granted and not model.Loose[member.Define] then
						model:Break("a send of a right value does not raise", `{member.Path} #{id}: {err}`)
					end
				end
			end
		end
		function acts.ask(op)
			local member, player = members[op.M], slots[op.P]
			local up = member.Kind == "Call"
			if player ~= nil then
				member = if up and not has(player, member) then nil else as(member, if up then player else nil)
			end
			if player == nil or member == nil then
				return
			end
			for _ = 1, op.C do
				n += 1
				local id = n
				asks[id] = op
				carry(member, player, id, op)
				sent[id], memberOf[id] = member.Shape.Make(id), member
				local key = if op.K ~= nil then `key{op.K}` else nil
				local token = if op.X ~= nil then Net.CancelToken() else nil
				local face = faceOf(member, if up then player else nil)
				model:Asked(player, member, id, up, op.T or member.Timeout, key, function()
					return stopped
				end)
				if token ~= nil then
					table.insert(later, {
						At = frame + op.X,
						Run = function()
							model:Cancel(id)
							token:Cancel()
						end,
					})
				end
				spawn(function()
					local request, how = sent[id], { Timeout = op.T, Cancel = token, Key = key }
					local ok, result
					if up then
						ok, result = pcall(face.Try, request, how)
					else
						ok, result = pcall(face.Try, player, request, how)
					end
					if not ok and model.Loose[member.Define] then
						result = table.freeze({ Ok = false, Error = "Rejected" })
						model:Answered(id, result, zero :: any)
					elseif not ok then
						model:Break("Try does not raise", `{member.Path} #{id}: {result}`)
					else
						model:Answered(id, result, function(ran)
							return replies[ran]
						end)
					end
				end)
			end
		end
		function acts.set(op)
			local member = members[op.M]
			local face, one, path = faceOf(member), member.Shape, member.Path
			local player = if op.P ~= nil then slots[op.P] else nil
			if op.P ~= nil and player == nil then
				return
			end
			local group = if op.G ~= nil then groupOf(op.G) else nil
			if group ~= nil then
				model.Groups[op.G] = model.Groups[op.G] or {}
			end
			-- Even with zero latency the client observer cannot run inside these calls,
			-- so update the model first.
			local verb = op.V
			if verb == "Set" then
				model:Set(path, one.Make(op.K))
				face.Set(one.Make(op.K))
			elseif verb == "SetFor" then
				model:SetFor(path, player, one.Make(op.K))
				face.SetFor(player, one.Make(op.K))
			elseif verb == "ClearFor" then
				model:ClearFor(path, player)
				face.ClearFor(player)
			elseif verb == "SetForGroup" then
				model:SetForGroup(path, op.G, one.Make(op.K))
				face.SetForGroup(group, one.Make(op.K))
			elseif verb == "ClearForGroup" then
				model:ClearForGroup(path, op.G)
				face.ClearForGroup(group)
			else
				local changes, removed = one.Change(op.K)
				if verb == "Patch" then
					model:Patch(path, changes, removed)
					face.Patch(changes, removed)
				elseif verb == "PatchFor" then
					model:PatchFor(path, player, changes, removed)
					face.PatchFor(player, changes, removed)
				else
					model:PatchForGroup(path, op.G, changes, removed)
					face.PatchForGroup(group, changes, removed)
				end
			end
			model:Count(verb)
			local want, got = model.Values[path].All, face.Get()
			if Model.Text(want) ~= Model.Text(got) then
				model:Break("the server's Get is what it set", `{path} after {verb}`)
			end
			for _, p in slots do
				if Model.Text(model:Sees(p, path)) ~= Model.Text(face.GetFor(p)) then
					model:Break("GetFor is what the player sees", `{path} after {verb}: {model.Players[p].Name}`)
				end
			end
		end
		function acts.group(op)
			local player = if op.P ~= nil then slots[op.P] else nil
			if op.P ~= nil and player == nil then
				return
			end
			local group = groupOf(op.G)
			emptying[op.G] = op.V == "Clear" or op.V == "Destroy" or nil
			if op.V == "Add" then
				model:AddTo(op.G, player)
				group:Add(player)
			elseif op.V == "Remove" then
				model:RemoveFrom(op.G, player)
				group:Remove(player)
			elseif op.V == "Clear" then
				model:ClearGroup(op.G)
				group:Clear()
			else
				model:DestroyGroup(op.G)
				group:Destroy()
			end
			emptying[op.G] = nil
			model:Count(`group {op.V}`)
		end
		function acts.grant(op)
			local player = slots[op.P]
			if player ~= nil then
				local name = Internal.BundleRecord(bundles.Extra).Name
				if op.V == "Grant" then
					model:Grant(player, "Extra")
					net.Server.Grant(player, name)
				else
					model:Revoke(player, "Extra")
					net.Server.Revoke(player, name)
				end
				model:Count(op.V)
			end
		end
		function acts.hearing(op)
			local member = members[op.M]
			local player: any = nil
			if member.Kind == "ToClient" or member.Kind == "CallClient" or (member.Kind == "Duplex" and not op.Up) then
				player = slots[op.P]
				if player == nil then
					return
				end
			end
			if op.V == "On" then
				listen(member, player)
			else
				deafen(member, player)
			end
			model:Count(`listener {op.V}`)
		end
		function acts.mood(op)
			local player = if op.P ~= nil then slots[op.P] else nil
			if op.P == nil or player ~= nil then
				moods[player or "S"] = op.V
			end
		end
		function acts.guard(op)
			local first = members[op.M]
			if as(first) == nil then
				return
			end
			faceOf(first).Guard(function(player, ...)
				local member = as(first)
				local value = if member.Shape.Tuple then { ... } else ...
				local id = member.Shape.Read(value)
				if id % 3 == 0 then
					model:Refused(player, id)
					model:Count("guard refused")
					return false
				end
				return true
			end)
		end
		function acts.void(op)
			local mine = if slots[op.P] ~= nil then purse[slots[op.P]] else {}
			local ticket = mine[#mine + 1 - op.K]
			if ticket ~= nil then
				net.Server.Void(ticket)
				model:Void(ticket)
			end
		end
		function acts.hook(op)
			local player = if op.P ~= nil then slots[op.P] else nil
			if op.P ~= nil and player == nil then
				return
			end
			local api = if player ~= nil then sim.ClientNet(player) else net
			local function hook(context, data)
				local member = byName[context.Event]
				member = if member ~= nil then as(member, player) else nil
				if member == nil or member.Shape.Tuple then
					return nil
				elseif op.B == "throw" then
					error("a hook of the game failed")
				elseif op.B == "send" then
					if op.V == "Out" then
						during()
					else
						react(player)
					end
				elseif member.Shape.Read(data) % 5 == 0 then
					local id = member.Shape.Read(data)
					if op.V == "Out" then
						model.Vetoed[id] = true
					else
						model:Refused(player or context.Player, id)
					end
					model:Count(`hook refused {op.V}`)
					return false
				end
				return nil
			end
			api.Use({
				Name = `{op.V}`,
				Inbound = if op.V == "In" then hook else nil,
				Outbound = if op.V == "Out" then hook else nil,
			})
		end
		function acts.rekey(op)
			local session = if slots[op.P] ~= nil then Harness.Session(sim, slots[op.P]) else nil
			if session ~= nil and session.State == "Est" then
				model:Rekey(slots[op.P])
				SessionServer.Rehello(server, session, Harness.Const.Rehello.FlushError)
				model:Count("rekey")
			end
		end
		function acts.rotate()
			net.Server.RotateGroupKey()
		end
		function acts.stall(op)
			stopped += op.N * DT
			sim.Stall(op.N)
		end
		function acts.budget(op)
			if slots[op.P] ~= nil then
				net.Server.SetBudget(slots[op.P], op.N)
			end
		end
		function acts.line(op)
			MockNet.SetConditions(mock, LINES[op.N])
		end
		function acts.fps(op)
			if slots[op.P] ~= nil and hidden[slots[op.P]] == nil then
				Harness.ClientFps(sim, slots[op.P], op.N)
			end
		end
		function acts.hide(op)
			local player = slots[op.P]
			if player ~= nil and hidden[player] == nil then
				hidden[player] = frame + op.N
				model:Stands(player)
				stopped += op.N * DT
				local conn = mock.Conns[player]
				conn.Frames = math.floor((frame + op.N) * DT * conn.Fps + 1e-6)
				model:Count("hide")
			end
		end
		function acts.flush(op)
			if op.P == nil then
				net.Flush()
			elseif slots[op.P] ~= nil then
				sim.ClientNet(slots[op.P]).Flush()
			end
		end
		-- One side reloads its module or moves to a newer version.
		function acts.reload(op)
			local player = if op.P ~= nil then slots[op.P] else nil
			local side = player or "S"
			if
				reload == nil or (op.P ~= nil and (player == nil or (reload.Define == "Late" and not required[player])))
			then
				return
			end
			if op.New and reload.Steps[#modules] ~= nil then
				local shapes = table.clone(shapesAt[#modules])
				for name, shape_ in reload.Steps[#modules] do
					shapes[name] = shape_
				end
				table.insert(shapesAt, shapes)
				table.insert(modules, define(game, reload.Define, shapes)[reload.Define])
			end
			local bundle, from = module(reload.Define, player)
			if from == #modules then
				return
			end
			local old, new = Internal.BundleRecord(bundle), newest(reload.Define)
			local changed = old.Hash0 ~= new.Hash0 or old.Hash1 ~= new.Hash1
			model:Count(if changed then "reload with other types" else "reload of the same")
			if changed then
				model:Loosen(reload.Define)
				model.Reloaded = model.Reloaded or player == nil
				if player ~= nil then
					-- This client can no longer read frames already on the way with the
					-- previous types.
					model:Cut(player, "Down")
				end
				for _, one in if player == nil then table.clone(sim.Players) else {} do
					local session = Harness.Session(sim, one)
					if session == nil then
						continue -- player leaving
					end
					local known = server.DefinesByName[new.Name]
					if session.SlotOf[known] ~= nil or session.RevokedAt[known] ~= nil then
						model:Cut(one, "Up")
						if session.State == "Est" or session.State == "Await" then
							model:Rekey(one)
						end
					end
				end
			end
			has_[side] = #modules
			for _, member in members do
				if as(member, player) == nil and hearing[member.Path] ~= nil then
					-- The listener goes with the removed member.
					hearing[member.Path][side] = nil
				end
			end
			Runtime.Register(if player == nil then server else sim._ClientRuntime(player), new)
			for _, member in members do
				if member.Define ~= reload.Define or member.Kind == "Value" or member.Spec.Deaf then
					continue
				elseif
					member.Kind == "Duplex"
					or (player == nil) == (member.Kind == "ToServer" or member.Kind == "Call")
				then
					listen(member, player)
				end
			end
		end
		-- Remove or rename an Instance while a record referring to it is in flight.
		function acts.vanish(op)
			local part = world[op.K]
			if op.V == "Rename" then
				part.Name = `{part.Name}*`
				model.Renamed = true
			else
				Model.Gone[part] = true
				if op.V == "Destroy" then
					destroyed[part] = true
					part:Destroy()
				else
					part.Parent = nil
				end
				newPart(op.K, things)
			end
			for id, value in sent do
				local member = memberOf[id]
				local needs = member.Shape.Needs
				if needs == nil then
					continue
				end
				local lost = table.find(needs(value), part) ~= nil
				if op.V == "Rename" then
					lost = lost or value.part == part
					if lost then
						model:Lost(id, "renamed")
					end
				elseif lost then
					model:Lost(id, "gone")
				end
			end
		end
		function acts.walk(op)
			local player = slots[op.P]
			if player ~= nil then
				FakePlayer.SetPosition(player, if op.X ~= nil then Vector3.new(op.X, 0, 0) else nil)
				walked[player] = { X = op.X, Frame = frame }
			end
		end
		function acts.look(op)
			local member, player = members[op.M], slots[op.P]
			if player ~= nil and has(player, member) then
				model:Read(player, member.Path, faceOf(member, player).Get())
			end
		end
		function acts.observe(op)
			local member, player = members[op.M], slots[op.P]
			if player ~= nil then
				observe(member, player)
			end
		end

		-- A hidden client runs no game code. Its actions wait until it resumes.
		local CLIENT = { up = true, look = true, observe = true, ["require"] = true }
		function run(op)
			local player = if op.P ~= nil then slots[op.P] else nil
			local member = if op.M ~= nil then members[op.M] else nil
			local own = CLIENT[op.Do]
				or (op.Do == "ask" and member.Kind == "Call")
				or (op.Do == "flush" and op.P ~= nil)
			if own and player ~= nil and hidden[player] ~= nil then
				table.insert(later, {
					At = hidden[player] + 1,
					Run = function()
						run(op)
					end,
				})
				return
			end
			model:Count(`do {op.Do}`)
			failures()
			local ok, err = pcall(acts[op.Do], op)
			if not ok and not expected(tostring(err)) then
				model:Break("the game's calls do not raise", `{op.Do}: {err}`)
			end
		end

		local function step()
			frame += 1
			for _, one in table.clone(later) do
				if one.At <= frame then
					table.remove(later, table.find(later, one))
					one.Run()
				end
			end
			local resort = false
			for player, resume in hidden do
				if resume <= frame then
					hidden[player] = nil
					model:Resumes(player)
					continue
				end
				local conn, at = mock.Conns[player], (resume + 0.5) * DT
				for i = conn.S2CRel.Head, conn.S2CRel.Tail do
					local message = conn.S2CRel.Items[i]
					if message ~= nil then
						message.At = math.max(message.At, at)
					end
				end
				conn.S2CRel.Last = math.max(conn.S2CRel.Last, at)
				for _, message in conn.S2CU do
					message.At = math.max(message.At, at)
				end
				for _, timer in mock.Timers do
					if timer.Owner == conn.Endpoint and timer.At < at then
						timer.At, resort = at, true
					end
				end
			end
			if resort then
				table.sort(mock.Timers, function(a, b)
					return a.At < b.At or (a.At == b.At and a.Seq < b.Seq)
				end)
			end
			MockNet.Step(mock)
			for _, poller in table.clone(pollers) do
				if poller.Player == nil or hidden[poller.Player] == nil then
					poller.Poll()
				end
			end
			failures()
		end

		local function busy(): boolean
			if MockNet.InFlight(mock) > 0 or Runtime.Pending(server) or next(hidden) ~= nil or #later > 0 then
				return true
			end
			for _, player in sim.Players do
				if
					Runtime.Pending(sim._ClientRuntime(player))
					or not Harness.Ready(sim, player)
					or model.Players[player].Rekeying
				then
					return true
				end
			end
			for _, call in model.Calls do
				if not call.Ended and model.Players[call.Player].Here then
					return true
				end
			end
			return false
		end
		-- Wait for traffic to settle.
		local function rest(least: number)
			local calm, limit = 0, frame + QUIET_LIMIT
			while calm < least do
				if frame > limit then
					model:Break("things come to rest", `after {QUIET_LIMIT} frames`)
					return
				end
				step()
				calm = if busy() then 0 else calm + 1
			end
		end
		local function drops(player, member): { [string]: number }
			local out = {}
			local list = (server.PlayerStates[player].Drops or {})[member.FullName] or {}
			for i = 1, #list, 3 do
				out[list[i]] = (out[list[i]] or 0) + list[i + 1]
			end
			-- A shed Low broadcast counts once for everyone and belongs to no
			-- individual player.
			if member.Priority == "Low" then
				local all = server.Stats.Members[member.FullName]._ByReason.LowShed
				out.LowShed = if all ~= nil then math.max(all, out.LowShed or 0) else nil
			end
			local stats = sim._ClientRuntime(player).Stats.Members[member.FullName]
			if stats ~= nil then
				for reason, count in stats._ByReason do
					out[reason] = (out[reason] or 0) + count
				end
			end
			return out
		end
		local function check()
			model:Settled(drops, server.Stats.Security.FragAbandoned)
			for _, player in sim.Players do
				for _, member in members do
					if member.Kind == "Value" and (not member.Granted or model.Players[player].Grants.Extra) then
						model:Quiet(player, member.Path, faceOf(member, player).Get())
					end
				end
				local strikes = table.clone(Harness.PlayerState(sim, player).Strikes)
				if model.Renamed then
					-- A slow connection can deliver a Low record with the previous name
					-- seconds after a rename.
					strikes.RefMismatch = nil
				end
				if model.Reloaded and game.Config.Profile.Mode == "Off" then
					-- In Studio an unsigned datagram sent before a reload can arrive
					-- without any indication that it needs the previous layout.
					strikes.Malformed, strikes.UnknownId = nil, nil
				end
				if next(strikes) ~= nil then
					model:Break(
						"an honest client earns no strike",
						`{model.Players[player].Name}: {Model.Text(strikes)}`
					)
				end
			end
			for name, joined in model.Groups do
				local group = groupOf(name)
				local count = 0
				for player in joined do
					count += 1
					if not told[name][player] then
						model:Break("OnAdded tells of who joined", name)
					end
					if not group:Has(player) then
						model:Break("a group holds who was added", name)
					end
				end
				if group:Count() ~= count or #group:Players() ~= count then
					model:Break("a group holds only who was added", name)
				end
				for player in told[name] do
					if not joined[player] then
						model:Break("OnRemoved tells of who left", name)
					end
				end
			end
		end

		local next_ = 1
		local ops = game.Ops
		while frame < game.Frames do
			while ops[next_] ~= nil and ops[next_].At <= frame + 1 do
				local op = ops[next_]
				next_ += 1
				-- The server never rekeys inside a send.
				if op.In == "S" or (op.In == "W" and op.Do ~= "rekey") then
					table.insert(inside[op.In], op)
				elseif op.In == "C" then
					local player = if op.P ~= nil then slots[op.P] else sim.Players[1]
					if player ~= nil then
						table.insert(inside[player], op)
					end
				else
					run(op)
				end
			end
			step()
		end

		-- Restore the connection, give everyone all defines and listeners and finish
		-- the actions waiting for callbacks.
		local left = { inside.S, inside.W }
		for slot = 1, SLOTS do
			if slots[slot] ~= nil then
				table.insert(left, inside[slots[slot]])
			end
		end
		for _, list in left do
			while #list > 0 do
				run(table.remove(list, 1))
			end
		end
		MockNet.SetConditions(mock, { Latency = 0.02, Jitter = 0, Loss = 0, Duplicate = 0, Reorder = 0, Resend = 0 })
		table.clear(moods)
		for _ = 1, 3 do
			step()
		end
		while next(hidden) ~= nil do
			step()
		end
		if reload ~= nil then
			acts.reload({})
			for _, slot in slotOf do
				acts.reload({ P = slot })
			end
			local least, limit = frame + 60, frame + QUIET_LIMIT
			local function greeting(): boolean
				for _, player in sim.Players do
					if not Harness.Ready(sim, player) then
						return true
					end
				end
				return false
			end
			while frame < least or (frame < limit and greeting()) do
				step()
			end
		end
		for _, player in table.clone(sim.Players) do
			require_(player)
			acts.grant({ V = "Grant", P = slotOf[player] })
			net.Server.SetBudget(player, 1000000)
		end
		for _, member in members do
			if member.Kind == "ToServer" or member.Kind == "Duplex" or member.Kind == "Call" then
				listen(member, nil)
			end
			for _, player in sim.Players do
				if member.Kind == "Value" then
					observe(member, player)
				elseif member.Kind ~= "ToServer" and member.Kind ~= "Call" then
					listen(member, player)
				end
			end
		end
		rest(30)
		check()

		-- One more delivery of each kind checks that everything still works.
		if #model.Broken == 0 then
			model:Count("second half")
			model:Fresh()
			for i, member in members do
				if as(member) == nil then
					continue
				end
				for slot in slots do
					if member.Kind == "ToServer" or member.Kind == "Duplex" then
						acts.up({ M = i, P = slot, C = 1 })
					end
					if member.Kind == "ToClient" or member.Kind == "Duplex" then
						acts.fire({ M = i, V = "Fire", P = slot, C = 1 })
					elseif member.Kind == "Call" or member.Kind == "CallClient" then
						acts.ask({
							M = i,
							P = slot,
							C = 1,
							B = "now",
							K = if member.Idempotent then 100 + slot else nil,
						})
					elseif member.Kind == "Value" then
						acts.set({ M = i, V = "SetFor", P = slot, K = 17 + slot })
					end
					for _ = 1, 2 do
						step()
					end
				end
				if member.Kind == "ToClient" or member.Kind == "Duplex" then
					acts.fire({ M = i, V = "FireAll", C = 1 })
				elseif member.Kind == "Value" then
					acts.set({ M = i, V = "Set", K = 19 })
				end
			end
			rest(30)
			check()
		end
	end

	local began = os.clock()
	local ok, err = xpcall(play, function(e)
		return `{e}\n{debug.traceback()}`
	end)
	local broken = if model ~= nil then model.Broken else {}
	if not ok then
		table.insert(broken, { Promise = "the game can be played", Detail = tostring(err), At = 0 })
	end
	finish()
	return { Broken = broken, Counts = if model ~= nil then model.Counts else {}, Seconds = os.clock() - began }
end

-- Shrinking a game ------------------------------------------------------------

local function without(list: { any }, from: number, count: number): { any }
	local out = {}
	for i, v in list do
		if i < from or i >= from + count then
			table.insert(out, v)
		end
	end
	return out
end

function Games.Breaks(game: Game, promise: string?): any
	for _, one in Games.Play(game).Broken do
		if promise == nil or one.Promise == promise then
			return one
		end
	end
	return nil
end

--- Simplifies a game while preserving the same broken promise.
function Games.Shrink(game: Game, promise: string, tries: number?): (Game, any)
	local left = tries or 400
	local best = game
	local why = Games.Breaks(game, promise)
	local function try(changed: Game): boolean
		if left <= 0 then
			return false
		end
		left -= 1
		local found = Games.Breaks(changed, promise)
		if found ~= nil then
			best, why = changed, found
			return true
		end
		return false
	end
	local function with(key: string, value: any): Game
		local out = table.clone(best)
		out[key] = value
		return out
	end
	local again = true
	while again and left > 0 do
		again = false
		local size = math.max(1, #best.Ops // 2)
		while size >= 1 do
			local at = 1
			while at <= #best.Ops do
				if try(with("Ops", without(best.Ops, at, size))) then
					again = true
				else
					at += size
				end
			end
			size = if size == 1 then 0 else size // 2
		end
		-- Simplify individual numbers and choices in the config before
		-- simplifying actions.
		for part, keys in best.Config do
			for key in keys do
				local config = Model.Copy(best.Config)
				if key == "Limits" then
					for limit in keys.Limits do
						local less = Model.Copy(best.Config)
						less.Server.Limits[limit] = nil
						if try(with("Config", less)) then
							again = true
						end
					end
				elseif key ~= "Policy" and key ~= "KeyExchange" and key ~= "Mode" then
					config[part][key] = nil
					again = try(with("Config", config)) or again
				end
			end
		end
		if best.Line ~= 1 then
			again = try(with("Line", 1)) or again
		end
		for i, op in best.Ops do
			for _, simpler in
				{
					{ "C", 1 },
					{ "In", nil },
					{ "At", if i > 1 then best.Ops[i - 1].At else 1 },
					{ "X", nil },
					{ "T", nil },
				}
			do
				if op[simpler[1]] ~= nil and op[simpler[1]] ~= simpler[2] then
					local ops = table.clone(best.Ops)
					ops[i] = table.clone(best.Ops[i])
					ops[i][simpler[1]] = simpler[2]
					if try(with("Ops", ops)) then
						again = true
						break
					end
				end
			end
		end
	end
	-- Actions refer to members by index. When removing an unused member, shift later
	-- indices down by one.
	for i = #best.Members, 1, -1 do
		local used = false
		for _, op in best.Ops do
			used = used or op.M == i
		end
		if not used then
			local ops = {}
			for j, op in best.Ops do
				ops[j] = table.clone(op)
				if op.M ~= nil and op.M > i then
					ops[j].M = op.M - 1
				end
			end
			local changed = with("Members", without(best.Members, i, 1))
			changed.Ops = ops
			try(changed)
		end
	end
	return best, why
end

-- Render the game as Luau that can go straight into a test.
local function literal(v: any): string
	if type(v) == "table" then
		if #v > 0 then
			local out = {}
			for i, x in v do
				out[i] = literal(x)
			end
			return "{ " .. table.concat(out, ", ") .. " }"
		end
		local keys, out = {}, {}
		for k in v do
			table.insert(keys, k)
		end
		table.sort(keys)
		for i, k in keys do
			out[i] = `{k} = {literal(v[k])}`
		end
		return if #out == 0 then "{}" else "{ " .. table.concat(out, ", ") .. " }"
	end
	return if type(v) == "string" then string.format("%q", v) else tostring(v)
end

function Games.Show(game: Game): string
	local lines = {
		"{",
		`\tSeed = {game.Seed}, Line = {game.Line}, Frames = {game.Frames},`,
		`\tConfig = {literal(game.Config)},`,
		if game.Reload ~= nil then `\tReload = {literal(game.Reload)},` else "",
		"\tMembers = {",
	}
	for _, m in game.Members do
		table.insert(lines, `\t\t{literal(m)},`)
	end
	table.insert(lines, "\t},")
	table.insert(lines, "\tOps = {")
	for _, op in game.Ops do
		table.insert(lines, `\t\t{literal(op)},`)
	end
	table.insert(lines, "\t},")
	table.insert(lines, "}")
	return table.concat(lines, "\n")
end

return Games
