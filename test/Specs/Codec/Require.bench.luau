--!nonstrict
-- This benchmark measures the cost of requiring defines with their codecs.

local DEFINES = 40
local PER_DEFINE = 20
-- Each case needs a fresh world per run. Warm-up plus rounds times
-- iterations must stay below 24.
local POOL = 24

-- Vary leaf parameters across definitions so they do not all share one cached schema.
local function schemaFor(T, i: number): any
	local m = i % 10
	local v = (i // 10) % 40
	if m == 0 then
		return { id = T.U16, amount = T.U8 }
	elseif m == 1 then
		return { target = T.Instance.BasePart, damage = T.U16, crit = T.Bool }
	elseif m == 2 then
		return { position = T.Vector3(), speed = T.F32 }
	elseif m == 3 then
		return { message = T.String(100 + v), channel = T.U8 }
	elseif m == 4 then
		return { slot = T.U8, item = T.Optional(T.U16), count = T.U16, equipped = T.Bool }
	elseif m == 5 then
		return { kind = T.Enum("Melee", "Ranged", "Magic"), charge = T.Float(0, 1 + v % 8, 1 / 255) }
	elseif m == 6 then
		return { ids = T.Array(T.U16, 8 + v) }
	elseif m == 7 then
		return { a = T.U8, b = T.F32, c = T.String(16 + v % 16), d = T.Bool, e = T.Optional(T.U16) }
	elseif m == 8 then
		return { pos = T.Vector3(), rot = T.Vector3(T.Angle), hp = T.U8, alive = T.Bool }
	end
	return { state = { mode = T.U8, flags = T.U8 }, time = T.F64 }
end

-- Each world contains 40 defines of 20 fresh members each.
local function makeWorld(Define, T, names, members)
	local world = table.create(DEFINES)
	local i = 0
	for d = 1, DEFINES do
		local defs = {}
		for m = 1, PER_DEFINE do
			i += 1
			local kind = i % 6
			local spec
			if kind == 0 then
				spec = Define.Spec("ToServer", schemaFor(T, i), nil, { RateLimit = "Action" })
			elseif kind == 1 then
				spec = Define.Spec("ToClient", schemaFor(T, i), nil, nil)
			elseif kind == 2 then
				spec = Define.Spec("Call", schemaFor(T, i), schemaFor(T, i + 3), nil)
			elseif kind == 3 then
				-- A required Instance has no zero value, so skip it for Value.
				spec = Define.Spec("Value", schemaFor(T, if i % 10 == 1 then i + 1 else i))
			elseif kind == 4 then
				spec = Define.Curried("ToServer", function(_slot: number, _speed: number) end, nil)(T.U8, T.F32)
			else
				spec = Define.Spec("Duplex", schemaFor(T, i), nil, nil)
			end
			defs[members[m]] = spec
		end
		world[d] = { Name = names[d], Defs = defs }
	end
	return world
end

local function defineWorld(Define, world)
	Define.Reset()
	for _, entry in world do
		Define.Define(entry.Name, entry.Defs, nil, "ReplicatedStorage.Bench")
	end
end

local function patch(list)
	local saved = {}
	for i, item in list do
		saved[i] = item[1][item[2]]
		item[1][item[2]] = item[3]
	end
	return function()
		for i, item in list do
			item[1][item[2]] = saved[i]
		end
	end
end

local function take(state, name: string)
	local pool = state.Pools[name]
	local n = state.Used[name] + 1
	state.Used[name] = n
	return assert(pool[n], `{name}: world pool exhausted (raise POOL or lower --rounds)`)
end

local function caseFor(name: string, stubs: (state: any) -> { any }, after: ((state: any) -> ())?)
	return {
		Name = name,
		Iterations = 1,
		Run = function(state, iterations)
			for _ = 1, iterations do
				local world = take(state, name)
				local restore = patch(stubs(state))
				local ok, err = pcall(defineWorld, state.Define, world)
				restore()
				assert(ok, err)
				if after then
					after(state)
				end
			end
		end,
	}
end

local function noHash(state)
	local Canon = state.Canon
	return {
		{
			Canon,
			"MemberHash",
			function()
				return 1, 2
			end,
		},
		{
			Canon,
			"DefineHash",
			function()
				return 3, 4
			end,
		},
	}
end

local function noCompile(state)
	local list = noHash(state)
	local codec = state.StubCodec
	table.insert(list, {
		state.Compile,
		"Payload",
		function()
			return codec
		end,
	})
	table.insert(list, {
		state.Compile,
		"Args",
		function()
			return codec
		end,
	})
	table.insert(list, { state.Compile, "CheckMember", function() end })
	table.insert(list, {
		state.Zero,
		"Of",
		function()
			return true, 0
		end,
	})
	table.insert(list, {
		state.Validate,
		"Default",
		function()
			return nil
		end,
	})
	return list
end

local function noNormalize(state)
	local list = noCompile(state)
	table.insert(list, {
		state.Node,
		"Normalize",
		function(value)
			return value
		end,
	})
	return list
end

-- Lazy codecs build plans on first use. Build every current record's plans here.
local function buildPlans(state)
	for _, record in state.Define.All() do
		for _, member in record.Members do
			for _, group in { member.Payload, member.Request, member.Response } do
				for _, codec in group do
					local _ = codec.Private.Plan
				end
			end
		end
	end
end

local NAMES = { "full", "- hash", "- hash, compile", "- hash, compile, normalise", "full + lazy plans" }
local CONSTRUCTED = "full, with schema construction"

return {
	Name = `Require time: {DEFINES * PER_DEFINE} definitions (goal: 5 ms or less)`,
	Setup = function(require)
		local Signet = game:GetService("ReplicatedStorage").Packages.Signet
		local state = {
			Define = require(Signet.Schema.Define),
			T = require(Signet.Schema.T),
			Node = require(Signet.Schema.Node),
			Compile = require(Signet.Schema.Compile),
			Canon = require(Signet.Schema.Canon),
			Validate = require(Signet.Codec.Validate),
			Zero = require(Signet.Codec.Zero),
			StubCodec = { Arity = 1, Size = { MinSize = 1, MaxSize = 1, Refs = 0, MaxRetained = 0 } },
			Pools = {},
			Used = {},
		}
		local names, members = {}, {}
		for d = 1, DEFINES do
			names[d] = `Bench{d}`
		end
		for m = 1, PER_DEFINE do
			members[m] = `Member{m}`
		end
		state.Names, state.MemberNames = names, members
		for _, name in NAMES do
			local pool = table.create(POOL)
			for i = 1, POOL do
				pool[i] = makeWorld(state.Define, state.T, names, members)
			end
			state.Pools[name] = pool
			state.Used[name] = 0
		end
		-- Stub hashing while defining fresh members so the timed case can measure
		-- hashing alone.
		local restore = patch(noHash(state))
		state.HashPool = {}
		state.Used.HashPool = 0
		for i = 1, POOL do
			defineWorld(state.Define, makeWorld(state.Define, state.T, names, members))
			local list = {}
			for _, record in state.Define.All() do
				for _, member in record.Members do
					table.insert(list, member)
				end
			end
			state.HashPool[i] = list
		end
		restore()
		-- Stub the codec to prepare fresh schemas for each direction before timing the
		-- individual stages.
		restore = patch(noCompile(state))
		for _, poolName in { "CompilePool", "SizePool" } do
			local pools = {}
			for i = 1, POOL do
				defineWorld(state.Define, makeWorld(state.Define, state.T, names, members))
				local list = {}
				for _, record in state.Define.All() do
					for _, member in record.Members do
						local function add(dir, single, args)
							table.insert(list, { Dir = dir, Node = single, Args = args, Path = member.FullName })
						end
						local args = if member.Tuple then member.Args else nil
						if member.Kind == "Call" then
							add("C2S", member.RequestSchema, args)
							add("S2C", member.ResponseSchema, nil)
						else
							if member.C2S then
								add("C2S", member.Schema, args)
							end
							if member.S2C then
								add("S2C", member.Schema, args)
							end
						end
					end
				end
				pools[i] = list
			end
			state[poolName] = pools
			state.Used[poolName] = 0
		end
		restore()
		state.Define.Reset()
		state.Size = require(Signet.Schema.Size)
		-- Every mode must produce the exact token digest pinned by FastPaths.spec.
		local T = state.T
		local pinned = state.Canon.Hex(state.Canon.MemberHash({
			Path = "Hit",
			Kind = "ToServer",
			C2S = true,
			S2C = false,
			Tuple = false,
			Schema = state.Node.Normalize({ target = T.Instance.BasePart, damage = T.U16, crit = T.Bool }, "X"),
			Options = table.freeze({
				Delivery = "Reliable",
				Priority = "Normal",
				Broadcast = "Auto",
				Hot = false,
				Chunk = false,
				Cost = 1,
				AllowUnknown = false,
				AllowCustom = false,
				Idempotent = false,
				InFlight = 4,
				RateLimit = { PerSecond = 60, Burst = 120 },
			}),
		} :: any))
		assert(pinned == "e854481af72c07dd", `member hash differs in this mode: {pinned}`)
		return state
	end,
	Cases = {
		caseFor(NAMES[1], function()
			return {}
		end),
		caseFor(NAMES[2], noHash),
		caseFor(NAMES[3], noCompile),
		caseFor(NAMES[4], noNormalize),
		{
			Name = "member hashes only (Canon.MemberHash)",
			Iterations = 1,
			Run = function(state, iterations)
				local memberHash = state.Canon.MemberHash
				for _ = 1, iterations do
					local n = state.Used.HashPool + 1
					state.Used.HashPool = n
					for _, member in assert(state.HashPool[n], "hash pool exhausted") do
						memberHash(member)
					end
				end
			end,
		},
		{
			Name = "eager Compile.Payload / Args only",
			Iterations = 1,
			Run = function(state, iterations)
				local Compile = state.Compile
				for _ = 1, iterations do
					local n = state.Used.CompilePool + 1
					state.Used.CompilePool = n
					for _, item in assert(state.CompilePool[n], "compile pool exhausted") do
						local options = { Direction = item.Dir, Path = item.Path }
						if item.Args then
							Compile.Args(item.Args, options)
						else
							Compile.Payload(item.Node, options)
						end
					end
				end
			end,
		},
		{
			Name = "Size.Of / OfArgs only",
			Iterations = 1,
			Run = function(state, iterations)
				local Size = state.Size
				for _ = 1, iterations do
					local n = state.Used.SizePool + 1
					state.Used.SizePool = n
					for _, item in assert(state.SizePool[n], "size pool exhausted") do
						if item.Args then
							Size.OfArgs(item.Args, item.Dir)
						else
							Size.Of(item.Node, item.Dir)
						end
					end
				end
			end,
		},
		{
			Name = CONSTRUCTED,
			Iterations = 1,
			Run = function(state, iterations)
				for _ = 1, iterations do
					defineWorld(state.Define, makeWorld(state.Define, state.T, state.Names, state.MemberNames))
				end
			end,
		},
		caseFor(NAMES[5], function()
			return {}
		end, buildPlans),
	},
}
