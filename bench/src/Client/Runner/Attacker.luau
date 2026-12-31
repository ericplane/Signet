--!nonstrict
-- Handles security-suite steps on the participating client and returns each result over
-- the control remote.

local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Bench = game:GetService("ReplicatedStorage"):WaitForChild("Bench")
local Attack = require(Bench:WaitForChild("Shared"):WaitForChild("Attack"))
local LogSource = require(Bench:WaitForChild("Shared"):WaitForChild("LogSource"))

local Attacker = {}

local env: any = nil
local prepared: any = nil
local cases: { Attack.Case }? = nil
local handed: { any } = {}
local logs =
	{ Errors = 0, Warnings = 0, OtherErrors = 0, OtherWarnings = 0, Last = nil :: string?, Before = nil :: string? }

local function short(err: any): string
	local text = tostring(err)
	return string.sub(string.match(text, "^[^\n]*") or text, 1, 200)
end

local function frames(n: number)
	for _ = 1, n do
		RunService.Heartbeat:Wait()
	end
end

local function api(): any
	local a = env.Active.Api
	assert(a, "the library is not set up on this client")
	return a
end

local function marks()
	return {
		Flush = env.Active.FlushErrors or 0,
		Errors = logs.Errors,
		Warnings = logs.Warnings,
		OtherErrors = logs.OtherErrors,
		OtherWarnings = logs.OtherWarnings,
	}
end

local function since(m, reply)
	reply.FlushErrors = (env.Active.FlushErrors or 0) - m.Flush
	reply.ClientErrors = logs.Errors - m.Errors
	reply.ClientWarnings = logs.Warnings - m.Warnings
	reply.OtherClientErrors = logs.OtherErrors - m.OtherErrors
	reply.OtherClientWarnings = logs.OtherWarnings - m.OtherWarnings
	if reply.ClientErrors > 0 then
		reply.LastClientError = logs.Last
	end
end

local function sendNormal(kind: string?)
	local a = api()
	if kind == "Mixed" then
		a.SendMixed(Attack.NormalMixed(env.Config))
	else
		a.SendSmall(Attack.NORMAL, Attack.NORMAL_VALUE)
	end
end

local function unpackCalls(list: any): { any }
	local out = {}
	if type(list) ~= "table" then
		return out
	end
	for _, c in list do
		if type(c) == "table" and typeof(c.Remote) == "Instance" then
			local args, n = Attack.UnpackArgs(c.Args)
			table.insert(out, { Remote = c.Remote, Args = args, N = n })
		end
	end
	return out
end

local Steps = {}

function Steps.Begin(msg, reply)
	local A = env.Active
	local st = env.Libs[msg.Lib]
	A.Lib = msg.Lib
	A.Api = if st and st.Ok then st.Api else nil
	A.Scenario = env.Scenarios.ById[msg.Scenario]
	A.Sending, A.Counting, A.MeasuringSends = false, false, false
	A.Validation, A.ValidationEcho = nil, nil
	A.FrameLabel = `Bench/{msg.Lib}/{msg.Scenario}/Attack`
	-- Rebind after the library connects its frame handlers to preserve frame order.
	env.Tick:Rebind()
	reply.Ready = A.Api ~= nil
	env.Status(
		if msg.Bystander
			then `{msg.Lib} / {msg.Scenario}: another client attacks; this one checks the library still serves it`
			else `{msg.Lib} / {msg.Scenario}: this client attacks (security suite)`
	)
end

function Steps.Case(msg, reply)
	cases = cases or Attack.Cases(env.Config)
	local case = (cases :: any)[msg.Index]
	assert(case, `no case {msg.Index}`)
	local m = marks()
	local ok, err = pcall(function()
		local a = api()
		if case.Kind == "Small" then
			a.SendSmall(case.Code, case.Value)
		else
			table.insert(handed, case.Value)
			a.SendMixed(case.Value)
		end
	end)
	if not ok then
		reply.SendError = short(err)
	end
	frames(2)
	since(m, reply)
	local okCanary, errCanary = pcall(sendNormal, case.Kind)
	if not okCanary then
		reply.CanaryError = short(errCanary)
	end
	frames(1)
end

function Steps.Normal(msg, reply)
	local sent, errors = 0, 0
	for _ = 1, msg.Count or 1 do
		local ok, err = pcall(sendNormal, msg.Kind)
		if ok then
			sent += 1
		else
			errors += 1
			reply.LastError = short(err)
		end
		RunService.Heartbeat:Wait()
	end
	reply.Sent, reply.Errors = sent, errors
end

function Steps.Capture(_msg, reply)
	local ok, err = pcall(function()
		api().SendSmall(Attack.CAPTURE, Attack.CAPTURE_VALUE)
	end)
	if not ok then
		reply.Error = short(err)
	end
end

function Steps.Prepare(msg, reply)
	local t0 = os.clock()
	local calls = {}
	if msg.Plan == "Replay" then
		local unit = unpackCalls(msg.Calls)
		assert(#unit > 0, "the captured calls did not reach this client")
		for _ = 1, msg.Count do
			for _, c in unit do
				table.insert(calls, c)
			end
		end
	elseif msg.Plan == "ApiReplay" then
		-- X2 repeats the same legitimate message through the library's client function.
		for _ = 1, msg.Count do
			table.insert(calls, { Api = true, Kind = "Small", Code = Attack.CAPTURE, Value = Attack.CAPTURE_VALUE })
		end
	elseif msg.Plan == "Garbage" then
		local remotes = {}
		local items = if type(msg.Remotes) == "table" then msg.Remotes else {}
		local perRemote = table.create(#items, 0)
		for i, item in items do
			if type(item) == "table" and typeof(item.V) == "Instance" then
				table.insert(remotes, { Index = i, Remote = item.V })
			end
		end
		assert(#remotes > 0, "none of the library's remotes reached this client")
		-- Libraries have different numbers of remotes, so all use the same set of
		-- Instances.
		local instances: { Instance } = { Workspace, Players.LocalPlayer, game:GetService("ReplicatedStorage") }
		local captured = unpackCalls(msg.Calls)
		local rng, rngMsg = Random.new(msg.Seed), Random.new(msg.Seed + 7919)
		for i = 1, msg.Count do
			local slot = remotes[(i - 1) % #remotes + 1]
			local _kind, args, n = Attack.Garbage(rng, rngMsg, i, captured, instances)
			table.insert(calls, { Remote = slot.Remote, Args = args, N = n })
			perRemote[slot.Index] += 1
		end
		reply.PerRemote = perRemote
	elseif msg.Plan == "Oversize" then
		assert(typeof(msg.Remote) == "Instance", "the target remote did not reach this client")
		for i = 1, msg.Count do
			local _kind, value = Attack.Oversize(msg.Seed, i, msg.Bytes)
			table.insert(calls, { Remote = msg.Remote, Args = { value }, N = 1 })
		end
	elseif msg.Plan == "Bomb" then
		local bomb = Attack.BOMBS[msg.Index]
		assert(bomb, `no bomb {msg.Index}`)
		local rng = Random.new(msg.Seed)
		local message, embedded = Attack.MessageOf(unpackCalls(msg.Calls))
		if bomb.Message then
			reply.Embedded = embedded
		end
		for _ = 1, msg.Repeats do
			local value = bomb.Build(rng, message)
			if msg.Route == "Api" then
				table.insert(calls, { Api = true, Value = Attack.BombCarrier(env.Config, value) })
			else
				assert(typeof(msg.Remote) == "Instance", "the target remote did not reach this client")
				table.insert(calls, { Remote = msg.Remote, Args = { value }, N = 1 })
			end
		end
	else
		error(`unknown plan {msg.Plan}`)
	end
	prepared = calls
	reply.Count = #calls
	reply.PrepareMs = (os.clock() - t0) * 1000
end

function Steps.Fire(msg, reply)
	local calls = prepared
	assert(calls, "nothing prepared")
	local total = #calls
	local seconds = msg.Seconds or 0
	local m = marks()
	local fired, errors = 0, 0
	local a = env.Active.Api
	local t0 = os.clock()
	while fired < total do
		local elapsed = os.clock() - t0
		local target = if seconds <= 0 then total else math.min(total, math.floor(total * elapsed / seconds) + 1)
		while fired < target do
			fired += 1
			local c = calls[fired]
			local ok, err
			if c.Api and c.Kind == "Small" then
				ok, err = pcall(a.SendSmall, c.Code, c.Value)
			elseif c.Api then
				table.insert(handed, c.Value)
				ok, err = pcall(a.SendMixed, c.Value)
			else
				ok, err = pcall(c.Remote.FireServer, c.Remote, table.unpack(c.Args, 1, c.N))
			end
			if not ok then
				errors += 1
				reply.LastError = short(err)
			end
		end
		if fired < total then
			RunService.Heartbeat:Wait()
		end
	end
	reply.Seconds = os.clock() - t0
	reply.Fired, reply.Errors = fired, errors
	frames(2)
	since(m, reply)
end

--- The step starts mid-frame, so wait one Heartbeat before timing. Return the shortest
--- of msg.Frames intervals in milliseconds.
function Steps.Probe(msg, reply)
	RunService.Heartbeat:Wait()
	local last = os.clock()
	local fastest = math.huge
	for _ = 1, math.max(1, msg.Frames or 3) do
		RunService.Heartbeat:Wait()
		local now = os.clock()
		fastest = math.min(fastest, (now - last) * 1000)
		last = now
	end
	reply.FrameMs = fastest
end

--- Shrinking a queued reference lets a flush that retries encoding make progress.
--- Values already encoded or sent stay unchanged.
function Steps.Defuse(_msg, reply)
	local n, failed = 0, 0
	for _, v in handed do
		if type(v) ~= "table" then
			continue
		end
		local ok = pcall(function()
			for _, x in v do
				if type(x) == "table" then
					table.clear(x)
				end
			end
			table.clear(v)
			for k, x in Attack.BombCarrier(env.Config, nil) do
				v[k] = x
			end
		end)
		if ok then
			n += 1
		else
			failed += 1 -- frozen tables reject writes
		end
	end
	table.clear(handed)
	reply.Defused, reply.DefuseFailed = n, failed
end

function Steps.End(_msg, _reply)
	prepared = nil
	cases = nil
	table.clear(handed)
end

function Attacker.Init(e: any)
	env = e
	local ignore = (e.Config.CaptureIgnore or {}) :: { string }
	local sort = LogSource.Sorter(function()
		return env.Active.Lib
	end)
	pcall(function()
		LogService.MessageOut:Connect(function(text: string, kind: Enum.MessageType)
			if string.sub(text, 1, 7) == "[Bench]" or string.find(text, "@@BENCH", 1, true) then
				return
			end
			for _, pattern in ignore do
				if string.find(text, pattern) then
					return
				end
			end
			local what, other = sort(text, kind)
			if what == "Error" and not other then
				logs.Errors += 1
				logs.Before, logs.Last = logs.Last, string.sub(text, 1, 200)
			elseif what == "Moved" then
				logs.Errors -= 1
				logs.OtherErrors += 1
				logs.Last = logs.Before
			elseif what == "Error" then
				logs.OtherErrors += 1
			elseif what == "Warning" and not other then
				logs.Warnings += 1
			elseif what == "Warning" then
				logs.OtherWarnings += 1
			end
		end)
	end)
end

function Attacker.Handle(msg: any)
	local reply = { Seq = msg.Seq, Key = msg.Key, Ok = true }
	local step = Steps[msg.Do]
	local ok, err = pcall(function()
		if not step then
			error(`unknown attack step {msg.Do}`)
		end
		step(msg, reply)
	end)
	if not ok then
		reply.Ok = false
		reply.Error = short(err)
	end
	env.Control:FireServer("AttackDone", reply)
end

return Attacker
