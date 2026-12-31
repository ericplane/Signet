--!nonstrict
-- Records the home page examples from simulated frames that pass through the server's
-- gate. Run `lune run docgen/record-home` to write docs-site/src/scripts/recorded.json.
-- Add `-- --check` to fail if the recording differs from the simulation.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local makeHost = require("../lune/test-host")

local FILE = "docs-site/src/scripts/recorded.json"
local FRAME = 1 / 60
local SESSIONS = { 7, 8, 9 } -- session seeds for the home page

local host = makeHost({ RequireJest = false })
local ReplicatedStorage = host.Game:GetService("ReplicatedStorage")
local Net = host.Require(ReplicatedStorage.Packages.Signet)
local SignetTest = host.Require(ReplicatedStorage.DevPackages.SignetTest)
local t = Net.T

local function hex(bytes: buffer): string
	return (
		string.gsub(buffer.tostring(bytes), ".", function(char)
			return string.format("%02x", string.byte(char))
		end)
	)
end

-- Match the define in docgen/gloss/home.md.
local Combat = Net.Define("Combat", {
	Hit = Net.ToServer({
		target = t.U16,
		weapon = t.Enum("sword", "bow", "staff"),
		charge = t.Float(0, 1, 1 / 255),
	}),
})
local HITS = {
	{ target = 7, weapon = "bow", charge = 0.8 },
	{ target = 12, weapon = "sword", charge = 1 },
	{ target = 7, weapon = "staff", charge = 0.2 },
	{ target = 260, weapon = "bow", charge = 0.4 },
}

-- Each step fires the next hit or replays an earlier frame with `copyOf`. The `bits`
-- list names the byte offsets where the step flips one bit before delivery.
local function play(seed: number, steps: { any }): any
	local sim = SignetTest.Loopback(Combat, { Players = 1, Seed = seed, Conditions = { Latency = 0.1 } })
	local player = sim.Players[1]
	local ran = {}
	sim.Server.Hit.On(function(_, hit)
		table.insert(ran, { target = hit.target, weapon = hit.weapon, charge = math.round(hit.charge * 1000) / 1000 })
	end)
	sim.Run(1)
	local session = sim._ServerRuntime.Sessions[player]
	local wire = sim._MockNet.Conns[player].C2SRel
	local out = { seed = seed, key = hex(session.RxR.Key), last = session.RxR.Last, steps = {} }
	local sealed = {}
	for _, step in steps do
		local before, violations = #ran, #sim.Violations(player)
		local frame
		if step.copyOf then
			frame = buffer.fromstring(buffer.tostring(sealed[step.copyOf]))
		else
			table.insert(out.steps, { act = "fire" })
			sim.As(player).Hit.Fire(HITS[#sealed % #HITS + 1])
			sim.Run(FRAME)
			assert(wire.Head == wire.Tail, "one frame is on its way")
			frame = wire.Items[wire.Tail].Args[1]
			table.insert(sealed, buffer.fromstring(buffer.tostring(frame)))
			out.steps[#out.steps].frame = hex(frame)
		end
		for _, index in step.bits or {} do
			buffer.writeu8(frame, index, bit32.bxor(buffer.readu8(frame, index), 1))
		end
		if step.copyOf then
			sim.Inject(player, "R", frame)
		end
		-- OnViolation combines similar reports within a second. Wait past that window.
		sim.Run(1.5)
		local list = sim.Violations(player)
		local last = list[#list]
		local result: any = { act = "arrive", frame = hex(frame) }
		if #ran > before then
			result.ran = ran[#ran]
		elseif #list > violations then
			result.violation = last.Kind
			result.severity = last.Severity
			result.score = last.Score
			result.quarantined = last.Quarantined
		else
			result.ignored = true
		end
		table.insert(out.steps, result)
	end
	sim.Destroy()
	return out
end

local plays = {}
for _, seed in SESSIONS do
	-- Send enough valid frames to use five blocks of the key stream.
	local good = {}
	for index = 1, 14 do
		good[index] = {}
	end
	table.insert(plays, play(seed, good))
	-- Flip one bit in each byte in turn. The server must still
	-- accept the valid frame that follows.
	for first = 0, 9, 3 do
		local steps = { {} }
		for index = first, math.min(first + 2, 9) do
			table.insert(steps, { bits = { index } })
			table.insert(steps, {})
		end
		table.insert(plays, play(seed, steps))
	end
	-- A changed frame must leave its sequence number available. Also record two changes
	-- in one frame, repeated copies and what happens after the fourth strike.
	table.insert(plays, play(seed, { {}, { bits = { 4 } }, { copyOf = 2 }, { copyOf = 2 }, { copyOf = 1 }, {} }))
	table.insert(
		plays,
		play(seed, { { bits = { 0 } }, {}, { bits = { 4, 6 } }, { bits = { 3 } }, { bits = { 9 } }, {}, {} })
	)
end
-- The sequence byte wraps after 255.
do
	local long = {}
	for index = 1, 260 do
		long[index] = {}
	end
	local kept = play(SESSIONS[1], long)
	kept.steps = { table.unpack(kept.steps, #kept.steps - 15) }
	kept.last = 1 + 260 - 8
	table.insert(plays, kept)
end

-- Give a second player an event every frame to keep the server active
-- so each event leaves on Heartbeat. For each delivery mode, send the
-- first player 36 events spaced two frames apart.
local EVENTS, EVERY = 36, 2
local lanes = {}
for _, delivery in { "Reliable", "Unreliable", "Latest" } do
	lanes[delivery] = Net.Define("Home" .. delivery, { Moved = Net.ToClient(t.U16, { Delivery = delivery }) })
end
local lines = {}
for _, conditions in
	{
		{ Latency = 0.02, Jitter = 0.01, Loss = 0 },
		{ Latency = 0.06, Jitter = 0.03, Loss = 0.05 },
		{ Latency = 0.1, Jitter = 0.05, Loss = 0.1 },
		{ Latency = 0.14, Jitter = 0.07, Loss = 0.2 },
		{ Latency = 0.2, Jitter = 0.1, Loss = 0 },
		{ Latency = 0.2, Jitter = 0.1, Loss = 0.3 },
	}
do
	conditions.Resend = 0.3
	for _, seed in { 7, 8, 13 } do
		for delivery, bundle in lanes do
			local sim = SignetTest.Loopback(bundle, { Players = 2, Seed = seed, Conditions = conditions })
			local player = sim.Players[1]
			local got, frame = {}, 0
			sim.As(player).Moved.On(function(index)
				table.insert(got, { index, frame })
			end)
			sim.Run(1)
			for step = -40, EVENTS * EVERY + 60 do
				frame = step
				sim.Server.Moved.Fire(sim.Players[2], 0)
				if step >= 0 and step % EVERY == 0 and step < EVENTS * EVERY then
					sim.Server.Moved.Fire(player, step // EVERY + 1)
				end
				sim.Run(FRAME)
			end
			table.insert(lines, {
				seed = seed,
				latency = conditions.Latency,
				jitter = conditions.Jitter,
				loss = conditions.Loss,
				delivery = delivery,
				got = got,
			})
			sim.Destroy()
		end
	end
end
table.sort(lines, function(a, b)
	local first = `{a.latency} {a.loss} {string.format("%03d", a.seed)} {a.delivery}`
	return first < `{b.latency} {b.loss} {string.format("%03d", b.seed)} {b.delivery}`
end)
host.Stop()

local function encode(value: any): string
	local parts = {}
	for name, list in value do
		local rows = {}
		for _, row in list do
			table.insert(rows, "    " .. serde.encode("json", row))
		end
		table.insert(parts, `  "{name}": [\n{table.concat(rows, ",\n")}\n  ]`)
	end
	table.sort(parts)
	return "{\n" .. table.concat(parts, ",\n") .. "\n}\n"
end

local text = encode({ plays = plays, lines = lines })
if table.find(process.args, "--check") then
	-- JSON object keys can appear in any order. Compare the decoded values.
	local function same(a: any, b: any): boolean
		if type(a) ~= "table" or type(b) ~= "table" then
			return a == b
		end
		for key, value in a do
			if not same(value, b[key]) then
				return false
			end
		end
		for key in b do
			if a[key] == nil then
				return false
			end
		end
		return true
	end
	if not same(serde.decode("json", fs.readFile(FILE)), serde.decode("json", text)) then
		print(`{FILE} is not what the library does today. Record it again, then make the page's scripts agree.`)
		process.exit(1)
	end
	print(`{FILE} is what the library does.`)
else
	fs.writeFile(FILE, text)
	print(`Recorded {#plays} sessions and {#lines} lines.`)
end
