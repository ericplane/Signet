--!nonstrict
-- The wait shortcut of a steady client stream. Phase.Due leaves in QUIET the server
-- time before which every Heartbeat only waits, and until then the client's Heartbeat
-- handler (Sched/FlushClient) does not ask it again. These tests compare that with a
-- client that asks at every Heartbeat: the same answers, the same state, the same
-- frames.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Signet = ReplicatedStorage.Packages.Signet
local Flush = require(Signet.Sched.Flush)
local Phase = require(Signet.Sched.Phase)
local Tab = require(Signet.Sched.Tab)
local Net, MockNet = Harness.Net, Harness.MockNet
local t = Net.T

local S = Tab.Slots
local P = 1 / 60
local STATE = {}
for name, slot in S do
	if slot >= S.SAMPLES or table.find({ "DT", "DTMAX", "DTQ", "SLOWED", "WINN" }, name) then
		table.insert(STATE, name)
	end
end
local MIRRORS = {
	false, -- none
	{ Tokens = 0, Last = 0, Rate = 0, Cap = 60 },
	{ Tokens = 55, Last = 0, Rate = 0, Cap = 60 }, -- enough for a probe
	{ Tokens = 60, Last = 0, Rate = 0, Cap = 60 }, -- enough for a second frame too
}

-- An LCG that stays under 2^53, so its low bits are right and it has no short cycle.
local function lcg(seed: number): () -> number
	local x = seed
	return function(): number
		x = (x * 48271) % 2147483647
		return x / 2147483647
	end
end

local function same(a, b): string?
	for _, name in STATE do
		if a[S[name]] ~= b[S[name]] then
			return `{name}: {tostring(a[S[name]])} ~= {tostring(b[S[name]])}`
		end
	end
	return nil
end

-- The handler's test for a Heartbeat at server time `at`, and what it does when the
-- test holds.
local function quiet(ph, at: number): boolean
	return ph[S.SLOWED] == 0 and at + math.max(ph[S.DT], math.min(ph[S.DTQ], ph[S.DTMAX])) < ph[S.QUIET]
end

local function wait(ph, fresh: boolean, credit: number)
	if fresh then
		ph[S.WINN] += 1
	end
	if credit >= P / 2 and ph[S.WAITING] < 0 then
		ph[S.WAITING] = -ph[S.WAITING]
	end
end

local function pick(rand, list)
	return list[math.floor(rand() * #list) + 1]
end

-- A random state near the bounds that Phase.Due compares.
local function randomCase(rand)
	local ph = Phase.New()
	local dt = pick(rand, { 1 / 240, 1 / 240, 1 / 480, 1 / 144, 1 / 120, 1 / 90, 1 / 75, 0.0041 + rand() * 0.004 })
	local at = 1000.0004 + math.floor(rand() * 600) * P + rand() * P
	local now = 50 + rand() * 100
	ph[S.DT] = pick(rand, { 0, dt, dt * (0.9 + rand() * 0.2), dt * 2.2, 1 / 100, 1 / 66 })
	ph[S.DTMAX] = pick(rand, { 0, ph[S.DT], ph[S.DT] * 1.5, ph[S.DT] * 3, dt * 2 })
	ph[S.DTQ] = pick(rand, { 1, ph[S.DT], ph[S.DT] * 0.8, ph[S.DT] * 1.2, ph[S.DTMAX], dt * 1.6 })
	ph[S.SLOWED] = pick(rand, { 0, 0, 1, 63 })
	ph[S.SAMPLES] = pick(rand, { 0, 1, 1, 1, 7 })
	ph[S.ANSWERED] = now - pick(rand, { 0.01, 0.5, 2.4899, 2.4999, 2.5, 3 })
	ph[S.AIM] = pick(rand, { 0.0005, 0.003, 0.004 + rand() * 0.03, 0.045 })
	ph[S.LO] = ph[S.AIM] - pick(rand, { 0.00025, 0.00025, 0.0003, 0.001, P, rand() * P, 0.06 })
	ph[S.GRID] = 1000.0004 + pick(rand, { 0, 0.001, -0.002, rand() * P })
	local step = ph[S.GRID] + math.ceil((at + ph[S.AIM] - ph[S.GRID]) / P - 1e-9) * P
	ph[S.WINB] = step + pick(rand, { 0, 0, -P, -2 * P, -40 * P, P, rand() * P - P / 2 })
	ph[S.WINN] = pick(rand, { 0, 1, 2, 3, 4 })
	ph[S.DENS] = pick(rand, { 0, 1.0999, 1.1, 1.4999, 1.5, 2, 3.5, rand() * 3 })
	ph[S.LASTTARGET] = pick(rand, { 0, step - P, step - P, step, step + P, step - 2 * P, step - P / 2 })
	ph[S.WAITING] = pick(rand, { 0, 0, step, step, step - P, step + P, step - 2 * P })
	ph[S.FLUSHING] = pick(rand, { 0, ph[S.LASTTARGET] })
	ph[S.SECONDED] = pick(rand, { 0, ph[S.LASTTARGET], step })
	ph[S.HOLD] = at - pick(rand, { 0, 5, 9.995, 10, 10.0001, 30, math.huge })
	ph[S.PROBING] = rand() < 0.3
	ph[S.PROBED] = at - pick(rand, { 0.1, 0.495, 0.5, 0.5001, 4.995, 5, 5.0001, 400, math.huge })
	ph[S.RETESTS] = pick(rand, { 5, 10, 320 })
	ph[S.TRIALS] = pick(rand, { 0, 3 })
	ph[S.ASKDUE] = rand() < 0.2
	ph[S.ASKAT] = at - pick(rand, { 0.1, 1, 2, math.huge })
	return ph,
		dt,
		at,
		now,
		pick(rand, { 0, P / 2 - 1e-6, P / 2 - rand() * 3 * dt, P / 2 - rand() * 3 * dt, P / 2, P, 2 * P })
end

local Bundle = Net.Define("EngineSchedPhaseWait", {
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its
	-- body never runs
	Small = Net.ToServerArgs(function(id: number, value: number) end, {
		Hot = true,
		RateLimit = { PerSecond = 65535, Burst = 65535 },
	})(t.U8, t.F32),
	Look = Net.ToServer(t.U8, { Delivery = "Unreliable", RateLimit = { PerSecond = 1000, Burst = 1000 } }),
})
local RAISED = {
	Server = {
		Limits = {
			RelFps = 120,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
		},
		ShieldCpu = math.huge,
	},
}

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- Plays one random client stream and returns every frame that left (lane, moment,
-- bytes) and how often Phase.Due was asked. With `always`, Phase.Due is asked at every
-- Heartbeat.
local function play(seed: number, always: boolean)
	local rand = lcg(seed)
	local fps = pick(rand, { 144, 240, 240, 360 })
	local delay, jitter = pick(rand, { 0.0035, 0.02, 0.042 }), pick(rand, { 0, 0.0005, 0.002 })
	local wobble, hitch = pick(rand, { 0, 0.05, 0.3 }), pick(rand, { 0, 0.005, 0.03 })
	local sim = track.Loopback(Bundle, {
		Mode = pick(rand, { "Integrity", "Off" }),
		Config = RAISED,
		Conditions = { Latency = delay },
	})
	local net, player = sim._MockNet, sim.Players[1]
	local rt, face, conn = Harness.Client(sim, player), sim.As(player), net.Conns[player]
	net.SubFrame = true
	MockNet.SetConditions(net, { Latency = delay, Jitter = jitter })
	conn.Fps = fps

	local asked, frames = 0, {}
	local due, fire = Phase.Due, rt.Transport.FireServer
	Phase.Due = function(ph, ...)
		asked += 1
		local code = due(ph, ...)
		if always then
			ph[S.QUIET] = 0
		end
		return code
	end
	rt.Transport.FireServer = function(lane, first, ...)
		local bytes = {}
		for i = 0, buffer.len(first) - 1 do
			bytes[i + 1] = string.format("%02x", buffer.readu8(first, i))
		end
		table.insert(frames, string.format("%s %.9f %s", lane, MockNet.Now(net), table.concat(bytes)))
		return fire(lane, first, ...)
	end

	-- In half of the streams the game sends before Signet's handler of the same
	-- Heartbeat, as it does from PreSimulation, in the other half after it.
	local early = rand() < 0.5
	if early then
		Flush.Stop(rt)
	end
	local n, left, sends = 0, 0, 0
	rt.Scheduler.OnHeartbeat(function()
		local d = 1 / fps * (1 + wobble * (rand() * 2 - 1))
		if rand() < hitch then
			d = pick(rand, { 0.012, 0.02, 0.034, 0.05 })
		end
		local now = MockNet.Now(net)
		conn.Fps = math.floor((now + d) / d) / (now + d) -- the next Heartbeat comes d later
		left -= d
		if left <= 0 then
			sends = pick(rand, { 0, 1, 1, 5, 5 })
			left = if sends == 0 then 0.1 else 0.3 + rand() * 1.5
		end
		for _ = 1, sends do
			n += 1
			face.Small.Fire(n % 256, n)
		end
		if rand() < 0.004 then
			face.Look.Fire(n % 256)
		end
	end)
	if early then
		Flush.Start(rt)
	end
	local ok, problem = pcall(function()
		for _ = 1, 3 * 60 do
			sim.Step()
		end
	end)
	Phase.Due = due
	if not ok then
		error(problem, 0)
	end
	return frames, asked
end

describe("Phase.Due's QUIET", function()
	it("is set where every Heartbeat until then only waits, and leaves Due's state", function()
		local rand = lcg(20261225)
		local set, skipped, waits, noted = 0, 0, 0, 0
		for i = 1, 40000 do
			local ph, dt, at, now, credit = randomCase(rand)
			Phase.Frame(ph, dt)
			ph[S.QUIET] = at + 1 -- what an earlier wait left
			local what = Phase.Due(ph, at, now, rand() < 0.6, false, credit, MIRRORS[1 + i % 4] or nil)
			if what ~= Phase.WAIT then
				continue -- FlushClient clears QUIET after a flush
			end
			waits += 1
			if ph[S.QUIET] == 0 then
				continue
			end
			set += 1
			-- The Heartbeats after it: some even, some long, most with new records.
			for beat = 1, 12 do
				local d = dt * pick(rand, { 1, 1, 1, 0.5, 1.9, 0.2 + rand() })
				at += d
				now += d
				credit = math.min(credit + d, 2 * P)
				Phase.Frame(ph, d)
				if not quiet(ph, at) then
					break
				end
				skipped += 1
				local fresh = rand() < 0.7
				local before = table.clone(ph)
				wait(ph, fresh, credit)
				if before[S.WAITING] < 0 and ph[S.WAITING] > 0 then
					noted += 1
				end
				for k, mirror in MIRRORS do
					local ref = table.clone(before)
					local answer = Phase.Due(ref, at, now, fresh, false, credit, mirror or nil)
					local diff = if answer == Phase.WAIT then same(ph, ref) else `Due answered {answer}`
					if diff ~= nil then
						expect(`case {i}, Heartbeat {beat}, mirror {k}: {diff}`).toBe("")
					end
				end
			end
		end
		-- The cases must reach the shortcut often enough to say something.
		expect({ waits > 5000, set > 2500, skipped > 1000, noted > 20 }).toEqual({ true, true, true, true })
	end)

	it("leaves a note of a wait at low credit that Due itself reads as no wait", function()
		local rand = lcg(20261230)
		local codes = {}
		for i = 1, 20000 do
			local ph, dt, at, now, credit = randomCase(rand)
			Phase.Frame(ph, dt)
			ph[S.WAITING] = 0
			local noted = table.clone(ph)
			noted[S.WAITING] = -at - rand() * 3 * P
			local fresh, urgent, mirror = rand() < 0.6, rand() < 0.1, MIRRORS[1 + i % 4] or nil
			local a = Phase.Due(ph, at, now, fresh, urgent, credit, mirror)
			local b = Phase.Due(noted, at, now, fresh, urgent, credit, mirror)
			codes[a] = true
			local diff = if a == b then same(ph, noted) else `{a} ~= {b}`
			if diff ~= nil then
				expect(`case {i}: {diff}`).toBe("")
			end
		end
		-- LATE needs a wait, which none of these states has.
		for _, code in { Phase.WAIT, Phase.FLUSH, Phase.SPARSE, Phase.PROBE, Phase.SECOND, Phase.STALE } do
			expect(`{code}: {codes[code]}`).toBe(`{code}: true`)
		end
	end)

	it("spares a steady stream Due's work on most of its waiting Heartbeats", function()
		for _, case in
			{
				-- frame rate, how far Lo lies below Aim, the credit a flush leaves, the
				-- least share
				{ 240, 0.00025, P, 0.6 },
				{ 480, 0.00025, P, 0.8 },
				{ 144, 0.00025, P, 0.2 },
				{ 240, 0.001, P, 0.6 }, -- Lo not quite settled below Aim, as on a server far away
				{ 240, 0.00025, 0, 0.6 }, -- too little credit for a flush through half of each wait
				{ 480, 0.00025, 0.001 - P / 2, 0.8 }, -- and until its last Heartbeat
			}
		do
			local fps, gap, kept, least = table.unpack(case)
			local dt = 1 / fps
			local ph = Phase.New()
			ph[S.SAMPLES], ph[S.AIM], ph[S.LO], ph[S.GRID], ph[S.ANSWERED] = 1, 0.0352, 0.0352 - gap, 1000.0004, 0
			ph[S.DENS], ph[S.PROBED], ph[S.RETESTS] = 3, 1000, 320 -- a steady stream, a probe just out
			local at, now, credit, waits, skipped = 1000.0004 + 0.0007, 0.001, kept + P, 0, 0
			for _ = 1, 10 * fps do
				at += dt
				now += dt
				credit = math.min(credit + dt, 2 * P)
				Phase.Frame(ph, dt)
				if quiet(ph, at) then
					wait(ph, true, credit)
					skipped += 1
					waits += 1
				else
					local code = Phase.Due(ph, at, now, true, false, credit, nil)
					if code == Phase.WAIT then
						waits += 1
					elseif code == Phase.FLUSH then
						credit = kept
					end
				end
				ph[S.ANSWERED] = now -- fresh samples throughout
			end
			expect(`{fps} FPS, {gap}, {kept}: {skipped >= least * waits} of {waits > 5 * fps}`).toBe(
				`{fps} FPS, {gap}, {kept}: true of true`
			)
		end
	end)

	it("changes no frame of a random stream, and no moment one leaves at", function()
		local asked, always = 0, 0
		for seed = 1, 10 do
			local a, n = play(seed * 7919, false)
			local b, m = play(seed * 7919, true)
			asked += n
			always += m
			local first = nil
			for i = 1, math.max(#a, #b) do
				if a[i] ~= b[i] then
					first = `frame {i}: {string.sub(tostring(a[i]), 1, 90)} ~= {string.sub(tostring(b[i]), 1, 90)}`
					break
				end
			end
			expect(`stream {seed}: {first}, {#a > 60}`).toBe(`stream {seed}: nil, true`)
		end
		expect(asked).toBeLessThan(0.85 * always)
	end)
end)
