--!nonstrict
-- Copying a client run in bulk must give the same result as appending
-- each record separately.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Frames = require(Signet.Sched.Frames)
local Stream = require(Signet.Sched.Stream)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

-- The low bits of this generator repeat after a short period, so draw
-- from the high bits.
local function rng(seed: number)
	local state = seed * 7919 + 17
	return function(lo: number, hi: number): number
		state = (state * 1103515245 + 12345) % 2147483648
		return lo + math.floor(state * (hi - lo + 1) / 2147483648)
	end
end

local function show(v): string
	if type(v) ~= "table" then
		return tostring(v)
	end
	local keys = {}
	for key in v do
		table.insert(keys, tostring(key))
	end
	table.sort(keys)
	local out = {}
	for _, key in keys do
		table.insert(out, key .. "=" .. show(if v[key] == nil then v[tonumber(key)] else v[key]))
	end
	return "{" .. table.concat(out, ",") .. "}"
end

-- The reference loop scans and copies one record at a time.
local copyRun = Stream.CopyRun
local function perRecord(rt, src, k: number, last: number, room: number): (number, number)
	local ends, refEnds = src.Ends, src.RefEnds
	local start = if k == 1 then 0 else ends[k - 1]
	local r0 = if k == 1 then 0 else refEnds[k - 1]
	local j, at = k, start
	while j <= last do
		local e = ends[j]
		if src.Member[j] ~= src.Member[k] or refEnds[j] ~= r0 or src.Gen[j] ~= 0 or e - at > room then
			break
		end
		room, at = room - (e - at), e
		j += 1
	end
	for i = k, j - 1 do
		copyRun(src, i, rt.Sched.Pay, rt.Frame, rt.Sched.Run)
	end
	return j - k, at - start
end

describe("the client flush's run copy", function()
	-- Stream needs only a member's id bytes and name.
	local MEMBERS = {
		{ Id = { 5 }, Name = "A" },
		{ Id = { 6 }, Name = "B" },
		{ Id = { 0x85, 0x02 }, Name = "W" },
		{ Id = { 0x85, 0x03 }, Name = "X" },
		{ Id = { 0, Const.Ctrl.RpcRes }, Name = "Reply" },
		-- One member can change ids within a run.
		{ Id = { 7 }, Alt = { 8 }, Name = "Y" },
	}

	-- Each run belongs to one member. Most bodies take 0 to 6 bytes, with some taking
	-- 50 to 300 bytes.
	local function queue(seed: number)
		local roll = rng(seed)
		local src = Stream.New()
		local tmp = buffer.create(400)
		local refs = { "r1", "r2" }
		local count = roll(4, 500)
		while src.Count < count do
			local member = MEMBERS[roll(1, #MEMBERS)]
			-- Only some runs include generic charges and refs so the others can stay
			-- long and uninterrupted.
			local noisy = roll(1, 3) == 1
			for _ = 1, if roll(1, 5) == 1 then roll(200, 600) else roll(1, 12) do
				local c = 0
				for _, byte in if member.Alt ~= nil and roll(1, 8) == 1 then member.Alt else member.Id do
					buffer.writeu8(tmp, c, byte)
					c += 1
				end
				for _ = 1, if roll(1, 30) == 1 then roll(50, 300) else roll(0, 6) do
					buffer.writeu8(tmp, c, roll(0, 255))
					c += 1
				end
				local gen = if noisy and roll(1, 12) == 1 then roll(1, 40) else 0
				local refN = if noisy and roll(1, 25) == 1 then roll(1, 2) else 0
				local prio = if roll(1, 6) == 1 then Const.Prio.Low else Const.Prio.Normal
				Stream.AppendRaw(src, tmp, 0, c, refs, refN, prio, member, roll(1, 99), gen)
			end
		end
		return src
	end

	-- The head record fits. A different member or the space, heap or event
	-- limit can end the run.
	local function place(seed: number, src)
		local roll = rng(seed + 100000)
		local k = roll(1, src.Count)
		while k < src.Count and (src.Gen[k] ~= 0 or src.RefEnds[k] ~= Stream.RefStart(src, k)) do
			k += 1
		end
		local last = math.min(src.Count, k - 1 + roll(1, if roll(1, 2) == 1 then 600 else 12))
		local room = src.Ends[k] - Stream.Start(src, k) + (if roll(1, 3) == 1 then roll(0, 400) else 1e9)
		local dst = Stream.New(({ 16, 64, 256, 4096, 65536 })[roll(1, 5)])
		local run = { On = true, N = 0, At = 0, Id = 0, Id2 = 0, Last = 0, CountAt = 0 }
		-- Prefill the destination so a copied run can continue an existing one.
		local before = math.min(k - 1, if roll(1, 3) == 1 then roll(0, 300) else roll(0, 6))
		for i = k - before, k - 1 do
			copyRun(src, i, dst, 50, run)
		end
		local pick = roll(1, 8)
		if pick == 1 then
			local live = buffer.create(2) -- LIVE control record [0][LIVE]
			buffer.writeu8(live, 1, Const.Ctrl.Live)
			Stream.AppendRaw(dst, live, 0, 2, nil, 0, Const.Prio.Normal, nil, 50, 0)
		elseif pick == 2 then
			run.N = 0
		end
		return k, last, room, { Sched = { Pay = dst, Run = run }, Frame = 70 }
	end

	-- Compare both the frame bytes and the bookkeeping used by the next append.
	local FIELDS = { "N", "Cap", "Hwm", "Count", "RefN", "RefCommitted" }
	local RUN = { "N", "At", "Id", "Id2", "Last", "CountAt" }
	local ARRAYS = { "Ends", "RefEnds", "Prio", "Born", "Member", "Gen" }
	local function differ(got, gotRun, want, wantRun): string?
		local a, b = buffer.readstring(got.Buf, 0, got.N), buffer.readstring(want.Buf, 0, want.N)
		if a ~= b then
			local at = 1
			while string.byte(a, at) == string.byte(b, at) do
				at += 1
			end
			return `{#a} bytes, the first {at - 1} the same (want {#b})`
		end
		for _, key in FIELDS do
			if got[key] ~= want[key] then
				return `{key} {got[key]} (want {want[key]})`
			end
		end
		for _, key in RUN do
			if gotRun[key] ~= wantRun[key] then
				return `run.{key} {gotRun[key]} (want {wantRun[key]})`
			end
		end
		for _, key in ARRAYS do
			local x, y = got[key], want[key]
			for kk = 1, want.Count do
				if x[kk] ~= y[kk] then
					return `{key}[{kk}] {show(x[kk])} (want {show(y[kk])})`
				end
			end
		end
		return nil
	end

	for first = 1, 3000, 1000 do
		it(`takes and leaves every frame as the scan and CopyRun per record do, seeds {first}-{first + 999}`, function()
			local edges = { Grow = 0, Continue = 0, Fold = 0, Split = 0, Wide = 0, Reply = 0, Long = 0 }
			local cuts = { Member = 0, Refs = 0, Gen = 0, Room = 0, Bound = 0 }
			for seed = first, first + 999 do
				local src = queue(seed)
				local k, last, room, rt = place(seed, src)
				if src.Gen[k] ~= 0 or src.RefEnds[k] ~= Stream.RefStart(src, k) then
					-- Frames.DrainReliable would skip this head too.
					continue
				end
				local dst, run = rt.Sched.Pay, rt.Sched.Run
				local member = src.Member[k]
				local continues = run.N > 0 and run.Last == dst.Count and dst.Member[dst.Count] == member
				local folded = continues and run.CountAt > 0
				local m, bytes = perRecord(rt, src, k, last, room)
				local _, _, _, rt2 = place(seed, src)
				local dst2, run2 = rt2.Sched.Pay, rt2.Sched.Run
				local cap = dst2.Cap
				local m2, bytes2 = Frames.CopyRunMany(rt2, src, k, last, room)
				local wrong = if m2 ~= m or bytes2 ~= bytes
					then `took {m2} records, {bytes2} B (want {m}, {bytes} B)`
					else differ(dst2, run2, dst, run)
				if wrong ~= nil then
					expect(`seed {seed} (k {k}, last {last}): {wrong}`).toBe(
						`seed {seed} (k {k}, last {last}): the same`
					)
				end
				-- Record which limit ends the run.
				local j = k + m
				if j > last then
					cuts.Bound += 1
				elseif src.Member[j] ~= member then
					cuts.Member += 1
				elseif src.RefEnds[j] ~= src.RefEnds[j - 1] then
					cuts.Refs += 1
				elseif src.Gen[j] ~= 0 then
					cuts.Gen += 1
				else
					cuts.Room += 1
				end
				-- Track which boundary cases the comparison covers.
				if dst2.Cap > cap then
					edges.Grow += 1
				end
				if continues then
					edges.Continue += 1
				end
				if folded then
					edges.Fold += 1
				end
				local same = 0
				for i = k, j - 1 do
					same = if i > k and src.Member[i] == src.Member[i - 1] then same + 1 else 1
					if same == 256 and member.Name ~= "Reply" then
						edges.Split += 1
					end
				end
				if member.Name == "W" or member.Name == "X" then
					edges.Wide += 1
				elseif member.Name == "Reply" then
					edges.Reply += 1
				end
				if m >= 100 then
					edges.Long += 1
				end
			end
			for edge, n in edges do
				if n < 5 then
					expect(`{edge}: {n} cases`).toBe(`{edge}: 5 or more cases`)
				end
			end
			for cut, n in cuts do
				if n < 5 then
					expect(`cut by {cut}: {n} cases`).toBe(`cut by {cut}: 5 or more cases`)
				end
			end
		end)
	end

	-- Each seed and mode gets one simulation. Compare every client frame, delivery,
	-- call answer and violation from the scripted workload.
	local LOOSE = { PerSecond = 65535, Burst = 65535 }
	local Bundle = Net.Define("IntegrationBurstRun", {
		Tap = Net.ToServer(t.U8, { RateLimit = LOOSE }),
		Note = Net.ToServer(t.U16, { RateLimit = LOOSE }),
		Say = Net.ToServer(t.String(16), { RateLimit = LOOSE }),
		Spot = Net.ToServer(t.Instance.BasePart, { RateLimit = LOOSE }),
		Slow = Net.ToServer(t.U8, { RateLimit = LOOSE, Priority = "Low" }),
		Any = Net.ToServer(t.Unknown(), { RateLimit = LOOSE, AllowUnknown = true }),
		Big = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload" }),
		Shout = Net.ToServer(t.U8, { RateLimit = LOOSE, Delivery = "Unreliable" }),
		Pos = Net.ToServer({ id = t.U8, x = t.F32 }, { RateLimit = LOOSE, Delivery = "Latest", LatestKey = "id" }),
		Ask = Net.Call(t.U8, t.U8, { RateLimit = LOOSE, InFlight = 16 }),
		Get = Net.CallClient(t.U8, t.U8),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments
		Pair = Net.ToServerArgs(function(a: number, b: number) end, { Hot = true, RateLimit = LOOSE })(t.U8, t.F32),
	})
	local wideDefs = {}
	for i = 1, 130 do
		wideDefs[string.format("W%03d", i)] = Net.ToServer(t.U8, { RateLimit = LOOSE })
	end
	local Wide = Net.Define("IntegrationBurstRunWide", wideDefs)

	local parts
	local function arena()
		if parts == nil then
			local folder = Instance.new("Folder")
			folder.Name = "BurstRunArena"
			folder.Parent = workspace
			parts = {}
			for i = 1, 6 do
				local part = Instance.new("Part")
				part.Name = "P" .. i
				part.Parent = folder
				parts[i] = part
			end
		end
		return parts
	end

	local function workload(seed: number, mode: string)
		local roll = rng(seed)
		local limits = {
			RelFps = 60,
			RelFpsBurst = 600,
			RelBps = 4194304,
			RelBpsBurst = 8388608,
			EventsPerFrame = if roll(1, 3) == 1 then roll(3, 40) else 256,
			EventsPerSecond = 65535,
			EventsBurst = 65535,
			HeapPerSecond = if roll(1, 3) == 1 then roll(200, 4000) else 16777216,
			HeapBurst = if roll(1, 3) == 1 then roll(400, 3000) else 67108864,
			RpcInFlightTotal = 64,
		}
		local config = {
			Server = {
				Limits = limits,
				MemoryCeiling = 67108864,
				BacklogSoft = 8388608,
				BacklogHard = 33554432,
				OutboundBytesPerSecond = 8388608,
				OutboundBurst = 16777216,
			},
		}
		local sim = track.Loopback(Bundle, { Players = 1, Seed = 7, Mode = mode, Config = config, Defines = { Wide } })
		local player = sim.Players[1]
		local log, frames, batches = {}, {}, 0
		local transport = sim._ClientRuntime(player).Transport
		local fire = transport.FireServer
		transport.FireServer = function(lane, frame, ...)
			if typeof(frame) == "buffer" then
				table.insert(frames, lane .. ":" .. buffer.tostring(frame))
			end
			return fire(lane, frame, ...)
		end
		local S = sim.Server
		for _, key in { "Tap", "Note", "Say", "Slow", "Shout" } do
			S[key].On(function(_, v)
				table.insert(log, key .. ":" .. tostring(v))
			end)
		end
		S.Spot.On(function(_, p)
			table.insert(log, "Spot:" .. (if p then p.Name else "nil"))
		end)
		S.Any.On(function(_, v)
			table.insert(log, "Any:" .. show(v))
		end)
		S.Big.On(function(_, b)
			table.insert(log, "Big:" .. buffer.len(b) .. ":" .. buffer.readu8(b, buffer.len(b) - 1))
		end)
		S.Pos.On(function(_, v)
			table.insert(log, "Pos:" .. show(v))
		end)
		S.Pair.On(function(_, a, b)
			table.insert(log, "Pair:" .. a .. ":" .. b)
		end)
		S.Ask.Handle(function(_, v)
			return (v + 1) % 256
		end)
		sim.ServerOf(Wide).W130.On(function(_, v)
			table.insert(log, "W:" .. v)
		end)
		local C = sim.As(player)
		C.Get.Handle(function(v)
			return (v * 3) % 256
		end)
		local W = sim.AsOf(Wide, player).W130
		local answers = {}
		local function ask(label: string, call, ...)
			local idx = #answers + 1
			answers[idx] = false
			local args = table.pack(...)
			sim.Spawn(function()
				answers[idx] = label .. show(table.pack(call(table.unpack(args, 1, args.n))))
			end)
		end
		local spots = arena()
		-- Keep Big within the Upload burst of four to avoid drops and warnings.
		local bigs = 0
		for _ = 1, roll(4, 12) do
			for _ = 1, roll(1, 6) do
				local kind = roll(1, 14)
				local n = if roll(1, 4) == 1 then roll(100, 600) else roll(1, 12)
				for i = 1, n do
					local v = roll(0, 255)
					if kind == 1 then
						C.Tap.Fire(v)
					elseif kind == 2 then
						C.Note.Fire(v * 200)
					elseif kind == 3 then
						C.Say.Fire(string.rep("s", roll(0, 16)))
					elseif kind == 4 then
						C.Spot.Fire(spots[roll(1, 6)])
					elseif kind == 5 then
						C.Slow.Fire(v)
					elseif kind == 6 then
						C.Any.Fire(if roll(1, 2) == 1 then { 1, 2, roll(1, 9) } else "u" .. v)
					elseif kind == 7 and i <= 2 and bigs < 4 then
						bigs += 1
						local b = buffer.create(roll(1000, 29000))
						buffer.writeu8(b, buffer.len(b) - 1, v)
						C.Big.Fire(b)
					elseif kind == 8 and i <= 12 then
						ask("Ask", C.Ask.Try, v)
					elseif kind == 9 then
						W.Fire(v)
					elseif kind == 10 then
						C.Shout.Fire(v)
					elseif kind == 11 then
						C.Pos.Fire({ id = roll(1, 8), x = v * 0.5 })
					elseif kind == 12 and i <= 40 then
						-- CallClient replies queue together as records of one member.
						ask("Get", S.Get.Try, player, v)
					else
						C.Pair.Fire(v, i * 0.5)
					end
				end
			end
			sim.Step(1)
		end
		sim.Step(30)
		for _, frame in frames do
			if string.find(frame, "\0\14", 1, true) then
				batches += 1
			end
		end
		table.insert(log, "violations:" .. #sim.Violations(player))
		for i, a in answers do
			table.insert(log, "Answer" .. i .. ":" .. tostring(a))
		end
		return frames, log, batches
	end

	-- The reference scans and calls CopyRun per record. Restore CopyRunMany even if the
	-- workload fails.
	local function reference(seed: number, mode: string)
		local many = Frames.CopyRunMany
		Frames.CopyRunMany = perRecord
		local ok, frames, log, batches = pcall(workload, seed, mode)
		Frames.CopyRunMany = many
		if not ok then
			error(frames, 0)
		end
		return frames, log, batches
	end

	for _, mode in Harness.Modes do
		for first = 1, 30, 5 do
			it(
				`sends the per-record copy's frames, deliveries and answers in {mode}, seeds {first}-{first + 4}`,
				function()
					local many = Frames.CopyRunMany
					local calls, records = 0, 0
					-- Check that the workloads cover the lanes, fragmented buffers,
					-- Unreliable, Latest, calls and replies.
					local seen = {
						["R:"] = 0,
						["U:"] = 0,
						Big = 0,
						Shout = 0,
						Pos = 0,
						AskOk = 0,
						GetOk = 0,
						Batch = 0,
						CutRoom = 0, -- room runs out with more of this member queued
						CutBound = 0, -- event or heap limit with more of this member queued
					}
					for seed = first, first + 4 do
						local want, wantLog, batches = reference(seed, mode)
						seen.Batch += batches
						for _, frame in want do
							local lane = string.sub(frame, 1, 2)
							seen[lane] = (seen[lane] or 0) + 1
						end
						for _, line in wantLog do
							local kind = string.match(line, "^(%a+):")
							local call, answer = string.match(line, "^Answer%d+:(%a+)(.*)$")
							if kind ~= nil and seen[kind] ~= nil then
								seen[kind] += 1
							elseif
								call ~= nil and (string.find(answer, "^{1=true") or string.find(answer, "Ok=true"))
							then
								seen[call .. "Ok"] += 1
							end
						end
						Frames.CopyRunMany = function(rt, src, k, last, room)
							local m, bytes = many(rt, src, k, last, room)
							calls += 1
							records += m
							local j = k + m
							if
								src.Member[j] == src.Member[k]
								and src.RefEnds[j] == src.RefEnds[j - 1]
								and src.Gen[j] == 0
							then
								local key = if j > last then "CutBound" else "CutRoom"
								seen[key] += 1
							end
							return m, bytes
						end
						local ok, got, gotLog = pcall(workload, seed, mode)
						Frames.CopyRunMany = many
						if not ok then
							error(got, 0)
						end
						expect(#got).toBe(#want)
						for i, frame in want do
							if got[i] ~= frame then
								expect(`seed {seed}, frame {i}: {#got[i]} B`).toBe(
									`seed {seed}, frame {i}: {#frame} B, the same`
								)
							end
						end
						expect(#gotLog).toBe(#wantLog)
						for i, line in wantLog do
							if gotLog[i] ~= line then
								expect(`seed {seed}, delivery {i}: {gotLog[i]}`).toBe(
									`seed {seed}, delivery {i}: {line}`
								)
							end
						end
					end
					expect(calls > 0 and records > 2 * calls).toBe(true)
					for key, n in seen do
						if n == 0 then
							expect(`{key}: none`).toBe(`{key}: reached`)
						end
					end
				end
			)
		end
	end

	it("cuts a burst at 256 events a frame: a BATCH of 255 and a lone record, every value in order", function()
		local limits = { EventsPerFrame = 256, EventsPerSecond = 65535, EventsBurst = 65535 }
		local sim = track.Loopback(Bundle, { Mode = "Integrity", Config = { Server = { Limits = limits } } })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Tap.On(function(_, v)
			table.insert(got, v)
		end)
		-- Packed runs have no BATCH, so an outbound hook keeps these sends on the
		-- general path.
		local conn = sim.ClientNet(alice).Use({
			Name = "Pass",
			Outbound = function()
				return true
			end,
		})
		local up = Harness.CaptureC2S(sim, alice, "R")
		local tap = sim.As(alice).Tap
		for i = 1, 700 do
			tap.Fire(i % 256)
		end
		sim.Step(3)
		local counts = {}
		for _, frame in up do
			if
				buffer.len(frame) > 5
				and buffer.readu8(frame, 1) == 0
				and buffer.readu8(frame, 2) == Const.Ctrl.Batch
			then
				table.insert(counts, buffer.readu8(frame, 4))
			end
		end
		conn:Disconnect()
		expect(counts).toEqual({ 255, 255, 188 })
		expect(#got).toBe(700)
		for i = 1, 700 do
			if got[i] ~= i % 256 then
				expect(`value {i}: {got[i]}`).toBe(`value {i}: {i % 256}`)
			end
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)
end)
