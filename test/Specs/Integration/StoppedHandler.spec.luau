--!nonstrict
-- The engine stops a script that runs ten seconds without a pause, and with it every
-- handler due in the same cycle. Raising an error where Signet expects none leaves the
-- same state behind.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Caps = require(Signet.Core.Defaults).Caps
local Kept = require(Signet.Core.Kept)
local Log = require(Signet.Features.Log)
local Gate = require(Signet.Gate.Gate)
local Dispatch = require(Signet.Sched.Dispatch)
local Flush = require(Signet.Sched.Flush)
local Hold = require(Signet.Sched.Hold)
local Stream = require(Signet.Sched.Stream)
local Client = require(Signet.Session.Client)
local Lifecycle = require(Signet.Session.Lifecycle)
local Server = require(Signet.Session.Server)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local MockNet = Harness.MockNet
local t = Net.T

local FPS = 60
local SOON = 10 -- frames
-- The client takes up to three seconds to notice a lost REKEY and ask again.
local JOIN = 5 * FPS
local STOPPED = "stopped by the engine"
local refuse = false -- the predicate raises, as if it hung

local Checked = t.Refine(t.U16, function()
	if refuse then
		error(STOPPED, 0)
	end
	return true
end)
local Bundle = Net.Define("StoppedHandler", {
	Up = Net.ToServer(t.U16),
	CheckedUp = Net.ToServer(Checked),
	Note = Net.ToClient(t.U16),
	CheckedNote = Net.ToClient(Checked),
	Echo = Net.ToClient(t.U16),
	Wave = Net.ToClient(t.U16, { Broadcast = "Always" }),
	Ask = Net.Call(t.U16, t.U16, { Timeout = 1 }),
})

local patched = {}
local function patch(module, name: string, value)
	table.insert(patched, { module, name, module[name] })
	module[name] = value
end

local function restore()
	for i = #patched, 1, -1 do
		local entry = patched[i]
		entry[1][entry[2]] = entry[3]
	end
	table.clear(patched)
	refuse = false
end

local track = Harness.Tracker()
afterEach(function()
	restore()
	track.Cleanup()
end)

local function stop()
	error(STOPPED, 0)
end

local function step(sim, frames: number)
	for _ = 1, frames do
		MockNet.Step(sim._MockNet)
		for _, err in MockNet.TakeErrors(sim._MockNet) do
			if string.find(err, STOPPED, 1, true) == nil then
				error(err, 0)
			end
		end
	end
end

-- Both sides share one Luau state here, so a server's Heartbeat would also look after a
-- client's stopped handler. Each side keeps its own fields of Kept, as in a game.
local function swap(from, to)
	for _, name in { "Fresh", "Left", "Turn", "Open" } do
		from[name], Kept[name] = Kept[name], to[name]
	end
end
local function apart(sim)
	local own, now = {}, {}
	sim._MockNet.Probe = {
		Enter = function(endpoint)
			local before, key = now, endpoint or sim
			now = own[key] or { Turn = 0 }
			own[key] = now
			swap(before, now)
			return before
		end,
		Leave = function(before)
			swap(now, before)
			now = before
		end,
	}
	return sim
end

-- Studio starts every listener through the scheduler. A live game calls them itself.
local function live(options)
	for _, name in { "ServerSeams", "ClientSeams" } do
		local real = MockNet[name]
		patch(MockNet, name, function(...)
			local seams = real(...)
			seams.Host.IsStudio = false
			return seams
		end)
	end
	local sim = apart(track.Loopback(Bundle, options))
	restore()
	return sim
end

-- Stops the sending thread for good: without these it would clean up and go on.
local function stopFlush()
	patch(Hold, "FlushFailed", stop)
	patch(Flush, "Recover", function()
		restore()
		stop()
	end)
end

-- Stops the listener that calls this, and what runs it. An error alone would end only
-- the listener. Without an open handler, the sending thread finishes a stopped frame.
local function hang()
	patch(Dispatch, "Left", stop)
	patch(Log, "Throttled", stop)
	if Kept.Open == nil then
		stopFlush()
	end
	stop()
end

-- Stops the next call of this handler before it reads its frame.
local function stopNext(module, name: string, seen: () -> ())
	patch(module, name, function()
		restore()
		seen()
		stop()
	end)
end

local function collect(face): { number }
	local got = {}
	face.On(function(...)
		table.insert(got, (select(select("#", ...), ...)))
	end)
	return got
end

for _, mode in Harness.Modes do
	describe(`a stopped receive handler ({mode})`, function()
		it("still lets a player join when its frame held CONFIRM, without a strike", function()
			local sim = apart(track.Loopback(Bundle, { Mode = mode, Manual = true }))
			local alice = sim.Players[1]
			local client, ups, states = Harness.Client(sim, alice), collect(sim.Server.Up), {}
			stopNext(Gate, "OnR", function()
				table.insert(states, Harness.Session(sim, alice).State)
			end)
			for i = 1, JOIN do
				if client.Client.State == "Ready" then
					sim.As(alice).Up.Fire(i)
				end
				step(sim, 1)
			end
			expect(states).toEqual({ "Await" })
			expect(Harness.Ready(sim, alice)).toBe(true)
			expect(sim.Violations(alice)).toEqual({})
			step(sim, SOON)
			expect(ups[#ups]).toBe(JOIN)
		end)

		it("still lets the client get ready when its frame held REKEY", function()
			local sim = apart(track.Loopback(Bundle, { Mode = mode, Manual = true }))
			local alice = sim.Players[1]
			local client, states = Harness.Client(sim, alice), {}
			local notes, waves = collect(sim.As(alice).Note), collect(sim.As(alice).Wave)
			stopNext(Client, "OnR", function()
				table.insert(states, client.Client.State)
			end)
			step(sim, JOIN)
			expect(states).toEqual({ "Keyed" })
			expect(Harness.Ready(sim, alice)).toBe(true)
			sim.Server.Note.Fire(alice, 7)
			sim.Server.Wave.FireAll(8)
			step(sim, SOON)
			expect({ notes[#notes], waves[#waves] }).toEqual({ 7, 8 })
			expect(sim.Violations(alice)).toEqual({})
		end)

		for _, side in { "server", "client" } do
			it(`drops the events of a frame the {side} was still reading`, function()
				local sim = apart(track.Loopback(Bundle, { Mode = mode }))
				local alice = sim.Players[1]
				local up = side == "server"
				local heard = if up then sim.Server else sim.As(alice)
				local plain, checked = collect(if up then heard.Up else heard.Note), {}
				local member = if up then heard.CheckedUp else heard.CheckedNote
				member.On(function(...)
					table.insert(checked, (select(if up then 2 else 1, ...)) or "nil")
				end)
				local function send(a, b)
					if up then
						sim.As(alice).Up.Fire(a)
						sim.As(alice).CheckedUp.Fire(b)
					else
						sim.Server.Note.Fire(alice, a)
						sim.Server.CheckedNote.Fire(alice, b)
					end
					step(sim, SOON)
				end
				sim.Run(1)
				local module = if up then Gate else Client
				local read, frames = module.OnR, 0
				patch(module, "OnR", function(...)
					-- Reading cleans up after a failure, so stop that as well.
					patch(Dispatch, "Rollback", stop)
					refuse = true
					pcall(read, ...)
					restore()
					frames += 1
					stop()
				end)
				send(1, 2)
				send(3, 4)
				expect({ frames, plain, checked }).toEqual({ 1, { 3 }, { 4 } })
			end)
		end
	end)

	describe(`a listener stopped together with its handler ({mode})`, function()
		for _, case in { { 1, "directly" }, { 2, "on a runner" } } do
			local listeners, how = case[1], case[2]
			it(`leaves later events to every listener, called {how}`, function()
				local sim = live({ Mode = mode })
				local alice = sim.Players[1]
				local waves, echoes = collect(sim.As(alice).Wave), collect(sim.As(alice).Echo)
				sim.Run(1)
				for _, side in { "Server", "Client" } do
					local hangs, got, direct = false, {}, false
					local face = if side == "Server" then sim.Server.Up else sim.As(alice).Note
					for i = 1, listeners do
						face.On(function(...)
							table.insert(got, `{i}:{select(select("#", ...), ...)}`)
							if hangs and i == listeners then
								direct = Kept.Left ~= nil
								if side == "Server" then
									sim.Server.Echo.Fire(alice, 100)
								end
								hang()
							end
						end)
					end
					for v = 1, 3 do -- a stop in the second event
						hangs = v == 2
						if side == "Server" then
							sim.As(alice).Up.Fire(v)
						else
							sim.Server.Note.Fire(alice, v)
						end
						step(sim, SOON)
						restore()
						-- Replies wait for the end of the frame. A stop must not hold
						-- up what the listener sent, nor what the server sends later.
						if hangs and side == "Server" then
							expect(echoes[#echoes]).toBe(100)
						end
						sim.Server.Echo.Fire(alice, v)
						step(sim, SOON)
						expect(echoes[#echoes]).toBe(v)
						sim.Server.Wave.FireAll(v)
						step(sim, SOON)
						expect(waves[#waves]).toBe(v)
					end
					expect(direct).toBe(listeners == 1)
					expect(got).toEqual(
						if listeners == 1 then { "1:1", "1:2", "1:3" } else { "1:1", "2:1", "1:2", "2:2", "1:3", "2:3" }
					)
				end
			end)

			it(`leaves the rest of its frame to them though no other frame follows, called {how}`, function()
				local sim = live({ Mode = mode })
				local alice = sim.Players[1]
				sim.Run(1)
				for _, side in { "Server", "Client" } do
					local got = {}
					local face = if side == "Server" then sim.Server.Up else sim.As(alice).Note
					for i = 1, listeners do
						face.On(function(...)
							local v = select(select("#", ...), ...)
							table.insert(got, `{i}:{v}`)
							if v < 3 and i == listeners then
								hang()
							end
						end)
					end
					for v = 1, 3 do
						if side == "Server" then
							sim.As(alice).Up.Fire(v)
						else
							sim.Server.Note.Fire(alice, v)
						end
					end
					for _ = 1, 3 * FPS do
						step(sim, 1)
						restore()
					end
					expect(got).toEqual(
						if listeners == 1 then { "1:1", "1:2", "1:3" } else { "1:1", "2:1", "1:2", "2:2", "1:3", "2:3" }
					)
				end
			end)
		end
	end)

	describe(`a listener that steps the simulation for two seconds ({mode})`, function()
		for _, how in { "directly", "on a runner", "by SignetTest.Emit" } do
			it(`is not taken for a stopped one, called {how}`, function()
				local sim = live({ Mode = mode })
				local alice = sim.Players[1]
				local listeners = if how == "directly" then 1 else 2
				sim.Run(1)
				for _, side in { "Server", "Client" } do
					local got, want = {}, {}
					local face = if side == "Server" then sim.Server.Up else sim.As(alice).Note
					for i = 1, listeners do
						face.On(function(...)
							local v = select(select("#", ...), ...)
							table.insert(got, `{i}:{v} begins`)
							if v == 1 and i == 1 then
								step(sim, 2 * FPS)
							end
							table.insert(got, `{i}:{v} ends`)
						end)
					end
					for v = 1, if how == "by SignetTest.Emit" then 1 else 2 do
						if how ~= "by SignetTest.Emit" then
							if side == "Server" then
								sim.As(alice).Up.Fire(v)
							else
								sim.Server.Note.Fire(alice, v)
							end
						elseif side == "Server" then
							Harness.SignetTest.Emit(face, alice, v)
						else
							Harness.SignetTest.Emit(face, v)
						end
						for i = 1, listeners do
							table.insert(want, `{i}:{v} begins`)
							table.insert(want, `{i}:{v} ends`)
						end
					end
					step(sim, SOON)
					expect(got).toEqual(want)
				end
			end)
		end
	end)

	describe(`a call handler stopped with its frame ({mode})`, function()
		it("gives its slot back, so later calls take the short way again", function()
			local sim = live({ Mode = mode })
			local alice = sim.Players[1]
			local rt, ps = Harness.Server(sim), Harness.PlayerState(sim, alice)
			local hangs, short, answers = false, {}, {}
			sim.Server.Ask.Handle(function(_, v)
				table.insert(short, next(ps.RpcIn) == nil) -- no record of the call
				if hangs then
					-- Rpc.Plain is stopped at the first call after its handler.
					local states = rt.PlayerStates
					rt.PlayerStates = setmetatable({}, {
						__index = function()
							rt.PlayerStates = states
							stop()
						end,
					})
					hang()
				end
				return v + 1
			end)
			sim.Run(1)
			for i = 1, 4 do
				hangs = i == 3
				sim.Spawn(function()
					answers[i] = sim.As(alice).Ask.Try(i).Value or "none"
				end)
				step(sim, SOON)
				restore()
				expect(ps.RpcInFlight).toBe(0)
			end
			step(sim, 2 * FPS)
			expect({ short, answers }).toEqual({ { false, true, true, true }, { 2, 3, "none", 5 } })
		end)
	end)

	describe(`a stopped sending thread ({mode})`, function()
		it("starts again in the next frame of a quiet game", function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local ups, notes = collect(sim.Server.Up), collect(sim.As(alice).Note)
			sim.Run(3)
			for i = 1, 2 do
				for _, rt in { Harness.Server(sim), Harness.Client(sim, alice) } do
					coroutine.close(rt.Sched.Thread)
				end
				step(sim, 1)
				sim.As(alice).Up.Fire(i)
				sim.Server.Note.Fire(alice, i)
				step(sim, SOON)
			end
			expect({ ups, notes }).toEqual({ { 1, 2 }, { 1, 2 } })
		end)

		it("still sends to the players it had not reached yet, and rests afterwards", function()
			local sim = apart(track.Loopback(Bundle, { Mode = mode, Players = 3 }))
			local got = {}
			for i, player in sim.Players do
				got[i] = collect(sim.As(player).Note)
			end
			sim.Run(3)
			local transport = Harness.Server(sim).Transport
			patch(transport, "FireClient", function()
				stopFlush()
				stop()
			end)
			for i, player in sim.Players do
				sim.Server.Note.Fire(player, i)
			end
			step(sim, 1)
			restore()
			step(sim, SOON)
			expect({ got[2], got[3] }).toEqual({ { 2 }, { 3 } })
			step(sim, 2 * FPS)
			expect(Harness.Server(sim).Sched.Air[Stream.Air.RESTING]).toBe(true)
		end)

		it("sends a player who just got ready each broadcast once", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Manual = true })
			local alice = sim.Players[1]
			local waves, stops = collect(sim.As(alice).Wave), 0
			stopNext(Server, "OnDrained", function()
				stops += 1
				stopFlush()
			end)
			for i = 1, JOIN do
				sim.Server.Wave.FireAll(i)
				step(sim, 1)
				if stops == 1 then
					restore()
				end
			end
			step(sim, SOON)
			local want = {}
			for i = 1, JOIN do
				want[i] = i
			end
			expect({ stops, waves }).toEqual({ 1, want })
		end)
	end)

	describe(`a player whose leaving was stopped ({mode})`, function()
		it("is cleaned up within a minute, and nobody else", function()
			local sim = track.Loopback(Bundle, { Mode = mode, Players = 2 })
			local alice, bob = sim.Players[1], sim.Players[2]
			local rt, ups = Harness.Server(sim), collect(sim.Server.Up)
			local kept = rt.Sessions[alice]
			sim.Run(1)
			patch(Lifecycle, "PlayerRemoving", stop)
			MockNet.RemovePlayer(sim._MockNet, bob)
			restore()
			step(sim, 1)
			expect(rt.Sessions[bob]).never.toBeNil()
			step(sim, (Caps.PresenceSeconds + 1) * FPS)
			expect({ rt.Sessions[bob], rt.PlayerStates[bob] }).toEqual({})
			expect(Harness.Leaks(rt, bob)).toEqual({})
			expect(rt.Sessions[alice]).toBe(kept)
			sim.As(alice).Up.Fire(5)
			step(sim, SOON)
			expect(ups).toEqual({ 5 })
		end)
	end)
end
