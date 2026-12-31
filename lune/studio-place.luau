--!nonstrict
-- Builds a Studio place where Play starts the suite and the engine probe. Run
-- `lune run lune/studio-place [out.rbxl]`.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local Tools = require("./lib/Tools")
local args = require("./lib/Args")()

local OUT = args[1] or ".cache/builds/SignetCheck.rbxl"
local TEMP, MODEL = ".cache/builds/studio-place.tmp.rbxl", ".cache/builds/studio-place.tmp.rbxm"

for _, dir in { ".cache", ".cache/builds" } do
	if not fs.isDir(dir) then
		fs.writeDir(dir)
	end
end
local function build(project: string, out: string)
	local result = Tools.Run("rojo", { "build", project, "-o", out })
	if not result.ok then
		print(result.stdout, result.stderr)
		error(`studio-place: rojo cannot build {project}`, 0)
	end
	local bytes = fs.readFile(out)
	fs.removeFile(out)
	return bytes
end

local place = roblox.deserializePlace(build("test.project.json", TEMP))
local ReplicatedStorage = place:GetService("ReplicatedStorage")
local ServerScriptService = place:GetService("ServerScriptService")

local function patch(module, from: string, to: string)
	local source = module.Source
	local at, stop = string.find(source, from, 1, true)
	assert(
		at and not string.find(source, from, stop + 1, true),
		`studio-place: {module:GetFullName()} has changed: {from}`
	)
	module.Source = string.sub(source, 1, at - 1) .. to .. string.sub(source, stop + 1)
end

local index = ReplicatedStorage.DevPackages._Index
local function package(name: string)
	for _, folder in index:GetChildren() do
		if string.find(folder.Name, `^roblox_{string.gsub(name, "%-", "%%-")}@`) then
			return folder[name]
		end
	end
	error(`studio-place: no package {name}`, 0)
end

-- Replace the facilities Jest expects from Studio's command bar.
local runtime = package("jest-runtime")
patch(runtime, 'pcall((debug :: any).loadmodule, Instance.new("ModuleScript"))', "false")
patch(runtime, "loadstring(modulePath.Source, modulePath:GetFullName())", "shared.__SignetChunk(modulePath)")
runtime.resolveInstancePath.Source = string.gsub(
	runtime.resolveInstancePath.Source,
	'local ScriptService = game:GetService%("ScriptService"%)',
	"local ScriptService: any = nil"
)
package("jest")["args.roblox"].Source = "return {}"
package("roblox-shared").getDataModelService.Source = "return function() return nil end"
patch(package("jest-circus").circus.utils, "(pcall :: any)(fn, testContext)", "shared.__SignetCall(fn, testContext)")

local HEAD = "local function __SignetCode(script, require) "
local TAIL = "\nend if shared.__SignetCode then return __SignetCode end return __SignetCode(script, require)\n"
local BREATHE = "local __Breathe = shared.__SignetBreathe or function() end "

-- Studio stops a script that runs for ten seconds without a pause, so every loop asks
-- Suite.luau whether one is due. Long strings keep their text.
local function breathing(source: string): string
	local out, at = {}, 1
	while true do
		local open, stop, level = string.find(source, "%[(=*)%[", at)
		local code = string.sub(source, at, (open or #source + 1) - 1)
		-- A loop on the very next line needs the line break, so do not take it.
		code = string.gsub(code, "(\n[\t ]*for [^\n]- do)%f[\n]", "%1 __Breathe();")
		code = string.gsub(code, "(\n[\t ]*while [^\n]- do)%f[\n]", "%1 __Breathe();")
		code = string.gsub(code, "(\n[\t ]*repeat)%f[\n]", "%1 __Breathe();")
		table.insert(out, code)
		if open == nil then
			return table.concat(out)
		end
		local _, close = string.find(source, `]{level}]`, stop :: number + 1, true)
		at = (close or #source) + 1
		table.insert(out, string.sub(source, open, at - 1))
	end
end

-- The flag lets Jest supply script and require without changing source line numbers.
-- Without the flag the module loads normally.
local function wrap(module, breathes: boolean?)
	local source = if breathes then breathing(module.Source) else module.Source
	local at = 1
	while true do
		local _, stop = string.find(source, "^%s*%-%-![^\n]*\n", at)
		if stop == nil then
			break
		end
		at = stop + 1
	end
	local head = if breathes then BREATHE .. HEAD else HEAD
	local wrapped = string.sub(source, 1, at - 1) .. head .. string.sub(source, at) .. TAIL
	local ok, problem = pcall(luau.compile, wrapped, { optimizationLevel = 1, debugLevel = 1 })
	assert(ok, `studio-place: {module:GetFullName()} does not compile wrapped: {problem}`)
	module.Source = wrapped
end

local kits = { ReplicatedStorage.DevPackages.SignetTest, ReplicatedStorage.DevPackages.Stripped.SignetTest }
local function ownTests(node): boolean
	for _, root in { ReplicatedStorage.SignetDev, kits[1], kits[2] } do
		if node == root or node:IsDescendantOf(root) then
			return true
		end
	end
	return false
end

local wrapped = 0
for _, root in { ReplicatedStorage.Packages, ReplicatedStorage.DevPackages, ReplicatedStorage.SignetDev } do
	for _, node in root:GetDescendants() do
		if node.ClassName == "ModuleScript" then
			wrap(node, ownTests(node))
			wrapped += 1
		elseif node:IsA("BaseScript") then
			-- The suite starts the code it tests. Disable Boot through Disabled because
			-- place files do not retain Enabled.
			node.Disabled = true
		end
	end
end

ServerScriptService.RunSignetTests:Destroy()
ReplicatedStorage.SignetDev.TestBridge:Destroy()
place:GetService("StarterPlayer").StarterPlayerScripts.SignetClientTests:Destroy()

local function script(class: string, name: string, path: string, parent)
	local made = roblox.Instance.new(class)
	made.Name = name
	made.Source = string.gsub(fs.readFile(path), "\r\n", "\n")
	made.Parent = parent
	return made
end

local home = roblox.Instance.new("Folder")
home.Name = "SignetCheck"
home.Parent = ServerScriptService
script("ModuleScript", "Suite", "scripts/studio/Suite.luau", home)
wrap(script("ModuleScript", "SuiteSetup", "scripts/studio/SuiteSetup.luau", home))
script("ModuleScript", "Shared", "scripts/studio/Shared.luau", home)
script("ModuleScript", "Probe", "scripts/studio/Probe.luau", home)
script("Script", "Short", "scripts/studio/Short.server.luau", home).Disabled = true
script("Script", "Main", "scripts/studio/Main.server.luau", home)

local function add(class: string, name: string, parent)
	local made = roblox.Instance.new(class)
	made.Name = name
	made.Parent = parent
	return made
end
add("BindableEvent", "Bell", home)
add("BindableEvent", "ActorBell", home)
script("Script", "Main", "scripts/studio/Actor.server.luau", add("Actor", "Actor", home)).Disabled = true

local net = add("Folder", "SignetProbe", ReplicatedStorage)
for _, name in { "One", "Two", "Unheard", "UnheardUp", "Up", "Up2", "Flood", "Report" } do
	add("RemoteEvent", name, net)
end
for _, name in { "Loose", "UnheardLoose", "UpLoose" } do
	add("UnreliableRemoteEvent", name, net)
end
script("ModuleScript", "Net", "scripts/studio/Net.luau", net)
script("ModuleScript", "Noise", "scripts/studio/Noise.luau", net)
local many = add("Folder", "Many", net)
for i = 1, 255 do
	add("Folder", `F{i}`, many)
end

script(
	"LocalScript",
	"SignetCheck",
	"scripts/studio/Client.client.luau",
	place:GetService("StarterPlayer").StarterPlayerScripts
)

-- Install the game's ordinary Signet package beside the suite's wrapped copy.
local signet = roblox.deserializeModel(build("default.project.json", MODEL))[1]
signet.Parent = ReplicatedStorage

fs.writeFile(OUT, roblox.serializePlace(place))
print(`studio-place: {OUT}, {wrapped} modules wrapped`)
process.exit(0)
