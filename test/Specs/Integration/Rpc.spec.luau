--!nonstrict
-- Callers and handlers must agree on replies even when registration, cancellation or a
-- deadline interrupts a call.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Records = require(ReplicatedStorage.Packages.Signet.Wire.Records)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationRpc", {
	Buy = Net.Call({ item = t.String(32) }, t.Result(t.U32, t.Enum("Poor", "SoldOut"))),
	Echo = Net.Call(t.U16, t.U16),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Add = Net.CallArgs(function(a: number, b: number) end)(t.I32, t.I32, t.I32),
	Slow = Net.Call(t.U8, t.U8, { Timeout = 1 }),
	Few = Net.Call(t.U8, t.U8, { InFlight = 2, Timeout = 3 }),
	Missing = Net.Call(t.U8, t.U8, { Timeout = 2 }),
	Late = Net.Call(t.U8, t.U8, { Timeout = 10 }),
	Boom = Net.Call(t.U8, t.U8),
	Bad = Net.Call(t.U8, t.U8),
	Fast = Net.Call(t.U8, t.U8, { RateLimit = { PerSecond = 2, Burst = 2 } }),
	Grant = Net.Call({ amount = t.U16 }, t.U32, { Idempotent = true }),
	Pick = Net.CallClient(t.String(16), t.U8, { Timeout = 2 }),
	Notify = Net.ToClient(t.U8),
	Count = Net.Call(t.None, t.U8),
	Poll = Net.CallClient(t.None, t.U8),
	FewDown = Net.CallClient(t.U8, t.U8, { InFlight = 2, Timeout = 3 }),
})

-- Register LateCalls on one side first to leave calls waiting in the hold queues.
local LateCalls = Net.Define("IntegrationRpcLateCalls", {
	Ask = Net.CallClient(t.U8, t.U8, { Timeout = 1 }),
	Up = Net.Call(t.U8, t.U8, { Timeout = 1 }),
	Up2 = Net.Call(t.U8, t.U8),
})
local Secret = Net.Define("IntegrationRpcSecret", {
	Ask = Net.CallClient(t.U8, t.U8),
	Send = Net.CallClient(t.Buffer(40000), t.U8),
}, { Audience = "Granted" })
local lateRecord = Harness.Internal.BundleRecord(LateCalls)

local track = Harness.Tracker()
afterEach(track.Cleanup)

for _, mode in Harness.Modes do
	describe(`rpc in Mode {mode}`, function()
		it("answers Invoke and Try with typed results", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local seen
			sim.Server.Buy.Handle(function(player, request, context)
				seen = { player, request.item, context.Deadline, context.Cancelled }
				if request.item == "Sword" then
					return Net.Ok(50)
				end
				return Net.Err("SoldOut")
			end)
			sim.Server.Echo.Handle(function(_, v)
				return v + 1
			end)
			local client = sim.As(alice)
			local bought = sim.Await(function()
				return client.Buy.Invoke({ item = "Sword" })
			end)
			expect(bought).toEqual({ Ok = true, Value = 50 })
			expect(seen[1]).toBe(alice)
			expect(seen[2]).toBe("Sword")
			expect(type(seen[3])).toBe("number")
			expect(seen[4]).toBe(false)
			local tried = sim.Await(function()
				return client.Buy.Try({ item = "Shield" })
			end)
			expect(tried).toEqual({ Ok = true, Value = { Ok = false, Error = "SoldOut" } })
			expect(sim.Await(function()
				return client.Echo.Invoke(41)
			end)).toBe(42)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("hands a t.None request's handler nil, then the call context, as its types say", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local seen = {}
			sim.Server.Count.Handle(function(player, request, call)
				seen.Server = { player == alice, request, type(call) == "table" and type(call.Deadline) }
				return 3
			end)
			local client = sim.As(alice)
			client.Poll.Handle(function(request, call)
				seen.Client = { request, type(call) == "table" and type(call.Deadline) }
				return 4
			end)
			expect(sim.Await(function()
				return client.Count.Invoke()
			end)).toBe(3)
			expect(sim.Await(function()
				return sim.Server.Poll.Invoke(alice)
			end)).toBe(4)
			expect(seen).toEqual({ Server = { true, nil, "number" }, Client = { nil, "number" } })
		end)

		it("calls with tuple arguments", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			sim.Server.Add.Handle(function(_, a, b)
				return a + b
			end)
			local client = sim.As(sim.Players[1])
			expect(sim.Await(function()
				return client.Add.Invoke(-5, 12)
			end)).toBe(7)
			expect(sim.Await(function()
				return client.Add.Try(1, 2)
			end)).toEqual({ Ok = true, Value = 3 })
		end)

		it("runs many concurrent calls from several players and matches every reply", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 3 })
			sim.Server.Echo.Handle(function(player, v)
				return v * 10 + player.UserId % 10
			end)
			local results = {}
			for _, player in sim.Players do
				local client = sim.As(player)
				for i = 1, 4 do
					sim.Spawn(function()
						results[`{player.Name}:{i}`] = client.Echo.Invoke(i)
					end)
				end
			end
			sim.Step(5)
			for _, player in sim.Players do
				for i = 1, 4 do
					expect(results[`{player.Name}:{i}`]).toBe(i * 10 + player.UserId % 10)
				end
			end
		end)

		it("calls a client with CallClient", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			sim.As(alice).Pick.Handle(function(prompt, context)
				expect(type(context.Deadline)).toBe("number")
				return #prompt
			end)
			sim.As(bob).Pick.Handle(function(prompt)
				return #prompt * 2
			end)
			local a = sim.Await(function()
				return sim.Server.Pick.Invoke(alice, "abc")
			end)
			local b = sim.Await(function()
				return sim.Server.Pick.Try(bob, "abcd")
			end)
			expect(a).toBe(3)
			expect(b).toEqual({ Ok = true, Value = 8 })
		end)

		it("delivers a reply after the unicast events fired before it", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local log = {}
			sim.As(alice).Notify.On(function(v)
				table.insert(log, "event" .. v)
			end)
			sim.Server.Echo.Handle(function(player, v)
				sim.Server.Notify.Fire(player, 1)
				sim.Server.Notify.Fire(player, 2)
				return v
			end)
			local client = sim.As(alice)
			sim.Await(function()
				local r = client.Echo.Invoke(9)
				table.insert(log, "reply" .. r)
			end)
			expect(log).toEqual({ "event1", "event2", "reply9" })
		end)

		it("times out a handler that never answers, and the late reply is dropped", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local parked, context
			sim.Server.Slow.Handle(function(_, v, ctx)
				context = ctx
				parked = coroutine.running()
				coroutine.yield()
				return v
			end)
			local client = sim.As(alice)
			local result
			sim.Spawn(function()
				result = client.Slow.Try(1)
			end)
			sim.Run(0.5)
			expect(result).toBeNil()
			Harness.StepUntil(sim, function()
				return result ~= nil
			end, 60 * 8, "Timeout")
			expect(result).toEqual({ Ok = false, Error = "Timeout" })
			expect(context.Cancelled).toBe(true)
			-- A handler that finishes after its deadline must lose its reply without an
			-- error or a strike.
			coroutine.resume(parked)
			sim.Step(3)
			expect(#sim.Violations(alice)).toBe(0)
			local ok, err = pcall(sim.Await, function()
				return client.Slow.Invoke(2)
			end, 60 * 8)
			expect(ok).toBe(false)
			expect(Net.IsCallFailure(err)).toBe(true)
			expect(err.Error).toBe("Timeout")
			expect(err.Call).toBe("IntegrationRpc.Slow")
		end)

		it("answers Busy above the per-call InFlight cap", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local parked = {}
			sim.Server.Few.Handle(function(_, v)
				table.insert(parked, coroutine.running())
				coroutine.yield()
				return v
			end)
			local client = sim.As(alice)
			local results = {}
			for i = 1, 3 do
				sim.Spawn(function()
					results[i] = client.Few.Try(i)
				end)
			end
			sim.Step(3)
			expect(results[3]).toEqual({ Ok = false, Error = "Busy" })
			expect(#parked).toBe(2)
			for _, thread in parked do
				coroutine.resume(thread)
			end
			sim.Step(3)
			expect(results[1]).toEqual({ Ok = true, Value = 1 })
			expect(results[2]).toEqual({ Ok = true, Value = 2 })
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("answers Busy above the InFlight cap of a CallClient, which is each player's own", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local parked, results = {}, {}
			for _, player in sim.Players do
				results[player] = {}
				sim.As(player).FewDown.Handle(function(v)
					table.insert(parked, coroutine.running())
					coroutine.yield()
					return v
				end)
				for i = 1, 3 do
					sim.Spawn(function()
						results[player][i] = sim.Server.FewDown.Try(player, i)
					end)
				end
			end
			sim.Step(5)
			expect(#parked).toBe(4)
			for _, player in sim.Players do
				expect(results[player]).toEqual({ [3] = { Ok = false, Error = "Busy" } })
			end
			for _, thread in parked do
				coroutine.resume(thread)
			end
			sim.Step(5)
			for _, player in sim.Players do
				expect(results[player][1]).toEqual({ Ok = true, Value = 1 })
				expect(results[player][2]).toEqual({ Ok = true, Value = 2 })
			end
		end)

		it("answers Rejected for a CallClient to a player who does not have the define", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Defines = { Secret }, Players = 0, Manual = true })
			local alice = sim.AddPlayer({ LoadDelay = 0.3 })
			local handled = 0
			sim.AsOf(Secret, alice).Ask.Handle(function(v)
				handled += 1
				return v
			end)
			local refused = { Ok = false, Error = "Rejected" }
			local function ask()
				return sim.ServerOf(Secret).Ask.Try(alice, 7)
			end
			local joining
			sim.Spawn(function()
				joining = ask()
			end)
			sim.Run(1)
			expect(joining).toEqual(refused)
			expect(sim.Stats().Definitions["IntegrationRpcSecret.Ask"].DroppedByReason).toEqual({})
			expect(sim.Await(ask)).toEqual(refused)
			sim.ServerNet.Server.Grant(alice, "IntegrationRpcSecret")
			expect(sim.Await(ask)).toEqual({ Ok = true, Value = 7 })
			sim.ServerNet.Server.Revoke(alice, "IntegrationRpcSecret")
			expect(sim.Await(ask)).toEqual(refused)
			expect(handled).toBe(1)
			sim.RemovePlayer(alice)
			expect(sim.Await(ask)).toEqual({ Ok = false, Error = "Disconnected" })
		end)

		it("answers Busy for a CallClient that finds no room to wait for the grant to arrive", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Defines = { Secret } })
			local alice = sim.Players[1]
			sim.AsOf(Secret, alice).Send.Handle(function(v)
				return buffer.len(v) % 100
			end)
			sim.ServerNet.Server.Grant(alice, "IntegrationRpcSecret")
			local results = {}
			for i = 1, 2 do
				sim.Spawn(function()
					results[i] = sim.ServerOf(Secret).Send.Try(alice, buffer.create(40000))
				end)
			end
			expect(results).toEqual({ [2] = { Ok = false, Error = "Busy" } })
			sim.Run(3)
			expect(results[1]).toEqual({ Ok = true, Value = 0 })
		end)

		it("nohandler: completes a call made before Handle once it registers, else NoHandler", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local client = sim.As(sim.Players[1])
			local early, missing
			sim.Spawn(function()
				early = client.Late.Try(5)
			end)
			sim.Spawn(function()
				missing = client.Missing.Try(1)
			end)
			sim.Run(1)
			expect(early).toBeNil()
			sim.Server.Late.Handle(function(_, v)
				return v * 2
			end)
			sim.Step(3)
			expect(early).toEqual({ Ok = true, Value = 10 })
			Harness.StepUntil(sim, function()
				return missing ~= nil
			end, 60 * 6, "NoHandler")
			expect(missing).toEqual({ Ok = false, Error = "NoHandler" })
		end)

		it("Handle returns a connection: once it is disconnected, another Handle takes the calls", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local client = sim.As(sim.Players[1])
			local function call(v)
				local result
				sim.Spawn(function()
					result = client.Late.Try(v)
				end)
				Harness.StepUntil(sim, function()
					return result ~= nil
				end, 600, "the reply")
				return result
			end
			local first = sim.Server.Late.Handle(function(_, v)
				return v
			end)
			expect(first.Connected).toBe(true)
			expect(call(3)).toEqual({ Ok = true, Value = 3 })
			local ok, err = pcall(sim.Server.Late.Handle, function()
				return 0
			end)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain("a handler is already registered")
			first:Disconnect()
			expect(first.Connected).toBe(false)
			local held
			sim.Spawn(function()
				held = client.Late.Try(4)
			end)
			sim.Run(1)
			-- Without a handler the call waits just as it does before the first Handle.
			expect(held).toBeNil()
			local second = sim.Server.Late.Handle(function(_, v)
				return v * 10
			end)
			first:Disconnect()
			Harness.StepUntil(sim, function()
				return held ~= nil
			end, 600, "the held call")
			expect(held).toEqual({ Ok = true, Value = 40 })
			expect(call(5)).toEqual({ Ok = true, Value = 50 })
			second:Disconnect()
		end)

		it("reports HandlerError for a handler that errors or returns an invalid reply", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local logs = Harness.Logs()
			sim.Server.Boom.Handle(function()
				error("kaboom")
			end)
			sim.Server.Bad.Handle(function()
				return 300
			end)
			local client = sim.As(sim.Players[1])
			local boom = sim.Await(function()
				return client.Boom.Try(1)
			end)
			local bad = sim.Await(function()
				return client.Bad.Try(1)
			end)
			logs.Stop()
			expect(boom).toEqual({ Ok = false, Error = "HandlerError" })
			expect(bad).toEqual({ Ok = false, Error = "HandlerError" })
			expect(#logs.Find("HANDLER_ERROR") >= 1).toBe(true)
			-- The simulator follows Studio and includes the handler's message in the
			-- CallFailure.
			local ok, err = pcall(sim.Await, function()
				return client.Boom.Invoke(1)
			end)
			expect(ok).toBe(false)
			expect(err.Error).toBe("HandlerError")
			expect((string.find(err.Detail or "", "kaboom", 1, true))).never.toBeNil()
		end)

		it("rate-limits calls per player", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local handled = 0
			sim.Server.Fast.Handle(function(_, v)
				handled += 1
				return v
			end)
			local client = sim.As(alice)
			local results = {}
			for i = 1, 5 do
				sim.Spawn(function()
					results[i] = client.Fast.Try(i)
				end)
			end
			sim.Step(5)
			local limited = 0
			for i = 1, 5 do
				if results[i].Ok == false then
					expect(results[i].Error).toBe("RateLimited")
					limited += 1
				end
			end
			expect(limited >= 2).toBe(true)
			expect(handled <= 3).toBe(true)
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it("cancels a call with a CancelToken and tells the handler", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local context, parked
			sim.Server.Late.Handle(function(_, v, ctx)
				context = ctx
				parked = coroutine.running()
				coroutine.yield()
				return v
			end)
			local client = sim.As(sim.Players[1])
			local token = Net.CancelToken()
			local result
			sim.Spawn(function()
				result = client.Late.Try(3, { Cancel = token })
			end)
			sim.Step(2)
			expect(context).never.toBeNil()
			token:Cancel()
			sim.Step(3)
			expect(result).toEqual({ Ok = false, Error = "Cancelled" })
			expect(context.Cancelled).toBe(true)
			coroutine.resume(parked)
			sim.Step(2)
		end)

		it("settles calls Disconnected when the player leaves, both directions", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			sim.As(alice).Pick.Handle(function()
				coroutine.yield()
				return 1
			end)
			local context
			sim.Server.Late.Handle(function(_, v, ctx)
				context = ctx
				coroutine.yield()
				return v
			end)
			local toClient, toServer
			sim.Spawn(function()
				toClient = sim.Server.Pick.Try(alice, "x")
			end)
			local bobClient = sim.As(bob)
			sim.Spawn(function()
				toServer = bobClient.Late.Try(1)
			end)
			sim.Step(2)
			expect(toClient).toBeNil()
			sim.RemovePlayer(alice)
			sim.Step(1)
			expect(toClient).toEqual({ Ok = false, Error = "Disconnected" })
			sim.RemovePlayer(bob)
			sim.Step(1)
			expect(toServer).toEqual({ Ok = false, Error = "Disconnected" })
			expect(context.Cancelled).toBe(true)
			local rt = Harness.Server(sim)
			expect(rt.PlayerStates[alice]).toBeNil()
			expect(rt.PlayerStates[bob]).toBeNil()
		end)

		it("replays an idempotent call by key without running the handler twice", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local runs = 0
			sim.Server.Grant.Handle(function(_, request)
				runs += 1
				return request.amount * 100 + runs
			end)
			local client = sim.As(sim.Players[1])
			local first = sim.Await(function()
				return client.Grant.Invoke({ amount = 5 }, { Key = "order-1" })
			end)
			local again = sim.Await(function()
				return client.Grant.Invoke({ amount = 5 }, { Key = "order-1" })
			end)
			local other = sim.Await(function()
				return client.Grant.Invoke({ amount = 5 }, { Key = "order-2" })
			end)
			expect(first).toBe(501)
			expect(again).toBe(501)
			expect(other).toBe(502)
			expect(runs).toBe(2)
			-- The caller must supply a key for an idempotent call.
			local ok, err = pcall(sim.Await, function()
				return client.Grant.Invoke({ amount = 1 })
			end)
			expect(ok).toBe(false)
			expect((string.find(tostring(err), "Key", 1, true))).never.toBeNil()
		end)
	end)
end

describe("replies carrying Instance refs", function()
	local Refs = Harness.Net.Define("IntegrationRpcRefs", {
		Find = Net.Call(t.U8, t.Result(t.Instance.BasePart, t.String(16)), { Timeout = 1 }),
		Spot = Net.ToClient(t.Instance.BasePart),
	})

	it("returns Instances in replies, and walks a late reply's refs so later records keep theirs", function()
		local sim = track.Loopback(Refs, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local a, b = Instance.new("Part"), Instance.new("Part")
		a.Name, b.Name = "ReplyRefA", "ReplyRefB"
		a.Parent, b.Parent = workspace, workspace
		local parked
		sim.Server.Find.Handle(function(_, v)
			if v == 2 then
				parked = coroutine.running()
				coroutine.yield()
			end
			return Net.Ok(if v == 1 then a else b)
		end)
		local client = sim.As(alice)
		expect(sim.Await(function()
			return client.Find.Invoke(1)
		end)).toEqual({ Ok = true, Value = a })
		local late
		sim.Spawn(function()
			late = client.Find.Try(2)
		end)
		Harness.StepUntil(sim, function()
			return parked ~= nil
		end, 60, "the request reaches the handler")
		local spots = {}
		client.Spot.On(function(part)
			table.insert(spots, part)
		end)
		-- Delay the ref-bearing reply and event past the ping allowance.
		Harness.MockNet.SetConditions(sim._MockNet, { Latency = 3 })
		coroutine.resume(parked)
		sim.Server.Spot.Fire(alice, a)
		Harness.StepUntil(sim, function()
			return late ~= nil
		end, 60 * 5, "timeout")
		expect(late).toEqual({ Ok = false, Error = "Timeout" })
		sim.Run(4)
		expect(spots).toEqual({ a })
		local security = Harness.Security(Harness.Client(sim, alice))
		expect(security.DecodeFailures.Structural).toBe(0)
		expect(security.RpcRejected).toBe(1)
	end)
end)

describe("calls made before Ready", function()
	for _, mode in Harness.Modes do
		it(`queues a client Invoke and a server CallClient until the handshake completes (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			sim.Server.Echo.Handle(function(_, v)
				return v + 100
			end)
			local alice = sim.AddPlayer({ LoadDelay = 0.3 })
			local client = sim.As(alice)
			client.Pick.Handle(function(prompt)
				return #prompt
			end)
			local up, down
			sim.Spawn(function()
				up = client.Echo.Try(5)
			end)
			sim.Spawn(function()
				down = sim.Server.Pick.Try(alice, "hello")
			end)
			Harness.StepUntil(sim, function()
				return up ~= nil and down ~= nil
			end, 600, "both calls settle")
			expect(up).toEqual({ Ok = true, Value = 105 })
			expect(down).toEqual({ Ok = true, Value = 5 })
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(`never sends a queued request whose call ended before its queue drained (Mode {mode})`, function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true, Players = 0 })
			local ran = { Slow = 0, Pick = 0, Echo = 0 }
			sim.Server.Slow.Handle(function(_, v)
				ran.Slow += 1
				return v
			end)
			sim.Server.Echo.Handle(function(_, v)
				ran.Echo += 1
				return v + 100
			end)
			local alice = sim.AddPlayer({ LoadDelay = 3 })
			local client = sim.As(alice)
			client.Pick.Handle(function(prompt)
				ran.Pick += 1
				return #prompt
			end)
			local up, down, later
			sim.Spawn(function()
				up = client.Slow.Try(1)
			end)
			sim.Spawn(function()
				down = sim.Server.Pick.Try(alice, "hello")
			end)
			Harness.StepUntil(sim, function()
				return up ~= nil and down ~= nil
			end, 600, "both queued calls end")
			expect(up.Ok).toBe(false)
			expect(down.Ok).toBe(false)
			sim.Spawn(function()
				later = client.Echo.Try(5)
			end)
			Harness.StepUntil(sim, function()
				return later ~= nil
			end, 900, "the later call settles")
			sim.Step(10)
			expect(later).toEqual({ Ok = true, Value = 105 })
			expect(ran).toEqual({ Slow = 0, Pick = 0, Echo = 1 })
			expect(#sim.Violations(alice)).toBe(0)
		end)

		it(`never sends a held request whose call ended before its define was acked (Mode {mode})`, function()
			local Runtime = Harness.Internal.Runtime
			local Faces = Harness.Internal.Faces
			local sim = track.Loopback(Bundle, { Mode = mode, Defines = {} })
			local alice = sim.Players[1]
			local server = Harness.Server(sim)
			local client = Harness.Client(sim, alice)
			local ran = { Ask = 0, Up = 0, Up2 = 0 }
			-- Register the client first so Up times out in the client's hold queue.
			Runtime.Register(client, lateRecord)
			local clientFace = Faces.Build(client, lateRecord, "Client")
			clientFace.Ask.Handle(function(v)
				ran.Ask += 1
				return v
			end)
			local up, up2
			sim.Spawn(function()
				up = clientFace.Up.Try(1)
			end)
			Harness.StepUntil(sim, function()
				return up ~= nil
			end, 600, "the held client call ends")
			expect(up.Ok).toBe(false)
			sim.Spawn(function()
				-- The next call waits behind Up but can leave when the server
				-- registers.
				up2 = clientFace.Up2.Try(2)
			end)
			sim.Step(2)
			Runtime.Register(server, lateRecord)
			local serverFace = Faces.Build(server, lateRecord, "Server")
			serverFace.Up.Handle(function(_, v)
				ran.Up += 1
				return v
			end)
			serverFace.Up2.Handle(function(_, v)
				ran.Up2 += 1
				return v
			end)
			Harness.StepUntil(sim, function()
				return up2 ~= nil
			end, 600, "the later client call settles")
			expect(up2).toEqual({ Ok = true, Value = 2 })
			sim.Step(5)
			expect(ran).toEqual({ Ask = 0, Up = 0, Up2 = 1 })
			-- Bob has yet to register the define, so Ask expires in the server's hold
			-- queue for him.
			local bob = sim.AddPlayer()
			sim.Step(5)
			local ask
			sim.Spawn(function()
				ask = serverFace.Ask.Try(bob, 1)
			end)
			Harness.StepUntil(sim, function()
				return ask ~= nil
			end, 600, "the held server call ends")
			expect(ask.Ok).toBe(false)
			local bobClient = Harness.Client(sim, bob)
			Runtime.Register(bobClient, lateRecord)
			local bobFace = Faces.Build(bobClient, lateRecord, "Client")
			bobFace.Ask.Handle(function(v)
				ran.Ask += 1
				return v
			end)
			sim.Step(20)
			expect(ran.Ask).toBe(0)
			local again
			sim.Spawn(function()
				again = serverFace.Ask.Try(bob, 3)
			end)
			Harness.StepUntil(sim, function()
				return again ~= nil
			end, 600, "a call after the drain")
			expect(again).toEqual({ Ok = true, Value = 3 })
			expect(#sim.Violations(alice)).toBe(0)
			expect(#sim.Violations(bob)).toBe(0)
		end)
	end
end)

describe("rpcguess and rpccancel", function()
	it("drops a reply with a guessed correlation id without a strike", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local client = Harness.Client(sim, alice)
		local ms = Net._Internal.Runtime.Member(client, Net._Internal.BundleRecord(Bundle).ByPath.Pick)
		-- The server never issues correlation number 777, so this RPC_RES has no
		-- matching call.
		local body = buffer.create(1)
		buffer.writeu8(body, 0, 4)
		expect(ms.GlobalS2C).never.toBeNil()
		Records.WriteRpcRes(client.Client.Rel, 777, body, 1, nil, 0)
		require(ReplicatedStorage.Packages.Signet.Sched.Flush).MarkDirty(client)
		local before = Harness.Security(Harness.Server(sim)).RpcRejected
		sim.Step(3)
		expect(Harness.Security(Harness.Server(sim)).RpcRejected).toBe(before + 1)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("never exceeds the in-flight caps under request-then-cancel loops: past them, calls are Busy", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local running = 0
		local peak = 0
		sim.Server.Few.Handle(function(_, v)
			running += 1
			peak = math.max(peak, running)
			-- Each unanswered call leaves a suspended handler at its deadline.
			coroutine.yield()
			return v
		end)
		local client = sim.As(alice)
		local cancelled = 0
		Harness.MockNet.SetConditions(sim._MockNet, { Latency = 0.15 })
		for round = 1, 12 do
			for _ = 1, 3 do
				local token = Net.CancelToken()
				sim.Spawn(function()
					local r = client.Few.Try(round, { Cancel = token })
					if r.Ok == false and r.Error == "Cancelled" then
						cancelled += 1
					end
				end)
				Harness.Frames(sim, 2) -- request sent with reply still in flight
				token:Cancel()
			end
			sim.Run(1)
		end
		sim.Run(5)
		expect(cancelled).toBe(36)
		-- Cancellation leaves the server slot occupied until the handler finishes.
		expect(peak <= 2 + 16).toBe(true)
		expect(Harness.Security(Harness.Server(sim)).RpcBusy >= 1).toBe(true)
		expect(#sim.Violations(alice)).toBe(0)
		local stats = sim.ServerNet.Server.StatsFor(alice)
		expect(stats.RpcInFlight <= 2).toBe(true)
		expect(stats.Zombies <= 16).toBe(true)
	end)

	it("rpccancel: past the zombie cap (16) a call is Busy although its in-flight slots are free", function()
		local Stuck = Net.Define("IntegrationRpcZombies", {
			Stuck = Net.Call(t.U8, t.U8, { InFlight = 2, Timeout = 0.25 }),
		})
		local sim = track.Loopback(Stuck, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local started = 0
		sim.Server.Stuck.Handle(function(_, v)
			started += 1
			-- At the deadline the watchdog frees the slot while the unanswered handler
			-- stays suspended.
			coroutine.yield()
			return v
		end)
		local client = sim.As(alice)
		local server = sim.ServerNet.Server
		local errors = {}
		local function call()
			sim.Spawn(function()
				local r = client.Stuck.Try(1)
				if not r.Ok then
					errors[r.Error] = (errors[r.Error] or 0) + 1
				end
			end)
		end
		-- Two calls every 0.5 seconds fill both slots. Each pair adds two zombies at
		-- its deadline.
		local maxZombies = 0
		for _ = 1, 16 do
			call()
			call()
			sim.Run(0.5)
			maxZombies = math.max(maxZombies, server.StatsFor(alice).Zombies)
		end
		Harness.StepUntil(sim, function()
			return server.StatsFor(alice).Zombies == 16
		end, 60 * 5, "16 zombies")
		sim.Run(1)
		local stats = server.StatsFor(alice)
		expect(stats.Zombies).toBe(16)
		expect(stats.RpcInFlight).toBe(0)
		expect(started).toBe(16)
		expect(maxZombies).toBe(16)

		-- Both slots are free, so only the zombie cap can cause Busy.
		local busyBefore = Harness.Security(Harness.Server(sim)).RpcBusy
		local r = sim.Await(function()
			return client.Stuck.Try(2)
		end)
		expect(r).toEqual({ Ok = false, Error = "Busy" })
		expect(Harness.Security(Harness.Server(sim)).RpcBusy).toBe(busyBefore + 1)
		expect(started).toBe(16)
		expect(server.StatsFor(alice).Zombies).toBe(16)
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)

describe("a CancelOnTimeout handler cancelled while it waits", function()
	local Nested = Net.Define("IntegrationRpcCancelNested", {
		Outer = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
		Inner = Net.CallClient(t.U8, t.U8, { Timeout = 4 }),
		Parked = Net.Call(t.U8, t.U8, { Timeout = 1, CancelOnTimeout = true }),
		Ping = Net.ToServer(t.U8),
	})

	local function run(answerAfter: number?)
		local sim = track.Loopback(Nested, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.Server.Outer.Handle(function(_, v)
			return sim.Server.Inner.Invoke(bob, v) -- outlasts the caller's 1-second deadline
		end)
		sim.As(bob).Inner.Handle(function(v)
			if answerAfter == nil then
				-- Leave the inner call unanswered so it times out after cancellation of
				-- the outer handler.
				coroutine.yield()
			end
			Harness.Client(sim, bob).Scheduler.Wait(answerAfter)
			return v
		end)
		local logs = Harness.Logs()
		local result = nil
		sim.Spawn(function()
			result = sim.As(alice).Outer.Try(7)
		end)
		Harness.Frames(sim, 60 * 8)
		logs.Stop()
		expect(result).toEqual({ Ok = false, Error = "Timeout" })
		expect(#logs.Find("FLUSH_ERROR")).toBe(0)
		expect(#logs.Find("LISTENER_ERROR")).toBe(0)
		return sim
	end

	it("lets the inner call time out without resuming the dead handler", function()
		local sim = run(nil)
		expect(Harness.Security(Harness.Server(sim)).RpcTimeouts > 0).toBe(true)
	end)

	it("takes the inner call's late reply without resuming the dead handler", function()
		run(2)
	end)
	it("skips a cancelled handler parked on an event's Wait when that event arrives", function()
		local sim = track.Loopback(Nested)
		local alice = sim.Players[1]
		sim.Server.Parked.Handle(function(_, v)
			sim.Server.Ping.Wait()
			return v
		end)
		local pings = 0
		sim.Server.Ping.On(function()
			pings += 1
		end)
		local logs = Harness.Logs()
		local result = nil
		sim.Spawn(function()
			result = sim.As(alice).Parked.Try(1)
		end)
		-- The 1-second deadline cancels the handler while it is parked.
		Harness.Frames(sim, 60 * 2)
		sim.As(alice).Ping.Fire(1)
		Harness.Frames(sim, 10)
		logs.Stop()
		expect(result).toEqual({ Ok = false, Error = "Timeout" })
		expect(pings).toBe(1)
		expect(#logs.Find("LISTENER_ERROR")).toBe(0)
	end)
end)

describe("tuple calls (no context) and number replies past the reply fast path", function()
	local Tuple = Net.Define("IntegrationRpcTuple", {
		-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
		Wait = Net.CallArgs(function(a: number) end, { Timeout = 1 })(t.U8, t.U8),
		-- selene: allow(unused_variable)
		Hold = Net.CallArgs(function(a: number) end, { Timeout = 10 })(t.U8, t.U8),
		Wrong = Net.Call(t.U8, t.U8),
	})

	it("times a tuple call out, and settles one Disconnected when its player leaves", function()
		local sim = track.Loopback(Tuple, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local parked = {}
		local function park(_, a)
			table.insert(parked, coroutine.running())
			coroutine.yield()
			return a
		end
		sim.Server.Wait.Handle(park)
		sim.Server.Hold.Handle(park)
		local timedOut, left
		sim.Spawn(function()
			timedOut = sim.As(alice).Wait.Try(1)
		end)
		sim.Spawn(function()
			left = sim.As(bob).Hold.Try(2)
		end)
		Harness.StepUntil(sim, function()
			return timedOut ~= nil
		end, 60 * 8, "Timeout")
		expect(timedOut).toEqual({ Ok = false, Error = "Timeout" })
		sim.RemovePlayer(bob)
		sim.Step(1)
		expect(left).toEqual({ Ok = false, Error = "Disconnected" })
		for _, thread in parked do
			coroutine.resume(thread)
		end
		sim.Step(2)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("answers HandlerError for a handler that returns another type for a number reply", function()
		local sim = track.Loopback(Tuple)
		local logs = Harness.Logs()
		local returns = { "x", nil, true, 0.5 }
		sim.Server.Wrong.Handle(function(_, i)
			return returns[i]
		end)
		local client = sim.As(sim.Players[1])
		for i = 1, 4 do
			expect(sim.Await(function()
				return client.Wrong.Try(i)
			end)).toEqual({ Ok = false, Error = "HandlerError" })
		end
		logs.Stop()
	end)
end)
