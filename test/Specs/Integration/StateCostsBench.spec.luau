--!nonstrict
-- Comparable StateCosts timings require real swaps on a 10,000-entry map, one visit
-- among 50 players and the same history for each crowd at default limits.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local it, expect = Jest.it, Jest.expect

local study = require(script.Parent["StateCosts.bench"])

local function caseNamed(part: string): any
	for _, c in study.Cases do
		if string.find(c.Name, part, 1, true) then
			return c
		end
	end
	error(`no case {part}`)
end

-- After warm-ups of different sizes, record the removals, insertions, map size and
-- positions for each timed Patch. An optional long sample runs last.
local function schedule(warmups: number, long: number?): { string }
	local case = caseNamed("+1rm/1ins")
	local st = study.Setup(require, "interp")
	local k = st.K10kMut()
	local log = {}
	st.Measure = function(count, _, run, between)
		for i = 1, count do
			run(i)
			local img = k.Ms.Value._Main.Img
			local rm, ins = img.Rm :: { number }, img.Ins :: { number }
			table.insert(log, `{#rm} {#ins} {img.N} {rm[1]} {ins[1]}`)
			between()
		end
		return 0
	end
	for w = 1, warmups do
		case.Run(st, 3 + w)
	end
	table.clear(log)
	for _ = 1, 3 do
		case.Run(st, 5)
	end
	if long then
		case.Run(st, long)
	end
	k.Sim.Destroy()
	return log
end

it("swaps one key for a new one per Patch from the same map in every sample, whatever ran before", function()
	-- Go beyond 400 insertions to catch reuse of a key that is already in the map.
	local one = schedule(1, 405)
	expect(#one).toBe(420)
	local swaps = 0
	for _, entry in one do
		if string.match(entry, "^1 1 10000 %d+ %d+$") then
			swaps += 1
		end
	end
	expect(swaps).toBe(420)
	local two = schedule(2)
	expect(two).toEqual(table.move(one, 1, 15, 1, {}))
	expect(two[1]).toBe(two[6])
end)

it("the 1-of-50 flush visits the dirtied session alone, and each timed flush does the same work", function()
	local Budget = require(RS.Packages.Signet.Sched.Budget)
	local st = study.Setup(require, "interp")
	local k = st.K2000P50One()
	local last = nil
	for player in k.Srt.Sessions do
		last = player
	end
	expect(k.P1).toBe(last)
	local room, frameRoom, calls = Budget.Room, Budget.FrameRoom, 0
	Budget.Room = function(...)
		calls += 1
		return room(...)
	end
	Budget.FrameRoom = function(...)
		calls += 1
		return frameRoom(...)
	end
	local log = {}
	st.Measure = function(count, _, run, between)
		for i = 1, count do
			calls = 0
			local frames = k.Srt.Stats.Lanes.R.FramesOut
			run(i)
			table.insert(log, `{calls} {k.Srt.Stats.Lanes.R.FramesOut - frames}`)
			between()
		end
		return 0
	end
	local case = caseNamed("1-of-50")
	case.Run(st, 3)
	case.Run(st, 5)
	Budget.Room, Budget.FrameRoom = room, frameRoom
	k.Sim.Destroy()
	expect(#log).toBe(8)
	for i = 2, #log do
		expect(log[i]).toBe(log[1])
	end
	expect(log[1]).toBe("1 1") -- one session assembles a frame and one patch leaves
end)

it("starts every shipped-crowd sample from the same crowd, buckets and clock", function()
	local st = study.Setup(require, "interp")
	local build, current = st.C500Ship, nil
	st.C500Ship = function()
		current = build()
		return current
	end
	local case = caseNamed("shipped")
	local function sample(n: number): { string }
		local log = {}
		st.Measure = function(count, _, run, between)
			local lane = current.Srt.Stats.Lanes.V
			for i = 1, count do
				local bytes, frames = lane.BytesOut, lane.FramesOut
				run(i)
				table.insert(log, `{lane.BytesOut - bytes}/{lane.FramesOut - frames}`)
				between()
			end
			return 0
		end
		case.Run(st, n)
		return log
	end
	local first = sample(16)
	sample(100)
	local again = sample(16)
	current.Sim.Destroy()
	expect(string.match(first[1], "^[1-9]%d*/[1-9]%d*$")).never.toBeNil()
	expect(again).toEqual(first)
end)
