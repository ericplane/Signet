-- Checks that phase epochs depend on the round and scenario, independently of library
-- order.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local function load(path: string, required: any): any
	-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_order.luau
	local env = setmetatable({
		script = { Parent = { Parent = {} } },
		require = function()
			return required
		end,
	}, { __index = _G })
	return luau.load(fs.readFile(path), { debugName = path, environment = env :: any })()
end
local Payloads = load("bench/src/Shared/Payloads.luau", {})
local Scenarios = load("bench/src/Shared/Scenarios.luau", load("bench/src/Config.luau", nil))

local tests = 0
local function is(got: any, want: any, what: string)
	tests += 1
	if got ~= want then
		error(`{what}: expected {tostring(want)}, got {tostring(got)}`, 2)
	end
end

-- Keep each scenario's index in Scenarios.List. Security has no epochs.
local cells = {}
for index, s in Scenarios.List do
	if not s.Attack then
		table.insert(cells, index)
	end
end
is(#cells >= 13, true, "the regular scenarios")
local ROUNDS, ATTEMPTS = 4, 4

-- Both epochs must fit one byte and warmup must never use a measured value.
local measured = {}
for _, s in cells do
	for round = 1, ROUNDS do
		for attempt = 1, ATTEMPTS do
			local warm, epoch = Payloads.Epochs(s, round, attempt)
			is(epoch >= 1 and epoch <= 63, true, `S{s} round {round} attempt {attempt}: the measured epoch {epoch}`)
			is(warm, epoch + 64, `S{s} round {round} attempt {attempt}: the warm-up's`)
			measured[epoch] = true
		end
	end
end
for warm = 65, 127 do
	is(measured[warm], nil, `{warm}: a warm-up value only`)
end

local function after(prev: { number }, s: number, round: number, attempt: number, what: string)
	local _, last = Payloads.Epochs(prev[1], prev[2], prev[3])
	local warm, epoch = Payloads.Epochs(s, round, attempt, last)
	local warm0, epoch0 = Payloads.Epochs(s, round, attempt)
	is(epoch ~= last, true, `{what}: differs from the pair before ({last})`)
	is(`{warm} {epoch}`, `{warm0} {epoch0}`, `{what}: the cell's own values, whatever ran before`)
end
for _, s in cells do
	for round = 1, ROUNDS do
		for attempt = 1, ATTEMPTS do
			local prev = { s, round, attempt }
			if attempt < ATTEMPTS then
				after(prev, s, round, attempt + 1, `S{s} round {round}: attempt {attempt + 1} after {attempt}`)
			end
			for _, s2 in cells do
				if s2 ~= s then
					after(prev, s2, round, 1, `S{s2} after S{s} attempt {attempt}, round {round}`)
				end
				after(prev, s2, round + 1, 1, `round {round + 1}'s S{s2} after round {round}'s S{s} attempt {attempt}`)
			end
		end
	end
end

for _, s in cells do
	for round = 1, ROUNDS do
		local _, first = Payloads.Epochs(s, round, 1)
		local _, second = Payloads.Epochs(s, round, 1, first)
		local _, third = Payloads.Epochs(s, round, 1, second)
		is(second ~= first, true, `S{s} round {round}: the next entry's pair differs`)
		is(third, first, `S{s} round {round}: the one after takes the cell's own again`)
		local _, retried = Payloads.Epochs(s, round, 2)
		local _, next = Payloads.Epochs(s, round, 1, retried)
		is(next, first, `S{s} round {round}: after a retry, the cell's own`)
	end
end

print(`test_epochs: {tests} checks passed`)
