--!strict
--[[
	The public names of Signet at runtime. types/test/check.mjs compares them with the ones
	that types/index.d.ts declares. Runs under Lune from the repository root:

	    lune run types/test/surface <declared.json>

	declared.json holds { [object]: { names } } for the objects "Signet", "T", "Server",
	"Client" and "Debug". cli/World.luau loads Signet as on a server. The output is JSON:

	    { [object]: { Keys = { public names }, Has = { [name] = bool } } }

	Has covers the declared names, so a table that is filled on demand is checked by lookup.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local World = require("../../cli/World")

local declaredPath = process.args[1]
assert(declaredPath, "usage: lune run types/test/surface <declared.json>")
local declared: { [string]: { string } } = serde.decode("json", fs.readFile(declaredPath))

local world = World.Open({ Project = "default.project.json", Defines = {} })
local net: any, _, _, loadError = world.LoadSignet("Server")
assert(net, `Signet did not load: {loadError}`)

local objects: { [string]: any } = {
	Signet = net,
	T = net.T,
	Server = net.Server,
	Client = net.Client,
	Debug = net.Debug,
}

local result = {}
for name, names in declared do
	local object = objects[name]
	local keys: { string } = {}
	local has: { [string]: boolean } = {}
	if type(object) == "table" then
		for key in object do
			if type(key) == "string" and string.sub(key, 1, 1) ~= "_" then
				table.insert(keys, key)
			end
		end
		table.sort(keys)
		for _, member in names do
			local ok, value = pcall(function()
				return object[member]
			end)
			has[member] = ok and value ~= nil
		end
	end
	result[name] = { Keys = keys, Has = has, Missing = type(object) ~= "table" }
end

print(serde.encode("json", result))
