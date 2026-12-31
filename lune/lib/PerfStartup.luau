--!nonstrict
-- Measures startup in fresh scopes so earlier cases cannot warm the module cache.
local Bundle = require("../bundle")
local luau = require("@lune/luau")

local PerfStartup = {}

-- Match HOST_NAMES in lune/bundle.luau for globals that differ from Lune's or are
-- absent there.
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

-- Like Bundle.Scope, put the header on the first line after the leading `--!`
-- directives.
local function spliceHeader(source: string, header: string): string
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

-- Match Bundle.Scope's Directive mode by looking for @native before a line comment on
-- each line.
local function hasNativeAttribute(source: string): boolean
	if not string.find(source, "@native", 1, true) then
		return false
	end
	for line in string.gmatch(source, "[^\n]+") do
		local code = string.match(line, "^(.-)%-%-") or line
		if string.find(code, "@native%f[^%w_]") then
			return true
		end
	end
	return false
end

type Prepared = { Source: string, Used: { string }, Codegen: boolean, Name: string }

local preparedByHost = setmetatable({}, { __mode = "k" }) :: any

local function prepare(host: any, module: any, mode: string): Prepared
	local byMode = preparedByHost[host]
	if byMode == nil then
		byMode = {}
		preparedByHost[host] = byMode
	end
	local cache = byMode[mode]
	if cache == nil then
		cache = {}
		byMode[mode] = cache
	end
	local entry = cache[module]
	if entry ~= nil then
		return entry
	end
	local source = (string.gsub(module.Source, "Vector3%.new(%s*%()(%s*)([^%)%s])", "vector.create%1%2%3"))
	local names = table.clone(HOST_NAMES)
	for name in host.H.Datatypes do
		table.insert(names, name)
	end
	local used = {}
	for _, name in names do
		if identifierUsed(source, name) then
			table.insert(used, name)
		end
	end
	local header = "local script, require" .. (if #used > 0 then ", " .. table.concat(used, ", ") else "") .. " = ...; "
	source = spliceHeader(source, header)
	local codegen = false
	if mode == "native" then
		codegen = true
		if not hasNativeDirective(source) then
			source = "--!native\n" .. source
		end
	elseif mode == "studio" then
		codegen = hasNativeDirective(source) or hasNativeAttribute(source)
	end
	entry = { Source = source, Used = used, Codegen = codegen, Name = module:GetFullName() }
	cache[module] = entry
	return entry
end

-- Each fresh scope compiles, loads and runs the modules again. Only the source rewrites
-- are cached per host.
local function freshScope(host: any, mode: string): any
	local H = host.H
	local globals = host.Globals
	local values: { [any]: any } = {}
	local loading: { [any]: boolean } = {}
	local scope = {}
	function scope.Require(module: any): any
		local value = values[module]
		if value ~= nil then
			return value
		end
		if loading[module] then
			error(`Requested module was required recursively: {module:GetFullName()}`, 2)
		end
		loading[module] = true
		local p = prepare(host, module, mode)
		local bytecode = luau.compile(p.Source, { optimizationLevel = 2, debugLevel = 1 })
		local chunk = luau.load(bytecode, { debugName = H.Loader.ChunkName(p.Name), codegenEnabled = p.Codegen })
		local args = table.create(#p.Used)
		for i, name in p.Used do
			args[i] = globals[name]
		end
		local result = chunk(module, function(target)
			if type(target) == "string" then
				target = H.Loader.Resolve(module, target)
			end
			return scope.Require(target)
		end, table.unpack(args, 1, #p.Used))
		loading[module] = nil
		values[module] = result
		return result
	end
	return scope
end

local function schemas(t)
	local Entity = t.Struct({
		id = t.U16,
		pos = t.Vector3(),
		rot = t.Vector3(t.Angle),
		hp = t.U8,
		alive = t.Bool,
		crouching = t.Bool,
		sprinting = t.Bool,
		grounded = t.Bool,
	})
	local Mixed = t.Struct({
		name = t.String(32),
		title = t.Optional(t.String(32)),
		level = t.U16,
		guild = t.Optional(t.Struct({
			name = t.String(32),
			rank = t.U8,
			motto = t.Optional(t.String(64)),
		})),
		settings = t.Struct({
			volume = t.U8,
			sensitivity = t.F32,
			language = t.Optional(t.String(16)),
		}),
		lastMessage = t.Optional(t.String(128)),
	})
	return Entity, Mixed
end

-- Use the bench adapter's Bench define with the shipped limits that RelaxLimits = false
-- selects.
local function defineBench(Net)
	local t = Net.T
	local Entity, Mixed = schemas(t)
	local snapshot = { Broadcast = "Always" }
	return Net.Define("Bench", {
		Entities = Net.ToClient(t.Array(Entity, 128), snapshot),
		Bools = Net.ToClient(t.Array(t.Bool, 1024), snapshot),
		MixedDown = Net.ToClient(Mixed, snapshot),
		MixedUp = Net.ToServer(Mixed),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		Small = Net.ToServerArgs(function(code: number, value: number) end, { Hot = true })(t.U8, t.F32),
		Echo = Net.Call(t.U32, t.U32),
	}, { Audience = "Everyone" })
end

-- Always define Bench and BenchMany. BenchState requires support for LatestKey and
-- delta values.
local function defineAll(Net)
	local t = Net.T
	defineBench(Net)
	local many = {}
	for i = 1, 100 do
		many[string.format("Event%03d", i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	Net.Define("BenchMany", many, { Audience = "Everyone" })
	pcall(Net.Define, "BenchState", {
		Crowd = Net.ToClient(
			t.Struct({ id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }),
			{ Delivery = "Latest", LatestKey = "id" }
		),
		Records = Net.Value(
			t.Map(t.U16, t.Struct({ count = t.U16, level = t.U8, equipped = t.Bool }), 4096),
			{ Delta = true }
		),
	}, { Audience = "Everyone" })
end

local function probeKernel(scope: any, signet: any, mode: string)
	local probe
	if mode == "Off" then
		local core = signet:FindFirstChild("Core")
		probe = core and core:FindFirstChild("Native")
	else
		local folder = signet:FindFirstChild("Security") or signet:FindFirstChild("Crypto")
		probe = folder and folder:FindFirstChild("Select")
		if probe == nil then
			error(
				`PerfStartup: no Select module under Security or Crypto in {signet:GetFullName()}: Mode {mode}'s kernel probe`,
				0
			)
		end
	end
	if probe then
		pcall(function()
			scope.Require(probe).Detect(os.clock)
		end)
	end
end

--- A bench-module-shaped spec ({ Setup, Cases }) for one side's host in a mode (interp,
--- studio, native).
function PerfStartup.Spec(host: any, mode: string): any
	local native = if mode == "studio" then "Directive" else mode == "native"
	local packages = host.Game.ReplicatedStorage
	local signet = packages.Packages.Signet
	local testkit = packages.DevPackages.SignetTest
	-- The profile defaults to Integrity. The perf-ab option --b-set=Mode=Off changes
	-- _G.SignetBench.Mode for every simulation on that side.
	local MODE = ((host.Globals._G :: any).SignetBench or {}).Mode or "Integrity"

	local function fresh(): any
		return freshScope(host, mode)
	end

	local function setup()
		-- Measure a join on a running server with one player so the scope is warm as in
		-- a live game.
		local scope = Bundle.Scope(host, { Native = native })
		probeKernel(scope, signet, MODE)
		local Net = scope.Require(signet)
		local Loopback = scope.Require(testkit.Loopback)
		local sim = Loopback.New(Net, defineBench(Net), { Players = 1, Seed = 7, Mode = MODE })
		sim.Step(5)
		-- Rewrite every module the fresh scopes use once outside the timed interval.
		local first = fresh()
		probeKernel(first, signet, MODE)
		local FirstNet = first.Require(signet)
		defineAll(FirstNet)
		first
			.Require(testkit.Loopback)
			.New(FirstNet, defineBench(FirstNet), { Players = 1, Seed = 7, Mode = MODE })
			.Destroy()
		return { Sim = sim }
	end

	return {
		Name = "Start-up (fresh scopes)",
		Setup = setup,
		Cases = {
			{
				Name = "require(Signet), fresh scope",
				Iterations = 1,
				Run = function(_state, n: number): number
					local total = 0
					for _ = 1, n do
						local scope = fresh()
						local t0 = os.clock()
						scope.Require(signet)
						total += os.clock() - t0
					end
					return total
				end,
			},
			{
				Name = "Net.Define of the bench's definitions, fresh scope",
				Iterations = 1,
				Run = function(_state, n: number): number
					local total = 0
					for _ = 1, n do
						local Net = fresh().Require(signet)
						local t0 = os.clock()
						defineAll(Net)
						total += os.clock() - t0
					end
					return total
				end,
			},
			{
				Name = "Loopback start: runtimes to Ready, 1 player, fresh scope",
				Iterations = 1,
				Run = function(_state, n: number): number
					local total = 0
					for _ = 1, n do
						local scope = fresh()
						local Net = scope.Require(signet)
						local Loopback = scope.Require(testkit.Loopback)
						local bundle = defineBench(Net)
						-- Include the startup probe because Integrity loads the crypto
						-- kernels there.
						local t0 = os.clock()
						probeKernel(scope, signet, MODE)
						local sim = Loopback.New(Net, bundle, { Players = 1, Seed = 7, Mode = MODE })
						total += os.clock() - t0
						sim.Destroy()
					end
					return total
				end,
			},
			{
				Name = "join: AddPlayer to Ready in a running server",
				Iterations = 1,
				Run = function(state, n: number): number
					local sim = state.Sim
					local total = 0
					for _ = 1, n do
						local t0 = os.clock()
						local player = sim.AddPlayer()
						total += os.clock() - t0
						sim.RemovePlayer(player)
						sim.Step(2)
					end
					return total
				end,
			},
		},
	}
end

return PerfStartup
