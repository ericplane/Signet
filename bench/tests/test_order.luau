-- Checks reliable remote delivery order against recorded sequences of arrivals.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_validation.luau
local env = setmetatable({}, { __index = _G })
local RemoteOrder = luau.load(fs.readFile("bench/src/Shared/RemoteOrder.luau"), {
	debugName = "RemoteOrder",
	environment = env :: any,
})()

local tests = 0
local function is(got: any, want: any, what: string)
	tests += 1
	if got ~= want then
		error(`{what}: expected {tostring(want)}, got {tostring(got)}`, 2)
	end
end

-- Ordered arrivals finish on the last message without counting a violation.
do
	local log = RemoteOrder.NewLog(3)
	local done = {}
	for n = 1, 3 do
		table.insert(done, RemoteOrder.Arrive(log, "A", n))
		table.insert(done, RemoteOrder.Arrive(log, "B", n))
	end
	is(
		table.concat({ tostring(done[1]), tostring(done[5]), tostring(done[6]) }, " "),
		"false false true",
		"done at the last"
	)
	local report = RemoteOrder.Report(log)
	is(report.Arrived, 6, "arrived")
	is(report.OutOfOrder, 0, "in order")
	is(report.First, nil, "no first")
	is(RemoteOrder.Text(report), "3 pairs arrived in fire order", "the line")
end

-- Each remote preserves its own ordering, but their interleaving differs from send
-- order.
do
	local log = RemoteOrder.NewLog(2)
	RemoteOrder.Arrive(log, "A", 1)
	RemoteOrder.Arrive(log, "A", 2)
	RemoteOrder.Arrive(log, "B", 1)
	is(RemoteOrder.Arrive(log, "B", 2), true, "all four arrived")
	local report = RemoteOrder.Report(log)
	is(report.OutOfOrder, 3, "A2 early, B1 late, B2 after a gap")
	is(report.First, "A2 arrived where B1 was due", "the first one")
	is(RemoteOrder.Text(report), "3 of 4 arrivals out of fire order (first: A2 arrived where B1 was due)", "the line")
end

do
	local log = RemoteOrder.NewLog(1)
	RemoteOrder.Arrive(log, "B", 1)
	RemoteOrder.Arrive(log, "A", 1)
	is(RemoteOrder.Report(log).OutOfOrder, 2, "both out of place")
	is(RemoteOrder.Report(log).First, "B1 arrived where A1 was due", "B first")
end

do
	local log = RemoteOrder.NewLog(5)
	RemoteOrder.Arrive(log, "A", 1)
	is(RemoteOrder.Text(RemoteOrder.Report(log)), "1 of 10 arrived in time", "short")
	is(RemoteOrder.Text(nil), "no reply", "none")
	is(RemoteOrder.Text(false), "no reply", "none recorded")
end

-- Send A then B to each player with continuous numbering across frame quotas.
do
	local fired, frames = {}, 0
	local function remote(name: string)
		return {
			FireClient = function(_self, player, n)
				table.insert(fired, `{name}{n}>{player}`)
			end,
		}
	end
	local pairs = RemoteOrder.PER_FRAME + 2
	RemoteOrder.Send(remote("A") :: any, remote("B") :: any, { "p", "q" } :: any, pairs, function()
		frames += 1
	end)
	is(#fired, 4 * pairs, "two remotes, two players")
	is(table.concat(fired, " ", 1, 8), "A1>p B1>p A1>q B1>q A2>p B2>p A2>q B2>q", "A then B, a player at a time")
	is(fired[#fired], `B{pairs}>q`, "the last pair")
	is(frames, 2, "a frame for the first 50 and one for the rest")
end

print(`test_order: {tests} checks passed`)
