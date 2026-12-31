--!nonstrict
-- Builds the test host's DataModel using Rojo's project sync rules.
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

return function(H)
	local STATE = H.STATE
	local Enum = H.Enum
	local NIL = H.NIL
	local Project = {}

	H.SourcePaths = setmetatable({}, { __mode = "k" }) -- source file by script instance

	local function join(base: string, path: string): string
		if base == "" or base == "." then
			return path
		end
		if string.match(path, "^%a:[/\\]") or string.sub(path, 1, 1) == "/" then
			return path
		end
		return base .. "/" .. path
	end

	-- Resolve $path relative to the project file with either path separator.
	local function dirname(path: string): string
		local normal = string.gsub(path, "\\", "/")
		return string.match(normal, "^(.*)/[^/]*$") or "."
	end

	-- Rojo accepts JSONC in project files, including comments and trailing commas.
	local function decodeJson(text: string, path: string)
		if string.find(text, "/[/*]") or string.find(text, ",%s*[%]}]") then
			local out, i, n = {}, 1, #text
			while i <= n do
				local c = string.sub(text, i, i)
				local pair = string.sub(text, i, i + 1)
				if c == '"' then
					local j = i + 1
					while j <= n and string.sub(text, j, j) ~= '"' do
						j += if string.sub(text, j, j) == "\\" then 2 else 1
					end
					table.insert(out, string.sub(text, i, j))
					i = j + 1
				elseif pair == "//" then
					i = string.find(text, "\n", i, true) or n + 1
				elseif pair == "/*" then
					local _, stop = string.find(text, "*/", i + 2, true)
					if not stop then
						error(`Rojo project: {path} is not valid JSON: unterminated comment`, 0)
					end
					table.insert(out, " ") -- keep adjacent tokens separate
					i = stop + 1
				else
					if c == "]" or c == "}" then
						local k = #out
						while k > 0 and string.match(out[k], "^%s$") do
							k -= 1
						end
						if out[k] == "," then
							local p = k - 1
							while p > 0 and string.match(out[p], "^%s$") do
								p -= 1
							end
							if out[p] ~= "[" and out[p] ~= "{" then
								table.remove(out, k)
							end
						end
					end
					table.insert(out, c)
					i += 1
				end
			end
			text = table.concat(out)
		end
		local ok, value = pcall(serde.decode, "json", text)
		if not ok then
			error(`Rojo project: {path} is not valid JSON: {string.match(tostring(value), "^[^\n]*")}`, 0)
		end
		return value
	end

	local function readProject(path: string)
		local project = decodeJson(fs.readFile(path), path)
		if type(project) ~= "table" or type(project.tree) ~= "table" then
			error(`Rojo project: {path} is not a Rojo project file (it has no "tree")`, 0)
		end
		return project
	end

	local function globToPattern(glob: string): string
		local out = { "^" }
		local i = 1
		while i <= #glob do
			local c = string.sub(glob, i, i)
			if string.sub(glob, i, i + 2) == "**/" then
				table.insert(out, ".-")
				i += 3
				continue
			elseif string.sub(glob, i, i + 1) == "**" then
				table.insert(out, ".*")
				i += 2
				continue
			elseif c == "*" then
				table.insert(out, "[^/]*")
			elseif c == "?" then
				table.insert(out, "[^/]")
			elseif string.find(c, "[%^%$%(%)%%%.%[%]%+%-]") then
				table.insert(out, "%" .. c)
			else
				table.insert(out, c)
			end
			i += 1
		end
		table.insert(out, "$")
		return table.concat(out)
	end

	-- Each nested project sets its own emitLegacyScripts and inherits its parent's
	-- ignore patterns.
	local function projectContext(project, baseDir: string, outer)
		local ctx = {
			emitLegacyScripts = project.emitLegacyScripts ~= false,
			ignore = if outer then table.clone(outer.ignore) else {},
		}
		for _, glob in project.globIgnorePaths or {} do
			-- Rojo matches paths below the project. A pattern such as "dir/**" skips
			-- the contents but keeps the empty directory.
			for _, candidate in { join(baseDir, glob), glob } do
				table.insert(ctx.ignore, globToPattern(candidate))
			end
		end
		return ctx
	end

	-- Project properties ------------------------------------------------------

	local function findDbProperty(class, key: string)
		local node = class
		while node do
			local prop = node.DbProps[key]
			if prop ~= nil then
				return prop
			end
			node = node.Super
		end
		return nil
	end

	local function isArray(value): boolean
		return type(value) == "table" and #value > 0
	end

	-- Rojo can infer a property's type from values such as [1, 2, 3] or take an
	-- explicit type such as { "Vector3": [1, 2, 3] }.
	local function convertValue(class, key: string, value)
		if type(value) == "table" and not isArray(value) then
			local typeName, inner = next(value)
			if typeName == "Vector3" then
				return vector.create(inner[1], inner[2], inner[3])
			elseif typeName == "Vector2" then
				return roblox.Vector2.new(inner[1], inner[2])
			elseif typeName == "Color3" then
				return roblox.Color3.new(inner[1], inner[2], inner[3])
			elseif typeName == "Color3uint8" then
				return roblox.Color3.fromRGB(inner[1], inner[2], inner[3])
			elseif typeName == "CFrame" then
				local p, o = inner.position, inner.orientation
				return H.CFrame.new(
					p[1],
					p[2],
					p[3],
					o[1][1],
					o[2][1],
					o[3][1],
					o[1][2],
					o[2][2],
					o[3][2],
					o[1][3],
					o[2][3],
					o[3][3]
				)
			elseif typeName == "UDim2" then
				return roblox.UDim2.new(inner[1][1], inner[1][2], inner[2][1], inner[2][2])
			elseif
				typeName == "String"
				or typeName == "Bool"
				or typeName == "Float32"
				or typeName == "Float64"
				or typeName == "Int32"
				or typeName == "Int64"
			then
				return inner
			end
			-- Reflection can identify a numeric enum's type. Keep other values such as
			-- SecurityCapabilities, Tags and Attributes as supplied.
			if typeName == "Enum" then
				local prop = findDbProperty(class, key)
				local datatype = prop and prop.Datatype
				if type(datatype) == "string" and string.sub(datatype, 1, 5) == "Enum." then
					return Enum[string.sub(datatype, 6)]:FromValue(inner) or inner
				end
			end
			return value
		end
		if key == "RunContext" and type(value) == "string" then
			return Enum.RunContext[value]
		end
		local prop = findDbProperty(class, key)
		local datatype = prop and prop.Datatype
		if type(datatype) == "string" then
			if string.sub(datatype, 1, 5) == "Enum." then
				local ok, enum = pcall(function()
					return Enum[string.sub(datatype, 6)]
				end)
				if ok then
					if type(value) == "string" then
						return enum:FromName(value) or value
					elseif type(value) == "number" then
						return enum:FromValue(value) or value
					end
				end
			elseif datatype == "Vector3" and isArray(value) then
				return vector.create(value[1], value[2], value[3])
			elseif datatype == "Vector2" and isArray(value) then
				return roblox.Vector2.new(value[1], value[2])
			elseif datatype == "Color3" and isArray(value) then
				return roblox.Color3.new(value[1], value[2], value[3])
			end
		end
		return value
	end

	local function applyProperties(instance, properties)
		if properties == nil then
			return
		end
		local st = rawget(instance, STATE)
		for key, value in properties do
			if key == "Name" then
				st.Name = value
			else
				local converted = convertValue(st.Class, key, value)
				local ok = pcall(function()
					instance[key] = converted
				end)
				if not ok then
					st.Props[key] = if converted == nil then NIL else converted
				end
			end
		end
	end

	local function applyAttributes(instance, attributes)
		if attributes == nil then
			return
		end
		local st = rawget(instance, STATE)
		for key, value in attributes do
			if type(value) == "table" and not isArray(value) then
				local typeName, inner = next(value)
				if typeName == "Vector3" then
					value = vector.create(inner[1], inner[2], inner[3])
				else
					value = inner
				end
			end
			st.Attributes[key] = value
		end
	end

	local function create(className: string, name: string)
		local class = H.GetClass(className)
		if class == nil then
			error(`Rojo project: unknown class "{className}" for "{name}"`, 0)
		end
		local instance = H.NewInstance(className)
		rawget(instance, STATE).Name = name
		return instance
	end

	local function scriptInstance(className: string, name: string, path: string, runContext: string?)
		local instance = create(className, name)
		local st = rawget(instance, STATE)
		-- Match Rojo by normalising CRLF to LF in script sources.
		st.Props.Source = (string.gsub(fs.readFile(path), "\r\n", "\n"))
		st.SourcePath = path
		H.SourcePaths[instance] = path
		if runContext then
			st.Props.RunContext = Enum.RunContext[runContext]
		end
		return instance
	end

	local function luauLiteral(value, depth: number?): string
		local kind = type(value)
		if kind == "string" then
			return string.format("%q", value)
		elseif kind == "number" then
			if value ~= value then
				return "0/0"
			elseif value == math.huge then
				return "math.huge"
			elseif value == -math.huge then
				return "-math.huge"
			end
			return string.format("%.17g", value)
		elseif kind == "boolean" then
			return tostring(value)
		elseif kind == "table" then
			local parts = {}
			for k, v in value do
				table.insert(parts, `[{luauLiteral(k, (depth or 0) + 1)}] = {luauLiteral(v, (depth or 0) + 1)}`)
			end
			return "{" .. table.concat(parts, ", ") .. "}"
		end
		return "nil"
	end

	local function dataModule(name: string, path: string, value)
		local instance = create("ModuleScript", name)
		local st = rawget(instance, STATE)
		st.Props.Source = "return " .. luauLiteral(value)
		st.SourcePath = path
		H.SourcePaths[instance] = path
		return instance
	end

	-- Model files -------------------------------------------------------------

	-- Converts an @lune/roblox instance from a .rbxm or .rbxmx model into a host
	-- instance.
	local function convertLuneInstance(source)
		local className = source.ClassName
		local instance
		if H.GetClass(className) then
			instance = H.NewInstance(className)
		else
			instance = H.NewInstance("Folder")
		end
		local st = rawget(instance, STATE)
		st.Name = source.Name
		if source:IsA("LuaSourceContainer") then
			local ok, text = pcall(function()
				return source.Source
			end)
			st.Props.Source = if ok then text else ""
		end
		local class = st.Class
		local node = class
		while node do
			for propName in node.DbProps do
				if
					propName ~= "Name"
					and propName ~= "Parent"
					and propName ~= "Source"
					and st.Props[propName] == nil
				then
					local ok, value = pcall(function()
						return source[propName]
					end)
					if ok and value ~= nil and typeof(value) ~= "Instance" then
						st.Props[propName] = H.FromLune(value)
					end
				end
			end
			node = node.Super
		end
		local okAttributes, attributes = pcall(function()
			return source:GetAttributes()
		end)
		if okAttributes then
			for key, value in attributes do
				st.Attributes[key] = H.FromLune(value)
			end
		end
		local okTags, tags = pcall(function()
			return source:GetTags()
		end)
		if okTags then
			for _, tag in tags do
				st.Tags[tag] = true
			end
		end
		for _, child in source:GetChildren() do
			H.Instance.SetParent(convertLuneInstance(child), instance)
		end
		return instance
	end

	local buildPath
	local buildNode

	local function jsonModel(name: string, path: string)
		local function build(node, fallbackName)
			local className = node.className or node.ClassName or "Folder"
			local instance = create(className, node.name or node.Name or fallbackName)
			applyProperties(instance, node.properties or node.Properties)
			applyAttributes(instance, node.attributes or node.Attributes)
			for _, child in node.children or node.Children or {} do
				H.Instance.SetParent(build(child, child.name or child.Name or child.className or "Instance"), instance)
			end
			return instance
		end
		return build(decodeJson(fs.readFile(path), path), name)
	end

	local function readMeta(path: string)
		if fs.isFile(path) then
			return decodeJson(fs.readFile(path), path)
		end
		return nil
	end

	local SCRIPT_SUFFIXES = {
		{ ".server.luau", "Server" },
		{ ".server.lua", "Server" },
		{ ".client.luau", "Client" },
		{ ".client.lua", "Client" },
		{ ".plugin.luau", "Plugin" },
		{ ".plugin.lua", "Plugin" },
		{ ".luau", "Module" },
		{ ".lua", "Module" },
	}

	local function fileInstance(ctx, fileName: string, path: string)
		for _, entry in SCRIPT_SUFFIXES do
			local suffix, kind = entry[1], entry[2]
			if string.sub(fileName, -#suffix) == suffix then
				local name = string.sub(fileName, 1, -#suffix - 1)
				if kind == "Module" then
					return name, scriptInstance("ModuleScript", name, path)
				elseif kind == "Server" or kind == "Plugin" then
					if ctx.emitLegacyScripts then
						return name, scriptInstance("Script", name, path)
					end
					return name, scriptInstance("Script", name, path, kind)
				else
					if ctx.emitLegacyScripts then
						return name, scriptInstance("LocalScript", name, path)
					end
					return name, scriptInstance("Script", name, path, "Client")
				end
			end
		end
		if string.sub(fileName, -10) == ".meta.json" then
			return nil
		elseif string.sub(fileName, -11) == ".model.json" then
			local name = string.sub(fileName, 1, -12)
			return name, jsonModel(name, path)
		elseif string.sub(fileName, -13) == ".project.json" then
			local project = readProject(path)
			local name = project.name or string.sub(fileName, 1, -14)
			local baseDir = dirname(path)
			return name, buildNode(projectContext(project, baseDir, ctx), name, project.tree, nil, baseDir)
		elseif string.sub(fileName, -5) == ".json" then
			local name = string.sub(fileName, 1, -6)
			return name, dataModule(name, path, decodeJson(fs.readFile(path), path))
		elseif string.sub(fileName, -5) == ".toml" then
			local name = string.sub(fileName, 1, -6)
			return name, dataModule(name, path, serde.decode("toml", fs.readFile(path)))
		elseif string.sub(fileName, -4) == ".yml" or string.sub(fileName, -5) == ".yaml" then
			local name = string.match(fileName, "^(.*)%.ya?ml$")
			return name, dataModule(name, path, serde.decode("yaml", fs.readFile(path)))
		elseif string.sub(fileName, -4) == ".txt" then
			local name = string.sub(fileName, 1, -5)
			local instance = create("StringValue", name)
			rawget(instance, STATE).Props.Value = fs.readFile(path)
			return name, instance
		elseif string.sub(fileName, -4) == ".csv" then
			local name = string.sub(fileName, 1, -5)
			return name, create("LocalizationTable", name)
		elseif string.sub(fileName, -5) == ".rbxm" or string.sub(fileName, -6) == ".rbxmx" then
			local name = string.gsub(fileName, "%.rbxmx?$", "")
			local roots = roblox.deserializeModel(fs.readFile(path))
			if #roots ~= 1 then
				local folder = create("Folder", name)
				for _, root in roots do
					H.Instance.SetParent(convertLuneInstance(root), folder)
				end
				return name, folder
			end
			local instance = convertLuneInstance(roots[1])
			rawget(instance, STATE).Name = name
			return name, instance
		end
		return nil
	end

	-- Directory contents ------------------------------------------------------

	local function ignored(ctx, path: string): boolean
		for _, pattern in ctx.ignore do
			if string.match(path, pattern) then
				return true
			end
		end
		return false
	end

	local INIT_FILES = {
		["init.luau"] = true,
		["init.lua"] = true,
		["init.server.luau"] = true,
		["init.server.lua"] = true,
		["init.client.luau"] = true,
		["init.client.lua"] = true,
		["init.meta.json"] = true,
	}

	local function populate(ctx, instance, dir: string)
		local names = fs.readDir(dir)
		table.sort(names)
		local metas = {}
		for _, entry in names do
			local path = dir .. "/" .. entry
			if ignored(ctx, path) then
				continue
			end
			if INIT_FILES[entry] then
				continue
			end
			if fs.isDir(path) then
				local child = buildPath(ctx, entry, path)
				if child then
					H.Instance.SetParent(child, instance)
				end
			else
				local name, child = fileInstance(ctx, entry, path)
				if child then
					metas[name] = child
					H.Instance.SetParent(child, instance)
				end
			end
		end
		for name, child in metas do
			local meta = readMeta(dir .. "/" .. name .. ".meta.json")
			if meta then
				applyProperties(child, meta.properties)
				applyAttributes(child, meta.attributes)
			end
		end
	end

	-- Builds the instance for a filesystem path.
	function buildPath(ctx, name: string, path: string)
		if fs.isFile(path) then
			local _, instance = fileInstance(ctx, string.match(path, "([^/]+)$"), path)
			if instance == nil then
				error(`Rojo project: cannot sync file {path}`, 0)
			end
			rawget(instance, STATE).Name = name
			return instance
		end
		if not fs.isDir(path) then
			return nil
		end
		local nested = path .. "/default.project.json"
		if fs.isFile(nested) then
			local project = readProject(nested)
			-- A project supplies its own name. For a $path node, buildNode sets the
			-- name.
			local instance =
				buildNode(projectContext(project, path, ctx), project.name or name, project.tree, nil, path)
			return instance
		end
		local instance = nil
		local initScripts = {
			{ "init.server.luau", "Server" },
			{ "init.server.lua", "Server" },
			{ "init.client.luau", "Client" },
			{ "init.client.lua", "Client" },
			{ "init.luau", "Module" },
			{ "init.lua", "Module" },
		}
		for _, entry in initScripts do
			local initPath = path .. "/" .. entry[1]
			if fs.isFile(initPath) then
				local _, script = fileInstance(ctx, name .. string.sub(entry[1], 5), initPath)
				instance = script
				break
			end
		end
		local meta = readMeta(path .. "/init.meta.json")
		if instance == nil then
			instance = create(meta and (meta.className or meta.ClassName) or "Folder", name)
		end
		rawget(instance, STATE).Name = name
		if meta then
			applyProperties(instance, meta.properties)
			applyAttributes(instance, meta.attributes)
		end
		populate(ctx, instance, path)
		return instance
	end

	-- Project nodes -----------------------------------------------------------

	-- Rojo infers a missing $className from the node's name and parent. That is how
	-- `rojo init` declares services.
	local function inferredClass(name: string, parent): string?
		if parent == H.Game then
			local class = H.GetClass(name)
			return if class and class.Tags.Service then name else nil
		elseif parent and parent.ClassName == "StarterPlayer" then
			return if name == "StarterPlayerScripts" or name == "StarterCharacterScripts" then name else nil
		elseif parent and parent.ClassName == "Workspace" and name == "Terrain" then
			return name
		end
		return nil
	end

	function buildNode(ctx, name: string, node, parent, baseDir: string)
		local className = node["$className"] or inferredClass(name, parent)
		local pathSpec = node["$path"]
		local path = nil
		if type(pathSpec) == "table" then
			path = pathSpec.optional
		elseif type(pathSpec) == "string" then
			path = pathSpec
		end
		local instance = nil
		local isService = false
		if className == "DataModel" then
			instance = H.Game
		elseif className and parent == H.Game then
			local class = H.GetClass(className)
			if class and class.Tags.Service then
				instance = H.Game:GetService(className)
				isService = true
			end
		end
		if instance == nil and className and parent then
			-- Default service children may already exist. Merge only when both name and
			-- class match.
			local existing = parent:FindFirstChild(name)
			if existing and existing.ClassName == className then
				instance = existing
			end
		end
		if path then
			local full = join(baseDir, path)
			if fs.isFile(full) or fs.isDir(full) then
				-- The path supplies the initial class. Only a Folder takes the class
				-- specified by the node.
				local built = buildPath(ctx, name, full)
				if className == nil or built.ClassName ~= "Folder" then
					instance, isService = built, false
				else
					instance = instance or create(className, name)
					for _, child in built:GetChildren() do
						H.Instance.SetParent(child, instance)
					end
					for key, value in rawget(built, STATE).Attributes do
						rawget(instance, STATE).Attributes[key] = value
					end
				end
			elseif type(pathSpec) ~= "table" then
				error(`Rojo project: $path "{full}" does not exist (node "{name}")`, 0)
			elseif className == nil then
				-- Rojo omits a missing optional $path when there is nothing else to
				-- build.
				return nil
			end
		end
		if instance == nil then
			if className == nil then
				error(`Rojo project: node "{name}" needs $className or $path`, 0)
			end
			instance = create(className, name)
		end
		if not isService and instance ~= H.Game then
			rawget(instance, STATE).Name = name
		end
		applyProperties(instance, node["$properties"])
		applyAttributes(instance, node["$attributes"])
		for key, child in node do
			if string.sub(key, 1, 1) ~= "$" then
				buildNode(ctx, key, child, instance, baseDir)
			end
		end
		if parent and instance ~= H.Game and rawget(instance, STATE).Parent ~= parent then
			H.Instance.SetParent(instance, parent)
		end
		return instance
	end

	--- Loads a DataModel project into the host. For other projects, returns the root
	--- instance.
	function Project.Load(projectPath: string)
		local project = readProject(projectPath)
		local baseDir = dirname(projectPath)
		local ctx = projectContext(project, baseDir)
		if project.name and project.tree["$className"] == "DataModel" then
			rawget(H.Game, STATE).Name = project.name
		end
		return buildNode(ctx, project.name or "Project", project.tree, nil, baseDir)
	end

	--- Fills the DataModel from a place that Rojo built.
	function Project.LoadPlace(placePath: string)
		for _, service in roblox.deserializePlace(fs.readFile(placePath)):GetChildren() do
			local class = H.GetClass(service.ClassName)
			if class and class.Tags.Service then
				local target = H.Game:GetService(service.ClassName)
				for _, child in service:GetChildren() do
					H.Instance.SetParent(convertLuneInstance(child), target)
				end
			end
		end
	end

	H.Project = Project
	return Project
end
