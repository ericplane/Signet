--!nonstrict
-- Run `lune run lune/check-cli` to check package discovery and versions with two Signet
-- copies. A second game exercises CLI output, invalid inputs, Rojo's project tree and a
-- stalled module. The release check packs the CLI with lune/pack-cli and builds it with
-- Lune.
local fs = require("@lune/fs")
local process = require("@lune/process")
local Tools = require("./lib/Tools")
local Version = require("../src/Version")

local failures: { string } = {}
local function fail(text: string)
	table.insert(failures, text)
	print("FAIL " .. text)
end

-- Seeing this marker means the mismatched package ran.
local RAN = "OTHER_PACKAGE_RAN"

local function run(program: string, argv: { string }): any
	local result = Tools.Run(program, argv)
	return { ok = result.ok, code = result.code, text = (result.stdout or "") .. (result.stderr or "") }
end

local function signet(args: { string }): any
	local argv = { "run", "cli/signet", "--" }
	table.move(args, 1, #args, #argv + 1, argv)
	return run("lune", argv)
end

local function expect(label: string, result: any, ok: boolean, needle: string, code: number?, absent: string?)
	if result.ok ~= ok or (code ~= nil and result.code ~= code) then
		fail(`{label}: exit code {result.code}, expected {code or (if ok then "0" else "non-zero")}\n{result.text}`)
	elseif not string.find(result.text, needle, 1, true) then
		fail(`{label}: the output does not say "{needle}"\n{result.text}`)
	elseif absent and string.find(result.text, absent, 1, true) then
		fail(`{label}: the output says "{absent}"\n{result.text}`)
	elseif string.find(result.text, RAN, 1, true) then
		fail(`{label}: the package of another version ran\n{result.text}`)
	else
		print(`ok   {label}`)
	end
end

local root = ".cache/cli-scratch"
if fs.isDir(root) then
	fs.removeDir(root)
end
fs.writeDir(root .. "/shared")
fs.writeDir(root .. "/server")
local function gameProject(name: string, kit: string): string
	local path = `{root}/{name}.project.json`
	fs.writeFile(path, [[{
	"name": "CliScratch",
	"tree": {
		"$className": "DataModel",
		"ReplicatedStorage": {
			"$className": "ReplicatedStorage",
			"Packages": {
				"$className": "Folder",
				"Aaa": { "$path": "../../default.project.json" },
				"Signet": { "$path": "../../default.project.json" }]] .. kit .. [[
			},
			"Shared": { "$path": "shared" }
		},
		"ServerScriptService": {
			"$className": "ServerScriptService",
			"Fuzz": { "$path": "server" }
		}
	}
}
]])
	return path
end
local project = gameProject("game", "")
-- The testing guide places the release's SignetTest.rbxm next to the game's Signet.
local kitModel = root .. "/SignetTest.rbxm"
local built = Tools.Run("rojo", { "build", "testkit.project.json", "-o", kitModel })
if not built.ok then
	error(`rojo build testkit.project.json failed:\n{built.stdout}{built.stderr}`, 0)
end
local tested = gameProject("tested", ',\n\t\t\t\t"SignetTest": { "$path": "SignetTest.rbxm" }')
local combat, elsewhere = root .. "/shared/Combat.luau", root .. "/shared/Elsewhere.luau"
fs.writeFile(
	combat,
	[[local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Combat", {
	Hit = Net.ToServer(t.Struct({ crit = t.Bool, slot = t.U8, power = t.F32, name = t.String(16) })),
})
]]
)
fs.writeFile(
	elsewhere,
	[[local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Aaa)

return Net.Define("Elsewhere", { Ping = Net.ToServer(Net.T.U8) })
]]
)
local shop = root .. "/shared/Shop.luau"
fs.writeFile(
	shop,
	[[local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Shop", {
	Buy = Net.Call({ item = t.U8 }, t.Bool),
	Drop = Net.ToServer({ slot = t.U8 }),
})
]]
)
fs.writeFile(
	root .. "/server/FuzzSetup.luau",
	[[local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shop = require(ReplicatedStorage.Shared.Shop)

return function(sim)
	sim.ServerOf(Shop).Buy.Handle(function(_player, request)
		if request.item == 255 then
			error("no item 255")
		end
		return true
	end)
end
]]
)
local lock = root .. "/signet.lock.json"

-- Aaa comes first in the tree. Choosing the first package would find no define.
expect(
	"signet lock (the package at Packages.Signet)",
	signet({ "lock", "--project", project, "--defines", combat, "--out", lock }),
	true,
	"(1 define(s)"
)
expect(
	"signet lock (a define in the other package)",
	signet({ "lock", "--project", project, "--defines", elsewhere, "--out", lock }),
	true,
	"(1 define(s)"
)
expect(
	"signet lock (defines in both packages)",
	signet({ "lock", "--project", project, "--defines", combat .. "," .. elsewhere, "--out", lock }),
	false,
	"Elsewhere is defined in ReplicatedStorage.Packages.Aaa"
)

local fuzz = { "fuzz", "--project", tested, "--defines", shop, "--cases", "20", "--seed", "3" }
local found = table.clone(fuzz)
table.insert(found, "--setup")
table.insert(found, "ServerScriptService.Fuzz.FuzzSetup")
local result = signet(found)
expect(
	"signet fuzz --setup: the handler's bug fails the run",
	result,
	false,
	"Signet: fuzz Shop.Buy (Call): FAILED on case"
)
expect("signet fuzz --setup: the failure's spec", result, false, "item = 255")
local drop = table.clone(fuzz)
table.insert(drop, "--paths")
table.insert(drop, "Shop.Drop")
expect(
	"signet fuzz --paths (an event with no listener)",
	signet(drop),
	true,
	"Signet: fuzz Shop.Drop (ToServer): 20 case(s), 20 accepted, 0 refused."
)
expect(
	"signet fuzz in a tree without SignetTest",
	signet({ "fuzz", "--project", project, "--defines", shop }),
	false,
	"put SignetTest.rbxm from Signet's GitHub release next to Signet"
)

-- Both the source CLI and the binary must exit with code 2 before running a required
-- package of the wrong version. An unused copy must stay unloaded wherever it is
-- mounted.
fs.writeDir(root .. "/other/Signet/Core")
fs.writeDir(root .. "/other/Signet/Schema")
fs.writeFile(root .. "/other/Signet/init.luau", `print("{RAN}")\nerror("{RAN}")\n`)
fs.writeFile(root .. "/other/Signet/Version.luau", 'return { Package = "0.0.1-other", Protocol = 1, Lock = 1 }\n')
local function otherProject(name: string, packages: string, shared: string): string
	local path = `{root}/{name}.project.json`
	local tree = [[{
	"name": "CliOther",
	"tree": {
		"$className": "DataModel",
		"ReplicatedStorage": {
			"$className": "ReplicatedStorage",
			"Packages": { "$className": "Folder", PACKAGES },
			"Shared": { "$path": "SHARED" }
		}
	}
}
]]
	fs.writeFile(path, (string.gsub(string.gsub(tree, "PACKAGES", packages), "SHARED", shared)))
	return path
end
local OTHER, GAMES = '"Signet": { "$path": "other/Signet" }', '{ "$path": "../../default.project.json" }'
local other = otherProject("other", OTHER, "shared")
local otherLock = { "lock", "--project", other, "--defines", combat, "--out", root .. "/other.lock.json" }
local MISMATCH = `this signet CLI is {Version.Package} and ReplicatedStorage.Packages.Signet is 0.0.1-other`
expect("signet lock (a package of another version)", signet(otherLock), false, MISMATCH, 2)
for _, folder in { "mixed", "unused" } do
	fs.writeDir(`{root}/{folder}`)
	fs.writeFile(
		`{root}/{folder}/Uses.luau`,
		`local Net = require(game:GetService("ReplicatedStorage").Packages.{if folder == "mixed" then "Old" else "Good"})\n`
			.. 'return Net.Define("Uses", { Ping = Net.ToServer(Net.T.U8) })\n'
	)
end
local mixedLock = {
	"lock",
	"--project",
	otherProject("mixed", `"Signet": {GAMES}, "Old": \{ "$path": "other/Signet" }`, "mixed"),
	"--out",
	root .. "/mixed.lock.json",
}
local OLD = `this signet CLI is {Version.Package} and ReplicatedStorage.Packages.Old is 0.0.1-other`
expect("signet lock (a define module uses a package of another version)", signet(mixedLock), false, OLD, 2)
local unusedLock = {
	"lock",
	"--project",
	otherProject("unused", `{OTHER}, "Good": {GAMES}`, "unused"),
	"--out",
	root .. "/unused.lock.json",
}
expect("signet lock (no define module uses the package of another version)", signet(unusedLock), true, "(1 define(s)")

local edges = root .. "/edges"
for _, dir in { "/shared/Net", "/shared/A", "/shared/B", "/shared/Clash", "/bad", "/libs/my-lib/src" } do
	fs.writeDir(edges .. dir)
end
local edgeProject = edges .. "/game.project.json"
fs.writeFile(
	edgeProject,
	[[{
	"name": "CliEdges",
	"tree": {
		"$className": "DataModel",
		"ReplicatedStorage": {
			"$className": "ReplicatedStorage",
			"Packages": { "$className": "Folder", "Signet": { "$path": "../../../default.project.json" } },
			"Libs": { "$path": "libs" },
			"Shared": { "$path": "shared" }
		}
	}
}
]]
)
local HEAD = 'local Net = require(game:GetService("ReplicatedStorage").Packages.Signet)\nlocal t = Net.T\n'
local function edge(args: { string }, project: string?): any
	local argv = { args[1], "--project", project or edgeProject }
	table.move(args, 2, #args, #argv + 1, argv)
	return signet(argv)
end

-- Two defines that would share a types file each get their own, and check finds them.
local pair = edges .. "/shared/Net/Combat.luau"
fs.writeFile(
	pair,
	HEAD
		.. 'return {\n\tCombat = Net.Define("Combat", { Hit = Net.ToServer({ slot = t.U8 }) }),\n'
		.. '\tFx = Net.Define("CombatFx", { Spark = Net.ToClient(t.U8) }),\n}\n'
)
local a, b = edges .. "/shared/A/Net.luau", edges .. "/shared/B/Net.luau"
fs.writeFile(a, HEAD .. 'return Net.Define("A", { Ping = Net.ToServer(t.U8) })\n')
fs.writeFile(b, HEAD .. 'return Net.Define("B", { Pong = Net.ToServer(t.U16) })\n')
local ab = a .. "," .. b
local pairLock, abLock = edges .. "/pair.lock.json", edges .. "/ab.lock.json"
expect(
	"signet lock (two defines in one module)",
	edge({ "lock", "--defines", pair, "--out", pairLock }),
	true,
	"(2 define(s)"
)
expect("signet types --luau (two defines in one module)", edge({ "types", "--luau", "--defines", pair }), true, "wrote")
expect(
	"signet check: each of the two defines has its own types file",
	edge({ "check", "--defines", pair, "--lock", pairLock }),
	true,
	"2 generated types file(s)",
	nil,
	"TYPES_STALE"
)
expect("signet lock (two modules named Net)", edge({ "lock", "--defines", ab, "--out", abLock }), true, "(2 define(s)")
expect(
	"signet types --luau DIR (two modules named Net)",
	edge({ "types", "--luau", edges .. "/types", "--defines", ab }),
	true,
	"wrote"
)
expect(
	"signet check --types-dir: each of the two modules has its own types file",
	edge({ "check", "--defines", ab, "--lock", abLock, "--types-dir", edges .. "/types" }),
	true,
	"2 generated types file(s)",
	nil,
	"TYPES_STALE"
)
expect("fresh types alongside both modules", edge({ "types", "--luau", "--defines", ab }), true, "wrote")
local aTypes = edges .. "/types/A.types.luau"
local fresh = fs.readFile(aTypes)
fs.writeFile(aTypes, (string.gsub(fresh, 'DefineHash = "%x+"', 'DefineHash = "0000000000000000"', 1)))
expect(
	"check still reads --types-dir when the files beside the modules are current",
	edge({ "check", "--defines", ab, "--lock", abLock, "--types-dir", edges .. "/types" }),
	false,
	"TYPES_STALE",
	1
)
fs.writeFile(aTypes, fresh)
local existing = edges .. "/shared/Net/Combat.d.ts"
fs.writeFile(existing, "// previous output")
expect(
	"signet types --ts (two defines in one module): refused, nothing written over another",
	edge({ "types", "--ts", "--defines", pair }),
	false,
	"one file per define module",
	1
)
if fs.readFile(existing) ~= "// previous output" then
	fail("a refused types --ts changed Combat.d.ts")
end
-- Pair's second define and Solo would both write Solo.types.luau. The types command
-- reports the clash, while check accepts the defines.
local clash = edges .. "/shared/Clash/Pair.luau," .. edges .. "/shared/Clash/Solo.luau"
fs.writeFile(
	edges .. "/shared/Clash/Pair.luau",
	HEAD
		.. 'return {\n\tPair = Net.Define("Pair", { Ping = Net.ToServer(t.U8) }),\n'
		.. '\tSolo = Net.Define("Solo", { Pong = Net.ToServer(t.U8) }),\n}\n'
)
fs.writeFile(edges .. "/shared/Clash/Solo.luau", HEAD .. 'return Net.Define("Other", { Ping = Net.ToServer(t.U8) })\n')
local clashLock = edges .. "/clash.lock.json"
expect(
	"signet lock (a define named as another module)",
	edge({ "lock", "--defines", clash, "--out", clashLock }),
	true,
	"(3 define(s)"
)
expect(
	"signet types --luau (a define named as another module): refused",
	edge({ "types", "--luau", "--defines", clash }),
	false,
	"the types of Solo and Other would both be written to",
	1
)
local aliases = edges .. "/aliases.project.json"
local aliased = string.gsub(
	fs.readFile(edgeProject),
	'"Shared": { "%$path": "shared" }',
	[[
			"Pair": { "$path": "shared/Clash/Pair.luau" },
			"Solo": { "$path": "shared/./Clash/Solo.luau" }
]]
)
fs.writeFile(aliases, aliased)
expect(
	"signet types --luau (the same file through two paths): refused",
	edge({ "types", "--luau" }, aliases),
	false,
	"the types of Solo and Other would both be written to",
	1
)
for _, stem in { "Pair", "Solo", "Other" } do
	if fs.isFile(`{edges}/shared/Clash/{stem}.types.luau`) then
		fail(`a refused types --luau wrote {stem}.types.luau`)
	end
end
expect(
	"signet check (a define named as another module, no types files)",
	edge({ "check", "--defines", clash, "--lock", clashLock }),
	true,
	"check passed"
)

-- An option the command does not have is a usage error.
local function checkAb(...: string): any
	return edge({ "check", "--defines", ab, "--lock", abLock, ... })
end
expect("signet check --fail-on-grwoth (misspelt)", checkAb("--fail-on-grwoth"), false, "no option --fail-on-grwoth", 2)
expect("signet check --growth abc", checkAb("--growth", "abc"), false, "--growth must be", 2)
expect("signet check --growth 0", checkAb("--growth", "0"), false, "--growth must be", 2)
expect("signet check --growth 1e9999", checkAb("--growth", "1e9999"), false, "--growth must be", 2)
expect("signet fuzz --cases 1e9999", edge({ "fuzz", "--cases", "1e9999" }), false, "--cases must be", 2)
expect("signet check --growth 2 --fail-on-growth", checkAb("--growth", "2", "--fail-on-growth"), true, "check passed")
expect(
	"signet lock --accept=false",
	edge({ "lock", "--defines", ab, "--out", abLock, "--accept=false" }),
	false,
	"--accept takes no value",
	2
)
expect(
	"signet lock --luau (another command's option)",
	edge({ "lock", "--defines", ab, "--out", abLock, "--luau" }),
	false,
	"no option --luau",
	2
)

-- Extra arguments and empty values are usage errors. In particular, convert takes one
-- file even if a glob matches several.
expect("signet lock Combat", edge({ "lock", "Combat" }), false, "signet lock does not take that argument", 2)
expect(
	"signet convert (two files)",
	signet({ "convert", "--from", "blink", edges .. "/a.blink", edges .. "/b.blink" }),
	false,
	"b.blink: signet convert converts one file at a time",
	2
)
expect("signet docs all more", edge({ "docs", "all", "more" }), false, "does not take that argument", 2)
expect("signet lock --out=", edge({ "lock", "--out=" }), false, "--out needs a value", 2)
expect("signet lock --out ''", edge({ "lock", "--out", "" }), false, "--out needs a value", 2)
expect(
	"signet lock --defines (no such module): named as it was written",
	edge({ "lock", "--defines", "Shared.Nope" }),
	false,
	"--defines Shared.Nope is not a ModuleScript",
	1
)

-- Try creating a lock in a new folder, reading invalid and missing locks and loading
-- invalid projects.
expect(
	"signet lock --out in a new folder",
	edge({ "lock", "--defines", ab, "--out", edges .. "/new/dir/signet.lock.json" }),
	true,
	"(2 define(s)"
)
for _, case in
	{
		{ "empty.json", "{}" },
		{ "null.json", "null" },
		{ "null-entry.json", (string.gsub(fs.readFile(abLock), '"Entries": %[%s*', "%0null, ", 1)) },
		{ "null-tail.json", (string.gsub(fs.readFile(abLock), "%]", ", null]", 1)) },
		{ "index.json", (string.gsub(fs.readFile(abLock), '"C2S": %d+', '"C2S": "bad"', 1)) },
		{ "refs.json", (string.gsub(fs.readFile(abLock), '"Refs": %d+', '"Refs": {}', 1)) },
		{ "negative.json", (string.gsub(fs.readFile(abLock), '"MinBytes": %d+', '"MinBytes": -1', 1)) },
		{ "fraction.json", (string.gsub(fs.readFile(abLock), '"MaxBytes": %d+', '"MaxBytes": 1.5', 1)) },
		{ "no-header.json", '{"Defines":{}}' },
		{ "list.json", '{"LockVersion":1,"Signet":"1","Protocol":1,"Defines":[{"Hash":"00","Entries":[]}]}' },
		{ "array.json", "[]" },
		{ "entries.json", '{"Defines":{"A":{"Entries":"no"}}}' },
	}
do
	local path = edges .. "/bad/" .. case[1]
	fs.writeFile(path, case[2])
	expect(
		`signet check --lock {case[1]}`,
		edge({ "check", "--defines", ab, "--lock", path }),
		false,
		"is not a Signet lockfile",
		1,
		"Stack Begin"
	)
	expect(
		`signet lock --out {case[1]}`,
		edge({ "lock", "--defines", ab, "--out", path }),
		false,
		"is not a Signet lockfile",
		1,
		"Stack Begin"
	)
	if fs.readFile(path) ~= case[2] then
		fail(`a refused signet lock overwrote {path}`)
	end
end
expect(
	"signet check --lock (no such file): the message names it",
	edge({ "check", "--defines", ab, "--lock", edges .. "/nope.json" }),
	false,
	"nope.json: run",
	1
)
fs.writeFile(edges .. "/bad/broken.json", '{ "Defines": ')
expect(
	"signet check --lock (broken JSON)",
	edge({ "check", "--defines", ab, "--lock", edges .. "/bad/broken.json" }),
	false,
	"broken.json is not valid JSON",
	1,
	"stack traceback"
)
expect(
	"signet lock --out (a folder): the message names it",
	edge({ "lock", "--defines", ab, "--out", edges .. "/bad" }),
	false,
	`Signet: cannot write {edges}/bad: `,
	1,
	"Stack Begin"
)
expect(
	"signet lock --out (under a file): the message names it",
	edge({ "lock", "--defines", ab, "--out", edges .. "/bad/broken.json/x.json" }),
	false,
	`Signet: cannot write {edges}/bad/broken.json/x.json: `,
	1,
	"Stack Begin"
)
-- Nothing can exist below a file, but Lune raises for such a path on Linux and macOS.
local below = edges .. "/bad/broken.json"
expect(
	"signet check --lock --types-dir (under a file): there is no lock",
	edge({ "check", "--defines", ab, "--lock", below .. "/x.json", "--types-dir", below .. "/types" }),
	false,
	"x.json: run",
	1,
	"Stack Begin"
)
expect(
	"signet lock --project (under a file)",
	edge({ "lock", "--defines", ab }, below .. "/x.project.json"),
	false,
	"x.project.json not found",
	1,
	"Stack Begin"
)
expect(
	"signet gen classes --dir --defs (under a file)",
	signet({ "gen", "classes", "--dir", below .. "/Schema", "--defs", below .. "/x.d.luau" }),
	false,
	"x.d.luau not found",
	1,
	"Stack Begin"
)
fs.writeFile(edges .. "/shared/Net/Typo.luau", HEAD .. 'return Net.Define("Typo", { A = Net.ToServer(t.U8 }\n')
expect(
	"signet lock (a syntax error): the define's own line and no trace of the CLI's",
	edge({ "lock", "--defines", edges .. "/shared/Net/Typo.luau" }),
	false,
	"Shared.Net.Typo:3: ",
	1,
	"stack traceback"
)
fs.removeFile(edges .. "/shared/Net/Typo.luau")
fs.writeFile(edges .. "/bad/broken.project.json", '{ "name": "x", ')
fs.writeFile(edges .. "/bad/notree.project.json", '{ "name": "x" }')
expect(
	"signet lock --project (broken JSON)",
	edge({ "lock" }, edges .. "/bad/broken.project.json"),
	false,
	"broken.project.json is not valid JSON",
	1,
	"Stack Begin"
)
expect(
	"signet lock --project (no tree)",
	edge({ "lock" }, edges .. "/bad/notree.project.json"),
	false,
	"is not a Rojo project file",
	1,
	"Stack Begin"
)

-- Rojo takes a nested project's name from its file, so libs/my-lib becomes MyLib. A
-- .yml file becomes a ModuleScript. Project files allow comments and trailing commas.
fs.writeFile(edges .. "/libs/my-lib/default.project.json", '{ "name": "MyLib", "tree": { "$path": "src" } }\n')
fs.writeFile(edges .. "/libs/my-lib/src/init.luau", "return { MaxSlots = 8 }\n")
fs.writeFile(edges .. "/shared/Cfg.yml", "maxDamage: 100\n")
local lib = edges .. "/shared/Net/Lib.luau"
fs.writeFile(
	lib,
	HEAD
		.. 'local ReplicatedStorage = game:GetService("ReplicatedStorage")\n'
		.. "local MyLib = require(ReplicatedStorage.Libs.MyLib)\n"
		.. "local Cfg = require(ReplicatedStorage.Shared.Cfg)\n"
		.. 'return Net.Define("Lib", {\n'
		.. "\tEquip = Net.ToServer({ slot = t.Int(1, MyLib.MaxSlots), damage = t.Int(0, Cfg.maxDamage) }),\n})\n"
)
expect(
	"signet lock (a nested project named MyLib in folder my-lib, a .yml module)",
	edge({ "lock", "--defines", lib, "--out", edges .. "/lib.lock.json" }),
	true,
	"(1 define(s)"
)
-- Match `rojo init` by omitting $className on services and StarterPlayerScripts and
-- giving one a $path.
local plain = edges .. "/plain.project.json"
fs.writeDir(edges .. "/server")
fs.writeDir(edges .. "/plain")
fs.writeFile(edges .. "/server/Rules.luau", "return { MaxSlots = 8 }\n")
fs.writeFile(
	plain,
	[[{
	"name": "Plain",
	"tree": {
		"$className": "DataModel",
		"ReplicatedStorage": {
			"Packages": { "$className": "Folder", "Signet": { "$path": "../../../default.project.json" } },
			"Shared": { "$path": "plain" }
		},
		"ServerScriptService": { "$path": "server" },
		"StarterPlayer": { "StarterPlayerScripts": { "Client": { "$path": "server" } } },
		"Workspace": { "$properties": { "FilteringEnabled": true }, "Terrain": {} }
	}
}
]]
)
fs.writeFile(
	edges .. "/plain/Plain.luau",
	HEAD
		.. 'local Rules = require(game:GetService("ServerScriptService").Rules)\n'
		.. 'local player = game:GetService("StarterPlayer")\n'
		.. 'assert(player:FindFirstChildOfClass("StarterPlayerScripts"):FindFirstChild("Client"))\n'
		.. 'assert(workspace:FindFirstChildOfClass("Terrain"))\n'
		.. 'return Net.Define("Plain", { Equip = Net.ToServer({ slot = t.Int(1, Rules.MaxSlots) }) })\n'
)
expect(
	"signet lock (services without $className, as rojo init writes them)",
	edge({ "lock", "--out", edges .. "/plain.lock.json" }, plain),
	true,
	"(1 define(s)"
)
-- A missing `local` must not leak a global into another module in either load order.
fs.writeDir(edges .. "/globals")
for name, line in { A = "assert(Slots == nil)", M = "Slots = 8", Z = "assert(Slots == nil)" } do
	fs.writeFile(
		`{edges}/globals/{name}.luau`,
		`{HEAD}{line}\nreturn Net.Define("{name}", \{ Equip = Net.ToServer(t.U8) })\n`
	)
end
fs.writeFile(
	edges .. "/globals.project.json",
	(string.gsub(fs.readFile(plain), '"Shared": { "%$path": "plain" }', '"Shared": { "$path": "globals" }'))
)
expect(
	"signet lock (a global that one module sets)",
	edge({ "lock", "--out", edges .. "/globals.lock.json" }, edges .. "/globals.project.json"),
	true,
	"(3 define(s)"
)
for _, flag in { "--luau", "--ts" } do
	expect(`signet types {flag} ""`, edge({ "types", flag, "" }), false, `{flag} needs a value`, 2)
end
-- Rojo gives the contents of a service's $path precedence. A nested project keeps its
-- node names whether found by filename or in a folder. A folder with an init script
-- becomes that script.
fs.writeDir(edges .. "/scripts")
fs.writeFile(edges .. "/scripts/Other.luau", "return { MaxSlots = 8 }\n")
fs.writeFile(
	edges .. "/scripts/default.project.json",
	'{ "name": "Scripts", "tree": { "$className": "Folder", "Rules": { "$path": "Other.luau" } } }'
)
fs.writeDir(edges .. "/script")
fs.writeFile(edges .. "/script/init.luau", "return true\n")
fs.writeFile(edges .. "/script/Rules.luau", "return { MaxSlots = 8 }\n")
for path, ok in { scripts = true, ["scripts/default.project.json"] = true, script = false } do
	local other = string.gsub(fs.readFile(plain), '"ServerScriptService": { "%$path": "server" }', function()
		return `"ServerScriptService": \{ "$path": "{path}" }`
	end)
	fs.writeFile(edges .. "/other.project.json", other)
	expect(
		`signet lock (a service without $className at {path})`,
		edge({ "lock", "--out", edges .. "/other.lock.json" }, edges .. "/other.project.json"),
		ok,
		if ok then "(1 define(s)" else "Rules is not a valid member"
	)
end
fs.writeFile(edges .. "/bad/node.project.json", '{ "name": "x", "tree": { "$className": "DataModel", "Nope": {} } }')
expect(
	"signet lock --project (a node Rojo cannot build)",
	edge({ "lock" }, edges .. "/bad/node.project.json"),
	false,
	'node "Nope" needs $className or $path',
	1,
	"Project:"
)
local commented = edges .. "/commented.project.json"
local withComments = string.gsub(fs.readFile(edgeProject), '"Shared": { "%$path": "shared" }', "%0, /* all of it */")
fs.writeFile(commented, "// the game's project\n" .. withComments)
expect(
	"signet lock --project (comments and a trailing comma, which Rojo accepts)",
	edge({ "lock", "--defines", ab, "--out", edges .. "/commented.lock.json" }, commented),
	true,
	"(2 define(s)"
)

for _, invalid in { '"emitLegacyScripts": tr/* space */ue', '"globIgnorePaths": [,]', "/* unfinished" } do
	local valid = fs.readFile(edgeProject)
	local malformed = if invalid == "/* unfinished"
		then valid .. invalid
		else string.gsub(valid, '"name":', invalid .. ', "name":')
	fs.writeFile(commented, malformed)
	expect(
		"signet lock (bad JSON with comments or commas): " .. invalid,
		edge({ "lock", "--defines", ab, "--out", edges .. "/reject.json" }, commented),
		false,
		"is not valid JSON",
		1
	)
end

-- A converted ByteNet module takes the name of the one namespace it returns, unless
-- --name gives it another.
local packets = edges .. "/Packets.luau"
fs.writeFile(
	packets,
	'local ByteNet = require(game:GetService("ReplicatedStorage").Packages.ByteNet)\n'
		.. 'return ByteNet.defineNamespace("Chat", function()\n'
		.. '\treturn { Say = ByteNet.definePacket({ value = ByteNet.uint8, reliabilityType = "reliable" }) }\nend)\n'
)
for file, name in { Packets = "Chat", Talk = "Talk" } do
	local args =
		{ "convert", "--from", "bytenet", packets, "--scan", edges .. "/shared", "--out", edges .. "/converted" }
	if file ~= "Packets" then
		table.insert(args, "--name")
		table.insert(args, name)
	end
	local label = `signet convert --from bytenet ({if file == "Packets" then "the namespace's name" else "--name"})`
	expect(label, signet(args), true, "(1 definition(s))")
	local path = `{edges}/converted/{file}.luau`
	if not fs.isFile(path) or not string.find(fs.readFile(path), `Net.Define("{name}"`, 1, true) then
		fail(`{label}: {path} does not define {name}`)
	end
end
expect(
	"signet convert --scan --out (under a file): the message names it",
	signet({ "convert", "--from", "bytenet", packets, "--scan", below .. "/src", "--out", below .. "/out" }),
	false,
	`Signet: cannot write {below}/out/`,
	1,
	"Stack Begin"
)

-- The Zap migration guide promises that every benchmark file converts. Each resulting
-- module must load.
local idl = edges .. "/shared/Idl"
local idlModules: { string } = {}
for _, file in { "Bench", "BenchMany1", "BenchMany2", "BenchState", "BenchWork" } do
	expect(
		`signet convert --from zap (bench/idl/{file}.zap)`,
		signet({ "convert", "--from", "zap", `bench/idl/{file}.zap`, "--out", idl }),
		true,
		"definition(s))"
	)
	table.insert(idlModules, `{idl}/{file}.luau`)
end
expect(
	"signet lock (the converted Zap files)",
	edge({ "lock", "--defines", table.concat(idlModules, ","), "--out", edges .. "/idl.lock.json" }),
	true,
	`({#idlModules} define(s)`
)
fs.removeDir(idl)

-- Discovery tries every module that calls .Define. If another library's module fails,
-- the error must explain how to select the game's own modules.
local machine = edges .. "/shared/Machine.luau"
fs.writeFile(machine, 'local Machine = {}\nfunction Machine.Define() end\nerror("not a define module")\n')
expect(
	"signet lock (discovery meets another library's module that fails)",
	edge({ "lock", "--out", edges .. "/found.lock.json" }),
	false,
	"name yours with --defines",
	1
)
fs.removeFile(machine)

-- A package mounted under another name leaves the module waiting forever. Without the
-- timeout, Lune would exit successfully without writing a lock.
local waits, waitsLock = edges .. "/shared/Waits.luau", edges .. "/waits.lock.json"
fs.writeFile(
	waits,
	'local Packages = game:GetService("ReplicatedStorage"):WaitForChild("Packages")\n'
		.. 'local Net = require(Packages:WaitForChild("SignetLib"))\n'
		.. 'return Net.Define("Waits", { Ping = Net.ToServer(Net.T.U8) })\n'
)
expect(
	"signet lock (a define module that waits for ever)",
	edge({ "lock", "--defines", waits, "--out", waitsLock }),
	false,
	"waiting for something that never happens",
	1
)
if fs.isFile(waitsLock) then
	fail("signet lock (a define module that waits for ever): a lock was written")
end
fs.removeFile(waits)

-- Build the release binary as scripts/release/stage.py does, targeting only this
-- machine.
local packed, exe = root .. "/signet-cli.luau", root .. "/signet" .. (if process.os == "windows" then ".exe" else "")
local built = run("lune", { "run", "lune/pack-cli", "--", packed })
if built.ok then
	built = run("lune", { "build", packed, "--output", exe })
end
if not built.ok then
	fail(`pack-cli and lune build: exit code {built.code}\n{built.text}`)
else
	local function binary(args: { string }): any
		return run(exe, args)
	end
	local runtime = string.match(_VERSION, "^Lune [%d%.]+") or _VERSION
	expect("the binary: signet version", binary({ "version" }), true, `signet {Version.Package} ({runtime}`)
	local sourceLock, binaryLock = root .. "/source.lock.json", root .. "/binary.lock.json"
	local args = { "lock", "--project", project, "--defines", combat .. "," .. shop, "--out", sourceLock }
	expect("signet lock (source, for the binary)", signet(args), true, "(2 define(s)")
	args[#args] = binaryLock
	expect("the binary: signet lock", binary(args), true, "(2 define(s)")
	if fs.isFile(sourceLock) and fs.isFile(binaryLock) and fs.readFile(sourceLock) ~= fs.readFile(binaryLock) then
		fail("the binary's lock differs from the source CLI's")
	end
	expect(
		"the binary: signet check",
		binary({ "check", "--project", project, "--defines", combat .. "," .. shop, "--lock", binaryLock }),
		true,
		"check passed"
	)
	expect(
		"the binary: signet fuzz (the game's SignetTest)",
		binary(drop),
		true,
		"Signet: fuzz Shop.Drop (ToServer): 20 case(s), 20 accepted, 0 refused."
	)
	expect("the binary: a package of another version", binary(otherLock), false, MISMATCH, 2)
	expect("the binary: a define module uses a package of another version", binary(mixedLock), false, OLD, 2)
	expect("the binary: no define module uses the package of another version", binary(unusedLock), true, "(1 define")
end

fs.removeDir(root)

if #failures > 0 then
	print(`check-cli: {#failures} failure(s)`)
	process.exit(1)
end
print(
	"check-cli: the CLI reads the game's Signet package, refuses defines in two and a package of another version they "
		.. "use (never running it), fuzzes with the game's SignetTest, and its release binary does the same; its commands "
		.. "name what is wrong with an option, a file or a module that never loads, and read the tree as Rojo builds it"
)
