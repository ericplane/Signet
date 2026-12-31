--!strict
-- Loads the game's define modules in the Lune host using its Rojo project tree.

local Paths = require("./Paths")
local Prepass = require("./lib/Prepass")
-- The host uses --!nonstrict, so access its table dynamically.
local makeHost: any = require("../lune/test-host")

export type Realm = "Server" | "Client"

export type Module = {
	Instance: any,
	FullName: string,
	SourcePath: string?,
	Source: string,
}

export type Loaded = {
	Realm: Realm,
	Net: any,
	Internal: any,
	Records: { any }, -- records in registration order
	ModuleOf: { [string]: Module }, -- defining module by define name
	Errors: { string },
	-- Defines registered with another copy of Signet. Each copy has a registry of its
	-- own.
	Elsewhere: { { Define: string, Package: string } },
	-- Packages of another version than Options.Package, stopped before any of their
	-- code ran.
	Mismatched: { { Package: string, Version: string? } },
	-- Requiring a define module in this realm returns its cached value.
	Require: (module: any) -> any,
}

export type World = {
	Host: any,
	Signet: any, -- the package ModuleScript
	Signets: { any }, -- all Signet copies by full name
	Modules: { Module }, -- define modules, sorted by full name
	Rewrites: number, -- pre-pass rewrites applied
	Discovered: boolean, -- found by source text when Options.Defines is absent
	Load: (realm: Realm) -> Loaded,
	LoadSignet: (realm: Realm) -> (any?, any, (any) -> any, string?),
	Find: (path: string) -> any?,
	SignetTest: (loaded: Loaded) -> (any?, { string }),
	Version: () -> string?, -- the chosen package's Version.Package
	VersionOf: (package: any) -> string?,
}

export type Options = {
	Project: string, -- Rojo project file
	-- Instance paths such as ReplicatedStorage.Shared.Net.Combat, or file paths.
	-- Without them the define modules are discovered.
	Defines: { string }?,
	-- The Version.Package that Load accepts. Without it Load accepts any version.
	Package: string?,
}

local World = {}

local HOME = "ReplicatedStorage.Packages.Signet"

local function isSignetPackage(instance: any): boolean
	return instance:IsA("ModuleScript") == true
		and instance:FindFirstChild("Core") ~= nil
		and instance:FindFirstChild("Schema") ~= nil
		and instance:FindFirstChild("Version") ~= nil
end

local function normalizePath(path: string): string
	local out = string.gsub(path, "\\", "/")
	out = string.gsub(out, "^%./", "")
	return string.lower(out)
end

-- Whether the instance lies in an installed package, whose defines are not the game's
-- own.
local function inDependency(instance: any): boolean
	local node = instance.Parent
	while node do
		local name = node.Name
		if name == "_Index" or name == "DevPackages" or name == "ServerPackages" then
			return true
		end
		if name == "Packages" and node.Parent and node.Parent.ClassName ~= "DataModel" then
			-- ReplicatedStorage.Packages holds Wally dependencies.
			return true
		end
		node = node.Parent
	end
	return false
end

--- Extracts the instance path from a chunk name. Roblox gives a path such as
--- "ReplicatedStorage.X.Y". A luau.load chunk wraps it in `[string "..."]` and some
--- loaders add "=" or "@".
function World.ChunkName(name: string): string
	local inner = string.match(name, '^%[string "(.*)"%]$')
	if inner then
		return inner
	end
	return (string.gsub(name, "^[=@]", ""))
end

local function looksLikeDefine(source: string): boolean
	return string.find(source, "[%w_%]%)]%.Define%s*%(") ~= nil
end

--- Opens the mock world for a Rojo project.
function World.Open(options: Options): World
	if not Paths.IsFile(options.Project) then
		error(`Signet: project file {options.Project} not found (--project names your game's Rojo project)`, 0)
	end
	local host = makeHost({ Project = options.Project, RequireJest = false, IsolateModules = true })
	local H = host.H
	local game = host.Game

	-- ReplicatedStorage.Packages.Signet is preferred, otherwise the first package by
	-- full name.
	local signets: { any } = {}
	local function findSignet(): any
		table.clear(signets)
		for _, instance in game:GetDescendants() do
			if isSignetPackage(instance) then
				table.insert(signets, instance)
			end
		end
		table.sort(signets, function(a: any, b: any): boolean
			return a:GetFullName() < b:GetFullName()
		end)
		for _, instance in signets do
			if instance:GetFullName() == HOME then
				return instance
			end
		end
		return signets[1]
	end
	local signet: any = findSignet()
	if signet == nil then
		-- A package project has no DataModel at its root.
		local root = H.Project.Load(options.Project)
		if root and root.ClassName ~= "DataModel" then
			local replicated = game:GetService("ReplicatedStorage")
			local packages = replicated:FindFirstChild("Packages")
			if packages == nil then
				packages = H.NewInstance("Folder")
				packages.Name = "Packages"
				packages.Parent = replicated
			end
			root.Parent = packages
			signet = findSignet()
		end
	end
	local everything = game:GetDescendants()
	if signet == nil then
		error(
			`Signet: no Signet package in {options.Project}'s tree (a ModuleScript with Core, Schema and Version children); run wally install or mount it`,
			0
		)
	end

	local modules: { Module } = {}
	local rewrites = 0
	local wanted: { [string]: string }? = nil
	if options.Defines then
		local set: { [string]: string } = {}
		for _, item in options.Defines do
			set[normalizePath(item)] = item
		end
		wanted = set
	end
	local function inSignet(instance: any): boolean
		for _, package in signets do
			if instance == package or instance:IsDescendantOf(package) then
				return true
			end
		end
		return false
	end
	for _, instance in everything do
		if not instance:IsA("ModuleScript") or inSignet(instance) then
			continue
		end
		local path = H.SourcePaths[instance]
		local fullName = instance:GetFullName()
		local state = rawget(instance, H.STATE)
		local source: string = state.Props.Source or ""
		local rewritten, count = Prepass.Apply(source)
		if count > 0 then
			state.Props.Source = rewritten
			rewrites += count
		end
		local selected: boolean
		if wanted then
			selected = wanted[normalizePath(fullName)] ~= nil or (path ~= nil and wanted[normalizePath(path)] ~= nil)
		else
			selected = not inDependency(instance)
				and string.sub(instance.Name, -6) ~= ".types"
				and looksLikeDefine(rewritten)
		end
		if selected then
			table.insert(modules, { Instance = instance, FullName = fullName, SourcePath = path, Source = rewritten })
			-- The module may require its generated types before they exist, so a
			-- placeholder stands in for them.
			for stem in string.gmatch(rewritten, '%[%s*"([^"]+%.types)"%s*%]') do
				if instance.Parent and instance.Parent:FindFirstChild(stem) == nil then
					local placeholder = H.NewInstance("ModuleScript")
					placeholder.Name = stem
					rawget(placeholder, H.STATE).Props.Source = 'return { DefineHash = "" }'
					placeholder.Parent = instance.Parent
				end
			end
		end
	end
	table.sort(modules, function(a: Module, b: Module): boolean
		return a.FullName < b.FullName
	end)
	if wanted then
		local found: { [string]: boolean } = {}
		for _, module in modules do
			found[normalizePath(module.FullName)] = true
			if module.SourcePath then
				found[normalizePath(module.SourcePath)] = true
			end
		end
		for key, item in wanted do
			if not found[key] then
				error(`Signet: --defines {item} is not a ModuleScript in {options.Project}'s tree`, 0)
			end
		end
	end

	local world: World = {
		Host = host,
		Signet = signet,
		Signets = signets,
		Modules = modules,
		Rewrites = rewrites,
		Discovered = wanted == nil,
		Load = nil :: any,
		LoadSignet = nil :: any,
		Find = nil :: any,
		SignetTest = nil :: any,
		Version = nil :: any,
		VersionOf = nil :: any,
	}

	-- A require scope of its own reads the version without loading the package.
	local versions: { [any]: string | false } = {}
	local function versionOf(package: any): string?
		local known = versions[package]
		if known == nil then
			local ok, version = pcall(host.SignetHost.NewRequireScope(nil), package:FindFirstChild("Version"))
			known = if ok
					and type(version) == "table"
					and type(version.Package) == "string"
				then version.Package
				else false
			versions[package] = known
		end
		return if known then known else nil
	end
	world.VersionOf = versionOf
	world.Version = function(): string?
		return versionOf(signet)
	end

	-- Finds a ModuleScript by instance path such as "ServerScriptService.FuzzSetup" or
	-- by source file path.
	world.Find = function(path: string): any?
		local key = normalizePath(path)
		for _, instance in game:GetDescendants() do
			if instance:IsA("ModuleScript") then
				local source = H.SourcePaths[instance]
				if normalizePath(instance:GetFullName()) == key or (source ~= nil and normalizePath(source) == key) then
					return instance
				end
			end
		end
		return nil
	end

	world.SignetTest = function(loaded: Loaded): (any?, { string })
		local candidates: { any } = {}
		for _, instance in game:GetDescendants() do
			if
				instance:IsA("ModuleScript")
				and instance:FindFirstChild("Loopback") ~= nil
				and instance:FindFirstChild("Fuzz") ~= nil
				and instance:FindFirstChild("Gen") ~= nil
			then
				table.insert(candidates, instance)
			end
		end
		table.sort(candidates, function(a: any, b: any): boolean
			return a:GetFullName() < b:GetFullName()
		end)
		local names: { string } = {}
		for _, candidate in candidates do
			local name: string = candidate:GetFullName()
			table.insert(names, name)
			local sibling = candidate.Parent and candidate.Parent:FindFirstChild("Signet")
			if sibling ~= nil and sibling:IsA("ModuleScript") then
				local ok, value = pcall(loaded.Require, sibling)
				if ok and value == loaded.Net then
					return loaded.Require(candidate), names
				end
			end
		end
		return nil, names
	end

	-- Returns Net, its internals and the scope's require function. Net is nil if the
	-- package fails to load.
	world.LoadSignet = function(realm: Realm): (any?, any, (any) -> any, string?)
		host.SignetHost.SetRealm(realm, nil)
		local scopeRequire = host.SignetHost.NewRequireScope(nil)
		local ok, net = pcall(scopeRequire, signet)
		if ok and net._Internal then
			net._Internal.Env.Override({ Realm = realm, Studio = false, Running = true })
			return net, net._Internal, scopeRequire, nil
		end
		local internal: { [string]: any } = {}
		local parts: { [string]: { string } } = {
			Const = { "Core", "Const" },
			Defaults = { "Core", "Defaults" },
			Version = { "Version" },
			Why = { "Debug", "Why" },
			T = { "Schema", "T" },
		}
		for name, path in parts do
			local node = signet
			for _, segment in path do
				node = node and node:FindFirstChild(segment)
			end
			if node then
				local okPart, value = pcall(scopeRequire, node)
				if okPart then
					internal[name] = value
				end
			end
		end
		return nil, internal, scopeRequire, tostring(net)
	end

	-- Each realm gets a fresh require scope for Signet and the define modules.
	-- Options.Package is checked before any code of a required package runs. A mismatch
	-- on the chosen package leaves Net nil.
	local function loadFrom(realm: Realm): Loaded
		local loaded: Loaded = {
			Realm = realm,
			Net = nil,
			Internal = nil,
			Records = {},
			ModuleOf = {},
			Errors = {},
			Elsewhere = {},
			Mismatched = {},
			Require = nil :: any,
		}
		local expected = options.Package
		local refused: { [any]: boolean } = {}
		local function guard(module: any)
			if expected == nil or table.find(signets, module) == nil or versionOf(module) == expected then
				return
			end
			local name: string = module:GetFullName()
			if not refused[module] then
				refused[module] = true
				table.insert(loaded.Mismatched, { Package = name, Version = versionOf(module) })
			end
			error(`Signet: {name} is {versionOf(module) or "of no readable version"}, not {expected}`, 0)
		end
		host.SignetHost.SetRealm(realm, nil)
		-- The server and client run in separate VMs, so each load needs its own _G and
		-- shared.
		local overlay = { _G = { __SignetHost = host.SignetHost }, shared = {} }
		local scopeRequire, required = host.SignetHost.NewRequireScope(overlay, guard)
		loaded.Require = scopeRequire
		if expected == nil or versionOf(signet) == expected then
			local net = scopeRequire(signet)
			local internal = net._Internal
			if internal and internal.Env then
				internal.Env.Override({ Realm = realm, Studio = false, Running = true })
			end
			loaded.Net, loaded.Internal = net, internal
		end
		for _, module in modules do
			local ok, err = pcall(scopeRequire, module.Instance)
			if not ok then
				table.insert(loaded.Errors, `{module.FullName}: {err}`)
			end
		end
		local records: { any } = {}
		if loaded.Internal then
			local okAll, all = pcall(loaded.Internal.Define.All)
			if okAll then
				records = all
			else
				table.insert(loaded.Errors, `Define.All failed: {all}`)
			end
		end
		local byName: { [string]: Module } = {}
		for _, module in modules do
			byName[module.FullName] = module
		end
		for _, record in records do
			table.insert(loaded.Records, record)
			local module = record.ModuleName and byName[World.ChunkName(record.ModuleName)]
			if module then
				loaded.ModuleOf[record.Name] = module
			end
		end
		-- Each copy that the modules required has a registry to check. Unused copies
		-- stay unloaded.
		for _, package in signets do
			if package ~= signet and required(package) then
				local okThere, there = pcall(function(): { any }
					return scopeRequire(package)._Internal.Define.All()
				end)
				for _, record in if okThere then there else {} do
					table.insert(loaded.Elsewhere, { Define = record.Name, Package = package:GetFullName() })
				end
			end
		end
		return loaded
	end

	-- When all modules register with one other copy of Signet, that copy is loaded and
	-- stays the game's package.
	world.Load = function(realm: Realm): Loaded
		local loaded = loadFrom(realm)
		local first = loaded.Elsewhere[1]
		if #loaded.Records == 0 and first ~= nil then
			for _, entry in loaded.Elsewhere do
				if entry.Package ~= first.Package then
					return loaded
				end
			end
			for _, package in signets do
				if package:GetFullName() == first.Package then
					signet = package
					world.Signet = package
				end
			end
			loaded = loadFrom(realm)
		end
		return loaded
	end
	return world
end

return World
