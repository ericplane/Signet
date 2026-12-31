--!strict
-- Times a MicroProfiler label pair before and after creating distinct labels to measure
-- the effect of label count.

local CallProbe = require(script.Parent:WaitForChild("CallProbe"))

local LabelProbe = {}

LabelProbe.BLOCK = 100
LabelProbe.REPEATS = 200
LabelProbe.FIXED = "Bench/LabelProbe"

LabelProbe.METHOD = "at the end of a regular run, after every pair: Clock = os.clock() twice around one call of an "
	.. "empty Luau function (every series holds that call); Fixed = the same with the call running "
	.. "debug.profilebegin of one label made before and debug.profileend; New = the same around a "
	.. "label never made before (Made of them, each block's mean); FixedAfter = Fixed again after them; "
	.. "microseconds (N, mean, nearest-rank median and p90), one block per frame"

-- Time n calls in microseconds and yield a frame between groups of BLOCK calls.
local function timed(n: number, body: (i: number) -> ()): { number }
	local us = table.create(n)
	local clock = os.clock
	for i = 1, n do
		local t0 = clock()
		body(i)
		us[i] = (clock() - t0) * 1e6
		if i % LabelProbe.BLOCK == 0 and i < n then
			task.wait()
		end
	end
	return us
end

local function fixed()
	debug.profilebegin(LabelProbe.FIXED)
	debug.profileend()
end

--- Create made labels over a few frames. The prefix keeps names distinct across realms.
function LabelProbe.Run(made: number, prefix: string?): { [string]: any }
	local base = `{LabelProbe.FIXED}/{prefix or "x"}/`
	-- Create the fixed label before timing it.
	fixed()
	local clock = timed(LabelProbe.REPEATS, function() end)
	task.wait()
	local before = timed(LabelProbe.REPEATS, fixed)
	task.wait()
	local names = table.create(made)
	for i = 1, made do
		names[i] = base .. i
	end
	local new = timed(made, function(i: number)
		debug.profilebegin(names[i])
		debug.profileend()
	end)
	task.wait()
	local after = timed(LabelProbe.REPEATS, fixed)
	local blocks = {}
	for b = 1, math.ceil(made / LabelProbe.BLOCK) do
		local sum, n = 0, 0
		for i = (b - 1) * LabelProbe.BLOCK + 1, math.min(made, b * LabelProbe.BLOCK) do
			sum += new[i]
			n += 1
		end
		blocks[b] = math.round(sum / n * 1000) / 1000
	end
	return {
		Made = made,
		Block = LabelProbe.BLOCK,
		Clock = CallProbe.Summary(clock),
		Fixed = CallProbe.Summary(before),
		New = CallProbe.Summary(new),
		NewBlocks = blocks,
		FixedAfter = CallProbe.Summary(after),
	}
end

--- Format one realm's readings for Output.
function LabelProbe.Line(v: any): string
	if type(v) ~= "table" or type(v.Fixed) ~= "table" then
		return "no record"
	end
	local function med(s: any): string
		return if type(s) == "table" and s.P50Us ~= nil then `{s.P50Us}` else "?"
	end
	local blocks = if type(v.NewBlocks) == "table" then v.NewBlocks else {}
	return `os.clock around an empty call median {med(v.Clock)} us; one label median {med(v.Fixed)} us before and `
		.. `{med(v.FixedAfter)} after {v.Made} new labels; a new label median {med(v.New)} us (first block mean `
		.. `{blocks[1] or "?"}, last {blocks[#blocks] or "?"})`
end

--- Allow clients one frame per block plus a few extra frames.
function LabelProbe.ClientBound(made: number): number
	return 10 + (made + 3 * LabelProbe.REPEATS) / LabelProbe.BLOCK
end

return LabelProbe
