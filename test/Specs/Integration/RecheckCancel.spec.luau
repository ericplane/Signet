--!nonstrict
-- Cancelling a queued or held call must leave its neighbours intact and release its
-- reservation only once, even if a callback already settled it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local Stream = require(ReplicatedStorage.Packages.Signet.Sched.Stream)
local track = Harness.Tracker()
local hook
local function convert(v)
	if hook then
		hook()
	end
	return v
end
local function identity(v)
	return v
end
local byte = t.Wrap(t.U8, convert, identity)
local Base = Net.Define("RecheckBase", {
	Up = Net.ToServer(byte),
	Read = Net.Call(t.U8, t.U8),
	Ask = Net.CallClient(byte, t.U8),
})
local Late = Net.Define("RecheckLate", {
	Read = Net.Call(t.U8, t.U8),
	Ask = Net.CallClient(t.U8, t.U8),
	Upload = Net.Call(t.Wrap(t.Buffer(9000), convert, identity), t.U8, { RateLimit = "Upload" }),
	Download = Net.CallClient(t.Wrap(t.Buffer(33000), convert, identity), t.U8),
})
local late = Harness.Internal.BundleRecord(Late)
local Admin = Net.Define("RecheckAdmin", {
	Ask = Net.CallClient(byte, t.U8),
}, { Audience = "Granted" })

afterEach(function()
	hook = nil
	track.Cleanup()
end)

for _, mode in Harness.Modes do
	for _, side in { "Client", "Server" } do
		for _, manual in { true, false } do
			it(`keeps both neighbors on {side} cancellation (startup {manual}) in {mode}`, function()
				local sim = track.Loopback(Base, { Mode = mode, Manual = manual })
				local p = sim.Players[1]
				local client = side == "Client"
				local rt = if client then Harness.Client(sim, p) else Harness.Server(sim)
				local other = if client then Harness.Server(sim) else Harness.Client(sim, p)
				local face = if client then sim.As(p) else sim.Server
				local receiver = if client then sim.Server else sim.As(p)
				if not manual then
					Harness.Internal.Runtime.Register(rt, late)
					face = Harness.Internal.Faces.Build(rt, late, side)
					sim.Step(3)
				end
				local token, seen, results = Net.CancelToken(), {}, {}
				for i = 1, 3 do
					local options = if i == 2 then { Cancel = token } else {}
					sim.Spawn(function()
						results[i] = if client then face.Read.Try(i, options) else face.Ask.Try(p, i, options)
					end)
				end
				local queue
				if client then
					queue = if manual then rt.Client.Startup else rt.Client.Hold
				elseif manual then
					queue = rt.Sessions[p].Rel
				else
					local _, q = next(rt.PlayerStates[p].Holds)
					queue = q.Records
				end
				local before = Stream.Pending(queue)
				token:Cancel()
				expect(results[2].Error).toBe("Cancelled")
				local after = Stream.Pending(queue)
				if not manual and not client then
					expect(rt.PlayerStates[p].HoldBytes).toBe(after)
				end
				if not manual then
					Harness.Internal.Runtime.Register(other, late)
					receiver = Harness.Internal.Faces.Build(other, late, if client then "Server" else "Client")
				end
				if client then
					receiver.Read.Handle(function(_, v)
						table.insert(seen, v)
						return v
					end)
				else
					receiver.Ask.Handle(function(v)
						table.insert(seen, v)
						return v
					end)
				end
				sim.Step(30)
				expect(seen).toEqual({ 1, 3 })
				expect(results[1].Value).toBe(1)
				expect(results[3].Value).toBe(3)
				expect(after < before).toBe(true)
			end)
		end

		for _, how in { "during", "after", "full" } do
			it(`honors {side} cancellation on a held call ({how}) in {mode}`, function()
				local sim = track.Loopback(Base, { Mode = mode })
				local p = sim.Players[1]
				local client = side == "Client"
				local rt = if client then Harness.Client(sim, p) else Harness.Server(sim)
				Harness.Internal.Runtime.Register(rt, late)
				local face = Harness.Internal.Faces.Build(rt, late, side)
				sim.Step(3)
				local function invoke(token)
					if client then
						return face.Upload.Try(buffer.create(9000), { Cancel = token })
					end
					return face.Download.Try(p, buffer.create(33000), { Cancel = token })
				end
				local first, second
				local token = Net.CancelToken()
				if how == "during" then
					hook = function()
						token:Cancel()
					end
				end
				sim.Spawn(function()
					first = invoke(token)
				end)
				hook = nil
				if how ~= "full" then
					token:Cancel()
					expect(first.Error).toBe("Cancelled")
					sim.Run(2)
				end
				local other = Net.CancelToken()
				if how == "full" then
					hook = function()
						other:Cancel()
					end
				end
				sim.Spawn(function()
					second = invoke(other)
				end)
				hook = nil
				other:Cancel()
				token:Cancel()
				expect(second.Error).toBe("Cancelled")
			end)
		end
	end

	it("keeps the first result when revoked then cancelled in " .. mode, function()
		local sim = track.Loopback(Admin, { Mode = mode, Defines = { Base, Admin } })
		local p = sim.Players[1]
		sim.ServerNet.Server.Grant(p, "RecheckAdmin")
		sim.Step(5)
		local token, result, seen = Net.CancelToken(), nil, 0
		sim.As(p).Ask.Handle(function(v)
			seen += 1
			return v
		end)
		hook = function()
			sim.ServerNet.Server.Revoke(p, "RecheckAdmin")
			token:Cancel()
		end
		sim.Spawn(function()
			result = sim.Server.Ask.Try(p, 1, { Cancel = token })
		end)
		hook = nil
		sim.Step(6)
		expect({ result.Error, seen }).toEqual({ "Rejected", 0 })
	end)

	it("keeps the encoder diagnostic and releases a revoked reservation once in " .. mode, function()
		local sim = track.Loopback(Admin, { Mode = mode, Defines = { Base, Admin } })
		local p = sim.Players[1]
		sim.ServerNet.Server.Grant(p, "RecheckAdmin")
		sim.Step(5)
		hook = function()
			sim.ServerNet.Server.Revoke(p, "RecheckAdmin")
			error("recheck converter error")
		end
		local ok, why
		sim.Spawn(function()
			ok, why = pcall(sim.Server.Ask.Try, p, 1)
		end)
		hook = nil
		expect(ok).toBe(false)
		expect(tostring(why)).toContain("recheck converter error")
		local session = Harness.Server(sim).Sessions[p]
		expect(session._RpcCount).toBe(0)
		expect(next(session._Held) == nil).toBe(true)
	end)

	it("does not register a settled call on the token after a departure in " .. mode, function()
		local sim = track.Loopback(Base, { Mode = mode })
		local p = sim.Players[1]
		local token, result = Net.CancelToken(), nil
		hook = function()
			sim.RemovePlayer(p)
		end
		sim.Spawn(function()
			result = sim.Server.Ask.Try(p, 1, { Cancel = token })
		end)
		hook = nil
		expect(result.Error).toBe("Disconnected")
		expect(next(token._Calls) == nil).toBe(true)
	end)

	it("releases a caller closed after cancelling inside its converter in " .. mode, function()
		local sim = track.Loopback(Base, { Mode = mode })
		local p = sim.Players[1]
		local token = Net.CancelToken()
		hook = function()
			token:Cancel()
			coroutine.yield()
		end
		local thread = coroutine.create(function()
			sim.Server.Ask.Try(p, 1, { Cancel = token, Timeout = 0.1 })
		end)
		assert(coroutine.resume(thread))
		assert(coroutine.status(thread) == "suspended", "expected a suspended call")
		assert(coroutine.close(thread), "expected a suspended call")
		hook = nil
		sim.Run(7)
		local session = Harness.Server(sim).Sessions[p]
		expect(session._RpcCount).toBe(0)
		expect(next(session.RpcOut) == nil).toBe(true)
	end)

	it("preserves nested sends around a cancelled nested request in " .. mode, function()
		local sim = track.Loopback(Base, { Mode = mode })
		local c = sim.As(sim.Players[1])
		local token, result, seen = Net.CancelToken(), nil, {}
		sim.Server.Read.Handle(function(_, v)
			table.insert(seen, v)
			return v
		end)
		sim.Server.Up.On(function(_, v)
			table.insert(seen, v)
		end)
		hook = function()
			hook = nil
			c.Up.Fire(1)
			sim.Spawn(function()
				result = c.Read.Try(2, { Cancel = token })
			end)
			token:Cancel()
			c.Up.Fire(3)
		end
		c.Up.Fire(4)
		sim.Step(5)
		expect(result.Error).toBe("Cancelled")
		expect(seen).toEqual({ 1, 3, 4 })
	end)
end
