--!strict
-- Run `lune run lune/check-snippets` to check published examples against their
-- fixtures.
local fs = require("@lune/fs")
local process = require("@lune/process")

type Binding = { Doc: string, Marker: string, In: { string } }

local QUICK_DEFINE = "-- ReplicatedStorage/Shared/Net/Game.luau"
local QUICK_SERVER = "-- ServerScriptService/Game.server.luau"
local QUICK_CLIENT = "-- StarterPlayerScripts/Game.client.luau"

local BINDINGS: { Binding } = {}
for _, page in { "README.md", "docs/guide/getting-started.md" } do
	table.insert(BINDINGS, {
		Doc = page,
		Marker = QUICK_DEFINE,
		In = { "test/TypeFixtures/Shared/Net/Game.luau" },
	})
	table.insert(BINDINGS, {
		Doc = page,
		Marker = QUICK_SERVER,
		In = { "test/TypeFixtures/Server/Game.server.luau" },
	})
	table.insert(BINDINGS, {
		Doc = page,
		Marker = QUICK_CLIENT,
		In = { "test/TypeFixtures/Client/Game.client.luau" },
	})
end

local SCRIBE = "docs/guide/recipes/scribe-transport.md"
local CASES = "docs/guide/recipes/common-cases.md"
local GAMES = "test/TypeFixtures/Snippets/Games.luau"
local TESTING = "docs/guide/testing.md"
local CALLS = "docs/guide/calls.md"
local CONCEPTS = "docs/guide/concepts.md"
local GUARDS = "docs/guide/guards.md"
local SECURITY = "docs/guide/security.md"
local DIAGNOSTICS = "docs/guide/diagnostics.md"
local REMOTES = "docs/guide/migration/remote-events.md"
for _, binding in
	{
		{
			Doc = SCRIBE,
			Marker = "-- ReplicatedStorage/Shared/Net/ScribeTransport.luau",
			In = {
				"test/TypeFixtures/Shared/Net/ScribeTransport.luau",
				"test/Specs/Integration/Docs/ScribeTransport.luau",
			},
		},
		{
			Doc = SCRIBE,
			Marker = "-- ReplicatedStorage/Shared/ScribeOverSignet.luau",
			In = { "test/TypeFixtures/Shared/ScribeOverSignet.luau" },
		},
		{
			Doc = CASES,
			Marker = "local function updateTop()",
			In = { GAMES, "test/Specs/Integration/Docs/Games.luau" },
		},
		{ Doc = CASES, Marker = 'Net.Define("Round"', In = { "test/TypeFixtures/Shared/Net/Round.luau" } },
		{ Doc = CASES, Marker = "net.State.Set(", In = { GAMES, "test/Specs/Integration/Docs/Games.luau" } },
		{ Doc = CASES, Marker = "client.State.Get()", In = { GAMES } },
		{ Doc = CASES, Marker = 'Net.Define("Bow"', In = { "test/TypeFixtures/Shared/Net/Bow.luau" } },
		{ Doc = CASES, Marker = "net.Shoot.Guard(", In = { GAMES, "test/Specs/Integration/Docs/Games.luau" } },
		{ Doc = CASES, Marker = "local Item = t.Wrap(", In = { "test/TypeFixtures/Shared/Net/Dungeon.luau" } },
		{
			Doc = CASES,
			Marker = "local Rgb565 = t.Custom(",
			In = { "test/TypeFixtures/Shared/Net/Dungeon.luau", "test/Specs/Integration/Docs/Dungeon.luau" },
		},
		{ Doc = CASES, Marker = "net.Moved.FireAllEach(", In = { "test/TypeFixtures/Snippets/Recipes.luau" } },
		{
			Doc = CASES,
			Marker = "net.Moved.On(",
			In = { "test/TypeFixtures/Snippets/Enemies.luau", "test/Specs/Integration/Docs/Enemies.luau" },
		},
		{
			Doc = TESTING,
			Marker = "-- ServerScriptService/ShopLogic.luau",
			In = { "test/TypeFixtures/Shared/ShopLogic.luau", "test/Specs/Integration/Docs/ShopLogic.luau" },
		},
		{
			Doc = TESTING,
			Marker = "-- ShopLogic.spec.luau",
			In = { "test/TypeFixtures/Snippets/Testing.luau", "test/Specs/Integration/Docs.spec.luau" },
		},
		{ Doc = TESTING, Marker = "-- Combat.spec.luau", In = { "test/TypeFixtures/Snippets/Testing.luau" } },
		{
			Doc = TESTING,
			Marker = "local Shop = require(ReplicatedStorage.Shared.Net.Shop)",
			In = { "test/TypeFixtures/Snippets/Testing.luau", "test/Specs/Integration/Docs.spec.luau" },
		},
		{
			Doc = TESTING,
			Marker = "-- Shop.spec.luau: every request the schema allows",
			In = { "test/TypeFixtures/Snippets/Testing.luau", "test/Specs/Integration/Docs.spec.luau" },
		},
		{
			Doc = TESTING,
			Marker = "-- Shop.spec.luau: Buy against duplication",
			In = { "test/TypeFixtures/Snippets/Testing.luau", "test/Specs/Testkit/FuzzRaceDocs.spec.luau" },
		},
		{ Doc = TESTING, Marker = "-- ShopButton.story.luau", In = { "test/TypeFixtures/Snippets/Story.luau" } },
		{
			Doc = CALLS,
			Marker = "-- ReplicatedStorage/Shared/Net/Shop.luau",
			In = { "test/TypeFixtures/Shared/Net/Shop.luau", "test/Specs/Integration/Docs/Shop.luau" },
		},
		{ Doc = CALLS, Marker = "-- Charge and grant in ONE", In = { "test/TypeFixtures/Snippets/Calls.luau" } },
		{
			Doc = CALLS,
			Marker = "local key = call.Key",
			In = { "test/TypeFixtures/Snippets/Calls.luau", "test/Specs/Integration/Docs/Purchase.luau" },
		},
		{ Doc = CALLS, Marker = "shop.Buy.Invoke(", In = { "test/TypeFixtures/Snippets/Calls.luau" } },
		{
			Doc = CALLS,
			Marker = "-- ReplicatedStorage/Shared/Net/Market.luau",
			In = { "test/TypeFixtures/Shared/Net/Market.luau" },
		},
		{ Doc = CALLS, Marker = "market.Sell.Invoke(", In = { "test/TypeFixtures/Snippets/Calls.luau" } },
		{ Doc = CALLS, Marker = "market.Sell.Handle(", In = { "test/TypeFixtures/Snippets/Calls.luau" } },
		{
			Doc = CALLS,
			Marker = "local function asPromise(",
			In = { "test/Specs/Integration/CallPromise.spec.luau" },
		},
		{ Doc = CONCEPTS, Marker = "combat.Hit.On(", In = { "test/TypeFixtures/Snippets/Concepts.luau" } },
		{ Doc = CONCEPTS, Marker = "combat.Hit.Guard(", In = { "test/TypeFixtures/Snippets/Concepts.luau" } },
		{
			Doc = GUARDS,
			Marker = "-- ReplicatedStorage/Shared/Net/Arena.luau",
			In = { "test/TypeFixtures/Shared/Net/Arena.luau" },
		},
		{
			Doc = GUARDS,
			Marker = "-- ReplicatedStorage/Shared/Net/Realm.luau",
			In = { "test/TypeFixtures/Shared/Net/Realm.luau" },
		},
		{
			Doc = SECURITY,
			Marker = "-- ReplicatedStorage/Shared/Net/Admin.luau",
			In = { "test/TypeFixtures/Shared/Net/Admin.luau", "test/Specs/Integration/Docs/Admin.luau" },
		},
		{
			Doc = SECURITY,
			Marker = "-- ServerScriptService/Decoys.server.luau",
			In = { "test/TypeFixtures/Snippets/Decoys.luau" },
		},
		{ Doc = SECURITY, Marker = "-- Studio, while playing", In = { "test/TypeFixtures/Snippets/Audit.luau" } },
		{
			Doc = SECURITY,
			Marker = "-- ReplicatedStorage/Shared/Net/Loot.luau",
			In = { "test/TypeFixtures/Shared/Net/Loot.luau" },
		},
		{ Doc = SECURITY, Marker = "Net.Server.Issue(player,", In = { "test/TypeFixtures/Snippets/Tickets.luau" } },
		{
			Doc = DIAGNOSTICS,
			Marker = "-- ReplicatedStorage/Shared/Net/Support.luau",
			In = { "test/TypeFixtures/Shared/Net/Support.luau" },
		},
		{ Doc = DIAGNOSTICS, Marker = "support.Why.Handle(", In = { "test/TypeFixtures/Snippets/Diagnostics.luau" } },
		{ Doc = DIAGNOSTICS, Marker = "support.Why.Try(", In = { "test/TypeFixtures/Snippets/Diagnostics.luau" } },
		{
			Doc = REMOTES,
			Marker = "-- ReplicatedStorage/Shared/Net/Store.luau",
			In = { "test/TypeFixtures/Shared/Net/Store.luau" },
		},
		{ Doc = REMOTES, Marker = "store.BuyItem.On(", In = { "test/TypeFixtures/Snippets/RemoteEvents.luau" } },
		{ Doc = REMOTES, Marker = "store.BuyItem.Fire(", In = { "test/TypeFixtures/Snippets/RemoteEvents.luau" } },
	} :: { Binding }
do
	table.insert(BINDINGS, binding)
end

-- Every server example in docs/guide/guards.md lives in one fixture.
for _, marker in
	{
		"-- ServerScriptService/ArenaGuards.server.luau",
		"violation.Reason)",
		'return false, "stunned"\n\tend\n\treturn true\nend)',
		"Slack = 0.2",
		"local attack:",
		"Guards.Rate(5, 10)",
		"Burst = 60",
		"local turret = turrets[player]",
		"local vehicle = vehicles[player]",
		"Guards.Teleported(player, start.Position)",
		"Guards.LineOfSight(",
		"Guards.HitAt(",
		"place.block.Size.Y",
		"local onSale:",
		"PRICES[item] ~= nil",
		"buy.Matches(",
		"-- blocks on a plot",
		"return plots[player]",
		"Guards.Unique(",
		"progress[player]",
		'"NotStunned"',
		"Guards.Any(",
		"Guards.Not(",
		"local move = Guards.For(",
		"Guards.Configure(",
		"local SPELLS:",
		'"Haste"',
		"Guards.ForgetAll(",
		"throwing.Distance(",
		"local inReach =",
		"return player.Character end",
		"local function canAct(",
		'"InsidePlot"',
		"local moveSpeed =",
	}
do
	table.insert(BINDINGS, { Doc = GUARDS, Marker = marker, In = { "test/TypeFixtures/Snippets/Guards.luau" } })
end
table.insert(BINDINGS, {
	Doc = GUARDS,
	Marker = "-- StarterPlayerScripts/Shoot.client.luau",
	In = { "test/TypeFixtures/Client/Shoot.client.luau" },
})

-- Removes comments and whitespace but preserves string literals byte for byte.
local function normalise(source: string): string
	local out: { string } = {}
	local i, n = 1, #source
	while i <= n do
		local c = string.sub(source, i, i)
		if c == "-" and string.sub(source, i + 1, i + 1) == "-" then
			local level = string.match(source, "^%-%-%[(=*)%[", i)
			if level ~= nil then
				local close = "]" .. level .. "]"
				local stop = string.find(source, close, i, true)
				i = if stop then stop + #close else n + 1
			else
				local stop = string.find(source, "\n", i, true)
				i = if stop then stop + 1 else n + 1
			end
		elseif c == '"' or c == "'" or c == "`" then
			local j = i + 1
			while j <= n do
				local d = string.sub(source, j, j)
				if d == "\\" then
					j += 2
				elseif d == c or d == "\n" then
					break
				else
					j += 1
				end
			end
			table.insert(out, string.sub(source, i, j))
			i = j + 1
		elseif c == "[" and string.match(source, "^%[=*%[", i) ~= nil then
			local level = string.match(source, "^%[(=*)%[", i) :: string
			local close = "]" .. level .. "]"
			local stop = string.find(source, close, i + 2 + #level, true)
			local last = if stop then stop + #close - 1 else n
			table.insert(out, string.sub(source, i, last))
			i = last + 1
		elseif string.match(c, "%s") ~= nil then
			i += 1
		else
			table.insert(out, c)
			i += 1
		end
	end
	local code = table.concat(out)
	code = string.gsub(code, ",([%)%}])", "%1")
	return code
end

local cache: { [string]: string } = {}
local function read(path: string): string?
	if cache[path] == nil then
		if not fs.isFile(path) then
			return nil
		end
		cache[path] = string.gsub(fs.readFile(path), "\r\n", "\n")
	end
	return cache[path]
end

-- Returns the Markdown file's Lua code blocks in order.
local function luaBlocks(text: string): { string }
	local blocks: { string } = {}
	local current: { string }? = nil
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		if current == nil then
			if string.match(line, "^```lua%s*$") then
				current = {}
			end
		elseif string.match(line, "^```%s*$") then
			table.insert(blocks, table.concat(current, "\n"))
			current = nil
		else
			table.insert(current, line)
		end
	end
	return blocks
end

local problems: { string } = {}
local checked = 0
for _, binding in BINDINGS do
	local text = read(binding.Doc)
	if text == nil then
		table.insert(problems, `{binding.Doc}: missing`)
		continue
	end
	local found: { string } = {}
	for _, block in luaBlocks(text) do
		if string.find(block, binding.Marker, 1, true) ~= nil then
			table.insert(found, block)
		end
	end
	if #found ~= 1 then
		table.insert(
			problems,
			`{binding.Doc}: {#found} lua blocks contain "{binding.Marker}" (expected exactly 1); update lune/check-snippets.luau`
		)
		continue
	end
	local code = normalise(found[1])
	for _, path in binding.In do
		checked += 1
		local source = read(path)
		if source == nil then
			table.insert(problems, `{path}: missing (it should contain the "{binding.Marker}" block of {binding.Doc})`)
		elseif string.find(normalise(source), code, 1, true) == nil then
			table.insert(problems, `{path} no longer contains the "{binding.Marker}" block of {binding.Doc}`)
		end
	end
end

if #problems > 0 then
	for _, problem in problems do
		print("  " .. problem)
	end
	print(`check-snippets: {#problems} of {checked} binding(s) failed`)
	process.exit(1)
end
print(`check-snippets: {checked} binding(s) of {#BINDINGS} docs blocks hold`)
