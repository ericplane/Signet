--!nonstrict
-- Checks payload contents outside timing windows. Epochs 251 through 253 identify the
-- preflight messages on both peers.
local Payloads = require(script.Parent.Payloads)
local StateSync = require(script.Parent.StateSync)

local Validation = { Count = 3, First = 251 }

local function distance(want, got, angle)
	if got ~= got or math.abs(got) == math.huge then
		return math.huge
	end
	return if angle then math.abs((want - got + math.pi) % (2 * math.pi) - math.pi) else math.abs(want - got)
end

local function needsPool(kind)
	return kind == "Targets" or kind == "Hit"
end

--- Look up the S10 targets when the caller omits the pool.
function Validation.Fixture(kind, sequence, config, pool)
	local rng = Random.new(config.Seed + sequence)
	if needsPool(kind) and pool == nil then
		pool = Payloads.TargetPool(config.TargetCount, 10)
	end
	if kind == "Entities" then
		local world = Payloads.NewWorld(config.Seed + sequence, config.EntityCount)
		Payloads.Step(world, 1 / 60)
		return Payloads.Entities(world, sequence)
	elseif kind == "Bools" then
		return Payloads.Bools(rng, config.BoolCount, sequence)
	elseif kind == "Mixed" then
		local value = Payloads.Mixed(rng, sequence)
		value.title = if sequence == 252 then nil else "validation"
		-- Fixture 252 includes characters outside every packed text alphabet in player
		-- input.
		local typed = sequence == 252
		value.guild = if sequence == 251
			then nil
			else {
				name = if typed then "S\u{FC}d, No. 1" else "guild",
				rank = 3,
				motto = if typed then "d\u{E9}j\u{E0} vu?" else nil,
			}
		value.lastMessage = if sequence == 253
			then nil
			elseif typed then "complete payload check: \u{E7}a va, 100%!"
			else "complete payload check"
		return value
	elseif kind == "Small" then
		return Payloads.F32(sequence / 7 - 80)
	elseif kind == "Inventory" then
		return Payloads.Inventory(rng, config.InventoryItems, sequence)
	elseif kind == "Upload" then
		return Payloads.Inventory(rng, config.UploadItems, sequence)
	elseif kind == "Targets" then
		return Payloads.Targets(pool, rng, config.TargetCount, sequence, sequence)
	elseif kind == "Hit" then
		local target, pos, normal, weapon = Payloads.Hit(pool, rng, sequence)
		return { target = target, pos = pos, normal = normal, weapon = weapon }
	elseif kind == "Many" then
		local list = table.create(config.ManyEvents)
		for index = 1, config.ManyEvents do
			list[index] = { index = index, a = sequence, b = Payloads.F32(index / 4 + sequence / 8 - 100) }
		end
		return list
	elseif kind == "Crowd" then
		return StateSync.CrowdFixture(sequence)
	elseif kind == "Records" then
		return (StateSync.RecordsFixture(sequence))
	end
	return sequence
end

--- Return seconds between fixtures at the scenario rate. Nil means two Heartbeats.
function Validation.Interval(kind, config): number?
	local rate = if kind == "Inventory" then config.InventoryRate elseif kind == "Upload" then config.UploadRate else nil
	if type(rate) == "number" and rate > 0 then
		return 1 / rate
	end
	return nil
end

--- Allow a deferred flush before the next Latest fixture. Wait two Heartbeats after the
--- final fixture of every kind.
function Validation.Pace(kind, sequence, config)
	local interval = Validation.Interval(kind, config)
	if interval and sequence < Validation.First + Validation.Count - 1 then
		task.wait(interval)
		return
	end
	local heartbeat = game:GetService("RunService").Heartbeat
	heartbeat:Wait()
	heartbeat:Wait()
end

--- Estimate seconds from the first send through the last wait at 60 Hz. The server
--- waits for the slower side before draining.
function Validation.Span(kind, config): number
	if not kind then
		return 0
	end
	local interval = Validation.Interval(kind, config)
	local last = 2 / 60
	if interval then
		return (Validation.Count - 1) * interval + last
	end
	local perFixture = 2 / 60
	if kind == "Many" then
		local perFrame = math.max(1, math.ceil(config.ManyEvents * config.ManyRate / 60))
		perFixture += (math.ceil(config.ManyEvents / perFrame) - 1) / 60
	end
	return Validation.Count * perFixture
end

function Validation.Send(kind, api, sequence, config, pool)
	local value = Validation.Fixture(kind, sequence, config, pool)
	if kind == "Small" then
		api.SendSmall(sequence, value)
	elseif kind == "Hit" then
		api.SendHit(value.target, value.pos, value.normal, value.weapon)
	elseif kind == "Records" then
		local _, fields = StateSync.RecordsFixture(sequence)
		api.SendRecords(value, fields)
	elseif kind == "Many" then
		-- Pace these sends at ManyEvents times ManyRate per second to avoid an
		-- artificial burst.
		local send = api.SendMany
		local perFrame = math.max(1, math.ceil(config.ManyEvents * config.ManyRate / 60))
		local heartbeat = game:GetService("RunService").Heartbeat
		for i, entry in value do
			send(entry.index, entry.a, entry.b)
			if i % perFrame == 0 and i < #value then
				heartbeat:Wait()
			end
		end
	else
		api["Send" .. kind](value)
	end
end

local function compare(want, got, path)
	if typeof(want) ~= typeof(got) then
		return path .. " type"
	end
	if typeof(want) == "Vector3" then
		local angle = string.sub(path, -4) == ".rot"
		local tolerance = if angle then 0.002 else 0.0001
		if
			distance(want.X, got.X, angle) > tolerance
			or distance(want.Y, got.Y, angle) > tolerance
			or distance(want.Z, got.Z, angle) > tolerance
		then
			return path .. " value"
		end
	elseif type(want) == "table" then
		for key, value in want do
			local mismatch = compare(value, got[key], path .. "." .. tostring(key))
			if mismatch then
				return mismatch
			end
		end
		for key in got do
			if want[key] == nil then
				return path .. "." .. tostring(key) .. " unexpected"
			end
		end
	elseif want ~= got then
		if string.sub(path, -4) == ".yaw" and type(want) == "number" and type(got) == "number" then
			return if distance(want, got, true) > 0.002 then path .. " value" else nil
		end
		-- Compare Instances by identity so the exact part or player must arrive.
		return path .. " value"
	end
	return nil
end
Validation.Compare = compare

local function keyed(kind)
	return kind == "Many" or kind == "Crowd" or kind == "Records"
end

local function key(kind, index, sequence)
	if keyed(kind) then
		return index * 256 + sequence
	end
	return sequence
end

function Validation.New(kind, config)
	local expected = {}
	local count = Validation.Count
	if kind then
		local pool = if needsPool(kind) then Payloads.TargetPool(config.TargetCount, 10) else nil
		for sequence = Validation.First, Validation.First + Validation.Count - 1 do
			local fixture = Validation.Fixture(kind, sequence, config, pool)
			if kind == "Many" then
				for _, entry in fixture do
					expected[key(kind, entry.index, sequence)] = entry
				end
			elseif kind == "Crowd" or kind == "Records" then
				for _, entry in fixture do
					expected[key(kind, entry.id, sequence)] = entry
				end
			else
				expected[sequence] = fixture
			end
		end
		if kind == "Many" then
			count = Validation.Count * config.ManyEvents
		elseif kind == "Crowd" or kind == "Records" then
			count = Validation.Count * StateSync.FIXTURE_COUNT
		end
	end
	return {
		Kind = kind,
		Count = count,
		Expected = expected,
		Seen = {},
		Last = {},
		Received = 0,
		Duplicate = 0,
		OutOfOrder = 0,
		Corrupt = 0,
	}
end

--- Compare the received table or collect positional arguments into one. Hit uses
--- target, pos, normal and weapon. Many uses index, a and b.
function Validation.Record(state, kind, value, code)
	if not state or state.Kind ~= kind then
		return false
	end
	local sequence = code
	local stream = 0 -- ordering is checked per stream: per event for Many
	if kind == "Entities" then
		sequence = type(value) == "table" and type(value[1]) == "table" and value[1].id
	elseif kind == "Bools" then
		sequence = type(value) == "table" and Payloads.BoolsEpoch(value)
	elseif kind == "Mixed" then
		sequence = type(value) == "table" and value.level
	elseif kind == "Inventory" or kind == "Upload" then
		sequence = type(value) == "table" and value.rev
	elseif kind == "Targets" then
		sequence = type(value) == "table" and type(value[1]) == "table" and value[1].hp
	elseif kind == "Hit" then
		sequence = type(value) == "table" and value.weapon
	elseif kind == "Many" then
		sequence = type(value) == "table" and value.a
		stream = type(value) == "table" and value.index or 0
	elseif kind == "Crowd" then
		sequence = type(value) == "table" and value.seq
		stream = type(value) == "table" and value.id or 0
	elseif kind == "Records" then
		sequence = type(value) == "table" and value.count
		stream = type(value) == "table" and value.id or 0
	end
	state.Received += 1
	local k = if type(sequence) == "number" and type(stream) == "number" then key(kind, stream, sequence) else nil
	local expected = if k ~= nil then state.Expected[k] else nil
	local mismatch = if expected ~= nil then compare(expected, value, kind) else "unexpected sequence"
	if mismatch then
		state.Corrupt += 1
		state.Failure = state.Failure or mismatch
	end
	if expected ~= nil then
		local last = state.Last[stream] or 0
		if state.Seen[k] then
			state.Duplicate += 1
		elseif sequence < last then
			state.OutOfOrder += 1
		end
		state.Seen[k] = true
		state.Last[stream] = math.max(last, sequence)
	end
	return true
end

function Validation.Finish(state)
	if not state or not state.Kind then
		return { Ok = true, Skipped = true }
	end
	local unique = 0
	for _ in state.Seen do
		unique += 1
	end
	local ok = unique == state.Count and state.Corrupt == 0 and state.Duplicate == 0 and state.OutOfOrder == 0
	if state.Kind == "Records" then
		ok = unique == state.Count and state.Corrupt == 0 and state.OutOfOrder == 0
	elseif state.Kind == "Crowd" then
		ok = unique >= 1 and state.Corrupt == 0
	end
	return {
		Ok = ok,
		Received = state.Received,
		Unique = unique,
		Missing = state.Count - unique,
		Corrupt = state.Corrupt,
		Duplicate = state.Duplicate,
		OutOfOrder = state.OutOfOrder,
		Failure = state.Failure,
	}
end

return Validation
