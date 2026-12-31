--!nonstrict
-- The benchmark times only the client Heartbeats that drain a reliable burst.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage) -- perf-ab --b-set=Mode=Off and lune/bench-run --set=Mode=Off (absent elsewhere)
local MODE = ((_G :: any).SignetBench or {}).Mode or "Integrity"

local RELAX = {
	Server = {
		Limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = 16777216,
			HeapBurst = 67108864,
			RpcInFlightTotal = 64,
		},
		OutboundBytesPerSecond = 8388608,
		OutboundBurst = 16777216,
		BacklogSoft = 8388608,
		BacklogHard = 33554432,
		MemoryCeiling = 67108864,
	},
}

return {
	Name = "DrainRun (client flush of a burst)",
	Setup = function(require, _mode)
		local Pkg = ReplicatedStorage.Packages.Signet
		local Net = require(Pkg)
		local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local Flush = require(Pkg.Sched.Flush)
		local Gate = require(Pkg.Gate.Gate)
		local Bank = require(Pkg.Gate.Bank)
		local Defaults = require(Pkg.Core.Defaults)
		local t = Net.T
		local raised = { PerSecond = 65535, Burst = 65535 }
		local function pair()
			-- selene: allow(unused_variable) -- the signature names the tuple arguments
			return Net.ToServerArgs(function(code: number, value: number) end, { Hot = true, RateLimit = raised })(
				t.U8,
				t.F32
			)
		end
		local bundle = Net.Define("BenchDrainRun", {
			Small = pair(),
			MixA = pair(),
			MixB = pair(),
			Text = Net.ToServer(t.String(12), { Hot = true, RateLimit = raised }),
			Hit = Net.ToServer(t.Instance.BasePart, { Hot = true, RateLimit = raised }),
			Unk = Net.ToServer(t.Unknown(64), { AllowUnknown = true, Hot = true, RateLimit = raised }),
		})
		-- Adding 130 members forces ids above 127, which take two bytes.
		local wideDefs = {}
		for i = 1, 130 do
			-- selene: allow(unused_variable)
			wideDefs[string.format("W%03d", i)] = Net.ToServerArgs(function(code: number, value: number) end, {
				RateLimit = raised,
			})(t.U8, t.F32)
		end
		local wide = Net.Define("BenchDrainRunWide", wideDefs)
		local config = { Server = table.clone(RELAX.Server) }
		if Defaults.Config.Server.ShieldCpu ~= nil then
			-- The retained frames reach the server faster than a
			-- Heartbeat window allows.
			config.Server.ShieldCpu = math.huge
		end
		local sim =
			SignetTest.Loopback(bundle, { Players = 1, Seed = 7, Mode = MODE, Config = config, Defines = { wide } })
		local player = sim.Players[1]
		local srt = sim._ServerRuntime
		local crt = sim._ClientRuntime(player)
		local got = {}
		local function sink(_p, a, b)
			table.insert(got, a)
			table.insert(got, b)
		end
		for _, name in { "Small", "MixA", "MixB" } do
			sim.Server[name].On(sink)
		end
		sim.Server.Text.On(function(_p, s)
			table.insert(got, s)
		end)
		sim.ServerOf(wide).W130.On(sink)
		sim.Server.Hit.On(function(_p, part)
			table.insert(got, part)
		end)
		sim.Server.Unk.On(function(_p, v)
			table.insert(got, v)
		end)
		local parts = {}
		for i = 1, 8 do
			local p = Instance.new("Part")
			p.Name = "DrainRunPart" .. i
			p.Parent = workspace
			parts[i] = p
		end
		sim.Step(5)
		local ps = srt.PlayerStates[player]
		local function unlimited(b)
			if b ~= nil then
				b.Rate = 1e15
				b.Cap = 1e15
				b.Tokens = 1e15
			end
		end
		local transport = crt.Transport
		local kept, keeping = {}, false
		local keptRefs = {}
		local fire = transport.FireServer
		transport.FireServer = function(lane, frame, ...)
			if lane == "R" and keeping then
				table.insert(kept, frame)
				keptRefs[#kept] = table.pack(...)
				return
			end
			return fire(lane, frame, ...)
		end
		local flushT = 0
		local timing = false
		local heartbeat = Flush.Heartbeat
		Flush.Heartbeat = function(rt, dt)
			if timing and rt == crt then
				local t0 = os.clock()
				heartbeat(rt, dt)
				flushT += os.clock() - t0
				return
			end
			heartbeat(rt, dt)
		end
		local client = sim.As(player)
		local small, mixA, mixB, text = client.Small, client.MixA, client.MixB, client.Text
		local hit, unk = client.Hit, client.Unk
		local w130 = sim.AsOf(wide, player).W130
		local words = { "", "a", "move", "jump", "crouch", "interact", "reload!", "twelve chars" }
		local fires = {
			One = function(n)
				for k = 1, n do
					small.Fire(k % 256, k * 0.5)
				end
			end,
			Two = function(n)
				for k = 1, n do
					w130.Fire(k % 256, k * 0.5)
				end
			end,
			Text = function(n)
				for k = 1, n do
					text.Fire(words[k % #words + 1])
				end
			end,
			Hit = function(n)
				for k = 1, n do
					hit.Fire(parts[k % 8 + 1])
				end
			end,
			Unk = function(n)
				for k = 1, n do
					unk.Fire({ k * 0.5 })
				end
			end,
			Pairs = function(n)
				for k = 1, n do
					if (k - 1) // 2 % 2 == 0 then
						mixA.Fire(k % 256, k * 0.5)
					else
						mixB.Fire(k % 256, k * 0.5)
					end
				end
			end,
			Mixed = function(n)
				for k = 1, n do
					if k % 2 == 1 then
						mixA.Fire(k % 256, k * 0.5)
					else
						mixB.Fire(k % 256, k * 0.5)
					end
				end
			end,
		}
		local st = {}
		-- Queue one burst, time the client Heartbeats until Rel empties, then deliver
		-- the retained frames to the server.
		function st.Burst(kind: string, n: number): { buffer }
			table.clear(kept)
			keeping = true
			local mirror = crt.Client.Mirror
			for _, b in mirror do
				unlimited(b)
			end
			fires[kind](n)
			timing = true
			local guard = 0
			repeat
				sim.Step()
				guard += 1
			until crt.Client.Rel.Count < crt.Client.Rel.Head or guard > 64
			timing = false
			keeping = false
			for _, at in { Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS, Bank.Slots.CPU } do
				local b = Bank.Get(ps, at)
				unlimited(b)
				Bank.Set(ps, at, b)
			end
			for _, b in ps.PerMember do
				unlimited(b)
			end
			local frames = table.clone(kept)
			for i, f in frames do
				local refs = keptRefs[i]
				Gate.OnR(srt, player, f, table.unpack(refs, 1, refs.n))
			end
			table.clear(keptRefs)
			sim.Step()
			return frames
		end
		-- A gradual heap refill spreads one burst across several client flushes.
		-- Analysis charges CHARGE_STRING plus the maximum length, or 24 + 12 bytes for
		-- t.String(12).
		local textCharge = 36
		function st.HeapLimited(queued: number, per: number, frames: number): (number, number)
			table.clear(kept)
			keeping = true
			local mirror = crt.Client.Mirror
			for _, b in mirror do
				unlimited(b)
			end
			local heap0 = mirror.Heap
			-- A full bucket admits one record larger than its capacity, so zero
			-- capacity would let a record through.
			heap0.Rate, heap0.Cap, heap0.Tokens = 0, textCharge * (per + 2), 0
			fires.Text(queued)
			local heap = mirror.Heap
			local c0 = crt.Clock.Now()
			sim.Step()
			local dtStep = crt.Clock.Now() - c0
			assert(dtStep > 0, "no clock step")
			heap.Rate = textCharge * per / dtStep
			heap.Cap = textCharge * (per + 2)
			heap.Tokens = 0
			local before = crt.Client.Rel.Count - crt.Client.Rel.Head
			timing = true
			for _ = 1, frames do
				sim.Step()
			end
			timing = false
			local left = crt.Client.Rel.Count - crt.Client.Rel.Head
			unlimited(heap)
			local guard = 0
			repeat
				sim.Step()
				guard += 1
			until crt.Client.Rel.Count < crt.Client.Rel.Head or guard > 64
			keeping = false
			for _, at in { Bank.Slots.RFRAMES, Bank.Slots.RBYTES, Bank.Slots.HEAP, Bank.Slots.EVENTS, Bank.Slots.CPU } do
				local b = Bank.Get(ps, at)
				unlimited(b)
				Bank.Set(ps, at, b)
			end
			for _, b in ps.PerMember do
				unlimited(b)
			end
			local frames2 = table.clone(kept)
			for i, f in frames2 do
				local refs = keptRefs[i]
				Gate.OnR(srt, player, f, table.unpack(refs, 1, refs.n))
			end
			table.clear(keptRefs)
			sim.Step()
			return before - left, #got
		end
		function st.RunHeap(cycles: number): number
			flushT = 0
			for _ = 1, cycles do
				st.HeapLimited(600, 10, 20)
			end
			table.clear(got)
			return flushT
		end
		function st.Run(kind: string, n: number, bursts: number): number
			flushT = 0
			for _ = 1, bursts do
				st.Burst(kind, n)
			end
			table.clear(got)
			return flushT
		end
		function st.CheckX(): number
			local rel = crt.Client.Rel
			unk.Fire({ 1.5 })
			assert(rel.Count >= rel.Head and (rel.Gen[rel.Count] or 0) > 0, "Unk: no generic charge")
			hit.Fire(parts[1])
			assert(rel.RefEnds[rel.Count] > rel.RefEnds[rel.Count - 1], "Hit: no ref")
			sim.Step(3)
			for _, kind in { "Hit", "Unk", "Pairs" } do
				table.clear(got)
				st.Burst(kind, 200)
				local per = if kind == "Hit" or kind == "Unk" then 1 else 2
				assert(#got == per * 200, `{kind}: {#got // per} of 200 delivered`)
			end
			table.clear(got)
			return 1e-9
		end
		function st.Check(): number
			for _, kind in { "One", "Two", "Text", "Mixed" } do
				table.clear(got)
				local frames = st.Burst(kind, 1000)
				assert(#frames == 4, `{kind}: {#frames} frames, expected 4`)
				if kind == "Two" then
					-- After seq8 the BATCH header holds 0, 14, id, id2 and count.
					local id = buffer.readu8(frames[1], 3)
					assert(buffer.readu8(frames[1], 1) == 0 and id >= 0x80, `{kind}: no 2-byte id BATCH`)
				end
				local per = if kind == "Text" then 1 else 2
				assert(#got == per * 1000, `{kind}: {#got // per} of 1000 delivered`)
				for k = 1, 1000 do
					local ok = if kind == "Text"
						then got[k] == words[k % #words + 1]
						else got[2 * k - 1] == k % 256 and got[2 * k] == k * 0.5
					assert(ok, `{kind}: record {k} differs`)
				end
			end
			table.clear(got)
			return 1e-9
		end
		return st
	end,
	Cases = {
		{
			Name = "check: 4 frames, 2-byte id, every value delivered in order",
			Iterations = 1,
			Run = function(st)
				return st.Check()
			end,
		},
		{
			Name = "check: refs, generic charge, runs of 2 delivered; the heap binds",
			Iterations = 1,
			Run = function(st)
				st.CheckX()
				local sent, _ = st.HeapLimited(600, 10, 20)
				assert(sent >= 150 and sent <= 260, `heap-limited: {sent} records left in 20 frames`)
				return 1e-9
			end,
		},
		{
			Name = "burst 1000, 1-byte id: client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("One", 1000, n)
			end,
		},
		{
			Name = "burst 1000, 2-byte id: client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("Two", 1000, n)
			end,
		},
		{
			Name = "burst 1000, string (heap charge): client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("Text", 1000, n)
			end,
		},
		{
			Name = "burst 1000, two members in turn: client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("Mixed", 1000, n)
			end,
		},
		{
			Name = "burst 1000, runs of 2: client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("Pairs", 1000, n)
			end,
		},
		{
			Name = "burst 200, Instance ref each: client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("Hit", 200, n)
			end,
		},
		{
			Name = "burst 1000, t.Unknown (generic charge): client flush per burst",
			Iterations = 20,
			Run = function(st, n)
				return st.Run("Unk", 1000, n)
			end,
		},
		{
			Name = "frame of 20, 1-byte id: client flush per frame",
			Iterations = 200,
			Run = function(st, n)
				return st.Run("One", 20, n)
			end,
		},
		{
			Name = "frame of 20, Instance ref each: client flush per frame",
			Iterations = 200,
			Run = function(st, n)
				return st.Run("Hit", 20, n)
			end,
		},
		{
			Name = "heap-limited: 600 strings queued, about one leaves a Heartbeat: client flush per 20 frames",
			Iterations = 10,
			Run = function(st, n)
				return st.RunHeap(n)
			end,
		},
	},
}
