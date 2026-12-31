--!nonstrict
-- A hostile peer can send malformed input during client key
-- exchange or frame reception.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Records = require(ReplicatedStorage.Packages.Signet.Wire.Records)
local Flush = require(ReplicatedStorage.Packages.Signet.Sched.Flush)
local Handshake = require(ReplicatedStorage.Packages.Signet.Wire.Handshake)
local SessionClient = require(ReplicatedStorage.Packages.Signet.Session.Client)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Internal = Net._Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("SecurityClientExchangeHostile", {
	Note = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Ping = Net.ToServer(t.U16),
})

local COUNTERS = {
	"FramesIn",
	"MacFailures.R",
	"MacFailures.B",
	"GateDrops.R",
	"GateDrops.B",
	"GateDrops.U",
	"GateDrops.V",
	"Replays",
	"Resync.Sent",
	"MacKernelSwitch",
	"DecodeFailures.Structural",
	"PreReadyDrops",
	"StaleEpoch",
}

local function describeValue(v): string
	if type(v) == "table" then
		local keys = {}
		for k, x in v do
			if type(x) ~= "table" and type(x) ~= "function" and type(x) ~= "userdata" then
				table.insert(keys, `{tostring(k)}={tostring(x)}`)
			end
		end
		table.sort(keys)
		return "{" .. table.concat(keys, ";") .. "}"
	end
	return tostring(v)
end

-- Intercept each Welcome before it reaches the simulated client.
local function run(mode: string, latency: number, welcome: ((buffer, number) -> buffer)?, scenario): { string }
	local tick = 0
	local function cpu(): number
		tick += 1e-6
		return tick
	end
	local seen = setmetatable({}, { __mode = "k" })
	local welcomes = 0
	local function wrap(seams, server: boolean)
		if seen[seams] then
			return seams
		end
		seen[seams] = true
		seams.Clock.Cpu = cpu
		if server and welcome ~= nil then
			local transport = seams.Transport
			local fireClient = transport.FireClient
			transport.FireClient = function(lane, player, frame, ...)
				if
					lane == "H"
					and typeof(frame) == "buffer"
					and buffer.readu8(frame, 0) == Internal.Const.Msg.Welcome
				then
					welcomes += 1
					frame = welcome(frame, welcomes)
				end
				return fireClient(lane, player, frame, ...)
			end
		end
		return seams
	end
	local serverSeams, clientSeams = MockNet.ServerSeams, MockNet.ClientSeams
	MockNet.ServerSeams = function(net)
		return wrap(serverSeams(net), true)
	end
	MockNet.ClientSeams = function(net, player)
		return wrap(clientSeams(net, player), false)
	end
	local lines = {}
	local ok, problem = pcall(function()
		local sim = SignetTest.Loopback(Bundle, {
			Players = 1,
			Seed = 11,
			Manual = true,
			Mode = mode,
			Conditions = { Latency = latency },
			Config = { Profile = { ServerToClient = "Signed" } },
		})
		local player = sim.Players[1]
		local mock = sim._MockNet
		local errors = 0
		local function step(n: number)
			for _ = 1, n do
				MockNet.Step(mock)
				errors += #MockNet.TakeErrors(mock)
			end
		end
		scenario(sim, player, step)
		local client = sim._ClientRuntime(player)
		local cs = client.Client
		local security = client.Stats.Security
		table.insert(
			lines,
			`state {cs.State} {tostring(cs.Rejected)} ready {tostring(Runtime.IsReady(client, nil))} {tostring(
				Runtime.IsReady(sim._ServerRuntime, player)
			)}`
		)
		table.insert(
			lines,
			`hellos {cs.Attempt} welcomeFailures {cs.WelcomeFailures} welcomes {welcomes} errors {errors}`
		)
		table.insert(lines, `crypto {tostring(client.Crypto ~= nil)} epoch {tostring(client.GroupKey.Current)}`)
		for _, key in COUNTERS do
			table.insert(lines, `{key} {security[key] or 0}`)
		end
		for _, violation in sim.Violations(player) do
			table.insert(lines, `strike {describeValue(violation)}`)
		end
		sim.Destroy()
	end)
	MockNet.ServerSeams, MockNet.ClientSeams = serverSeams, clientSeams
	if not ok then
		error(problem, 0)
	end
	return lines
end

local function copy(frame: buffer, len: number): buffer
	local out = buffer.create(len)
	buffer.copy(out, 0, frame, 0, math.min(len, buffer.len(frame)))
	return out
end

-- The Welcome header holds the 32 bytes the server publishes as Host.ServerKey.
local function withServerKey(fill: number): (buffer, number) -> buffer
	return function(frame: buffer, n: number): buffer
		if n ~= 1 then
			return frame
		end
		local out = copy(frame, buffer.len(frame))
		local header = Handshake.ReadWelcome(frame)
		local pub = buffer.tostring(header.ServerPub)
		local at = string.find(buffer.tostring(frame), pub, 1, true)
		assert(at ~= nil, "the Welcome carries the server key")
		buffer.fill(out, at - 1, fill, 32)
		return out
	end
end

local function untilReady(sim, player, step)
	for _ = 1, 600 do
		if Runtime.IsReady(sim._ClientRuntime(player), nil) and Runtime.IsReady(sim._ServerRuntime, player) then
			return
		end
		step(1)
	end
end

-- Once the client is ready, send one Note per frame for the requested number of frames.
local function traffic(sim, player, step, frames: number)
	for i = 1, frames do
		sim.Server.Note.Fire(player, i % 65536)
		step(1)
	end
end

local function serverControl(sim, player, write)
	local server = sim._ServerRuntime
	local session = Runtime.Session(server, player)
	write(session.Ctrl)
	session.WantFlush = true
	Flush.MarkDirty(server)
end

local CASES = {
	{
		"a truncated sealed Welcome",
		"Integrity",
		function(frame, n)
			return if n == 1 then copy(frame, buffer.len(frame) - 8) else frame
		end,
		untilReady,
	},
	{
		"an oversized sealed Welcome",
		"Integrity",
		function(frame, n)
			return if n == 1 then copy(frame, buffer.len(frame) + 64) else frame
		end,
		untilReady,
	},
	{
		"a sealed Welcome with a wrong tag",
		"Integrity",
		function(frame, n)
			if n ~= 1 then
				return frame
			end
			local out = copy(frame, buffer.len(frame))
			local last = buffer.len(out) - 1
			buffer.writeu8(out, last, bit32.bxor(buffer.readu8(out, last), 0x5A))
			return out
		end,
		untilReady,
	},
	{
		"every Welcome with a wrong tag for 400 frames (a persistent man in the middle)",
		"Integrity",
		function(frame, _n)
			local out = copy(frame, buffer.len(frame))
			local last = buffer.len(out) - 1
			buffer.writeu8(out, last, bit32.bxor(buffer.readu8(out, last), 0x01))
			return out
		end,
		function(_sim, _player, step)
			step(400)
		end,
	},
	{ "a non-canonical server key", "Integrity", withServerKey(0xFF), untilReady },
	{ "an all-zero server key", "Integrity", withServerKey(0), untilReady },
	{
		"a REKEY with a bad epoch (0) from a hostile server",
		"Integrity",
		nil,
		function(sim, player, step)
			untilReady(sim, player, step)
			serverControl(sim, player, function(ctrl)
				Records.WriteRekey(ctrl, 0, buffer.create(32), 0, 0)
			end)
			traffic(sim, player, step, 30)
		end,
	},
	{
		"a REKEY cut short (a bad length) from a hostile server",
		"Integrity",
		nil,
		function(sim, player, step)
			untilReady(sim, player, step)
			serverControl(sim, player, function(ctrl)
				Records.WriteRekey(ctrl, 2, buffer.create(32), 0, 0)
				ctrl.N -= 6
				ctrl.Ends[ctrl.Count] -= 6
			end)
			traffic(sim, player, step, 30)
		end,
	},
	{
		"a RESYNC storm: 300 R frames in a row that do not open",
		"Integrity",
		nil,
		function(sim, player, step)
			untilReady(sim, player, step)
			local mock = sim._MockNet
			for _ = 1, 300 do
				MockNet.InjectCorrupt(mock, player, "R", function(frame)
					local last = buffer.len(frame) - 1
					buffer.writeu8(frame, last, bit32.bxor(buffer.readu8(frame, last), 0xFF))
				end)
			end
			traffic(sim, player, step, 600)
		end,
	},
	{
		"a tag the MAC canary cannot rescue",
		"Integrity",
		nil,
		function(sim, player, step)
			untilReady(sim, player, step)
			MockNet.InjectCorrupt(sim._MockNet, player, "R", function(frame)
				local last = buffer.len(frame) - 1
				buffer.writeu8(frame, last, bit32.bxor(buffer.readu8(frame, last), 0x80))
			end)
			traffic(sim, player, step, 30)
		end,
	},
	{
		"Mode Off (told): short, old and empty S2C frames, and a REKEY with a bad epoch",
		"Off",
		nil,
		function(sim, player, step)
			untilReady(sim, player, step)
			local client = sim._ClientRuntime(player)
			assert(client.Crypto == nil, "told Off: no crypto state")
			serverControl(sim, player, function(ctrl)
				Records.WriteRekey(ctrl, 0, buffer.create(32), 0, 0)
			end)
			traffic(sim, player, step, 30)
			-- One byte is too short for the 16-bit sequence.
			SessionClient.OnU(client, buffer.create(1))
			-- Sequence 0 must count as old.
			SessionClient.OnU(client, buffer.create(2))
			SessionClient.OnV(client, buffer.create(1))
			-- Without a tag, an empty R frame opens and parses as empty.
			SessionClient.OnR(client, buffer.create(0))
			SessionClient.OnB(client, buffer.create(0))
			step(5)
		end,
		0,
	},
}

-- Golden outcomes include each observable line from the client exchange.
local EXPECTED: { [string]: { string } } = {
	["a truncated sealed Welcome"] = {
		"state Ready nil ready true true",
		"hellos 3 welcomeFailures 0 welcomes 2 errors 0",
		"crypto true epoch 1",
		"FramesIn 1",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["an oversized sealed Welcome"] = {
		"state Ready nil ready true true",
		"hellos 3 welcomeFailures 0 welcomes 2 errors 0",
		"crypto true epoch 1",
		"FramesIn 1",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["a sealed Welcome with a wrong tag"] = {
		"state Ready nil ready true true",
		"hellos 3 welcomeFailures 0 welcomes 2 errors 0",
		"crypto true epoch 1",
		"FramesIn 1",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["every Welcome with a wrong tag for 400 frames (a persistent man in the middle)"] = {
		"state Hello nil ready false false",
		"hellos 3 welcomeFailures 2 welcomes 2 errors 0",
		"crypto true epoch nil",
		"FramesIn 0",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["a non-canonical server key"] = {
		"state Ready nil ready true true",
		"hellos 3 welcomeFailures 0 welcomes 2 errors 0",
		"crypto true epoch 1",
		"FramesIn 1",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["an all-zero server key"] = {
		"state Ready nil ready true true",
		"hellos 3 welcomeFailures 0 welcomes 2 errors 0",
		"crypto true epoch 1",
		"FramesIn 1",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["a REKEY with a bad epoch (0) from a hostile server"] = {
		"state Ready nil ready true true",
		"hellos 1 welcomeFailures 0 welcomes 0 errors 0",
		"crypto true epoch 1",
		"FramesIn 29",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 1",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["a REKEY cut short (a bad length) from a hostile server"] = {
		"state Ready nil ready true true",
		"hellos 1 welcomeFailures 0 welcomes 0 errors 0",
		"crypto true epoch 1",
		"FramesIn 29",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 1",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["a RESYNC storm: 300 R frames in a row that do not open"] = {
		"state Keyed nil ready false true",
		"hellos 1 welcomeFailures 0 welcomes 0 errors 0",
		"crypto true epoch nil",
		"FramesIn 292",
		"MacFailures.R 167",
		"MacFailures.B 0",
		"GateDrops.R 295",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 128",
		"Resync.Sent 1",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 5",
		"StaleEpoch 0",
	},
	["a tag the MAC canary cannot rescue"] = {
		"state Ready nil ready true true",
		"hellos 1 welcomeFailures 0 welcomes 0 errors 0",
		"crypto true epoch 1",
		"FramesIn 27",
		"MacFailures.R 1",
		"MacFailures.B 0",
		"GateDrops.R 1",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["Mode Off (told): short, old and empty S2C frames, and a REKEY with a bad epoch"] = {
		"state Ready nil ready true true",
		"hellos 1 welcomeFailures 0 welcomes 0 errors 0",
		"crypto false epoch 1",
		"FramesIn 33",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 2",
		"GateDrops.V 1",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 1",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
	["told Off, then a Welcome that signs"] = {
		"state Ready nil ready true true",
		"hellos 4 welcomeFailures 0 welcomes 0 errors 0",
		"crypto true epoch 1",
		"FramesIn 1",
		"MacFailures.R 0",
		"MacFailures.B 0",
		"GateDrops.R 0",
		"GateDrops.B 0",
		"GateDrops.U 0",
		"GateDrops.V 0",
		"Replays 0",
		"Resync.Sent 0",
		"MacKernelSwitch 0",
		"DecodeFailures.Structural 0",
		"PreReadyDrops 0",
		"StaleEpoch 0",
	},
}

describe("hostile input against the client's exchange has its recorded outcomes", function()
	for _, case in CASES do
		local name, mode, welcome, scenario, latency = case[1], case[2], case[3], case[4], case[5]
		it(name, function()
			local lines = run(mode, latency or 0.05, welcome, scenario)
			if EXPECTED[name] == nil then
				print(`EXPECTED["{name}"] = \{\n\t"{table.concat(lines, '",\n\t"')}",\n}`)
			end
			expect(lines).toEqual(EXPECTED[name])
		end)
	end

	it(
		"a Welcome that signs reaches a client told Off (the full package): it loads crypto and joins in Integrity",
		function()
			local lines = run("Off", 0, nil, function(sim, player, step)
				-- The client starts in Off mode and sends a keyless Hello. The server
				-- enables signing while that Hello is still in flight.
				expect(sim._ClientRuntime(player).Crypto).toBeNil()
				sim.ServerNet.Configure({ Profile = { Mode = "Integrity" } })
				untilReady(sim, player, step)
			end)
			local name = "told Off, then a Welcome that signs"
			if EXPECTED[name] == nil then
				print(`EXPECTED["{name}"] = \{\n\t"{table.concat(lines, '",\n\t"')}",\n}`)
			end
			expect(lines).toEqual(EXPECTED[name])
		end
	)
end)
