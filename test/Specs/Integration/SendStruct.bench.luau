--!nonstrict
-- The benchmark measures direct encoding of scalar structs through the send faces.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- perf-ab --b-set=Mode=Off and lune/bench-run --set=Mode=Off (absent elsewhere)
local MODE = ((_G :: any).SignetBench or {}).Mode or "Integrity"

local MANY = 100
local PER_FRAME = 10 -- each send uses a different one of 100 events

-- Use the benchmark's RelaxLimits configuration from
-- bench/src/Server/SignetConfig.luau.
local RELAX = {
	Server = {
		Limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
			RpcInFlightTotal = 64,
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

local function mixed(t)
	return t.Struct({
		name = t.String(32),
		title = t.Optional(t.String(32)),
		level = t.U16,
		rank = t.U8,
		volume = t.U8,
		sensitivity = t.F32,
		lastMessage = t.Optional(t.String(128)),
	})
end

local function define(Net)
	local t = Net.T
	local defs = {
		MixedDown = Net.ToClient(mixed(t), { Broadcast = "Always" }),
	}
	for i = 1, MANY do
		defs[string.format("Event%03d", i)] = Net.Duplex({ a = t.U16, b = t.F32 })
	end
	return Net.Define("SendStruct", defs, { Audience = "Everyone" })
end

local function trimmed(list: { number }, n: number): number
	local sorted = table.move(list, 1, n, 1, table.create(n))
	table.sort(sorted)
	local from, to = n // 10 + 1, n - n // 10
	local sum = 0
	for i = from, to do
		sum += sorted[i]
	end
	return sum / (to - from + 1)
end

local function hex(b: buffer, from: number, to: number): string
	local parts = table.create(to - from)
	for i = from, to - 1 do
		parts[i - from + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(parts)
end

-- Use the same valid and invalid values in every digest comparison.
local function digestValues(): { any }
	local proxy = setmetatable({}, {
		__index = function(_, k)
			return if k == "a" then 1 else 0.5
		end,
	})
	local locked = setmetatable({ a = 1, b = 2 }, { __metatable = "locked" })
	return {
		{ a = 0, b = 0 },
		{ a = 65535, b = -1.5 },
		{ a = 1, b = 3.4028234e38 },
		{ a = 65536, b = 0 },
		{ a = -1, b = 0 },
		{ a = 1.5, b = 0 },
		{ a = 0 / 0, b = 0 },
		{ a = 1, b = 0 / 0 },
		{ a = 1, b = math.huge },
		{ a = 1, b = 3.5e38 },
		{ a = "5", b = 1 },
		{ a = 1, b = "1.5" },
		{ a = "x", b = 1 },
		{ a = true, b = 1 },
		{ a = {}, b = 1 },
		{ a = 1 },
		{},
		proxy,
		locked,
		setmetatable({ a = 1, b = 2 }, {}),
		"text",
		7,
		false,
	}
end

local function mixedValues(): { any }
	local base = { name = "Ada", level = 7, rank = 3, volume = 80, sensitivity = 0.5 }
	local function with(key, value)
		local v = table.clone(base)
		v[key] = value
		return v
	end
	return {
		base,
		with("title", "Captain"),
		with("lastMessage", string.rep("m", 128)),
		with("name", string.rep("n", 33)),
		with("name", 5),
		with("title", 5),
		with("level", "7"),
		with("sensitivity", 0 / 0),
		with("rank", 256),
		with("name", "bad\255utf8"),
		setmetatable(table.clone(base), {}),
	}
end

return {
	Name = "SendStruct",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local bundle = define(Net)
		local function sim(players: number)
			local s = SignetTest.Loopback(bundle, { Players = players, Seed = 7, Mode = MODE, Config = RELAX })
			local S, C = s.Server, s.As(s.Players[1])
			local manyS, manyC = table.create(MANY), table.create(MANY)
			for i = 1, MANY do
				local name = string.format("Event%03d", i)
				manyS[i], manyC[i] = S[name], C[name]
				S[name].On(function() end)
				for _, player in s.Players do
					s.As(player)[name].On(function() end)
				end
			end
			for _, player in s.Players do
				s.As(player).MixedDown.On(function() end)
			end
			s.Step(5)
			return { Sim = s, S = S, ManyS = manyS, ManyC = manyC }
		end
		local one, ten = sim(1), sim(10)
		local samples = table.create(4096, 0)
		local mixedValue =
			{ name = "Player123", title = "Captain", level = 42, rank = 3, volume = 80, sensitivity = 0.75 }
		local st = {}
		-- Build the pools before timing and select the next entry on each call so
		-- allocation stays outside the measurement.
		local pool, metaPool = table.create(MANY), table.create(MANY)
		for i = 1, MANY do
			pool[i] = { a = i, b = 0.5 }
			metaPool[i] = setmetatable({ a = i, b = 0.5 }, {})
		end
		-- Time PER_FRAME calls together between frames and use the mean as one sample.
		local function timed(n: number, w, call: (number) -> ()): number
			local frames = math.max(1, n // PER_FRAME)
			local i = 0
			for f = 1, frames do
				local t0 = os.clock()
				for _ = 1, PER_FRAME do
					i += 1
					call(i)
				end
				samples[f] = (os.clock() - t0) / PER_FRAME
				w.Sim.Step()
			end
			return trimmed(samples, frames) * n
		end
		function st.FireAll(n: number, w, meta: boolean): number
			local many = w.ManyS
			local values = if meta then metaPool else pool
			return timed(n, w, function(i)
				local k = i % MANY + 1
				many[k].FireAll(values[k])
			end)
		end
		function st.One()
			return one
		end
		function st.Ten()
			return ten
		end
		function st.Client(n: number): number
			local many = one.ManyC
			return timed(n, one, function(i)
				local k = i % MANY + 1
				many[k].Fire(pool[k])
			end)
		end
		function st.Mixed(n: number): number
			local face = one.S.MixedDown
			return timed(n, one, function()
				face.FireAll(mixedValue)
			end)
		end
		-- Compare stream bytes, statuses, LastError and send messages for valid and
		-- invalid values.
		function st.Digest(): string
			local Stream = require(Pkg.Sched.Stream)
			local Compile = require(Pkg.Schema.Compile)
			local t = Net.T
			local out = {}
			local function encodeAll(codec, values)
				for i, v in values do
					for _, cap in { 64, 1 } do
						local s = Stream.New(cap)
						Stream.LastError, Stream.LastBytes = nil, -1
						local status = Stream.Append(s, codec, 300, 2, nil, 0, v)
						local err = Stream.LastError
						table.insert(
							out,
							`{i}/{cap}: {tostring(status)} {if type(err) == "string" then err else type(err)} {Stream.LastBytes} {s.N} {s.Heap} {s.GenericLeft} {hex(
								s.Buf,
								0,
								s.N
							)}`
						)
					end
				end
			end
			for _, dir in { "S2C", "C2S" } do
				encodeAll(
					Compile.Payload(t.Struct({ a = t.U16, b = t.F32 }), { Direction = dir, Path = "D" }),
					digestValues()
				)
				encodeAll(Compile.Payload(mixed(t), { Direction = dir, Path = "M" }), mixedValues())
			end
			-- Studio raises an error for an invalid send, so record the message
			-- alongside successful deliveries.
			local got = {}
			one.Sim.As(one.Sim.Players[1]).Event001.On(function(v)
				table.insert(got, `{v.a},{v.b}`)
			end)
			for i, v in digestValues() do
				local ok, err = pcall(one.ManyS[1].FireAll, v)
				local ok2, err2 = pcall(one.ManyC[1].Fire, v)
				one.Sim.Step()
				table.insert(out, `send {i}: {ok} {tostring(err)} | {ok2} {tostring(err2)}`)
			end
			for i, v in mixedValues() do
				local ok, err = pcall(one.S.MixedDown.FireAll, v)
				one.Sim.Step()
				table.insert(out, `mixed {i}: {ok} {tostring(err)}`)
			end
			table.insert(out, "got " .. table.concat(got, ";"))
			return table.concat(out, "\n")
		end
		return st
	end,
	Cases = {
		{
			Name = "S11 server FireAll struct, 1 player",
			Iterations = 1600,
			Run = function(st, n)
				return st.FireAll(n, st.One(), false)
			end,
		},
		{
			Name = "S11 server FireAll struct, 10 players",
			Iterations = 1600,
			Run = function(st, n)
				return st.FireAll(n, st.Ten(), false)
			end,
		},
		{
			Name = "S11 client Fire struct",
			Iterations = 1600,
			Run = function(st, n)
				return st.Client(n)
			end,
		},
		{
			Name = "S5-like struct with strings, FireAll broadcast",
			Iterations = 1200,
			Run = function(st, n)
				return st.Mixed(n)
			end,
		},
		{
			Name = "S11 server FireAll struct with a metatable (protected path)",
			Iterations = 1600,
			Run = function(st, n)
				return st.FireAll(n, st.One(), true)
			end,
		},
	},
}
