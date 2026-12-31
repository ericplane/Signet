--!nonstrict
-- Checks the engine behaviour Signet relies on. Each check has a yes or no answer
-- independent of speed. Client.client.luau runs the client checks and
-- docs/ENGINE.md explains where each assumption matters.
local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local home = script.Parent
local shared = require(home.Shared)
local net = ReplicatedStorage.SignetProbe
local noise = require(net.Noise)

local Probe = {}

type Line = { Id: string, What: string, Ok: boolean?, Saw: string, Want: string }

--- Sets the attributes that a client must find when it starts.
function Probe.First()
	net:SetAttribute("SetAtStart", "yes")
	net:SetAttribute("Long", string.rep("ab", 32))
end

-- Collects the lines and carries questions to the client and its answers back.
local function open(player: Player)
	local lines: { Line } = {}
	local function check(id: string, what: string, saw: any, want: any)
		table.insert(lines, { Id = id, What = what, Ok = saw == want, Saw = tostring(saw), Want = tostring(want) })
	end
	local function guarded(id: string, what: string, fn: () -> ())
		local ok, err = pcall(fn)
		if not ok then
			table.insert(lines, { Id = id, What = what, Ok = false, Saw = tostring(err), Want = "no error" })
		end
	end

	local inbox = {}
	local reports = net.Report.OnServerEvent:Connect(function(from, key, ...)
		if from == player then
			inbox[key] = table.pack(...)
		end
	end)
	local function await(key: string, seconds: number?): { any }
		local stop = os.clock() + (seconds or 5)
		while inbox[key] == nil and os.clock() < stop do
			task.wait()
		end
		local got = inbox[key]
		inbox[key] = nil
		return got or { "no answer" }
	end
	local function ask(key: string, what: string, ...: any): { any }
		net.One:FireClient(player, what, ...)
		return await(key)
	end
	return lines, check, guarded, inbox, await, ask, reports
end

--- Asks the engine. The second list holds what it may answer either way.
function Probe.Run(player: Player, say: (string) -> ()): ({ Line }, { string })
	local lines, check, guarded, inbox, await, ask, reports = open(player)
	local facts: { string } = {}

	say("destroyed scripts and frames")
	local maker = coroutine.create(function()
		while true do
			coroutine.yield(shared.Runner())
		end
	end)
	coroutine.resume(maker)
	shared.Maker = maker
	home.Actor.Main.Enabled = true
	local actor = {}
	home.ActorBell.Event:Connect(function(what, ...)
		actor[what] = table.pack(...)
		if what == "clock" then
			actor.apart = os.clock() - (...)
		end
	end)

	guarded("A", "scripts that are destroyed", function()
		local function through(thread): () -> string
			local ran, back = false, false
			coroutine.resume(thread, function()
				ran = true
				task.wait(0.3)
				back = true
			end)
			return function()
				return `{ran} {back}`
			end
		end
		local short = home.Short
		short.Enabled = true
		local stop = os.clock() + 5
		while not shared.ShortRan and os.clock() < stop do
			task.wait()
		end
		local own, made = through(shared.Own), through(shared.Made)
		short:Destroy()
		local late = through(shared.Late)
		task.wait(0.8)
		check("A1", "its task.delay and task.defer never run", `{shared.Delayed} {shared.Deferred}`, "false false")
		local beats = shared.Beats
		home.Bell:Fire()
		task.wait(0.3)
		check(
			"A2",
			"its connections are gone",
			`{shared.Connection.Connected} {shared.Beats > beats} {shared.Heard}`,
			"false false 0"
		)
		check("A4", "a coroutine that a living script made for it goes on", made(), "true true")
		table.insert(
			facts,
			`a coroutine it made itself returns from a wait: {own() == "true true"}, from one begun later: {late() == "true true"}`
		)
	end)

	guarded("F", "frames", function()
		local order, again = {}, nil
		local first, second
		first = RunService.Heartbeat:Connect(function()
			if again then
				first:Disconnect()
				table.insert(order, "next")
				return
			end
			again = true
			table.insert(order, "one")
			task.defer(function()
				table.insert(order, "deferred")
			end)
		end)
		second = RunService.Heartbeat:Connect(function()
			second:Disconnect()
			table.insert(order, "two")
		end)
		task.wait(0.3)
		check(
			"F1",
			"a defer in a Heartbeat handler runs in that frame, after the other handlers",
			`{#order}: {order[3]} {order[4]}`,
			"4: deferred next"
		)
		local bell, heard = Instance.new("BindableEvent"), false
		bell.Event:Connect(function()
			heard = true
		end)
		bell:Fire()
		table.insert(
			facts,
			`events are heard {if heard then "at once (Immediate)" else "later (Deferred)"}, by the {if order[1]
					== "one"
				then "oldest"
				else "newest"} handler first`
		)
		local depth = 0
		local function deeper()
			depth += 1
			if depth < 10 then
				task.defer(deeper)
			end
		end
		task.defer(deeper)
		task.wait(0.2)
		check("F2", "a deferred thread may defer again, 10 deep", depth, 10)
		local woke, closed = false, false
		local waiting = coroutine.create(function()
			task.wait(0.1)
			woke = true
		end)
		coroutine.resume(waiting)
		local gone = coroutine.create(function()
			task.wait(0.1)
			closed = true
		end)
		coroutine.resume(gone)
		local okClose = pcall(coroutine.close, gone)
		task.wait(0.3)
		check(
			"F3",
			"task.wait wakes a thread that coroutine.resume started, not one closed since",
			`{woke} {closed} {okClose}`,
			"true false true"
		)
		local mark, seen = "", {}
		local before = RunService.PreSimulation:Connect(function()
			mark = "simulating"
		end)
		local after = RunService.Heartbeat:Connect(function()
			mark = "beaten"
		end)
		local ups = net.Up.OnServerEvent:Connect(function(_, what)
			if what == "order" then
				seen[mark] = true
			end
		end)
		inbox.upDone = nil
		Probe.Ups(player, check, await)
		before:Disconnect()
		after:Disconnect()
		ups:Disconnect()
		check(
			"F4",
			"remote events arrive between a Heartbeat and the next PreSimulation",
			`{seen.beaten == true} {seen.simulating == true}`,
			"true false"
		)
	end)

	say("remote events")
	guarded("R", "remotes, down", function()
		for i = 1, 300 do
			net.One:FireClient(player, "order", 2 * i - 1)
			net.Two:FireAllClients("order", 2 * i)
			if i % 100 == 0 then
				task.wait()
			end
		end
		local got = ask("order", "orderEnd")
		check("R1", "down: 600 events on two remotes keep their order", got[1], "600 arrived, 0 out of order")
		local bytes = {}
		for _, how in { "FireClient", "FireAllClients", "unreliable" } do
			local answer
			for _ = 1, if how == "unreliable" then 5 else 1 do
				local b = buffer.fromstring("AAAA")
				if how == "FireClient" then
					net.One:FireClient(player, "bytes", b)
				elseif how == "FireAllClients" then
					net.Two:FireAllClients("bytes", b)
				else
					net.Loose:FireClient(player, "bytes", b)
				end
				buffer.writestring(b, 0, "BBBB")
				answer = await("bytes", if how == "unreliable" then 1 else 5)[1]
				if answer ~= "no answer" then
					break
				end
			end
			table.insert(bytes, answer)
		end
		check(
			"R2",
			"down: a buffer changed after the fire arrives as it was",
			table.concat(bytes, " "),
			"AAAA AAAA AAAA"
		)
		local hidden = Instance.new("Folder")
		hidden.Parent = ServerStorage
		local gone = Instance.new("Folder")
		gone.Parent = net
		gone:Destroy()
		local b = buffer.create(4)
		local shapes = {
			ask("shape", "shape", b, hidden)[1],
			ask("shape", "shape", b, net, hidden, hidden)[1],
			ask("shape", "shape", b, hidden, net)[1],
		}
		check(
			"R3",
			"down: an Instance the client lacks is nil and still counts",
			table.concat(shapes, " | "),
			"2: nil | 4: Instance nil nil | 3: nil Instance"
		)
		local shape = ask("shape", "shape", b, gone)[1]
		check("R13", "down: an Instance destroyed since counts as well", string.sub(tostring(shape), 1, 2), "2:")
		table.insert(facts, `an Instance made and destroyed in one frame arrives as {string.sub(tostring(shape), 4)}`)
		local list = net.Many:GetChildren()
		got = ask("many", "many", noise(65536), table.unpack(list, 1, 255))
		check("R4", "down: 64 KB and 255 Instances in one event", `{got[1]} {got[2]}`, "65536 255")
		local over = {}
		local output = LogService.MessageOut:Connect(function(text)
			local by = string.match(text, "^Unreliable Event dropped.+ over by: (%d+) bytes")
			if by ~= nil and not table.find(over, by) then
				table.insert(over, by)
			end
		end)
		for _ = 1, 5 do
			net.Loose:FireClient(player, noise(960))
			net.Loose:FireClient(player, noise(1100))
			net.Loose:FireClient(player, noise(576), table.unpack(list, 1, 64))
			net.Loose:FireClient(player, noise(640), table.unpack(list, 1, 64))
			task.wait(0.05)
		end
		task.wait(0.5)
		output:Disconnect()
		got = ask("sizes", "sizes")
		check("R5", "down: unreliable, 960 B arrive", got[1], true)
		check("R6", "down: unreliable, 64 Instances beside 576 B", got[3], "64 beside 576")
		table.insert(facts, `an unreliable event of 1,100 B arrives: {got[2]}, one of 640 B and 64 Instances: {got[4]}`)
		table.insert(facts, `the engine calls them too large by this many bytes: {table.concat(over, ", ")}`)
		got = ask("handle", "handle", InstanceHandle.new(net), net)
		check("R7", "down: an InstanceHandle arrives as one", `{got[1]} {got[2]}`, "InstanceHandle true")
		for i = 1, 3 do
			net.One:FireClient(player, "yields", i)
		end
		check(
			"R8",
			"a handler that waits does not hold up the next",
			await("yields")[1],
			"start1 start2 end2 start3 end3 end1"
		)
		for i = 1, 400 do
			net.Unheard:FireClient(player, i)
			if i <= 5 then
				net.UnheardLoose:FireClient(player, i)
			end
		end
		task.wait(1)
		got = ask("listen", "listen")
		check("R9", "down: 256 events wait for the first listener, in order", got[1], "256: 1 to 256")
		check("R10", "down: unreliable ones do not wait", got[2], 0)
	end)
	guarded("R11", "remotes without a listener, up", function()
		ask("filled", "fillServer")
		task.wait(1)
		local count, first, last, ordered = 0, nil, nil, true
		net.UnheardUp.OnServerEvent:Connect(function(_, i)
			count += 1
			ordered = ordered and i == count
			first = first or i
			last = i
		end)
		task.wait(0.5)
		check(
			"R11",
			"up: 256 events wait for the first listener, in order",
			`{count}: {first} to {last}{if ordered then "" else " out of order"}`,
			"256: 1 to 256"
		)
		local got, began, inSecond, sorted = 0, nil, 0, true
		local flood = net.Flood.OnServerEvent:Connect(function(_, i)
			began = began or os.clock()
			got += 1
			sorted = sorted and i == got
			inSecond += if os.clock() - began <= 1 then 1 else 0
		end)
		net.One:FireClient(player, "flood")
		task.wait(6)
		flood:Disconnect()
		check("R12", "up: 1,200 events of one frame arrive, none lost, in order", `{got} {sorted}`, "1200 true")
		table.insert(facts, `of 1,200 events of one frame, {inSecond} arrive within a second`)
	end)

	say("clocks, Actors, services")
	guarded("C", "clocks", function()
		local got = ask("clocks", "clocks", workspace:GetServerTimeNow())
		local apart, ping, here = got[1], got[3], player:GetNetworkPing()
		check(
			"C1",
			"server time on the client agrees with the event's stamp (0.05 s early to 1 s late)",
			type(apart) == "number" and apart > -0.05 and apart < 1,
			true
		)
		check("C2", "and never goes back in 60 frames", got[2], 0)
		check(
			"C3",
			"both GetNetworkPing readings are between 0 and 2",
			type(ping) == "number" and ping >= 0 and ping < 2 and here >= 0 and here < 2,
			true
		)
		check("C4", "a string attribute of 64 characters reaches the client", got[4], 64)
		task.wait(0.5)
		check("C5", "an attribute the client sets stays with it", net:GetAttribute("FromClient"), nil)
		got = ask("host", "host")
		check(
			"C6",
			"client: LocalPlayer is set and the server's attributes are there at once",
			`{got[1]} {got[2]}`,
			"true true"
		)
		check("C7", "client: not resimulating", got[3], true)
	end)
	guarded("T", "Actors", function()
		local stop = os.clock() + 5
		while actor.dying == nil and os.clock() < stop do
			task.wait()
		end
		task.wait(0.3)
		check(
			"T1",
			"task.synchronize raises outside an Actor, not inside",
			`{(pcall(task.synchronize))} {(actor.inActor or {})[1]}`,
			"false true"
		)
		check("T2", "os.clock is the same in both VMs", actor.apart ~= nil and math.abs(actor.apart) < 0.5, true)
		local bytes = actor.bytes or {}
		check(
			"T3",
			"a buffer changed after a BindableEvent took it to another VM arrives as it was",
			`{bytes[1] and buffer.tostring(bytes[1])} {type(bytes[2])}`,
			"AAAA table"
		)
		local p = actor.parallel or {}
		check(
			"T4",
			"in parallel: synchronize may be asked, require refuses, a defer can fire",
			`{p[1] ~= nil} {p[2]}`,
			"true true"
		)
		check("T5", "parallel FireAll returns without raising", `{p[3]} {if p[3] then "" else p[4]}`, "true ")
		check(
			"T6",
			"an Actor's last Fire before it is destroyed arrives, one it deferred does not",
			`{actor.dying ~= nil} {actor.afterDeath ~= nil}`,
			"true false"
		)
	end)
	guarded("H", "services", function()
		local hash = game:GetService("EncodingService")
			:ComputeBufferHash(buffer.fromstring("abc"), (Enum :: any).HashAlgorithm.Blake3)
		local hex = string.gsub(buffer.tostring(hash), ".", function(c)
			return string.format("%02x", string.byte(c))
		end)
		check("H1", "Blake3 is there and right", string.sub(hex, 1, 16), "6437b3ac38465133")
		local v, plain = buffer.create(12), buffer.create(12)
		local okVector, noVector = pcall(function()
			(buffer :: any).writevectorf32x3(v, 0, Vector3.new(1.5, -2, 3))
		end)
		for i, x in { 1.5, -2, 3 } do
			buffer.writef32(plain, 4 * i - 4, x)
		end
		check(
			"H2",
			"buffer.writevectorf32x3 writes three f32",
			if okVector then buffer.tostring(v) == buffer.tostring(plain) else noVector,
			true
		)
		check("H3", "Workspace.AuthorityMode can be read", (pcall(function()
			return (workspace :: any).AuthorityMode
		end)), true)
		local okCaps, caps = pcall(function()
			-- selene: allow(undefined_variable) -- a Roblox global missing from selene's std
			return (SecurityCapabilities :: any).fromCurrent():Contains((Enum :: any).SecurityCapability.RemoteEvent)
		end)
		check("H4", "a script may use remotes, and can ask", `{okCaps} {caps}`, "true true")
		check(
			"H5",
			"a function names its script",
			`{debug.info(check, "s")} {getfenv(check).script == script}`,
			`{script:GetFullName()} true`
		)
		check(
			"H6",
			"running, and live only when published",
			`{RunService:IsRunning()} {game.PlaceId ~= 0 or RunService:IsStudio()}`,
			"true true"
		)
	end)

	guarded("P", "a player who leaves", function()
		local other = nil
		for _, somebody in Players:GetPlayers() do
			other = if somebody ~= player then somebody else other
		end
		if other == nil then
			return -- requires two players
		end
		local fires, late = nil, 0
		net.Report.OnServerEvent:Connect(function(from)
			late += if from == other and fires ~= nil then 1 else 0
		end)
		Players.PlayerRemoving:Connect(function(leaving)
			if leaving == other then
				fires = pcall(net.One.FireClient, net.One, leaving, "answers", "late")
			end
		end)
		other:Kick("Signet check: this was part of the test. The other window goes on.")
		local stop = os.clock() + 10
		while fires == nil and os.clock() < stop do
			task.wait()
		end
		task.wait(1)
		check("P1", "in PlayerRemoving a send to the player does not raise", fires, true)
		check(
			"P2",
			"a second later they are out of Players, and nothing of theirs arrived since",
			`{other.Parent} {late}`,
			"nil 0"
		)
	end)

	say("Signet itself")
	guarded("S", "Signet itself", function()
		local Net = require(ReplicatedStorage.Signet) :: any
		local face = (require(net.Net) :: any).Server
		local strikes, logs = {}, {}
		Net.Server.OnViolation(function(_, v)
			table.insert(strikes, `{v.Kind} {v.Severity}`)
		end)
		Net.OnLog(function(record)
			if record.Level ~= "Info" then
				table.insert(logs, record.Code)
			end
		end)
		local count, bad, lossy, big = 0, 0, 0, nil
		face.Up.On(function(_, i)
			count += 1
			bad += if i == count then 0 else 1
		end)
		face.UpLossy.On(function()
			lossy += 1
		end)
		face.UpBig.On(function(_, b)
			big = `{buffer.len(b)} {buffer.readu8(b, 11999)}`
		end)
		face.Double.Handle(function(_, v)
			return 2 * v
		end)
		net.One:FireClient(player, "signetGo")
		check(
			"S1",
			"a client and the server get ready",
			`{await("signetReady", 20)[1]} {Net.Server.WaitReady(player, 5)}`,
			"true true"
		)
		for i = 1, 300 do
			face.Down.Fire(player, i)
			if i % 50 == 0 then
				task.wait()
			end
		end
		for i = 1, 30 do
			face.Newest.Fire(player, i)
			face.Lossy.FireAll(i)
			task.wait()
		end
		local hidden = Instance.new("Folder")
		hidden.Parent = ServerStorage
		for i, what in { net, hidden, net } do
			face.Thing.Fire(player, { N = i, What = what })
		end
		local b = buffer.create(150000)
		buffer.fill(b, 0, 9)
		face.Big.FireAll(b)
		-- The Actor sent 77 before the client started listening, as T5 checks.
		face.FromActor.FireAll(0)
		task.wait(3)
		local down = ask("signetDown", "signetTell")
		check("S2", "300 reliable events down", down[1], "300 arrived, 0 out of order")
		check("S3", "the last Latest value, and most Unreliable ones", `{down[2]} {(down[3] or 0) > 15}`, "30 true")
		check("S4", "150 KB down, in pieces", down[4], "150000 9 9")
		check(
			"S5",
			"an event whose Instance the client lacks is left out alone",
			table.concat(down[6] or {}, " "),
			"1 3"
		)
		local up = ask("signetUp", "signetSend")
		task.wait(1)
		check(
			"S6",
			"200 reliable events, some Unreliable ones and 12 KB up",
			`{count} {bad} {lossy > 4} {big}`,
			"200 0 true 12000 7"
		)
		local asked = face.AskClient.Try(player, 4)
		check("S7", "calls both ways", `{up[1]} {if asked.Ok then asked.Value else asked.Error}`, "42 5")
		check("S8", "an ordinary client gets no strike", table.concat(strikes, ", "), "")
		check("S9", "Signet has nothing to complain about", table.concat(logs, ", "), "")
	end)
	reports:Disconnect()
	return lines, facts
end

--- Lets scripts hang until Studio stops them, each with whatever else is due in its
--- frame. Asks whether Signet goes on afterwards.
function Probe.Hang(player: Player): ({ Line }, { string })
	local lines, check, guarded, _, await, ask, reports = open(player)
	local facts: { string } = {}
	guarded("K", "scripts that hang", function()
		local Net = require(ReplicatedStorage.Signet) :: any
		local face = (require(net.Net) :: any).Server
		local strikes, restarted = {}, false
		local reported = Net.Server.OnViolation(function(_, v)
			if v.Severity ~= "Info" then -- the slow listener itself is noted as Info
				table.insert(strikes, `{v.Kind} {v.Severity}`)
			end
		end)
		local logged = Net.OnLog(function(record)
			restarted = restarted or record.Code == "OWNER_DESTROYED"
		end)
		local seconds: number? = home:GetAttribute("Hang") -- set where nothing would stop it
		local function hang()
			local stop, rounds = os.clock() + (seconds or 60), 0
			while os.clock() < stop do
				rounds += 1
			end
		end
		local plain, through, heard, last = 0, 0, {}, 0
		local beside = net.Up.OnServerEvent:Connect(function(_, what)
			plain += if what == "stream" then 1 else 0
		end)
		local listening = face.Up.On(function(_, i)
			heard[i] = true
			through += 1
			last = i
			if through == 60 then
				hang()
			end
		end)
		net.One:FireClient(player, "signetStream")
		-- Asleep, so that Studio does not stop this thread as well.
		task.wait((seconds or 10) + 12)
		local top = await("streamed", 20)[1]
		task.wait(1)
		local run = 0
		while type(top) == "number" and heard[top - run] do
			run += 1
		end
		check(
			"K1",
			"after a listener of Signet's hung, the client's last 100 events reach it",
			`{last == top} {run >= 100}`,
			"true true"
		)
		face.Down.Fire(player, 4000)
		task.wait(1)
		check("K2", "and the client hears the server", ask("signetLast", "signetLast")[1], 4000)
		check("K3", "and the client got no strike for it", table.concat(strikes, ", "), "")
		table.insert(facts, `of {top} events around it, {plain} arrived beside Signet and {through} through it`)
		restarted = false
		local once
		once = RunService.Heartbeat:Connect(function()
			once:Disconnect()
			face.Down.Fire(player, 5000)
			task.defer(hang)
		end)
		task.wait((seconds or 10) + 3)
		check(
			"K4",
			"after a hang while a frame waited to be sent, the client still gets it",
			ask("signetLast", "signetLast")[1],
			5000
		)
		table.insert(facts, `that hang also stopped the thread that sends Signet's frames: {restarted}`)
		beside:Disconnect()
		listening:Disconnect()
		reported:Disconnect()
		logged:Disconnect()
	end)
	reports:Disconnect()
	return lines, facts
end

--- Checks the order and shape of remote arguments sent by the client.
function Probe.Ups(player: Player, check: any, await: any)
	local shapes, loose, nextUp, wrong, arrived = {}, nil, 1, 0, 0
	local loose960, first, handle = false, nil, nil
	local connections = {}
	local function order(_, what, i)
		if what == "order" then
			arrived += 1
			wrong += if i == nextUp then 0 else 1
			nextUp = i + 1
		end
	end
	local function shape(...)
		local kinds = {}
		for i = 2, math.min(select("#", ...), 5) do
			kinds[i - 1] = typeof((select(i, ...)))
		end
		return `{select("#", ...)}: {table.concat(kinds, " ")}`
	end
	table.insert(
		connections,
		net.Up.OnServerEvent:Connect(function(from, b, ...)
			if from == player and typeof(b) == "buffer" then
				first = first or buffer.tostring(b)
				if buffer.len(b) == 16384 then
					local seen = 0
					for i = 1, select("#", ...) do
						seen += if typeof((select(i, ...))) == "Instance" then 1 else 0
					end
					table.insert(shapes, `{seen} Instances in {select("#", ...)} arguments and 16 KB`)
				else
					table.insert(shapes, shape(b, ...))
				end
			elseif from == player and b == "handle" then
				local sent, target = ...
				local ok, same = pcall(function()
					return sent:Get() == target
				end)
				handle = `{typeof(sent)} {ok and same}`
			elseif from == player then
				order(from, b, ...)
			end
		end)
	)
	table.insert(connections, net.Up2.OnServerEvent:Connect(order))
	table.insert(
		connections,
		net.UpLoose.OnServerEvent:Connect(function(_, b, ...)
			if buffer.len(b) == 960 then
				loose960 = true
			else
				loose = shape(b, ...)
			end
		end)
	)
	net.One:FireClient(player, "up")
	await("upDone")
	task.wait(1)
	for _, connection in connections do
		connection:Disconnect()
	end
	check(
		"U1",
		"up: 200 events on two remotes keep their order",
		`{arrived} arrived, {wrong} out of order`,
		"200 arrived, 0 out of order"
	)
	check("U2", "up: a buffer changed after the fire arrives as it was", first, "AAAA")
	check(
		"U3",
		"up: an Instance the server lacks is nil and still counts",
		`{shapes[1]} | {shapes[2]}`,
		"2: nil | 4: Instance nil nil"
	)
	check("U4", "up: unreliable, the same, and 960 B arrive", `{loose} {loose960}`, "2: nil true")
	check("U5", "up: 16 KB and 64 Instances in one event", shapes[3], "64 Instances in 64 arguments and 16 KB")
	check("U6", "up: an InstanceHandle arrives as one", handle, "InstanceHandle true")
end

return Probe
