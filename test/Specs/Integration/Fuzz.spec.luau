--!nonstrict
-- Seeded schemas and malformed frames exercise the full receive path.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local SEED = 20817
local SCHEMAS = 24
local FRAMES = 10000
local CLIENT_FRAMES = 2000
-- Encoding dominates the cost, so each frame draws from 400 saved bodies per member.
local BODIES = 400

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Check covers the receiver's guarantees. The server requires UTF-8 from clients.
-- Clients skip that check on server strings, as described in types-and-byte-costs.md.
type Gen = { Node: any, Value: (rng: Random) -> any, Check: (value: any, s2c: boolean?) -> boolean }

local target = Instance.new("Part")
target.Name = "FuzzTarget"
target.Parent = workspace

local function isInteger(v: any, min: number, max: number): boolean
	return type(v) == "number" and v == v // 1 and v >= min and v <= max
end

local function isFiniteIn(v: any, min: number, max: number): boolean
	return type(v) == "number" and v == v and v >= min and v <= max
end

local function word(rng: Random, max: number): string
	local out = {}
	for _ = 1, rng:NextInteger(0, max) do
		table.insert(out, string.char(rng:NextInteger(97, 122)))
	end
	return table.concat(out)
end

local LEAVES: { (rng: Random) -> Gen } = {
	function()
		return {
			Node = t.U8,
			Value = function(rng)
				return rng:NextInteger(0, 255)
			end,
			Check = function(v)
				return isInteger(v, 0, 255)
			end,
		}
	end,
	function()
		return {
			Node = t.U16,
			Value = function(rng)
				return rng:NextInteger(0, 65535)
			end,
			Check = function(v)
				return isInteger(v, 0, 65535)
			end,
		}
	end,
	function()
		return {
			Node = t.I32,
			Value = function(rng)
				return rng:NextInteger(-2 ^ 31, 2 ^ 31 - 1)
			end,
			Check = function(v)
				return isInteger(v, -2 ^ 31, 2 ^ 31 - 1)
			end,
		}
	end,
	function()
		return {
			Node = t.Int(-50, 50),
			Value = function(rng)
				return rng:NextInteger(-50, 50)
			end,
			Check = function(v)
				return isInteger(v, -50, 50)
			end,
		}
	end,
	function()
		return {
			Node = t.VarUInt,
			Value = function(rng)
				return rng:NextInteger(0, 2 ^ 40)
			end,
			Check = function(v)
				return isInteger(v, 0, 2 ^ 53)
			end,
		}
	end,
	function()
		return {
			Node = t.Float(-10, 10, 0.5),
			Value = function(rng)
				return rng:NextInteger(-20, 20) / 2
			end,
			Check = function(v)
				return isFiniteIn(v, -10, 10)
			end,
		}
	end,
	function()
		return {
			Node = t.F32,
			Value = function(rng)
				return rng:NextInteger(-1000, 1000) / 8
			end,
			Check = function(v)
				return isFiniteIn(v, -math.huge, math.huge)
			end,
		}
	end,
	function()
		return {
			Node = t.Bool,
			Value = function(rng)
				return rng:NextInteger(0, 1) == 1
			end,
			Check = function(v)
				return type(v) == "boolean"
			end,
		}
	end,
	function()
		return {
			Node = t.String(12),
			Value = function(rng)
				return word(rng, 12)
			end,
			Check = function(v, s2c)
				return type(v) == "string" and #v <= 12 and (s2c or utf8.len(v) ~= nil)
			end,
		}
	end,
	function()
		return {
			Node = t.Buffer(24),
			Value = function(rng)
				return buffer.create(rng:NextInteger(0, 24))
			end,
			Check = function(v)
				return typeof(v) == "buffer" and buffer.len(v) <= 24
			end,
		}
	end,
	function()
		local members = { "red", "green", "blue" }
		return {
			Node = t.Enum("red", "green", "blue"),
			Value = function(rng)
				return members[rng:NextInteger(1, 3)]
			end,
			Check = function(v)
				return table.find(members, v) ~= nil
			end,
		}
	end,
	function()
		return {
			Node = t.Vector3(t.F16),
			Value = function(rng)
				return Vector3.new(rng:NextInteger(-64, 64), rng:NextInteger(-64, 64), rng:NextInteger(-64, 64))
			end,
			Check = function(v)
				return typeof(v) == "Vector3"
					and isFiniteIn(v.X, -math.huge, math.huge)
					and isFiniteIn(v.Y, -math.huge, math.huge)
					and isFiniteIn(v.Z, -math.huge, math.huge)
			end,
		}
	end,
	function()
		return {
			Node = t.Instance.BasePart,
			Value = function()
				return target
			end,
			Check = function(v)
				return typeof(v) == "Instance" and v:IsA("BasePart")
			end,
		}
	end,
}

local generate: (rng: Random, depth: number) -> Gen

local CONTAINERS: { (rng: Random, depth: number) -> Gen } = {
	function(rng, depth)
		local inner = generate(rng, depth + 1)
		return {
			Node = t.Optional(inner.Node),
			Value = function(r)
				return if r:NextInteger(0, 1) == 1 then inner.Value(r) else nil
			end,
			Check = function(v, s2c)
				return v == nil or inner.Check(v, s2c)
			end,
		}
	end,
	function(rng, depth)
		local inner = generate(rng, depth + 1)
		local max = if depth == 0 then 8 else 3
		return {
			Node = t.Array(inner.Node, max),
			Value = function(r)
				local out = {}
				for i = 1, r:NextInteger(0, max) do
					out[i] = inner.Value(r)
				end
				return out
			end,
			Check = function(v, s2c)
				if type(v) ~= "table" or #v > max then
					return false
				end
				for _, item in v do
					if not inner.Check(item, s2c) then
						return false
					end
				end
				return true
			end,
		}
	end,
	function(rng, depth)
		local inner = generate(rng, depth + 1)
		return {
			Node = t.Map(t.String(6), inner.Node, 3),
			Value = function(r)
				local out = {}
				for _ = 1, r:NextInteger(0, 3) do
					out[word(r, 6)] = inner.Value(r)
				end
				return out
			end,
			Check = function(v, s2c)
				if type(v) ~= "table" then
					return false
				end
				local n = 0
				for key, value in v do
					n += 1
					if
						type(key) ~= "string"
						or #key > 6
						or not (s2c or utf8.len(key) ~= nil)
						or not inner.Check(value, s2c)
					then
						return false
					end
				end
				return n <= 3
			end,
		}
	end,
	function()
		return {
			Node = t.Set(t.U8, 4),
			Value = function(r)
				local out = {}
				for _ = 1, r:NextInteger(0, 4) do
					out[r:NextInteger(0, 255)] = true
				end
				return out
			end,
			Check = function(v)
				if type(v) ~= "table" then
					return false
				end
				local n = 0
				for key, value in v do
					n += 1
					if not isInteger(key, 0, 255) or value ~= true then
						return false
					end
				end
				return n <= 4
			end,
		}
	end,
	function(rng, depth)
		local fields = {}
		local nodes = {}
		for i = 1, rng:NextInteger(1, 4) do
			local name = string.char(96 + i)
			fields[name] = generate(rng, depth + 1)
			nodes[name] = fields[name].Node
		end
		return {
			Node = t.Struct(nodes),
			Value = function(r)
				local out = {}
				for name, field in fields do
					out[name] = field.Value(r)
				end
				return out
			end,
			Check = function(v, s2c)
				if type(v) ~= "table" then
					return false
				end
				for name, value in v do
					local field = fields[name]
					if field == nil or not field.Check(value, s2c) then
						return false
					end
				end
				for name, field in fields do
					if v[name] == nil and not field.Check(nil, s2c) then
						return false
					end
				end
				return true
			end,
		}
	end,
	function(rng, depth)
		local a, b = generate(rng, depth + 1), generate(rng, depth + 1)
		local cases = { A = a, B = b }
		return {
			Node = t.Variant({ A = a.Node, B = b.Node }),
			Value = function(r)
				local which = if r:NextInteger(0, 1) == 1 then "A" else "B"
				return { Type = which, Value = cases[which].Value(r) }
			end,
			Check = function(v, s2c)
				return type(v) == "table" and cases[v.Type] ~= nil and cases[v.Type].Check(v.Value, s2c)
			end,
		}
	end,
}

generate = function(rng: Random, depth: number): Gen
	if depth >= 4 or (depth > 0 and rng:NextNumber() < 0.45) then
		return LEAVES[rng:NextInteger(1, #LEAVES)](rng)
	end
	return CONTAINERS[rng:NextInteger(1, #CONTAINERS)](rng, depth)
end

-- Draw SCHEMAS Duplex members and one call of each kind. Retry schemas that exceed a
-- define limit such as 52 header bits per scope or the client-to-server size threshold.
local function buildDefine(): (any, { [string]: Gen })
	local rng = Random.new(SEED)
	local gens: { [string]: Gen } = {}
	local defs = {}
	local probes = 0
	local n = 0
	while n < SCHEMAS do
		local gen = generate(rng, 0)
		probes += 1
		local ok = pcall(Net.Define, `IntegrationFuzzProbe{probes}`, { X = Net.Duplex(gen.Node) })
		if ok then
			n += 1
			local name = `S{n}`
			gens[name] = gen
			defs[name] = Net.Duplex(gen.Node)
		end
	end
	local request = generate(rng, 1)
	while not pcall(Net.Define, `IntegrationFuzzProbe{probes + 1}`, { X = Net.Call(request.Node, t.U8) }) do
		probes += 1
		request = generate(rng, 1)
	end
	gens.Ask = request
	defs.Ask = Net.Call(request.Node, t.U8)
	gens.Claim = request
	defs.Claim = Net.Call(request.Node, t.U8, { Idempotent = true })
	defs.Honest = Net.ToServer(t.U16, { RateLimit = { PerSecond = 600, Burst = 1200 } })
	return Net.Define("IntegrationFuzz", defs), gens
end

local Bundle, Gens = buildDefine()
local record = Internal.BundleRecord(Bundle)
local NAMES = {}
for name in Gens do
	table.insert(NAMES, name)
end
table.sort(NAMES)

local EDGES = { 0, 1, 127, 128, 255, 256, 16383, 16384, 65535, 65536, 2 ^ 26, 2 ^ 28 - 1, 2 ^ 32, 2 ^ 53 }

local function varint(out: { number }, v: number)
	while v >= 128 do
		table.insert(out, v % 128 + 128)
		v //= 128
	end
	table.insert(out, v)
end

local function toBuffer(bytes: { number }): buffer
	local b = buffer.create(#bytes)
	for i, v in bytes do
		buffer.writeu8(b, i - 1, v)
	end
	return b
end

local bodies: { [string]: { { Bytes: { number }, Refs: { any } } } } = {}

local function honestBody(rng: Random, name: string, schema: any): ({ number }, { any })
	local made = bodies[name]
	if made == nil then
		made = {}
		bodies[name] = made
	end
	if #made < BODIES then
		local body, len, refs = Forge.Encode(Net, schema, false, "C2S", Gens[name].Value(rng))
		local bytes = table.create(len)
		for i = 0, len - 1 do
			bytes[i + 1] = buffer.readu8(body, i)
		end
		table.insert(made, { Bytes = bytes, Refs = refs or {} })
		return bytes, refs or {}
	end
	local one = made[rng:NextInteger(1, #made)]
	return one.Bytes, one.Refs
end

-- Return one named or random record and its refs. One in eight random draws is an
-- unmatched RPC_RES, RPC_ERR or RPC_CANCEL that the server should skip.
local function honestRecord(sim, player, rng: Random, name: string?): ({ number }, { any })
	if name == nil and rng:NextInteger(1, 8) == 1 then
		local CTRL = Harness.Const.Ctrl
		local kind = rng:NextInteger(1, 3)
		local out = { 0, if kind == 1 then CTRL.RpcRes elseif kind == 2 then CTRL.RpcErr else CTRL.RpcCancel }
		varint(out, rng:NextInteger(1, 300))
		if kind == 3 then
			return out, {}
		elseif kind == 2 then
			table.insert(out, rng:NextInteger(1, 6))
		end
		local len = rng:NextInteger(0, 6)
		varint(out, if kind == 1 then len * 2 else len)
		for _ = 1, len do
			table.insert(out, rng:NextInteger(0, 255))
		end
		return out, {}
	end
	name = name or NAMES[rng:NextInteger(1, #NAMES)]
	local member = record.ByPath[name :: string]
	local client = Harness.Client(sim, player)
	local ms = Runtime.Member(client, member)
	local call = member.Kind == "Call"
	local body, refs = honestBody(rng, name :: string, if call then member.RequestSchema else member.Schema)
	local out = {}
	varint(out, Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S))
	if call then
		varint(out, rng:NextInteger(1, 16383))
		if member.Options.Idempotent then
			local key = word(rng, 8) .. "k"
			table.insert(out, #key)
			for i = 1, #key do
				table.insert(out, string.byte(key, i))
			end
		end
	end
	return table.move(body, 1, #body, #out + 1, out), refs
end

-- A BATCH of 2 to 40 records for one member starts with 0, 14, id and count
-- followed by the bodies.
local function honestBatch(sim, player, rng: Random): ({ number }, { any })
	local name = NAMES[rng:NextInteger(1, #NAMES)]
	local out, refs = { 0, Harness.Const.Ctrl.Batch }, {}
	local n = rng:NextInteger(2, 40)
	for i = 1, n do
		local rec, recRefs = honestRecord(sim, player, rng, name)
		local idLen = if rec[1] >= 0x80 then 2 else 1
		if i == 1 then
			table.move(rec, 1, idLen, #out + 1, out)
			table.insert(out, n)
		end
		table.move(rec, idLen + 1, #rec, #out + 1, out)
		table.move(recRefs, 1, #recRefs, #refs + 1, refs)
	end
	return out, refs
end

local MUTATORS: { (bytes: { number }, refs: { any }, rng: Random, records: { { number } }) -> ({ number }, { any }) } =
	{
		function(bytes, refs)
			return bytes, refs
		end,
		function(bytes, refs, rng)
			for _ = 1, rng:NextInteger(1, 4) do
				if #bytes > 0 then
					local i = rng:NextInteger(1, #bytes)
					bytes[i] = bit32.bxor(bytes[i], rng:NextInteger(1, 255))
				end
			end
			return bytes, refs
		end,
		function(bytes, refs, rng)
			local keep = rng:NextInteger(0, math.max(0, #bytes - 1))
			return table.move(bytes, 1, keep, 1, {}), refs
		end,
		function(bytes, refs, rng)
			for _ = 1, rng:NextInteger(1, 32) do
				table.insert(bytes, rng:NextInteger(0, 255))
			end
			return bytes, refs
		end,
		-- Replace a count or length with a boundary value for a varint.
		function(bytes, refs, rng)
			local at = rng:NextInteger(1, #bytes + 1)
			local edge = {}
			varint(edge, EDGES[rng:NextInteger(1, #EDGES)])
			local out = table.move(bytes, 1, at - 1, 1, {})
			table.move(edge, 1, #edge, #out + 1, out)
			table.move(bytes, at + rng:NextInteger(0, 2), #bytes, #out + 1, out)
			return out, refs
		end,
		-- Start with an unknown id, an out-of-range id or the control id 0.
		function(bytes, refs, rng)
			local out = {}
			local ids = { 0, rng:NextInteger(1, 4000), 2 ^ 21, 2 ^ 35 }
			varint(out, ids[rng:NextInteger(1, #ids)])
			if out[1] == 0 then
				table.insert(out, rng:NextInteger(0, 20))
			end
			table.move(bytes, 1, #bytes, #out + 1, out)
			return out, refs
		end,
		-- Shuffle the records but keep the refs in their original order.
		function(_, refs, rng, records)
			for i = #records, 2, -1 do
				local j = rng:NextInteger(1, i)
				records[i], records[j] = records[j], records[i]
			end
			local out = {}
			for _, rec in records do
				table.move(rec, 1, #rec, #out + 1, out)
			end
			return out, refs
		end,
		-- Leave the records with missing or extra refs.
		function(bytes, refs, rng)
			local out = {}
			for _, ref in refs do
				if rng:NextInteger(0, 2) > 0 then
					table.insert(out, ref)
				end
			end
			for _ = 1, rng:NextInteger(0, 3) do
				table.insert(out, if rng:NextInteger(0, 1) == 1 then target else workspace)
			end
			return bytes, out
		end,
		function(_, _, rng)
			local out = {}
			for _ = 1, rng:NextInteger(0, 96) do
				table.insert(out, rng:NextInteger(0, 255))
			end
			return out, {}
		end,
	}

local function seal(sim, player, payload: buffer): buffer
	local client = Harness.Client(sim, player)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, buffer.len(payload))
end

-- A listener on each member checks that every value reaching the
-- server passes its schema.
local function watchServer(sim, bad: { string })
	local accepted = 0
	for name, gen in Gens do
		local member = record.ByPath[name]
		if member.Kind == "Call" then
			sim.Server[name].Handle(function(_, request)
				accepted += 1
				if not gen.Check(request) then
					table.insert(bad, name)
				end
				return 1
			end)
		else
			sim.Server[name].On(function(_, value)
				accepted += 1
				if not gen.Check(value) then
					table.insert(bad, name)
				end
			end)
		end
	end
	return function()
		return accepted
	end
end

describe("frame-level fuzz", function()
	it(`{FRAMES} sealed C2S frames of mutated records never throw, leak or let an invalid value through`, function()
		local sim = track.Loopback(Bundle, {
			Mode = "Integrity",
			Players = 2,
			Seed = SEED,
			Config = { Server = { Policy = "Report" } },
		})
		local alice, bob = sim.Players[1], sim.Players[2]
		local server = sim.ServerNet.Server
		local bad = {}
		local accepted = watchServer(sim, bad)
		local honest = 0
		sim.Server.Honest.On(function(player)
			if player == bob then
				honest += 1
			end
		end)
		local ps = Harness.PlayerState(sim, alice)
		local ceiling = Harness.Server(sim).Config.Server.MemoryCeiling
		local rng = Random.new(SEED + 1)
		local bobSent = 0
		for i = 1, FRAMES do
			-- A frame of 300 records can overflow the backlog. Wait for Alice to finish
			-- any resulting handshake.
			while not Harness.Ready(sim, alice) do
				Harness.Frames(sim, 1)
			end
			-- Draw from 1 to 300 records with a bias towards short frames.
			local count = 1 + math.floor(299 * rng:NextNumber() ^ 16)
			local records, refs = {}, {}
			for _ = 1, count do
				local rec, recRefs = (if rng:NextInteger(1, 6) == 1 then honestBatch else honestRecord)(sim, alice, rng)
				table.insert(records, rec)
				table.move(recRefs, 1, #recRefs, #refs + 1, refs)
			end
			local bytes = {}
			for _, rec in records do
				table.move(rec, 1, #rec, #bytes + 1, bytes)
			end
			local mutate = MUTATORS[rng:NextInteger(1, #MUTATORS)]
			local payload, frameRefs = mutate(bytes, refs, rng, records)
			sim.Inject(alice, "R", seal(sim, alice, toBuffer(payload)), table.unpack(frameRefs))
			Harness.Frames(sim, 1)
			if i % 4 == 0 then
				bobSent += 1
				sim.As(bob).Honest.Fire(bobSent % 65536)
				expect(ps.Memory <= ceiling).toBe(true)
				if server.IsQuarantined(alice) then
					-- Keep later test frames reaching the parser.
					server.Unquarantine(alice)
				end
			end
		end
		sim.Run(3)
		expect(bad).toEqual({})
		expect(accepted() > 0).toBe(true)
		expect(honest).toBe(bobSent)
		expect(#sim.Violations(bob)).toBe(0)
		expect(#sim.Violations(alice) > 0).toBe(true)
		-- The same session must still deliver valid traffic.
		if server.IsQuarantined(alice) then
			server.Unquarantine(alice)
		end
		Harness.StepUntil(sim, function()
			return Harness.Ready(sim, alice) and ps.Inbound.Count == 0
		end, 60 * 30, "alice Ready with an empty backlog")
		sim.Run(1)
		local before = accepted()
		sim.As(alice).S1.Fire(Gens.S1.Value(rng))
		sim.Step(3)
		expect(accepted()).toBe(before + 1)
	end, 300000)

	it(`{CLIENT_FRAMES} corrupted S2C R and B frames (Mode Off) never throw or let an invalid value through`, function()
		local sim = track.Loopback(Bundle, { Mode = "Off", Players = 1, Seed = SEED })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local bad = {}
		local received = 0
		for name, gen in Gens do
			if record.ByPath[name].Kind ~= "Call" then
				client[name].On(function(value)
					received += 1
					if not gen.Check(value, true) then
						table.insert(bad, name)
					end
				end)
			end
		end
		local rng = Random.new(SEED + 2)
		local function corrupt(frame: buffer)
			local len = buffer.len(frame)
			if len == 0 then
				return
			end
			local how = rng:NextInteger(1, 3)
			if how == 1 then
				for _ = 1, rng:NextInteger(1, 4) do
					local at = rng:NextInteger(0, len - 1)
					buffer.writeu8(frame, at, bit32.bxor(buffer.readu8(frame, at), rng:NextInteger(1, 255)))
				end
			elseif how == 2 then
				local edge = {}
				varint(edge, EDGES[rng:NextInteger(1, #EDGES)])
				local at = rng:NextInteger(0, len - 1)
				for k, v in edge do
					if at + k - 1 < len then
						buffer.writeu8(frame, at + k - 1, v)
					end
				end
			else
				for at = rng:NextInteger(0, len - 1), len - 1 do
					buffer.writeu8(frame, at, rng:NextInteger(0, 255))
				end
			end
		end
		for i = 1, CLIENT_FRAMES do
			local name = NAMES[rng:NextInteger(1, #NAMES)]
			if record.ByPath[name].Kind == "Call" then
				name = "S1"
			end
			local value = Gens[name].Value(rng)
			local broadcast = i % 2 == 0
			if broadcast then
				sim.Server[name].FireAll(value)
			else
				for _ = 1, if rng:NextInteger(1, 3) == 1 then 6 else 1 do
					sim.Server[name].Fire(alice, value)
				end
			end
			if rng:NextInteger(1, 4) > 1 then
				Harness.MockNet.InjectCorrupt(sim._MockNet, alice, if broadcast then "B" else "R", corrupt)
			end
			Harness.Frames(sim, 1)
		end
		sim.Run(2)
		expect(bad).toEqual({})
		expect(received > 0).toBe(true)
		local before = received
		sim.Server.S1.Fire(alice, Gens.S1.Value(rng))
		sim.Step(3)
		expect(received).toBe(before + 1)
	end, 300000)
end)
