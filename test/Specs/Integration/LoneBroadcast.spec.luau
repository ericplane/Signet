--!nonstrict
-- A single broadcast can use Stream.Lone and FlushServer.Lone. These checks cover what
-- forces a regular flush and when FlushServer.settled must recheck an idle server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Armed = require(Signet.Sched.Armed)
local Fanout = require(Signet.Sched.Fanout)
local Hold = require(Signet.Sched.Hold)
local Hook = require(Signet.Debug.Hook)
local Flush = require(Signet.Sched.Flush)
local Wake = require(Signet.Sched.Wake)
local AIR = require(Signet.Sched.Stream).Air
local GATE = 2 -- gate slot in a member's Air array

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local afterEach = JestGlobals.afterEach
local t = Net.T

local inEncode: (() -> ())? = nil
local always = { Broadcast = "Always" }
local Bundle = Net.Define("LoneSpec", {
	A = Net.ToClient(t.U16, always),
	B = Net.ToClient(t.U16, always),
	Blob = Net.ToClient(t.Buffer(32768), always),
	Spot = Net.ToClient(t.AnyInstance, always),
	Loose = Net.ToClient(t.Unknown(64), always),
	Low = Net.ToClient(t.U16, { Broadcast = "Always", Priority = "Low" }),
	Wrapped = Net.ToClient(
		t.Wrap(t.U16, function(v)
			local f = inEncode
			inEncode = nil
			if f ~= nil then
				f()
			end
			return v
		end, function(v)
			return v
		end),
		always
	),
	Shout = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
	Note = Net.ToClient(t.U8),
}, { Audience = "Everyone" })

local sims = {}
afterEach(function()
	inEncode = nil
	for _, sim in sims do
		sim.Destroy()
	end
	table.clear(sims)
end)

-- Wait past the first 30 seconds so all join timers have expired.
local function world(options: any?): any
	local o = options or {}
	local sim = SignetTest.Loopback(Bundle, {
		Players = o.Players or 1,
		Seed = 11,
		Mode = o.Mode,
		Config = { Profile = o.Profile, Server = o.Server },
	})
	table.insert(sims, sim)
	for _ = 1, 60 * 32 do
		MockNet.Step(sim._MockNet)
	end
	local rt = sim._ServerRuntime
	local w =
		{ Sim = sim, Runtime = rt, S = rt.Sched, Air = rt.Sched.Air, Frames = {}, Heard = {}, Server = sim.Server }
	local transport = rt.Transport
	local real = transport.FireAllClients
	transport.FireAllClients = function(lane, frame, ...)
		table.insert(w.Frames, lane .. buffer.len(frame))
		return real(lane, frame, ...)
	end
	for _, name in { "A", "B", "Wrapped", "Note", "Low", "Blob" } do
		sim.As(sim.Players[1])[name].On(function(v)
			table.insert(w.Heard, name .. (if type(v) == "buffer" then buffer.len(v) else v))
		end)
	end
	function w.Step(n: number?)
		for _ = 1, n or 1 do
			MockNet.Step(sim._MockNet)
		end
		expect(MockNet.TakeErrors(sim._MockNet)).toEqual({})
	end
	-- A normal send arms the member. A frame on its own then seals with the current
	-- epoch's keys.
	function w.Arm(name: string, value: any)
		sim.Server[name].FireAll(value)
		w.Step(3)
		table.clear(w.Heard)
		table.clear(w.Frames)
	end
	function w.Waits(): boolean
		return w.Air[AIR.LONE] ~= false
	end
	return w
end

describe("a lone broadcast", function()
	-- A writer can send what it sees. Compare with the same sends flushed by hand,
	-- which never arm the event.
	local function written(manual: boolean, blobs: boolean, sizes: { number })
		local send
		local byte = t.Custom({
			Id = "LoneByte",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, at, v)
				send(at, buffer.len(b))
				buffer.writeu8(b, at, v)
				return 1
			end,
			Read = function(b, at)
				return buffer.readu8(b, at), 1
			end,
		})
		local bundle = Net.Define("LoneWriter", {
			Pair = Net.ToClient(t.Struct({ text = t.String(100), mark = t.Optional(byte) }), always),
			Blob = Net.ToClient(t.Buffer(512), always),
			Note = Net.ToClient(t.U16, always),
		}, { Audience = "Everyone" })
		local sim = SignetTest.Loopback(bundle, { Mode = "Off" })
		table.insert(sims, sim)
		local f, c, heard = sim.Server, sim.As(sim.Players[1]), {}
		c.Note.On(function(v)
			table.insert(heard, v)
		end)
		c.Pair.On(function(v)
			table.insert(heard, v.mark)
		end)
		send = function(at, cap)
			f.Note.FireAll(if blobs then cap else at)
		end
		local function step()
			if manual then
				sim.ServerNet.Flush()
			end
			sim.Step(3)
		end
		sim.Step(97)
		for _, size in sizes do
			if blobs then
				f.Blob.FireAll(buffer.create(size))
			else
				f.Pair.FireAll({ text = string.rep("x", size) })
			end
			step()
		end
		f.Pair.FireAll({ text = "", mark = 42 })
		step()
		expect(#heard).toBe(2)
		return heard
	end

	it("gives a custom writer the ordinary offset after a record of another length", function()
		for _, sizes in { { 0 }, { 0, 70 }, { 70, 0 } } do
			expect(written(false, false, sizes)).toEqual(written(true, false, sizes))
		end
	end)

	it("grows the buffer at the same size before a later custom writer", function()
		for size = 249, 254 do
			expect(written(false, true, { 7, size })).toEqual(written(true, true, { 7, size }))
		end
	end)

	it("carries an id of two bytes", function()
		local events = {}
		for i = 1, 140 do
			events["E" .. i] = Net.ToClient(t.U16, always)
		end
		local sim = SignetTest.Loopback(Net.Define("LoneMany", events, { Audience = "Everyone" }))
		table.insert(sims, sim)
		sim.Step(97)
		local rt, name = sim._ServerRuntime, nil
		for _, ms in rt.Members do
			if (ms.GlobalS2C or 0) >= 0x80 then
				name = string.match(ms.FullName, "E%d+$")
			end
		end
		local heard = {}
		sim.As(sim.Players[1])[name].On(function(v)
			table.insert(heard, v)
		end)
		for v = 1, 3 do
			sim.Server[name].FireAll(v)
			expect(rt.Sched.Air[AIR.LONE] ~= false).toBe(v > 1)
			sim.Step(3)
		end
		expect(heard).toEqual({ 1, 2, 3 })
	end)

	it("counts the bytes that an ordinary one does", function()
		local w = world()
		w.Arm("A", 1)
		local stats = w.Runtime.Members[Net._Internal.BundleRecord(Bundle).ByPath.A].Stats
		for _, lone in { true, false } do
			local sent, bytes = stats.Sent, stats.BytesOut
			w.Server.A.FireAll(2)
			expect(w.Waits()).toBe(lone)
			w.Step(3)
			expect({ stats.Sent - sent, stats.BytesOut - bytes }).toEqual({ 1, 3 })
			Armed.Bump(w.Runtime)
		end
	end)

	it("releases the buffer when sealed or put back in the stream", function()
		local w = world()
		w.Arm("Blob", buffer.create(7))
		for _, second in { false, true } do
			w.Server.Blob.FireAll(buffer.create(14400))
			expect(w.Waits()).toBe(true)
			if second then
				w.Server.B.FireAll(1)
			end
			w.Step(3)
			expect(w.Air[AIR.BUF] == false).toBe(true)
		end
	end)

	it("leaves in the frame whose timer sweep reports a folded violation", function()
		local w = world()
		w.Arm("A", 1)
		local server, player = w.Sim.ServerNet.Server, w.Sim.Players[1]
		server.Flag(player, "first", "Info")
		local fired = false
		server.OnViolation(function()
			w.Server.A.FireAll(2)
			fired = true
		end)
		server.Flag(player, "folded", "Info")
		for _ = 1, 70 do
			w.Step()
			if fired then
				break
			end
		end
		expect(fired).toBe(true)
		expect(#w.Frames).toBe(1)
		w.Step(2)
		expect(w.Heard).toEqual({ "A2" })
	end)

	it("waits outside the stream, and Flush.Pending knows it", function()
		local w = world()
		w.Arm("A", 1)
		expect(Flush.Pending(w.Runtime)).toBe(false)
		w.Server.A.FireAll(2)
		expect(w.Waits()).toBe(true)
		expect(w.S.BStream.Count).toBe(0)
		expect(Flush.Pending(w.Runtime)).toBe(true)
		w.Step(2)
		expect(w.Waits()).toBe(false)
		expect(w.Heard).toEqual({ "A2" })
	end)

	it("goes from the send to the remote without the stream, but for the frame of each recheck", function()
		local w = world()
		w.Arm("A", 1)
		local sealed, alone = w.S.BSealed, 0
		for i = 1, 90 do
			w.Server.A.FireAll(i)
			alone += if w.Waits() then 1 else 0
			w.Step(1)
		end
		expect(#w.Frames).toBe(90)
		-- Every 30th frame gets a full Beat that converts the send to a record. The
		-- next frame arms the member again.
		expect(alone >= 84).toBe(true)
		expect(w.S.BSealed - sealed <= 9).toBe(true)
	end)

	it("is looked for only after a frame that had one broadcast", function()
		local w = world()
		w.Arm("A", 1)
		w.Server.A.FireAll(2)
		expect(w.Waits()).toBe(true)
		-- The second send turns the lone broadcast into a record.
		w.Server.B.FireAll(3)
		expect(w.Waits()).toBe(false)
		w.Step(1)
		w.Server.A.FireAll(4)
		expect(w.Waits()).toBe(false)
		w.Step(1)
		w.Server.A.FireAll(5)
		expect(w.Waits()).toBe(true)
		w.Step(2)
		expect(w.Heard).toEqual({ "A2", "B3", "A4", "A5" })
		expect(#w.Frames).toBe(3)
	end)

	it("is not armed by a record that a hook sent the general way", function()
		local w = world()
		local hook = w.Sim.ServerNet.Use({ Name = "hook", Outbound = function() end })
		w.Server.A.FireAll(1)
		hook:Disconnect()
		w.Step(1)
		w.Server.A.FireAll(2)
		expect(w.Waits()).toBe(false)
		w.Step(1)
		w.Server.A.FireAll(3)
		expect(w.Waits()).toBe(true)
		w.Step(2)
		expect(w.Heard).toEqual({ "A1", "A2", "A3" })
	end)

	it("is not armed by such a record under new keys: its event still has the old id", function()
		local w = world()
		w.Arm("A", 1)
		w.Sim.ServerNet.Server.RotateGroupKey()
		w.Step(60)
		expect(w.Runtime.GroupKey.Keys.Epoch).toBe(2)
		local hook = w.Sim.ServerNet.Use({ Name = "hook", Outbound = function() end })
		w.Server.A.FireAll(2)
		hook:Disconnect()
		w.Step(1)
		w.Server.A.FireAll(3)
		expect(w.Waits()).toBe(false)
		w.Step(1)
		w.Server.A.FireAll(4)
		expect(w.Waits()).toBe(true)
		w.Step(2)
		expect(w.Heard).toEqual({ "A2", "A3", "A4" })
	end)

	it("does not go before a record of an event that is not armed", function()
		local w = world()
		-- Two sends in one frame leave both members unarmed.
		w.Server.A.FireAll(1)
		w.Server.B.FireAll(1)
		w.Step(1)
		w.Arm("A", 2)
		w.Server.B.FireAll(3)
		w.Server.A.FireAll(4)
		expect(w.Waits()).toBe(false)
		w.Step(2)
		expect(w.Heard).toEqual({ "B3", "A4" })
		expect(#w.Frames).toBe(1)
	end)

	it("is not armed for an event without an id", function()
		local w = world()
		w.Arm("A", 1)
		local rt = w.Runtime
		local ms = rt.Members[Net._Internal.BundleRecord(Bundle).ByPath.A]
		local id = ms.GlobalS2C
		for _, gone in { false, true } do
			Armed.Bump(rt)
			ms.GlobalS2C = if gone then nil else id
			Fanout.Arm(rt, ms)
			expect(ms.Air[GATE] == rt._FastGate).toBe(not gone)
		end
		ms.GlobalS2C = id
	end)

	it("is not armed by a send whose event a reload changed before the frame", function()
		local function define(more: number): any
			return Net.Define("LoneSwap", {
				A = Net.ToClient(
					t.Wrap(t.U16, function(v)
						return v + more
					end, function(v)
						return v
					end),
					always
				),
				B = Net.ToClient(t.U16, always),
			}, { Audience = "Everyone" })
		end
		local sim = SignetTest.Loopback(define(0), { Mode = "Off" })
		table.insert(sims, sim)
		local heard = {}
		sim.As(sim.Players[1]).A.On(function(v)
			table.insert(heard, v)
		end)
		sim.Server.A.FireAll(1)
		sim.Server.B.FireAll(1)
		sim.Step(3)
		sim.Server.A.FireAll(2)
		Net._Internal.Runtime.Register(sim._ServerRuntime, Net._Internal.BundleRecord(define(100)))
		sim.Step(3)
		for v = 3, 5 do
			sim.Server.A.FireAll(v)
			sim.Step(3)
		end
		expect(heard).toEqual({ 1, 2, 103, 104, 105 })
	end)

	it("is not armed by the last broadcast of an event that a reload took out", function()
		local function define(names: { string }): any
			local members = {}
			for _, name in names do
				members[name] = Net.ToClient(t.U16, always)
			end
			return Net.Define("LoneGone", members, { Audience = "Everyone" })
		end
		local sim = SignetTest.Loopback(define({ "A", "B" }), { Mode = "Off" })
		table.insert(sims, sim)
		local rt = sim._ServerRuntime
		local gone = sim.Server.A
		for i = 1, 3 do
			gone.FireAll(i)
			sim.Server.B.FireAll(i)
			sim.Step(3)
		end
		gone.FireAll(4)
		Net._Internal.Runtime.Register(rt, Net._Internal.BundleRecord(define({ "B" })))
		MockNet.Step(sim._MockNet)
		pcall(gone.FireAll, 5)
		expect(rt.Sched.Air[AIR.LONE]).toBe(false)
	end)

	it("is not one with refs, custom data, a Low priority or while a tap listens", function()
		local w = world()
		for name, value in { Spot = Instance.new("Part"), Loose = "x", Low = 3 } do
			w.Arm(name, value)
			w.Server[name].FireAll(value)
			expect(`{name} {w.Waits()}`).toBe(`{name} false`)
			w.Step(3)
		end
		w.Arm("A", 1)
		local told = 0
		local stop = Hook.Subscribe(w.Runtime, function()
			told += 1
		end)
		w.Arm("A", 1)
		w.Server.A.FireAll(2)
		expect(told).toBe(2)
		stop()
	end)

	it("tells a tap that its own converter set", function()
		local w = world()
		w.Arm("Wrapped", 1)
		local told = {}
		inEncode = function()
			Hook.Subscribe(w.Runtime, function(_, _, _, _, _, v)
				table.insert(told, v)
			end)
		end
		w.Server.Wrapped.FireAll(2)
		expect(told).toEqual({ 2 })
	end)

	it("keeps both sends when its converter starts a trace and fires the same member", function()
		local w = world()
		w.Arm("Wrapped", 1)
		inEncode = function()
			w.Sim.ServerNet.Debug.Trace("LoneSpec.A")
			w.Server.Wrapped.FireAll(7)
		end
		local ok, err = pcall(w.Server.Wrapped.FireAll, 2)
		w.Step(3)
		expect(ok or err).toBe(true)
		expect(w.Heard).toEqual({ "Wrapped7", "Wrapped2" })
	end)

	it("reports an abandoned encode after a traced send of the same member", function()
		local w = world()
		w.Arm("Wrapped", 1)
		inEncode = coroutine.yield
		local thread = coroutine.create(w.Server.Wrapped.FireAll)
		coroutine.resume(thread, 2)
		w.Step()
		w.Sim.ServerNet.Debug.Trace("LoneSpec.A")
		w.Server.Wrapped.FireAll(7)
		local ok, err = coroutine.resume(thread)
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("the send yielded inside its encode")
		w.Step(3)
		expect(w.Heard).toEqual({ "Wrapped7" })
	end)

	it("keeps what its converter sends, before it", function()
		local w = world()
		w.Arm("Wrapped", 1)
		inEncode = function()
			w.Server.Note.Fire(w.Sim.Players[1], 7)
		end
		w.Server.Wrapped.FireAll(2)
		w.Step(3)
		table.sort(w.Heard)
		expect(w.Heard).toEqual({ "Note7", "Wrapped2" })
	end)

	it("goes after a broadcast its converter sent", function()
		local w = world()
		w.Arm("Wrapped", 1)
		w.Arm("A", 1)
		inEncode = function()
			w.Server.A.FireAll(7)
		end
		w.Server.Wrapped.FireAll(2)
		expect(w.Waits()).toBe(false)
		w.Step(3)
		expect(w.Heard).toEqual({ "A7", "Wrapped2" })
	end)

	it("asks again for copies when its converter changed who needs them", function()
		local w = world()
		w.Arm("Wrapped", 1)
		inEncode = function()
			Hold.CopiesChanged(w.Runtime)
		end
		w.Server.Wrapped.FireAll(2)
		expect(w.Waits()).toBe(false)
		w.Step(3)
		expect(w.Heard).toEqual({ "Wrapped2" })
	end)

	it("becomes the stream's first record for a session whose keys are taken back", function()
		local w = world()
		w.Arm("A", 1)
		w.Server.A.FireAll(2)
		expect(w.Waits()).toBe(true)
		local appended = w.S.BAppended
		Hold.Undrain(w.Runtime, w.Runtime.Sessions[w.Sim.Players[1]])
		expect(w.Waits()).toBe(false)
		expect(w.S.BStream.Count).toBe(1)
		expect(w.S.BAppended).toBe(appended + 1)
	end)

	it("follows new group keys when the frame after them had datagrams too", function()
		local w = world({ Profile = { ServerToClient = "Signed" } })
		w.Arm("A", 1)
		w.Sim.ServerNet.Server.RotateGroupKey()
		w.Step(60)
		expect(w.Runtime.GroupKey.Keys.Epoch).toBe(2)
		w.Server.A.FireAll(2)
		-- A general seal skips the search for a lone frame afterwards.
		w.Server.Shout.FireAll(1)
		w.Step(3)
		w.Server.A.FireAll(3)
		expect(w.Waits()).toBe(false)
		w.Step(1)
		w.Server.A.FireAll(4)
		expect(w.Waits()).toBe(true)
		w.Step(3)
		expect(w.Heard).toEqual({ "A2", "A3", "A4" })
	end)

	it("is no longer one after a hot reload changed its type", function()
		local function define(shape: any): any
			return Net.Define("LoneReload", { E = Net.ToClient(shape, always) }, { Audience = "Everyone" })
		end
		local sim = SignetTest.Loopback(define(t.U8), { Mode = "Off" })
		table.insert(sims, sim)
		local rt = sim._ServerRuntime
		for i = 1, 3 do
			sim.Server.E.FireAll(i)
			sim.Step(3)
		end
		local last = nil
		local real = rt.Transport.FireAllClients
		rt.Transport.FireAllClients = function(lane, frame, ...)
			last = frame
			return real(lane, frame, ...)
		end
		Net._Internal.Runtime.Register(rt, Net._Internal.BundleRecord(define(t.U16)))
		sim.Server.E.FireAll(0x1234)
		MockNet.Step(sim._MockNet)
		expect(buffer.readu16(last, buffer.len(last) - 2)).toBe(0x1234)
	end)

	it("waits for the budget from the size a record beside a datagram waits from", function()
		for _, mode in { "Off", "Integrity" } do
			local w = world({ Mode = mode, Server = { OutboundBytesPerSecond = 8388608, OutboundBurst = 30000 } })
			local waited = 0
			for size = 16364, 16388 do
				local sent = {}
				for round = 1, 2 do
					w.Arm("Blob", buffer.create(8))
					w.Server.Blob.FireAll(buffer.create(size))
					expect(w.Waits()).toBe(true)
					if round == 1 then
						w.Server.Shout.FireAll(1) -- ordinary flush
					end
					w.S.Budget.Shared.Tokens = -1e6
					w.Runtime.Sessions[w.Sim.Players[1]].Bucket.Tokens = -1e6
					w.Step(1)
					sent[round] = #w.Frames
					w.Step(20)
					expect(w.Heard).toEqual({ "Blob" .. size })
				end
				expect(`{size}: {sent[2]}`).toBe(`{size}: {sent[1]}`)
				waited += 1 - sent[1]
			end
			expect(waited > 0 and waited < 25).toBe(true)
		end
	end)

	it("goes before what a hook set since sends the general way", function()
		local w = world()
		w.Arm("A", 1)
		w.Arm("B", 1)
		w.Server.A.FireAll(2)
		expect(w.Waits()).toBe(true)
		w.Sim.ServerNet.Use({ Name = "hook", Outbound = function() end })
		w.Server.B.FireAll(3)
		expect(w.Waits()).toBe(false)
		w.Step(3)
		expect(w.Heard).toEqual({ "A2", "B3" })
	end)

	it("goes to each player by FireClient while another still loads", function()
		local w = world({ Players = 2 })
		w.Arm("Blob", buffer.create(8))
		local calls = {}
		local fireClient = w.Runtime.Transport.FireClient
		w.Runtime.Transport.FireClient = function(lane, player, ...)
			table.insert(calls, lane)
			return fireClient(lane, player, ...)
		end
		local budget = w.S.Budget
		w.Server.Blob.FireAll(buffer.create(3000))
		expect(w.Waits()).toBe(true)
		-- Budget.gather sets this flag for a player who has yet to send Hello.
		budget.Loading = true
		w.Step(3)
		expect(calls).toEqual({ "B", "B" })
		expect(w.Frames).toEqual({})
		expect(w.Heard).toEqual({ "Blob3000" })
	end)

	it("leaves once when the budget warning's sink flushes or sends", function()
		for _, sends in { false, true } do
			local w = world()
			w.Arm("A", 1)
			w.Sim.ServerNet.OnLog(function(record)
				if record.Code == "BROADCAST_OVER_BUDGET" then
					-- The nested flush must leave the current walk's marks intact.
					expect(w.S.Walking).toBe(true)
					if sends then
						w.Server.B.FireAll(9)
					end
					w.Sim.ServerNet.Flush()
				end
			end)
			w.Server.A.FireAll(2)
			local budget = w.S.Budget
			budget.WindowStart, budget.WindowBytes = w.Runtime.FrameNow - 5, 1e9
			w.Step(3)
			expect(w.Heard).toEqual(if sends then { "A2", "B9" } else { "A2" })
			expect(#w.Frames).toBe(#w.Heard)
		end
	end)

	it("counts for the budget warning's list in its own window only", function()
		local w = world()
		local logs = {}
		w.Sim.ServerNet.OnLog(function(record)
			if record.Code == "BROADCAST_OVER_BUDGET" then
				table.insert(logs, string.match(record.Message, "FireAll definitions are (.-)%. "))
			end
		end)
		local budget = w.S.Budget
		w.Arm("A", 1)
		w.Arm("B", 1)
		for _ = 1, 9 do
			w.Server.A.FireAll(2)
			w.Step(1)
		end
		for round = 1, 2 do
			budget.WindowStart, budget.WindowBytes, budget.WarnedAt = w.Runtime.FrameNow - 5, 1e9, -math.huge
			w.Server.B.FireAll(2)
			w.Step(1)
			w.Server.B.FireAll(3)
			w.Step(1)
			expect(#logs).toBe(round)
		end
		expect(logs).toEqual({ "LoneSpec.A, LoneSpec.B", "LoneSpec.B" })
	end)

	it("starts both broadcast counts afresh when a reload replaces the send plan", function()
		local function define()
			return Net.Define("LoneCounts", {
				A = Net.ToClient(t.Buffer(8000), always),
				B = Net.ToClient(t.Buffer(8000), always),
			}, { Audience = "Everyone" })
		end
		local sim = SignetTest.Loopback(define(), {
			Mode = "Off",
			Players = 0,
			Config = { Server = { OutboundBytesPerSecond = 6000 } },
		})
		table.insert(sims, sim)
		local warning
		sim.ServerNet.OnLog(function(record)
			if record.Code == "BROADCAST_OVER_BUDGET" then
				warning = record.Message
			end
		end)
		sim.Run(6)
		for _ = 1, 5 do
			sim.Server.A.FireAll(buffer.create(8000))
			sim.Step(3)
		end
		Net._Internal.Runtime.Register(sim._ServerRuntime, Net._Internal.BundleRecord(define()))
		sim.Server.A.FireAll(buffer.create(1))
		sim.Server.B.FireAll(buffer.create(500))
		sim.Run(5)
		sim.Server.B.FireAll(buffer.create(1))
		sim.Step(2)
		expect(warning).toContain("LoneCounts.B, LoneCounts.A")
	end)

	it("keeps the group key while one waits", function()
		local w = world()
		w.Arm("A", 1)
		local rotated = w.Runtime.GroupKey
		-- A broadcast sent inside the sweep's flush still uses an id salted for the
		-- previous epoch.
		local real = w.Runtime.Transport.FireAllClients
		w.Runtime.Transport.FireAllClients = function(...)
			w.Runtime.Transport.FireAllClients = real
			w.Server.A.FireAll(3)
			expect(w.Waits()).toBe(true)
			rotated.RotateDue, rotated.RotatedAt = true, -100
			return real(...)
		end
		w.Server.A.FireAll(2)
		w.S.RecheckAt, w.Air[AIR.CALMFRAME] = 0, 0
		w.Step(40)
		expect(w.Heard).toEqual({ "A2", "A3" })
		expect(rotated.Keys.Epoch).toBe(2)
	end)
end)

-- Give one deadline owner work but remove its Wake.At. The recheck must
-- still run the owners.
local OWNERS: { [string]: (rt: any) -> () -> () } = {}
local function field(where: (rt: any) -> any, key: any, value: any)
	return function(rt)
		local owner = where(rt)
		local before = owner[key]
		owner[key] = value
		return function()
			owner[key] = before
		end
	end
end
local function rpc(rt)
	return rt.Rpc
end
local function hello(rt)
	return rt.ServerHandshake
end
local function gate(rt)
	return rt.Gate
end
OWNERS["a call's deadline"] = field(rpc, "Earliest", 0)
OWNERS["idempotent answers"] = field(rpc, "Idem", { [{}] = true })
OWNERS["a silence count"] = field(rpc, "Silence", { [{}] = true })
OWNERS["a session's deadline"] = field(hello, "TimersAt", -math.huge)
OWNERS["a handshake job"] = field(hello, "Jobs", { {} })
OWNERS["no static key"] = field(hello, "Public", nil)
OWNERS["another copy's realm"] = field(function(rt)
	return rt.Lifecycle
end, "Owner", "Waiting")
OWNERS["an unacknowledged define"] = field(function(rt)
	return rt.Sched.Hold
end, "Watch", { [{}] = true })
OWNERS["a backlog"] = field(gate, "BacklogActive", { [{}] = true })
OWNERS["a folded violation"] = field(gate, "FoldPending", { [{}] = true })
OWNERS["a waiting Hello"] = field(function(rt)
	return rt.Gate.Shield
end, "HelloSince", 1)
OWNERS["an open reassembly"] = field(function(rt)
	return rt
end, "ReasmOpen", {})
OWNERS["a manual rotation"] = field(function(rt)
	return rt.GroupKey
end, "RotateDue", true)
OWNERS["an old group key"] = field(function(rt)
	return rt.GroupKey
end, "RotatedAt", -1e9)

describe("the recheck of an idle server", function()
	-- Step to the next recheck and count calls to the server's Wake.Due. Restore the
	-- test state before the deadline owners run.
	local function recheck(w, set)
		local rt, S = w.Runtime, w.S
		while rt.Frame + 1 < S.RecheckAt do
			w.Step(1)
		end
		local put = if set ~= nil then set(rt) else nil
		S.WakeAt = math.huge
		local due, ran = Wake.Due, 0
		Wake.Due = function(of, ...)
			if of ~= rt then
				return due(of, ...) -- client deadline
			end
			ran += 1
			if put ~= nil then
				put()
				put = nil
			end
			return due(of, ...)
		end
		local ok, err = pcall(w.Step, 1)
		Wake.Due = due
		expect(ok or err).toBe(true)
		return ran
	end

	it("calls none of the owners, and registers their deadlines again", function()
		local w = world()
		w.Arm("A", 1)
		w.Step(120)
		local rt, S = w.Runtime, w.S
		local frame = S.RecheckAt
		rt.Rpc.IdemAt, S.Hold.ExpireAt = 0, 0
		-- The check for players who left would come first.
		rt.ServerHandshake.TimersAt = math.huge
		expect(recheck(w)).toBe(0)
		expect(S.RecheckAt).toBe(frame + Wake.Recheck)
		expect(S.WakeAt).toBe(rt.GroupKey.RotatedAt + rt.Config.Server.RotateEvery)
		expect(rt.Rpc.IdemAt).toBe(rt.FrameNow + 1)
		expect(S.Hold.ExpireAt).toBe(rt.FrameNow + 1)
	end)

	it("runs them all when one has something to do", function()
		local w = world()
		w.Arm("A", 1)
		for name, set in OWNERS do
			w.Step(60)
			expect(`{name}: {recheck(w, set)}`).toBe(`{name}: 1`)
		end
	end)

	it("rotates in the sweep whose flush asked for it", function()
		local w = world()
		w.Arm("A", 1)
		local key = w.Runtime.GroupKey
		local real = w.Runtime.Transport.FireAllClients
		w.Runtime.Transport.FireAllClients = function(...)
			key.RotateDue, key.RotatedAt = true, -100
			return real(...)
		end
		w.Server.A.FireAll(2)
		w.S.RecheckAt, w.Air[AIR.CALMFRAME] = 0, 0
		w.Step(1)
		expect(key.Keys.Epoch).toBe(2)
	end)

	it("uses the rotation period a budget warning changed during the recheck", function()
		local w = world({ Server = { OutboundBytesPerSecond = 6000 } })
		local rt, net = w.Runtime, w.Sim.ServerNet
		net.OnLog(function(record)
			if record.Code == "BROADCAST_OVER_BUDGET" then
				net.Configure({ Server = { RotateEvery = 1 } })
			end
		end)
		for _ = 1, 5 do
			w.Arm("Blob", buffer.create(8000))
		end
		w.Step(301)
		while rt.Frame + 1 < w.S.RecheckAt do
			w.Step()
		end
		local disconnect = rt.Scheduler.OnHeartbeat(function()
			w.Server.A.FireAll(1)
		end)
		w.Step()
		disconnect()
		expect(rt.Config.Server.RotateEvery).toBe(1)
		-- The warning sink may already have sent under the previous epoch.
		expect(rt.GroupKey.Keys.Epoch).toBe(1)
		w.Step()
		expect(rt.GroupKey.Keys.Epoch).toBe(2)
	end)

	it("writes the owner's stamp itself", function()
		local w = world()
		w.Step(60)
		local owner = w.Runtime.Lifecycle
		owner.Owner, owner.NextRefresh, owner.Token = "Owned", 0, "me"
		expect(recheck(w)).toBe(0)
		expect(owner.NextRefresh > w.Runtime.FrameNow).toBe(true)
		expect(w.S.WakeAt).toBe(owner.NextRefresh)
		owner.Owner = "None"
	end)

	it("keeps a deadline registered by an immediate owner attribute listener", function()
		local w = world()
		local rt, player = w.Runtime, w.Sim.Players[1]
		local server, owner = w.Sim.ServerNet.Server, rt.Lifecycle
		owner.Owner, owner.NextRefresh, owner.Token = "Owned", 0, "me"
		recheck(w)
		w.Step(6)
		server.Flag(player, "first", "Info")
		local report
		server.OnViolation(function(_, violation)
			report = violation.Reason
		end)
		local stamp = rt.Host.OwnerStamp
		rt.Host.OwnerStamp = function(realm, value)
			local current = stamp(realm, value)
			if value ~= nil then
				rt.Host.OwnerStamp = stamp
				server.Flag(player, "folded", "Info")
			end
			return current
		end
		w.Step(62)
		owner.Owner = "None"
		expect(report).toBe("folded")
	end)

	it("keeps the frame time of each Heartbeat between two of them", function()
		local w = world()
		w.Step(35)
		expect(w.Air[AIR.RESTING]).toBe(true)
		w.Air[AIR.TOOK] = 99
		w.Step(1)
		expect(w.Air[AIR.TOOK]).toBeCloseTo(1 / 60, 6)
	end)

	it("forgets whether a player loaded at the last broadcast", function()
		local w = world()
		w.Arm("A", 1)
		w.S.Loading = false
		Wake.MarkDirty(w.Runtime)
		w.Step(1)
		expect(w.S.Loading).toBe(nil)
	end)
end)
