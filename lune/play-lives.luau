--!nonstrict
-- Run random lives from test/Specs/Integration/Lives with
-- `lune run lune/play-lives -- --games=500 --seed=1`. Select one with --only=<seed>.
-- Use --rounds=8 to repeat each on one server and check what remains. Use --shrink to
-- minimise each property's first failure and --counts for frequencies.
local arguments = require("./lib/Args")()
local makeHost = require("./test-host")

local process = require("@lune/process")

local options = { games = "200", seed = "1" }
for _, argument in arguments do
	local key, value = string.match(argument, "^%-%-(%w+)=?(.*)$")
	assert(key, `unknown argument {argument}`)
	options[key] = if value == "" then "true" else value
end

local ok, err = xpcall(function()
	local host = makeHost()
	local Lives = host.Require(host.TestRoot.Specs.Integration.Lives)
	local first = tonumber(options.only or options.seed)
	local count = if options.only then 1 else tonumber(options.games)
	local counts, broken = {}, {}
	local began = os.clock()
	for seed = first, first + count - 1 do
		local game = Lives.Make(seed)
		game.Rounds = tonumber(options.rounds) or game.Rounds
		local result = Lives.Play(game)
		for what, n in result.Counts do
			counts[what] = (counts[what] or 0) + n
		end
		local seen = {}
		for _, one in result.Broken do
			if seen[one.Promise] then
				continue
			end
			seen[one.Promise] = true
			broken[one.Promise] = (broken[one.Promise] or 0) + 1
			if broken[one.Promise] <= 3 or options.only then
				print(`seed {seed}: {one.Promise}: {one.Detail} (at {string.format("%.2f", one.At)} s)`)
			end
			if options.shrink and broken[one.Promise] == 1 then
				local small = Lives.Shrink(game, one.Promise)
				print(`shrunk ({small.Mode}, line {small.Line}, {small.Frames} frames, {small.Rounds} rounds):`)
				for _, op in small.Ops do
					print(`\tAt {op.At} {op.Do} P {op.P} D {op.D} N {op.N} B {op.B}`)
				end
			end
		end
	end
	if options.counts then
		for what, n in counts do
			print(string.format("%8d  %s", n, what))
		end
	end
	print(`{count} lives in {string.format("%.1f", os.clock() - began)} s`)
	for promise, n in broken do
		print(string.format("%6d broke: %s", n, promise))
	end
	return next(broken) == nil
end, function(e)
	return `{e}\n{debug.traceback()}`
end)
if not ok then
	print(err)
end
-- The host loop would keep the process alive.
process.exit(if ok and err then 0 else 1)
