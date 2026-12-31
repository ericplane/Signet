--!nonstrict
-- Each seeded game compares the frames from FireAllEach with those from a
-- FireAll for every value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Harness = require(script.Parent.Harness)
local Internal = ReplicatedStorage.Packages.Signet
local Datagram = require(Internal.Sched.Datagram)
local Fanout = require(Internal.Sched.Fanout)
local Runtime = require(Internal.Runtime)

local Net = Harness.Net
local t = Net.T

local function latest(priority: string?, field: string?, refresh: number?): any
	return {
		Delivery = "Latest",
		LatestKey = field or "id",
		Priority = priority,
		OnInvalid = "Drop",
		Refresh = refresh,
	}
end
local UNRELIABLE = { Delivery = "Unreliable", OnInvalid = "Drop" }
local MOVED = { id = t.U16, seq = t.U16, pos = t.Vector3(), yaw = t.Angle }
local FULL = {
	alive = t.Bool,
	armed = t.Bool,
	health = t.Float(0, 100, 0.5),
	id = t.U32,
	near = t.Vector3(t.F24),
	pose = t.Enum("Idle", "Run", "Jump"),
	speed = t.F16,
	team = t.I8,
}
local WIDE =
	{ id = t.U16, a = t.Vector3(), b = t.Vector3(), c = t.Vector3(), d = t.Vector3(), e = t.Vector3(), f = t.F64 }

local fillers = {}
-- With 140 members some ids need two bytes.
for i = 1, 140 do
	fillers[`Filler{i}`] = Net.ToClient(t.U8, { Delivery = "Latest" })
end
fillers.Z1 = Net.ToClient(t.Struct(MOVED), latest())
fillers.Z2 = Net.ToClient(t.Struct({ id = t.U8, hp = t.U8 }), UNRELIABLE)

local crowd = {
	Moved = Net.ToClient(t.Struct(MOVED), latest()),
	Full = Net.ToClient(t.Struct(FULL), latest("High")),
	Wide = Net.ToClient(t.Struct(WIDE), latest("Low")),
	Small = Net.ToClient(t.Struct({ id = t.U8, hp = t.U8 }), latest()),
	Pose = Net.ToClient(t.Struct({ at = t.F32, n = t.U8 }), latest(nil, "at")),
	Fresh = Net.ToClient(t.Struct(MOVED), latest(nil, nil, 0.2)),
	Named = Net.ToClient(t.Struct({ id = t.U16, name = t.String(12) }), latest()),
	Whole = Net.ToClient(t.Struct(MOVED), { Delivery = "Latest", OnInvalid = "Drop" }),
	Puff = Net.ToClient(t.Struct(MOVED), UNRELIABLE),
	Tick = Net.ToClient(t.Struct({ id = t.U8, hp = t.U8 }), UNRELIABLE),
	Blast = Net.ToClient(t.Struct(WIDE), UNRELIABLE),
	Mark = Net.ToClient(t.U16),
	Note = Net.ToClient(t.U16, { Delivery = "Unreliable" }),
}
local First = Net.Define("CrowdGame", crowd, { Audience = "Everyone" })
local after = table.clone(crowd) -- reload with changed fields
after.Moved = Net.ToClient(t.Struct({ id = t.U16, seq = t.U32, yaw = t.Angle }), latest())
after.Puff = Net.ToClient(t.Struct({ id = t.U16, seq = t.U32 }), UNRELIABLE)
local Again = Net.Define("CrowdGame", after, { Audience = "Everyone" })
-- Keep the fields but change the options on existing slots.
local other = table.clone(crowd)
other.Moved = Net.ToClient(t.Struct(MOVED), latest("High", nil, 0.2))
other.Fresh = Net.ToClient(t.Struct(MOVED), latest("Low"))
local Options = Net.Define("CrowdGame", other, { Audience = "Everyone" })
local Back = Net.Define("CrowdGame", crowd, { Audience = "Everyone" })
local Many = Net.Define("CrowdGameMany", fillers, { Audience = "Everyone" })
local MEMBERS: { string } =
	{ "Moved", "Full", "Wide", "Small", "Pose", "Fresh", "Named", "Whole", "Puff", "Tick", "Blast", "Z1", "Z2" }
-- A flush can take a whole list of these members. Each value can have a distinct seq.
local NUMBERED = { "Moved", "Fresh", "Whole", "Puff", "Z1" }
local POSES = { "Idle", "Run", "Jump" }

local Game = {}

--- Plays one game with FireAllEach when lists is true. With keyed set, each row carries
--- its key as in individual sends. Returns the transcript, the number of values sent as
--- rows and the number of seal errors or log sink calls.
function Game.Play(
	track: any,
	seed: number,
	mode: string,
	kind: string,
	lists: boolean,
	keyed: boolean?
): ({ string }, number, number)
	local x = seed
	local function rnd(n: number): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x // 65536 % n + 1
	end
	local server: any = {}
	-- Both "poor" and "calm" limit bandwidth. In "calm" the game skips unicast sends
	-- and lists above 1,024 keys and allows the queue to drain.
	if kind == "poor" then
		server.OutboundBytesPerSecond, server.OutboundBurst = 4000 * rnd(6), 2000 * rnd(6)
	elseif kind == "calm" then
		server.OutboundBytesPerSecond, server.OutboundBurst = 20000 * rnd(4), 1000 * rnd(6)
	end
	-- The log sink can send during a flush in "warns" and "roomy". Every list fits in
	-- "roomy", "options" and "throws". The last two give each value a fresh seq.
	local throws, warns = kind == "throws", kind == "warns" or kind == "roomy"
	local roomy, numbered = throws or kind == "roomy" or kind == "options", throws or kind == "options"
	local members = if roomy then NUMBERED else MEMBERS
	local serial, happened = 0, 0
	local sim = track.Loopback(First, {
		Mode = mode,
		Players = 2,
		Seed = seed,
		Defines = { Many },
		Config = { Server = server },
	})
	sim.Step(4)
	if warns then
		-- The over-budget window needs a start time above zero.
		sim.Run(7)
	end
	local rt, S = Harness.Server(sim), sim.Server
	rt.Studio = false
	local many = sim.ServerOf(Many)
	local out: { string } = {}
	local function face(member: string): any
		return if string.sub(member, 1, 1) == "Z" then many[member] else S[member]
	end
	local function meet(p: any, name: string)
		for _, member in
			{
				"Moved",
				"Full",
				"Wide",
				"Small",
				"Pose",
				"Fresh",
				"Named",
				"Whole",
				"Puff",
				"Tick",
				"Blast",
				"Mark",
				"Note",
			}
		do
			sim.As(p)[member].On(function(v)
				local parts = {}
				if type(v) == "table" then
					for key, value in v do
						table.insert(parts, `{key}={value}`)
					end
					table.sort(parts)
				end
				table.insert(out, `{name} {member} {if parts[1] then table.concat(parts, " ") else tostring(v)}`)
			end)
		end
	end
	for i, p in sim.Players do
		meet(p, `P{i}`)
	end
	local came = #sim.Players

	local taken, rows = 0, (Fanout :: any).Rows
	if rows ~= nil then
		(Fanout :: any).Rows = function(sender, ms, ...)
			if keyed then
				rows(sender, ms, {}, 0) -- build the member's plan
				if ms.SendPlan.Rows then
					ms.SendPlan.Rows.Key = nil
				end
			end
			local n = rows(sender, ms, ...)
			taken += n
			return n
		end
	end
	local transport = rt.Transport
	local fireAll = transport.FireAllClients
	transport.FireAllClients = function(lane, frame, ...)
		local hex = string.gsub(buffer.tostring(frame), ".", function(c)
			return string.format("%02x", string.byte(c))
		end)
		table.insert(out, `{rt.Frame} {lane} {hex}`)
		return fireAll(lane, frame, ...)
	end

	local function value(member: string, id: number): any
		local seq = rnd(60000)
		if numbered then
			serial += 1
			seq = serial
		end
		local v: any
		if member == "Full" then
			v = {
				alive = rnd(2) == 1,
				armed = rnd(2) == 1,
				health = rnd(200) / 2,
				id = id * 70000,
				near = Vector3.new(rnd(900) / 7, 0, -rnd(900) / 7),
				pose = POSES[rnd(3)],
				speed = rnd(99) / 8,
				team = rnd(255) - 128,
			}
		elseif member == "Wide" or member == "Blast" then
			local at = Vector3.new(id, seq, 0.5)
			v = { id = id, a = at, b = at, c = -at, d = at, e = at, f = seq / 7 }
		elseif member == "Small" or member == "Tick" or member == "Z2" then
			v = { id = id % 256, hp = seq % 256 }
		elseif member == "Pose" then
			v = { at = id / 8, n = seq % 256 }
		elseif member == "Named" then
			v = { id = id, name = string.rep("n", seq % 12) }
		else
			v = { id = id, seq = seq, pos = Vector3.new(seq / 8, id, -seq), yaw = seq / 999 - 20 }
		end
		if rnd(250) == 1 then
			-- Only a name can accept the string. No field accepts NaN.
			v[next(v) :: any] = if rnd(2) == 1 then 0 / 0 else "no"
		elseif rnd(250) == 1 then
			setmetatable(v, { __index = {} })
		elseif rnd(250) == 1 then
			v.id = nil
		end
		return v
	end
	local function list(member: string): { any }
		local made = {}
		local k, from = rnd(8), if rnd(3) == 1 then rnd(300) else 1
		local n = if k == 1
			then rnd(9)
			elseif k == 2 and kind ~= "calm" and not (roomy or warns) then 200 + rnd(1000)
			else 8 + rnd(120)
		local id = from
		for i = 1, n do
			made[i] = value(member, id)
			id += if k == 3 then rnd(3) else 1
		end
		if k == 4 then -- arbitrary key order
			for i = n, 2, -1 do
				local j = rnd(i)
				made[i], made[j] = made[j], made[i]
			end
		elseif k == 5 then
			made[n] = value(member, from) -- duplicate key
		elseif k == 6 and rnd(4) == 1 then
			for _, v in made do
				v.id = nil
			end
		end
		return made
	end
	local crowds: { [string]: number } = {}
	local function send(member: string, values: { any })
		if lists then
			face(member).FireAllEach(values)
		else
			for _, v in values do
				face(member).FireAll(v)
			end
		end
	end
	local sink = Net.OnLog(function(record)
		if warns and record.Code == "BROADCAST_OVER_BUDGET" then
			happened += 1
			for _ = 1, rnd(3) do
				local member = members[rnd(#members)]
				if rnd(2) == 1 then
					send(member, list(member))
				else
					face(member).FireAll(value(member, rnd(150)))
				end
			end
		end
	end)
	local budget, emit = rt.Sched.Budget, rt.Sched.EmitBroadcast
	if throws then
		rt.Sched.EmitBroadcast = function(...)
			if rnd(12) == 1 then
				happened += 1
				error("a seal raised")
			end
			emit(...)
		end
	end
	local function run(seconds: number)
		local ran, err = pcall(sim.Run, seconds)
		if not ran and not (throws and string.find(tostring(err), "a seal raised", 1, true)) then
			error(err, 0)
		end
	end
	local ok, err = pcall(function()
		for step = 1, 45 do
			-- The next frame charged should trigger a warning.
			if warns and rnd(4) == 1 then
				budget.WindowStart, budget.WindowBytes, budget.WarnedAt = rt.FrameNow - 6, 1e9, -math.huge
			end
			-- Players come and go in "joins". The "reloads" game replaces a define near
			-- the midpoint. The "options" game changes Priority and Refresh and then
			-- restores them.
			if kind == "joins" and rnd(6) == 1 then
				if #sim.Players < 4 then
					came += 1
					meet(sim.AddPlayer({ LoadDelay = rnd(3) / 20 }), `P{came}`)
				else
					sim.RemovePlayer(sim.Players[1])
				end
			elseif kind == "reloads" and step == 20 then
				Runtime.Register(rt, Harness.Internal.BundleRecord(Again))
			elseif kind == "options" and step % 15 == 0 then
				Runtime.Register(rt, Harness.Internal.BundleRecord(if step == 15 then Options else Back))
			end
			for _ = 1, if roomy then rnd(3) - 1 else rnd(5) - 1 do
				local member = members[rnd(#members)]
				local k = rnd(8)
				if k <= 5 then
					local values: { any }
					if crowds[member] ~= nil and rnd(3) > 1 then
						values = {} -- reuse the previous keys
						for id = 1, crowds[member] do
							values[id] = value(member, id)
						end
					elseif rnd(3) == 1 then
						crowds[member] = 8 + rnd(140)
						continue
					else
						values = list(member)
					end
					send(member, values)
				elseif k == 6 then
					for _ = 1, rnd(4) do
						face(member).FireAll(value(member, rnd(150)))
					end
				elseif k == 7 then
					S.Mark.FireAll(step)
					S.Note.FireAll(step)
				elseif kind ~= "calm" and not roomy then
					face(member).Fire(sim.Players[rnd(#sim.Players)], value(member, rnd(150)))
				end
			end
			run(1 / 60)
			if roomy then
				run(1 / 60)
			end
		end
		rt.Sched.EmitBroadcast = emit
		run(1)
		-- After seal errors stop, every member gets a final list.
		if throws then
			for _, member in members do
				local values = {}
				for id = 1, 100 do
					serial += 1
					values[id] = { id = id, seq = serial, pos = Vector3.zero, yaw = 0 }
				end
				send(member, values)
				run(0.1)
			end
		end
		for _ = 1, 60 do
			if kind == "calm" and Datagram.PendingCount(rt, rt.Sched.VLatest) > 0 then
				sim.Run(0.5)
			end
		end
	end)
	sink:Disconnect()
	transport.FireAllClients = fireAll
	if rows ~= nil then
		(Fanout :: any).Rows = rows
	end
	if not ok then
		error(err, 0)
	end
	local totals = {}
	for _, ms in rt.Members do
		local stats = ms.Stats
		if stats.Sent > 0 then
			local drops = {}
			for reason, count in stats.Dropped do
				table.insert(drops, `{reason}={count}`)
			end
			table.sort(drops)
			table.insert(totals, `{ms.FullName} {stats.Sent} {stats.BytesOut} {table.concat(drops, " ")}`)
		end
	end
	table.sort(totals)
	table.move(totals, 1, #totals, #out + 1, out)
	table.insert(out, `shed {rt.Stats.Security.DgramShed}`)
	return out, taken, happened
end

return Game
