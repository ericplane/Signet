-- Check the four S5 adapters with restricted text alphabets. Only eligible fields
-- should use them and the notes must say which. Every generated name, title and
-- language code must fit.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local host = require("../../lune/test-host")({ RequireJest = false })

local loaded = {}
local function load(name)
	if name == "Types" or name == "StateSync" then
		return {}
	end
	if loaded[name] == nil then
		local names = { "Types", "StateSync", "Payloads", "Validate", "Validation" }
		local parent = {}
		for _, sibling in names do
			parent[sibling] = sibling
		end
		-- selene: allow(global_usage) -- standalone benchmark-module loader, mirroring the Lune host
		local env = setmetatable({
			script = { Parent = parent },
			require = load,
			Random = host.Globals.Random,
		}, { __index = _G })
		loaded[name] = luau.load(fs.readFile(`bench/src/Shared/{name}.luau`), { debugName = name, environment = env })()
	end
	return loaded[name]
end

local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local KNOWN = { name = LETTERS .. "0123456789_", title = LETTERS .. " ", language = LETTERS .. "-" }
local CAPS = { name = 32, title = 32, language = 16 }

-- Index declarations by field path such as guild.name. Map each struct's opening line
-- to its path.
local function fields(source: string, roots: { [string]: string }): { [string]: string }
	local out, open = {}, {}
	for line in string.gmatch(source, "[^\r\n]+") do
		local text = string.match(line, "^%s*(.*)$") :: string
		if #open == 0 then
			table.insert(open, roots[text])
		elseif string.sub(text, 1, 1) == "}" then
			table.remove(open)
		else
			local field, declared = string.match(text, "^(%w+)%s*[:=]%s*(.-),?$")
			assert(field and declared, text)
			if string.sub(declared, -1) == "{" then
				table.insert(open, `{open[#open]}{field}.`)
			else
				out[open[#open] .. field] = declared
			end
		end
	end
	return out
end

local TYPED = { "guild.name", "guild.motto", "lastMessage" }
local checks = 0
-- Every packed declaration must fall within the selected paths. Plain fields have a
-- limit of n bytes.
local function schema(
	paths: { string },
	roots,
	mark: string,
	packed: { [string]: string },
	plain: (number) -> string,
	optional
)
	local want = {
		name = plain(32),
		title = optional(plain(32)),
		["guild.name"] = plain(32),
		["guild.motto"] = optional(plain(64)),
		["settings.language"] = optional(plain(16)),
		lastMessage = optional(plain(128)),
	}
	local marked = 0
	for path, declared in packed do
		assert(want[path] and not table.find(TYPED, path), `{paths[1]}: {path} is not a text of known characters`)
		want[path] = declared
		marked += 1
	end
	local got = fields(fs.readFile(paths[1]), roots)
	for path, declared in want do
		assert(got[path] == declared, `{paths[1]}: {path} is {got[path]}, not {declared}`)
		checks += 1
	end
	for _, path in paths do
		marked -= select(2, string.gsub(fs.readFile(path), mark, ""))
	end
	assert(marked == 0, `{paths[1]}: {-marked} packed texts outside the message`)
end

schema(
	{ "bench/src/Adapters/Signet.luau" },
	{ ["local Mixed = t.Struct({"] = "" },
	"String%(%d+, ",
	{ name = "t.String(32, packed)", title = "t.Optional(t.String(32, packed))" },
	function(max)
		return `t.String({max})`
	end,
	function(declared)
		return `t.Optional({declared})`
	end
)
schema({ "bench/src/Adapters/Lync.luau" }, { ["local Mixed = Lync.struct({"] = "" }, "alphabet%(", {
	name = 'Lync.str.alphabet(LETTERS .. "0123456789_", 0, 32)',
	title = 'Lync.optional(Lync.str.alphabet(LETTERS .. " ", 0, 32))',
	["settings.language"] = 'Lync.optional(Lync.str.alphabet(LETTERS .. "-", 0, 16))',
}, function(max)
	return `Lync.str(0, {max})`
end, function(declared)
	return `Lync.optional({declared})`
end)
schema(
	{ "bench/idl/Courier/Bench.courier", "bench/idl/Courier/Many.courier", "bench/idl/Courier/Work.courier" },
	{ ["struct Mixed {"] = "", ["struct Guild {"] = "guild.", ["struct Settings {"] = "settings." },
	"ascii%(",
	{ name = "ascii(..32)", title = "ascii(..32)?" },
	function(max)
		return `string(..{max}) @utf8`
	end,
	function(declared)
		return (string.gsub(declared, "%)", ")?"))
	end
)
schema(
	{ "bench/idl/BenchBlox.blink", "bench/idl/BenchBloxMany.blink", "bench/idl/BenchBloxState.blink" },
	{ ["struct Mixed {"] = "" },
	"alphabet%(",
	{ name = `alphabet("{KNOWN.name}", 0, 32)`, title = `alphabet("{KNOWN.title}", 0, 32)?` },
	function(max)
		return `string(..{max})`
	end,
	function(declared)
		return `{declared}?`
	end
)

for name, words in
	{
		Signet = "name and title as t.String(n, { Compact = true }), six bits a character",
		Lync = "name, title and language as str.alphabet, six bits a character",
		Courier = "name and title as ascii, seven bits a character",
		BlinkBlox = "name and title as alphabet, six bits a character",
	}
do
	local source = fs.readFile(`bench/src/Adapters/{name}.luau`)
	for _, text in
		{ `local TEXT_NOTE = "Packed texts: {words}`, "MixedStrings = TEXT_NOTE", "MixedBroadcast60 = TEXT_NOTE" }
	do
		assert(string.find(source, text, 1, true), `{name}: {text}`)
		checks += 1
	end
end
assert(string.find(fs.readFile("bench/src/Adapters/Lync.luau"), `local LETTERS = "{LETTERS}"`, 1, true), "LETTERS")

-- The security suite deliberately supplies an invalid value for the field named wrong.
local texts = 0
local function check(value, what: string, wrong: string?)
	local settings = if wrong == "settings" then {} else value.settings
	for field, text in { name = value.name, title = value.title, language = settings.language } do
		if field ~= wrong then
			assert(type(text) == "string" and #text <= CAPS[field], `{what}: {field} is {text}`)
			for i = 1, #text do
				local char = string.sub(text, i, i)
				assert(string.find(KNOWN[field], char, 1, true), `{what}: {field} "{text}" holds "{char}"`)
			end
			texts += 1
		end
	end
end

local Payloads, Validation, Attack = load("Payloads"), load("Validation"), load("Attack")
local config = { Seed = 20261228 }
local rng = host.Globals.Random.new(config.Seed)
for i = 1, 5000 do
	check(Payloads.Mixed(rng, i), "Payloads.Mixed")
end
for sequence = Validation.First, Validation.First + Validation.Count - 1 do
	check(Validation.Fixture("Mixed", sequence, config), `preflight {sequence}`)
end
check(Attack.NormalMixed(config), "NormalMixed")
check(Attack.BombCarrier(config, nil), "BombCarrier")
local WRONG = {
	["name nil"] = "name",
	["name as number"] = "name",
	["name as buffer"] = "name",
	["title as number"] = "title",
	["settings nil"] = "settings",
	["name 100 KB"] = "name",
}
for _, case in Attack.Cases(config) do
	if case.Kind == "Mixed" then
		check(case.Value, case.Name, WRONG[case.Name])
	end
end
assert(texts > 11000, `only {texts} texts checked`)
print(`test_texts: {checks} declarations and notes, {texts} texts passed`)
