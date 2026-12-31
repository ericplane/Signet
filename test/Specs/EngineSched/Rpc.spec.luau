--!nonstrict
-- Check how calls wait for replies, time out and release their ids, including duplicate
-- requests that share a handler.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local Rpc = Fakes.Sched.Rpc
local Dispatch = Fakes.Sched.Dispatch
local Stream = Fakes.Sched.Stream
local Bucket = Fakes.Modules.Bucket
local Const = Fakes.Const
local RESULT = Const.InvokeResult
local RPC = Const.Rpc

Fakes.Hooks(JestGlobals)

local function reader(bytes)
	return {
		Buf = bytes,
		Limit = buffer.len(bytes),
		Refs = {},
		RefCount = 0,
		RefCursor = 0,
		Direction = "S2C",
		Skip = false,
		HeapUsed = 0,
		GenericLeft = 262144,
		ServerTime = 0,
		MaxRewind = 1,
		FailStatus = 0,
		TicketN = 0,
		Tickets = {},
		TicketScopes = {},
	}
end

-- Run Invoke in its own coroutine. The returned function gives nil until the call
-- settles, then its results.
local function invoke(rt, ms, player, options, ...)
	local results
	local args = table.pack(...)
	local co = coroutine.create(function()
		results = table.pack(Rpc.Invoke(rt, ms, player, options, table.unpack(args, 1, args.n)))
	end)
	local ok, err = coroutine.resume(co)
	assert(ok, err)
	return function()
		return results
	end
end

local function clientCall(opts)
	opts = opts or {}
	local rt = Fakes.Runtime("Client", { Studio = opts.Studio })
	local cs = Fakes.ClientSession(rt, { Salt = 2 })
	local ms = Fakes.Member(rt, {
		Name = "Buy",
		Kind = "Call",
		GlobalC2S = 130,
		InFlight = opts.InFlight,
		Timeout = opts.Timeout or 2,
		Idempotent = opts.Idempotent,
		Response = opts.Response,
	})
	return rt, cs, ms
end

local function lastCorr(cs)
	local s = cs.Rel
	local start = Stream.Start(s, s.Count)
	local _, c = Fakes.ReadVar(s.Buf, start)
	return (Fakes.ReadVar(s.Buf, c))
end

describe("outbound calls", function()
	it("appends [fnWireId][varint corr][args], yields, and settles on the matching reply", function()
		local rt, cs, ms = clientCall()
		local done = invoke(rt, ms, nil, nil, 21)
		expect(done()).toBeNil()
		expect(cs.Rel.Count).toBe(1)
		local wire = Fakes.SaltEncode(cs.IdsC2S, 130)
		expect((Fakes.ReadVar(cs.Rel.Buf, 0))).toBe(wire)
		local corr = lastCorr(cs)
		local body = buffer.fromstring("\42")
		local status = Rpc.OnResponse(rt, cs, corr, RPC.Ok, reader(body), 0, 1, 0)
		-- A staged reply must wait for dispatch to resume the caller in wire order.
		expect(done()).toBeNil()
		Dispatch.Run(rt)
		expect(status).toBe(Const.Status.Ok)
		local results = done()
		expect(results[1]).toBe(RESULT.Ok)
		expect(results[2]).toBe(42)
		expect(cs.RpcOut[corr]).toBeNil()
		expect(ms.Stats.Rpc.Ok).toBe(1)
	end)

	it(
		"a reply rolled back with its frame (a later structural error) leaves the call open for its real reply",
		function()
			local rt, cs, ms = clientCall()
			local done = invoke(rt, ms, nil, nil, 21)
			local corr = lastCorr(cs)
			local mark = Dispatch.Mark(rt)
			Rpc.OnResponse(rt, cs, corr, RPC.Ok, reader(buffer.fromstring("\7")), 0, 1, 0)
			Dispatch.Rollback(rt, mark)
			Dispatch.Run(rt)
			expect(done()).toBeNil()
			local rejected = rt.Stats.Security.RpcRejected
			Rpc.OnResponse(rt, cs, corr, RPC.Ok, reader(buffer.fromstring("\42")), 0, 1, 0)
			Dispatch.Run(rt)
			expect(rt.Stats.Security.RpcRejected).toBe(rejected)
			expect(done()[2]).toBe(42)
		end
	)

	it("never reuses a correlation id still in flight", function()
		local rt, cs, ms = clientCall()
		invoke(rt, ms, nil, nil, 1)
		local first = lastCorr(cs)
		invoke(rt, ms, nil, nil, 2)
		expect(lastCorr(cs)).never.toBe(first)
	end)

	it("hands out one-byte ids and reuses an answered id at once", function()
		local rt, cs, ms = clientCall()
		local done = invoke(rt, ms, nil, nil, 1)
		local first = lastCorr(cs)
		expect(first).toBe(1)
		expect(cs.Rel.Ends[1]).toBe(4) -- two-byte id 130, correlation id 1 and one U8
		Rpc.OnResponse(rt, cs, first, RPC.Ok, reader(buffer.fromstring("\1")), 0, 1, 0)
		Dispatch.Run(rt)
		expect(done()[1]).toBe(RESULT.Ok)
		invoke(rt, ms, nil, nil, 1)
		expect(lastCorr(cs)).toBe(first)
	end)

	it("holds an unanswered id until a reply proves its callee let go; an empty pool spills to two-byte ids", function()
		local rt, cs, ms = clientCall({ Timeout = 2 })
		local seen, n = {}, 0
		for _ = 1, 127 do
			local token = Rpc.NewCancelToken()
			invoke(rt, ms, nil, { Cancel = token }, 1)
			local corr = lastCorr(cs)
			if seen[corr] == nil then
				n += 1
			end
			seen[corr] = true
			Stream.Clear(cs.Rel) -- request sent before cancellation
			token:Cancel()
		end
		expect(n).toBe(127)
		invoke(rt, ms, nil, nil, 1)
		expect(lastCorr(cs)).toBe(128)
		-- A late reply proves the callee has finished with the id, so the caller may
		-- reuse it.
		Rpc.OnResponse(rt, cs, 5, RPC.Busy, reader(buffer.create(0)), 0, 0, 0)
		invoke(rt, ms, nil, nil, 1)
		expect(lastCorr(cs)).toBe(5)
		-- A stalled callee can read the request and start its deadline arbitrarily
		-- late. No timer can safely free the other ids.
		Fakes.Advance(rt, 3600)
		invoke(rt, ms, nil, nil, 1)
		expect(lastCorr(cs)).toBe(129)
		Rpc.OnResponse(rt, cs, 9, RPC.Ok, reader(buffer.fromstring("")), 0, 1, 0)
		invoke(rt, ms, nil, nil, 1)
		expect(lastCorr(cs)).toBe(9)
	end)

	it("times out at timeout + clamp(2 x rtt + 2 / FlushHz + 0.1, 0.25, 5) and sends RPC_CANCEL", function()
		local rt, cs, ms = clientCall({ Timeout = 2 })
		local done = invoke(rt, ms, nil, nil, 1)
		local corr = lastCorr(cs)
		local pending = cs.RpcOut[corr]
		-- At a round trip of 0.05 seconds, 0.1 + 1/30 + 0.1 gives about 0.2333 seconds.
		-- The 0.25-second minimum makes the deadline 2.25 seconds away.
		expect(math.abs(pending.Deadline - (rt.Clock.Now() + 2.25)) < 1e-9).toBe(true)
		Stream.Clear(cs.Rel) -- request sent before timeout
		Rpc.Sweep(rt, rt.Clock.Now() + 2.2)
		expect(done()).toBeNil()
		Rpc.Sweep(rt, rt.Clock.Now() + 2.3)
		expect(done()[2]).toBe("Timeout")
		local cancels = Fakes.Records(buffer.fromstring(buffer.readstring(cs.Ctrl.Buf, 0, cs.Ctrl.N)), {})
		expect(cancels[1].Type).toBe(Const.Ctrl.RpcCancel)
		expect(cancels[1].Corr).toBe(corr)
		expect(rt.Stats.Security.RpcTimeouts).toBe(1)
		-- Skip the late reply but consume its refs. Count it without a strike.
		local late = reader(buffer.fromstring("\1"))
		late.RefCount = 1
		expect(Rpc.OnResponse(rt, cs, corr, RPC.Ok, late, 0, 1, 1)).toBe(Const.Status.Ok)
		expect(late.RefCursor).toBe(1)
		expect(rt.Stats.Security.RpcRejected).toBe(1)
	end)

	it("caps the allowance at 5 s whatever the ping", function()
		local rt = Fakes.Runtime("Client", { Ping = 30 })
		local cs = Fakes.ClientSession(rt)
		local ms = Fakes.Member(rt, { Kind = "Call", GlobalC2S = 130, Timeout = 1 })
		invoke(rt, ms, nil, nil, 1)
		local pending = cs.RpcOut[lastCorr(cs)]
		expect(pending.Deadline).toBe(rt.Clock.Now() + 6)
	end)

	it("a CancelToken settles Cancelled and never frees the server's slot early", function()
		local rt, cs, ms = clientCall()
		local token = Rpc.NewCancelToken()
		local done = invoke(rt, ms, nil, { Cancel = token }, 1)
		Stream.Clear(cs.Rel) -- request sent before cancellation
		token:Cancel()
		expect(token.Cancelled).toBe(true)
		expect(done()[1]).toBe(RESULT.Failed)
		expect(done()[2]).toBe("Cancelled")
		expect(cs.Ctrl.Count).toBe(1)
		-- A token cancelled before Invoke must fail without a send.
		local before = cs.Rel.Count
		local again = invoke(rt, ms, nil, { Cancel = token }, 1)
		expect(again()[2]).toBe("Cancelled")
		expect(cs.Rel.Count).toBe(before)
		expect(ms.Stats.Rpc.Err).toBe(2)
	end)

	it("refuses locally as Busy over the per-call InFlight cap", function()
		local rt, cs, ms = clientCall({ InFlight = 1 })
		invoke(rt, ms, nil, nil, 1)
		local second = invoke(rt, ms, nil, nil, 2)
		expect(second()[2]).toBe("Busy")
		expect(cs.Rel.Count).toBe(1)
	end)

	it("maps reply statuses to CallError and carries the Studio detail", function()
		local rt, cs, ms = clientCall()
		local cases = {
			{ RPC.Busy, "Busy" },
			{ RPC.NoHandler, "NoHandler" },
			{ RPC.Rate, "RateLimited" },
			{ RPC.Rejected, "Rejected" },
			{ RPC.Closing, "Disconnected" },
		}
		for _, case in cases do
			local done = invoke(rt, ms, nil, nil, 1)
			Rpc.OnResponse(rt, cs, lastCorr(cs), case[1], reader(buffer.create(0)), 0, 0, 0)
			Dispatch.Run(rt)
			expect(done()[2]).toBe(case[2])
		end
		local done = invoke(rt, ms, nil, nil, 1)
		local text = buffer.fromstring("handler blew up")
		Rpc.OnResponse(rt, cs, lastCorr(cs), RPC.Error, reader(text), 0, buffer.len(text), 0)
		Dispatch.Run(rt)
		expect(done()[2]).toBe("HandlerError")
		expect(done()[3]).toBe("handler blew up")
	end)

	it("a reply whose length or refs disagree with the call's codec fails its call at once", function()
		local rt, cs, ms = clientCall()
		local done = invoke(rt, ms, nil, nil, 1)
		expect(Rpc.OnResponse(rt, cs, lastCorr(cs), RPC.Ok, reader(buffer.fromstring("\1\2")), 0, 2, 0)).toBe(
			Const.Status.Malformed
		)
		expect(done()).toBeNil()
		Fakes.RunDeferred(rt)
		expect(done()[2]).toBe("BadResponse")
		done = invoke(rt, ms, nil, nil, 1)
		local refs = reader(buffer.fromstring("\1"))
		refs.RefCount = 1
		expect(Rpc.OnResponse(rt, cs, lastCorr(cs), RPC.Ok, refs, 0, 1, 1)).toBe(Const.Status.Malformed)
		Fakes.RunDeferred(rt)
		expect(done()[2]).toBe("BadResponse")
		-- Truncating a value breaks the whole frame.
		done = invoke(rt, ms, nil, nil, 1)
		expect(Rpc.OnResponse(rt, cs, lastCorr(cs), RPC.Ok, reader(buffer.create(0)), 0, 0, 0)).toBe(
			Const.Status.Truncated
		)
		Fakes.RunDeferred(rt)
		expect(done()[2]).toBe("BadResponse")
	end)

	it("returns programming errors for misuse", function()
		local rt, _, ms = clientCall()
		local results
		local _ = string.gsub("x", "x", function()
			results = table.pack(Rpc.Invoke(rt, ms, nil, nil, 1))
		end)
		expect(results[1]).toBe(RESULT.Programming)
		expect(results[2]).toBe("Signet: " .. ms.FullName .. ".Invoke yields; call it from a task or script thread")
		local idem = Fakes.Member(rt, { Kind = "Call", GlobalC2S = 131, Idempotent = true })
		local done = invoke(rt, idem, nil, nil, 1)
		expect(done()[1]).toBe(RESULT.Programming)
		expect(string.find(done()[2], "InvokeOptions.Key", 1, true) ~= nil).toBe(true)
		done = invoke(rt, ms, nil, { Key = "k" }, 1)
		expect(done()[1]).toBe(RESULT.Programming)
		done = invoke(rt, ms, nil, nil, 300)
		expect(done()[1]).toBe(RESULT.Programming)
		expect(done()[2]).toBe("Signet: " .. ms.FullName .. ".Invoke: data: expected integer 0..255 (t.U8), got 300")
	end)

	it("names the wrong field of InvokeOptions, and sends nothing", function()
		local rt, cs, ms = clientCall()
		local function expectError(target, options, text)
			local results = invoke(rt, target, nil, options, 1)()
			expect({ results[1], results[2] }).toEqual({
				RESULT.Programming,
				"Signet: " .. target.FullName .. ".Invoke" .. text,
			})
		end
		expectError(ms, 5, ": InvokeOptions must be a table, got number")
		for _, bad in { 0, -1, 60.5, math.huge, 0 / 0, "2" } do
			expectError(
				ms,
				{ Timeout = bad },
				": InvokeOptions.Timeout must be a number in (0, 60], got " .. tostring(bad)
			)
		end
		expectError(ms, { Cancel = {} }, ": InvokeOptions.Cancel must come from Net.CancelToken()")
		expectError(ms, { Key = 5 }, ": InvokeOptions.Key must be a string, got number")
		local idem = Fakes.Member(rt, { Kind = "Call", GlobalC2S = 131, Idempotent = true })
		for _, bad in { "", string.rep("k", 65), "\255" } do
			expectError(idem, { Key = bad }, ": Idempotent calls need InvokeOptions.Key (1-64 bytes of valid UTF-8)")
		end
		ms.Record.Request.C2S = nil
		expectError(ms, nil, ": this call cannot be invoked from the client")
		expect(cs.Rel.Count).toBe(0)
		expect(next(cs.RpcOut)).toBeNil()
		expect(invoke(rt, idem, nil, { Key = string.rep("k", 64), Timeout = 60 }, 1)()).toBeNil()
		expect(cs.Rel.Count).toBe(1)
	end)

	it("fails at once as Disconnected when the session was refused or is gone", function()
		local rt, cs, ms = clientCall()
		cs.State = "Rejected"
		local results = invoke(rt, ms, nil, nil, 1)()
		expect(results[1]).toBe(RESULT.Failed)
		expect(results[2]).toBe("Disconnected")
		rt.Client = nil
		expect(invoke(rt, ms, nil, nil, 1)()[2]).toBe("Disconnected")
		expect(ms.Stats.Rpc.Disconnected).toBe(2)
		expect(cs.Rel.Count).toBe(0)
	end)

	it("a call the event mirror refuses gives its own token back", function()
		local rt, cs, ms = clientCall()
		ms.Record.Options.RateLimit = { PerSecond = 1, Burst = 2 }
		ms.Record.Options.Cost = 3
		cs.Mirror = { Events = Bucket.New(1, 4, rt.Clock.Now(), 1) }
		expect(invoke(rt, ms, nil, nil, 1)()).toBeNil()
		for _ = 1, 3 do
			expect(invoke(rt, ms, nil, nil, 1)()[2]).toBe("RateLimited")
		end
		cs.Mirror = nil
		expect(invoke(rt, ms, nil, nil, 1)()).toBeNil()
		expect(invoke(rt, ms, nil, nil, 1)()[2]).toBe("RateLimited")
		expect(cs.Rel.Count).toBe(2)
		expect(ms.Stats.Rpc.Err).toBe(4)
	end)

	it("a held call the queue has no room for fails Busy and keeps no slot", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player)
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150 })
		Fakes.Set("PlayerState.Charge", function()
			return false
		end)
		expect(invoke(rt, ms, player, nil, 1)()[2]).toBe("Busy")
		expect(next(session.RpcOut)).toBeNil()
		expect(session._RpcCount).toBe(0)
		expect(ms.Stats.Rpc.Busy).toBe(1)
		Fakes.Reset()
		expect(invoke(rt, ms, player, nil, 1)()).toBeNil()
		expect(session._RpcCount).toBe(1)
	end)

	it("waits the timeout and the least allowance when the ping cannot be read", function()
		for _, ping in
			{
				function()
					error("no ping")
				end,
				function()
					return 0 / 0
				end,
			}
		do
			local rt, cs, ms = clientCall()
			rt.Host.Ping = ping
			local start = rt.Clock.Now()
			invoke(rt, ms, nil, nil, 1)
			local _, pending = next(cs.RpcOut)
			expect(pending.Deadline - start).toBeCloseTo(2.25, 6)
		end
	end)

	it("queues a call before the handshake and ends a held server call NoHandler after min(timeout, 5 s)", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player)
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150, Timeout = 10 })
		-- Without acknowledgement the request must wait in the hold queue.
		local done = invoke(rt, ms, player, nil, 1)
		expect(done()).toBeNil()
		local _, pending = next(session.RpcOut)
		expect(pending.Queued).toBe(true)
		expect(pending.Corr).toBe(128)
		Rpc.Sweep(rt, rt.Clock.Now() + 4.9)
		expect(done()).toBeNil()
		Rpc.Sweep(rt, rt.Clock.Now() + 5.1)
		expect(done()[2]).toBe("NoHandler")
	end)

	it("a CallClient ends Disconnected when the session is closed, Busy above 32 open ones of any function", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player)
		local open = {}
		for i = 1, 33 do
			local ms = Fakes.Member(rt, { Name = `Ask{i}`, Kind = "CallClient", GlobalS2C = 150 + i })
			open[i] = invoke(rt, ms, player, nil, 1)
		end
		expect(open[32]()).toBeNil()
		expect(open[33]()[2]).toBe("Busy")
		session.State, session._RpcCount = "Closed", 0
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150 })
		expect(invoke(rt, ms, player, nil, 1)()[2]).toBe("Disconnected")
	end)

	it("a call queued for a joining player ends Rejected when their client has another schema", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player, { DrainComplete = false })
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150 })
		local done = invoke(rt, ms, player, nil, 1)
		session.NotRequired[ms.Define] = true
		Fakes.Sched.Hold.ServerDrain(rt, session, 1000, 1000)
		expect(done()[2]).toBe("Rejected")
	end)

	it("a revoked define's calls fail Rejected: pending ones at once, new ones without sending", function()
		local rt, cs, ms = clientCall()
		local other = Fakes.Member(rt, { Name = "Other", Kind = "Call", GlobalC2S = 131 })
		local a = invoke(rt, ms, nil, nil, 1)
		local b = invoke(rt, other, nil, nil, 1)
		local sent = cs.Rel.Count
		ms.Define._Revoked = true
		Rpc.Revoked(rt, ms.Define, nil)
		expect(a()[1]).toBe(Const.InvokeResult.Failed)
		expect(a()[2]).toBe("Rejected")
		expect(a()[3]).toBe(Fakes.Sched.Fanout.NotGranted(ms, "Invoke"))
		expect(b()).toBeNil()
		local c = invoke(rt, ms, nil, nil, 2)
		expect(c()[2]).toBe("Rejected")
		expect(cs.Rel.Count).toBe(sent)
		local srt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(srt, player)
		local ask = Fakes.Member(srt, { Name = "Ask", Kind = "CallClient", GlobalS2C = 150 })
		Fakes.Ack(session, ask.Define)
		local d = invoke(srt, ask, player, nil, 1)
		Rpc.Revoked(srt, ask.Define, player)
		expect(d()[2]).toBe("Rejected")
		expect(d()[3]).toBe(
			`Signet: {ask.FullName}.Invoke: {ask.Define.Record.Name} was revoked from this player (Net.Server.Revoke); the call was abandoned.`
		)
	end)

	it("a call whose define is revoked while its argument is converted is never sent", function()
		local rt, cs, ms = clientCall()
		local codec = table.clone(ms.Record.Request.C2S)
		ms.Record.Request.C2S = codec
		local encode = codec.Encode
		codec.Encode = function(...)
			ms.Define._Revoked = true
			Rpc.Revoked(rt, ms.Define, nil)
			return encode(...)
		end
		expect(invoke(rt, ms, nil, nil, 1)()[2]).toBe("Rejected")
		expect({ cs.Rel.Count - cs.Rel.Head + 1, cs.Ctrl.Count, next(cs.RpcOut) }).toEqual({ 0, 0, nil })
	end)

	it("takes 32 open calls a player, and none for a player who has no session and gets none", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player)
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150, InFlight = 64 })
		Fakes.Ack(session, ms.Define)
		for _ = 1, 32 do
			expect(invoke(rt, ms, player, nil, 1)()).toBeNil()
		end
		expect(invoke(rt, ms, player, nil, 1)()[2]).toBe("Busy")
		expect({ session.Rel.Count, ms.Stats.Rpc }).toEqual({ 32, { Busy = 1 } })
		rt.Sessions[player] = nil
		Fakes.Set("Server.Ensure", function()
			return nil
		end)
		expect(invoke(rt, ms, player, nil, 1)()[2]).toBe("Disconnected")
		expect(ms.Stats.Rpc.Disconnected).toBe(1)
	end)

	it("AppendRawCall writes a forged request with a real correlation id that a reply settles", function()
		local rt, cs, ms = clientCall()
		local body = buffer.create(1)
		buffer.writeu8(body, 0, 0xFF) -- arbitrary bytes with validation off
		local pending = Rpc.AppendRawCall(rt, ms, body, 1, nil, nil)
		expect(pending.Corr).toBe(lastCorr(cs))
		expect(cs.RpcOut[pending.Corr]).toBe(pending)
		local a = invoke(rt, ms, nil, nil, 1)
		-- A real call must avoid the id already reserved by the raw call.
		expect(lastCorr(cs)).never.toBe(pending.Corr)
		expect(cs._RpcCount).toBe(2)
		Rpc.OnResponse(rt, cs, pending.Corr, RPC.Rejected, reader(buffer.create(0)), 0, 0, 0)
		Dispatch.Run(rt)
		expect({ pending.Settled, cs._RpcCount, cs._RpcPer[ms] }).toEqual({ true, 1, 1 })
		expect(ms.Stats.Sent).toBe(2)
		expect(function()
			Rpc.AppendRawCall(rt, ms, body, 1, nil, "key")
		end).toThrow("is not Idempotent: it takes no key")
		local event = Fakes.Member(rt, { Name = "Ev", Kind = "ToServer", GlobalC2S = 132 })
		expect(function()
			Rpc.AppendRawCall(rt, event, body, 1, nil, nil)
		end).toThrow("is a ToServer, not a client-to-server Call")
		expect(a()).toBeNil()
	end)

	it("settles pending calls Disconnected on PlayerRemoving and re-key", function()
		local rt = Fakes.Runtime("Server")
		local player = Fakes.Player()
		local session = Fakes.Session(rt, player)
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150 })
		Fakes.Ack(session, ms.Define)
		local a = invoke(rt, ms, player, nil, 1)
		expect(table.find(rt.Sched.Active, session)).never.toBeNil()
		expect(rt.Sched.Hot).toBe(true)
		expect(rt.Sched.Dirty).toBe(false)
		Rpc.Rekeyed(rt, player)
		expect(a()[2]).toBe("Disconnected")
		local b = invoke(rt, ms, player, nil, 1)
		Rpc.PlayerRemoving(rt, player)
		expect(b()[2]).toBe("Disconnected")
	end)
end)

describe("inbound calls (server)", function()
	local function serverCall(opts)
		opts = opts or {}
		local rt = Fakes.Runtime("Server", { Studio = opts.Studio })
		local player = Fakes.Player()
		local session, ps = Fakes.Session(rt, player, { Salt = 3 })
		local ms = Fakes.Member(rt, {
			Name = "Buy",
			Kind = "Call",
			GlobalC2S = 140,
			InFlight = opts.InFlight,
			Timeout = opts.Timeout or 10,
			Idempotent = opts.Idempotent,
			CancelOnTimeout = opts.CancelOnTimeout,
		})
		Fakes.Ack(session, ms.Define)
		return rt, player, session, ps, ms
	end

	local function call(rt, ms, player, corr, arg, key, verdict)
		local s, at = Dispatch.StageCall(rt, ms, player, corr, 1, key, verdict or 0)
		s[at] = arg
		Dispatch.Run(rt)
	end

	local function replies(session)
		local out = {}
		for _, stream in { session.Ctrl, session.Rel } do
			if stream ~= nil and stream.N > 0 then
				for _, rec in Fakes.Records(buffer.fromstring(buffer.readstring(stream.Buf, 0, stream.N)), {}) do
					table.insert(out, rec)
				end
			end
		end
		return out
	end

	it("runs the handler and replies RPC_RES in the reliable FIFO, matched by the corr alone", function()
		local rt, player, session, ps, ms = serverCall()
		local seen
		Rpc.Handle(rt, ms, function(p, request, context)
			seen = { p, request, context.Cancelled, context.Deadline }
			return request * 2
		end)
		call(rt, ms, player, 9, 7)
		expect(seen[1]).toBe(player)
		expect(seen[2]).toBe(7)
		expect(seen[3]).toBe(false)
		local r = replies(session)
		expect(r[1].Type).toBe(Const.Ctrl.RpcRes)
		expect(r[1].Corr).toBe(9)
		expect(r[1].RefCount).toBeNil()
		expect(r[1].Status).toBe(RPC.Ok)
		expect(r[1].Body).toBe("\14")
		expect(table.find(rt.Sched.Active, session)).never.toBeNil()
		expect(rt.Sched.Dirty).toBe(false)
		expect(ps.RpcInFlight).toBe(0)
		expect(Rpc.Handle(rt, ms, function() end)).toBe(
			"Signet: "
				.. ms.FullName
				.. ".Handle: a handler is already registered (exactly one Handle per call per runtime)"
		)
	end)

	it("a finished call's reused record replies in the session's current generation", function()
		local rt, player, session, _, ms = serverCall()
		local records = {}
		Rpc.Handle(rt, ms, function(_p, x)
			table.insert(records, (select(2, next(rt.PlayerStates[player].RpcIn))))
			return x
		end)
		call(rt, ms, player, 9, 1)
		-- A new Hello changes generation while the free list still holds an older
		-- record.
		session.Generation += 1
		call(rt, ms, player, 10, 2)
		expect(records[2]).toBe(records[1])
		local r = replies(session)
		expect(#r).toBe(2)
		expect(r[2].Corr).toBe(10)
		expect(r[2].Status).toBe(RPC.Ok)
	end)

	it("checks a duplicate in-flight corr first: low strike, no reply", function()
		local rt, player, session, _, ms = serverCall()
		local held
		Rpc.Handle(rt, ms, function(_p, x)
			held = coroutine.running()
			coroutine.yield()
			return x
		end)
		call(rt, ms, player, 5, 1)
		call(rt, ms, player, 5, 2)
		expect(session.Rel.Count).toBe(0)
		local strikes = Fakes.Called("Violations.Strike")
		expect(strikes[1][3]).toBe("RpcDuplicate")
		coroutine.resume(held)
		expect(#replies(session)).toBe(1)
	end)

	it("answers RATE for a refused token, then goes silent after 256 refusals without a quiet gap", function()
		local rt, player, session, _, ms = serverCall()
		Rpc.Handle(rt, ms, function(_p, x)
			return x
		end)
		for i = 1, 260 do
			call(rt, ms, player, i, 1, nil, RPC.Rate)
		end
		local r = replies(session)
		expect(#r).toBe(256)
		expect(r[1].Status).toBe(RPC.Rate)
		Fakes.Advance(rt, 11)
		call(rt, ms, player, 1000, 1, nil, RPC.Rate)
		expect(#replies(session)).toBe(257)
	end)

	it("answers BUSY above BacklogSoft before Guards and the handler run", function()
		local rt, player, session, _, ms = serverCall()
		local guarded, handled = false, false
		Dispatch.Guard(rt, ms, function()
			guarded = true
			return true
		end)
		Rpc.Handle(rt, ms, function()
			handled = true
		end)
		session.BacklogBytes = 300000
		call(rt, ms, player, 1, 1)
		expect(replies(session)[1].Status).toBe(RPC.Busy)
		expect(guarded).toBe(false)
		expect(handled).toBe(false)
		expect(ms.Stats._Reasons.Backpressure).toBe(1)
	end)

	it("answers REJECTED when a Guard returns false", function()
		local rt, player, session, _, ms = serverCall()
		Dispatch.Guard(rt, ms, function()
			return false
		end)
		Rpc.Handle(rt, ms, function() end)
		call(rt, ms, player, 1, 1)
		expect(replies(session)[1].Status).toBe(RPC.Rejected)
		expect(ms.Stats.Rpc).toEqual({ Rejected = 1 })
	end)

	it("a client answers a call of the server older than its Timeout Busy", function()
		local rt = Fakes.Runtime("Client")
		local cs = Fakes.ClientSession(rt, { Salt = 2 })
		local ms = Fakes.Member(rt, { Kind = "CallClient", GlobalS2C = 150, Timeout = 2 })
		local ran = false
		Rpc.Handle(rt, ms, function()
			ran = true
		end)
		Rpc.OnRequest(rt, ms, nil, 7, nil, 0, { 1 }, 1, 1, nil, rt.Clock.Now() - 3)
		expect(ran).toBe(false)
		local reply = replies(cs)[1]
		expect({ reply.Corr, reply.Status }).toEqual({ 7, RPC.Busy })
		expect(ms.Stats.Rpc).toEqual({ Busy = 1 })
	end)

	it("answers BUSY over the per-function InFlight cap", function()
		local rt, player, session, _, ms = serverCall({ InFlight = 1 })
		Rpc.Handle(rt, ms, function()
			coroutine.yield()
		end)
		call(rt, ms, player, 1, 1)
		call(rt, ms, player, 2, 1)
		local r = replies(session)
		expect(#r).toBe(1)
		expect(r[1].Corr).toBe(2)
		expect(r[1].Status).toBe(RPC.Busy)
		expect(rt.Stats.Security.RpcBusy).toBe(1)
	end)

	it("answers BUSY over the player's total, counted over every function", function()
		local rt, player, session, ps, ms = serverCall({ InFlight = 64 })
		local other = Fakes.Member(rt, { Kind = "Call", GlobalC2S = 141, Define = ms.Define, InFlight = 64 })
		for _, member in { ms, other } do
			Rpc.Handle(rt, member, function()
				coroutine.yield()
			end)
		end
		local total = rt.Config.Server.Limits.RpcInFlightTotal
		for corr = 1, total + 1 do
			call(rt, if corr % 2 == 0 then ms else other, player, corr, 1)
		end
		local r = replies(session)
		expect(#r).toBe(1)
		expect({ r[1].Corr, r[1].Status }).toEqual({ total + 1, RPC.Busy })
		expect(ps.RpcInFlight).toBe(total)
	end)

	it("waits for a late Handle, and ends NO_HANDLER after min(timeout, 5 s)", function()
		local rt, player, session, ps, ms = serverCall()
		call(rt, ms, player, 1, 4)
		expect(ps.RpcInFlight).toBe(1)
		Rpc.Handle(rt, ms, function(_p, x)
			return x + 1
		end)
		local r = replies(session)
		expect(r[1].Status).toBe(RPC.Ok)
		expect(r[1].Body).toBe("\5")
		local other = Fakes.Member(rt, { Kind = "Call", GlobalC2S = 141, Define = ms.Define, Timeout = 3 })
		call(rt, other, player, 2, 1)
		Rpc.Sweep(rt, rt.Clock.Now() + 2.9)
		expect(#replies(session)).toBe(1)
		Rpc.Sweep(rt, rt.Clock.Now() + 3.1)
		expect(replies(session)[2].Status).toBe(RPC.NoHandler)
		expect(ps.RpcInFlight).toBe(0)
	end)

	it("a call nobody handles for five seconds ends before its own longer Timeout and gives its slot back", function()
		local rt, player, session, ps, ms = serverCall()
		call(rt, ms, player, 1, 4)
		Rpc.Sweep(rt, rt.Clock.Now() + 4.9)
		expect({ ps.RpcInFlight, ps.RpcPerMember[ms], #replies(session) }).toEqual({ 1, 1, 0 })
		Rpc.Sweep(rt, rt.Clock.Now() + 5.1)
		expect({ ps.RpcInFlight, ps.RpcPerMember[ms] or 0, next(ps.RpcIn) == nil }).toEqual({ 0, 0, true })
		expect(replies(session)[1].Status).toBe(RPC.NoHandler)
	end)

	it("ends a waiting call at its arrival deadline once: one slot freed, and a late Handle never runs it", function()
		local rt, player, session, ps, ms = serverCall()
		Rpc.Handle(rt, ms, function()
			coroutine.yield()
		end)
		call(rt, ms, player, 1, 1)
		local other = Fakes.Member(rt, { Kind = "Call", GlobalC2S = 141, Define = ms.Define, Timeout = 3 })
		local now = rt.Clock.Now()
		-- Simulate a one-second wait in the backlog.
		local s, at = Dispatch.StageCall(rt, other, player, 2, 1, nil, 0, now - 1)
		s[at] = 1
		Dispatch.Run(rt)
		expect(ps.RpcInFlight).toBe(2)
		Rpc.Sweep(rt, now + 2.1)
		expect(ps.RpcInFlight).toBe(1)
		expect(replies(session)[1].Status).toBe(RPC.NoHandler)
		local ran = false
		Rpc.Handle(rt, other, function()
			ran = true
		end)
		Rpc.Sweep(rt, now + 3.1)
		expect(ran).toBe(false)
		expect(ps.RpcInFlight).toBe(1)
		expect(#replies(session)).toBe(1)
	end)

	it("replies ERROR without text live, with the message in Studio, and logs HANDLER_ERROR", function()
		local rt, player, session, _, ms = serverCall()
		Rpc.Handle(rt, ms, function()
			error("bad thing")
		end)
		call(rt, ms, player, 1, 1)
		local r = replies(session)
		expect(r[1].Status).toBe(RPC.Error)
		expect(r[1].Len).toBe(0)
		expect(Fakes.Called("Log.Throttled")[1][3]).toBe("HANDLER_ERROR")
		local rt2, player2, session2, _, ms2 = serverCall({ Studio = true })
		Rpc.Handle(rt2, ms2, function()
			error("bad thing", 0)
		end)
		call(rt2, ms2, player2, 1, 1)
		expect(replies(session2)[1].Body).toBe("bad thing")
	end)

	it("a handler that throws a value of the return type answers ERROR, once", function()
		local rt, player, session, _, ms = serverCall()
		Rpc.Handle(rt, ms, function()
			error(5, 0)
		end)
		call(rt, ms, player, 1, 1)
		local r = replies(session)
		expect({ #r, r[1].Status, r[1].Len }).toEqual({ 1, RPC.Error, 0 })
	end)

	it("the watchdog frees the slot at the deadline, drops the late reply and counts the zombie", function()
		local rt, player, session, ps, ms = serverCall({ Timeout = 1 })
		local held, context
		Rpc.Handle(rt, ms, function(_p, x, ctx)
			context = ctx
			held = coroutine.running()
			coroutine.yield()
			return x
		end)
		call(rt, ms, player, 1, 1)
		expect({ ps.RpcInFlight, ps.RpcPerMember[ms] }).toEqual({ 1, 1 })
		Rpc.Sweep(rt, rt.Clock.Now() + 1.01)
		expect(ps.RpcInFlight).toBe(0)
		expect(ps.RpcPerMember[ms]).toBeNil()
		expect(ps.Zombies).toBe(1)
		expect(context.Cancelled).toBe(true)
		coroutine.resume(held)
		expect(ps.Zombies).toBe(0)
		expect(#replies(session)).toBe(0)
		-- At the cap of 16 suspended handlers, new calls must get Busy.
		ps.Zombies = 16
		call(rt, ms, player, 2, 1)
		expect(replies(session)[1].Status).toBe(RPC.Busy)
	end)

	it("a handler past its deadline may return after its player has left", function()
		local rt, player, session, ps, ms = serverCall({ Timeout = 1 })
		local held
		Rpc.Handle(rt, ms, function(_p, x)
			held = coroutine.running()
			coroutine.yield()
			return x
		end)
		call(rt, ms, player, 1, 1)
		Rpc.Sweep(rt, rt.Clock.Now() + 1.01)
		expect(ps.Zombies).toBe(1)
		rt.PlayerStates[player] = nil
		expect((coroutine.resume(held))).toBe(true)
		expect(#replies(session)).toBe(0)
	end)

	it("RPC_CANCEL sets CallContext.Cancelled but keeps the slot", function()
		local rt, player, session, ps, ms = serverCall()
		local context
		Rpc.Handle(rt, ms, function(_p, _x, ctx)
			context = ctx
			coroutine.yield()
		end)
		call(rt, ms, player, 3, 1)
		Rpc.OnCancel(rt, session, 3)
		expect(context.Cancelled).toBe(true)
		expect(ps.RpcInFlight).toBe(1)
	end)

	it("idempotent: parks duplicates while running, answers all, then replays the stored reply", function()
		local rt, player, session, ps, ms = serverCall({ Idempotent = true })
		local runs, held = 0, nil
		Rpc.Handle(rt, ms, function(_p, x)
			runs += 1
			held = coroutine.running()
			coroutine.yield()
			return x * 3
		end)
		call(rt, ms, player, 1, 5, "order-1")
		call(rt, ms, player, 2, 5, "order-1")
		expect(ps.RpcInFlight).toBe(2) -- parked duplicate occupies one slot
		coroutine.resume(held)
		local r = replies(session)
		expect(#r).toBe(2)
		expect(r[1].Body).toBe("\15")
		expect(r[2].Body).toBe("\15")
		expect(ps.RpcInFlight).toBe(0)
		call(rt, ms, player, 3, 9, "order-1")
		expect(runs).toBe(1)
		r = replies(session)
		expect(r[3].Corr).toBe(3)
		expect(r[3].Body).toBe("\15")
	end)

	it("idempotent: a duplicate waits past the member's InFlight, up to the player's total", function()
		local rt, player, session, ps, ms = serverCall({ Idempotent = true, InFlight = 1 })
		local runs, held = 0, nil
		Rpc.Handle(rt, ms, function(_p, x)
			runs += 1
			held = coroutine.running()
			coroutine.yield()
			return x * 3
		end)
		local total = rt.Config.Server.Limits.RpcInFlightTotal
		for corr = 1, total + 1 do
			call(rt, ms, player, corr, 5, "order-1")
		end
		expect(ps.RpcInFlight).toBe(total)
		local r = replies(session)
		expect(#r).toBe(1)
		expect({ r[1].Corr, r[1].Status }).toEqual({ total + 1, RPC.Busy })
		coroutine.resume(held)
		r = replies(session)
		expect(#r).toBe(total + 1)
		for i = 2, total + 1 do
			expect(r[i].Body).toBe("\15")
		end
		expect(runs).toBe(1)
		expect(ps.RpcInFlight).toBe(0)
		expect(ps.RpcPerMember[ms]).toBeNil()
	end)

	it("idempotent: a waiting duplicate takes and frees no slot of the member's other calls", function()
		local rt, player, session, ps, ms = serverCall({ Idempotent = true, InFlight = 2, Timeout = 1 })
		local held = {}
		Rpc.Handle(rt, ms, function(_p, x)
			table.insert(held, coroutine.running())
			coroutine.yield()
			return x
		end)
		call(rt, ms, player, 1, 5, "order-1")
		call(rt, ms, player, 2, 5, "order-1")
		call(rt, ms, player, 3, 6, "order-2")
		expect({ #held, #replies(session) }).toEqual({ 2, 0 })
		expect({ ps.RpcPerMember[ms], ps.RpcInFlight }).toEqual({ 2, 3 })
		coroutine.resume(held[1]) -- answers calls 1 and 2 together
		expect(#replies(session)).toBe(2)
		expect({ ps.RpcPerMember[ms], ps.RpcInFlight }).toEqual({ 1, 1 })
		-- Let the duplicate time out while the original handler still has time left.
		local now = rt.Clock.Now()
		call(rt, ms, player, 4, 6, "order-2")
		ps.RpcIn[3].Deadline = now + 9
		Rpc.Sweep(rt, now + 1.01)
		expect(ps.RpcIn[4]).toBeNil()
		expect({ ps.RpcPerMember[ms], ps.RpcInFlight }).toEqual({ 1, 1 })
	end)

	it("idempotent: another key is refused while the only InFlight slot is taken", function()
		local rt, player, session, _, ms = serverCall({ Idempotent = true, InFlight = 1 })
		Rpc.Handle(rt, ms, function()
			coroutine.yield()
		end)
		call(rt, ms, player, 1, 5, "order-1")
		call(rt, ms, player, 2, 5, "order-2")
		local r = replies(session)
		expect(#r).toBe(1)
		expect({ r[1].Corr, r[1].Status }).toEqual({ 2, RPC.Busy })
	end)

	it("idempotent: a parked duplicate is released at its Timeout and never answered later", function()
		local rt, player, session, ps, ms = serverCall({ Idempotent = true, Timeout = 1 })
		local held = {}
		Rpc.Handle(rt, ms, function(_p, x)
			table.insert(held, coroutine.running())
			coroutine.yield()
			return x
		end)
		call(rt, ms, player, 1, 5, "order-1")
		call(rt, ms, player, 2, 5, "order-1")
		expect(ps.RpcInFlight).toBe(2)
		Rpc.Sweep(rt, rt.Clock.Now() + 1.01)
		expect(ps.RpcInFlight).toBe(0)
		-- Once the duplicate times out, the caller can reuse correlation id 2.
		expect(ps.RpcIn[2]).toBeNil()
		call(rt, ms, player, 2, 6, "order-2")
		expect(#Fakes.Called("Violations.Strike")).toBe(0)
		coroutine.resume(held[1])
		local r = replies(session)
		expect(#r).toBe(0)
		expect(ps.RpcIn[2]).never.toBeNil()
	end)

	it(
		"idempotent: a handler error answers the call and each waiting duplicate once, with the text in Studio",
		function()
			local rt, player, session, ps, ms = serverCall({ Idempotent = true, Studio = true })
			local held
			Rpc.Handle(rt, ms, function()
				held = coroutine.running()
				coroutine.yield()
				error("sold out", 0)
			end)
			for corr = 1, 3 do
				call(rt, ms, player, corr, 5, "order-1")
			end
			coroutine.resume(held)
			local got = {}
			for i, r in replies(session) do
				got[i] = { r.Corr, r.Status, r.Body }
			end
			expect(got).toEqual({
				{ 1, RPC.Error, "sold out" },
				{ 2, RPC.Error, "sold out" },
				{ 3, RPC.Error, "sold out" },
			})
			expect(ps.RpcInFlight).toBe(0)
		end
	)

	it("idempotent: a handler error deletes the record so the key can be retried", function()
		local rt, player, _, ps, ms = serverCall({ Idempotent = true })
		local fail = true
		local runs = 0
		Rpc.Handle(rt, ms, function(_p, x)
			runs += 1
			if fail then
				error("nope")
			end
			return x
		end)
		call(rt, ms, player, 1, 1, "k")
		expect(ps.IdemCount).toBe(0)
		fail = false
		call(rt, ms, player, 2, 1, "k")
		expect(runs).toBe(2)
		expect(ps.IdemCount).toBe(1)
	end)
end)

describe("CallFailure and CancelToken", function()
	it("builds a frozen CallFailure with a prefixed __tostring", function()
		local failure = Rpc.Failure("Timeout", "Shop.Buy", nil)
		expect(failure.Error).toBe("Timeout")
		expect(failure.Call).toBe("Shop.Buy")
		expect(tostring(failure)).toBe("Signet: Shop.Buy failed: Timeout")
		expect(table.isfrozen(failure)).toBe(true)
		expect(Rpc.IsFailure(failure)).toBe(true)
		expect(Rpc.IsFailure({ Error = "Timeout", Call = "x" })).toBe(false)
		expect(Rpc.IsFailure("Signet: Shop.Buy failed: Busy")).toBe(true)
		expect(Rpc.IsFailure("Busy")).toBe(false)
	end)

	it("tokens cancel once", function()
		local token = Rpc.NewCancelToken()
		expect(token.Cancelled).toBe(false)
		token:Cancel()
		token:Cancel()
		expect(token.Cancelled).toBe(true)
		expect(Rpc.IsToken(token)).toBe(true)
	end)
end)
