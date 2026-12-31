--!nonstrict
-- The Combat example uses simulated player positions for its range guard.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Kit = require(script.Parent.Kit)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Kit.Net
local FakePlayer = Kit.FakePlayer
local t = Net.T

-- ReplicatedStorage/Shared/Net/Combat.luau
local Weapon = t.Enum("sword", "bow", "staff")

local Combat = Net.Define("Combat", {
	Hit = Net.ToServer({
		target = t.Instance.BasePart,
		weapon = Weapon,
		charge = t.Float(0, 1, 1 / 255),
		crit = t.Bool,
	}, { RateLimit = "Action" }),
	Aim = Net.ToServer(t.Vector3(t.Float(-1, 1, 1 / 1024)), { Delivery = "Latest" }),
	Ready = Net.ToServer(t.None),

	Damaged = Net.ToClient({ amount = t.U16, from = t.Optional(t.Player), at = t.Vector3(t.F16) }),
	Snapshot = Net.ToClient(
		t.Array({
			id = t.U16,
			cframe = t.CFrame({ Rotation = "Quat", Bits = 15 }),
			health = t.Int(0, 100),
		}, 40),
		{ Delivery = "Latest", Priority = "High" }
	),
	-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
	Effect = Net.ToClientArgs(function(name: string, at: Vector3) end)(t.String(24), t.Vector3(t.F16)),

	-- replicated state
	Round = Net.Value({ phase = t.Enum("lobby", "play", "end"), endsAt = t.F64 }),

	Ping = Net.Duplex(t.F64, { Delivery = "Unreliable" }),

	-- namespaces
	Ability = {
		Cast = Net.ToServer({ slot = t.Int(1, 4), aim = t.Optional(t.Vector3()) }),
		Cooldowns = Net.ToClient(t.Map(t.Int(1, 4), t.F32, 4)),
	},
})

local track = Kit.Tracker()
afterEach(track.Cleanup)

local dummy = Kit.Part("Dummy", Vector3.new(5, 0, 0))

local function snapshot(tick: number)
	local entities = {}
	for id = 1, 40 do
		table.insert(entities, {
			id = if id == 1 then tick else id,
			cframe = CFrame.new(id, 2, -id),
			health = (id * 7) % 101,
		})
	end
	return entities
end

-- Bind the server script to the sim so the assertions can inspect its bookkeeping.
local function serverScript(sim)
	local combat = sim.Server
	local NetS = sim.ServerNet
	local log = { Accepted = {}, Violations = {}, Casts = {}, Readies = {}, Aims = {} }

	combat.Hit.Guard(function(player, hit, ctx)
		local root = FakePlayer.Position(player)
		return root ~= nil and Kit.Distance(root, hit.target.Position) <= 30 and ctx.Now - ctx.LastAccepted >= 0.08
	end)

	combat.Hit.On(function(player, hit)
		local amount = if hit.crit then 40 else 20
		table.insert(log.Accepted, { player, hit.weapon, hit.charge, amount })
		combat.Damaged.Fire(player, { amount = amount, at = hit.target.Position })
		combat.Effect.FireFilter(NetS.Near(hit.target.Position, 120), "spark", hit.target.Position)
	end)

	combat.Ping.On(function(player, sentAt)
		combat.Ping.Fire(player, sentAt)
	end)

	combat.Ready.On(function(player)
		table.insert(log.Readies, player)
	end)

	combat.Aim.On(function(player, look)
		log.Aims[player] = log.Aims[player] or {}
		table.insert(log.Aims[player], look.X)
	end)

	combat.Ability.Cast.On(function(player, cast)
		table.insert(log.Casts, { player, cast.slot, cast.aim })
		combat.Ability.Cooldowns.Fire(player, { [cast.slot] = 2.5 })
	end)

	combat.Round.Set({ phase = "play", endsAt = 180 })

	NetS.Server.OnViolation(function(player, violation)
		table.insert(log.Violations, { player, violation.Kind, violation.Severity })
	end)
	return log
end

local function clientScript(sim, player)
	local combat = sim.As(player)
	local seen = { Damaged = {}, Effects = {}, Rounds = {}, Snapshots = {}, Pongs = {}, Cooldowns = {} }
	combat.Damaged.On(function(hit)
		table.insert(seen.Damaged, hit)
	end)
	combat.Effect.On(function(name, at)
		table.insert(seen.Effects, { name, at })
	end)
	combat.Round.Observe(function(round)
		table.insert(seen.Rounds, { round.phase, round.endsAt })
	end)
	combat.Snapshot.On(function(entities)
		table.insert(seen.Snapshots, entities[1].id)
	end)
	combat.Ping.On(function(sentAt)
		table.insert(seen.Pongs, sentAt)
	end)
	combat.Ability.Cooldowns.On(function(cooldowns)
		table.insert(seen.Cooldowns, cooldowns)
	end)
	return combat, seen
end

for _, mode in Kit.Modes do
	describe(`a round of Combat in Mode {mode}`, function()
		it("plays guarded hits, effects, snapshots, aim, pings, the Round value and a namespace", function()
			local sim = track.Loopback(Combat, { Mode = mode, Players = 3, Seed = 5, Conditions = Kit.Realistic })
			local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
			FakePlayer.SetPosition(alice, Vector3.new(0, 0, 0))
			FakePlayer.SetPosition(bob, Vector3.new(25, 0, 0)) -- 20 studs: in Guard range
			FakePlayer.SetPosition(carol, Vector3.new(400, 0, 0))
			local log = serverScript(sim)
			local clients, seen = {}, {}
			for _, player in sim.Players do
				clients[player], seen[player] = clientScript(sim, player)
				clients[player].Ready.Fire()
			end

			local fired = { [alice] = 0, [bob] = 0, [carol] = 0 }
			local doubleTaps = 0
			local snapshots, pings = 0, 0
			local aimSent = 0
			for frame = 1, 240 do
				if frame % 3 == 0 then
					snapshots += 1
					sim.Server.Snapshot.FireAll(snapshot(snapshots))
				end
				if frame % 15 == 0 then -- 4 hits per second each: inside Action (10/s, burst 20)
					for i, player in sim.Players do
						fired[player] += 1
						clients[player].Hit.Fire({
							target = dummy,
							weapon = if i == 1 then "sword" elseif i == 2 then "bow" else "staff",
							charge = 0.5,
							crit = frame % 30 == 0,
						})
					end
				end
				if frame == 120 then -- a double tap: the second hit of one frame fails the 0.08 s cadence
					doubleTaps += 1
					fired[alice] += 1
					clients[alice].Hit.Fire({ target = dummy, weapon = "sword", charge = 1, crit = false })
				end
				if frame % 6 == 0 then
					pings += 1
					clients[alice].Ping.Fire(pings)
				end
				aimSent += 1
				clients[bob].Aim.Fire(Vector3.new(-1 + aimSent / 1024, 0, 0))
				if frame == 60 then
					clients[bob].Ability.Cast.Fire({ slot = 3, aim = Vector3.new(1, 2, 3) })
					clients[carol].Ability.Cast.Fire({ slot = 1 })
				end
				sim.Run(1 / 60)
			end
			sim.Run(1)

			-- Guards: alice and bob land every hit except the double tap; carol lands none.
			local accepted = { [alice] = 0, [bob] = 0, [carol] = 0 }
			for _, entry in log.Accepted do
				accepted[entry[1]] += 1
				expect(math.abs(entry[3] - 0.5) <= 1 / 255 or entry[3] == 1).toBe(true)
			end
			expect(accepted[alice]).toBe(fired[alice] - doubleTaps)
			expect(accepted[bob]).toBe(fired[bob])
			expect(accepted[carol]).toBe(0)
			local stats = sim.Stats().Definitions["Combat.Hit"]
			expect(stats.Received).toBe(fired[alice] + fired[bob] + fired[carol])
			expect(stats.Dropped.Guard).toBe(fired[carol] + doubleTaps)

			-- Guard refusals are Info reports, never strikes: nobody has a score or is quarantined.
			for _, v in log.Violations do
				expect(v[2]).toBe("Guard")
				expect(v[3]).toBe("Info")
			end
			expect(#log.Violations > 0).toBe(true)
			for _, player in sim.Players do
				expect(sim.ServerNet.Server.Score(player)).toBe(0)
				expect(sim.ServerNet.Server.IsQuarantined(player)).toBe(false)
			end

			-- Damage numbers: exactly one per accepted hit, to the shooter, in order.
			for _, player in sim.Players do
				local mine = {}
				for _, entry in log.Accepted do
					if entry[1] == player then
						table.insert(mine, entry[4])
					end
				end
				local got = {}
				for _, hit in seen[player].Damaged do
					table.insert(got, hit.amount)
					expect(hit.from).toBeNil()
					expect(Kit.Distance(hit.at, dummy.Position) < 0.01).toBe(true)
				end
				expect(got).toEqual(mine)
			end

			-- Net.Near(target, 120): alice and bob see every accepted hit's effect, carol (400 studs away) none.
			expect(#seen[alice].Effects).toBe(#log.Accepted)
			expect(#seen[bob].Effects).toBe(#log.Accepted)
			expect(#seen[carol].Effects).toBe(0)
			expect(seen[alice].Effects[1][1]).toBe("spark")

			-- The Round value: the zero value at Observe, then the server's value, on every client.
			for _, player in sim.Players do
				local rounds = seen[player].Rounds
				expect(rounds[#rounds]).toEqual({ "play", 180 })
				expect(rounds[1][1] == "lobby" or rounds[1][1] == "play").toBe(true)
			end

			-- Latest snapshot at 20 Hz: strictly newer each time, and most of them. The 0.1 s jitter exceeds the 50 ms
			-- between snapshots, so some arrive after a newer one and are dropped (63 to 75 of 80 per player over 16
			-- seeds).
			for _, player in sim.Players do
				local ticks = seen[player].Snapshots
				for k = 2, #ticks do
					expect(ticks[k] > ticks[k - 1]).toBe(true)
				end
				expect(#ticks >= snapshots * 0.7).toBe(true)
				expect(#ticks <= snapshots).toBe(true)
			end

			-- Latest aim: monotonic, coalesced to at most one per flush.
			local aims = log.Aims[bob]
			expect(#aims > 100).toBe(true)
			expect(#aims <= aimSent).toBe(true)
			for k = 2, #aims do
				expect(aims[k] > aims[k - 1]).toBe(true)
			end

			-- Unreliable ping echo: never duplicated, mostly delivered through 2 % loss each way.
			local pongs = seen[alice].Pongs
			local unique = {}
			for _, v in pongs do
				expect(unique[v]).toBeNil()
				unique[v] = true
			end
			expect(#pongs >= pings * 0.85).toBe(true)
			expect(#pongs <= pings).toBe(true)

			expect(#log.Readies).toBe(3)
			expect(#log.Casts).toBe(2)
			local casts = {} -- two players' streams: no order between them under jitter
			for _, cast in log.Casts do
				casts[cast[1]] = cast
			end
			expect(casts[bob][2]).toBe(3)
			expect(casts[bob][3]).toEqual(Vector3.new(1, 2, 3))
			expect(casts[carol][2]).toBe(1)
			expect(casts[carol][3]).toBeNil()
			expect(seen[bob].Cooldowns).toEqual({ { [3] = 2.5 } })
			expect(seen[carol].Cooldowns).toEqual({ { [1] = 2.5 } })
			expect(sim.Stats().Definitions["Combat.Ability.Cast"].Received).toBe(2)
			for _, player in sim.Players do
				local strikes = sim.ServerNet.Server.StatsFor(player).Strikes
				for kind, n in strikes do
					expect(`{kind}={n}`).toBe(`{kind}=0`)
				end
			end
		end)
	end)
end

describe("Combat with players coming and going mid-round", function()
	it("installs the Round for a late joiner, streams it snapshots, and forgets a leaver", function()
		local sim = track.Loopback(Combat, { Mode = "Integrity", Players = 2, Seed = 9, Conditions = Kit.Realistic })
		local alice, bob = sim.Players[1], sim.Players[2]
		FakePlayer.SetPosition(alice, Vector3.new(0, 0, 0))
		FakePlayer.SetPosition(bob, Vector3.new(10, 0, 0))
		local log = serverScript(sim)
		local seen = {}
		for _, player in sim.Players do
			local _, s = clientScript(sim, player)
			seen[player] = s
		end
		local tick = 0
		local function play(frames, also)
			for _ = 1, frames do
				tick += 1
				if tick % 3 == 0 then
					sim.Server.Snapshot.FireAll(snapshot(tick))
				end
				if tick % 20 == 0 then
					sim.As(alice).Hit.Fire({ target = dummy, weapon = "bow", charge = 0, crit = false })
				end
				if also then
					also()
				end
				sim.Run(1 / 60)
			end
		end
		play(60)
		local carol = sim.AddPlayer()
		FakePlayer.SetPosition(carol, Vector3.new(20, 0, 0))
		local _, carolSeen = clientScript(sim, carol)
		seen[carol] = carolSeen
		play(60)
		sim.RemovePlayer(bob)
		play(120)
		sim.Run(1)

		-- carol joined mid-round: the Round value, snapshots and effects from then on
		expect(carolSeen.Rounds[#carolSeen.Rounds]).toEqual({ "play", 180 })
		expect(#carolSeen.Snapshots > 40).toBe(true)
		for k = 2, #carolSeen.Snapshots do
			expect(carolSeen.Snapshots[k] > carolSeen.Snapshots[k - 1]).toBe(true)
		end
		expect(#carolSeen.Effects > 0).toBe(true)
		expect(#seen[alice].Effects).toBe(#log.Accepted)
		expect(#seen[alice].Damaged).toBe(#log.Accepted)
		expect(#log.Accepted).toBe(12)
		for _, player in { alice, carol } do
			expect(#sim.Violations(player)).toBe(0)
		end
		expect(sim.ServerNet.Server.IsReady(bob)).toBe(false)
	end)
end)

describe("Combat's define-time and send-time rules", function()
	it("refuses a latest snapshot that cannot fit one datagram, with the fix in the message", function()
		local ok, err = pcall(Net.Define, "CombatTooBig", {
			Snapshot = Net.ToClient(
				t.Array({
					id = t.U16,
					cframe = t.CFrame({ Rotation = "Quat", Bits = 15 }),
					health = t.Int(0, 100),
				}, 64),
				{ Delivery = "Latest", Priority = "High" }
			),
		})
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("CombatTooBig.Snapshot")
		expect(tostring(err)).toContain("datagram")
	end)

	it("rejects a forged out-of-range Aim as a Range strike before any listener", function()
		local sim = track.Loopback(Combat, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local aims = 0
		sim.Server.Aim.On(function()
			aims += 1
		end)
		sim.Forge(alice, "Aim", Vector3.new(4, 0, 0))
		sim.Run(Kit.RoundTrip)
		expect(aims).toBe(0)
		local violations = sim.Violations(alice)
		expect(#violations).toBe(1)
		expect(violations[1].Kind).toBe("Range")
		expect(violations[1].Severity).toBe("High")
		expect(violations[1].Event).toBe("Combat.Aim")
		expect(#sim.Violations(sim.Players[2])).toBe(0)
	end)

	it("delivers a hit and rejects garbage", function()
		local sim = track.Loopback(Combat, { Players = 2, Seed = 7 })
		local alice = sim.Players[1]
		local got = {}
		sim.Server.Hit.On(function(player, hit)
			table.insert(got, { player, hit.crit })
		end)
		sim.As(alice).Hit.Fire({ target = dummy, weapon = "sword", charge = 1, crit = true })
		sim.Step()
		expect(got[1][1]).toBe(alice)
		expect(got[1][2]).toBe(true)

		sim.Forge(alice, "Aim", Vector3.new(4, 0, 0))
		sim.Step()
		expect(sim.Violations(alice)[1].Kind).toBe("Range")

		sim.Inject(alice, "R", buffer.create(32))
		sim.Step()
		expect(sim.Violations(alice)[2].Kind).toBe("Replay")
		expect(#got).toBe(1)
	end)

	it("lets an honest out-of-range charge fail at the caller's line instead", function()
		local sim = track.Loopback(Combat, { Players = 1 })
		local ok, err = pcall(sim.As(sim.Players[1]).Hit.Fire, {
			target = dummy,
			weapon = "axe",
			charge = 0.5,
			crit = false,
		})
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("weapon")
	end)
end)
