--!nonstrict
-- A ROWS record can omit individual keys when the keys are integers that
-- rise in small steps.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local CrowdGame = require(script.Parent.CrowdGame)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Net = Harness.Net
local t = Net.T
local LATEST = { Delivery = "Latest", LatestKey = "id" }
local BATCH, ROWS = 14, 20

local function latest(fields: any): any
	return Net.ToClient(t.Struct(fields), LATEST)
end

local Keys = Net.Define("CrowdKeys", {
	Byte = latest({ id = t.U8, hp = t.U8 }),
	Short = latest({ id = t.U16, hp = t.U8 }),
	Three = latest({ id = t.U24, at = t.F32 }),
	Long = latest({ id = t.U32, z = t.U16 }),
	Near = latest({ id = t.Int(-100, 155), up = t.Bool, a = t.F32, z = t.Vector3() }),
	Far = latest({ id = t.Int(-70000, 70000), up = t.Bool }),
	Alone = latest({ id = t.U16 }),
	Real = latest({ id = t.F32, hp = t.U8 }),
	Name = latest({ id = t.Enum("a", "b", "c", "d", "e", "f", "g", "h"), hp = t.U8 }),
	Sound = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), { Delivery = "Unreliable" }),
	Single = Net.ToClient(t.Struct({ id = t.U16, hp = t.U8 }), { Delivery = "Latest" }),
}, { Audience = "Everyone" })

local function value(member: string, id: any, i: number): any
	if member == "Three" then
		return { id = id, at = i / 4 }
	elseif member == "Long" then
		return { id = id, z = i * 3 }
	elseif member == "Near" then
		return { id = id, up = i % 3 == 0, a = i, z = Vector3.new(i, -i, 0.5) }
	elseif member == "Far" then
		return { id = id, up = i % 2 == 0 }
	elseif member == "Alone" then
		return { id = id }
	end
	return { id = id, hp = (i * 7) % 256 }
end

local function show(v: any): string
	local parts = {}
	for key, x in v do
		table.insert(parts, `{key}={x}`)
	end
	table.sort(parts)
	return table.concat(parts, " ")
end

-- In Mode Off both players receive frames with two bytes before the payload and no tag.
-- The change callback edits the payload.
local function world()
	local sim = track.Loopback(Keys, { Mode = "Off", Players = 2 })
	local w = { Sim = sim, Heard = { {}, {} }, Payloads = {}, change = nil :: any }
	sim.Step(4)
	for i, p in sim.Players do
		for _, ms in Harness.Server(sim).Members do
			local name = string.match(ms.FullName, "^CrowdKeys%.(.+)$")
			if name ~= nil then
				sim.As(p)[name].On(function(v)
					table.insert(w.Heard[i], `{name} {show(v)}`)
				end)
			end
		end
	end
	local transport = Harness.Server(sim).Transport
	local fireAll = transport.FireAllClients
	transport.FireAllClients = function(lane, frame, ...)
		if lane == "V" then
			local raw = buffer.tostring(frame)
			local payload = string.sub(raw, 3)
			table.insert(w.Payloads, payload)
			if w.change ~= nil then
				frame = buffer.fromstring(string.sub(raw, 1, 2) .. w.change(payload))
			end
		end
		return fireAll(lane, frame, ...)
	end
	return w
end

-- Return the control type of each record in the payload.
local function kinds(payload: string): { number }
	local out, at = {}, 1
	while at <= #payload do
		local id, len = string.byte(payload, at, at + 1)
		at += 2
		if len >= 0x80 then
			len += (string.byte(payload, at) - 1) * 128
			at += 1
		end
		table.insert(out, if id == 0 then string.byte(payload, at) else -1)
		at += len // 2
	end
	return out
end

local function wireId(w: any, member: string): number
	for _, ms in Harness.Server(w.Sim).Members do
		if ms.FullName == `CrowdKeys.{member}` then
			return ms.GlobalS2C
		end
	end
	error(member)
end

local function run(from: number, n: number, step: number?): { number }
	local ids = {}
	for i = 1, n do
		ids[i] = from + (i - 1) * (step or 1)
	end
	return ids
end

describe("a list without its keys", function()
	it("has these bytes", function()
		local w = world()
		local list = {}
		for i, id in { 10, 11, 13, 14, 15, 16, 17, 18 } do
			list[i] = { id = id, hp = 100 + i }
		end
		w.Sim.Server.Short.FireAllEach(list)
		w.Sim.Step(2)
		local id = string.char(wireId(w, "Short"))
		expect(w.Payloads).toEqual({ `\0\32\20{id}\8\1\251\1\10\0efghijkl` })
		expect(#w.Heard[1]).toBe(8)
		expect(w.Heard[1][3]).toBe("Short hp=103 id=13")
	end)

	it("reaches every player whole and in order, whatever the key and where it lies", function()
		local w = world()
		-- Mode Off puts two bytes before the payload.
		local limit = Harness.Const.Wire.MaxDatagram - 2
		local cases: { { any } } = {
			{ "Short", run(0, 700, 9), BATCH }, -- full datagrams
			{ "Short", run(1, 900, 3), ROWS },
			{ "Byte", run(0, 8), ROWS },
			{ "Byte", run(0, 256), ROWS },
			{ "Byte", run(248, 8), ROWS },
			{ "Byte", run(3, 60, 3), ROWS },
			-- The bit mask would cost more than half as much as the keys.
			{ "Byte", run(3, 30, 5), BATCH },
			{ "Short", run(1, 700), ROWS },
			{ "Short", run(65535 - 7 * 7, 8, 7), ROWS },
			{ "Short", run(0, 8, 8), ROWS },
			{ "Short", run(0, 40, 9), BATCH },
			{ "Three", run(16777216 - 90, 90), ROWS },
			{ "Three", run(65530, 90, 2), ROWS },
			{ "Long", run(4294967296 - 300, 300), ROWS },
			{ "Long", run(2147483640, 40, 11), ROWS },
			{ "Near", run(-100, 256), ROWS },
			{ "Far", run(-20, 41), ROWS },
			{ "Far", run(69901, 100), ROWS },
			{ "Alone", run(500, 300), ROWS },
			{ "Real", run(1, 20), BATCH },
			{ "Name", { "a", "b", "c", "d", "e", "f", "g", "h" }, BATCH },
			{ "Short", { 1, 2, 3, 5, 4, 6, 7, 8, 9 }, BATCH },
		}
		for c, case in cases do
			local member, ids, kind = case[1], case[2], case[3]
			local list, want = {}, {}
			for i, id in ids do
				list[i] = value(member, id, i + c)
				want[i] = `{member} {show(list[i])}`
			end
			table.clear(w.Payloads)
			w.Sim.Server[member].FireAllEach(list)
			w.Sim.Step(3)
			expect(w.Heard).toEqual({ want, want })
			for _, payload in w.Payloads do
				for _, got in kinds(payload) do
					expect({ c, got }).toEqual({ c, kind })
				end
				expect(#payload <= limit).toBe(true)
			end
			w.Heard[1], w.Heard[2] = {}, {}
		end
	end)

	it("keeps its keys from list to list, and takes new ones", function()
		local w = world()
		local S = w.Sim.Server
		for step, ids in
			{ run(1, 20), run(1, 20), run(1, 30), run(1, 12), run(1, 20, 2), run(1, 20, 40), run(1, 20), run(5, 20) }
		do
			local want = {}
			local list = {}
			for i, id in ids do
				list[i] = value("Short", id, i * step)
				want[i] = `Short {show(list[i])}`
			end
			S.Short.FireAllEach(list)
			w.Sim.Step(2)
			expect(w.Heard).toEqual({ want, want })
			w.Heard[1], w.Heard[2] = {}, {}
		end
	end)

	it("may go on in a second list, and become slots after that", function()
		local w = world()
		local S = w.Sim.Server
		for _, case in
			{
				{ run(1, 10), run(11, 10), ROWS },
				{ run(1, 10), run(15, 10), ROWS },
				{ run(1, 10), run(900, 10), BATCH }, -- gap too large for ROWS
				{ run(1, 10, 90), run(1000, 10), BATCH },
			}
		do
			local want = {}
			for part = 1, 2 do
				local list = {}
				for i, id in case[part] do
					list[i] = value("Short", id, i + part)
					table.insert(want, `Short {show(list[i])}`)
				end
				S.Short.FireAllEach(list)
			end
			w.Sim.Step(2)
			expect(w.Heard).toEqual({ want, want })
			for _, payload in w.Payloads do
				for _, got in kinds(payload) do
					expect(got).toBe(case[3])
				end
			end
			table.clear(w.Payloads)
			w.Heard[1], w.Heard[2] = {}, {}
			-- A single send for a key already in the list replaces its row in place.
			S.Short.FireAllEach({
				table.unpack((function()
					local list = {}
					for i = 1, 10 do
						list[i] = { id = i, hp = i }
					end
					return list
				end)()),
			})
			S.Short.FireAll({ id = 4, hp = 99 })
			w.Sim.Step(2)
			local heard = w.Heard[1]
			expect({ #heard, heard[3], heard[4], heard[5] }).toEqual({
				10,
				"Short hp=3 id=3",
				"Short hp=99 id=4",
				"Short hp=5 id=5",
			})
			table.clear(w.Payloads)
			w.Heard[1], w.Heard[2] = {}, {}
		end
	end)

	it("is refused whole when anything in it is wrong", function()
		local w = world()
		local S = w.Sim.Server
		local list = {}
		for i, id in { 10, 11, 13, 14, 15, 16, 17, 18 } do
			list[i] = { id = id, hp = 100 + i }
		end
		-- Bytes 1 to 6 hold zero, length, type, member, count and gaps. The mask takes
		-- bytes 7 and 8, the first key 9 and 10 and the rows 11 to 18.
		local function with(at: number, ...: number): (string) -> string
			local new = string.char(...)
			return function(payload)
				return string.sub(payload, 1, at - 1) .. new .. string.sub(payload, at + #new)
			end
		end
		local bad: { [string]: (string) -> string } = {
			["no rows"] = with(5, 0),
			["no rows, and none there"] = function(payload)
				return "\0\16" .. string.sub(payload, 3, 4) .. "\0\0\0\10\0\0"
			end,
			["no rows, rightly long"] = function(payload)
				return "\0\12" .. string.sub(payload, 3, 4) .. "\0\0\10\0"
			end,
			["a row too few"] = with(5, 7),
			["a row too many"] = with(5, 9),
			["gaps not there"] = with(6, 0),
			["gaps for more bits"] = with(6, 200),
			["gaps that never end"] = with(6, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF),
			["first bit"] = with(7, 250),
			["first bit, with another for it"] = with(7, 254),
			["last bit"] = with(8, 0),
			["a bit behind the last"] = with(8, 3),
			["a bit too many"] = with(7, 255),
			["a bit too few"] = with(7, 243),
			["keys past the largest"] = with(9, 248, 255),
			["cut short"] = function(payload)
				return "\0\30" .. string.sub(payload, 3, -2)
			end,
			["a byte behind"] = function(payload)
				return "\0\34" .. string.sub(payload, 3) .. "x"
			end,
			["only its head"] = function(payload)
				return "\0\6" .. string.sub(payload, 3, 5)
			end,
			["an event without LatestKey"] = with(4, wireId(w, "Single")),
			["an Unreliable event"] = with(4, wireId(w, "Sound")),
			["a key that is no whole number"] = with(4, wireId(w, "Real")),
			["member 0"] = with(4, 0),
		}
		for name, change in bad do
			w.change = function(payload)
				-- Refusing the whole frame must also discard the valid
				-- record after the bad one.
				return change(payload) .. payload
			end
			S.Short.FireAllEach(list)
			w.Sim.Step(2)
			expect({ name, #w.Heard[1], #w.Heard[2] }).toEqual({ name, 0, 0 })
			w.change = nil
			S.Short.FireAllEach(list)
			w.Sim.Step(2)
			expect({ name, #w.Heard[1], #w.Heard[2] }).toEqual({ name, 8, 8 })
			w.Heard[1], w.Heard[2] = {}, {}
		end
		w.change = with(9, 247, 255) -- last key exactly 65,535
		S.Short.FireAllEach(list)
		w.Sim.Step(2)
		expect({ w.Heard[1][1], w.Heard[2][8] }).toEqual({ "Short hp=101 id=65527", "Short hp=108 id=65535" })
	end)

	it("does no harm with any of its bytes wrong", function()
		local w = world()
		local S = w.Sim.Server
		local x = 77
		local function rnd(n: number): number
			x = (x * 1103515245 + 12345) % 2147483648
			return x // 65536 % n + 1
		end
		for _ = 1, 150 do
			w.change = function(payload)
				local b = buffer.fromstring(payload)
				for _ = 1, rnd(3) do
					buffer.writeu8(b, rnd(buffer.len(b)) - 1, rnd(256) - 1)
				end
				return buffer.readstring(b, 0, if rnd(5) == 1 then rnd(buffer.len(b)) else buffer.len(b))
			end
			local list = {}
			for i = 1, 8 + rnd(12) do
				list[i] = { id = 2 * i + rnd(2), hp = i }
			end
			S.Short.FireAllEach(list)
			w.Sim.Step(1)
			w.change = nil
		end
		w.Sim.Step(3)
		w.Heard[1], w.Heard[2] = {}, {}
		local list, want = {}, {}
		for i = 1, 8 do
			list[i] = value("Short", 60000 + i, i)
			want[i] = `Short {show(list[i])}`
		end
		S.Short.FireAllEach(list)
		w.Sim.Step(2)
		expect(w.Heard).toEqual({ want, want })
	end)

	it("leaves out only the rows whose values are refused", function()
		local w = world()
		local list = {}
		for i = 1, 8 do
			list[i] = value("Near", i, i)
		end
		w.change = function(payload)
			-- Set the third row's a to NaN. After seven record bytes each row takes 17
			-- bytes for its header, a and z.
			local at = string.find(payload, string.pack("<f", 3), 1, true) :: number
			return string.sub(payload, 1, at - 1) .. "\0\0\192\127" .. string.sub(payload, at + 4)
		end
		w.Sim.Server.Near.FireAllEach(list)
		w.Sim.Step(2)
		local want = {}
		for i, v in list do
			if i ~= 3 then
				table.insert(want, `Near {show(v)}`)
			end
		end
		expect(w.Heard).toEqual({ want, want })
	end)
end)

describe("a game of lists without their keys", function()
	-- Keep the last value each player hears for each key.
	local function outcome(lines: { string }): { [string]: string }
		local last = {}
		for _, line in lines do
			local player, member = string.match(line, "^(P%d) (%a+) ")
			if player ~= nil and member ~= "Puff" and member ~= "Tick" and member ~= "Blast" and member ~= "Note" then
				local key = string.match(line, if member == "Pose" then " at=(%S+)" else " id=(%S+)")
				last[`{player} {member} {if member == "Whole" then "" else key}`] = line
			end
		end
		return last
	end

	-- Frame boundaries can differ, so compare each player's deliveries in order.
	local function sequences(lines: { string }): { [string]: { string } }
		local heard = {}
		for _, line in lines do
			local player = string.match(line, "^P%d ")
			if player ~= nil then
				heard[player] = heard[player] or {}
				table.insert(heard[player], line)
			end
		end
		return heard
	end

	for _, mode in Harness.Modes do
		it(`lets every player hear what single sends say, in that order, a sink sending too ({mode})`, function()
			local taken, warned = 0, 0
			for seed = 1, 6 do
				local singles, _, before = CrowdGame.Play(track, seed, mode, "roomy", false)
				track.Cleanup()
				local lines, rows, ran = CrowdGame.Play(track, seed, mode, "roomy", true)
				track.Cleanup()
				expect(sequences(lines)).toEqual(sequences(singles))
				expect(ran).toBe(before)
				taken += rows
				warned += ran
			end
			expect(taken > 1000).toBe(true)
			expect(warned > 5).toBe(true)
		end)

		it(`never sends a value twice or an old one late when seals raise ({mode})`, function()
			local taken, raised = 0, 0
			for seed = 1, 6 do
				local lines, rows, times = CrowdGame.Play(track, seed, mode, "throws", true)
				track.Cleanup()
				local newest, last = {}, {}
				for _, line in lines do
					local player, member, id, seq = string.match(line, "^(P%d) (%a%d?%a*) id=(%d+) .*seq=(%d+)")
					if player ~= nil then
						local who = `{player} {member}`
						-- Refresh can repeat a value. The Unreliable stream may also
						-- repeat one after an error.
						local key = `{who} {if member == "Whole" then 0 else id}`
						local least = (newest[key] or 0) + (if member == "Fresh" then 0 else 1)
						if tonumber(seq) < least and member ~= "Puff" then
							error(`{mode} {seed}: after {newest[key]} {line}`)
						end
						newest[key] = tonumber(seq)
						if string.find(line, "pos=0, 0, 0 ", 1, true) then -- final list
							last[who] = (last[who] or 0) + 1
						end
					end
				end
				-- If sealing a frame fails, a lone value for its key can be lost. Allow
				-- one such loss per error.
				for _, player in { "P1", "P2" } do
					for member, all in { Moved = 100, Fresh = 100, Puff = 100, Whole = 1 } do
						expect((last[`{player} {member}`] or 0) >= all - times).toBe(true)
					end
				end
				taken += rows
				raised += times
			end
			expect(taken > 1000).toBe(true)
			expect(raised > 5).toBe(true)
		end)

		it(
			`lets every key say what single sends say, never an old value, while reloads change options ({mode})`,
			function()
				-- Keys can change order and a refresh can supply a value missed during
				-- reload. Rows must leave no slot with stale Priority or Refresh.
				local taken = 0
				for seed = 1, 6 do
					local heard = {}
					for i = 1, 2 do
						local lines, rows = CrowdGame.Play(track, seed, mode, "options", i == 2)
						track.Cleanup()
						local byKey = {}
						for _, line in lines do
							local key, seq = string.match(line, "^(P%d %a+ id=%d+) .*seq=(%d+)")
							if key ~= nil then
								byKey[key] = byKey[key] or {}
								table.insert(byKey[key], tonumber(seq))
							end
						end
						heard[i] = byKey
						taken += rows
					end
					for key, want in heard[1] do
						local got, at = heard[2][key] or {}, 1
						for r, seq in got do
							if seq < (got[r - 1] or 0) and not string.find(key, "Puff", 1, true) then
								error(`{mode} {seed}: {key} {seq} after {got[r - 1]}`)
							end
							while want[at] == seq do -- repeated refreshes
								at += 1
							end
						end
						if want[at] ~= nil then
							error(`{mode} {seed}: {key} {want[at]} is missing`)
						end
					end
				end
				expect(taken > 500).toBe(true)
			end
		)

		it(`leaves every player with the values of single sends under a tight budget ({mode})`, function()
			local taken = 0
			for seed = 1, 6 do
				local singles = outcome((CrowdGame.Play(track, seed, mode, "calm", false)))
				track.Cleanup()
				local lines, rows = CrowdGame.Play(track, seed, mode, "calm", true)
				track.Cleanup()
				expect(outcome(lines)).toEqual(singles)
				taken += rows
			end
			expect(taken > 1000).toBe(true)
		end)
	end
end)
