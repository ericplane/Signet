--!strict
-- Loads shipped modules under Lune with optional
-- instrumentation and Roblox-style requires.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local Xform = require("./Xform")

local Loader = {}

export type Load = (path: string) -> any

local NL = "\n"

local function resolveFile(base: string): string?
	for _, candidate in { base .. ".luau", base .. ".lua", base .. "/init.luau", base .. "/init.lua" } do
		if fs.isFile(candidate) then
			return candidate
		end
	end
	return nil
end

local function parentOf(path: string): string
	return string.match(path, "^(.*)/[^/]*$") or "."
end

-- Pass script and require as arguments so the module keeps
-- its fastcalls and native code generation.
local function wrap(source: string, transform: ((string) -> string)?): string
	local lines = string.split(source, NL)
	local hot = {}
	local first = 1
	while lines[first] and string.sub(lines[first], 1, 3) == "--!" do
		table.insert(hot, lines[first])
		first += 1
	end
	local body = table.concat(lines, NL, first)
	body = string.gsub(body, "^export type ", "type ")
	body = string.gsub(body, NL .. "export type ", NL .. "type ")
	if transform then
		body = transform(body)
	end
	table.insert(hot, "return function(script, require, ...)")
	return table.concat(hot, NL) .. NL .. body .. NL .. "end" .. NL
end

--- Pass Fenv.hooks and the resolved paths to instrument, such as
--- src/Security/X25519.luau. Nil hooks leave the modules uninstrumented.
function Loader.new(
	hooks: any?,
	instrument: { [string]: boolean },
	sites: { Xform.Site }?,
	sources: { [string]: string }?
): Load
	local cache: { [string]: any } = {}
	local loading: { [string]: boolean } = {}
	local siteTable = sites or {}
	local loadPath: (string) -> any

	-- The script stand-in walks up through Parent and down through child names. Name
	-- gives the last path segment.
	local nodeMeta = {}
	local function node(path: string): any
		return setmetatable({ __path = path }, nodeMeta)
	end
	nodeMeta.__index = function(self: any, key: string): any
		local path = rawget(self, "__path")
		if key == "Parent" then
			return node(parentOf(path))
		elseif key == "Name" then
			return string.match(path, "([^/]+)$")
		end
		return node(path .. "/" .. key)
	end

	local function requireFrom(target: any): any
		if type(target) ~= "table" or rawget(target, "__path") == nil then
			error("emu loader: only Roblox-style instance requires are supported, got " .. tostring(target), 2)
		end
		return loadPath(rawget(target, "__path"))
	end

	loadPath = function(modulePath: string): any
		local file = resolveFile(modulePath)
		if not file then
			error("emu loader: cannot resolve module " .. modulePath)
		end
		local cached = cache[file]
		if cached ~= nil then
			return cached
		end
		if loading[file] then
			error("emu loader: recursive require of " .. file)
		end
		loading[file] = true
		local scriptPath = string.gsub(string.gsub(file, "%.luau?$", ""), "/init$", "")
		local transformed = hooks ~= nil and instrument[file] == true
		local wrapped = wrap(
			if sources and sources[file] then sources[file] else fs.readFile(file),
			if transformed
				then function(body: string): string
					return Xform.PRELUDE .. NL .. Xform.transform(body, file, siteTable)
				end
				else nil
		)
		local ok, chunk = pcall(luau.load, wrapped, { debugName = file, codegenEnabled = not transformed })
		if not ok then
			error(`emu loader: {file} failed to compile{if transformed then " after Xform" else ""}: {chunk}`)
		end
		local value = (chunk :: any)()(node(scriptPath), requireFrom, hooks)
		loading[file] = nil
		cache[file] = value
		return value
	end
	return loadPath
end

return Loader
