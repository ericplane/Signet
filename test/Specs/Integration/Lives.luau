--!nonstrict
-- A life lasts from runtime creation to Net.Stop or departure. As in Games, plain data
-- describes joins, same-frame returns, restarts on either side, late defines and
-- cancelled waits. Surviving peers must receive each send once and in order. Every wait
-- must end and no delivery or retained state may cross into the wrong life.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)
local Harness = require(script.Parent.Harness)

local Net, MockNet, Internal = Harness.Net, Harness.MockNet, Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Lives = {}

local SLOTS = 4
local FAST = { RateLimit = { PerSecond = 500, Burst = 500 } }
local ASK = { Timeout = 1, InFlight = 16, RateLimit = FAST.RateLimit }

local function members()
	return {
		Up = Net.ToServer(t.U32, FAST),
		Down = Net.ToClient(t.U32),
		Ask = Net.Call(t.U32, t.U32, ASK),
		Tell = Net.CallClient(t.U32, t.U32, { Timeout = 1, InFlight = 16 }),
		Score = Net.Value(t.U32),
	}
end
local DEFINES = { Main = Net.Define("LivesMain", members()), Late = Net.Define("LivesLate", members()) }
local RECORDS = { Main = Internal.BundleRecord(DEFINES.Main), Late = Internal.BundleRecord(DEFINES.Late) }

local LINES = {
	{ Latency = 0 },
	{ Latency = 0.03 },
	{ Latency = 0.1, Jitter = 0.03, Loss = 0.05, Resend = 0.1 },
}

export type Game = { [string]: any }

function Lives.Make(seed: number): Game
	local rng = Rng.New(seed * 2654435761 + 7)
	local function roll(n: number): number
		return Rng.Int(rng, 1, n)
	end
	local function pick(list)
		return list[roll(#list)]
	end
	local game = {
		Seed = seed,
		Mode = pick({ "Off", "Integrity" }),
		Line = roll(#LINES),
		Frames = pick({ 60, 200, 400 }),
		Ops = {},
		-- Repeat the game to reveal state left behind between rounds.
		Rounds = if roll(20) == 1 then 6 else 1,
	}
	local kinds = {
		"join",
		"join",
		"leave",
		"rejoin",
		"client",
		"load",
		"load",
		"up",
		"up",
		"up",
		"down",
		"down",
		"all",
		"ask",
		"ask",
		"tell",
		"set",
		"wait",
		"ready",
		"cancel",
	}
	if roll(2) == 1 then
		table.insert(kinds, "server")
	end
	for p = 1, roll(3) do
		table.insert(game.Ops, { At = 1, Do = "join", P = p })
	end
	local at = 1
	for _ = 1, 10 + roll(50) do
		at = math.min(at + (if roll(3) == 1 then 0 else roll(game.Frames // 12)), game.Frames)
		local what = pick(kinds)
		table.insert(game.Ops, {
			At = at,
			Do = what,
			P = if what == "load" and roll(3) == 1 then nil else roll(SLOTS),
			D = if roll(3) == 1 then "Late" else "Main",
			N = if what == "client" or what == "server" then pick({ 0, 0, 1, 20 }) else pick({ 1, 1, 3 }),
			B = pick({ "now", "now", "wait", "never" }),
		})
	end
	return game
end

function Lives.Play(game: Game): { Broken: { any }, Counts: { [string]: number } }
	local sim = Harness.SignetTest.Loopback(DEFINES.Main, {
		Players = 0,
		Manual = true,
		Mode = game.Mode,
		Seed = game.Seed,
		Conditions = LINES[game.Line],
	})
	local mock = sim._MockNet
	local broken, counts = {}, {}
	local frame, n = 0, 0
	local function count(what: string)
		counts[what] = (counts[what] or 0) + 1
	end
	local function fail(promise: string, detail: string)
		table.insert(broken, { Promise = promise, Detail = detail, At = frame / 60 })
	end
	local quiet = Net.OnLog(function(record)
		if game.Print then
			print(record.Level, record.Code, record.Message)
		end
		if record.Level == "Error" then
			fail("nothing of Signet's own fails", `{record.Code}: {record.Message}`)
		end
	end, { Replace = true })

	-- Each life tracks a runtime, its faces, birth and end frames and the player and
	-- slot where applicable.
	local server: any = nil
	local clients: { [number]: any } = {}
	local gone: { any } = {} -- players who left
	local ended: { any } = {} -- lives that ended
	local sent: { [number]: any } = {}
	local later: { any } = {}
	local waits: { any } = {}
	local values = { Main = 0, Late = 0 } -- values set by the current server

	local function spawn(fn: () -> ())
		return MockNet.Spawn(mock, fn)
	end

	-- Check the member and send number against the life that receives the event.
	local function hear(life: any, member: string, id: number, from: any?)
		local one = sent[id]
		if one == nil or one.Member ~= member then
			fail("only what was sent is heard", `{member} #{id}`)
			return
		end
		count(`heard {member}`)
		-- Check the intended player across all their lives.
		if if life.Player == nil then one.From.Player == nil else one.To[life.Player] == nil then
			fail("only who it was for hears it", `{member} #{id}`)
		end
		local key = life.Player or "S"
		if one.Heard[key] then
			fail("nothing comes twice", `{member} #{id}`)
		end
		one.Heard[key] = true
		if from ~= nil and from ~= one.Player then
			fail("the sender is who sent it", `{member} #{id}`)
		end
		local lane = `{member} {if one.Player ~= nil then one.Player.UserId else ""}`
		local last = life.Last[lane]
		if member ~= "Main.Ask" and member ~= "Late.Ask" and member ~= "Main.Tell" and member ~= "Late.Tell" then
			if last ~= nil and last.Id > id and last.From == one.From then
				fail("what one sent arrives in order", `{member} #{id} after #{last.Id}`)
			end
			life.Last[lane] = { Id = id, From = one.From }
		end
	end
	local function alive(life: any): boolean
		return life.Died == nil
	end

	local function load(life: any, name: string)
		if life.Faces[name] ~= nil then
			return
		end
		local up = life.Player == nil
		Runtime.Register(life.Rt, RECORDS[name])
		local face = Internal.Faces.Build(life.Rt, RECORDS[name], if up then "Server" else "Client")
		life.Faces[name] = face
		local function answer(member: string, from: any?, id: number)
			hear(life, member, id, from)
			local how = sent[id].B
			if how == "wait" then
				sim.Wait(0.2)
			elseif how == "never" then
				sim.Wait(1000)
			end
			return (id * 7) % 2 ^ 32
		end
		if up then
			face.Up.On(function(from, id)
				hear(life, `{name}.Up`, id, from)
			end)
			face.Ask.Handle(function(from, id)
				return (answer(`{name}.Ask`, from, id))
			end)
			values[name] = 0
			face.Score.Set(0)
		else
			face.Down.On(function(id)
				hear(life, `{name}.Down`, id)
			end)
			face.Tell.Handle(function(id)
				return (answer(`{name}.Tell`, nil, id))
			end)
			face.Score.Observe(function(value)
				life.Seen[name] = value
			end)
		end
	end
	local function begin(rt: any, player: any?): any
		local life = { Rt = rt, Player = player, Faces = {}, Born = frame, Last = {}, Seen = {}, Was = false }
		load(life, "Main")
		return life
	end
	local function fresh(player: any?): any
		local seams = if player ~= nil then MockNet.ClientSeams(mock, player) else MockNet.ServerSeams(mock)
		local rt = Runtime.New({
			Realm = if player ~= nil then "Client" else "Server",
			Name = "Life",
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
			Config = if player == nil then { Profile = { Mode = game.Mode } } else nil,
		})
		local life = begin(rt, player)
		Runtime.Start(rt)
		return life
	end
	local function over(life: any)
		life.Died = frame
		Runtime.Stop(life.Rt)
		table.insert(ended, life)
	end

	local function ready(client: any): boolean
		return server ~= nil and Runtime.IsReady(client.Rt) and Runtime.IsReady(server.Rt, client.Player)
	end
	-- Both sides must still be on their first attempt to connect.
	local function early(client: any): boolean
		return server ~= nil and client.First and not client.Was and not client.Restarted and server.First
	end
	local function record(member: string, from: any, player: any?, op: any, to: { any }): number
		n += 1
		local one =
			{ Member = member, From = from, Player = player, B = op.B, To = {}, Must = {}, Heard = {}, At = frame }
		for _, client in to do
			one.To[client.Player] = client
			one.Must[client.Player] = ready(client) or early(client)
		end
		sent[n] = one
		return n
	end

	local acts = {}
	local function arrive(op): any?
		if clients[op.P] ~= nil then
			return nil
		end
		table.clear(sim._Records)
		local player = sim.AddPlayer({ UserId = 500 + op.P })
		local life = begin(sim._ClientRuntime(player), player)
		life.First = true
		clients[op.P] = life
		return life
	end
	function acts.join(op)
		arrive(op)
	end
	function acts.leave(op)
		local life = clients[op.P]
		if life == nil then
			return
		end
		clients[op.P] = nil
		life.Died = frame
		table.insert(ended, life)
		table.insert(gone, life.Player)
		sim.RemovePlayer(life.Player)
		Runtime.Stop(life.Rt)
	end
	function acts.rejoin(op)
		acts.leave(op)
		arrive(op)
	end
	function acts.client(op)
		local life = clients[op.P]
		if life == nil or alive(life) == false then
			return
		end
		over(life)
		local player = life.Player
		local function again()
			if clients[op.P] == life then
				local new = fresh(player)
				new.Restarted = true
				clients[op.P] = new
			end
		end
		if op.N == 0 then
			again()
		else
			table.insert(later, { At = frame + op.N, Run = again })
		end
	end
	function acts.server(op)
		if server == nil then
			return
		end
		over(server)
		server = nil
		local function again()
			server = fresh(nil)
		end
		if op.N == 0 then
			again()
		else
			table.insert(later, { At = frame + op.N, Run = again })
		end
	end
	function acts.load(op)
		local life = if op.P == nil then server else clients[op.P]
		if life ~= nil and alive(life) then
			load(life, "Late")
		end
	end
	local function up(op): (any, any)
		local life = clients[op.P]
		if life == nil or not alive(life) then
			return nil, nil
		end
		return life, life.Faces[op.D]
	end
	function acts.up(op)
		local life, face = up(op)
		for _ = 1, if face ~= nil then op.N else 0 do
			local id = record(`{op.D}.Up`, life, life.Player, op, {})
			if server ~= nil then
				sent[id].Must.S = (ready(life) or early(life)) and server
			end
			face.Up.Fire(id)
		end
	end
	function acts.down(op)
		local life = clients[op.P]
		local face = if server ~= nil then server.Faces[op.D] else nil
		if life == nil or face == nil or not alive(life) then
			return
		end
		for _ = 1, op.N do
			face.Down.Fire(life.Player, record(`{op.D}.Down`, server, nil, op, { life }))
		end
	end
	function acts.all(op)
		local face = if server ~= nil then server.Faces[op.D] else nil
		if face == nil then
			return
		end
		local to = {}
		for _, life in clients do
			table.insert(to, life)
		end
		face.Down.FireAll(record(`{op.D}.Down`, server, nil, op, to))
	end
	-- Track the call, its waiting thread and the frame by which it must finish.
	local function call(op, life: any, id: number, ask: () -> any)
		-- Allow 180 frames for the timeout and the extra time due to ping.
		local wait = { What = sent[id].Member .. ` #{id}`, By = frame + 180, Life = life }
		table.insert(waits, wait)
		wait.Thread = spawn(function()
			local ok, result = pcall(ask)
			if wait.Done then
				fail("a call ends once", wait.What)
			end
			wait.Done = true
			local both = life.Died == nil and sent[id].Other ~= nil and sent[id].Other.Died == nil
			if not ok then
				fail("Try does not raise", `{wait.What}: {result}`)
			elseif result.Ok then
				count("answered")
				if result.Value ~= (id * 7) % 2 ^ 32 then
					fail("an answer is its own", `{wait.What}: {result.Value}`)
				end
			elseif both and sent[id].Sure and op.B == "now" and result.Error ~= "Busy" then
				fail("a call between two who know each other is answered", `{wait.What}: {result.Error}`)
			else
				count(`call {result.Error}`)
			end
		end)
	end
	function acts.ask(op)
		local life, face = up(op)
		for _ = 1, if face ~= nil then op.N else 0 do
			local id = record(`{op.D}.Ask`, life, life.Player, op, {})
			if server ~= nil then
				sent[id].Other, sent[id].Sure = server, ready(life) and op.D == "Main"
			end
			call(op, life, id, function()
				return face.Ask.Try(id)
			end)
		end
	end
	function acts.tell(op)
		local life = clients[op.P]
		local face = if server ~= nil then server.Faces[op.D] else nil
		if life == nil or face == nil or not alive(life) then
			return
		end
		for _ = 1, op.N do
			local id = record(`{op.D}.Tell`, server, nil, op, { life })
			sent[id].Other, sent[id].Sure = life, ready(life) and op.D == "Main"
			call(op, server, id, function()
				return face.Tell.Try(life.Player, id)
			end)
		end
	end
	function acts.set(op)
		if server ~= nil and server.Faces[op.D] ~= nil then
			n += 1
			values[op.D] = n
			server.Faces[op.D].Score.Set(n)
		end
	end
	function acts.wait(op)
		local life, face = up(op)
		if face ~= nil then
			local wait = { What = `{op.D}.Down.Wait`, By = math.huge, Life = life }
			table.insert(waits, wait)
			wait.Thread = spawn(function()
				local id = face.Down.Wait()
				if sent[id] == nil or sent[id].Member ~= `{op.D}.Down` then
					fail("Wait gives what was sent", `#{id}`)
				end
				wait.Done = true
			end)
		end
	end
	function acts.ready(op)
		local life = clients[op.P]
		if life == nil then
			return
		end
		local function waitFor(who: any, player: any?)
			if who == nil or not alive(who) then
				return
			end
			local wait = { What = "WaitReady", By = frame + 125, Life = who }
			table.insert(waits, wait)
			wait.Thread = spawn(function()
				local ok = Runtime.WaitReady(who.Rt, player, 2)
				wait.Done = true
				if ok and alive(who) and not Runtime.IsReady(who.Rt, player) and who.Died == nil then
					count("ready, then not")
				end
			end)
		end
		waitFor(life, nil)
		waitFor(server, life.Player)
	end
	function acts.cancel(op)
		local open = {}
		for _, wait in waits do
			if not wait.Done and coroutine.status(wait.Thread) == "suspended" then
				table.insert(open, wait)
			end
		end
		local wait = open[(op.P * 7 + #open) % math.max(#open, 1) + 1]
		if wait ~= nil then
			wait.Done = true
			coroutine.close(wait.Thread)
			count("cancelled")
		end
	end

	local function step()
		frame += 1
		for _, one in table.clone(later) do
			if one.At <= frame then
				table.remove(later, table.find(later, one))
				one.Run()
			end
		end
		MockNet.Step(mock)
		for _, err in MockNet.TakeErrors(mock) do
			fail("no thread fails", err)
		end
		for _, life in clients do
			life.Was = life.Was or (server ~= nil and Runtime.IsReady(life.Rt))
		end
		for _, wait in waits do
			if not wait.Done and frame > wait.By then
				fail("every wait ends", `{wait.What} of frame {wait.By}`)
				wait.Done = true
			end
		end
	end
	local function run(op)
		local ok, err = pcall(acts[op.Do], op)
		count(`do {op.Do}`)
		if not ok then
			fail("the game's calls do not raise", `{op.Do}: {err}`)
		end
	end

	-- Check which sends must have reached everyone still present.
	local function check()
		for id, one in sent do
			for key, must in one.Must do
				local ends = if key == "S" then must else one.To[key]
				if
					must
					and ends.Died == nil
					and one.From.Died == nil
					and not one.Heard[key]
					and not one.Member:find("[AT][se][kl]")
				then
					fail("what both ends lived through arrives", `{one.Member} #{id} of frame {one.At}`)
				end
			end
		end
		for _, life in clients do
			for name in life.Faces do
				if life.Seen[name] ~= values[name] or life.Faces[name].Score.Get() ~= values[name] then
					fail("a value is what it was last set to", `{name}: {life.Seen[name]}, not {values[name]}`)
				end
			end
			-- In Mode Off, restarting both sides together can deliver the previous
			-- client's Welcome to its replacement.
			local crossed = game.Mode == "Off" and life.Restarted and not server.First
			local state = if crossed then nil else server.Rt.PlayerStates[life.Player]
			for reason, times in if state ~= nil then state.Strikes else {} do
				if reason ~= "PreHandshake" then
					fail("an honest client earns no strike", `{reason} {times}`)
				end
			end
			-- Frames from previous keys can arrive for one round trip. Allow a few
			-- PreHandshake strikes but flag a score of five or more.
			local score = if state ~= nil then Runtime.Score(server.Rt, life.Player) else 0
			if score >= 5 then
				fail("an honest client earns no score", `{score}`)
			end
		end
	end

	-- Count entries in every table reachable from the runtime.
	local function size(root: any): (number, { [string]: number })
		local seen, entries, where = {}, 0, {}
		local function walk(value, path: string)
			local meta = if type(value) == "table" then getmetatable(value) else nil
			local weak = type(meta) == "table" and rawget(meta, "__mode") ~= nil
			if type(value) ~= "table" or seen[value] or weak then
				return
			end
			seen[value] = true
			for k, v in next, value do
				entries += 1
				where[path] = (where[path] or 0) + 1
				local name = if type(k) == "string" then k else "[]"
				walk(k, `{path}.<{name}>`)
				walk(v, `{path}.{name}`)
			end
		end
		walk(root, "rt")
		return entries, where
	end

	local held: { [any]: any } = {}
	local function round()
		local at, start = 1, frame
		MockNet.SetConditions(mock, LINES[game.Line])
		while frame < start + game.Frames do
			while game.Ops[at] ~= nil and game.Ops[at].At <= frame - start + 1 do
				run(game.Ops[at])
				at += 1
			end
			step()
		end
		MockNet.SetConditions(mock, { Latency = 0.02, Jitter = 0, Loss = 0, Resend = 0 })
		while #later > 0 do
			step()
		end
		load(server, "Late")
		for _, life in clients do
			load(life, "Late")
		end
		-- Allow the longest Hello retry interval for everyone to reconnect
		-- and receive new sends.
		local limit = frame + 60 * 15
		local function all(): boolean
			for _, life in clients do
				if not ready(life) then
					return false
				end
			end
			return true
		end
		while not all() and frame < limit do
			step()
		end
		if not all() then
			fail("everyone comes back", `after {(limit - frame) / 60 + 15} s`)
			return
		end
		for _ = 1, 100 do
			step()
		end
		check()
		count("second half")
		for slot in clients do
			for _, name in { "Main", "Late" } do
				for _, what in { "up", "down", "ask", "tell", "all", "set" } do
					run({ Do = what, P = slot, D = name, N = 1, B = "now" })
				end
			end
		end
		for _ = 1, 100 do
			step()
		end
		check()
		-- Check that departed players and ended lives leave no state behind.
		for slot in table.clone(clients) do
			acts.leave({ P = slot })
		end
		for _ = 1, 100 do
			step()
		end
		for _, player in gone do
			for _, path in Harness.Leaks(server.Rt, player) do
				fail("nothing is left of who is gone", path)
			end
		end
		local sizes = held[server] or {}
		held[server] = sizes
		local entries, where = size(server.Rt)
		table.insert(sizes, entries)
		-- The first rounds fill the pools before sizes can be compared.
		if #sizes == 2 then
			held[sizes] = where
		elseif #sizes >= 4 and entries > sizes[2] + 40 then
			local more = {}
			for path, many in where do
				if many > (held[sizes][path] or 0) then
					table.insert(more, `{path} {held[sizes][path] or 0} to {many}`)
				end
			end
			table.sort(more)
			fail("what a server holds does not grow", `{table.concat(sizes, " ")}: {table.concat(more, ", ")}`)
		end
		for _, timer in mock.Timers do
			if not timer.Cancelled and type(timer.Fn) ~= "thread" then
				for _, life in ended do
					if life.Player ~= nil and timer.Owner == mock.Conns[life.Player].Endpoint then
						fail("no timer is left of a life that ended", tostring(timer.At))
					end
				end
			end
		end
	end
	local ok, err = xpcall(function()
		server = begin(sim._ServerRuntime, nil)
		server.First = true
		for _ = 1, game.Rounds do
			round()
		end
	end, function(e)
		return `{e}\n{debug.traceback()}`
	end)
	if not ok then
		fail("the game can be played", tostring(err))
	end
	quiet:Disconnect()
	if server ~= nil then
		Runtime.Stop(server.Rt)
	end
	for _, life in clients do
		Runtime.Stop(life.Rt)
	end
	pcall(sim.Destroy)
	return { Broken = broken, Counts = counts }
end

--- Removes one action at a time while the game still breaks the same promise.
function Lives.Shrink(game: Game, promise: string): Game
	local best, again = game, true
	while again do
		again = false
		for at = #best.Ops, 1, -1 do
			local less = table.clone(best)
			less.Ops = table.clone(best.Ops)
			table.remove(less.Ops, at)
			for _, one in Lives.Play(less).Broken do
				if one.Promise == promise then
					best, again = less, true
					break
				end
			end
		end
	end
	return best
end

return Lives
