--!nocheck
-- Extracts ModuleScripts and Folders from a Roblox model into Rojo's source layout for
-- the benchmark vendor tool.

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local args = process.args
local modelPath, outDir = args[1], args[2]
local rootPath, rootName, asDir = nil, nil, false
local i = 3
while i <= #args do
	local a = args[i]
	if a == "--root" then
		rootPath = args[i + 1]
		i += 1
	elseif a == "--name" then
		rootName = args[i + 1]
		i += 1
	elseif a == "--dir" then
		asDir = true
	else
		error(`unknown argument {a}`)
	end
	i += 1
end
assert(modelPath and outDir, "usage: lune run bench/tools/rbxm_extract.luau <model.rbxm> <outDir> [options]")

local roots = roblox.deserializeModel(fs.readFile(modelPath))

local function find(path: string?)
	if path == nil then
		assert(#roots == 1, `the model has {#roots} roots: pass --root`)
		return roots[1]
	end
	local names = string.split(path, "/")
	local node = nil
	for _, r in roots do
		if r.Name == names[1] then
			node = r
		end
	end
	assert(node, `no root named {names[1]}`)
	for k = 2, #names do
		node = node:FindFirstChild(names[k])
		assert(node, `no {names[k]} in {path}`)
	end
	return node
end

local written = 0

local function write(inst, dir: string, name: string, forceDir: boolean)
	local cls = inst.ClassName
	local children = inst:GetChildren()
	local path = `{dir}/{name}`
	if cls == "Folder" then
		fs.writeDir(path)
		for _, child in children do
			write(child, path, child.Name, false)
		end
	elseif cls == "ModuleScript" then
		if #children == 0 and not forceDir then
			fs.writeFile(`{path}.luau`, inst.Source)
		else
			fs.writeDir(path)
			fs.writeFile(`{path}/init.luau`, inst.Source)
			for _, child in children do
				write(child, path, child.Name, false)
			end
		end
		written += 1
	else
		error(`unexpected {cls} at {inst:GetFullName()}`)
	end
end

local root = find(rootPath)
fs.writeDir(outDir)
write(root, outDir, rootName or root.Name, asDir)
print(`wrote {written} modules from {modelPath} to {outDir}`)
