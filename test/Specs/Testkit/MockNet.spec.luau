--!nonstrict
-- These cases isolate remote delivery and injected faults from the runtime.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function frame(tag: number, size: number?): buffer
	local b = buffer.create(size or 4)
	buffer.writeu8(b, 0, tag)
	return b
end

local function tagOf(b: buffer): number
	return buffer.readu8(b, 0)
end

-- A single client listens on every lane and records arrivals in order.
local function world(config: any?)
	local net = MockNet.New(config)
	local server = MockNet.ServerSeams(net)
	local player = MockNet.AddPlayer(net)
	local client = MockNet.ClientSeams(net, player)
	local atServer, atClient = {}, {}
	for _, lane in { "H", "R", "B", "U", "V" } do
		server.Transport.Connect(lane, function(p, b, ...)
			table.insert(atServer, { Lane = lane, Player = p, Tag = tagOf(b), Buffer = b, Refs = { ... } })
		end)
		client.Transport.Connect(lane, function(b, ...)
			table.insert(atClient, { Lane = lane, Tag = tagOf(b), Buffer = b, Refs = { ... } })
		end)
	end
	return net, server, client, player, atServer, atClient
end

local function tags(list): { number }
	local out = {}
	for i, entry in list do
		out[i] = entry.Tag
	end
	return out
end

describe("delivery", function()
	it("never runs a receive handler inside the fire, and copies buffers at delivery", function()
		local net, server, client, player, atServer, atClient = world()
		local sent = frame(7)
		client.Transport.FireServer("R", sent)
		server.Transport.FireClient("R", player, frame(9))
		expect(#atServer).toBe(0)
		expect(#atClient).toBe(0)
		MockNet.Step(net)
		expect(tags(atServer)).toEqual({ 7 })
		expect(atServer[1].Player).toBe(player)
		expect(atServer[1].Buffer).never.toBe(sent)
		expect(tags(atClient)).toEqual({ 9 })
		expect(MockNet.InFlight(net)).toBe(0)
	end)

	it("copies a buffer at the fire, as a remote does: what is written into it later stays with the sender", function()
		local net, server, client, player, atServer, atClient = world({ Latency = 0.05 })
		local reused = frame(1)
		server.Transport.FireClient("R", player, reused)
		buffer.writeu8(reused, 0, 2)
		server.Transport.FireAllClients("B", reused)
		buffer.writeu8(reused, 0, 3)
		client.Transport.FireServer("R", reused)
		buffer.writeu8(reused, 0, 4)
		MockNet.Run(net, 0.2)
		expect(tags(atClient)).toEqual({ 1, 2 })
		expect(tags(atServer)).toEqual({ 3 })
		-- Spare buffers let the sender seal directly into the final buffer as it does
		-- in a live game.
		expect(server.Transport.Spares).never.toBe(nil)
	end)

	it("keeps reliable order across H, R and B in each direction, even with jitter", function()
		local net, server, client, player, atServer, atClient = world({ Latency = 0.05, Jitter = 0.2, Seed = 3 })
		for i = 1, 30 do
			local lane = ({ "H", "R", "B" })[i % 3 + 1]
			client.Transport.FireServer(lane, frame(i))
			server.Transport.FireClient(lane, player, frame(100 + i))
		end
		MockNet.Run(net, 2)
		local expectC2S, expectS2C = {}, {}
		for i = 1, 30 do
			expectC2S[i] = i
			expectS2C[i] = 100 + i
		end
		expect(tags(atServer)).toEqual(expectC2S)
		expect(tags(atClient)).toEqual(expectS2C)
	end)

	it("applies latency per message", function()
		local net, _, client, _, atServer = world({ Latency = 0.1 })
		client.Transport.FireServer("R", frame(1))
		for _ = 1, 5 do
			MockNet.Step(net)
		end
		expect(#atServer).toBe(0)
		MockNet.Step(net)
		MockNet.Step(net)
		expect(#atServer).toBe(1)
	end)

	it("with Resend, a lost RemoteEvent message waits for its resend and holds what follows it", function()
		local net, _, client, _, atServer = world({ Latency = 0.05, Loss = 1, Resend = 0.5 })
		-- The first frame is lost. Its replacement arrives at 0.55 s.
		client.Transport.FireServer("R", frame(1))
		MockNet.SetConditions(net, { Loss = 0 })
		client.Transport.FireServer("R", frame(2))
		client.Transport.FireServer("U", frame(3))
		for _ = 1, 12 do
			MockNet.Step(net)
		end
		expect(tags(atServer)).toEqual({ 3 })
		for _ = 1, 24 do
			MockNet.Step(net)
		end
		expect(tags(atServer)).toEqual({ 3, 1, 2 })
		-- Without loss, Resend must add no delay.
		client.Transport.FireServer("R", frame(4))
		for _ = 1, 6 do
			MockNet.Step(net)
		end
		expect(tags(atServer)).toEqual({ 3, 1, 2, 4 })
	end)

	it("passes Instance-like extra arguments through unchanged", function()
		local net, _, client, _, atServer = world()
		local ref = { Name = "Part" }
		client.Transport.FireServer("R", frame(1), ref, nil, 5)
		MockNet.Step(net)
		expect(atServer[1].Refs[1]).toBe(ref)
		expect(atServer[1].Refs[2]).toBeNil()
		expect(atServer[1].Refs[3]).toBe(5)
	end)
end)

describe("listeners", function()
	it("queues reliable traffic until a listener connects, then delivers it in order", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		for i = 1, 3 do
			server.Transport.FireClient("R", player, frame(i))
		end
		MockNet.Step(net)
		local got = {}
		client.Transport.Connect("R", function(b)
			table.insert(got, tagOf(b))
		end)
		expect(#got).toBe(0)
		server.Transport.FireClient("R", player, frame(4))
		MockNet.Step(net)
		expect(got).toEqual({ 1, 2, 3, 4 })
	end)

	it("drops past 256 queued invocations and drops unreliable traffic with no listener", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		for i = 1, 260 do
			server.Transport.FireClient("H", player, frame(i % 256))
		end
		server.Transport.FireClient("U", player, frame(1))
		MockNet.Step(net)
		local stats = MockNet.Stats(net)
		expect(stats.QueueExhausted).toBe(4)
		expect(stats.UreNoListener).toBe(1)
	end)

	it("queues client->server traffic until the server connects (players present before the server starts)", function()
		local net = MockNet.New()
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		client.Transport.FireServer("H", frame(1))
		MockNet.Step(net)
		local server = MockNet.ServerSeams(net)
		expect(server.Host.GetPlayers()).toEqual({ player })
		local got = {}
		server.Transport.Connect("H", function(p, b)
			table.insert(got, { p, tagOf(b) })
		end)
		MockNet.Step(net)
		expect(got).toEqual({ { player, 1 } })
	end)

	it("stops calling a disconnected handler", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		local calls = 0
		local disconnect = server.Transport.Connect("R", function()
			calls += 1
		end)
		client.Transport.FireServer("R", frame(1))
		MockNet.Step(net)
		disconnect()
		client.Transport.FireServer("R", frame(2))
		MockNet.Step(net)
		expect(calls).toBe(1)
	end)
end)

describe("R10: handler threads", function()
	it("runs every delivery to one connection on the same thread while its calls return", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		local first, second, onClient = {}, {}, {}
		server.Transport.Connect("R", function()
			table.insert(first, coroutine.running())
		end)
		server.Transport.Connect("R", function()
			table.insert(second, coroutine.running())
		end)
		client.Transport.Connect("R", function()
			table.insert(onClient, coroutine.running())
		end)
		for _ = 1, 3 do
			client.Transport.FireServer("R", frame(1))
			client.Transport.FireServer("R", frame(2))
			server.Transport.FireClient("R", player, frame(3))
			MockNet.Step(net)
		end
		expect(#first).toBe(6)
		expect(#onClient).toBe(3)
		for i = 2, 6 do
			expect(first[i]).toBe(first[1])
			expect(second[i]).toBe(second[1])
		end
		expect(onClient[3]).toBe(onClient[1])
		expect(second[1]).never.toBe(first[1])
		expect(onClient[1]).never.toBe(first[1])
	end)

	it("starts a new thread after a call yields, and after a call errors", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		local threads, finished = {}, {}
		server.Transport.Connect("R", function(_player, b)
			local tag = tagOf(b)
			threads[tag] = coroutine.running()
			if tag == 1 then
				server.Scheduler.Wait(0.1)
				finished[tag] = coroutine.running()
			elseif tag == 4 then
				error("handler broke")
			end
		end)
		for tag = 1, 6 do
			client.Transport.FireServer("R", frame(tag))
			MockNet.Step(net)
		end
		MockNet.Run(net, 0.2)
		client.Transport.FireServer("R", frame(7))
		MockNet.Step(net)
		expect(finished[1]).toBe(threads[1])
		expect(threads[2]).never.toBe(threads[1])
		expect(threads[3]).toBe(threads[2])
		expect(threads[4]).toBe(threads[2])
		expect(threads[5]).never.toBe(threads[2])
		expect(threads[6]).toBe(threads[5])
		expect(threads[7]).toBe(threads[5])
		local errors = MockNet.TakeErrors(net)
		expect(#errors).toBe(1)
		expect(errors[1]).toContain("handler broke")
	end)

	it("gives a delivery made while the handler runs a thread of its own", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local threads = {}
		server.Transport.Connect("R", function(_player, b)
			local tag = tagOf(b)
			threads[tag] = coroutine.running()
			if tag == 1 then
				MockNet.Deliver(net, player, "R", frame(2))
			end
		end)
		MockNet.Deliver(net, player, "R", frame(1))
		MockNet.Deliver(net, player, "R", frame(3))
		expect(threads[2]).never.toBe(threads[1])
		expect(threads[3]).toBe(threads[2])
		expect(#MockNet.TakeErrors(net)).toBe(0)
	end)

	it("replaces a parked thread that was cancelled, and ignores an outside resume of it", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local seen, threads = {}, {}
		server.Transport.Connect("R", function(who, b)
			local tag = tagOf(b)
			table.insert(seen, tag)
			threads[tag] = coroutine.running()
			expect(who).toBe(player)
		end)
		MockNet.Deliver(net, player, "R", frame(1))
		server.Scheduler.Cancel(threads[1])
		MockNet.Deliver(net, player, "R", frame(2))
		expect(threads[2]).never.toBe(threads[1])
		server.Scheduler.Spawn(threads[2], "stale", 42)
		MockNet.Deliver(net, player, "R", frame(3))
		MockNet.Deliver(net, player, "R", frame(4))
		expect(seen).toEqual({ 1, 2, 3, 4 })
		expect(threads[3]).toBe(threads[2])
		expect(threads[4]).toBe(threads[2])
		expect(#MockNet.TakeErrors(net)).toBe(0)
	end)
end)

describe("client send rate", function()
	it("delays reliable excess in order and drops unreliable excess", function()
		local net, _, client, _, atServer = world()
		for i = 1, 30 do
			client.Transport.FireServer("R", frame(i))
		end
		for i = 1, 25 do
			client.Transport.FireServer("U", frame(200 + i % 50))
		end
		local stats = MockNet.Stats(net)
		expect(stats.RateDelayed).toBe(10)
		expect(stats.RateDropped).toBe(5)
		MockNet.Run(net, 1)
		local reliable = {}
		for _, entry in atServer do
			if entry.Lane == "R" then
				table.insert(reliable, entry.Tag)
			end
		end
		local expected = {}
		for i = 1, 30 do
			expected[i] = i
		end
		expect(reliable).toEqual(expected)
	end)
end)

describe("unreliable lanes", function()
	it("drops payloads over 1000 B in both directions, as Studio counts them", function()
		local net, server, client, player, atServer, atClient = world()
		-- A buffer of 128 bytes or more takes 4 bytes more than its length.
		client.Transport.FireServer("U", frame(1, 996))
		client.Transport.FireServer("U", frame(2, 997))
		server.Transport.FireClient("V", player, frame(3, 996))
		server.Transport.FireAllClients("V", frame(4, 997))
		-- An Instance takes 6 bytes more.
		local folder = Instance.new("Folder")
		server.Transport.FireClient("V", player, frame(5, 984), folder, folder)
		server.Transport.FireClient("V", player, frame(6, 985), folder, folder)
		MockNet.Step(net)
		expect(tags(atServer)).toEqual({ 1 })
		expect(tags(atClient)).toEqual({ 3, 5 })
		expect(MockNet.Stats(net).UreOversize).toBe(3)
		folder:Destroy()
	end)

	it("applies loss and duplication, never to reliable lanes", function()
		local lossy, _, lossyClient, _, lossyServer = world({ Loss = 1 })
		lossyClient.Transport.FireServer("U", frame(1))
		lossyClient.Transport.FireServer("R", frame(2))
		MockNet.Step(lossy)
		expect(tags(lossyServer)).toEqual({ 2 })

		local dup, _, dupClient, _, dupServer = world({ Duplicate = 1 })
		dupClient.Transport.FireServer("U", frame(1))
		dupClient.Transport.FireServer("R", frame(2))
		MockNet.Step(dup)
		table.sort(dupServer, function(a, b)
			return a.Tag < b.Tag
		end)
		expect(tags(dupServer)).toEqual({ 1, 1, 2 })
	end)

	it("reorders unreliable traffic when asked, deterministically per seed", function()
		local function run(seed)
			local net, server, _, player, _, atClient = world({ Reorder = 0.5, ReorderDelay = 0.2, Seed = seed })
			for i = 1, 40 do
				server.Transport.FireClient("U", player, frame(i))
				MockNet.Step(net)
			end
			MockNet.Run(net, 1)
			return tags(atClient)
		end
		local a, b = run(11), run(11)
		expect(a).toEqual(b)
		expect(#a).toBe(40)
		local inOrder = true
		for i = 2, #a do
			if a[i] < a[i - 1] then
				inOrder = false
			end
		end
		expect(inOrder).toBe(false)
	end)

	it("gives each player's line its own luck: the order the server sends in changes nobody's", function()
		-- The server visits a table keyed by player, so
		-- the order can vary between runs.
		local function run(order: { number })
			local net =
				MockNet.New({ Seed = 3, Latency = 0.02, Jitter = 0.05, Loss = 0.3, Duplicate = 0.3, Reorder = 0.3 })
			local server = MockNet.ServerSeams(net)
			local players, got = {}, {}
			for i = 1, 3 do
				players[i], got[i] = MockNet.AddPlayer(net), {}
				for _, lane in { "R", "U" } do
					MockNet.ClientSeams(net, players[i]).Transport.Connect(lane, function(b)
						table.insert(got[i], `{lane} {tagOf(b)} at {net.Frame}`)
					end)
				end
			end
			for i = 1, 40 do
				for _, who in order do
					server.Transport.FireClient("R", players[who], frame(i))
					server.Transport.FireClient("U", players[who], frame(i))
				end
				MockNet.Step(net)
			end
			MockNet.Run(net, 1)
			return got
		end
		local got = run({ 1, 2, 3 })
		expect(run({ 3, 1, 2 })).toEqual(got)
		expect(table.concat(got[1], " ") ~= table.concat(got[2], " ")).toBe(true)
	end)
end)

describe("players", function()
	it("fires PlayerAdded on the server at once and records the LoadDelay", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local added = {}
		server.Host.OnPlayerAdded(function(p)
			table.insert(added, p)
		end)
		local player = MockNet.AddPlayer(net, { UserId = 77, LoadDelay = 0.5 })
		expect(added).toEqual({ player })
		expect(player.UserId).toBe(77)
		expect(player.Name).toBe("Player1")
		expect(tostring(player)).toBe("Player1")
		expect(MockNet.LoadDelay(net, player)).toBe(0.5)
		expect(server.Host.IsPlayer(player)).toBe(true)
		expect(server.Host.IsPlayer({})).toBe(false)
		expect(server.Host.InPlayers(player)).toBe(true)
		expect(server.Host.UserId(player)).toBe(77)
	end)

	it("fires PlayerRemoving while present, then loses in-flight traffic and refuses FireClient", function()
		local net, server, client, player, atServer = world({ Latency = 0.1 })
		local removing = {}
		server.Host.OnPlayerRemoving(function(p)
			table.insert(removing, { p, server.Host.InPlayers(p) })
		end)
		client.Transport.FireServer("R", frame(1))
		server.Transport.FireClient("R", player, frame(2))
		MockNet.RemovePlayer(net, player)
		expect(removing).toEqual({ { player, true } })
		expect(server.Host.InPlayers(player)).toBe(false)
		expect(player.Parent).toBeNil()
		expect(MockNet.Stats(net).LostOnLeave).toBe(2)
		MockNet.Run(net, 1)
		expect(#atServer).toBe(0)
		expect(function()
			server.Transport.FireClient("R", player, frame(3))
		end).toThrow("is not in the game")
		client.Transport.FireServer("R", frame(4))
		MockNet.RemovePlayer(net, player)
		expect(#removing).toBe(1)
	end)

	it("FireAllClients reaches every connected player, listening or not", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local a = MockNet.AddPlayer(net)
		local b = MockNet.AddPlayer(net)
		local gotA = {}
		MockNet.ClientSeams(net, a).Transport.Connect("B", function(f)
			table.insert(gotA, tagOf(f))
		end)
		server.Transport.FireAllClients("B", frame(5))
		MockNet.Step(net)
		expect(gotA).toEqual({ 5 })
		local gotB = {}
		MockNet.ClientSeams(net, b).Transport.Connect("B", function(f)
			table.insert(gotB, tagOf(f))
		end)
		MockNet.Step(net)
		expect(gotB).toEqual({ 5 })
	end)

	it("can deliver a client's first message before PlayerAdded", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local order = {}
		server.Host.OnPlayerAdded(function()
			table.insert(order, "PlayerAdded")
		end)
		server.Transport.Connect("H", function()
			table.insert(order, "Hello")
		end)
		local player = MockNet.AddPlayer(net, { AnnounceDelay = 0.1 })
		expect(server.Host.InPlayers(player)).toBe(true)
		MockNet.ClientSeams(net, player).Transport.FireServer("H", frame(1))
		MockNet.Run(net, 0.2)
		expect(order).toEqual({ "Hello", "PlayerAdded" })
	end)

	it("Kick records the message and removes the player after the call", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		server.Host.Kick(player, "bye")
		expect(server.Host.InPlayers(player)).toBe(true)
		MockNet.Step(net)
		expect(server.Host.InPlayers(player)).toBe(false)
		local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)
		expect(FakePlayer.KickMessage(player)).toBe("bye")
	end)

	it("registers fakes with the codec registry and unregisters them on Destroy", function()
		local registry = setmetatable({}, { __mode = "k" })
		local net = MockNet.New({ FakePlayers = registry })
		local a = MockNet.AddPlayer(net)
		local b = MockNet.AddPlayer(net)
		MockNet.RemovePlayer(net, b)
		expect(registry[a]).toBe(true)
		-- References in flight can still name departed players. Keep them registered
		-- until the simulation ends.
		expect(registry[b]).toBe(true)
		MockNet.Destroy(net)
		expect((next(registry))).toBeNil()
		expect(function()
			MockNet.Step(net)
		end).toThrow("destroyed")
	end)
end)

describe("fault injection", function()
	it("InjectDrop drops the next S2C messages on one lane", function()
		local net, server, _, player, _, atClient = world()
		MockNet.InjectDrop(net, player, "H", 1)
		server.Transport.FireClient("H", player, frame(1))
		server.Transport.FireClient("H", player, frame(2))
		server.Transport.FireClient("R", player, frame(3))
		MockNet.Step(net)
		expect(tags(atClient)).toEqual({ 2, 3 })
		expect(MockNet.Stats(net).InjectedDrops).toBe(1)
	end)

	it("InjectCorrupt mutates the delivered copy of the next S2C message", function()
		local net, server, _, player, _, atClient = world()
		MockNet.InjectCorrupt(net, player, "H", function(f)
			buffer.writeu8(f, 0, 99)
		end)
		local original = frame(1)
		server.Transport.FireClient("H", player, original)
		server.Transport.FireClient("H", player, frame(2))
		MockNet.Step(net)
		expect(tags(atClient)).toEqual({ 99, 2 })
		expect(tagOf(original)).toBe(1)
	end)

	it("Stall freezes server deliveries, timers and Heartbeat while clients keep sending", function()
		local net, server, client, _, atServer = world()
		local beats, timer = 0, false
		server.Scheduler.OnHeartbeat(function()
			beats += 1
		end)
		server.Scheduler.Delay(0, function()
			timer = true
		end)
		MockNet.Stall(net, 3)
		for i = 1, 3 do
			client.Transport.FireServer("R", frame(i))
			MockNet.Step(net)
		end
		expect(#atServer).toBe(0)
		expect(beats).toBe(0)
		expect(timer).toBe(false)
		MockNet.Step(net)
		expect(tags(atServer)).toEqual({ 1, 2, 3 })
		expect(beats).toBe(1)
		expect(timer).toBe(true)
	end)

	it("Deliver puts raw arguments straight into the server handler", function()
		local net, _, _, player, atServer = world()
		MockNet.Deliver(net, player, "R", frame(42), "junk")
		expect(tags(atServer)).toEqual({ 42 })
		expect(atServer[1].Refs[1]).toBe("junk")
		expect(function()
			MockNet.Deliver(net, player, "X", frame(1))
		end).toThrow("unknown lane")
	end)
end)

describe("scheduler and clock", function()
	it("runs phases in order: deliveries, timers, client Heartbeats, server Heartbeat", function()
		local net, server, client = world()
		local order = {}
		server.Transport.Connect("R", function()
			table.insert(order, "deliver")
		end)
		server.Scheduler.Delay(0, function()
			table.insert(order, "timer")
		end)
		client.Scheduler.OnHeartbeat(function()
			table.insert(order, "client")
		end)
		server.Scheduler.OnHeartbeat(function()
			table.insert(order, "server")
		end)
		client.Transport.FireServer("R", frame(1))
		MockNet.Step(net)
		expect(order).toEqual({ "deliver", "timer", "client", "server" })
	end)

	it("runs client Heartbeats at the client's own fps", function()
		local net = MockNet.New()
		local fast = MockNet.ClientSeams(net, MockNet.AddPlayer(net, { Fps = 120 }))
		local slow = MockNet.ClientSeams(net, MockNet.AddPlayer(net, { Fps = 30 }))
		local fastBeats, slowBeats, fastDt = 0, 0, 0
		fast.Scheduler.OnHeartbeat(function(dt)
			fastBeats += 1
			fastDt = dt
		end)
		slow.Scheduler.OnHeartbeat(function()
			slowBeats += 1
		end)
		MockNet.Run(net, 1)
		expect(fastBeats).toBe(120)
		expect(slowBeats).toBe(30)
		expect(fastDt).toBeWithin(1 / 120, 1e-12)
	end)

	it("runs each Heartbeat's deferred work before the next Heartbeat of a client above the server's fps", function()
		local net = MockNet.New()
		local fast = MockNet.ClientSeams(net, MockNet.AddPlayer(net, { Fps = 240 }))
		local order = {}
		local beat = 0
		fast.Scheduler.OnHeartbeat(function()
			beat += 1
			local mine = beat
			table.insert(order, `beat{mine}`)
			fast.Scheduler.Defer(function()
				table.insert(order, `deferred{mine}`)
			end)
		end)
		MockNet.Step(net)
		expect(order).toEqual({ "beat1", "deferred1", "beat2", "deferred2", "beat3", "deferred3", "beat4", "deferred4" })
	end)

	it("Spawn runs now, Defer at the end of the phase, Delay on time, Cancel prevents it", function()
		local net = MockNet.New()
		local s = MockNet.ServerSeams(net).Scheduler
		local log = {}
		s.Spawn(function(x)
			table.insert(log, "spawn" .. x)
		end, 1)
		s.Defer(function()
			table.insert(log, "defer")
		end)
		local handle = s.Delay(0.05, function()
			table.insert(log, "cancelled")
		end)
		s.Delay(0.05, function(x)
			table.insert(log, "delay" .. x)
		end, 2)
		s.Cancel(handle)
		expect(log).toEqual({ "spawn1" })
		MockNet.Step(net)
		expect(log).toEqual({ "spawn1", "defer" })
		MockNet.Run(net, 0.1)
		expect(log).toEqual({ "spawn1", "defer", "delay2" })
	end)

	it("runs work that deferred work defers in the same drain, in order (the old queue lost it)", function()
		local net = MockNet.New()
		local s = MockNet.ServerSeams(net).Scheduler
		local log = {}
		-- A deferred callback can enqueue work as the queue empties.
		s.Defer(function()
			table.insert(log, "outer")
			s.Defer(function(x)
				table.insert(log, "inner" .. x)
				s.Defer(function()
					table.insert(log, "innermost")
				end)
			end, 1)
		end)
		MockNet.Step(net)
		expect(log).toEqual({ "outer", "inner1", "innermost" })
		-- Deferred work must follow earlier entries in FIFO order
		-- and retain nil arguments.
		table.clear(log)
		s.Defer(function()
			table.insert(log, "a")
			s.Defer(function(x, y, z)
				table.insert(log, `c:{x}:{y}:{z}`)
			end, 1, nil, 3)
		end)
		s.Defer(function()
			table.insert(log, "b")
		end)
		MockNet.Step(net)
		expect(log).toEqual({ "a", "b", "c:1:nil:3" })
		expect(MockNet.InFlight(net)).toBe(0)
		MockNet.Step(net)
		expect(log).toEqual({ "a", "b", "c:1:nil:3" })
	end)

	it("runs any number of deferred functions, and what they defer, in one frame", function()
		local net = MockNet.New()
		local s = MockNet.ServerSeams(net).Scheduler
		local runs = 0
		for _ = 1, 20 do
			s.Defer(function()
				for _ = 1, 20 do
					s.Defer(function()
						runs += 1
					end)
				end
			end)
		end
		MockNet.Step(net)
		expect(runs).toBe(400)
		expect(#MockNet.TakeErrors(net)).toBe(0)
	end)

	it("drops a deferred resumption of a dead thread and stops a Defer that re-queues itself", function()
		local net = MockNet.New()
		local s = MockNet.ServerSeams(net).Scheduler
		local dead = coroutine.create(function() end)
		coroutine.resume(dead)
		s.Defer(dead)
		local runs = 0
		local function again()
			runs += 1
			s.Defer(again)
		end
		s.Defer(again)
		MockNet.Step(net)
		local errors = MockNet.TakeErrors(net)
		expect(#errors).toBe(1)
		expect(errors[1]).toContain("did not settle")
		expect(runs).toBe(10)
		-- Once the queue empties, the next frame must run nothing.
		local stopped = runs
		MockNet.Step(net)
		expect(runs).toBe(stopped)
		expect(#MockNet.TakeErrors(net)).toBe(0)
	end)

	it("charges every callback it starts to its runtime through net.Probe (lune/check-loopback's seam)", function()
		local net = MockNet.New()
		local server = MockNet.ServerSeams(net)
		local seen = {}
		local depth = 0
		net.Probe = {
			Enter = function(endpoint, kind)
				depth += 1
				table.insert(seen, `{if endpoint then endpoint.Realm else "mock"}:{kind}`)
				return depth
			end,
			Leave = function(token)
				expect(token).toBe(depth)
				depth -= 1
			end,
		}
		server.Transport.Connect("R", function() end)
		server.Scheduler.OnHeartbeat(function()
			server.Scheduler.Defer(function() end)
		end)
		server.Scheduler.Delay(0, function() end)
		server.Host.OnPlayerAdded(function() end)
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		client.Transport.FireServer("R", frame(1))
		MockNet.Step(net)
		MockNet.Step(net)
		net.Probe = nil
		expect(depth).toBe(0)
		for _, entry in { "Server:added", "Server:recv", "Server:timer", "Server:beat", "Server:defer" } do
			expect(table.find(seen, entry)).never.toBeNil()
		end
		-- Once the probe is unset, no work is charged to it.
		local count = #seen
		MockNet.Step(net)
		expect(#seen).toBe(count)
	end)

	it("Wait yields a sim thread on sim time and needs one", function()
		local net = MockNet.New()
		local s = MockNet.ServerSeams(net).Scheduler
		local clock = MockNet.ServerSeams(net).Clock
		local waited
		MockNet.Spawn(net, function()
			waited = s.Wait(0.5)
		end)
		expect(waited).toBeNil()
		MockNet.Run(net, 0.6)
		expect(waited).toBeWithin(0.5, 1 / 60 + 1e-9)
		expect(clock.Now()).toBeWithin(0.6, 1e-9)
		expect(clock.ServerTime()).toBe(clock.Now())
		expect(function()
			s.Wait(1)
		end).toThrow("sim thread")
	end)

	it("Wait() with no duration resumes on a later frame, never inside the same timer phase", function()
		local net = MockNet.New()
		local s = MockNet.ServerSeams(net).Scheduler
		local frames = {}
		MockNet.Spawn(net, function()
			for _ = 1, 3 do
				s.Wait()
				table.insert(frames, MockNet.Frame(net))
			end
		end)
		MockNet.Run(net, 0.1)
		expect(frames).toEqual({ 1, 2, 3 })
	end)

	it("collects errors from sim threads instead of throwing them into the mock", function()
		local net, server, client = world()
		server.Transport.Connect("R", function()
			error("listener broke")
		end)
		client.Transport.FireServer("R", frame(1))
		MockNet.Step(net)
		local errors = MockNet.TakeErrors(net)
		expect(#errors).toBe(1)
		expect(errors[1]).toContain("listener broke")
		expect(#MockNet.TakeErrors(net)).toBe(0)
	end)

	it("stops a departed client's timers and Heartbeats", function()
		local net = MockNet.New()
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		local beats, fired = 0, false
		client.Scheduler.OnHeartbeat(function()
			beats += 1
		end)
		client.Scheduler.Delay(0.1, function()
			fired = true
		end)
		MockNet.Step(net)
		MockNet.RemovePlayer(net, player)
		MockNet.Run(net, 0.5)
		expect(beats).toBe(1)
		expect(fired).toBe(false)
	end)
end)

describe("SubFrame: one schedule in time order", function()
	it("runs every endpoint's callbacks on a clock that never goes back, each Heartbeat at its own time", function()
		local net = MockNet.New({ SubFrame = true, Latency = 0.0125, Jitter = 0.005 })
		local server = MockNet.ServerSeams(net)
		local log = {}
		local function mark(what: string)
			table.insert(log, { What = what, At = MockNet.Now(net) })
		end
		local clients, lastBeat, serverAt = {}, {}, {}
		-- Heartbeat f falls at f / Fps. Count from frame 0 at time 0 even for a client
		-- that joins later.
		local function join(name: string, fps: number)
			local player = MockNet.AddPlayer(net, { Fps = fps })
			local client = MockNet.ClientSeams(net, player)
			local c = { Player = player, F = math.floor(MockNet.Now(net) * fps + 1e-6), Beats = 0, Off = 0 }
			clients[name] = c
			client.Transport.Connect("R", function()
				mark(name .. " got")
			end)
			client.Scheduler.OnHeartbeat(function()
				c.F += 1
				c.Beats += 1
				mark(name)
				c.Off = math.max(c.Off, math.abs(MockNet.Now(net) - c.F / fps))
				if fps == 240 and c.F % 4 == 0 then
					lastBeat[c.F // 4] = #log
				end
				client.Transport.FireServer("R", frame(1))
				client.Scheduler.Defer(function()
					mark(name .. " defer")
				end)
				client.Scheduler.Delay(0.003, function()
					mark(name .. " timer")
				end)
				if name == "B" and c.Beats == 2 and clients.C == nil then
					join("C", 90)
				elseif name == "C" and c.Beats == 3 then
					MockNet.RemovePlayer(net, player)
				end
			end)
			return c
		end
		server.Host.OnPlayerAdded(function()
			mark("added")
		end)
		server.Host.OnPlayerRemoving(function()
			mark("removing")
		end)
		server.Transport.Connect("R", function()
			mark("server got")
		end)
		server.Scheduler.OnHeartbeat(function()
			mark("server")
			serverAt[MockNet.Frame(net)] = #log
			for _, c in clients do
				if net.Conns[c.Player].Alive then
					server.Transport.FireClient("R", c.Player, frame(2))
				end
			end
		end)
		join("A", 240)
		for step = 1, 30 do
			if step == 4 then
				join("B", 144)
			end
			MockNet.Step(net)
			mark("test")
		end
		local back = nil
		for i = 2, #log do
			if back == nil and log[i].At < log[i - 1].At then
				back = `{log[i - 1].What} at {log[i - 1].At} then {log[i].What} at {log[i].At}`
			end
		end
		expect(back).toBe(nil)
		-- Clients due at the same time run in join order.
		local rank, prev, ties = { A = 1, B = 2, C = 3 }, nil, 0
		for _, e in log do
			if rank[e.What] ~= nil then
				if prev ~= nil and e.At == prev.At then
					ties += 1
					expect(rank[e.What] > rank[prev.What]).toBe(true)
				end
				prev = e
			end
		end
		expect(ties > 0).toBe(true)
		-- At the same timestamp, the client's Heartbeat precedes the server's.
		for n = 1, 30 do
			expect(log[serverAt[n]].At).toBeCloseTo(n / 60, 12)
			expect(lastBeat[n] < serverAt[n]).toBe(true)
		end
		expect(clients.A.Off < 1e-12 and clients.B.Off < 1e-12 and clients.C.Off < 1e-12).toBe(true)
		expect(clients.B.Beats).toBe(math.floor(0.5 * 144 + 1e-6) - math.floor(3 / 60 * 144 + 1e-6))
		expect(clients.C.Beats).toBe(3)
		expect(MockNet.TakeErrors(net)).toEqual({})
	end)

	it("applies a rate changed inside a Heartbeat from that Heartbeat on: no burst, no time past the step", function()
		for _, rebase in { false, true } do
			local net = MockNet.New({ SubFrame = true })
			local player = MockNet.AddPlayer(net, { Fps = 240 })
			local client = MockNet.ClientSeams(net, player)
			local times = {}
			client.Scheduler.OnHeartbeat(function()
				table.insert(times, MockNet.Now(net))
				if MockNet.Frame(net) == 61 and #times == 241 then
					local conn = net.Conns[player]
					conn.Fps = 60
					if rebase then
						-- Match the frame count adjustment in Harness.ClientFps.
						conn.Frames = math.floor(MockNet.Now(net) * 60 + 1e-6)
					end
				end
			end)
			MockNet.Run(net, 1)
			expect(#times).toBe(240)
			MockNet.Step(net)
			-- The Heartbeat that changes the rate precedes the 60 FPS Heartbeat due at
			-- the step time.
			expect(#times).toBe(242)
			expect(times[241]).toBeCloseTo(241 / 240, 12)
			expect(times[242]).toBeCloseTo(61 / 60, 12)
			expect(times[242] <= MockNet.Now(net)).toBe(true)
			MockNet.Run(net, 9 / 60)
			expect(#times).toBe(251)
			expect(times[251]).toBeCloseTo(70 / 60, 12)
		end
	end)

	it("delivers a send due exactly on a step or a Heartbeat there, both ways", function()
		local net = MockNet.New({ SubFrame = true, Latency = 0.05 })
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net, { Fps = 240 })
		local client = MockNet.ClientSeams(net, player)
		local beat = 0
		local up, down = {}, {}
		client.Scheduler.OnHeartbeat(function()
			beat += 1
			local b = buffer.create(2)
			buffer.writeu16(b, 0, beat)
			client.Transport.FireServer("R", b)
		end)
		server.Transport.Connect("R", function(_, b)
			up[buffer.readu16(b, 0)] = MockNet.Frame(net)
		end)
		server.Scheduler.OnHeartbeat(function()
			local b = buffer.create(2)
			buffer.writeu16(b, 0, MockNet.Frame(net))
			server.Transport.FireClient("U", player, b)
		end)
		client.Transport.Connect("U", function(b)
			down[buffer.readu16(b, 0)] = beat + 1 -- next Heartbeat after arrival
		end)
		MockNet.Run(net, 4)
		-- Client frame f leaves at f / 240 and reaches the server at step (f / 240 +
		-- 0.05) * 60, rounded up. A send at server step n reaches the client on
		-- Heartbeat 4n + 12.
		local slipped = 0
		for f = 1, 900 do
			if up[f] ~= 3 + (f + 3) // 4 then
				slipped += 1
			end
		end
		for n = 1, 225 do
			if down[n] ~= 4 * n + 12 then
				slipped += 1
			end
		end
		expect(slipped).toBe(0)
	end)

	it("applies a rate written by a delivery just before a Heartbeat, or by its defer, from that time", function()
		for _, deferred in { false, true } do
			local net = MockNet.New({ SubFrame = true, Latency = 1 / 240 })
			local server = MockNet.ServerSeams(net)
			local player = MockNet.AddPlayer(net, { Fps = 240 })
			local client = MockNet.ClientSeams(net, player)
			local beats = {}
			client.Scheduler.OnHeartbeat(function(dt)
				table.insert(beats, { MockNet.Now(net), dt })
			end)
			client.Transport.Connect("R", function()
				local function slow()
					net.Conns[player].Fps = 60
				end
				if deferred then
					client.Scheduler.Defer(slow)
				else
					slow()
				end
			end)
			-- The frame is due on the first Heartbeat at 1/240 s.
			server.Transport.FireClient("R", player, frame(1))
			MockNet.Run(net, 2 / 60)
			-- The client switches to 60 FPS at 1/240 s, so its next
			-- Heartbeat falls at 1/60 s.
			expect(#beats).toBe(2)
			for k, b in beats do
				expect(b[1]).toBeCloseTo(k / 60, 12)
				expect(b[2]).toBeCloseTo(1 / 60, 12)
			end
		end
	end)

	it(
		"runs no Heartbeat before its deadline: a client at 59.99997 FPS, from the start, joining or set late",
		function()
			local fps = 59.99997
			local net = MockNet.New({ SubFrame = true })
			local function join(rate)
				local player = MockNet.AddPlayer(net, { Fps = rate })
				local client = MockNet.ClientSeams(net, player)
				local times = {}
				client.Scheduler.OnHeartbeat(function()
					table.insert(times, MockNet.Now(net))
				end)
				return times, player
			end
			local first = join(fps)
			local set, player = join(30)
			MockNet.Step(net)
			-- At 1/60 s the late joiner still has time to meet the first deadline.
			local late = join(fps)
			-- Change the rate before the player's first Heartbeat at 30 FPS.
			net.Conns[player].Fps = fps
			MockNet.Run(net, 59 / 60)
			-- The first deadline of 16.666675 ms falls after the first step. Each
			-- Heartbeat must run at f / fps.
			for _, times in { first, late, set } do
				expect(#times).toBe(59)
				for f, at in times do
					expect(at).toBe(f / fps)
				end
			end
		end
	)

	it(
		"runs 100000 Heartbeats due in one step; one more due stops the net instead of turning the clock back",
		function()
			local net = MockNet.New({ SubFrame = true })
			local client = MockNet.ClientSeams(net, MockNet.AddPlayer(net, { Fps = 6000000 }))
			local beats = 0
			client.Scheduler.OnHeartbeat(function()
				beats += 1
			end)
			MockNet.Step(net)
			expect(beats).toBe(100000)
			expect(MockNet.TakeErrors(net)).toEqual({})
			local over = MockNet.New({ SubFrame = true })
			MockNet.AddPlayer(over, { Fps = 6000120 })
			local ok, err = pcall(MockNet.Step, over)
			expect(ok).toBe(false)
			expect(tostring(err)).toMatch("client Heartbeats due in one SubFrame step")
			ok, err = pcall(MockNet.Step, over)
			expect(ok).toBe(false)
			expect(tostring(err)).toMatch("the net is stopped")
		end
	)

	it(
		"delivers a send due 0.5 ns past a step or a Heartbeat there and one 1.5 ns past at the next, R and U, both ways",
		function()
			for _, lane in { "R", "U" } do
				for _, extra in { 0.5e-9, 1.5e-9 } do
					local net = MockNet.New({ SubFrame = true, Latency = 1 / 60 + extra })
					local server = MockNet.ServerSeams(net)
					local player = MockNet.AddPlayer(net, { Fps = 240 })
					local client = MockNet.ClientSeams(net, player)
					local beat, up, down = 0, nil, nil
					client.Scheduler.OnHeartbeat(function()
						beat += 1
						if beat == 4 then
							-- A send at 1/60 s is due at 2/60 s plus extra.
							client.Transport.FireServer(lane, frame(1))
						end
					end)
					server.Transport.Connect(lane, function()
						up = MockNet.Frame(net)
					end)
					server.Scheduler.OnHeartbeat(function()
						if MockNet.Frame(net) == 1 then
							-- The delivery is due at Heartbeat 8 (2/60 s) plus extra.
							server.Transport.FireClient(lane, player, frame(2))
						end
					end)
					client.Transport.Connect(lane, function()
						down = beat + 1
					end)
					MockNet.Run(net, 4 / 60)
					local want = if extra < 1e-9 then "up 2, down 8" else "up 3, down 9"
					expect(`{lane} +{extra * 1e9} ns: up {up}, down {down}`).toBe(`{lane} +{extra * 1e9} ns: {want}`)
				end
			end
		end
	)

	it("refuses a step inside a step", function()
		local net = MockNet.New({ SubFrame = true })
		local server = MockNet.ServerSeams(net)
		local err = nil
		server.Scheduler.OnHeartbeat(function()
			local _, e = pcall(MockNet.Step, net)
			err = e
		end)
		MockNet.Step(net)
		expect(tostring(err)).toMatch("cannot run inside another step")
	end)
end)

describe("entropy and host", function()
	it("gives each runtime its own deterministic entropy stream", function()
		local function seeds(seed)
			local net = MockNet.New({ Seed = seed })
			local server = MockNet.ServerSeams(net)
			local client = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
			return buffer.tostring(server.Entropy.Seed()), buffer.tostring(client.Entropy.Seed())
		end
		local s1, c1 = seeds(5)
		local s2, c2 = seeds(5)
		local s3 = seeds(6)
		expect(#s1).toBe(64)
		expect(s1).toBe(s2)
		expect(c1).toBe(c2)
		expect(s1).never.toBe(c1)
		expect(s1).never.toBe(s3)
		local net = MockNet.New()
		expect(buffer.len(MockNet.ServerSeams(net).Entropy.Jitter())).toBe(16)
	end)

	it("answers the Host questions the engine asks about fakes", function()
		local net = MockNet.New({ Latency = 0.04, Jitter = 0.02 })
		local server = MockNet.ServerSeams(net)
		local player = MockNet.AddPlayer(net)
		local client = MockNet.ClientSeams(net, player)
		local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)
		expect(server.Host.IsStudio).toBe(true)
		expect(server.Host.IsRunning).toBe(true)
		expect(server.Host.IsLive).toBe(false)
		expect(server.Host.LocalPlayer).toBeNil()
		expect(client.Host.LocalPlayer).toBe(player)
		-- GetNetworkPing reports the round trip. Each direction averages 40 ms plus
		-- half the 20 ms uniform jitter, giving 2 x (40 + 10) = 100 ms.
		expect(server.Host.Ping(player)).toBeWithin(0.1, 1e-12)
		expect(client.Host.Ping(nil)).toBeWithin(0.1, 1e-12)
		expect(player:GetNetworkPing()).toBeWithin(0.1, 1e-12)
		expect(MockNet.Ping(net)).toBeWithin(0.1, 1e-12)
		MockNet.SetConditions(net, { Latency = 0.1, Jitter = 0 })
		expect(server.Host.Ping(player)).toBeWithin(0.2, 1e-12)
		expect(player:GetNetworkPing()).toBeWithin(0.2, 1e-12)
		expect(server.Host.RootPosition(player)).toBeNil()
		FakePlayer.SetPosition(player, Vector3.new(1, 2, 3))
		expect(server.Host.RootPosition(player)).toEqual(Vector3.new(1, 2, 3))
		local sword = { Name = "Sword" }
		expect(server.Host.OwnsInstance(player, sword)).toBe(false)
		FakePlayer.Own(player, sword)
		expect(server.Host.OwnsInstance(player, sword)).toBe(true)
		expect(server.Host.IsResimulating()).toBe(false)
		-- Each runtime has its own stamp for detecting a second copy. Two clients must
		-- never see each other's stamp.
		local other = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
		expect(client.Host.OwnerStamp("Client", "a")).toBe("a")
		expect(other.Host.OwnerStamp("Client", nil)).toBeNil()
		expect(server.Transport.SelfCheck()).toBeNil()
	end)

	it("R11: the published server key reaches clients one latency later; a client's write stays local", function()
		local net = MockNet.New({ Latency = 0.05 })
		local server = MockNet.ServerSeams(net)
		local client = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
		local key = buffer.create(32)
		buffer.writeu8(key, 0, 7)
		expect(client.Host.ServerKey(nil)).toBeNil()
		server.Host.ServerKey(key)
		buffer.writeu8(key, 0, 8)
		expect(buffer.readu8(server.Host.ServerKey(nil) :: buffer, 0)).toBe(7)
		expect(client.Host.ServerKey(nil)).toBeNil()
		MockNet.Run(net, 0.1)
		expect(buffer.readu8(client.Host.ServerKey(nil) :: buffer, 0)).toBe(7)
		local late = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
		expect(buffer.readu8(late.Host.ServerKey(nil) :: buffer, 0)).toBe(7)
		late.Host.ServerKey(key)
		expect(buffer.readu8(late.Host.ServerKey(nil) :: buffer, 0)).toBe(8)
		expect(buffer.readu8(client.Host.ServerKey(nil) :: buffer, 0)).toBe(7)
		expect(buffer.readu8(server.Host.ServerKey(nil) :: buffer, 0)).toBe(7)
	end)

	it("R12: the published server mode reaches clients one latency later; a client's write stays local", function()
		local net = MockNet.New({ Latency = 0.05 })
		local server = MockNet.ServerSeams(net)
		local client = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
		expect(client.Host.ServerMode(nil)).toBeNil()
		expect(server.Host.ServerMode("Off")).toBe("Off")
		expect(server.Host.ServerMode(nil)).toBe("Off")
		expect(client.Host.ServerMode(nil)).toBeNil()
		MockNet.Run(net, 0.1)
		expect(client.Host.ServerMode(nil)).toBe("Off")
		local late = MockNet.ClientSeams(net, MockNet.AddPlayer(net))
		expect(late.Host.ServerMode(nil)).toBe("Off")
		late.Host.ServerMode("Integrity")
		expect(late.Host.ServerMode(nil)).toBe("Integrity")
		expect(client.Host.ServerMode(nil)).toBe("Off")
		server.Host.ServerMode("Integrity")
		MockNet.Run(net, 0.1)
		expect(client.Host.ServerMode(nil)).toBe("Integrity")
	end)

	it("exposes no compression seam (the library zstd was removed with Full)", function()
		local net = MockNet.New()
		local host: any = MockNet.ServerSeams(net).Host
		expect(host.Compress).toBeNil()
		expect(host.Decompress).toBeNil()
		expect(host.DecompressedSize).toBeNil()
	end)

	it("hands Config.Blake3 to every Host, except a server or a client switched off", function()
		local hash = function(b: buffer): buffer
			return b
		end
		local net = MockNet.New({ Blake3 = hash })
		local with, without = MockNet.AddPlayer(net), MockNet.AddPlayer(net, { Blake3 = false })
		expect(MockNet.ServerSeams(net).Host.Blake3).toBe(hash)
		expect(MockNet.ClientSeams(net, with).Host.Blake3).toBe(hash)
		expect(MockNet.ClientSeams(net, without).Host.Blake3).toBeNil()
		local serverless = MockNet.New({ Blake3 = hash, ServerBlake3 = false })
		expect(MockNet.ServerSeams(serverless).Host.Blake3).toBeNil()
		expect(MockNet.ClientSeams(serverless, MockNet.AddPlayer(serverless)).Host.Blake3).toBe(hash)
		expect(MockNet.ServerSeams(MockNet.New()).Host.Blake3).toBeNil()
	end)

	it("rejects bad configuration", function()
		expect(function()
			MockNet.New({ Blake3 = "blake3" })
		end).toThrow("Blake3")
		expect(function()
			MockNet.New({ Loss = 2 })
		end).toThrow("probability")
		expect(function()
			MockNet.New({ Latency = -1 })
		end).toThrow("Latency")
		expect(function()
			MockNet.New({ Seed = 0 / 0 })
		end).toThrow("Seed")
	end)
end)
