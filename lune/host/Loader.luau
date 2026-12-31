--!nonstrict
-- Resolves instance and relative-path requires in the test host's module tree.
local luau = require("@lune/luau")
local task = require("@lune/task")

return function(H)
	local STATE = H.STATE
	local Loader = {}

	local function fail(message: string, level: number?)
		error(message, (level or 1) + 1)
	end

	local COMPILE_OPTIONS = { optimizationLevel = 2, debugLevel = 1 }

	local compiled: { [string]: string } = {} -- source cache across spec loads

	-- Compile at Roblox's optimisation level before loading the chunk.
	local function loadChunk(source: string, options: { [string]: any }): any
		local bytecode = compiled[source]
		if bytecode == nil then
			local ok, result = pcall(luau.compile, source, COMPILE_OPTIONS)
			if not ok then
				return luau.load(source, options)
			end
			bytecode = result
			compiled[source] = result
		end
		return luau.load(bytecode, options)
	end

	-- Modules also need the host's globals and any replacements Jest installs.
	local OWN: { [string]: any } = {
		assert = assert,
		bit32 = bit32,
		buffer = buffer,
		coroutine = coroutine,
		error = error,
		getmetatable = getmetatable,
		ipairs = ipairs,
		math = math,
		next = next,
		pairs = pairs,
		pcall = pcall,
		rawequal = rawequal,
		rawget = rawget,
		rawlen = rawlen,
		rawset = rawset,
		select = select,
		setmetatable = setmetatable,
		string = string,
		table = table,
		tonumber = tonumber,
		tostring = tostring,
		type = type,
		unpack = unpack,
		utf8 = utf8,
		vector = vector,
		xpcall = xpcall,
	}
	local hostNames: { string }? = nil

	-- Specs catch the warnings of these modules by changing their environments.
	local KEEPS_ENVIRONMENT = { "SignetGuards$", "Signet%.Core%.Signal$", "Signet%.Features%.Log$" }

	local function keepsEnvironment(name: string): boolean
		for _, pattern in KEEPS_ENVIRONMENT do
			if string.find(name, pattern) then
				return true
			end
		end
		return false
	end

	-- A separate Jest environment per module disables Luau's fast builtin calls and
	-- makes global lookups cross three tables. This slows the suite severalfold and
	-- differs from Roblox. Run eligible modules in Lune's environment with host names
	-- and replacements bound as locals before the first line of code.
	type Quick = { [string]: { Bytecode: string, Names: { string } } | false }
	local quickBy: { [string]: Quick } = {}
	local isQuick: { [string]: boolean } = {}
	-- Return the chunk and its local names, or nil and an empty list for a module that
	-- needs its own environment.
	local function quickChunk(source: string, name: string, debugName: string, replaced: { string }): (any, { string })
		if H.IsolateModules or keepsEnvironment(name) then
			return nil, {}
		end
		local by = table.concat(replaced, " ")
		local quick = quickBy[by]
		if quick == nil then
			quick = {}
			quickBy[by] = quick
		end
		local entry = quick[source]
		if entry == nil then
			entry = false
			if hostNames == nil then
				hostNames = { "os", "DateTime", "plugin" }
				for key, value in H.Globals do
					if OWN[key] ~= value and key ~= "os" and key ~= "DateTime" and key ~= "require" then
						table.insert(hostNames, key)
					end
				end
				table.sort(hostNames)
			end
			if not string.find(source, "[gs]etfenv") then
				local names = { "script", "require" }
				for _, list in { hostNames :: { string }, replaced } do
					for _, key in list do
						if string.find(source, "%f[%w_]" .. key .. "%f[^%w_]") then
							table.insert(names, key)
						end
					end
				end
				local at = 1 -- after the leading --! directives
				while true do
					local _, stop = string.find(source, "^%s*%-%-![^\n]*\n", at)
					if stop == nil then
						break
					end
					at = stop + 1
				end
				local head = `local {table.concat(names, ", ")} = ...; `
				local ok, bytecode = pcall(
					luau.compile,
					string.sub(source, 1, at - 1) .. head .. string.sub(source, at),
					COMPILE_OPTIONS
				)
				if ok then
					entry = { Bytecode = bytecode, Names = names }
				end
			end
			quick[source] = entry
		end
		if not entry then
			return nil, {}
		end
		local chunk = luau.load(entry.Bytecode, { debugName = debugName })
		isQuick[debug.info(chunk, "s")] = true
		return chunk, entry.Names
	end

	--- A leading equals sign makes Lune report the instance path verbatim in
	--- diagnostics.
	function Loader.ChunkName(fullName: string): string
		return "=" .. fullName
	end

	--- A quick module shares Lune's environment. Changing it would miss the module's
	--- locals, and even reading it disables fast builtin calls for the rest of the run.
	function Loader.GetEnvironment(target: any): any
		if type(target) == "function" then
			local name = debug.info(target, "s")
			if isQuick[name] then
				error(
					`getfenv: {name} has no environment of its own (see KEEPS_ENVIRONMENT in lune/host/Loader.luau)`,
					2
				)
			end
			return getfenv(target)
		end
		local level = if target == nil then 1 else target
		return getfenv(if level == 0 then 0 else level + 1)
	end

	--- Resolves a string require from `script` to an Instance using Roblox's rules.
	function Loader.Resolve(script, path: string)
		local parts = string.split(path, "/")
		local first = parts[1]
		local current
		local startIndex = 2
		if first == "@self" then
			current = script
		elseif first == "@game" then
			current = H.Game
		elseif first == "." then
			current = script.Parent
		elseif first == ".." then
			current = script.Parent and script.Parent.Parent
		else
			fail(`require path must start with "./", "../", "@self" or "@game" (got "{path}")`, 3)
		end
		if current == nil then
			fail(`could not resolve require path "{path}" from {script:GetFullName()}: no parent`, 3)
		end
		for i = startIndex, #parts do
			local part = parts[i]
			if part == "" then
				continue
			elseif part == ".." then
				current = current.Parent
				if current == nil then
					fail(`could not resolve require path "{path}" from {script:GetFullName()}`, 3)
				end
			elseif current == H.Game and i == 2 and first == "@game" then
				current = H.FindService(part) or current:FindFirstChild(part)
				if current == nil then
					fail(`could not resolve require path "{path}": no service "{part}"`, 3)
				end
			else
				local nextInstance = current:FindFirstChild(part)
				if nextInstance == nil then
					-- Roblox accepts a trailing extension in string requires.
					local stripped = string.gsub(part, "%.luau?$", "")
					nextInstance = current:FindFirstChild(stripped)
				end
				if nextInstance == nil then
					fail(`could not resolve require path "{path}" from {script:GetFullName()}: "{part}" not found`, 3)
				end
				current = nextInstance
			end
		end
		return current
	end

	local Scope = {}
	Scope.__index = Scope

	--- Creates a scope with its own module cache and optional global overrides. A guard
	--- may raise before a module first loads to refuse it.
	function Loader.NewScope(globalsOverlay, guard)
		return setmetatable({ Cache = {}, Overlay = globalsOverlay, Guard = guard }, Scope)
	end

	function Scope:Environment(script)
		local env = table.clone(H.Globals)
		if self.Overlay then
			for key, value in self.Overlay do
				env[key] = value
			end
		end
		env.script = script
		env.require = self:RequireFrom(script)
		return env
	end

	function Scope:RequireFrom(script)
		return function(target)
			if type(target) == "string" then
				if script == nil then
					error("string requires need a calling script", 2)
				end
				target = Loader.Resolve(script, target)
			end
			return self:Require(target)
		end
	end

	function Scope:Require(module)
		if H.Parallel then
			-- Roblox refuses even cached modules during a parallel phase. The host
			-- supplies its own error text.
			error("require can not be used during the parallel phase", 3)
		elseif not H.IsInstance(module) then
			error("Attempted to call require with invalid argument(s).", 3)
		end
		local cache = self.Cache
		local entry = cache[module]
		if entry then
			if entry.Loading then
				error(`Requested module was required recursively: {module:GetFullName()}`, 3)
			elseif entry.Failed then
				error(entry.Error, 3)
			end
			return entry.Value
		end
		local st = rawget(module, STATE)
		if st.ClassName ~= "ModuleScript" then
			error(`Attempted to call require with invalid argument(s): {module:GetFullName()} is a {st.ClassName}`, 3)
		end
		if self.Guard then
			self.Guard(module)
		end
		entry = { Loading = true }
		cache[module] = entry
		local name = module:GetFullName()
		local source = st.Code or st.Props.Source or ""
		local env = self:Environment(module)
		local replaced = {}
		if self.Overlay then
			for key in self.Overlay do
				if OWN[key] ~= nil or H.Globals[key] == nil then
					table.insert(replaced, key)
				end
			end
			table.sort(replaced)
		end
		local okLoad, chunk, names = pcall(quickChunk, source, name, Loader.ChunkName(name), replaced)
		if okLoad and chunk ~= nil then
			local values = table.create(#names)
			for i, key in names do
				values[i] = env[key]
			end
			local inner = chunk
			chunk = function()
				return inner(table.unpack(values, 1, #names))
			end
		else
			okLoad, chunk = pcall(loadChunk, source, {
				debugName = Loader.ChunkName(name),
				environment = env,
				injectGlobals = true,
			})
		end
		if not okLoad then
			entry.Loading = false
			entry.Failed = true
			entry.Error = `Requested module failed to compile: {name}: {string.match(tostring(chunk), "^[^\n]*")}`
			error(entry.Error, 3)
		end
		local results = table.pack(xpcall(chunk, function(message)
			return debug.traceback(tostring(message), 2)
		end))
		entry.Loading = false
		if not results[1] then
			entry.Failed = true
			entry.Error = `Requested module experienced an error while loading: {name}\n{results[2]}`
			error(entry.Error, 3)
		end
		if results.n ~= 2 then
			entry.Failed = true
			entry.Error = `Module code did not return exactly one value: {name}`
			error(entry.Error, 3)
		end
		entry.Value = results[2]
		return entry.Value
	end

	--- Compiles source like loadstring in a shared environment without script.
	function Loader.LoadString(source: string, chunkName: string?)
		local okQuick, inner, names = false, nil, {}
		-- Jest gives the module a ReplicatedStorage chunk name.
		if chunkName ~= nil and string.find(chunkName, "^ReplicatedStorage%.") then
			okQuick, inner, names = pcall(quickChunk, source, chunkName, chunkName, {})
		end
		if okQuick and inner ~= nil then
			local fenv, unpack = getfenv, table.unpack
			local function chunk()
				local env: any = fenv(1) -- environment set by Jest
				local values = {}
				for i, key in names do
					values[i] = env[key]
				end
				return inner(unpack(values, 1, #names))
			end
			return setfenv(chunk, table.clone(H.Globals))
		end
		local ok, result = pcall(loadChunk, source, {
			debugName = chunkName or "loadstring",
			environment = table.clone(H.Globals),
			injectGlobals = true,
		})
		if ok then
			return result
		end
		return nil, tostring(result)
	end

	--- Starts a Script or LocalScript in a new thread with its own `script` and
	--- `require` and the default scope's cache.
	function Loader.RunScript(script)
		local st = rawget(script, STATE)
		if not st.Class.Is.BaseScript then
			error(`RunScript expects a Script or LocalScript, got {st.ClassName}`, 2)
		end
		local chunk = loadChunk(st.Code or st.Props.Source or "", {
			debugName = Loader.ChunkName(script:GetFullName()),
			environment = Loader.Default:Environment(script),
			injectGlobals = true,
		})
		return task.spawn(chunk)
	end

	Loader.Default = Loader.NewScope(nil)
	H.Loader = Loader
	return Loader
end
