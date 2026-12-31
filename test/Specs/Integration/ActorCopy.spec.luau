--!nonstrict
-- Each Actor has its own module cache. Requiring a define there must leave networking
-- to the main VM.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach
local describeLune = if TestHost.IsLune then describe else describe.skip
local Signet = ReplicatedStorage.Packages.Signet

type Copy = {
	Net: any,
	Api: any,
	Bundle: any,
	Require: (module: Instance) -> any,
	HasRun: (module: Instance) -> boolean,
	Connects: { string },
	Fires: { string },
	Logs: { string },
	Stamps: number,
}

local live: { Copy } = {}
local hadRemotes = Signet:FindFirstChild("Remotes") ~= nil
local remoteAttributes = if hadRemotes then Signet.Remotes:GetAttributes() else {}

-- A live copy publishes its mode and owner stamp where later VMs can find them.
afterEach(function()
	for _, copy in live do
		pcall(copy.Net.Stop)
	end
	table.clear(live)
	local remotes = Signet:FindFirstChild("Remotes")
	if remotes ~= nil and not hadRemotes then
		remotes:Destroy()
	elseif remotes ~= nil then
		for name in remotes:GetAttributes() do
			remotes:SetAttribute(name, remoteAttributes[name])
		end
	end
end)

-- Give each VM its own module cache while sharing the simulated place.
local function loadCopy(actor: boolean, root: Instance?): Copy
	TestHost.Raw.SetActor(actor)
	local requireCopy, hasRun = TestHost.Raw.NewRequireScope()
	local copy: Copy = {
		Net = nil,
		Api = nil,
		Bundle = nil,
		Require = requireCopy,
		HasRun = hasRun,
		Connects = {},
		Fires = {},
		Logs = {},
		Stamps = 0,
	}
	local Transport = requireCopy(Signet.Platform.Transport)
	local realTransport = Transport.Roblox
	Transport.Roblox = function(realm, packageRoot)
		local transport = realTransport(realm, root or packageRoot)
		local connect = transport.Connect
		transport.Connect = function(lane, handler)
			table.insert(copy.Connects, lane)
			return connect(lane, handler)
		end
		for _, verb in { "FireServer", "FireClient", "FireAllClients" } do
			local fire = transport[verb]
			transport[verb] = function(lane, ...)
				table.insert(copy.Fires, `{verb} {lane}`)
				return fire(lane, ...)
			end
		end
		return transport
	end
	local Platform = requireCopy(Signet.Platform.Roblox)
	local realHost = Platform.Host
	Platform.Host = function(realm, packageRoot)
		local host = realHost(realm, root or packageRoot)
		local stamp = host.OwnerStamp
		host.OwnerStamp = function(stampRealm, value)
			if value ~= nil then
				copy.Stamps += 1
			end
			return stamp(stampRealm, value)
		end
		return host
	end
	requireCopy(Signet.Features.Log).OnLog(function(record)
		table.insert(copy.Logs, record.Code)
	end)
	copy.Net = requireCopy(Signet)
	copy.Api = requireCopy(Signet.Api)
	table.insert(live, copy)
	return copy
end

local function define(copy: Copy): any
	local Net = copy.Net
	local t = Net.T
	return Net.Define("ActorCopy", {
		Ping = Net.ToServer(t.U16),
		Note = Net.ToClient(t.U16),
		Ask = Net.Call(t.U8, t.U8),
		AskClient = Net.CallClient(t.U8, t.U8),
		Rows = Net.ToClient(t.Array({ id = t.U8, who = t.Optional(t.Instance.Player) }, 8)),
		Parts = Net.ToClient(t.Array(t.U8, 4000), { Delivery = "Unreliable", Chunk = true }),
		Plain = Net.ToClient({ n = t.U8, x = t.F32 }),
		Pair = Net.ToClientArgs(function(_n: number, _text: string) end)(t.U8, t.String(8)),
		Text = Net.ToClient(t.String(8)),
		Loose = Net.ToClient(t.Unknown()),
		Where = Net.ToClient({ at = t.Vector3(), facing = t.CFrame() }),
		Spot = Net.ToClient({ id = t.U8, at = t.Vector3() }, { Delivery = "Latest", LatestKey = "id" }),
		Race = Net.ToClient({ n = t.U8 }, { Delivery = "Unordered" }),
	}, { Audience = "Everyone" })
end

-- This host runs task.defer and task.delay in real time, so the test takes control of
-- the outbox flush.
local function outbox(copy: Copy): any
	local Outbox = copy.Require(Signet.Features.ActorOutbox)
	Outbox.Schedule = function() end
	Outbox.Retry = function() end
	return Outbox
end

-- Server bridges live in ServerStorage and use their owner's token as their name.
local function bridges(): { Instance }
	local found = {}
	for _, child in game:GetService("ServerStorage"):GetChildren() do
		if string.find(child.Name, "SignetActorBridge_", 1, true) == 1 then
			table.insert(found, child)
		end
	end
	return found
end

-- The default runtime follows the real clock on this host. The limit is in seconds
-- because the length of task.wait() depends on the system.
local function stepUntil(done: () -> boolean)
	local deadline = os.clock() + 9
	while not done() and os.clock() < deadline do
		TestHost.Step(1)
		task.wait()
	end
end

-- Start the main VM in the same way as the control case.
local function startMain(root: Instance?): (Copy, any)
	local copy = loadCopy(false, root)
	copy.Bundle = define(copy)
	local _ = copy.Bundle.Server
	TestHost.Step(3)
	local rt = copy.Api.Default()
	stepUntil(function()
		return rt.State == "Started"
	end)
	TestHost.Step(2)
	expect(rt.State).toBe("Started")
	return copy, rt
end

-- The error must distinguish an inert Actor copy from edit mode.
local function expectActorError(name: string, fn: (...any) -> ...any, ...: any)
	local ok, err = pcall(fn, ...)
	expect(ok).toBe(false)
	expect(tostring(err)).toContain(`'{name}' was called inside an Actor`)
	expect(tostring(err)).never.toContain("SignetTest.Mock")
end

describeLune("an Actor VM's copy of Signet", function()
	it("probes task.synchronize: it raises outside an Actor and returns at once inside one", function()
		local Env = TestHost.Raw.NewRequireScope()(Signet.Core.Env)
		expect((pcall(task.synchronize))).toBe(false)
		expect(Env.InActor()).toBe(false)
		TestHost.Raw.SetActor(true)
		Env.Override(nil)
		expect((pcall(task.synchronize))).toBe(true)
		expect(Env.InActor()).toBe(true)
		TestHost.Raw.SetActor(false)
		Env.Override(nil)
		expect(Env.InActor()).toBe(false)
	end)

	it(
		"trusts only the engine's synchronize: an emulator's Luau-written no-op leaves the answer to desynchronize",
		function()
			-- The bench simulator supplies a no-op task.synchronize. Trusting that
			-- alone would leave every copy inert.
			local emulated = setmetatable({ synchronize = function() end }, { __index = task })
			local Env = TestHost.Raw.NewRequireScope({ task = emulated })(Signet.Core.Env)
			local answers = { Env.InActor() }
			TestHost.Raw.SetActor(true)
			Env.Override(nil)
			table.insert(answers, Env.InActor())
			expect(answers).toEqual({ false, true })
		end
	)

	it("answers true when synchronize cannot yield from a parallel phase inside a metamethod", function()
		-- An Actor can first touch the lazy Server face inside a parallel callback.
		local parallel = setmetatable({
			synchronize = function()
				error("attempt to yield across metamethod/C-call boundary", 0)
			end,
		}, { __index = task })
		local parallelGame = setmetatable({}, {
			__index = function()
				error("GetService is not safe to call in parallel", 0)
			end,
		})
		local Env = TestHost.Raw.NewRequireScope({ task = parallel, game = parallelGame })(Signet.Core.Env)
		local face = setmetatable({}, {
			__index = function()
				return Env.InActor()
			end,
		})
		TestHost.Raw.SetActor(true)
		expect(face.Server).toBe(true)
		expect(Env.ActorState.Value).toBe(true)
		-- Studio raises this exact error on the main VM. It must not identify the
		-- caller as an Actor.
		local mainVm = setmetatable({
			synchronize = function()
				error("task.synchronize() may only be called from a script that is a descendant of an Actor", 0)
			end,
		}, { __index = task })
		TestHost.Raw.SetActor(false)
		local MainEnv = TestHost.Raw.NewRequireScope({ task = mainVm })(Signet.Core.Env)
		local mainFace = setmetatable({}, {
			__index = function()
				return MainEnv.InActor()
			end,
		})
		expect(mainFace.Server).toBe(false)
	end)

	it("keeps no realm, Studio or live answer read from an Actor's parallel phase", function()
		-- A failed parallel GetService must not cache an incorrect realm.
		local serial = false
		local runService = {
			IsServer = function()
				return true
			end,
			IsStudio = function()
				return true
			end,
		}
		local actorGame = setmetatable({}, {
			__index = function(_, key)
				if not serial then
					error("GetService is not safe to call in parallel", 0)
				end
				return if key == "GetService"
					then function()
						return runService
					end
					else 0
			end,
		})
		local parallel = setmetatable({
			synchronize = function()
				error("attempt to yield across metamethod/C-call boundary", 0)
			end,
		}, { __index = task })
		TestHost.Raw.SetActor(true)
		local Env = TestHost.Raw.NewRequireScope({ task = parallel, game = actorGame })(Signet.Core.Env)
		expect(Env.Realm()).toBeNil()
		expect(Env.IsStudio()).toBe(false)
		expect(Env.IsLive()).toBe(false)
		serial = true
		expect(Env.Realm()).toBe("Server")
		expect(Env.IsStudio()).toBe(true)
		expect(Env.IsLive()).toBe(false)
		TestHost.Raw.SetActor(false)
	end)

	it("control: the same copy on the main VM starts by NO_BOOT, stamps its owner and connects its lanes", function()
		local copy = loadCopy(false)
		-- Indexing the lazy face builds the default runtime as it does in Studio.
		local _ = define(copy).Server
		-- NO_BOOT fires after two Heartbeats.
		TestHost.Step(3)
		local rt = copy.Api.Default()
		-- During startup Preload yields to task.wait, which uses real time on this
		-- host.
		stepUntil(function()
			return rt.State == "Started"
		end)
		TestHost.Step(2)
		expect(rt.EditMode).toBe(false)
		expect(rt.State).toBe("Started")
		expect(table.find(copy.Logs, "NO_BOOT")).never.toBeNil()
		expect(copy.Stamps > 0).toBe(true)
		expect(#copy.Connects > 0).toBe(true)
	end)

	it("a server Actor requiring a define module builds an inert runtime: no lane, fire, stamp or log", function()
		local copy = loadCopy(true)
		local server = define(copy).Server
		TestHost.Advance(8)
		local rt = copy.Api.Default()
		expect(rt.Host.IsRunning).toBe(false)
		expect(rt.EditMode).toBe(true)
		expect(rt.State).toBe("Created")
		copy.Api.Start()
		TestHost.Advance(1)
		expect(rt.State).toBe("Created")
		expect({ copy.Connects, copy.Fires, copy.Stamps, copy.Logs }).toEqual({ {}, {}, 0, {} })
		-- A send waits in this VM's outbox. Only the main VM may send
		-- it over the network.
		local Outbox = outbox(copy)
		server.Note.FireAll(1)
		Outbox.Flush(rt)
		expect({ copy.Connects, copy.Fires, copy.Stamps, copy.Logs }).toEqual({ {}, {}, 0, {} })
		expect(#bridges()).toBe(0)
	end)

	it("a server Actor's CallClient Invoke and WaitReady(player) raise the Actor error", function()
		local player = TestHost.AddPlayer({ UserId = 94 })
		local copy = loadCopy(true)
		local server = define(copy).Server
		TestHost.Advance(1)
		expectActorError("ActorCopy.AskClient.Invoke", server.AskClient.Invoke, player, 1)
		-- An inert copy never becomes ready. Without a timeout, missing the Actor check
		-- would hang this call.
		expectActorError("Net.Server.WaitReady", copy.Net.Server.WaitReady, player)
		expect({ copy.Connects, copy.Fires, copy.Stamps }).toEqual({ {}, {}, 0 })
		expect({ table.find(copy.Logs, "NO_BOOT"), table.find(copy.Logs, "SECOND_COPY") }).toEqual({})
	end)

	it("a client Actor that requires a define module sends no Hello and connects no lane", function()
		local player = TestHost.AddPlayer({ UserId = 91 })
		TestHost.Raw.SetRealm("Client", player)
		local copy = loadCopy(true)
		local client = define(copy).Client
		-- Twelve seconds covers NO_BOOT, the owner wait and the 10 seconds allowed for
		-- the Remotes folder to replicate.
		TestHost.Advance(12)
		local rt = copy.Api.Default()
		expect(rt.Realm).toBe("Client")
		expect(rt.EditMode).toBe(true)
		expect(rt.State).toBe("Created")
		expect({ copy.Connects, copy.Fires, copy.Stamps, copy.Logs }).toEqual({ {}, {}, 0, {} })
		-- Without a main VM for 30 seconds the outbox drops both sends and logs once.
		local Outbox = outbox(copy)
		for value = 1, 2 do
			client.Ping.Fire(value)
			Outbox.Flush(rt)
			for _ = 1, 600 do -- retries at 50 ms intervals
				Outbox.Flush(rt, true)
			end
		end
		expect({ copy.Connects, copy.Fires, copy.Stamps, copy.Logs }).toEqual({ {}, {}, 0, { "ACTOR_BRIDGE_MISSING" } })
	end)

	it("a client Actor's Invoke, Try and WaitReady raise the Actor error, not edit mode's mock advice", function()
		local player = TestHost.AddPlayer({ UserId = 95 })
		TestHost.Raw.SetRealm("Client", player)
		local copy = loadCopy(true)
		local client = define(copy).Client
		TestHost.Advance(1)
		expectActorError("ActorCopy.Ask.Invoke", client.Ask.Invoke, 1)
		expectActorError("ActorCopy.Ask.Invoke", client.Ask.Try, 1)
		expectActorError("Net.Client.WaitReady", copy.Net.Client.WaitReady)
		expect({ copy.Connects, copy.Fires, copy.Stamps, copy.Logs }).toEqual({ {}, {}, 0, {} })
	end)

	-- An Actor's listeners and Guards would never run. Its values could never leave and
	-- the main VM would treat its tickets as forged.
	it("refuses all else that needs the network, in either phase", function()
		local player = TestHost.AddPlayer({ UserId = 96 })
		local function nothing() end
		local bag = { a = 1 }
		for _, realm in { "Server", "Client" } do
			TestHost.Raw.SetRealm(realm, if realm == "Client" then player else nil)
			local Net = loadCopy(true).Net
			local t = Net.T
			local face = Net.Define("ActorRefuses", {
				Both = Net.Duplex(t.U8),
				Ask = Net.Call(t.U8, t.U8),
				AskClient = Net.CallClient(t.U8, t.U8),
				Score = Net.Value(t.U8),
				Bag = Net.Value(t.Map(t.String(8), t.U8, 8), { Delta = true }),
			})[realm]
			local verbs: { [string]: { [string]: { any } } }
			if realm == "Client" then
				verbs = {
					Both = { On = { nothing }, Once = { nothing }, Wait = {} },
					AskClient = { Handle = { nothing } },
					Score = { Get = {}, Observe = { nothing } },
				}
			else
				local team = Net.Group("Red")
				verbs = {
					Both = { On = { nothing }, Once = { nothing }, Wait = {}, Guard = { nothing } },
					Ask = { Handle = { nothing }, Guard = { nothing } },
					Score = {
						Get = {},
						Set = { 1 },
						GetFor = { player },
						SetFor = { player, 1 },
						ClearFor = { player },
						SetForGroup = { team, 1 },
						ClearForGroup = { team },
					},
					Bag = { Patch = { bag }, PatchFor = { player, bag }, PatchForGroup = { team, bag } },
				}
			end
			-- Run in parallel first so a serial call cannot preload a
			-- missing dependency.
			for _, parallel in { true, false } do
				TestHost.Raw.SetParallel(parallel)
				for member, calls in verbs do
					for verb, args in calls do
						expectActorError(`ActorRefuses.{member}.{verb}`, face[member][verb], table.unpack(args))
					end
				end
				expectActorError("ActorRefuses.Both.Iter", Net.Iter, face.Both)
				for name, call in Net[realm] do
					expectActorError(`Net.{realm}.{name}`, call)
				end
				TestHost.Raw.SetParallel(false)
			end
			-- These operations need only the Actor's own state.
			Net.Use({ Name = "ActorRefuses", Outbound = nothing })
			expect(Net.Stats().Definitions).never.toBeNil()
			expect(Net.Now() > 0).toBe(true)
			if realm == "Server" then
				expect(type(Net.Near(Vector3.zero, 10))).toBe("function")
			end
		end
	end)
end)

describeLune("a second live copy of Signet", function()
	it("refuses listeners, handlers and values as it refuses sends; the first copy works on", function()
		local main = startMain()
		local second = loadCopy(false)
		local Net = second.Net
		local t = Net.T
		local server = define(second).Server
		local score = Net.Define("ActorCopySecond", { Score = Net.Value(t.U8) }).Server.Score
		local early = server.Ping.On(print) -- still waiting for the first copy to leave
		stepUntil(function()
			return table.find(second.Logs, "SECOND_COPY") ~= nil
		end)
		expect(table.find(second.Logs, "SECOND_COPY")).never.toBeNil()
		local function refuses(name: string, call: () -> ())
			local ok, err = pcall(call)
			expect({ name, ok, string.find(tostring(err), "(SECOND_COPY)", 1, true) ~= nil }).toEqual({
				name,
				false,
				true,
			})
		end
		for name, call in
			{
				["Note.Fire"] = function()
					server.Note.FireAll(1)
				end,
				["Ping.On"] = function()
					server.Ping.On(print)
				end,
				["Ping.Guard"] = function()
					server.Ping.Guard(print)
				end,
				["Ask.Handle"] = function()
					server.Ask.Handle(print)
				end,
				["Score.Set"] = function()
					score.Set(1)
				end,
			} :: { [string]: () -> () }
		do
			refuses(name, call)
		end
		for name, call in Net.Server do
			refuses(`Net.Server.{name}`, call)
		end
		early:Disconnect()
		local own = main.Net.Define("ActorCopyFirst", { Ping = main.Net.ToServer(main.Net.T.U8) }).Server
		expect(own.Ping.On(print).Connected).toBe(true)
	end)
end)

describeLune("an Actor's sends reach the main VM's copy", function()
	-- Count sends by member in the main VM, omitting members that send nothing.
	local function sentBy(rt): { [string]: number }
		local sent = {}
		for _, ds in rt.DefineList do
			for _, ms in ds.Members do
				sent[ms.Record.Path] = if ms.Stats.Sent ~= 0 then ms.Stats.Sent else nil
			end
		end
		return sent
	end

	it("over a BindableEvent of its own that the realm's owner makes, and takes away when it stops", function()
		local main, mainRt = startMain()
		local made = bridges()
		expect(#made).toBe(1)
		expect(made[1]:IsA("BindableEvent")).toBe(true)
		-- The bridge name is the owner token from the stamp on the
		-- package's Remotes folder.
		local attribute = main.Require(Signet.Core.Const).OwnerAttribute.Server
		local token = string.match(Signet.Remotes:GetAttribute(attribute), "^(.-)|")
		expect(made[1].Name).toBe("SignetActorBridge_" .. token)
		local actor = loadCopy(true)
		local server = define(actor).Server
		local Outbox = outbox(actor)
		local actorRt = actor.Api.Default()
		expect(main.Require ~= actor.Require and mainRt ~= actorRt).toBe(true)
		-- The Actor loads its outbox with the first define's faces. The main VM loads
		-- its intake only when the first batch arrives.
		local loaded = { actor.HasRun(Signet.Features.ActorOutbox), main.HasRun(Signet.Features.ActorIntake) }
		expect(loaded).toEqual({ true, false })
		server.Note.FireAll(5)
		server.Note.FireAllEach({ 6, 7 })
		server.Note.FireList({}, 8)
		expect(sentBy(mainRt)).toEqual({})
		Outbox.Flush(actorRt)
		TestHost.Step(2)
		expect(sentBy(mainRt)).toEqual({ Note = 4 })
		expect(sentBy(actorRt)).toEqual({})
		expect({ actor.Connects, actor.Fires, actor.Stamps, actor.Logs }).toEqual({ {}, {}, 0, {} })
		expect(table.find(main.Logs, "ACTOR_BRIDGE_REFUSED")).toBeNil()
		expect({ main.HasRun(Signet.Features.ActorIntake), main.HasRun(Signet.Features.ActorOutbox) }).toEqual({
			true,
			false,
		})
		-- Stopping the main VM removes its bridge, so the next batch has to wait.
		main.Net.Stop()
		expect(#bridges()).toBe(0)
		server.Note.FireAll(9)
		Outbox.Flush(actorRt)
		expect(actor.Logs).toEqual({})
		-- The next owner has a different token and bridge. The waiting batch must find
		-- that bridge on its next retry.
		local _, nextRt = startMain()
		expect({ #bridges(), bridges()[1] ~= made[1] }).toEqual({ 1, true })
		Outbox.Flush(actorRt, true)
		TestHost.Step(2)
		expect(sentBy(nextRt)).toEqual({ Note = 1 })
		expect(actor.Logs).toEqual({})
	end)

	it("waits while the realm's owner has no bridge (a copy from before the bridge), and says so after 30 s", function()
		startMain()
		bridges()[1]:Destroy()
		local actor = loadCopy(true)
		local server = define(actor).Server
		local Outbox = outbox(actor)
		local actorRt = actor.Api.Default()
		server.Note.FireAll(1)
		Outbox.Flush(actorRt)
		expect(actor.Logs).toEqual({})
		for _ = 1, 600 do
			Outbox.Flush(actorRt, true)
		end
		expect(actor.Logs).toEqual({ "ACTOR_BRIDGE_MISSING" })
	end)

	it("to the copy that owns its own package: two packages in one place each take their own Actors' sends", function()
		local second = Instance.new("Folder")
		second.Name = "ActorCopySecondPackage"
		second.Parent = ReplicatedStorage
		local ok, err = pcall(function()
			local _, firstRt = startMain()
			local other, otherRt = startMain(second)
			expect(#bridges()).toBe(2)
			local actors = {}
			for i, root in { false, second } do
				local actor = loadCopy(true, root or nil)
				local server = define(actor).Server
				actors[i] = { Fire = server.Note.FireAll, Outbox = outbox(actor), Runtime = actor.Api.Default() }
			end
			actors[1].Fire(1)
			actors[2].Fire(2)
			actors[2].Fire(3)
			for _, actor in actors do
				actor.Outbox.Flush(actor.Runtime)
			end
			TestHost.Step(2)
			expect({ sentBy(firstRt), sentBy(otherRt) }).toEqual({ { Note = 1 }, { Note = 2 } })
			other.Net.Stop()
			expect(#bridges()).toBe(1)
			actors[1].Fire(4)
			actors[2].Fire(5)
			for _, actor in actors do
				actor.Outbox.Flush(actor.Runtime)
			end
			TestHost.Step(2)
			expect({ sentBy(firstRt), sentBy(otherRt) }).toEqual({ { Note = 2 }, { Note = 2 } })
		end)
		for _, copy in live do
			pcall(copy.Net.Stop)
		end
		second:Destroy()
		if not ok then
			error(err, 0)
		end
	end)

	it(
		"from a parallel phase, where require and GetService fail, once the define's face was indexed in serial",
		function()
			local player = TestHost.AddPlayer({ UserId = 96 })
			local _, mainRt = startMain()
			TestHost.Raw.SetStudio(true)
			local actor = loadCopy(true)
			-- Building the face in serial loads and compiles what the
			-- parallel sends need.
			local server = define(actor).Server
			local Outbox = outbox(actor)
			local actorRt = actor.Api.Default()
			local streams = actor.Require(Signet.Sched.Stream)
			local held = streams.Depth()
			TestHost.Raw.SetParallel(true)
			local ok, err = pcall(function()
				server.Note.Fire(player, 1)
				server.Note.FireAll(2)
				server.Rows.FireAll({ { id = 1, who = player }, { id = 2 } })
				server.Note.FireExcept(player, 3)
				server.Note.FireGroup(actor.Net.Group("ActorCopyTeam"), 4)
				server.Plain.FireAll({ n = 1, x = 0.5 })
				server.Pair.Fire(player, 2, "two")
				server.Text.FireAll("text")
				server.Loose.FireAll({ list = { 1, "two", true } })
				server.Where.FireAll({ at = Vector3.new(1, 2, 3), facing = CFrame.new(4, 5, 6) })
				server.Spot.FireAll({ id = 7, at = Vector3.new(1, 2, 3) })
				server.Race.Fire(player, { n = 8 })
				-- The diagnostic modules must also be ready. A schema error should read
				-- just as it does on the main VM.
				local refusals = {
					Note = "text",
					Plain = { n = 256, x = 0 },
					Text = string.rep("x", 9),
					Where = { at = 1, facing = CFrame.new() },
					Spot = { id = "seven", at = Vector3.zero },
					Race = { n = -1 },
					Rows = { { id = 1, who = workspace } },
				}
				for name, value in refusals do
					local sent, why = pcall(server[name].FireAll, value)
					expect({ name, sent }).toEqual({ name, false })
					expect(tostring(why)).toContain(`ActorCopy.{name}.FireAll: data`)
				end
				local pair, whyPair = pcall(server.Pair.Fire, player, 2, 3)
				expect(pair).toBe(false)
				expect(tostring(whyPair)).toContain("ActorCopy.Pair.Fire: ")
				expect(streams.Depth()).toBe(held)
				local filter, whyFilter = pcall(server.Note.FireFilter, function()
					return true
				end, 5)
				expect(filter).toBe(false)
				expect(tostring(whyFilter)).toContain("a predicate cannot cross to the main VM")
				local parts, whyParts = pcall(server.Parts.FireAll, { 1, 2 })
				expect(parts).toBe(false)
				expect(tostring(whyParts)).toContain("Chunk = true cannot be sent from an Actor")
				Outbox.Flush(actorRt)
			end)
			TestHost.Raw.SetParallel(false)
			if not ok then
				error(err, 0)
			end
			TestHost.Step(2)
			expect(sentBy(mainRt)).toEqual({
				Note = 3,
				Rows = 1,
				Plain = 1,
				Pair = 1,
				Text = 1,
				Loose = 1,
				Where = 1,
				Spot = 1,
				Race = 1,
			})
		end
	)

	it("gives back the scratch of an Actor hook that yields inside a send of its own, as the main VM does", function()
		local actor = loadCopy(true)
		local Net = actor.Net
		local t = Net.T
		local server = Net.Define("ActorCopyYield", {
			Outer = Net.ToClient(t.U8),
			Inner = Net.ToClient(t.Wrap(t.U8, function(value)
				coroutine.yield()
				return value
			end, function(value)
				return value
			end)),
		}).Server
		outbox(actor)
		local streams = actor.Require(Signet.Sched.Stream)
		Net.Use({
			Name = "ActorCopyYield",
			Outbound = function(context)
				if context.Event == "ActorCopyYield.Outer" then
					server.Inner.FireAll(2)
				end
				return true
			end,
		})
		local before = streams.Depth()
		server.Outer.FireAll(1)
		expect({ streams.Depth(), streams.Encoding() }).toEqual({ before, 0 })
	end)

	it("a face first indexed in a parallel phase says what to do", function()
		local actor = loadCopy(true)
		local bundle = define(actor)
		TestHost.Raw.SetParallel(true)
		local ok, err = pcall(function()
			return bundle.Server
		end)
		TestHost.Raw.SetParallel(false)
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("parallel phase")
	end)
end)

-- Studio's command bar requires modules into a cache of its own, on the main VM.
describeLune("Net.Debug asked from another copy", function()
	local function asks(): { Instance }
		local found = {}
		for _, child in game:GetService("ServerStorage"):GetChildren() do
			if string.find(child.Name, "SignetDebug_", 1, true) == 1 then
				table.insert(found, child)
			end
		end
		return found
	end

	beforeEach(function()
		TestHost.Raw.SetStudio(true)
	end)

	afterEach(function()
		TestHost.Raw.SetStudio(false)
		TestHost.SetEcho(true)
	end)

	local function quiet(copy: Copy)
		expect({ copy.Connects, copy.Fires, copy.Stamps, copy.Logs }).toEqual({ {}, {}, 0, {} })
	end

	for _, where in { "command bar", "Actor" } do
		it(`explains the running copy's drops in the {where}, and starts nothing there`, function()
			local player = TestHost.AddPlayer({ UserId = 95 })
			local main, rt = startMain()
			expect(#asks()).toBe(1)
			local Stats = main.Require(Signet.Features.Stats)
			local ms = main.Require(Signet.Runtime).Member(rt, main.Net._Internal.BundleRecord(main.Bundle).ByPath.Ping)
			Stats.Drop(rt, ms, "Guard", player)
			local other = loadCopy(where == "Actor")
			TestHost.SetEcho(false)
			local text = other.Net.Debug.Why("ActorCopy.Ping")
			local said = TestHost.Output()
			expect(said[#said].Message).toBe(text)
			expect(text).toBe(main.Net.Debug.Why("ActorCopy.Ping"))
			expect(text).toContain("  Guard x1 (players 95), last ")
			expect(other.Net.Debug.Why("ActorCopy.Ping", player)).toContain("ActorCopy.Ping: dropped for ")
			local ok, err = pcall(other.Net.Debug.Why, 5)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain('Net.Debug.Why expects a definition path ("Combat.Hit"), got number 5')
			local findings = other.Net.Debug.Audit()
			expect(#findings > 0).toBe(true)
			expect(findings).toEqual(main.Net.Debug.Audit())
			TestHost.Advance(8) -- past NO_BOOT and the owner wait
			quiet(other)
		end)
	end

	it("adds what an Actor dropped itself, and to whom", function()
		TestHost.Raw.SetStudio(false)
		local player = TestHost.AddPlayer({ UserId = 98 })
		local main = startMain()
		local actor = loadCopy(true)
		local server = define(actor).Server
		outbox(actor)
		TestHost.SetEcho(false)
		server.Plain.Fire(player, { n = 300, x = 1 })
		server.Plain.FireAll({ n = 300, x = 1 })
		actor.Net.Use({
			Name = "Mute",
			Outbound = function()
				return false
			end,
		})
		server.Plain.Fire(player, { n = 1, x = 1 })
		local text = actor.Net.Debug.Why("ActorCopy.Plain", player)
		expect(text).toContain("\n  Invalid x2 in this Actor: the value failed its schema on send")
		expect(text).toContain("\n  UseVeto x1 in this Actor: a Net.Use hook returned false")
		expect(main.Net.Debug.Why("ActorCopy.Plain", player)).never.toContain("Invalid")
		local dropped = {}
		for _, ms in actor.Api.Default().Members do
			for _, drop in ms.Stats.Why do
				table.insert(dropped, drop.UserId or "nobody's")
			end
		end
		expect(dropped).toEqual({ 98, "nobody's", 98 })
	end)

	it("traces in the running copy until the asking one disconnects", function()
		local main, rt = startMain()
		local bar = loadCopy(false)
		TestHost.SetEcho(false)
		local first, second = bar.Net.Debug.Trace("ActorCopy.*"), bar.Net.Debug.Trace("ActorCopy.Note")
		expect({ first.Connected, second.Connected }).toEqual({ true, true })
		expect(#rt.Debug._Subscribers).toBe(2)
		first:Disconnect()
		expect({ first.Connected, second.Connected }).toEqual({ false, true })
		expect(#rt.Debug._Subscribers).toBe(1)
		second:Disconnect()
		expect(rt.Debug.Tap).toBeNil()
		quiet(bar)
		main.Net.Stop()
		expect(#asks()).toBe(0)
	end)

	it("keeps an old trace's Disconnect away from those of the copy that runs next", function()
		local bar = loadCopy(false)
		TestHost.SetEcho(false)
		local main = startMain()
		local old = bar.Net.Debug.Trace("ActorCopy.*")
		main.Net.Stop()
		local _, rt = startMain()
		bar.Net.Debug.Trace("ActorCopy.*")
		old:Disconnect()
		expect(#rt.Debug._Subscribers).toBe(1)
	end)

	it("explains drops on a live server, where Trace and Audit stay inert", function()
		TestHost.Raw.SetStudio(false)
		local main, rt = startMain()
		local actor = loadCopy(true)
		TestHost.SetEcho(false)
		expect(actor.Net.Debug.Why("ActorCopy.Ping")).toBe(main.Net.Debug.Why("ActorCopy.Ping"))
		expect(actor.Net.Debug.Why("ActorCopy.Ping")).toContain("Signet: ActorCopy.Ping: no drops recorded")
		expect(actor.Net.Debug.Trace("ActorCopy.*").Connected).toBe(false)
		expect(rt.Debug.Tap).toBeNil()
		expect(actor.Net.Debug.Audit()).toEqual({})
		quiet(actor)
	end)

	it("answers on a client in Studio, and is not there on a live one", function()
		local player = TestHost.AddPlayer({ UserId = 97 })
		-- The client needs the server's lanes.
		startMain()
		for _, studio in { true, false } do
			TestHost.Raw.SetStudio(studio)
			TestHost.Raw.SetRealm("Client", player)
			local main = loadCopy(false)
			local _ = define(main).Client
			local rt = main.Api.Default()
			stepUntil(function()
				return rt.Lifecycle ~= nil and rt.Lifecycle.Owner == "Owned"
			end)
			expect({ rt.Realm, rt.Lifecycle.Owner }).toEqual({ "Client", "Owned" })
			local ask = Signet:FindFirstChild("SignetDebug_" .. rt.Lifecycle.Token)
			expect(ask ~= nil).toBe(studio)
			local bar = loadCopy(false)
			TestHost.SetEcho(false)
			local text = bar.Net.Debug.Why("ActorCopy.Note")
			TestHost.SetEcho(true)
			expect(text).toContain(
				if studio
					then "Signet: ActorCopy.Note: no drops recorded"
					else "another copy of Signet runs the network here"
			)
			quiet(bar)
			main.Net.Stop()
		end
	end)

	it("says so when the copy that runs the network does not answer", function()
		startMain()
		asks()[1]:Destroy()
		local bar = loadCopy(false)
		TestHost.SetEcho(false)
		local text = bar.Net.Debug.Why("ActorCopy.Ping")
		expect(text).toContain("another copy of Signet runs the network here")
		expect(bar.Net.Debug.Trace("ActorCopy.*").Connected).toBe(false)
		expect(bar.Net.Debug.Audit()).toEqual({})
		local said = TestHost.Output()
		-- Why, Trace and Audit must all print the same explanation.
		for i = 0, 2 do
			expect(said[#said - i].Message).toBe(text)
		end
		quiet(bar)
	end)
end)
