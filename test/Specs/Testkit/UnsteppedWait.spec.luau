--!nonstrict
-- A wait in the test's own thread can leave nobody to step the simulation. After two
-- seconds without a frame, the test must hear why it is stuck. Waits that finish sooner
-- must behave normally.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local Promise = require(ReplicatedStorage.DevPackages.Promise)

local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect, jest = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest
local itLune = if TestHost.IsLune then it else it.skip
local beforeEach, afterEach = JestGlobals.beforeEach, JestGlobals.afterEach
local t = Net.T

local Shop = Net.Define("UnsteppedShop", {
	Buy = Net.Call(t.String(20), t.U16),
	Pair = Net.CallArgs(function(_item: string, _qty: number) end)(t.U16, t.String(20), t.U8),
	Ask = Net.CallClient(t.U8, t.Bool),
	Stock = Net.ToClient(t.U8),
	Pick = Net.ToServer(t.U8),
	One = Net.Call(t.U8, t.U8, { InFlight = 1 }),
	Bait = Net.ToServer(t.U8),
	Gold = Net.Value(t.U8),
})

local WAIT_THREAD = "SignetTest: sim.Wait needs a sim thread (a handler, a listener, sim.Spawn or sim.Await)"

local function text(what: string): string
	return `SignetTest: {what} would wait forever, since nothing steps the sim while your test waits.`
		.. " Put it in sim.Await(function() return ... end), or in sim.Spawn if the test goes on meanwhile."
end

local function newSim(options: any?): (any, any)
	local sim = SignetTest.Loopback(Shop, options)
	sim.Server.Buy.Handle(function()
		return 7
	end)
	sim.Server.Pair.Handle(function(_, _, qty)
		return qty
	end)
	for _, player in sim.Players do
		sim.As(player).Ask.Handle(function(n)
			return n == 3
		end)
	end
	return sim, sim.Players[1]
end

-- Each case puts its call on the line after function so the test can
-- check the reported location.
local WAITS: { any } = {
	{
		"UnsteppedShop.Buy",
		nil,
		function(sim, alice)
			sim.As(alice).Buy.Invoke("sword")
		end,
	},
	{
		"UnsteppedShop.Buy",
		nil,
		function(sim, alice)
			sim.As(alice).Buy.Try("sword", { Timeout = 1 })
		end,
	},
	{
		"UnsteppedShop.Pair",
		nil,
		function(sim, alice)
			sim.As(alice).Pair.Invoke("sword", 2)
		end,
	},
	{
		"UnsteppedShop.Ask",
		nil,
		function(sim, alice)
			sim.Server.Ask.Invoke(alice, 3)
		end,
	},
	{
		"UnsteppedShop.Stock.Wait",
		nil,
		function(sim, alice)
			sim.As(alice).Stock.Wait()
		end,
	},
	{
		"UnsteppedShop.Pick.Wait",
		nil,
		function(sim)
			sim.Server.Pick.Wait()
		end,
	},
	{
		"Net.Client.WaitReady",
		{ Manual = true },
		function(sim, alice)
			sim.ClientNet(alice).Client.WaitReady()
		end,
	},
	{
		"Net.Server.WaitReady",
		{ Manual = true },
		function(sim, alice)
			sim.ServerNet.Server.WaitReady(alice, 5)
		end,
	},
}

describe("a wait in the test's own thread", function()
	it("raises what to write, on the caller's line, for everything of a sim that waits", function()
		local errors, left = {}, #WAITS
		for i, case in WAITS do
			-- Give each wait its own test thread so the waits overlap.
			task.spawn(function()
				local sim, alice = newSim(case[2])
				local ok, err = pcall(case[3], sim, alice)
				errors[i] = if ok then "returned" else tostring(err)
				sim.Destroy()
				left -= 1
			end)
		end
		local started = os.clock()
		repeat
			task.wait()
		until left == 0 or os.clock() - started > 8
		for i, case in WAITS do
			local line, message = string.match(errors[i] or "it hangs", "UnsteppedWait%.spec.-:(%d+): (.*)$")
			expect(message).toBe(text(case[1]))
			expect(tonumber(line)).toBe(debug.info(case[3], "l") + 1)
		end
	end)

	it("takes the wait back: what would have ended it wakes nobody", function()
		-- Two seconds are real time in Studio, so start every wait before pausing once.
		local tries = {}
		for i, case in WAITS do
			local sim, alice = newSim(case[2])
			local try = { Sim = sim, Alice = alice, Raised = false, Woke = false }
			tries[i] = try
			task.spawn(function()
				try.Raised = not pcall(case[3], sim, alice)
				coroutine.yield()
				try.Woke = true
			end)
		end
		TestHost.Advance(2.2)
		for i, try in tries do
			local sim, alice = try.Sim, try.Alice
			expect(`{WAITS[i][1]}: {try.Raised}`).toBe(`{WAITS[i][1]}: true`)
			sim.Step(12)
			sim.Server.Stock.Fire(alice, 1)
			sim.As(alice).Pick.Fire(1)
			sim.Step(3)
			expect(`{WAITS[i][1]}: {try.Woke}`).toBe(`{WAITS[i][1]}: false`)
			sim.Destroy()
		end
	end)

	it("does not send the request it gave up, and leaves its place to the next", function()
		local sim, alice = newSim()
		local got = {}
		sim.Server.One.Handle(function(_, n)
			table.insert(got, n)
			return n
		end)
		local retry
		task.spawn(function()
			pcall(sim.As(alice).One.Invoke, 1)
			retry = sim.Await(function()
				return sim.As(alice).One.Try(2)
			end)
		end)
		TestHost.Advance(2.2)
		expect(retry).toEqual({ Ok = true, Value = 2 })
		expect(got).toEqual({ 2 })
		sim.Destroy()
	end)

	it("returns what needs no wait", function()
		local sim, alice = newSim()
		sim.Server.Stock.Fire(alice, 9)
		sim.Step()
		expect(sim.As(alice).Stock.Wait()).toBe(9) -- queued before any listener connects
		expect(sim.ClientNet(alice).Client.WaitReady()).toBe(true)
		expect(sim.ServerNet.Server.WaitReady(alice)).toBe(true)
		sim.Destroy()
	end)

	it("sim.Wait there names itself, as it does where nothing can yield", function()
		local sim = newSim()
		expect(function()
			sim.Wait(1)
		end).toThrow(WAIT_THREAD)
		local ok, err
		sim.Spawn(function()
			ok, err = pcall(string.gsub, "a", "a", function()
				sim.Wait(1)
			end)
		end)
		expect(ok).toBe(false)
		expect(err).toContain(WAIT_THREAD)
		sim.Destroy()
	end)

	it("raises in a thread that the sim has answered before", function()
		local sim, alice = newSim({ Players = 2 })
		local errors, answer, woke = {}, nil, false
		task.spawn(function()
			answer = sim.As(alice).Buy.Invoke("sword")
			-- Wait until the Step that answered the first call finishes all its frames.
			task.wait()
			errors[1] = select(2, pcall(sim.As(alice).Buy.Invoke, "bow"))
			errors[2] = select(2, pcall(sim.Wait, 1))
			coroutine.yield()
			woke = true
		end)
		sim.Step(3)
		expect(answer).toBe(7)
		task.wait(0.1)
		TestHost.Advance(1)
		sim.RemovePlayer(sim.Players[2])
		TestHost.Advance(1.2)
		expect(errors[1]).toContain(text("UnsteppedShop.Buy"))
		TestHost.Advance(2.2)
		expect(errors[2]).toContain(WAIT_THREAD)
		sim.Run(1.5)
		expect(woke).toBe(false)
		sim.Destroy()
	end)

	it("raises under Jest's fake timers", function()
		local sim, alice = newSim()
		jest.useFakeTimers()
		local ok, err = pcall(sim.As(alice).Buy.Invoke, "sword")
		jest.useRealTimers()
		expect(ok).toBe(false)
		expect(err).toContain(text("UnsteppedShop.Buy"))
		sim.Destroy()
	end)
end)

describe("the two seconds", function()
	local sim, alice, over
	beforeEach(function()
		sim, alice = newSim()
		over = false
		TestHost.Pause()
		task.spawn(function()
			pcall(sim.As(alice).Stock.Wait)
			over = true
		end)
	end)
	afterEach(function()
		TestHost.Resume()
		sim.Destroy()
	end)

	itLune("are of the engine's time", function()
		TestHost.Advance(1.9)
		expect(over).toBe(false)
		TestHost.Advance(0.2)
		expect(over).toBe(true)
	end)

	itLune("are 30 frames at least, however long each takes", function()
		TestHost.Raw.Clock.Step(28, 5)
		expect(over).toBe(false)
		TestHost.Raw.Clock.Step(4, 5)
		expect(over).toBe(true)
	end)

	itLune("begin anew with each frame of the sim", function()
		for _ = 1, 3 do
			TestHost.Advance(1.9)
			sim.Run(1 / 60)
		end
		expect(over).toBe(false)
		TestHost.Advance(2.1)
		expect(over).toBe(true)
	end)

	itLune("end with the sim", function()
		TestHost.Advance(1)
		sim.Destroy()
		TestHost.Advance(3)
		expect(over).toBe(false)
	end)
end)

describe("works as ever: a wait in the test's own thread", function()
	it("is answered by a thread that steps 1.5 s later", function()
		local sim, alice = newSim()
		task.delay(1.5, function()
			sim.Step(3)
		end)
		expect(sim.As(alice).Buy.Invoke("sword")).toBe(7)
		sim.Destroy()
	end)

	it("sees the event of the very next frame, on a member with a listener too", function()
		local sim, alice = newSim()
		sim.As(alice).Stock.On(function() end)
		sim.Server.Stock.Fire(alice, 5)
		-- The first event is in flight and arrives at the start of the next frame.
		sim.Run(1 / 60)
		task.defer(sim.Step)
		task.delay(1, function()
			-- A late Wait would miss 5 and return 6.
			sim.Server.Stock.Fire(alice, 6)
			sim.Step()
		end)
		expect(sim.As(alice).Stock.Wait()).toBe(5)
		task.wait(1.1)
		sim.Destroy()
	end)

	it("is answered by a Heartbeat listener that steps now and then", function()
		local sim, alice = newSim({ Manual = true })
		local frames = 0
		local connection = game:GetService("RunService").Heartbeat:Connect(function()
			frames += 1
			if frames % 40 == 0 then
				sim.Step(5)
			end
		end)
		expect(sim.ClientNet(alice).Client.WaitReady()).toBe(true)
		expect(sim.As(alice).Buy.Invoke("sword")).toBe(7)
		connection:Disconnect()
		sim.Destroy()
	end)

	it("sees what SignetTest.Emit gives it, with or without a step and a listener", function()
		for _, case in { "alone", "stepped", "listener" } do
			local sim, alice = newSim()
			local Stock = sim.As(alice).Stock
			local heard
			if case == "listener" then
				Stock.On(function(n)
					heard = n
				end)
			end
			task.delay(0.05, function()
				SignetTest.Emit(Stock, 42)
				if case == "stepped" then
					sim.Step()
				end
			end)
			expect(Stock.Wait()).toBe(42)
			task.wait()
			expect(heard).toBe(if case == "listener" then 42 else nil)
			sim.Destroy()
		end
	end)

	it("ends with its CancelToken, though nothing steps", function()
		local sim, alice = newSim()
		local token = Net.CancelToken()
		task.delay(0.05, function()
			token:Cancel()
		end)
		expect(sim.As(alice).Buy.Try("sword", { Cancel = token })).toEqual({ Ok = false, Error = "Cancelled" })
		sim.Destroy()
	end)

	it("ends with the sim: a destroyed sim's call is disconnected", function()
		local sim, alice = newSim()
		task.delay(0.05, sim.Destroy)
		local result = sim.As(alice).Buy.Try("sword")
		expect(result.Ok).toBe(false)
		expect(result.Error).toBe("Disconnected")
	end)

	it("ends with its player: a call to one who leaves is disconnected", function()
		local sim, alice = newSim()
		task.delay(0.05, sim.RemovePlayer, alice)
		local result = sim.Server.Ask.Try(alice, 3)
		expect(result.Ok).toBe(false)
		expect(result.Error).toBe("Disconnected")
		sim.Destroy()
	end)

	it("sees an event that sim.Inject delivers between two frames", function()
		local sim, alice = newSim({ Mode = "Off" })
		local frame
		local stop = sim._ServerRuntime.Transport.Connect("R", function(_, bytes)
			frame = frame or bytes
		end)
		sim.Server.Pick.On(function() end)
		sim.As(alice).Pick.Fire(8)
		sim.Step()
		stop()
		-- A wait that misses the injected frame would receive 9 on the next step.
		sim.As(alice).Pick.Fire(9)
		task.delay(0.05, sim.Inject, alice, "R", frame)
		task.delay(0.1, sim.Step)
		local _, got = sim.Server.Pick.Wait()
		expect(got).toBe(8)
		sim.Destroy()
	end)
end)

describe("works as ever: a wait in a coroutine of the test", function()
	local sim, alice
	beforeEach(function()
		sim, alice = newSim()
	end)
	afterEach(function()
		sim.Destroy()
	end)

	it("is answered by a test that takes 1.5 s to step", function()
		local got, promised
		task.spawn(function()
			got = sim.As(alice).Buy.Invoke("sword")
		end)
		Promise.new(function(resolve)
			resolve(sim.As(alice).Buy.Invoke("bow"))
		end):andThen(function(value)
			promised = value
		end)
		task.wait(1.5)
		sim.Step(3)
		task.wait()
		expect({ got, promised }).toEqual({ 7, 7 })
	end)

	it("is answered on a Manual sim, while another sim steps", function()
		local manual, bob = newSim({ Manual = true })
		local ready
		task.spawn(function()
			ready = manual.ClientNet(bob).Client.WaitReady()
		end)
		for _ = 1, 60 do
			sim.Step()
			task.wait()
		end
		manual.Step(10)
		expect(ready).toBe(true)
		manual.Destroy()
	end)

	it("is not hurried by Jest's fake timers", function()
		local manual, bob = newSim({ Manual = true })
		local ready
		jest.useFakeTimers()
		jest.setEngineFrameTime(16)
		task.spawn(function()
			ready = manual.ClientNet(bob).Client.WaitReady()
		end)
		jest.advanceTimersByTime(5000)
		manual.Step(10)
		jest.useRealTimers()
		expect(ready).toBe(true)
		manual.Destroy()
	end)

	it("keeps its place before a wait that began later", function()
		local order = {}
		task.spawn(function()
			sim.As(alice).Stock.Wait()
			table.insert(order, "A")
		end)
		sim.Spawn(function()
			sim.As(alice).Stock.Wait()
			table.insert(order, "B")
		end)
		sim.Server.Stock.Fire(alice, 1)
		sim.Step(2)
		expect(order).toEqual({ "A", "B" })
	end)

	it("counts as a listener", function()
		task.spawn(function()
			sim.Server.Bait.Wait()
		end)
		expect(function()
			sim.ServerNet.Server.MarkDecoy("UnsteppedShop.Bait")
		end).toThrow("it already has a listener, guard or handler")
	end)

	it("leaves a destroyed sim to say so, when its caller destroyed it", function()
		local other, bob = newSim()
		local token = Net.CancelToken()
		task.spawn(function()
			other.As(bob).Buy.Try("sword", { Cancel = token })
			other.Destroy()
		end)
		token:Cancel()
		expect(function()
			other.Step()
		end).toThrow("SignetTest: sim.Step: this sim was destroyed")
	end)

	it("sends its request, though the test cancels its thread", function()
		local calls, over = 0, false
		sim.Server.One.Handle(function(_, n)
			calls += 1
			return n
		end)
		task.cancel(task.spawn(function()
			sim.As(alice).One.Invoke(1)
		end))
		task.spawn(function()
			pcall(sim.As(alice).Stock.Wait)
			over = true
		end)
		TestHost.Advance(1.5)
		expect(over).toBe(false)
		TestHost.Advance(1.5)
		sim.Step(3)
		expect(calls).toBe(1)
	end)

	it("lasts as long as the test likes in OnReady and Observe, where sim.Wait works after it", function()
		local manual = SignetTest.Loopback(Shop, { Manual = true })
		local bob = manual.Players[1]
		local S, C, heard = manual.Server, manual.As(bob), {}
		S.One.Handle(function(_, n)
			manual.Wait(1)
			return n
		end)
		manual.ClientNet(bob).Client.OnReady(function()
			table.insert(heard, `one {C.One.Invoke(5)}`)
			manual.Wait(0.1)
			table.insert(heard, "woke")
		end)
		manual.ServerNet.Server.OnReady(function(player)
			table.insert(heard, `ask {S.Ask.Invoke(player, 3)}`)
		end)
		C.Gold.Observe(function(v)
			if v == 5 then
				table.insert(heard, `stock {C.Stock.Wait()}`)
			end
		end)
		C.Ask.Handle(function(n)
			manual.Wait(1)
			return n == 3
		end)
		manual.Step(10)
		S.Gold.Set(5)
		manual.Step(3)
		expect(heard).toEqual({})
		TestHost.Advance(2.2)
		S.Stock.Fire(bob, 4)
		manual.Run(1.5)
		table.sort(heard)
		expect(heard).toEqual({ "ask true", "one 5", "stock 4", "woke" })
		manual.Destroy()
	end)

	it("lasts as long as the test likes in the sim's own threads", function()
		local got
		sim.Spawn(function()
			got = sim.As(alice).Buy.Invoke("sword")
		end)
		TestHost.Advance(5)
		sim.Step(3)
		expect(got).toBe(7)
	end)
end)
