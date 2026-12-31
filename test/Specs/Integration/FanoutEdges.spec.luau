--!nonstrict
-- A fan-out can change its own queues while it runs. These cases check who gets the
-- next flush and what each player pays.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local track = H.Tracker()
local it, expect = Jest.it, Jest.expect
local action
local function wrap(v)
	local f = action
	action = nil
	if f then
		f(v)
	end
	return v
end
local same = function(v)
	return v
end
local wrapped = t.Wrap(t.U8, wrap, same)
local bundle = Net.Define("Follow191b", {
	Big = Net.ToClient(t.Buffer(49152), { Broadcast = "Never" }),
	Tiny = Net.ToClient(t.U8),
	Latest = Net.ToClient(t.U8, { Delivery = "Latest" }),
	Outer = Net.ToClient(wrapped, { Delivery = "Unreliable", OnInvalid = "Error" }),
	Inner = Net.ToClient(wrapped, { Delivery = "Unreliable", OnInvalid = "Error" }),
	Third = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Custom = Net.ToClient(
		t.Custom({
			Id = "Independent191b",
			MinSize = 1,
			MaxSize = 1,
			Write = function(b, c, v)
				buffer.writeu8(b, c, v)
				return 1
			end,
			Read = function(b, c)
				return buffer.readu8(b, c), 1
			end,
		}),
		{ Delivery = "Unreliable" }
	),
	Rich = Net.ToClient(
		t.Wrap(t.Struct({ data = t.Unknown(100), label = t.String(120), who = t.Instance.Folder }), wrap, same),
		{ Delivery = "Unreliable" }
	),
	Note = Net.ToClient(t.U8, { Broadcast = "Always" }),
})
local paths = H.Internal.BundleRecord(bundle).ByPath
local function member(rt, key)
	return H.Internal.Runtime.Member(rt, paths[key])
end
Jest.afterEach(function()
	action = nil
	track.Cleanup()
end)

for _, size in { 5, 16 } do
	it("keeps individual Fire marking order for the shared backlog allowance with " .. size .. " sessions", function()
		local sim = track.Loopback(bundle, {
			Mode = "Off",
			Players = size,
			Config = {
				Server = {
					OutboundBurst = 1048576,
					OutboundBytesPerSecond = 1048576,
					BacklogSoft = 65536,
					BacklogHard = 102400,
				},
			},
		})
		sim.Step(4)
		local rt = H.Server(sim)
		local p = next(rt.Sessions)
		local q = next(rt.Sessions, p)
		local got = { [p] = 0, [q] = 0 }
		for _, who in { p, q } do
			sim.As(who).Big.On(function()
				got[who] += 1
			end)
		end
		local buf = buffer.create(49152)
		for _ = 1, 8 do
			sim.Server.Big.Fire(q, buf)
			sim.Server.Big.Fire(p, buf)
		end
		sim.ServerNet.Flush()
		sim.Step(10)
		expect({ got[p], got[q] }).toEqual({ 5, 8 })
	end)
end

it("keeps next-walk marks independent of the current list during broadcast sealing", function()
	local sim = track.Loopback(bundle, { Mode = "Off", Players = 5 })
	sim.Run(6)
	local rt = H.Server(sim)
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local r = next(rt.Sessions, q)
	local count = {}
	for _, who in { p, q, r } do
		count[who] = H.CaptureS2C(sim, who, "R")
	end
	-- Seed the reporting window exactly as five seconds of excess
	-- broadcast traffic would.
	local budget = rt.Sched.Budget
	budget.WindowStart = rt.FrameNow - 5.01
	budget.WindowBytes = 10 * rt.Config.Server.OutboundBytesPerSecond
	local called = 0
	local conn = Net.OnLog(function(rec)
		if rec.Code == "BROADCAST_OVER_BUDGET" then
			called += 1
			sim.Server.Tiny.Fire(p, 1)
		end
	end)
	sim.Server.Tiny.Fire(q, 2)
	sim.Server.Tiny.Fire(r, 3)
	sim.Server.Note.FireAll(9)
	sim.ServerNet.Flush()
	conn:Disconnect()
	local first = { #count[p], #count[q], #count[r] }
	sim.ServerNet.Flush()
	expect({ called, first, { #count[p], #count[q], #count[r] } }).toEqual({ 1, { 0, 1, 1 }, { 1, 1, 1 } })
end)

it("eventually delivers the final marked player's R record through the large-server safety slices", function()
	local sim = track.Loopback(bundle, { Mode = "Off", Players = 32 })
	sim.Run(6)
	local rt = H.Server(sim)
	local p = next(rt.Sessions)
	local who = p
	local ordered = {}
	for _ = 1, 5 do
		who = next(rt.Sessions, who)
		table.insert(ordered, who)
	end
	local tail = ordered[#ordered]
	local heard = {}
	sim.As(tail).Tiny.On(function(v)
		table.insert(heard, v)
	end)
	local budget = rt.Sched.Budget
	budget.WindowStart = rt.FrameNow - 5.01
	budget.WindowBytes = 10 * rt.Config.Server.OutboundBytesPerSecond
	local calls = 0
	local conn = Net.OnLog(function(rec)
		if rec.Code == "BROADCAST_OVER_BUDGET" then
			calls += 1
			sim.Server.Tiny.Fire(p, 1)
		end
	end)
	for _, peer in ordered do
		sim.Server.Tiny.Fire(peer, 9)
	end
	sim.Server.Note.FireAll(42)
	sim.ServerNet.Flush()
	conn:Disconnect()
	sim.Server.Tiny.Fire(tail, 10)
	H.Frames(sim, 120)
	local s = rt.Sessions[tail]
	expect({ calls, s._Marked, s.Rel.Count - s.Rel.Head + 1, heard }).toEqual({ 1, false, 0, { 9, 10 } })
end)

it("sends what the walk's backlog handler fired to a player outside the list with the next flush", function()
	local sim = track.Loopback(bundle, {
		Mode = "Off",
		Players = 5,
		Config = {
			Server = {
				OutboundBurst = 65536,
				OutboundBytesPerSecond = 65536,
				BacklogSoft = 65536,
				BacklogHard = 1048576,
			},
		},
	})
	sim.Step(4)
	local rt = H.Server(sim)
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	local r = next(rt.Sessions, q)
	local got, callbacks = {}, 0
	sim.As(r).Latest.On(function(v)
		table.insert(got, v)
	end)
	local conn = sim.ServerNet.Server.OnBacklog(function(player)
		if player == p and callbacks == 0 then
			callbacks += 1
			sim.Server.Latest.Fire(r, 9)
		end
	end)
	local b = buffer.create(49152)
	for _ = 1, 8 do
		sim.Server.Big.FireList({ p, q }, b)
	end
	sim.ServerNet.Flush()
	conn:Disconnect()
	sim.ServerNet.Flush()
	sim.Server.Latest.Fire(r, 10)
	sim.ServerNet.Flush()
	sim.Step(6)
	expect({ callbacks, got }).toEqual({ 1, { 9, 10 } })
end)

it("leaves V heap, generic budget and the cached header alone when an encoded record is vetoed", function()
	local sim = track.Loopback(bundle, { Mode = "Off" })
	local rt = H.Server(sim)
	local vals = sim.Server
	local who = Instance.new("Folder")
	vals.Rich.FireAll({ data = 1, label = "w", who = who })
	sim.Step(3)
	-- Keep a prefix in the stream throughout TakeLast.
	vals.Third.FireAll(1)
	local s, ms = rt.Sched.VStream, member(rt, "Rich")
	local function snap()
		return {
			s.Count,
			s.N,
			s.Head,
			s.HeadOff,
			s.HeadRef,
			s.RefN,
			s.RefCommitted,
			s.Heap,
			s.GenericLeft,
			ms.SendPlan.BHead,
			ms.SendPlan.BBytes,
			ms.Stats.Sent,
			ms.Stats.BytesOut,
			buffer.readstring(s.Buf, 0, s.N),
		}
	end
	local prev = snap()
	local hookBytes, hookState = -1, nil
	action = function()
		sim.ServerNet.Use({
			Name = "Budget191b",
			Outbound = function(ctx)
				hookBytes, hookState = ctx.Bytes, snap()
				return false
			end,
		})
	end
	vals.Rich.FireAll({ data = { A = "test" }, label = string.rep("x", 80), who = who })
	local nextState = snap()
	expect({ hookBytes > 80, ms.Stats._ByReason.UseVeto, s.Refs[1] == nil, hookState, nextState }).toEqual({
		true,
		1,
		true,
		prev,
		prev,
	})
end)

it("re-resolves the current member ID and charges the current broadcast plan after reload in middleware", function()
	local function define(add)
		local defs = { E = Net.ToClient(wrapped, { Delivery = "Unreliable", Hot = true }) }
		if add then
			defs.A = Net.ToClient(t.U8, { Delivery = "Unreliable", Hot = true })
		end
		return Net.Define("ReloadOut191b", defs)
	end
	local one, two = define(false), define(true)
	local sim = track.Loopback(one, { Mode = "Off" })
	local rt = H.Server(sim)
	sim.Server.E.FireAll(1)
	sim.Step(3)
	local current = H.Internal.BundleRecord(two)
	local ms = H.Internal.Runtime.Member(rt, H.Internal.BundleRecord(one).ByPath.E)
	local oldId = ms.GlobalS2C
	local first = true
	action = function()
		sim.ServerNet.Use({
			Name = "Reload191b",
			Outbound = function()
				if first then
					first = false
					H.Internal.Runtime.Register(rt, current)
					H.Internal.Faces.Build(rt, current, "Server").E.FireAll(33)
				end
				return true
			end,
		})
	end
	sim.Server.E.FireAll(22)
	local vs = rt.Sched.VStream
	local wire = {}
	for i = 1, vs.Count do
		local at = if i == 1 then 0 else vs.Ends[i - 1]
		local id = buffer.readu8(vs.Buf, at)
		if id >= 128 then
			id = id % 128 + buffer.readu8(vs.Buf, at + 1) * 128
		end
		table.insert(wire, { id == ms.GlobalS2C, buffer.readu8(vs.Buf, vs.Ends[i] - 1) })
	end
	expect({ oldId ~= ms.GlobalS2C, wire, ms.SendPlan.BBytes }).toEqual({ true, { { true, 33 }, { true, 22 } }, 4 })
end)

local function hear(sim)
	local got = {}
	local faces = sim.As(sim.Players[1])
	for _, name in { "Outer", "Inner", "Third" } do
		faces[name].On(function(v)
			table.insert(got, { name, v })
		end)
	end
	return got
end

it("preserves nested custom broadcasts with no outbound hook", function()
	local sim = track.Loopback(bundle, { Mode = "Off" })
	sim.Server.Outer.FireAll(0)
	sim.Step(3)
	local got = hear(sim)
	sim.As(sim.Players[1]).Custom.On(function(v)
		table.insert(got, { "Custom", v })
	end)
	action = function()
		sim.Server.Custom.FireAll(33)
	end
	sim.Server.Outer.FireAll(11)
	sim.Step(3)
	expect(got).toEqual({ { "Custom", 33 }, { "Outer", 11 } })
end)

for _, veto in { false, true } do
	it("handles a nested V record and a hook's own FireAll while V is busy; veto=" .. tostring(veto), function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		sim.Server.Outer.FireAll(0)
		sim.Server.Inner.FireAll(0)
		sim.Step(3)
		local got = hear(sim)
		action = function()
			action = function()
				sim.ServerNet.Use({
					Name = "Nested191b",
					Outbound = function(ctx)
						if ctx.Event == "Follow191b.Inner" then
							sim.Server.Third.FireAll(33)
							return not veto
						end
						return true
					end,
				})
			end
			sim.Server.Inner.FireAll(22)
		end
		sim.Server.Outer.FireAll(11)
		sim.Step(3)
		local rt = H.Server(sim)
		local stats = member(rt, "Inner").Stats
		local wanted = if veto
			then { { "Third", 33 }, { "Outer", 11 } }
			else { { "Third", 33 }, { "Inner", 22 }, { "Outer", 11 } }
		expect({ got, stats.Sent, stats._ByReason.UseVeto or 0 }).toEqual({
			wanted,
			if veto then 1 else 2,
			if veto then 1 else 0,
		})
	end)
end

it("stamps V with the encode frame when an allowing hook spans a Heartbeat", function()
	local sim = track.Loopback(bundle, { Mode = "Off" })
	sim.Server.Outer.FireAll(0)
	sim.Step(3)
	local rt = H.Server(sim)
	local before = rt.Frame
	action = function()
		sim.ServerNet.Use({
			Name = "Beat191b",
			Outbound = function()
				H.Frames(sim, 1)
				return true
			end,
		})
	end
	sim.Server.Outer.FireAll(11)
	local s = rt.Sched.VStream
	expect({ rt.Frame > before, s.Count, s.Born[s.Count] - before }).toEqual({ true, 1, 0 })
end)

it("encodes V with the active group IDs when the allowing hook spans rotation", function()
	local sim = track.Loopback(bundle, { Mode = "Integrity", Seed = 1001, Config = { Profile = { SaltIds = true } } })
	sim.Server.Outer.FireAll(0)
	sim.Run(6)
	local rt = H.Server(sim)
	local old = rt.GroupKey.Ids
	local got = hear(sim)
	action = function()
		sim.ServerNet.Use({
			Name = "Rotate191b",
			Outbound = function()
				sim.ServerNet.Server.RotateGroupKey()
				H.Frames(sim, 2)
				return true
			end,
		})
	end
	sim.Server.Outer.FireAll(11)
	local global = member(rt, "Outer").GlobalS2C
	local ids = require(RS.Packages.Signet.Wire.Ids)
	local oldId, newId = ids.Encode(old, global), ids.Encode(rt.GroupKey.Ids, global)
	local s = rt.Sched.VStream
	local actual = buffer.readu8(s.Buf, 0)
	if actual >= 128 then
		actual = actual % 128 + 128 * buffer.readu8(s.Buf, 1)
	end
	sim.Step(5)
	expect({ oldId ~= newId, actual == newId, got }).toEqual({ true, true, { { "Outer", 11 } } })
end)

it(
	"charges each V frame where it did and warns after the last, whose own send goes with the next flush",
	-- All four frames must count against each player's balance before the warning
	-- handler runs.
	function()
		local vBundle = Net.Define("FanoutEdgesV", {
			Wide = Net.ToClient(t.Buffer(600), { Delivery = "Unreliable" }),
			Small = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
		})
		local sim = track.Loopback(vBundle, { Mode = "Off", Players = 3 })
		sim.Run(6)
		local rt = H.Server(sim)
		local heard = {}
		for i, player in sim.Players do
			heard[i] = {}
			sim.As(player).Small.On(function(v)
				table.insert(heard[i], v)
			end)
			sim.As(player).Wide.On(function(v)
				table.insert(heard[i], buffer.len(v))
			end)
		end
		local frames = H.CaptureS2C(sim, sim.Players[1], "V")
		local budget = rt.Sched.Budget
		budget.WindowStart = rt.FrameNow - 5.01
		budget.WindowBytes = 10 * rt.Config.Server.OutboundBytesPerSecond
		local atWarn, fired = nil, nil
		local conn = Net.OnLog(function(rec)
			if rec.Code == "BROADCAST_OVER_BUDGET" then
				atWarn = {}
				for _, player in sim.Players do
					table.insert(atWarn, rt.Sessions[player].Bucket.Tokens)
				end
				fired = { pcall(sim.Server.Small.FireAll, 7) }
			end
		end)
		for n = 1, 4 do
			sim.Server.Wide.FireAll(buffer.create(500 + n))
		end
		local before = {}
		for _, player in sim.Players do
			table.insert(before, rt.Sessions[player].Bucket.Tokens)
		end
		sim.ServerNet.Flush()
		conn:Disconnect()
		local after = {}
		for _, player in sim.Players do
			table.insert(after, rt.Sessions[player].Bucket.Tokens)
		end
		local sizes = {}
		for _, frame in frames do
			table.insert(sizes, buffer.len(frame))
		end
		sim.ServerNet.Flush()
		H.Frames(sim, 3)
		local each = { 501, 502, 503, 504, 7 }
		expect({ fired, before, atWarn, after, sizes, heard }).toEqual({
			{ true },
			{ 65469, 65469, 65469 },
			{ 63450, 63450, 63450 },
			{ 63450, 63450, 63450 },
			{ 508, 509, 510, 511 },
			{ each, each, each },
		})
	end
)
