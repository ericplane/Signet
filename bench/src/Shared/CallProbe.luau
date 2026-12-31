--!strict
-- Times remote-call variants on each peer after library setup, outside the measured
-- pairs.

local RunService = game:GetService("RunService")

local CallProbe = {}

export type Variant = {
	Name: string,
	Bytes: number?,
	Rate: number,
	Fire: ((buffer) -> ())?,
	-- Each timed sample groups Calls engine or Luau calls without a buffer.
	Plain: (() -> ())?,
	Calls: number?,
	Defer: boolean?,
	Absent: string?,
}

CallProbe.METHOD = "per variant one call per 1 / Rate s of Heartbeat time from a thread deferred on Heartbeat, a "
	.. "fresh buffer made (buffer.create + buffer.copy) just before it: Make = os.clock() around those two, Call = "
	.. "os.clock() around the engine call alone, in microseconds (N, mean, nearest-rank median and p90), after one "
	.. "untimed call; on the harness's own remote, whose listeners do nothing. Hash<n>: one "
	.. "EncodingService:ComputeBufferHash (Blake3) over n bytes; Sign<n>: a signed frame's two (the n-byte frame, "
	.. "then 73 bytes); Defer: a Heartbeat callback deferring a parked thread that runs xpcall of an empty function, "
	.. "Call from the callback's entry to the xpcall's return, Xpcall around the xpcall alone; IsResimulating, "
	.. "ServerTimeNow: one RunService:IsResimulating() or workspace:GetServerTimeNow() a timed call, no buffer; their "
	.. "100 rows: 100 calls in one timed call, Empty100 100 calls of an empty function (the floor for those two); "
	.. "Absent: not timed, why"

-- Allow up to this many seconds per variant.
local function bound(seconds: number): number
	return 2 * seconds + 2
end

--- Returns the count, mean and nearest-rank median and p90 in microseconds.
function CallProbe.Summary(us: { number }): { [string]: number }
	local n = #us
	if n == 0 then
		return { N = 0 }
	end
	local sorted = table.clone(us)
	table.sort(sorted)
	local sum = 0
	for _, v in sorted do
		sum += v
	end
	local function pct(p: number): number
		return sorted[math.clamp(math.ceil(n * p), 1, n)]
	end
	local function r(x: number): number
		return math.round(x * 100) / 100
	end
	return { N = n, MeanUs = r(sum / n), P50Us = r(pct(0.5)), P90Us = r(pct(0.9)) }
end

-- Time empty deferred flushes for about the requested number of seconds.
local function runDefer(v: Variant, seconds: number): { [string]: any }
	local want = math.max(1, math.round(seconds * v.Rate))
	local spans, inner = table.create(want), table.create(want)
	local entered, warm, scheduled = 0, false, false
	local function empty() end
	local thread = coroutine.create(function()
		while true do
			coroutine.yield()
			scheduled = false
			local t1 = os.clock()
			xpcall(empty, debug.traceback)
			local t2 = os.clock()
			if warm then
				table.insert(spans, (t2 - entered) * 1e6)
				table.insert(inner, (t2 - t1) * 1e6)
			end
			warm = true
		end
	end)
	coroutine.resume(thread)
	local due, started = 1, 0
	local conn = RunService.Heartbeat:Connect(function(dt: number)
		local t0 = os.clock()
		due += dt * v.Rate
		if due >= 1 and started <= want and not scheduled and coroutine.status(thread) == "suspended" then
			due -= 1
			started += 1
			scheduled = true
			entered = t0
			task.defer(thread, dt)
		end
	end)
	local began = os.clock()
	while #spans < want and os.clock() - began < bound(seconds) do
		task.wait()
	end
	conn:Disconnect()
	pcall(coroutine.close, thread)
	return {
		Rate = v.Rate,
		Call = CallProbe.Summary(spans),
		Xpcall = CallProbe.Summary(inner),
		Failed = if #spans < want then want - #spans else nil,
	}
end

-- Group Calls bufferless calls in each sample for about the requested number of
-- seconds.
local function runPlain(v: Variant, seconds: number): { [string]: any }
	local call = v.Plain :: () -> ()
	call()
	local want = math.max(1, math.round(seconds * v.Rate))
	local calls = table.create(want)
	local function one()
		local t0 = os.clock()
		call()
		table.insert(calls, (os.clock() - t0) * 1e6)
	end
	local due, started = 0, 0
	local conn = RunService.Heartbeat:Connect(function(dt: number)
		due += dt * v.Rate
		if due >= 1 and started < want then
			due -= 1
			started += 1
			task.defer(one)
		end
	end)
	local began = os.clock()
	while #calls < want and os.clock() - began < bound(seconds) do
		task.wait()
	end
	conn:Disconnect()
	return {
		Rate = v.Rate,
		Calls = v.Calls,
		Call = CallProbe.Summary(calls),
		Failed = if #calls < want then want - #calls else nil,
	}
end

-- Each variant yields for roughly the requested number of seconds.
local function runOne(v: Variant, seconds: number): { [string]: any }
	if v.Absent then
		return { Bytes = v.Bytes, Rate = v.Rate, Calls = v.Calls, Absent = v.Absent }
	elseif v.Defer then
		return runDefer(v, seconds)
	elseif v.Plain then
		return runPlain(v, seconds)
	end
	local bytes, fire = v.Bytes :: number, v.Fire :: (buffer) -> ()
	local src = buffer.create(bytes)
	for i = 0, bytes - 1 do
		buffer.writeu8(src, i, i % 251)
	end
	fire(buffer.create(bytes))
	local want = math.max(1, math.round(seconds * v.Rate))
	local calls, makes = table.create(want), table.create(want)
	local function one()
		local t0 = os.clock()
		local b = buffer.create(bytes)
		buffer.copy(b, 0, src, 0, bytes)
		local t1 = os.clock()
		fire(b)
		local t2 = os.clock()
		table.insert(makes, (t1 - t0) * 1e6)
		table.insert(calls, (t2 - t1) * 1e6)
	end
	local due, started = 0, 0
	local conn = RunService.Heartbeat:Connect(function(dt: number)
		due += dt * v.Rate
		if due >= 1 and started < want then
			due -= 1
			started += 1
			task.defer(one)
		end
	end)
	local began = os.clock()
	while #calls < want and os.clock() - began < bound(seconds) do
		task.wait()
	end
	conn:Disconnect()
	return {
		Bytes = bytes,
		Rate = v.Rate,
		Call = CallProbe.Summary(calls),
		Make = CallProbe.Summary(makes),
		Failed = if #calls < want then want - #calls else nil,
	}
end

--- Format one variant for Output.
function CallProbe.Line(v: any): string
	if type(v) == "table" and type(v.Absent) == "string" then
		return `absent: {v.Absent}`
	elseif type(v) ~= "table" or type(v.Call) ~= "table" or (v.Call.N or 0) == 0 then
		return "no calls timed"
	end
	local c = v.Call
	local failed = if v.Failed then `; {v.Failed} not timed` else ""
	if type(v.Xpcall) == "table" then
		return `callback to return median {c.P50Us} us (mean {c.MeanUs}, p90 {c.P90Us}, {c.N} flushes), xpcall alone `
			.. `{v.Xpcall.P50Us or "?"} us{failed}`
	end
	if v.Bytes == nil then
		return `{v.Calls or 1} call(s): median {c.P50Us} us (mean {c.MeanUs}, p90 {c.P90Us}, {c.N} timed){failed}`
	end
	local m = v.Make or {}
	return `{v.Bytes} B: call median {c.P50Us} us (mean {c.MeanUs}, p90 {c.P90Us}, {c.N} calls), buffer made in `
		.. `{m.P50Us or "?"} us{failed}`
end

function CallProbe.Run(variants: { Variant }, seconds: number): { [string]: any }
	local out = {}
	for _, v in variants do
		out[v.Name] = runOne(v, seconds)
	end
	return out
end

local function blake3(): ((buffer) -> buffer, string?)
	local okService, service = pcall(game.GetService, game, "EncodingService")
	if not okService or service == nil then
		return nil :: any, "EncodingService is missing on this engine"
	end
	local okEnum, algorithm = pcall(function()
		return (Enum :: any).HashAlgorithm.Blake3
	end)
	if not okEnum or algorithm == nil then
		return nil :: any, "Enum.HashAlgorithm.Blake3 is missing on this engine"
	end
	local function hash(b: buffer): buffer
		return (service :: any):ComputeBufferHash(b, algorithm)
	end
	local okHash, digest = pcall(hash, buffer.fromstring("abc"))
	if not okHash then
		return nil :: any, `ComputeBufferHash failed: {digest}`
	elseif typeof(digest) ~= "buffer" or buffer.len(digest) ~= 32 then
		return nil :: any, `ComputeBufferHash returned a {typeof(digest)}, not the digest's 32 bytes`
	end
	return hash, nil
end

function CallProbe.EngineVariants(): { Variant }
	local hash, absent = blake3()
	local list: { Variant } = {}
	for _, bytes in { 2048, 147, 73 } do
		table.insert(list, {
			Name = `Hash{bytes}`,
			Bytes = bytes,
			Rate = 20,
			Absent = absent,
			Fire = if hash
				then function(b: buffer)
					hash(b)
				end
				else nil,
		})
	end
	local key, m = buffer.create(32), buffer.create(73)
	for i = 0, 31 do
		buffer.writeu8(key, i, 7 * i + 1)
	end
	local seq = 0
	for _, bytes in { 147, 2048 } do
		table.insert(list, {
			Name = `Sign{bytes}`,
			Bytes = bytes,
			Rate = 20,
			Absent = absent,
			Fire = if hash
				then function(b: buffer)
					local inner = hash(b)
					seq += 1
					buffer.copy(m, 0, key, 0, 32)
					buffer.writeu32(m, 32, seq)
					buffer.writeu32(m, 36, 0)
					buffer.writeu8(m, 40, 2)
					buffer.copy(m, 41, inner, 0, 32)
					hash(m)
				end
				else nil,
		})
	end
	table.insert(list, { Name = "Defer", Rate = 20, Defer = true })
	-- Time the engine calls a flush makes each frame, singly and in groups of 100.
	local okResim = pcall(function()
		return (RunService :: any):IsResimulating()
	end)
	local function resim()
		(RunService :: any):IsResimulating()
	end
	local function serverTime()
		workspace:GetServerTimeNow()
	end
	local function empty() end
	local function times100(f: () -> ()): () -> ()
		return function()
			for _ = 1, 100 do
				f()
			end
		end
	end
	local noResim = if okResim then nil else "RunService:IsResimulating is missing on this engine"
	table.insert(list, { Name = "IsResimulating", Rate = 20, Calls = 1, Plain = resim, Absent = noResim })
	table.insert(
		list,
		{ Name = "IsResimulating100", Rate = 20, Calls = 100, Plain = times100(resim), Absent = noResim }
	)
	table.insert(list, { Name = "ServerTimeNow", Rate = 20, Calls = 1, Plain = serverTime })
	table.insert(list, { Name = "ServerTimeNow100", Rate = 20, Calls = 100, Plain = times100(serverTime) })
	table.insert(list, { Name = "Empty100", Rate = 20, Calls = 100, Plain = times100(empty) })
	return list
end

-- Compare a 150-byte FireServer buffer with S3 frames holding one or a few events.
local CLIENT_BYTES = { 150, 6, 16 }

function CallProbe.ServerVariants(remote: RemoteEvent, player: Player): { Variant }
	local list: { Variant } = {}
	for _, bytes in { 150, 2048 } do
		table.insert(list, {
			Name = `FireClient{bytes}`,
			Bytes = bytes,
			Rate = 20,
			Fire = function(b: buffer)
				remote:FireClient(player, b)
			end,
		})
		table.insert(list, {
			Name = `FireAllClients{bytes}`,
			Bytes = bytes,
			Rate = 20,
			Fire = function(b: buffer)
				remote:FireAllClients(b)
			end,
		})
	end
	for _, v in CallProbe.EngineVariants() do
		table.insert(list, v)
	end
	return list
end

function CallProbe.ClientVariants(remote: RemoteEvent): { Variant }
	local list: { Variant } = {}
	for _, bytes in CLIENT_BYTES do
		table.insert(list, {
			Name = `FireServer{bytes}`,
			Bytes = bytes,
			Rate = 60,
			Fire = function(b: buffer)
				remote:FireServer(b)
			end,
		})
	end
	for _, v in CallProbe.EngineVariants() do
		table.insert(list, v)
	end
	return list
end

--- Allow each client variant its full time limit in seconds.
function CallProbe.ClientBound(seconds: number): number
	return (#CLIENT_BYTES + #CallProbe.EngineVariants()) * bound(seconds)
end

return CallProbe
