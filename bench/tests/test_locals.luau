-- Checks that benchmark scripts leave enough room for simulator globals under Luau's
-- local variable limit.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local World = require("../tools/sim/World")

local ROOM = 10
local SCRIPTS = if #process.args > 0
	then process.args
	else {
		"bench/src/Server/Orchestrator.server.luau",
		"bench/src/Client/Runner/init.client.luau",
	}

local world = World.new({ label = "S", isServer = true, out = function() end })

local function room(path: string): (number?, number)
	local source = World.transform(fs.readFile(path))
	local used = world.liveGlobals(source)
	local spare = nil
	for n = 0, 120 do
		local names = { "script", "require" }
		table.move(used, 1, #used, 3, names)
		for i = 1, n do
			table.insert(names, `spare{i}`)
		end
		local header = `local {table.concat(names, ", ")} = ...; `
		if not pcall(luau.compile, World.spliceHeader(source, header), { optimizationLevel = 2, debugLevel = 1 }) then
			break
		end
		spare = n
	end
	return spare, #used
end

local tests = 0
for _, path in SCRIPTS do
	local spare, globals = room(path)
	print(`{path}: {globals} globals in the header, room for {spare or "none"} more locals`)
	assert(spare and spare >= ROOM, `{path}: room for {spare or "no"} more locals, under {ROOM}`)
	tests += 1
end
print(`test_locals: {tests} checks passed`)
