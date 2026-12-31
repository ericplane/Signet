--!nonstrict
-- Run random games against test/Specs/Integration/GameModel with `lune run
-- lune/play-games -- --games=500 --seed=1`. Select one with --only=<seed>. Use --shrink
-- to turn each property's first failure into a smaller test. Use --counts for
-- frequencies and --pairs for events that never occurred together.
local arguments = require("./lib/Args")()
local makeHost = require("./test-host")

local process = require("@lune/process")

local options = { games = "200", seed = "1", tries = "400" }
local known =
	{ games = true, seed = true, tries = true, only = true, show = true, counts = true, pairs = true, shrink = true }
for _, argument in arguments do
	local key, value = string.match(argument, "^%-%-(%w+)=?(.*)$")
	assert(key and known[key], `unknown argument {argument}`)
	options[key] = if value == "" then "true" else value
end

for _, key in { "games", "tries", "seed", "only" } do
	if options[key] ~= nil then
		local n = tonumber(options[key])
		assert(n and n % 1 == 0 and math.abs(n) < 2 ^ 53, `--{key} needs an integer`)
		assert(key ~= "games" or n > 0, "--games needs a positive count")
		assert(key ~= "tries" or n >= 0, "--tries cannot be negative")
	end
end

local ok, err = xpcall(function()
	local host = makeHost()
	local Games = host.Require(host.TestRoot.Specs.Integration.Games)

	local first = tonumber(options.only or options.seed)
	local count = if options.only then 1 else tonumber(options.games)
	local counts, broken, shown = {}, {}, {}
	-- Count games containing each event and each pair of events.
	local games, met = {}, {}
	local began = os.clock()
	for seed = first, first + count - 1 do
		local game = Games.Make(seed)
		local result = Games.Play(game)
		for what, n in result.Counts do
			counts[what] = (counts[what] or 0) + n
		end
		if options.pairs then
			local had = { [`Mode {game.Config.Profile.Mode}`] = 1 }
			for what in game.Config.Server do
				had[`Server.{what}`] = if what ~= "Limits" then 1 else nil
			end
			for what in game.Config.Server.Limits do
				had[`Limits.{what}`] = 1
			end
			for what in result.Counts do
				had[what] = 1
			end
			for a in had do
				games[a] = (games[a] or 0) + 1
				for b in had do
					if a < b then
						met[`{a} + {b}`] = (met[`{a} + {b}`] or 0) + 1
					end
				end
			end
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
			if
				options.shrink
				and not shown[one.Promise]
				and (options.shrink == "true" or string.find(one.Promise, options.shrink, 1, true))
			then
				shown[one.Promise] = true
				local small, why = Games.Shrink(game, one.Promise, tonumber(options.tries))
				print(`shrunk: {if why then why.Detail else "did not fail again"}\n{Games.Show(small)}`)
			end
		end
		if options.show then
			print(Games.Show(game))
		end
	end

	local function sorted(map)
		local out = {}
		for what, n in map do
			table.insert(out, { what, n })
		end
		table.sort(out, function(a, b)
			return a[1] < b[1]
		end)
		return out
	end
	if options.counts then
		for _, row in sorted(counts) do
			print(string.format("%8d  %s", row[2], row[1]))
		end
	end
	if options.pairs then
		local never = {}
		for a, n in games do
			for b, m in games do
				local expected = n * m / count
				if a < b and met[`{a} + {b}`] == nil then
					table.insert(never, { `{a} ({n}) + {b} ({m})`, expected })
				end
			end
		end
		table.sort(never, function(x, y)
			return x[2] > y[2]
		end)
		print(`{#never} pairs never met; those one would expect to:`)
		for i = 1, math.min(#never, 40) do
			print(string.format("%8.1f  %s", never[i][2], never[i][1]))
		end
		for _, row in sorted(games) do
			if row[2] < count / 50 then
				print(`rare: {row[1]}, in {row[2]} games`)
			end
		end
	end
	print(`{count} games in {string.format("%.1f", os.clock() - began)} s`)
	for _, row in sorted(broken) do
		print(string.format("%6d games broke: %s", row[2], row[1]))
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
