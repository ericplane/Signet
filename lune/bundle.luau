--!nonstrict
-- Loads benchmark modules without a custom environment so Luau can use fastcalls.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local Bundle = {}

-- Supply host globals that differ from Lune's or are missing there.
local HOST_NAMES = {
	"game",
	"Game",
	"workspace",
	"Workspace",
	"Enum",
	"Instance",
	"typeof",
	"task",
	"debug",
	"print",
	"warn",
	"tick",
	"time",
	"elapsedTime",
	"wait",
	"delay",
	"spawn",
	"settings",
	"UserSettings",
	"stats",
	"version",
	"printidentity",
	"shared",
	"_G",
	"loadstring",
	"__SignetHost",
}

local function identifierUsed(source: string, name: string): boolean
	return string.find(source, "%f[%w_]" .. name .. "%f[^%w_]") ~= nil
end

local function spliceHeader(source: string, header: string): string
	-- Keep leading `--!` directives first. Put the header at the start of the next
	-- line.
	local position = 1
	while true do
		local lineEnd = string.find(source, "\n", position, true)
		local line = string.sub(source, position, (lineEnd or #source + 1) - 1)
		if string.match(line, "^%s*%-%-!") and lineEnd then
			position = lineEnd + 1
		else
			break
		end
	end
	return string.sub(source, 1, position - 1) .. header .. string.sub(source, position)
end

-- Roblox reads `--!native` only among the leading directive lines.
local function hasNativeDirective(source: string): boolean
	for line in string.gmatch(source, "([^\n]*)\n") do
		if not string.match(line, "^%s*%-%-!") then
			return false
		end
		if string.match(line, "^%s*%-%-!native%s*$") then
			return true
		end
	end
	return false
end

local function hasNativeAttribute(source: string): boolean
	if not string.find(source, "@native", 1, true) then
		return false
	end
	-- A documentation example must never enable code generation. Skip comments and
	-- strings.
	local at, size = 1, #source
	while at <= size do
		local char = string.sub(source, at, at)
		local comment = string.sub(source, at, at + 1) == "--"
		local open = if comment then at + 2 else at
		local equals = if string.sub(source, open, open) == "["
			then string.match(string.sub(source, open), "^%[(=*)%[")
			else nil
		if equals ~= nil then
			local close = "]" .. equals .. "]"
			local finish = string.find(source, close, open + #equals + 2, true)
			at = if finish then finish + #close else size + 1
		elseif comment then
			at = string.find(source, "\n", at + 2, true) or size + 1
		elseif char == '"' or char == "'" or char == "`" then
			at += 1
			while at <= size do
				local nextChar = string.sub(source, at, at)
				at += 1
				if nextChar == "\\" then
					at += 1
				elseif nextChar == char then
					break
				end
			end
		elseif
			char == "@"
			and string.sub(source, at, at + 6) == "@native"
			and not string.match(string.sub(source, at + 7, at + 7), "[%w_]")
		then
			return true
		else
			at += 1
		end
	end
	return false
end

local function transformVector3(source: string): string
	-- Replace Vector3.new with vector.create only when arguments are present. The empty
	-- constructor has no vector.create equivalent.
	return (string.gsub(source, "Vector3%.new(%s*%()(%s*)([^%)%s])", "vector.create%1%2%3"))
end

function Bundle.Scope(host, options)
	options = options or {}
	local H = host.H
	local directive = options.Native == "Directive"
	local native = options.Native == true or directive
	local optimize = options.Optimize or 2
	local doVector3 = options.TransformVector3 ~= false
	local cache = {}
	local names = table.clone(HOST_NAMES)
	for name in H.Datatypes do
		table.insert(names, name)
	end
	local globals = host.Globals
	local profile: { any }? = options.Profile
	local profileChildren = 0

	local scope = {}

	local function load(module)
		local st = H.StateOf(module)
		if st.ClassName ~= "ModuleScript" then
			error(`Bundle.Scope: {module:GetFullName()} is not a ModuleScript`, 3)
		end
		local prepared = os.clock()
		local source = module.Source
		if doVector3 then
			source = transformVector3(source)
		end
		local used = {}
		for _, name in names do
			if identifierUsed(source, name) then
				table.insert(used, name)
			end
		end
		local header = "local script, require"
			.. (if #used > 0 then ", " .. table.concat(used, ", ") else "")
			.. " = ...; "
		source = spliceHeader(source, header)
		local codegen = native
		local forceNative = native and not directive
		if directive then
			codegen = hasNativeDirective(source) or hasNativeAttribute(source)
			local override = options.Override
			if override ~= nil then
				local full = module:GetFullName()
				for suffix, value in override do
					if string.sub(full, -#suffix - 1) == "." .. suffix then
						codegen = value
						forceNative = value
					end
				end
			end
		end
		if forceNative and not hasNativeDirective(source) then
			source = "--!native\n" .. source
		end
		local name = module:GetFullName()
		local compiling = os.clock()
		local okCompile, bytecode = pcall(luau.compile, source, { optimizationLevel = optimize, debugLevel = 1 })
		if not okCompile then
			error(`Bundle.Scope: {name} failed to compile: {bytecode}`, 3)
		end
		local loading = os.clock()
		local chunk = luau.load(bytecode, { debugName = H.Loader.ChunkName(name), codegenEnabled = codegen })
		local entry = cache[module]
		if entry ~= nil then
			-- Profile source rewriting separately from engine costs. Compilation and
			-- loading include any native code generation.
			entry.Native = codegen
			entry.Prepare = compiling - prepared
			entry.Compile = loading - compiling
			entry.Load = os.clock() - loading
		end
		local values = table.create(#used)
		for i, usedName in used do
			values[i] = globals[usedName]
		end
		local requireFn = function(target)
			if type(target) == "string" then
				target = H.Loader.Resolve(module, target)
			end
			return scope.Require(target)
		end
		return chunk(module, requireFn, table.unpack(values, 1, #used))
	end

	--- Loads a ModuleScript once per scope and returns the cached value on later calls.
	function scope.Require(module)
		local entry = cache[module]
		if entry then
			if entry.Loading then
				error(`Requested module was required recursively: {module:GetFullName()}`, 2)
			end
			return entry.Value
		end
		entry = { Loading = true }
		cache[module] = entry
		local results
		if profile ~= nil then
			-- Inclusive time includes dependencies. Subtract their cost for the
			-- module's own time.
			local outer = profileChildren
			profileChildren = 0
			local started = os.clock()
			results = table.pack(load(module))
			local inclusive = os.clock() - started
			local own = inclusive - profileChildren
			local prepare, compile, loadTime = entry.Prepare or 0, entry.Compile or 0, entry.Load or 0
			table.insert(profile, {
				Name = module:GetFullName(),
				Inclusive = inclusive,
				Native = entry.Native == true,
				Prepare = prepare, -- host rewrite time
				Compile = compile,
				Load = loadTime, -- load time including native code generation
				Run = own - prepare - compile - loadTime, -- own top-level time
				Self = own - prepare, -- compile, load and run time
			})
			profileChildren = outer + inclusive
		else
			results = table.pack(load(module))
		end
		entry.Loading = false
		if results.n ~= 1 then
			error(`Module code did not return exactly one value: {module:GetFullName()}`, 2)
		end
		entry.Value = results[1]
		return entry.Value
	end

	scope.Native = native
	scope.Directive = directive
	return scope
end

local function normalize(path: string): string
	path = string.gsub(path, "\\", "/")
	local out = {}
	for seg in string.gmatch(path, "[^/]+") do
		if seg == ".." then
			if #out > 0 and out[#out] ~= ".." then
				table.remove(out)
			else
				table.insert(out, seg)
			end
		elseif seg ~= "." then
			table.insert(out, seg)
		end
	end
	local prefix = if string.sub(path, 1, 1) == "/" then "/" else ""
	return prefix .. table.concat(out, "/")
end

local function dirname(path: string): string
	return (string.match(path, "^(.*)/[^/]*$") or ".")
end

local function resolveFile(base: string): string
	for _, candidate in { base .. ".luau", base .. ".lua", base .. "/init.luau", base .. "/init.lua", base } do
		if fs.isFile(candidate) then
			return candidate
		end
	end
	error("bundle: cannot resolve module " .. base)
end

local function stripComments(src: string): string
	src = string.gsub(src, "%-%-%[(=*)%[.-%]%1%]", "")
	src = string.gsub(src, "%-%-[^\n]*", "")
	return src
end

--- Returns one chunk containing `entry` and every file it requires by string path.
function Bundle.Source(entry: string, native: boolean): string
	local order: { string } = {}
	local sources: { [string]: string } = {}
	local deps: { [string]: { [string]: string } } = {}

	local function visit(file: string)
		if sources[file] then
			return
		end
		local src = fs.readFile(file)
		sources[file] = src
		deps[file] = {}
		local isInit = string.match(file, "/init%.luau?$") ~= nil
		local dir = dirname(file)
		for spec in string.gmatch(stripComments(src), 'require%(%s*"([^"]+)"%s*%)') do
			local target
			if string.sub(spec, 1, 6) == "@self/" then
				target = dir .. "/" .. string.sub(spec, 7)
			elseif string.sub(spec, 1, 2) == "./" or string.sub(spec, 1, 3) == "../" then
				target = (if isInit then dirname(dir) else dir) .. "/" .. spec
			else
				error("bundle: unsupported require spec '" .. spec .. "' in " .. file)
			end
			local resolved = resolveFile(normalize(target))
			deps[file][spec] = resolved
			visit(resolved)
		end
		table.insert(order, file)
	end
	visit(normalize(entry))

	local parts = {}
	table.insert(parts, "--!optimize 2")
	if native then
		table.insert(parts, "--!native")
	end
	table.insert(parts, "local tick = os.clock -- shim for Roblox-only globals used by some entropy code")
	table.insert(parts, "local __mods, __cache, __deps = {}, {}, {}")
	table.insert(
		parts,
		"local function __load(id)\n\tlocal c = __cache[id]\n\tif c ~= nil then return c end\n\tlocal d = __deps[id]\n\tc = __mods[id](function(spec) return __load(d[spec]) end)\n\t__cache[id] = c\n\treturn c\nend"
	)
	for _, file in order do
		local depLines = {}
		for spec, target in deps[file] do
			table.insert(depLines, string.format("[%q] = %q", spec, target))
		end
		table.insert(parts, string.format("__deps[%q] = { %s }", file, table.concat(depLines, ", ")))
		local src = sources[file]
		src = string.gsub(src, "\nexport type ", "\ntype ")
		src = string.gsub(src, "^export type ", "type ")
		table.insert(parts, string.format("__mods[%q] = function(require)\n%s\nend", file, src))
	end
	table.insert(parts, string.format("return __load(%q)", order[#order]))
	return table.concat(parts, "\n")
end

--- Loads `entry` as one chunk in the requested mode and returns the module value.
function Bundle.Load(entry: string, native: boolean): any
	local src = Bundle.Source(entry, native)
	local ok, bytecode = pcall(luau.compile, src, { optimizationLevel = 2, debugLevel = 1 })
	if not ok then
		fs.writeFile("bundle_error_dump.luau", src)
		error("bundle compile failed for " .. entry .. ": " .. tostring(bytecode))
	end
	local chunk = luau.load(bytecode, { debugName = entry, codegenEnabled = native })
	return chunk()
end

return Bundle
