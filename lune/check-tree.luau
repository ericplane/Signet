--!nonstrict
-- Run `lune run lune/check-tree [project.json]` to compare the host's instance tree and
-- script sources with the place Rojo builds.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local Tools = require("./lib/Tools")
local makeHost = require("./test-host")
local args = require("./lib/Args")()

local project = args[1] or "test.project.json"
local outDir = ".cache/builds"
if not fs.isDir(outDir) then
	fs.writeDir(outDir)
end
local placePath = outDir .. "/check-tree.rbxl"
local build = Tools.Run("rojo", { "build", project, "-o", placePath })
if not build.ok then
	print(build.stdout, build.stderr)
	print("check-tree: rojo build failed")
	process.exit(1)
end

local place = roblox.deserializePlace(fs.readFile(placePath))
local host = makeHost({ Project = project })

local RUNTIME_ONLY = {
	["Workspace/Camera|Camera"] = true,
	["Workspace/Terrain|Terrain"] = true,
	["StarterPlayer/StarterCharacterScripts|StarterCharacterScripts"] = true,
}

local diffs = {}
local compared = 0
local function report(message: string)
	table.insert(diffs, message)
end

local function runContext(instance, isHost: boolean): string
	if not instance:IsA("BaseScript") then
		return "-"
	end
	local ok, value = pcall(function()
		return instance.RunContext
	end)
	if not ok or value == nil then
		return "Legacy"
	end
	return if isHost then value.Name else tostring(value):match("%.(%w+)$") or tostring(value)
end

local function deepEqual(a, b): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function sameData(left: string, right: string): boolean
	local okLeft, valueLeft = pcall(function()
		return luau.load(left, { debugName = "rojo" })()
	end)
	local okRight, valueRight = pcall(function()
		return luau.load(right, { debugName = "host" })()
	end)
	return okLeft and okRight and deepEqual(valueLeft, valueRight)
end

local function walk(real, fake, path: string)
	local realKids, fakeKids = {}, {}
	for _, child in real:GetChildren() do
		realKids[child.Name .. "|" .. child.ClassName] = child
	end
	for _, child in fake:GetChildren() do
		fakeKids[child.Name .. "|" .. child.ClassName] = child
	end
	for key, child in realKids do
		local other = fakeKids[key]
		if other == nil then
			report("missing in host: " .. path .. "/" .. key)
			continue
		end
		compared += 1
		if child:IsA("LuaSourceContainer") then
			local sourcePath = host.H.SourcePaths[other] or ""
			local data = string.match(sourcePath, "%.json$")
				or string.match(sourcePath, "%.toml$")
				or string.match(sourcePath, "%.ya?ml$")
			if data then
				-- Rojo and the host can spell the same literal differently. Compare
				-- data modules by value.
				if not sameData(child.Source, other.Source) then
					report("data module differs: " .. path .. "/" .. key)
				end
			elseif child.Source ~= other.Source then
				report("source differs: " .. path .. "/" .. key)
			end
			if runContext(child, false) ~= runContext(other, true) then
				report(`RunContext differs: {path}/{key} ({runContext(child, false)} vs {runContext(other, true)})`)
			end
		end
		walk(child, other, path .. "/" .. child.Name)
	end
	for key in fakeKids do
		local full = path .. "/" .. key
		if realKids[key] == nil and not RUNTIME_ONLY[full] then
			report("extra in host: " .. full)
		end
	end
end

for _, service in place:GetChildren() do
	local name = service.ClassName
	local hostService = host.H.FindService(name)
	if hostService == nil then
		if #service:GetChildren() > 0 then
			report("service missing in host: " .. name)
		end
		continue
	end
	walk(service, hostService, name)
end

if #diffs > 0 then
	for i = 1, math.min(#diffs, 50) do
		print("  " .. diffs[i])
	end
	print(`check-tree: FAIL, {#diffs} difference(s) between the Rojo build and the Lune host ({compared} compared)`)
	process.exit(1)
end
print(`check-tree: PASS, {compared} instances identical between the Rojo build of {project} and the Lune host`)
