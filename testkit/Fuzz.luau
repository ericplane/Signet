--!strict
-- Sends schema-valid inputs to a simulated server member and shrinks failing cases.

local Rng = require(script.Parent.Rng)
local Gen = require(script.Parent.Gen)
local MockNet = require(script.Parent.MockNet)
local FakePlayer = require(script.Parent.FakePlayer)

local Fuzz = {}

local DEFAULT_CASES = 200
local DEFAULT_EDGE = 0.3
local DEFAULT_SHRINKS = 400
local THREAD_ERROR = "SignetTest: a sim thread errored: "
local SLACK_SECONDS = 2 -- seconds allowed beyond the call timeout and CPU hold
local DEFAULT_COPIES = 2
-- Defaults.CallOptions.InFlightMax caps concurrent calls per player and member.
local MAX_COPIES = 16
local REJOIN_FRAMES = 600 -- frames allowed for Loopback's handshake

local OPTION_KEYS = {
	Cases = true,
	Seed = true,
	Edge = true,
	From = true,
	Instances = true,
	Custom = true,
	Check = true,
	Reset = true,
	MaxCpu = true,
	Shrinks = true,
	Raise = true,
	Race = true,
}
local RACE_KEYS = { Copies = true, With = true, Leave = true }
-- A replay spec lists options in this order and refers to functions and tables by their
-- names in the run.
local SPEC_OPTIONS = { "Check", "Reset", "Instances", "Custom", "MaxCpu" }
-- These replies mean Signet refused the call before the handler ran.
local REFUSALS = { Rejected = true, RateLimited = true, Busy = true }

local function sortedKeys(set: { [string]: boolean }): string
	local keys = {}
	for key in set do
		table.insert(keys, key)
	end
	table.sort(keys)
	return table.concat(keys, ", ")
end

-- Signet's Raise finds the developer's line by skipping frames inside SignetTest.
local function raise(message: string): never
	local signet: any = (require :: any)((script.Parent :: any).Parent.Signet)
	return signet._Internal.Raise.Outside(script.Parent, message)
end

local function quote(s: string): string
	return (string.format("%q", s))
end

local function firstLine(text: string): string
	return string.match(text, "^[^\n]*") or text
end

-- Keep the thread's error text without SignetTest's prefix, the coroutine's "runtime
-- error: " or the traceback.
local function threadMessage(err: string): string
	local text = err
	if string.sub(text, 1, #THREAD_ERROR) == THREAD_ERROR then
		text = string.sub(text, #THREAD_ERROR + 1)
	end
	text = firstLine(text)
	if string.sub(text, 1, 15) == "runtime error: " then
		text = string.sub(text, 16)
	end
	return text
end

type Outcome = {
	Kind: string?,
	Message: string?,
	Accepted: boolean,
	Refused: boolean,
	Cpu: number,
	Value: any,
	Race: any?,
}

-- The plan says how many copies start together, which With members to send by index and
-- whether the sender leaves while a handler is suspended.
type Plan = { Copies: number, With: { number }, Leave: boolean }

-- Shrinking must preserve both the kind of failure and where it arose.
local function signature(outcome: Outcome): string
	local message = outcome.Message or ""
	local place: string = string.match(message, "^(.-:%d+):") or (string.gsub(message, "%d+", "#"))
	return tostring(outcome.Kind) .. "|" .. place
end

local function plural(n: number, one: string, many: string): string
	return `{n} {if n == 1 then one else many}`
end

local function describeRace(copies: { any }, overlap: number, with: { any }, leave: any?): string
	local direct, ran, refused, left = 0, 0, 0, 0
	for _, copy in copies do
		if copy.Sent == "Direct" then
			direct += 1
		end
		if copy.Outcome == "Ran" then
			ran += 1
		elseif copy.Outcome == "Refused" then
			refused += 1
		else
			left += 1
		end
	end
	local head = if #copies == 1 then "1 copy" else `{#copies} copies at once`
	if direct > 0 then
		head ..= ` ({direct} sent directly)`
	end
	local counts = {}
	if ran > 0 then
		table.insert(counts, `{ran} ran`)
	end
	if refused > 0 then
		table.insert(counts, `{refused} refused`)
	end
	if left > 0 then
		table.insert(counts, `{left} suspended when the player left`)
	end
	local parts = { head .. ": " .. table.concat(counts, ", ") }
	if overlap >= 2 then
		table.insert(parts, `{overlap} handlers suspended at once`)
	elseif leave == nil then
		table.insert(parts, if overlap == 1 then "1 handler suspended" else "no handler suspended")
	end
	for _, send in with do
		table.insert(parts, `{send.Path} sent at frame {send.Frame}`)
	end
	if leave ~= nil then
		table.insert(
			parts,
			`the player left at frame {leave.Frame} with {plural(leave.Suspended, "handler", "handlers")} suspended and rejoined`
		)
	end
	return table.concat(parts, "; ")
end

local function checkRace(o: any): ()
	local race = o.Race
	if race == nil then
		return
	end
	if type(race) ~= "table" then
		raise(`SignetTest.Fuzz: Race must be a table, got {typeof(race)}`)
	end
	for key in race do
		if not RACE_KEYS[key] then
			raise(`SignetTest.Fuzz: unknown Race option '{tostring(key)}' (valid: {sortedKeys(RACE_KEYS)})`)
		end
	end
	local copies = race.Copies
	if copies ~= nil and (type(copies) ~= "number" or copies ~= copies // 1 or copies < 1 or copies > MAX_COPIES) then
		raise(`SignetTest.Fuzz: Race.Copies must be a whole number in 1..{MAX_COPIES}, got {tostring(copies)}`)
	end
	if race.Leave ~= nil and race.Leave ~= "MidHandler" then
		raise(`SignetTest.Fuzz: Race.Leave must be "MidHandler", got {tostring(race.Leave)}`)
	end
	local with = race.With
	local anyWith = false
	if with ~= nil then
		if type(with) ~= "table" then
			raise(`SignetTest.Fuzz: Race.With must be a list of member paths, got {typeof(with)}`)
		end
		local count = 0
		for _ in with do
			count += 1
		end
		anyWith = count > 0
		if #with > 0 then
			if #with ~= count then
				raise("SignetTest.Fuzz: Race.With must be a list of member paths or a map of values by path, not both")
			end
			local listed = {}
			for _, p in with do
				if type(p) ~= "string" then
					raise(`SignetTest.Fuzz: Race.With must list member paths such as "Shop.Sell", got {typeof(p)}`)
				elseif listed[p] then
					raise(`SignetTest.Fuzz: Race.With lists "{p}" twice; each member is sent once per case`)
				end
				listed[p] = true
			end
		elseif anyWith then
			if type(o.Cases) ~= "table" then
				raise(
					"SignetTest.Fuzz: Race.With values by path replay a Cases list (as a printed spec does); a generated run takes a list of member paths"
				)
			end
			for p, values in with do
				if type(p) ~= "string" or type(values) ~= "table" or #values ~= #o.Cases then
					raise(
						`SignetTest.Fuzz: Race.With["{tostring(p)}"] must list one value per case ({#o.Cases}), as Cases does`
					)
				end
			end
		end
	end
	if (copies or DEFAULT_COPIES) == 1 and race.Leave == nil and not anyWith then
		raise("SignetTest.Fuzz: Race with Copies = 1 needs With or Leave: one copy alone is no race")
	end
end

local function checkOptions(sim: any, o: any): ()
	if type(o) ~= "table" then
		raise(`SignetTest.Fuzz: options must be a table, got {typeof(o)}`)
	end
	for key in o do
		if not OPTION_KEYS[key] then
			raise(`SignetTest.Fuzz: unknown option '{tostring(key)}' (valid: {sortedKeys(OPTION_KEYS)})`)
		end
	end
	local cases = o.Cases
	if cases ~= nil then
		if type(cases) == "number" then
			if cases % 1 ~= 0 or cases < 1 then
				raise(`SignetTest.Fuzz: Cases must be a whole number >= 1 or a list of values, got {cases}`)
			end
		elseif type(cases) ~= "table" or #cases == 0 then
			raise(`SignetTest.Fuzz: Cases must be a whole number >= 1 or a non-empty list of values`)
		end
	end
	local seed = o.Seed
	if seed ~= nil and (type(seed) ~= "number" or seed - seed ~= 0) then
		raise(`SignetTest.Fuzz: Seed must be a finite number, got {tostring(seed)}`)
	end
	local edge = o.Edge
	if edge ~= nil and (type(edge) ~= "number" or not (edge >= 0 and edge <= 1)) then
		raise(`SignetTest.Fuzz: Edge must be a number in 0..1, got {tostring(edge)}`)
	end
	if o.From ~= nil and table.find(sim.Players, o.From) == nil then
		raise(`SignetTest.Fuzz: From must be one of sim.Players, got {tostring(o.From)}`)
	end
	if o.Instances ~= nil and type(o.Instances) ~= "table" then
		raise(`SignetTest.Fuzz: Instances must be a list of Instances, got {typeof(o.Instances)}`)
	end
	if o.Custom ~= nil then
		if type(o.Custom) ~= "table" then
			raise(`SignetTest.Fuzz: Custom must be a table of value lists by t.Custom Id, got {typeof(o.Custom)}`)
		end
		for id, list in o.Custom do
			if type(id) ~= "string" or type(list) ~= "table" or #list == 0 then
				raise(`SignetTest.Fuzz: Custom["{tostring(id)}"] must be a non-empty list of values`)
			end
		end
	end
	for _, key in { "Check", "Reset" } do
		if o[key] ~= nil and type(o[key]) ~= "function" then
			raise(`SignetTest.Fuzz: {key} must be a function, got {typeof(o[key])}`)
		end
	end
	local maxCpu = o.MaxCpu
	if maxCpu ~= nil and (type(maxCpu) ~= "number" or not (maxCpu > 0) or maxCpu == math.huge) then
		raise(`SignetTest.Fuzz: MaxCpu must be a positive number of seconds, got {tostring(maxCpu)}`)
	end
	local shrinks = o.Shrinks
	if shrinks ~= nil and (type(shrinks) ~= "number" or shrinks ~= shrinks // 1 or shrinks < 0) then
		raise(`SignetTest.Fuzz: Shrinks must be a whole number >= 0, got {tostring(shrinks)}`)
	end
	if o.Raise ~= nil and type(o.Raise) ~= "boolean" then
		raise(`SignetTest.Fuzz: Raise must be a boolean, got {typeof(o.Raise)}`)
	end
	checkRace(o)
end

-- A dotted path needs a quoted table key, as in `["Shop.Sell"]`. A name like `Sell` can
-- stand alone.
local function keyLiteral(p: string): string
	if string.match(p, "^[%a_][%w_]*$") then
		return p
	end
	return `[{quote(p)}]`
end

-- Running a campaign ----------------------------------------------------------
function Fuzz.Run(net: any, sim: any, path: string, options: any?): any
	if type(sim) ~= "table" or type(sim._Member) ~= "function" or sim._MockNet == nil then
		raise(`SignetTest.Fuzz: the first argument must be a sim from SignetTest.Loopback, got {typeof(sim)}`)
	end
	if type(path) ~= "string" then
		raise(`SignetTest.Fuzz: path must be a member path such as "Buy" or "Ability.Cast", got {typeof(path)}`)
	end
	local o: any = options or {}
	checkOptions(sim, o)
	local member, serverFace, clientFaceOf = sim._Member(path)
	if member == nil then
		raise(
			`SignetTest.Fuzz: no member '{path}' in this sim (a member of another bundle takes its define's name first)`
		)
	end
	local kind = member.Kind
	local call = kind == "Call"
	if kind ~= "ToServer" and kind ~= "Duplex" and not call then
		raise(
			`SignetTest.Fuzz: {member.FullName} is a {kind}; Fuzz sends client->server events (ToServer, Duplex) and Call requests`
		)
	end
	local tuple = member.Tuple == true
	local node: any = if tuple then Gen.Tuple(member.Args) elseif call then member.RequestSchema else member.Schema
	if not tuple and node.Kind == "None" then
		raise(`SignetTest.Fuzz: {member.FullName} carries t.None: there is no value to fuzz`)
	end
	local argCount = if tuple then #member.Args else 1

	local internal = net._Internal
	local Runtime = internal.Runtime
	local mock = sim._MockNet
	local dt: number = mock.Dt
	local server = sim._ServerRuntime
	local sender = o.From or sim.Players[1]
	if sender == nil then
		raise("SignetTest.Fuzz: the sim has no players (Loopback option Players)")
	end
	-- A replay needs the sender's index from the start of the run.
	local senderIndex = table.find(sim.Players, sender) or 1
	local clientRuntime = sim._ClientRuntime(sender)
	local clientFace = clientFaceOf(sender)
	local listMode = type(o.Cases) == "table"
	local caseCount: number = if listMode then #o.Cases else (o.Cases or DEFAULT_CASES)
	local seed: number = o.Seed or 1
	local edge: number = if o.Edge ~= nil then o.Edge else DEFAULT_EDGE
	local maxShrinks: number = o.Shrinks or DEFAULT_SHRINKS
	local pool: { any } = o.Instances or {}
	local check: ((any) -> any)? = o.Check
	local reset: (() -> ())? = o.Reset

	local serverConfig = server.Config.Server
	-- Loopback disables the CPU budget unless configured. Use the live server default
	-- in that case.
	local serverCpu = if sim._HandlerCpuOff then internal.Defaults.Config.Server.HandlerCpu else serverConfig.HandlerCpu
	local cpuBudget = member.Options.HandlerCpu or serverCpu
	local maxCpu: number = o.MaxCpu or cpuBudget.Burst
	-- An empty CPU bucket takes this many seconds to refill after a costly case.
	local holdSeconds = cpuBudget.Burst / cpuBudget.PerSecond
	local rate = member.Options.RateLimit
	local caps = internal.Defaults.Caps
	local mirror = caps.BucketRefillClientMirror
	local interval = if rate ~= nil then (member.Options.Cost or 1) / (rate.PerSecond * mirror) * 1.02 else 0
	local paceFrames = math.max(1, math.ceil(interval / dt))
	local caseLimit =
		math.ceil(((if call then (member.Options.Timeout or 10) else 0) + holdSeconds + SLACK_SECONDS) / dt)

	local ctx: Gen.Ctx = {
		Rng = Rng.New(seed),
		Edge = edge,
		Sender = sender,
		Players = sim.Players,
		Pool = pool,
		Custom = o.Custom or {},
		MaxRewind = serverConfig.MaxRewind,
		Now = function(): number
			return sim.ClientNet(sender).Now()
		end,
		Budget = 0,
		Cache = {},
	}

	-- Race limits and pacing --------------------------------------------------
	local race: any = o.Race
	local withs: { any } = {}
	local copies, faceCopies = 1, 1
	local fullPlan: Plan = { Copies = 1, With = {}, Leave = false }
	local firstWait = 0
	if race ~= nil then
		-- A replay spec gives With values by path even for a list. Sorting both forms
		-- by path keeps the sends in the same order.
		local entries: { { Path: string, Values: { any }? } } = {}
		if race.With ~= nil then
			local listed = #race.With > 0
			local paths = {}
			if listed then
				paths = table.clone(race.With)
			else
				for p in race.With do
					table.insert(paths, p)
				end
			end
			table.sort(paths)
			for _, p in paths do
				table.insert(entries, { Path = p, Values = if listed then nil else race.With[p] })
			end
		end
		for j, entry in entries do
			local m, _, faceOf = sim._Member(entry.Path)
			if m == nil then
				raise(`SignetTest.Fuzz: Race.With: no member '{entry.Path}' in this sim`)
			end
			local k = m.Kind
			if k ~= "ToServer" and k ~= "Duplex" and k ~= "Call" then
				raise(
					`SignetTest.Fuzz: Race.With: {m.FullName} is a {k}; With sends client->server events (ToServer, Duplex) and Call requests`
				)
			end
			local wTuple = m.Tuple == true
			local wNode: any = if wTuple then Gen.Tuple(m.Args) elseif k == "Call" then m.RequestSchema else m.Schema
			withs[j] = {
				Path = entry.Path,
				Member = m,
				Node = wNode,
				Call = k == "Call",
				Tuple = wTuple,
				ArgCount = if wTuple then #m.Args else 1,
				None = not wTuple and wNode.Kind == "None",
				FaceOf = faceOf,
				Values = entry.Values,
				-- Use Stats.Rpc.Err to catch handler errors the caller misses.
				State = if k == "Call" then Runtime.Member(server, m) else nil,
			}
		end
		local limits = serverConfig.Limits
		local cost = member.Options.Cost or 1
		local serverCap: number = math.floor(limits.EventsBurst / cost)
		-- The client's event bucket also holds EventsBurst.
		local faceCap: number = serverCap
		if call then
			local inFlight = math.min(member.Options.InFlight, limits.RpcInFlightTotal)
			serverCap = math.min(serverCap, inFlight)
			faceCap = math.min(faceCap, inFlight)
		end
		if member.Options.Delivery == "Latest" then
			-- The client sends only the newest fire in a frame.
			faceCap = 1
		end
		if rate ~= nil then
			-- The server allows an extra second of jitter beyond the burst the client
			-- mirrors.
			serverCap = math.min(serverCap, math.floor(rate.Burst + caps.PerEventJitterSeconds * rate.PerSecond))
			faceCap = math.min(faceCap, math.floor(rate.Burst))
		end
		copies = math.max(1, math.min(race.Copies or DEFAULT_COPIES, serverCap))
		faceCopies = math.max(1, math.min(copies, faceCap))
		local all = {}
		for j in withs do
			table.insert(all, j)
		end
		fullPlan = { Copies = copies, With = all, Leave = race.Leave == "MidHandler" }
		local need = 0
		if rate ~= nil then
			need = math.max(
				faceCopies * cost / (rate.PerSecond * mirror),
				copies * cost / (rate.PerSecond * caps.BucketRefillServer)
			)
		end
		local events = copies * cost
		for _, w in withs do
			local wRate = w.Member.Options.RateLimit
			local wCost = w.Member.Options.Cost or 1
			if wRate ~= nil then
				need = math.max(need, wCost / (wRate.PerSecond * mirror))
			end
			events += wCost
		end
		need = math.max(need, events / (limits.EventsPerSecond * mirror))
		paceFrames = math.max(1, math.ceil(need * 1.02 / dt))
		-- An earlier run may have drained the buckets. Allow time for all of them to
		-- refill before the first case.
		local full = 0
		if rate ~= nil then
			full = math.max(
				rate.Burst / (rate.PerSecond * mirror),
				(rate.Burst + caps.PerEventJitterSeconds * rate.PerSecond) / (rate.PerSecond * caps.BucketRefillServer)
			)
		end
		for _, w in withs do
			local wRate = w.Member.Options.RateLimit
			if wRate ~= nil then
				full = math.max(full, wRate.Burst / (wRate.PerSecond * mirror))
			end
		end
		firstWait = math.max(paceFrames, math.ceil(full * 1.02 / dt))
	end

	-- The runtime refuses the record if a Guard raises. The run treats the error as a
	-- failure.
	local guardError: string? = nil
	local guardFns: { [any]: (...any) -> any } = {}
	local function watchGuards(of: any)
		for _, entry in Runtime.Member(server, of).Guards do
			if guardFns[entry] ~= nil then
				continue
			end
			local fn = entry.Fn
			guardFns[entry] = fn
			entry.Fn = function(...: any): ...any
				local results = table.pack(pcall(fn, ...))
				if not results[1] then
					local readable, message = pcall(tostring, results[2])
					guardError = guardError
						or `{firstLine(if readable then message else "an error that has no text")} (raised in a Guard)`
					error(results[2], 0)
				end
				return table.unpack(results, 2, results.n)
			end
		end
	end
	watchGuards(member)
	for _, w in withs do
		watchGuards(w.Member)
	end

	local seen = 0
	local observer = if not call
		then serverFace.On(function(player: any)
			if player == sender then
				seen += 1
			end
		end)
		else nil
	local keys = 0
	-- The first race case waits for full buckets.
	local framesSinceCase = paceFrames - firstWait

	local function nextKey(): string
		keys += 1
		return `SignetTest.Fuzz#{keys}`
	end

	local function settled(): boolean
		return MockNet.InFlight(mock) == 0 and not Runtime.Pending(server) and not Runtime.Pending(clientRuntime)
	end

	-- Returns the CPU seconds spent on one simulated frame and any thread error the
	-- simulation raised again.
	local function frame(): (number, string?)
		local started = os.clock()
		local ok, err = pcall(sim.Run, dt)
		local spent = os.clock() - started
		if ok then
			return spent, nil
		end
		return spent, tostring(err)
	end

	local function stillPlaying()
		if table.find(sim.Players, sender) == nil then
			local kicked = FakePlayer.KickMessage(sender)
			raise(
				`SignetTest.Fuzz: {tostring(sender)} left the sim during the run{if kicked
					then ` (kicked: "{kicked}")`
					else ""}`
			)
		end
		if sim.ServerNet.Server.IsQuarantined(sender) then
			local violations = sim.Violations(sender)
			local last = violations[#violations]
			raise(
				`SignetTest.Fuzz: {tostring(sender)} was quarantined{if last ~= nil
					then ` after a {last.Kind} violation`
					else ""}; Fuzz sends only valid values, so check the guards' strikes and Server.Policy of this sim`
			)
		end
	end

	local function materialize(n: any, value: any): any
		return Gen.Materialize(n, value, {
			Now = sim.ClientNet(sender).Now(),
			Issue = function(scope: string): any
				return sim.ServerNet.Server.Issue(sender, scope)
			end,
		})
	end

	-- Waits until the next case can start and returns the first thread error during the
	-- wait, if any.
	local function pace(): string?
		local late: string? = nil
		while framesSinceCase < paceFrames do
			local _, err = frame()
			framesSinceCase += 1
			late = late or err
		end
		framesSinceCase = 0
		return late
	end

	-- Single cases ------------------------------------------------------------

	local function runCase(value: any, index: number, checkCpu: boolean): Outcome
		if reset ~= nil then
			reset()
		end
		stillPlaying()
		local late = pace()
		local sent: any = value
		if not listMode then
			sent = materialize(node, value)
		end
		local outcome: Outcome = { Kind = nil, Message = nil, Accepted = false, Refused = false, Cpu = 0, Value = sent }
		local threadError: string? = late
		guardError = nil
		local result: any = nil
		local frames = 0
		local function step()
			local spent, err = frame()
			frames += 1
			framesSinceCase += 1
			if spent > outcome.Cpu then
				outcome.Cpu = spent
			end
			if err ~= nil and threadError == nil then
				threadError = err
			end
		end
		if not call then
			local before = seen
			local ok, err = pcall(function()
				if tuple then
					clientFace.Fire(table.unpack(sent, 1, argCount))
				else
					clientFace.Fire(sent)
				end
			end)
			if not ok then
				error(
					`SignetTest.Fuzz: {member.FullName}: the client refused case {index}'s value ({tostring(err)}); `
						.. "a Cases list must hold values its schema accepts",
					0
				)
			end
			while frames < caseLimit do
				step()
				if threadError ~= nil then
					break
				end
				if settled() and (seen > before or frames >= 2) then
					break
				end
			end
			outcome.Accepted = seen > before
			outcome.Refused = not outcome.Accepted
		else
			local key = if member.Options.Idempotent then nextKey() else nil
			local done, ok, answer = false, false, nil :: any
			local spawned, spawnError = pcall(sim.Spawn, function()
				ok, answer = pcall(function(): any
					if tuple then
						return clientFace.Invoke(table.unpack(sent, 1, argCount))
					end
					return clientFace.Invoke(sent, if key ~= nil then { Key = key } else nil)
				end)
				done = true
			end)
			if not spawned and threadError == nil then
				threadError = tostring(spawnError)
			end
			while not done and frames < caseLimit do
				step()
			end
			if not done then
				outcome.Kind, outcome.Message =
					"Unanswered", `the call did not settle within {math.floor(caseLimit * dt + 0.5)} s of sim time`
			elseif ok then
				outcome.Accepted = true
				result = { Ok = true, Value = answer }
			elseif net.IsCallFailure(answer) then
				local failure = answer.Error
				result = { Ok = false, Error = failure }
				if failure == "HandlerError" or failure == "BadResponse" then
					outcome.Kind = "HandlerError"
					outcome.Message = if type(answer.Detail) == "string"
						then answer.Detail
						elseif failure == "BadResponse" then "the reply failed the caller's checks (BadResponse)"
						else "the handler's reply failed the response schema (HandlerError)"
				elseif failure == "Timeout" then
					outcome.Kind, outcome.Message = "Unanswered", "the call timed out (its handler did not return)"
				elseif failure == "NoHandler" then
					error(
						`SignetTest.Fuzz: {member.FullName} has no handler on the sim's server: set sim.Server.<path>.Handle before fuzzing`,
						0
					)
				elseif REFUSALS[failure] then
					outcome.Refused = true
				else
					error(`SignetTest.Fuzz: {member.FullName}: the call ended with "{failure}" on case {index}`, 0)
				end
			else
				error(
					`SignetTest.Fuzz: {member.FullName}: the client refused case {index}'s request ({tostring(answer)}); `
						.. "a Cases list must hold values its schema accepts",
					0
				)
			end
		end
		if outcome.Kind == nil and threadError ~= nil then
			outcome.Kind, outcome.Message = "HandlerError", threadMessage(threadError)
		end
		if outcome.Kind == nil and guardError ~= nil then
			outcome.Kind, outcome.Message = "HandlerError", guardError
		end
		if outcome.Kind == nil and check ~= nil then
			local okCheck, verdict = pcall(check, {
				Index = index,
				Player = sender,
				Value = sent,
				Accepted = outcome.Accepted,
				Result = result,
				Sim = sim,
			})
			if not okCheck then
				outcome.Kind, outcome.Message = "Invariant", firstLine(tostring(verdict))
			elseif verdict == false then
				outcome.Kind, outcome.Message = "Invariant", "Check returned false"
			end
		end
		if checkCpu and outcome.Kind == nil and outcome.Cpu > maxCpu then
			outcome.Kind = "HandlerCpu"
			outcome.Message = string.format(
				"the case's longest sim frame took %.1f ms of CPU (MaxCpu %.1f ms)",
				outcome.Cpu * 1000,
				maxCpu * 1000
			)
		end
		return outcome
	end

	-- Race cases --------------------------------------------------------------

	local serverMember = if race ~= nil then Runtime.Member(server, member) else nil

	-- Counts the sender's handlers that yielded and have yet to return, as reported by
	-- Net.Server.StatsFor(player).SuspendedListeners.
	local function suspended(): number
		local ps = server.PlayerStates[sender]
		return if ps ~= nil then ps.SuspendedListeners else 0
	end

	-- The server counts RPC Error replies even when the client never sees them.
	local function serverErrors(state: any): number
		local rpc = if state ~= nil then state.Stats.Rpc else nil
		return if rpc ~= nil then rpc.Err or 0 else 0
	end

	local function setSender(player: any)
		sender = player
		ctx.Sender = player
		table.clear(ctx.Cache) -- instance candidates depend on the sender
		clientRuntime = sim._ClientRuntime(player)
		clientFace = clientFaceOf(player)
	end

	-- Rejoining runs the game's OnPlayerAdded code and makes the new player the sender
	-- with the same UserId.
	local function rejoin(userId: number): string?
		local ok, joined = pcall(sim.AddPlayer, { UserId = userId })
		if ok then
			setSender(joined)
			return nil
		end
		local firstError: string? = tostring(joined)
		local player = nil
		for _, p in sim.Players do
			if p.UserId == userId then
				player = p
			end
		end
		if player == nil then
			return firstError
		end
		setSender(player)
		for _ = 1, REJOIN_FRAMES do
			if Runtime.IsReady(clientRuntime, nil) and Runtime.IsReady(server, player) then
				break
			end
			local _, err = frame()
			firstError = firstError or err
		end
		return firstError
	end

	-- Returns whether the call settled and succeeded, its error and detail, and its
	-- value. Copies and With calls use the same result.
	local function callResult(slot: any): (boolean, boolean, string?, string?, any)
		if slot.Handle ~= nil then
			local r = slot.Handle.Result()
			if r == nil then
				return false, false, nil, nil, nil
			end
			if r.Ok then
				return true, true, nil, nil, r.Value
			end
			return true, false, r.Error, nil, nil
		end
		if not slot.Done then
			return false, false, nil, nil, nil
		end
		if slot.Ok then
			return true, true, nil, nil, slot.Answer
		end
		local answer = slot.Answer
		if net.IsCallFailure(answer) then
			return true, false, answer.Error, if type(answer.Detail) == "string" then answer.Detail else nil, nil
		end
		if slot.With ~= nil then
			error(
				`SignetTest.Fuzz: Race.With {slot.With.Member.FullName}: the client refused its value ({tostring(answer)}); `
					.. "With values must be values its schema accepts",
				0
			)
		end
		error(
			`SignetTest.Fuzz: {member.FullName}: the client refused a copy's request ({tostring(answer)}); `
				.. "a Cases list must hold values its schema accepts",
			0
		)
	end

	-- Sends With member `j` once through the sender's client face. For a call, Invoke
	-- fills the returned slot when it settles.
	local function sendWith(j: number, value: any): (any?, string?)
		local w = withs[j]
		local face = w.FaceOf(sender)
		if w.Call then
			local slot: any = { Done = false, With = w }
			local key = if w.Member.Options.Idempotent then nextKey() else nil
			local spawned, spawnError = pcall(sim.Spawn, function()
				slot.Ok, slot.Answer = pcall(function(): any
					if w.Tuple then
						return face.Invoke(table.unpack(value, 1, w.ArgCount))
					end
					return face.Invoke(value, if key ~= nil then { Key = key } else nil)
				end)
				slot.Done = true
			end)
			return slot, if spawned then nil else tostring(spawnError)
		end
		local ok, err = pcall(function()
			if w.Tuple then
				face.Fire(table.unpack(value, 1, w.ArgCount))
			elseif w.None then
				face.Fire()
			else
				face.Fire(value)
			end
		end)
		if not ok then
			error(
				`SignetTest.Fuzz: Race.With {w.Member.FullName}: the client refused its value ({tostring(err)}); `
					.. "With values must be values its schema accepts",
				0
			)
		end
		return nil, nil
	end

	local function runRace(value: any, withValues: { [number]: any }, index: number, plan: Plan): Outcome
		if reset ~= nil then
			reset()
		end
		stillPlaying()
		local late = pace()
		local sent: any = if listMode then value else materialize(node, value)
		local outcome: Outcome =
			{ Kind = nil, Message = nil, Accepted = false, Refused = false, Cpu = 0, Value = sent, Race = nil }
		local threadError: string? = late
		guardError = nil
		local frames = 0
		local function step()
			local _, err = frame()
			frames += 1
			framesSinceCase += 1
			if err ~= nil and threadError == nil then
				threadError = err
			end
		end
		local userId = sender.UserId
		local parked = MockNet.Parked(mock)
		local watched: { any } = {}
		local function watch(state: any, name: string?)
			for _, entry in watched do
				if entry.State == state then
					return
				end
			end
			table.insert(watched, { State = state, Name = name, Before = serverErrors(state), Answered = 0 })
		end
		local function answeredError(state: any)
			for _, entry in watched do
				if entry.State == state then
					entry.Answered += 1
				end
			end
		end
		if call then
			watch(serverMember, nil)
		end
		for _, j in plan.With do
			if withs[j].Call then
				watch(withs[j].State, withs[j].Member.FullName)
			end
		end
		local before = seen
		local copyLog: { any } = {}
		local slots: { any } = {}
		for i = 1, plan.Copies do
			-- Send as many copies as the client's rate limit allows. Send the rest
			-- directly to exercise the server's own limit.
			local direct = i > faceCopies
			copyLog[i] = { Sent = if direct then "Direct" else "Face", Outcome = "Refused" }
			if call then
				local key = if member.Options.Idempotent then nextKey() else nil
				if direct then
					local handle = if tuple
						then sim.ForgeCall(sender, path, key, table.unpack(sent, 1, argCount))
						else sim.ForgeCall(sender, path, key, sent)
					slots[i] = { Handle = handle }
				else
					local slot: any = { Done = false }
					slots[i] = slot
					local spawned, spawnError = pcall(sim.Spawn, function()
						slot.Ok, slot.Answer = pcall(function(): any
							if tuple then
								return clientFace.Invoke(table.unpack(sent, 1, argCount))
							end
							return clientFace.Invoke(sent, if key ~= nil then { Key = key } else nil)
						end)
						slot.Done = true
					end)
					if not spawned and threadError == nil then
						threadError = tostring(spawnError)
					end
				end
			elseif direct then
				if tuple then
					sim.Forge(sender, path, table.unpack(sent, 1, argCount))
				else
					sim.Forge(sender, path, sent)
				end
			else
				local ok, err = pcall(function()
					if tuple then
						clientFace.Fire(table.unpack(sent, 1, argCount))
					else
						clientFace.Fire(sent)
					end
				end)
				if not ok then
					error(
						`SignetTest.Fuzz: {member.FullName}: the client refused case {index}'s value ({tostring(err)}); `
							.. "a Cases list must hold values its schema accepts",
						0
					)
				end
			end
		end

		local overlap = 0
		local withLog: { any } = {}
		local withSlots: { any } = {}
		local withPending = #plan.With > 0
		local leave: any = nil
		local left = false
		local function quiet(): boolean
			return MockNet.InFlight(mock) == 0
				and not Runtime.Pending(server)
				and (left or not Runtime.Pending(clientRuntime))
		end
		local function answered(): boolean
			for _, slot in slots do
				if not callResult(slot) then
					return false
				end
			end
			for _, slot in withSlots do
				if not slot.Done then
					return false
				end
			end
			return true
		end
		local function snapshot(leaving: boolean)
			if call then
				for i, slot in slots do
					local done, ok, err = callResult(slot)
					copyLog[i].Outcome = if not done
						then (if leaving then "Left" else "Ran")
						elseif ok or not REFUSALS[err :: string] then "Ran"
						else "Refused"
				end
			else
				local got = seen - before
				for i = 1, plan.Copies do
					copyLog[i].Outcome = if i <= got then "Ran" else "Refused"
				end
			end
		end
		while frames < caseLimit do
			step()
			if left then
				if MockNet.Parked(mock) <= parked and quiet() then
					break -- all handlers have finished after the player left
				end
				continue
			end
			local now = suspended()
			if now > overlap then
				overlap = now
			end
			if threadError ~= nil then
				-- A failed case sends nothing more. Its suspended handlers must finish
				-- before the replay starts.
				if now == 0 and quiet() and MockNet.Parked(mock) <= parked then
					break
				end
				continue
			end
			if now > 0 and withPending then
				withPending = false
				for _, j in plan.With do
					local w = withs[j]
					-- A t.None member ignores the placeholder in a replay spec.
					local v: any = nil
					if w.None then
						v = nil
					elseif w.Values ~= nil then
						v = w.Values[index]
					else
						v = materialize(w.Node, withValues[j])
					end
					local slot, err = sendWith(j, v)
					if slot ~= nil then
						table.insert(withSlots, slot)
					end
					if err ~= nil and threadError == nil then
						threadError = err
					end
					table.insert(withLog, table.freeze({ Path = w.Member.FullName, Value = v, Frame = frames }))
				end
				continue
			end
			if now > 0 and plan.Leave and not withPending and quiet() then
				snapshot(true)
				leave = table.freeze({ Frame = frames, Suspended = now })
				left = true
				local ok, err = pcall(sim.RemovePlayer, sender)
				if not ok and threadError == nil then
					threadError = tostring(err)
				end
				continue
			end
			if now == 0 and quiet() and answered() and (call or seen - before >= plan.Copies or frames >= 2) then
				break
			end
		end
		if not left then
			snapshot(false)
		else
			local err = rejoin(userId)
			if err ~= nil and threadError == nil then
				threadError = err
			end
		end

		-- Check thread errors first, then replies to copies and With calls, then
		-- handler errors the client missed. Check runs last.
		local result: any = nil
		local unanswered = false
		-- Only copies sent through the face carry the handler's own error text.
		local detailed = false
		for i, slot in slots do
			local done, ok, err, detail, answerValue = callResult(slot)
			if i == 1 and done then
				result = if ok then { Ok = true, Value = answerValue } else { Ok = false, Error = err }
			end
			if not done then
				unanswered = unanswered or not left
			elseif err == "NoHandler" then
				error(
					`SignetTest.Fuzz: {member.FullName} has no handler on the sim's server: set sim.Server.<path>.Handle before fuzzing`,
					0
				)
			elseif err == "HandlerError" or err == "BadResponse" then
				if err == "HandlerError" then
					answeredError(serverMember)
				end
				if outcome.Kind == nil or (detail ~= nil and not detailed) then
					detailed = detail ~= nil
					outcome.Kind = "HandlerError"
					outcome.Message = detail
						or if err == "BadResponse"
							then "the reply failed the caller's checks (BadResponse)"
							else "the handler raised or its reply failed the response schema (HandlerError)"
				end
			elseif err == "Timeout" then
				unanswered = true
			elseif err ~= nil and not REFUSALS[err] and err ~= "Disconnected" then
				error(`SignetTest.Fuzz: {member.FullName}: a copy's call ended with "{err}" on case {index}`, 0)
			end
		end
		-- A With call such as a trade can raise while a handler is suspended. Report a
		-- copy's own error first.
		local limitText = `did not settle within {math.floor(caseLimit * dt + 0.5)} s of sim time`
		local stuckWith: string? = nil
		for _, slot in withSlots do
			local name = slot.With.Member.FullName
			local done, _, err, detail = callResult(slot)
			if not done then
				stuckWith = stuckWith or (if left then nil else `the Race.With call {name} {limitText}`)
			elseif err == "NoHandler" then
				error(
					`SignetTest.Fuzz: Race.With {name} has no handler on the sim's server: set sim.Server.<path>.Handle before fuzzing`,
					0
				)
			elseif err == "HandlerError" or err == "BadResponse" then
				if err == "HandlerError" then
					answeredError(slot.With.State)
				end
				if outcome.Kind == nil then
					outcome.Kind = "HandlerError"
					outcome.Message = detail
						or if err == "BadResponse"
							then `Race.With {name}: the reply failed the caller's checks (BadResponse)`
							else `Race.With {name}: the handler raised or its reply failed the response schema (HandlerError)`
				end
			elseif err == "Timeout" then
				stuckWith = stuckWith or `the Race.With call {name} timed out (its handler did not return)`
			elseif err ~= nil and not REFUSALS[err] and err ~= "Disconnected" then
				error(`SignetTest.Fuzz: Race.With {name}: its call ended with "{err}" on case {index}`, 0)
			end
		end
		if threadError ~= nil then
			outcome.Kind, outcome.Message = "HandlerError", threadMessage(threadError)
		elseif guardError ~= nil then
			outcome.Kind, outcome.Message = "HandlerError", guardError
		elseif outcome.Kind == nil and unanswered then
			outcome.Kind, outcome.Message = "Unanswered", `a copy's call {limitText}`
		elseif outcome.Kind == nil and stuckWith ~= nil then
			outcome.Kind, outcome.Message = "Unanswered", stuckWith
		elseif outcome.Kind == nil then
			for _, entry in watched do
				if serverErrors(entry.State) - entry.Before > entry.Answered then
					outcome.Kind = "HandlerError"
					outcome.Message = (if entry.Name ~= nil then `a Race.With {entry.Name} handler` else "a handler")
						.. " raised after its player left (the server counted the error; no reply reached anyone)"
					break
				end
			end
		end
		for _, copy in copyLog do
			if copy.Outcome ~= "Refused" then
				outcome.Accepted = true
			end
			table.freeze(copy)
		end
		outcome.Refused = not outcome.Accepted
		outcome.Race = table.freeze({
			Copies = table.freeze(copyLog),
			Overlap = overlap,
			With = table.freeze(withLog),
			Leave = leave,
			Text = describeRace(copyLog, overlap, withLog, leave),
		})
		if outcome.Kind == nil and check ~= nil then
			local okCheck, verdict = pcall(check, {
				Index = index,
				Player = sender,
				Value = sent,
				Accepted = outcome.Accepted,
				Result = result,
				Sim = sim,
				Race = outcome.Race,
			})
			if not okCheck then
				outcome.Kind, outcome.Message = "Invariant", firstLine(tostring(verdict))
			elseif verdict == false then
				outcome.Kind, outcome.Message = "Invariant", "Check returned false"
			end
		end
		return outcome
	end

	-- Replay specs ------------------------------------------------------------

	local label = function(v: any): string?
		if v == sender then
			return "player"
		end
		local i = table.find(sim.Players, v)
		if i ~= nil then
			return `sim.Players[{i}]`
		end
		local j = table.find(pool, v)
		if j ~= nil then
			return `instances[{j}]`
		end
		return nil
	end

	local function specHeader(failure: any, index: number): string
		local raced = failure.Kind == "Race"
		local how
		if maxShrinks == 0 and raced then
			how = "it passed when sent alone; not shrunk (Shrinks = 0)."
		elseif maxShrinks == 0 and failure.Replays > 0 then
			how = "it failed again when sent alone; not shrunk (Shrinks = 0)."
		elseif failure.Reproduced then
			how = `shrunk in {failure.Replays} replay{if failure.Replays == 1 then "" else "s"}.`
		elseif failure.Replays == 0 then
			how = "not replayed (Shrinks = 0)."
		elseif raced then
			how =
				"it passed when sent alone and its race did not fail again when replayed (it depends on earlier cases: pass Reset), so it was not shrunk."
		else
			how =
				"it did not fail again when replayed alone (it depends on earlier cases: pass Reset), so it was not shrunk."
		end
		return `-- SignetTest.Fuzz: {member.FullName} failed ({failure.Kind}) on case {index} of {caseCount}, seed {seed}; {how}`
	end

	local function specOptions(lines: { string })
		for _, key in SPEC_OPTIONS do
			local v = o[key]
			if v ~= nil then
				table.insert(lines, `\t\t{key} = {if type(v) == "number" then tostring(v) else string.lower(key)},`)
			end
		end
		table.insert(lines, "\t})")
		table.insert(lines, "end)")
	end

	local function specPreamble(lines: { string }, timestamps: boolean)
		local named = {}
		for _, key in SPEC_OPTIONS do
			if o[key] ~= nil and type(o[key]) ~= "number" then
				table.insert(named, string.lower(key))
			end
		end
		table.insert(
			lines,
			"\t-- sim: the sim of the failing run"
				.. (if #named > 0 then `; {table.concat(named, ", ")}: the options it passed` else "")
		)
		table.insert(lines, `\tlocal player = sim.Players[{senderIndex}]`)
		if timestamps then
			table.insert(lines, "\tlocal now = sim.ClientNet(player).Now()")
		end
	end

	local function specText(failure: any, abstract: any, index: number): string
		local lines = {
			specHeader(failure, index),
			`-- {failure.Message}`,
			`it({quote(`{member.FullName}: fuzz case {index}, seed {seed}`)}, function()`,
		}
		specPreamble(lines, Gen.HasTimestamp(abstract))
		table.insert(lines, `\tSignetTest.Fuzz(sim, {quote(path)}, \{`)
		table.insert(lines, `\t\tCases = \{ {Gen.Literal(node, abstract, label, "\t\t")} \},`)
		table.insert(lines, "\t\tFrom = player,")
		specOptions(lines)
		return table.concat(lines, "\n")
	end

	-- The replay spec uses the shrunk value and Race options. Each With path has one
	-- value per case.
	local function raceSpecText(
		failure: any,
		abstract: any,
		withValues: { [number]: any },
		plan: Plan,
		index: number
	): string
		local timestamps = Gen.HasTimestamp(abstract)
		local withParts = {}
		for _, j in plan.With do
			local w = withs[j]
			local literal = if w.None then "true" else Gen.Literal(w.Node, withValues[j], label, "\t\t\t")
			if not w.None and Gen.HasTimestamp(withValues[j]) then
				timestamps = true
			end
			table.insert(withParts, `{keyLiteral(w.Path)} = \{ {literal} \}`)
		end
		local raceParts = { `Copies = {plan.Copies}` }
		if #withParts > 0 then
			table.insert(raceParts, `With = \{ {table.concat(withParts, ", ")} \}`)
		end
		if plan.Leave then
			table.insert(raceParts, `Leave = "MidHandler"`)
		end
		local lines = {
			specHeader(failure, index),
			`-- {failure.Message}`,
			`-- {failure.Race.Text}`,
			`it({quote(`{member.FullName}: race case {index}, seed {seed}`)}, function()`,
		}
		specPreamble(lines, timestamps)
		table.insert(lines, `\tSignetTest.Fuzz(sim, {quote(path)}, \{`)
		table.insert(lines, `\t\tCases = \{ {Gen.Literal(node, abstract, label, "\t\t")} \},`)
		table.insert(lines, "\t\tFrom = player,")
		table.insert(lines, `\t\tRace = \{ {table.concat(raceParts, ", ")} \},`)
		specOptions(lines)
		return table.concat(lines, "\n")
	end

	local report: any = {
		Path = member.FullName,
		Seed = seed,
		Cases = 0,
		Accepted = 0,
		Refused = 0,
		Copies = if race ~= nil then copies else nil,
		Failure = nil,
	}

	-- Reproducing and shrinking failures --------------------------------------

	-- Shrink only while the case fails the same way in isolation. If `spent` is
	-- positive, the race run has already reproduced the failure with the value alone.
	local function plainFailure(outcome: Outcome, abstract: any, index: number, spent: number, checkCpu: boolean)
		local failure: any = {
			Kind = outcome.Kind,
			Message = outcome.Message,
			Case = index,
			Value = outcome.Value,
			Shrunk = outcome.Value,
			Replays = spent,
			Reproduced = false,
			Spec = nil,
		}
		if not listMode then
			local sig = signature(outcome)
			local current, last = abstract, outcome
			local replays = spent
			local again = nil
			if spent > 0 then
				again = outcome
			elseif maxShrinks > 0 then
				replays += 1
				again = runCase(abstract, index, checkCpu)
			end
			if again ~= nil and again.Kind ~= nil and signature(again) == sig then
				failure.Reproduced = true
				last = again
				local progress = true
				while progress and replays < maxShrinks do
					progress = false
					Gen.Shrink(node, current, ctx, function(candidate: any): boolean
						if replays >= maxShrinks then
							return true
						end
						replays += 1
						local replay = runCase(candidate, index, checkCpu)
						if replay.Kind ~= nil and signature(replay) == sig then
							current, last, progress = candidate, replay, true
							return true
						end
						return false
					end)
				end
			end
			failure.Replays = replays
			failure.Shrunk = last.Value
			failure.Message = last.Message
			failure.Spec = specText(failure, current, index)
		end
		report.Failure = table.freeze(failure)
	end

	local function raceFailure(
		outcome: Outcome,
		abstract: any,
		withValues: { [number]: any },
		index: number,
		casePlan: Plan
	)
		local solo = runCase(abstract, index, false)
		local replays = 1
		if solo.Kind ~= nil then
			plainFailure(solo, abstract, index, replays, false)
			return
		end
		local sig = signature(outcome)
		local plan = casePlan
		local current, last = abstract, outcome
		local reproduced = false
		if not listMode and maxShrinks > 0 then
			replays += 1
			local again = runRace(abstract, withValues, index, plan)
			if again.Kind ~= nil and signature(again) == sig then
				reproduced = true
				last = again
				-- Keep a candidate only if the race fails the same way. A new value
				-- must also pass on its own.
				local function try(candidate: any, candidatePlan: Plan, newValue: boolean): boolean
					if replays >= maxShrinks then
						return false
					end
					replays += 1
					local replay = runRace(candidate, withValues, index, candidatePlan)
					if replay.Kind == nil or signature(replay) ~= sig then
						return false
					end
					if newValue then
						if replays >= maxShrinks then
							return false
						end
						replays += 1
						if runCase(candidate, index, false).Kind ~= nil then
							return false
						end
					end
					current, plan, last = candidate, candidatePlan, replay
					return true
				end
				local function racing(p: Plan): boolean
					return p.Copies > 1 or p.Leave or #p.With > 0
				end
				for count = 1, plan.Copies - 1 do
					local candidate: Plan = { Copies = count, With = plan.With, Leave = plan.Leave }
					if racing(candidate) and try(current, candidate, false) then
						break
					end
				end
				if plan.Leave then
					local candidate: Plan = { Copies = plan.Copies, With = plan.With, Leave = false }
					if racing(candidate) then
						try(current, candidate, false)
					end
				end
				for _, j in table.clone(plan.With) do
					local kept = table.clone(plan.With)
					table.remove(kept, table.find(kept, j) :: number)
					local candidate: Plan = { Copies = plan.Copies, With = kept, Leave = plan.Leave }
					if racing(candidate) then
						try(current, candidate, false)
					end
				end
				local progress = true
				while progress and replays < maxShrinks do
					progress = false
					Gen.Shrink(node, current, ctx, function(candidate: any): boolean
						if replays >= maxShrinks then
							return true
						end
						if try(candidate, plan, true) then
							progress = true
							return true
						end
						return false
					end)
				end
			end
		end
		local failure: any = {
			Kind = "Race",
			Cause = last.Kind,
			Message = last.Message,
			Case = index,
			Value = outcome.Value,
			Shrunk = last.Value,
			Replays = replays,
			Reproduced = reproduced,
			Race = last.Race,
			Spec = nil,
		}
		if not listMode then
			failure.Spec = raceSpecText(failure, current, withValues, plan, index)
		end
		report.Failure = table.freeze(failure)
	end

	local function body()
		local profiles = if listMode or edge == 0 then 0 else math.min(Gen.Profiles(node, ctx), caseCount)
		for index = 1, caseCount do
			local abstract: any
			if listMode then
				abstract = o.Cases[index]
			else
				abstract = Gen.Value(node, ctx, if index <= profiles then index else nil)
			end
			local withValues: { [number]: any } = {}
			if race ~= nil then
				for j, w in withs do
					if w.Values == nil and not w.None then
						withValues[j] = Gen.Value(w.Node, ctx, nil)
					end
				end
			end
			-- Leaving saves the session and can hide writes from overlapping copies or
			-- With sends. When either is present, only odd-numbered cases leave.
			local plan = fullPlan
			if plan.Leave and index % 2 == 0 and (plan.Copies > 1 or #plan.With > 0) then
				plan = { Copies = plan.Copies, With = plan.With, Leave = false }
			end
			local outcome = if race ~= nil
				then runRace(abstract, withValues, index, plan)
				else runCase(abstract, index, true)
			report.Cases = index
			if outcome.Accepted then
				report.Accepted += 1
			elseif outcome.Refused then
				report.Refused += 1
			end
			if outcome.Kind ~= nil then
				if race ~= nil then
					raceFailure(outcome, abstract, withValues, index, plan)
				else
					plainFailure(outcome, abstract, index, 0, true)
				end
				return
			end
		end
	end

	local ok, err = pcall(body)
	if observer ~= nil then
		(observer :: any):Disconnect()
	end
	for entry, fn in guardFns do
		entry.Fn = fn
	end
	if not ok then
		error(err, 0)
	end
	table.freeze(report)
	local failure = report.Failure
	if failure ~= nil and o.Raise ~= false then
		local text = `SignetTest.Fuzz: {member.FullName} failed ({failure.Kind}) on case {failure.Case} of {caseCount}`
			.. (if listMode then "" else `, seed {seed}`)
			.. `:\n  {failure.Message}`
		if failure.Race ~= nil then
			text ..= `\n  {failure.Race.Text}`
		end
		if failure.Spec ~= nil then
			text ..= "\nThe shrunk case as a spec, ready to paste:\n" .. failure.Spec
		end
		raise(text)
	end
	return report
end

return Fuzz
