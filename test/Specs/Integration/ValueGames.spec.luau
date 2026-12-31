--!nonstrict
-- Compare random value updates with a model of the guide. Each client's final value
-- must match GetFor. Observers run once per visible change, including a change of
-- source for a table value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Row = t.Struct({ kind = t.U16, count = t.F16, note = t.Optional(t.Struct({ text = t.String(20) })) })
local Quick = t.Struct({ kind = t.U16, count = t.U8, on = t.Bool })
local Bundle = Net.Define("ValueGames", {
	Num = Net.Value(t.U16),
	Rec = Net.Value(t.Struct({ a = t.U16, b = t.Optional(t.String(8)) })),
	Bag = Net.Value(t.Map(t.U16, Row, 64), { Delta = true }),
	Fast = Net.Value(t.Map(t.U16, Quick, 64), { Delta = true }),
	Names = Net.Value(t.Map(t.String(8), Quick, 64), { Delta = true }),
	List = Net.Value(t.Array(Quick, 64), { Delta = true }),
	Rows = Net.Value(t.Array(Row, 64), { Delta = true }),
	One = Net.Value(Row, { Delta = true }),
})
local SPEC = {
	Num = { kind = "prim" },
	Rec = { kind = "table" },
	Bag = { kind = "map", row = "Row", delta = true },
	Fast = { kind = "map", row = "Quick", delta = true },
	Names = { kind = "map", row = "Quick", delta = true, text = true },
	List = { kind = "list", row = "Quick", delta = true },
	Rows = { kind = "list", row = "Row", delta = true },
	One = { kind = "struct", row = "Row", delta = true },
}
local NAMES = { "Num", "Rec", "Bag", "Fast", "Names", "List", "Rows", "One" }
local SIZES = { 0, 1, 3, 12, 30 }

local track = Harness.Tracker()
afterEach(track.Cleanup)

local function deepEqual(a, b)
	if a == b then
		return true
	elseif type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function deep(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deep(x)
	end
	return out
end

local function show(v)
	if type(v) ~= "table" then
		return tostring(v)
	end
	local keys = {}
	for k in v do
		table.insert(keys, k)
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local parts = {}
	for _, k in keys do
		table.insert(parts, `{k}={show(v[k])}`)
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

local function play(seed: number, nPlayers: number, rounds: number, maxPlayers: number)
	local rng = Random.new(seed)
	local sim = track.Loopback(Bundle, { Players = nPlayers })
	local rt = Harness.Server(sim)
	local S = sim.Server
	local live = table.clone(sim.Players)
	local groups = { sim.ServerNet.Group("A"), sim.ServerNet.Group("B"), sim.ServerNet.Group("C") }
	local members = { [groups[1]] = {}, [groups[2]] = {}, [groups[3]] = {} }
	local model, calls, lastSeen = {}, {}, {}
	local tokens, stamp = 0, 0
	local dirty: { [string]: { [any]: boolean } } = {}
	local shared = {}
	local ops = {}
	local loose = 0
	for _, name in NAMES do
		model[name] = { everyone = deep(S[name].Get()), own = {}, group = {} }
		calls[name], lastSeen[name], dirty[name] = {}, {}, {}
	end

	local function pick(list)
		return list[rng:NextInteger(1, #list)]
	end
	local function chance(percent)
		return rng:NextInteger(1, 100) <= percent
	end
	local function note(text)
		table.insert(ops, text)
		if #ops > 40 then
			table.remove(ops, 1)
		end
	end
	local function fail(round, text)
		error(`seed {seed} round {round}: {text}\n  ops: {table.concat(ops, "\n       ")}`, 0)
	end
	local function id(player)
		return `p{player.UserId}`
	end

	local function watch(player)
		local face = sim.As(player)
		for _, name in NAMES do
			local list = {}
			calls[name][player] = list
			local started = false
			face[name].Observe(function(value, previous, changed)
				if started then
					table.insert(list, { value, previous, changed })
				end
			end)
			started = true
			lastSeen[name][player] = face[name].Get()
		end
	end
	for _, player in live do
		watch(player)
	end

	local function row(kind)
		if kind == "Row" then
			local text = if chance(50) then "a" else "b"
			return {
				kind = rng:NextInteger(0, 3),
				count = rng:NextInteger(0, 2),
				note = if chance(34) then { text = text } else nil,
			}
		end
		return { kind = rng:NextInteger(0, 3), count = rng:NextInteger(0, 2), on = chance(50) }
	end
	local function key(spec)
		local i = rng:NextInteger(1, 34)
		return if spec.text then `k{i}` else i
	end
	local function fresh(name)
		local spec = SPEC[name]
		if spec.kind == "prim" then
			return rng:NextInteger(0, 2)
		elseif spec.kind == "table" then
			return { a = rng:NextInteger(0, 2), b = if chance(50) then nil elseif chance(50) then "x" else "y" }
		elseif spec.kind == "struct" then
			return row(spec.row)
		end
		local out = {}
		for i = 1, pick(SIZES) do
			out[if spec.kind == "map" then key(spec) else i] = row(spec.row)
		end
		return out
	end
	-- Choose a row that differs from the previous one.
	local function other(kind, old)
		while true do
			local new = row(kind)
			if not deepEqual(new, old) then
				return new
			end
		end
	end
	local function changedCopy(name, base)
		local spec = SPEC[name]
		if spec.kind == "prim" or spec.kind == "table" or (spec.kind == "struct" and chance(50)) then
			return fresh(name)
		end
		local out = deep(base)
		if spec.kind == "struct" then
			out.kind = rng:NextInteger(0, 3)
			return out
		end
		for _ = 1, rng:NextInteger(1, 3) do
			if spec.kind == "map" then
				local k = key(spec)
				out[k] = if chance(70) then row(spec.row) else nil
			elseif chance(60) and #out > 0 then
				out[rng:NextInteger(1, #out)] = row(spec.row)
			elseif chance(50) and #out < 40 then
				table.insert(out, row(spec.row))
			elseif #out > 0 then
				table.remove(out)
			end
		end
		return out
	end
	local function patchOf(spec, base, mustChange)
		local changes, removed = {}, {}
		for _ = 1, rng:NextInteger(0, 3) do
			local k = key(spec)
			if chance(65) then
				changes[k] = if chance(20) and base[k] ~= nil then deep(base[k]) else row(spec.row)
			else
				table.insert(removed, k)
			end
		end
		if mustChange then
			local k = key(spec)
			changes[k] = other(spec.row, base[k])
		end
		return changes, if #removed == 0 and chance(50) then nil else removed
	end
	local function applied(base, changes, removed)
		local out = deep(base)
		for _, k in removed or {} do
			out[k] = nil
		end
		for k, v in changes do
			out[k] = deep(v)
		end
		return out
	end

	local function source(name, player)
		local m = model[name]
		local own = m.own[player]
		if own ~= nil then
			return own.token, own.value
		end
		local best = nil
		for group, entry in m.group do
			if members[group][player] and (best == nil or entry.stamp > best.stamp) then
				best = entry
			end
		end
		if best ~= nil then
			return best.token, best.value
		end
		return "E", m.everyone
	end
	local function token()
		tokens += 1
		return tokens
	end
	local function stamped(entry)
		stamp += 1
		entry.stamp = stamp
		return entry
	end
	local function soil(name, player)
		dirty[name][player] = true
	end
	local function soilGroup(name, group)
		for player in members[group] do
			if model[name].own[player] == nil then
				soil(name, player)
			end
		end
	end
	local function label(group)
		return if group == groups[1] then "A" elseif group == groups[2] then "B" else "C"
	end

	local function set(name, value)
		local m = model[name]
		note(`{name}.Set({show(value)})`)
		if not deepEqual(m.everyone, value) then
			for _, player in live do
				if source(name, player) == "E" then
					soil(name, player)
				end
			end
		end
		m.everyone = deep(value)
		S[name].Set(value)
	end
	local function setFor(name, player, value)
		local m = model[name]
		note(`{name}.SetFor({id(player)}, {show(value)})`)
		local own = m.own[player]
		if own == nil then
			m.own[player] = { token = token(), value = deep(value) }
			soil(name, player)
		else
			if not deepEqual(own.value, value) then
				soil(name, player)
			end
			own.value = deep(value)
		end
		S[name].SetFor(player, value)
	end
	local function setForGroup(name, group, value)
		local m = model[name]
		note(`{name}.SetForGroup({label(group)}, {show(value)})`)
		local entry = m.group[group]
		if entry == nil then
			m.group[group] = stamped({ token = token(), value = deep(value) })
			soilGroup(name, group)
		elseif deepEqual(entry.value, value) then
			-- An equal group value changes the source only for members seeing another
			-- group's value.
			for player in members[group] do
				if m.own[player] == nil and source(name, player) ~= entry.token then
					soil(name, player)
				end
			end
			stamped(entry)
		else
			entry.value = deep(value)
			stamped(entry)
			soilGroup(name, group)
		end
		S[name].SetForGroup(group, value)
	end
	local function clearFor(name, player)
		note(`{name}.ClearFor({id(player)})`)
		if model[name].own[player] ~= nil then
			model[name].own[player] = nil
			soil(name, player)
		end
		S[name].ClearFor(player)
	end
	local function clearForGroup(name, group)
		note(`{name}.ClearForGroup({label(group)})`)
		if model[name].group[group] ~= nil then
			soilGroup(name, group)
			model[name].group[group] = nil
		end
		S[name].ClearForGroup(group)
	end
	local function move(group, player)
		local joins = not members[group][player]
		note(`{label(group)}:{if joins then "Add" else "Remove"}({id(player)})`)
		for _, name in NAMES do
			if model[name].group[group] ~= nil and model[name].own[player] == nil then
				soil(name, player)
			end
		end
		members[group][player] = if joins then true else nil
		if joins then
			group:Add(player)
		else
			group:Remove(player)
		end
	end

	local function act()
		local name = pick(NAMES)
		local spec, m = SPEC[name], model[name]
		local player, group = pick(live), pick(groups)
		local what = rng:NextInteger(1, 20)
		local map = spec.kind == "map"
		if what == 1 then
			set(name, if chance(50) then fresh(name) else changedCopy(name, m.everyone))
		elseif what == 2 then
			set(name, if chance(50) then deep(m.everyone) else S[name].Get())
		elseif what == 3 then
			local _, value = source(name, player)
			setFor(name, player, if chance(25) then fresh(name) else changedCopy(name, value))
		elseif what == 4 then
			local _, value = source(name, player)
			setFor(name, player, deep(value))
		elseif what == 5 then
			local entry = m.group[group]
			local base = if entry ~= nil then entry.value else m.everyone
			setForGroup(name, group, if chance(25) then fresh(name) else changedCopy(name, base))
		elseif what == 6 then
			local entry = m.group[group]
			setForGroup(name, group, deep(if entry ~= nil then entry.value else m.everyone))
		elseif what == 7 then
			clearFor(name, player)
		elseif what == 8 then
			clearForGroup(name, group)
		elseif what == 9 or what == 10 then
			move(group, player)
		elseif what == 11 and spec.delta and spec.kind ~= "struct" and not shared[name] then
			-- Edit the game's map in place before setting it again.
			local held = S[name].Get()
			if not table.isfrozen(held) then
				local new = changedCopy(name, held)
				table.clear(held)
				for k, v in new do
					held[k] = v
				end
				set(name, held)
			end
		elseif what == 12 and spec.delta then
			-- Give two sources the same table.
			shared[name] = true
			setFor(name, player, S[name].Get())
		elseif what <= 14 and map then
			local changes, removed = patchOf(spec, m.everyone, false)
			note(`{name}.Patch({show(changes)}, {show(removed)})`)
			if next(changes) ~= nil or (removed ~= nil and #removed > 0) then
				m.everyone = applied(m.everyone, changes, removed)
			end
			S[name].Patch(changes, removed)
		elseif what <= 17 and map then
			local _, value = source(name, player)
			local changes, removed = patchOf(spec, value, false)
			note(`{name}.PatchFor({id(player)}, {show(changes)}, {show(removed)})`)
			if next(changes) ~= nil or (removed ~= nil and #removed > 0) then
				local own = m.own[player]
				if own == nil then
					m.own[player] = { token = token(), value = applied(value, changes, removed) }
				else
					own.value = applied(own.value, changes, removed)
				end
			end
			S[name].PatchFor(player, changes, removed)
		elseif what <= 19 and map then
			-- Force a real change because the image determines whether an empty patch
			-- counts as the last write. The model cannot assume either order.
			local entry = m.group[group]
			local changes, removed = patchOf(spec, if entry ~= nil then entry.value else m.everyone, true)
			note(`{name}.PatchForGroup({label(group)}, {show(changes)}, {show(removed)})`)
			if entry == nil then
				m.group[group] = stamped({ token = token(), value = applied(m.everyone, changes, removed) })
			else
				entry.value = applied(entry.value, changes, removed)
				stamped(entry)
			end
			S[name].PatchForGroup(group, changes, removed)
		else
			set(name, changedCopy(name, m.everyone))
		end
	end

	local function agrees()
		for _, player in live do
			for _, name in NAMES do
				local _, want = source(name, player)
				if not deepEqual(sim.As(player)[name].Get(), want) then
					return false
				end
			end
		end
		return true
	end

	sim.Step(6)
	for round = 1, rounds do
		if chance(6) and #live < maxPlayers then
			local player = sim.AddPlayer()
			table.insert(live, player)
			note(`{id(player)} joins`)
			sim.Step(6)
			watch(player)
		elseif chance(4) and #live > 2 then
			local player = table.remove(live, rng:NextInteger(1, #live))
			note(`{id(player)} leaves`)
			for _, name in NAMES do
				model[name].own[player] = nil
				calls[name][player], lastSeen[name][player] = nil, nil
			end
			for _, group in groups do
				members[group][player] = nil
			end
			sim.RemovePlayer(player)
			sim.Step(6)
		end
		local start = {}
		for _, name in NAMES do
			table.clear(dirty[name])
			start[name] = {}
			for _, player in live do
				start[name][player] = source(name, player)
				if #calls[name][player] > 0 then
					fail(round, `{name} {id(player)}: an observer ran between rounds`)
				end
			end
		end
		note(`-- round {round}`)
		local unsure = {}
		local storm = chance(15)
		for _ = 1, rng:NextInteger(1, if storm then 12 else 6) do
			if chance(4) then
				local player = pick(live)
				unsure[player] = true
				note(`{id(player)} has no room`)
				local session, now = Harness.Session(sim, player), rt.Clock.Now()
				session.Bucket.Tokens, session.Bucket.Last = -10000, now
				session.Reserve.Tokens, session.Reserve.Last = 0, now + 1
			elseif chance(3) then
				local player = pick(live)
				unsure[player] = true
				note(`{id(player)} is asked for a new session`)
				local Server = require(ReplicatedStorage.Packages.Signet.Session.Server)
				Server.Rehello(rt, Harness.Session(sim, player), 1)
			end
			act()
			if storm and chance(40) then
				note("step")
				sim.Step(1)
			end
		end
		sim.Step(6)
		local waited = 0
		while not agrees() and waited < 900 do
			sim.Step(10)
			waited += 10
		end
		sim.Step(4)
		for _, player in live do
			if #sim.Violations(player) > 0 then
				fail(round, `{id(player)} has violations`)
			end
			for _, name in NAMES do
				local spec = SPEC[name]
				local tokenNow, want = source(name, player)
				local got, server = sim.As(player)[name].Get(), S[name].GetFor(player)
				if not deepEqual(server, want) then
					fail(round, `{name} {id(player)}: GetFor is {show(server)}, the guide says {show(want)}`)
				elseif not deepEqual(got, want) then
					fail(round, `{name} {id(player)}: the client holds {show(got)}, GetFor says {show(want)}`)
				end
				local list = calls[name][player]
				local before = lastSeen[name][player]
				local last = before
				for _, call in list do
					local value, previous, changed = call[1], call[2], call[3]
					if not rawequal(previous, last) then
						fail(round, `{name} {id(player)}: an observer's previous is not the value before`)
					end
					if changed ~= nil then
						local named = {}
						for _, k in changed do
							named[k] = true
							if deepEqual(previous[k], value[k]) then
								loose += 1
							end
						end
						for _, map in { previous, value } do
							for k in map do
								if not named[k] and not deepEqual(previous[k], value[k]) then
									fail(round, `{name} {id(player)}: key {k} changed and the observer was not told`)
								end
							end
						end
					end
					last = value
				end
				if not rawequal(last, got) then
					fail(round, `{name} {id(player)}: the last observer call did not carry the value the client holds`)
				end
				if not storm and not unsure[player] and waited == 0 then
					local differs = not deepEqual(before, want)
					local expected
					if spec.kind == "prim" then
						expected = differs
					elseif spec.delta then
						expected = differs or tokenNow ~= start[name][player]
					else
						expected = dirty[name][player] == true
						if differs and not expected then
							fail(round, `{name} {id(player)}: the model of this test is wrong`)
						end
					end
					if #list ~= (if expected then 1 else 0) then
						fail(
							round,
							`{name} {id(player)}: {#list} observer calls, expected {if expected then 1 else 0}`
								.. ` (before {show(before)}, now {show(want)})`
						)
					end
				end
				lastSeen[name][player] = got
				table.clear(list)
			end
		end
	end
	return loose
end

describe("values through random games", function()
	for seed = 1, 12 do
		it(`agree with the guide: four to six players, seed {seed}`, function()
			play(seed, 4, 90, 6)
		end)
	end
	for seed = 101, 101 do
		it(`agree with the guide: forty players, seed {seed}`, function()
			play(seed, 40, 30, 44)
		end)
	end
end)

describe("a group's first override of a Delta map", function()
	local function rows(n)
		local map = {}
		for i = 1, n do
			map[i] = { kind = i, count = 1, on = false }
		end
		return map
	end
	local function noRoom(sim, player)
		local session, now = Harness.Session(sim, player), Harness.Server(sim).Clock.Now()
		session.Bucket.Tokens, session.Reserve.Tokens = -60000, 0
		session.Bucket.Last, session.Reserve.Last = now + 1, now + 1
	end

	-- The group starts from the shared map patched in the same frame. One member still
	-- holds the earlier map and a later joiner has the patch. Both are close enough for
	-- a delta from their own version.
	for _, late in { "joins before the other has room", "joins when the other has room" } do
		it(`goes to each member as the difference from what that member holds: one {late}`, function()
			local sim = track.Loopback(Bundle, { Players = 3 })
			local a, b = sim.Players[1], sim.Players[2]
			local fast = sim.Server.Fast
			local stats = Harness.Server(sim).Values.ByName["ValueGames.Fast"].Stats
			local red = sim.ServerNet.Group("Red")
			red:Add(a)
			fast.Set(rows(40))
			sim.Step(5)
			noRoom(sim, a)
			fast.Patch({ [1] = { kind = 500, count = 2, on = true } })
			fast.PatchForGroup(red, { [2] = { kind = 600, count = 2, on = true } })
			sim.Step(2)
			expect(sim.As(a).Fast.Get()[1].kind).toBe(1) -- still on the earlier version
			expect(sim.As(b).Fast.Get()[1].kind).toBe(500)
			local before = stats.BytesOut
			if late == "joins before the other has room" then
				red:Add(b)
				sim.Step(2)
				expect(sim.As(b).Fast.Get()[2].kind).toBe(600)
				expect(sim.As(a).Fast.Get()[1].kind).toBe(1)
				sim.Step(300)
			else
				local waited = 0
				while Harness.Session(sim, a).Bucket.Tokens < 0 and waited < 400 do
					sim.Step(1)
					waited += 1
				end
				red:Add(b)
				sim.Step(300)
			end
			expect(stats.BytesOut - before < 40).toBe(true) -- two deltas without a whole map
			for _, player in sim.Players do
				expect(sim.As(player).Fast.Get()).toEqual(fast.GetFor(player))
				expect(#sim.Violations(player)).toBe(0)
			end
			expect(sim.As(a).Fast.Get()[1].kind).toBe(500)
			expect(sim.As(a).Fast.Get()[2].kind).toBe(600)
			expect(sim.As(b).Fast.Get()[2].kind).toBe(600)
			expect(sim.As(sim.Players[3]).Fast.Get()[2].kind).toBe(2)
		end)
	end

	it("is quiet too for the first Patch after a Set that changed most of a map, when it changes nothing", function()
		local sim = track.Loopback(Bundle, { Players = 1 })
		local fast = sim.Server.Fast
		fast.Set(rows(40))
		sim.Step(5)
		local other = rows(40)
		for i = 1, 40 do
			other[i].kind = 1000 + i
		end
		fast.Set(other)
		sim.Step(5)
		local calls = 0
		sim.As(sim.Players[1]).Fast.Observe(function()
			calls += 1
		end)
		calls = 0
		fast.Patch({ [3] = { kind = 1003, count = 1, on = false } })
		sim.Step(5)
		expect(calls).toBe(0) -- full comparison finds no change
	end)
end)
