--!nonstrict
-- OneDatagram.spec plays each seeded game twice to compare datagram order for each
-- player, balances, counters and logs.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Harness = require(script.Parent.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local CryptoLink = require(Signet.Core.CryptoLink)
local Log = require(Signet.Features.Log)

local Net = Harness.Net
local t = Net.T
local inside: (() -> ())? = nil -- action during Wrapped conversion

local Spot = t.Struct({ x = t.F32, y = t.F32 })
local fields: { [string]: any } = {
	Puff = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Shot = Net.ToClient({ from = t.Vector3(t.F24), to = t.Vector3(t.F24), weapon = t.U8 }, { Delivery = "Unreliable" }),
	Slow = Net.ToClient(Spot, { Delivery = "Unreliable", Priority = "Low" }),
	Part = Net.ToClient({ part = t.Optional(t.AnyInstance), n = t.U8 }, { Delivery = "Unreliable" }),
	Any = Net.ToClient(t.Unknown(64), { Delivery = "Unreliable" }),
	Big = Net.ToClient(t.Buffer(940), { Delivery = "Unreliable" }),
	List = Net.ToClient(t.Array(t.U16, 2000), { Delivery = "Unreliable", Chunk = true }),
	Wrapped = Net.ToClient(
		t.Wrap(t.U8, function(v)
			local act = inside
			if act ~= nil then
				inside = nil
				act()
			end
			return v
		end, function(v)
			return v
		end),
		{ Delivery = "Unreliable" }
	),
	Twin = Net.ToClient(t.U16, { Delivery = "Unordered" }),
	Look = Net.ToClient(t.U16, { Delivery = "Latest", Priority = "High" }),
	Unit = Net.ToClient({ id = t.U8, at = Spot }, { Delivery = "Latest", LatestKey = "id" }),
	Kept = Net.ToClient({ id = t.U8, at = Spot }, { Delivery = "Latest", LatestKey = "id", Refresh = 0.2 }),
	Held = Net.ToClient({ part = t.AnyInstance, n = t.U8 }, { Delivery = "Latest", Priority = "Low" }),
	Hit = Net.ToClient(t.U16),
	Pack = Net.ToClient(t.Buffer(3000), { Priority = "Bulk" }),
	Coins = Net.Value(t.U32),
}
-- With 130 members some ids need two bytes.
for k = 1, 130 do
	fields[`N{k}`] = Net.ToClient(t.U8, { Delivery = "Unreliable" })
end
local Bundle = Net.Define("DatagramGame", fields)
local Extra = Net.Define("DatagramGameExtra", {
	Tip = Net.ToClient(t.U8, { Delivery = "Unreliable" }),
	Mark = Net.ToClient(t.U8, { Delivery = "Latest", Refresh = 0.3 }),
}, { Audience = "Granted" })
local HEARD = { "Puff", "Shot", "Part", "Any", "Big", "List", "Wrapped", "Twin", "Look", "Unit", "Kept", "Hit", "N7" }

local function text(v: any): string
	if typeof(v) == "Instance" then
		return v.Name
	end
	if type(v) == "table" then
		local out = {}
		for k, x in v do
			table.insert(out, `{k}={text(x)}`)
		end
		table.sort(out)
		return `\{{table.concat(out, " ")}}`
	end
	return if type(v) == "buffer" then `{buffer.len(v)} B` else tostring(v)
end

local Game = {}

--- Plays one game. The poor game limits bandwidth and raises lets sends and seals fail.
--- In acts a remote call or encoder can send and flush. In joins players can join,
--- leave and lose a define.
function Game.Play(track: any, seed: number, mode: string, kind: string): ({ string }, number)
	local x = seed
	local function rnd(n: number): number
		x = (x * 1103515245 + 12345) % 2147483648
		return x // 65536 % n + 1
	end
	local at: { [any]: any } = {}
	local server: any = {
		PlayerPosition = function(p)
			return at[p]
		end,
	}
	if kind == "poor" then
		server.OutboundBytesPerSecond, server.OutboundBurst = 4000 + 1000 * rnd(4), 1500 + 500 * rnd(5)
	end
	local sim = track.Loopback(Bundle, {
		Mode = if mode == "Off" then "Off" else "Integrity",
		Players = 4,
		Seed = seed,
		Defines = { Extra },
		Config = {
			Server = server,
			Profile = {
				ServerToClient = if mode == "Signed" or mode == "Blake3" then "Signed" else nil,
				Mac = if mode == "Blake3" then "Blake3" else nil,
			},
		},
	})
	sim.Step(4)
	local rt, S, N = Harness.Server(sim), sim.Server, sim.ServerNet
	rt.Studio = false
	local extra = sim.ServerOf(Extra)
	local names: { [any]: string }, logs: { [string]: { string } } = {}, { all = {} }
	local function note(who: any, line: string)
		table.insert(logs[names[who] or "all"], line)
	end
	local function meet(p: any)
		local name = `P{#names + 1}`
		table.insert(names :: any, name)
		names[p], logs[name] = name, {}
		at[p] = Vector3.new(rnd(100), 0, rnd(100))
		for _, member in HEARD do
			sim.As(p)[member].On(function(v)
				note(p, `heard {member} {text(v)}`)
			end)
		end
	end
	-- Table iteration can depend on player addresses. Visit players in join order so
	-- both runs agree.
	local ordered = {
		__iter = function(players: any)
			local list = {}
			for p in next, players do
				table.insert(list, p)
			end
			table.sort(list, function(a, b)
				return (names[a] or "") < (names[b] or "")
			end)
			local i = 0
			return function()
				i += 1
				return list[i], players[list[i]]
			end
		end,
	}
	setmetatable(rt.Sessions, ordered)
	for _, p in sim.Players do
		meet(p)
	end
	local connection = Log.OnLog(function(record)
		-- FLUSH_ERROR appears once per process, so only the first game would see it.
		if record.Code ~= "FLUSH_ERROR" then
			note(nil, `{record.Code} {record.Level}`)
		end
	end)
	local group = N.Group("Reds")
	setmetatable((group :: any)._Members, ordered)
	group:Add(sim.Players[1])
	group:Add(sim.Players[3])

	local function player(): any
		return sim.Players[rnd(#sim.Players)]
	end
	local function send(member: any, value: any)
		local k = rnd(6)
		if k <= 2 then
			member.FireFilter(N.Near(at[player()], 10 * rnd(12), if rnd(3) == 1 then player() else nil), value)
		elseif k == 3 then
			member.FireGroup(group, value)
		elseif k == 4 then
			member.FireList({ player(), player() }, value)
		elseif k == 5 then
			member.FireExcept(player(), value)
		else
			member.Fire(player(), value)
		end
	end
	local function spot()
		return { x = rnd(9), y = rnd(9) }
	end
	local deep = 0
	local act: () -> ()
	act = function()
		local k = rnd(26)
		if k <= 3 then
			send(S.Puff, rnd(255))
		elseif k <= 6 then
			send(S.Shot, { from = Vector3.new(rnd(50), 1, 2), to = Vector3.new(3, rnd(50), 4), weapon = rnd(5) })
		elseif k == 7 then
			send(S.Slow, spot())
		elseif k <= 9 then
			send(S.Part, { part = if rnd(3) > 1 then workspace else nil, n = rnd(9) })
		elseif k == 10 then
			local value: any = {}
			for i = 1, rnd(60) do
				value[i] = rnd(99)
			end
			send(S.Any, value)
		elseif k == 11 then
			send(S.Big, buffer.create(if rnd(2) == 1 then 880 + rnd(60) else rnd(400)))
		elseif k == 12 then
			send(S.List, table.create(if rnd(4) == 1 then 600 * rnd(3) else rnd(40), 7))
		elseif k == 13 then
			if kind == "acts" and deep < 2 then
				deep += 1
				inside = if rnd(3) == 1 then N.Flush else act
				send(S.Wrapped, rnd(9))
				inside = nil
				deep -= 1
			else
				send(S.Wrapped, rnd(9))
			end
		elseif k == 14 then
			send(S.Twin, rnd(999))
		elseif k == 15 then
			send(S.Look, rnd(999))
		elseif k == 16 then
			for _ = 1, rnd(if rnd(4) == 1 then 90 else 5) do
				send(S.Unit, { id = rnd(100), at = spot() })
			end
		elseif k == 17 then
			send(S.Kept, { id = rnd(4), at = spot() })
		elseif k == 18 then
			send(S.Held, { part = workspace, n = rnd(9) })
		elseif k <= 20 then
			send(S.Hit, rnd(999))
		elseif k == 21 then
			send(S.Pack, buffer.create(rnd(3000)))
		elseif k == 22 then
			S.Coins.SetFor(player(), rnd(9))
		elseif k == 23 then
			S[if rnd(2) == 1 then "Puff" else "Look"].FireAll(rnd(200))
			S.Kept.FireAll({ id = rnd(4), at = spot() })
		elseif k == 24 then
			send(S[`N{rnd(130)}`], rnd(9))
		elseif k == 25 then
			send(extra.Tip, rnd(9))
			send(extra.Mark, rnd(9))
		else
			N.Flush()
		end
	end

	local transport, calls = rt.Transport, 0
	local fire = transport.FireClient
	transport.FireClient = function(lane, p, frame, ...)
		local hex = string.gsub(buffer.tostring(frame), ".", function(c)
			return string.format("%02x", string.byte(c))
		end)
		calls += if lane == "U" then 1 else 0
		note(p, `{lane} {select("#", ...)} {hex}`)
		if kind == "raises" and rnd(150) == 1 then
			error("no way", 0)
		elseif kind == "acts" and deep < 2 and rnd(12) == 1 then
			deep += 1
			act()
			if rnd(2) == 1 then
				N.Flush()
			end
			deep -= 1
		end
		return fire(lane, p, frame, ...)
	end
	local frames: any = CryptoLink.Frame
	local seal = frames.Seal
	if kind == "raises" then
		frames.Seal = function(crypto, tx, profile, dgram, ...)
			if dgram and rnd(150) == 1 then
				error("no seal", 0)
			end
			return seal(crypto, tx, profile, dgram, ...)
		end
	end
	local ok, err = pcall(function()
		for step = 1, 70 do
			if kind == "joins" and rnd(8) == 1 then
				local k = rnd(4)
				if k == 1 and #sim.Players < 6 then
					meet(sim.AddPlayer({ LoadDelay = rnd(3) / 20 }))
				elseif k == 2 and #sim.Players > 3 then
					sim.RemovePlayer(sim.Players[1])
				elseif k == 3 then
					N.Server.Grant(player(), "DatagramGameExtra")
				else
					N.Server.Revoke(player(), "DatagramGameExtra")
				end
			end
			for _ = 1, rnd(6) - 1 do
				act()
			end
			local walker = player()
			at[walker] = Vector3.new(rnd(100), 0, rnd(100))
			-- Exhaust the reserve too.
			if kind == "poor" then
				for i, p in sim.Players do
					S.Big.Fire(p, buffer.create(if i <= 2 then 780 + rnd(160) else 200 * i))
				end
				if rnd(12) == 1 then
					N.Server.SetBudget(walker, 3000 + 1000 * rnd(9))
				end
			end
			sim.Run(1 / 60)
			for _, p in sim.Players do
				local session, ps = rt.Sessions[p], rt.PlayerStates[p]
				if session ~= nil and session.Bucket ~= nil and ps ~= nil then
					local main, reserve = session.Bucket, session.Reserve
					local meta = rt.Sched.Datagram.Meta[session.Latest]
					local waits = if meta ~= nil then #meta.Pending[1] + #meta.Pending[2] + #meta.Pending[3] else 0
					local over = meta ~= nil and meta.Over
					note(
						p,
						`{step}: {main.Tokens} {main.Last} {reserve.Tokens} {ps.BytesOut} {session.Dgram.Count} {waits} {over}`
					)
				end
			end
		end
		sim.Run(2)
	end)
	transport.FireClient, frames.Seal, inside = fire, seal, nil
	connection:Disconnect()
	if not ok then
		error(err, 0)
	end
	local out = {}
	for name, lines in logs do
		if name == "all" then
			table.sort(lines)
		end
		table.insert(out, `{name}: {table.concat(lines, "\n")}`)
	end
	for _, ms in rt.Members do
		local stats = ms.Stats
		if stats.Sent > 0 then
			table.insert(out, `{ms.FullName} {stats.Sent} {stats.BytesOut} {text(stats._Reasons or {})}`)
		end
	end
	for lane, counts in rt.Stats.Lanes do
		table.insert(out, `{lane} {counts.FramesOut} {counts.BytesOut}`)
	end
	table.insert(out, `shed {rt.Stats.Security.DgramShed}`)
	table.sort(out)
	return out, calls
end

return Game
