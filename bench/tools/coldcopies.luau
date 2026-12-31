--!nonstrict
-- Give each entry distinct script sources so Studio compiles it cold.
--
-- lune run bench/tools/coldcopies.luau bench.rbxl [--out other.rbxl] [--check]

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local ROOT_NAMES = { Adapters = true, Vendor = true, Generated = true }
local MARK = "\n-- bench copy "

local path, out, check = nil, nil, false
local i = 1
while i <= #process.args do
	local a = process.args[i]
	if a == "--out" then
		out = process.args[i + 1]
		i += 1
	elseif a == "--check" then
		check = true
	elseif a ~= "--" then
		path = a
	end
	i += 1
end
assert(path, "usage: lune run bench/tools/coldcopies.luau <place.rbxl | model.rbxm> [--out file] [--check]")
local isPlace = string.match(string.lower(path), "%.rbxlx?$") ~= nil
local bytes = fs.readFile(path)
local root = if isPlace then roblox.deserializePlace(bytes) else nil
local models = if isPlace then nil else roblox.deserializeModel(bytes)

-- Find Packages and the Adapters, Vendor and Generated folders under its sibling Bench.
-- Places keep them in ReplicatedStorage.
local function codeRoots(): ({ any }, { any })
	local roots, benches = {}, {}
	local holders = if root then { root:GetService("ReplicatedStorage") } else {}
	if not root then
		for _, top in models do
			-- Models can hold Bench and Packages under a root folder or directly at the
			-- top level.
			table.insert(holders, top)
		end
		table.insert(holders, {
			GetChildren = function()
				return models
			end,
		})
	end
	for _, holder in holders do
		for _, inst in holder:GetChildren() do
			if inst.ClassName == "Folder" and inst.Name == "Packages" then
				table.insert(roots, inst)
			elseif inst.ClassName == "Folder" and inst.Name == "Bench" then
				table.insert(benches, inst)
				for _, child in inst:GetChildren() do
					if ROOT_NAMES[child.Name] then
						table.insert(roots, child)
					end
				end
			end
		end
	end
	return roots, benches
end

local function isScript(inst): boolean
	return inst.ClassName == "ModuleScript" or inst.ClassName == "Script" or inst.ClassName == "LocalScript"
end

local roots, benches = codeRoots()
assert(#roots > 0, `{path}: no Packages folder and no Bench.Adapters / Vendor / Generated folder found`)
local scripts = {}
local seen = {}
for _, r in roots do
	for _, child in r:GetChildren() do
		local list = child:GetDescendants()
		table.insert(list, 1, child)
		for _, d in list do
			if isScript(d) and not seen[d] then
				seen[d] = true
				table.insert(scripts, { d, child.Name })
			end
		end
	end
end
local function line(owner: string): string
	return `-- bench copy of {(string.gsub(owner, "%c", " "))} (bench/tools/coldcopies.luau)`
end

if check then
	local owners, marked, shared = {}, 0, 0
	for _, item in scripts do
		local src = item[1].Source
		if string.find(src, MARK, 1, true) then
			marked += 1
		end
		local other = owners[src]
		if other and other ~= item[2] then
			shared += 1
		end
		owners[src] = owners[src] or item[2]
	end
	local tag = nil
	for _, b in benches do
		tag = tag or b:GetAttribute("ColdCompile")
	end
	print(
		`[coldcopies] {path}: {#scripts} code-root scripts, {marked} marked, {shared} sources shared between entries, ColdCompile = {tag}`
	)
	if marked ~= #scripts or shared > 0 or tag == nil then
		process.exit(1)
	end
	return
end

local n = 0
for _, item in scripts do
	local s = item[1]
	local src = s.Source
	if string.find(src, MARK, 1, true) then
		continue
	end
	n += 1
	local sep = if string.sub(src, -1) == "\n" then "" else "\n"
	s.Source = src .. sep .. line(item[2]) .. "\n"
end
for _, b in benches do
	b:SetAttribute("ColdCompile", #scripts)
end
local target = out or path
if root then
	fs.writeFile(target, roblox.serializePlace(root))
else
	fs.writeFile(target, roblox.serializeModel(models))
end
print(
	`[coldcopies] {target}: {n} scripts marked ({#scripts} under the code roots, {#benches} Bench folder(s) stamped ColdCompile)`
)
