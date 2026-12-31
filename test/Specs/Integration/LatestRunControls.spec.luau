--!nonstrict
-- FireAllEach runs must match single sends. Other checks cover group override
-- precedence and selection of the lower median.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local it, expect, afterEach = Jest.it, Jest.expect, Jest.afterEach
local Net = H.Net
local t = Net.T
local track = H.Tracker()
afterEach(track.Cleanup)

local B = Net.Define("LatestRunControls", {
	M = Net.Value(t.Map(t.U8, t.U16, 32), { Delta = true }),
	E = Net.ToClient({
		flag1 = t.Bool,
		flag2 = t.Bool,
		flag3 = t.Bool,
		flag4 = t.Bool,
		id = t.U32,
		angle = t.Angle,
		pos = t.Vector3(),
		seq = t.U32,
	}, { Delivery = "Latest", LatestKey = "id", OnInvalid = "Drop", Refresh = 30, Hot = true }),
})
local function row(id, seq)
	return {
		flag1 = id % 2 == 0,
		flag2 = id % 3 == 0,
		flag3 = seq % 2 == 1,
		flag4 = seq % 3 == 0,
		id = id,
		seq = seq,
		pos = Vector3.new(seq / 8, -id / 2, id),
		angle = seq / 64 - 4,
	}
end
for _, mode in H.Modes do
	it("matches single sends with repeated keys, refreshes, refusals and four flags in " .. mode, function()
		local function collect(run)
			local sim = track.Loopback(B, { Mode = mode, Seed = 23 })
			local p, E = sim.Players[1], sim.Server.E
			local heard = {}
			sim.As(p).E.On(function(v)
				table.insert(
					heard,
					{ v.id, v.seq, v.pos.X, v.pos.Y, v.pos.Z, v.angle, v.flag1, v.flag2, v.flag3, v.flag4 }
				)
			end)
			local frames = H.CaptureS2C(sim, p, "V")
			E.FireAll(row(77, 0))
			sim.Step(2)
			for s = 1, 7 do
				local list = {
					row(1, 0),
					row(2, 2 ^ 32 - 1),
					row(3, 10),
					row(3, 23),
					row(4, s),
					row(5, s),
					row(6, s),
					row(4, s + 1),
					row(4294967295, 0),
					row(7, -1),
					row(8, 11),
				}
				if s % 2 == 0 then
					list[3].angle = math.huge
				end
				if s % 3 == 0 then
					list[6].flag3 = nil
				end
				if run then
					E.FireAllEach(list)
				else
					for _, v in list do
						E.FireAll(v)
					end
				end
				sim.Step(2)
			end
			local sizes, checksum = {}, {}
			for i, b in frames do
				sizes[i] = buffer.len(b)
				if mode == "Off" then
					local x = 0
					for j = 0, buffer.len(b) - 1 do
						x = (x * 257 + buffer.readu8(b, j)) % 4294967291
					end
					checksum[i] = x
				end
			end
			local d = sim.ServerNet.Stats().Definitions["LatestRunControls.E"]
			expect(#heard > 7).toBe(true)
			return { heard, sizes, checksum, d.Sent, d.BytesOut, d.Dropped }
		end
		expect(collect(true)).toEqual(collect(false))
	end)
end
it("selects the most recent surviving group as subscriptions change", function()
	local sim = track.Loopback(B, { Mode = "Off", Players = 3 })
	local p = sim.Players[1]
	local V = sim.Server.M
	local groups = {}
	V.Set({ 99 })
	for i = 1, 17 do
		local g = sim.ServerNet.Group("G" .. i)
		g:Add(p)
		groups[i] = g
		V.SetForGroup(g, { i })
	end
	local function verify(n)
		sim.Step(2)
		expect({ V.GetFor(p)[1], sim.As(p).M.Get()[1] }).toEqual({ n, n })
	end
	verify(17)
	V.SetFor(p, { 34 })
	groups[17]:Destroy()
	groups[16]:Remove(p)
	verify(34)
	V.ClearFor(p)
	verify(15)
	V.PatchForGroup(groups[1], { 123 })
	verify(123)
	groups[1]:Destroy()
	verify(15)
	for i = 2, 15 do
		groups[i]:Clear()
	end
	verify(99)
	groups[16]:Add(p)
	verify(16)
end)
it("keeps the lower median across equal, empty and shrinking mixed populations", function()
	local Budget = require(RS.Packages.Signet.Sched.Budget)
	local Bucket = require(RS.Packages.Signet.Gate.Bucket)
	for _, n in { 95, 100, 2, 0, 7, 9, 16, 30, 1, 50, 5, 4, 0, 2 } do
		local entries, sessions = {}, {}
		for i = 1, n do
			local b = Bucket.New(i, 1000, 0)
			b.Tokens = if n % 5 == 0 then 100 - i * 0.25 else ((i * 11) % 23) - 10
			sessions[i] = { State = "Est", Bucket = b }
			table.insert(entries, b.Tokens + i * 0.25)
		end
		sessions[n + 1] = { State = "Quarantined", Bucket = Bucket.New(0, 0, 0) }
		table.sort(entries)
		local rt = { Sched = {}, Sessions = sessions }
		Budget.InitRuntime(rt)
		expect(Budget.MedianEstAvailable(rt, 0.25)).toBe(entries[(n + 1) // 2] or math.huge)
	end
end)
