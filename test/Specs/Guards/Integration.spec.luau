--!nonstrict
-- Forged events pass through the real receive and guard paths.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local DEFINE = "GuardsIntegration"
local Bundle = Net.Define(DEFINE, {
	Swing = Net.ToServer({ n = t.U8 }),
	Strike = Net.ToServer({ at = t.Vector3() }),
	Emote = Net.ToServerArgs(function(_id: number) end)(t.U8),
	Buy = Net.Call(t.U8, t.Bool),
	Move = Net.ToServerArgs(function(_to: Vector3, _speed: number) end)(t.Vector3(), t.U8),
	Cast = Net.ToServer({ spell = t.String(16), shot = t.U32 }),
	Trade = Net.Call({ item = t.String(16), count = t.U8 }, t.Bool),
	Shoot = Net.ToServer({ target = t.Instance.BasePart, at = t.Vector3(), when = t.Timestamp }),
	Tag = Net.ToServer({ target = t.Player }),
	Snipe = Net.ToServer({ target = t.Player, at = t.Vector3(), when = t.Timestamp }),
	Drop = Net.ToServer({ item = t.Instance.Tool }),
	Dash = Net.ToServerArgs(function(_to: Vector3, _context: any) end)(
		t.Vector3(),
		{ Event = t.String(32), Now = t.F64, LastAccepted = t.F64 }
	),
})

local track = Harness.Tracker()
local cleanup = {}
afterEach(function()
	for i = #cleanup, 1, -1 do
		cleanup[i]()
	end
	table.clear(cleanup)
	track.Cleanup()
end)

local function character(position: Vector3): Model
	local model = Instance.new("Model")
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Position = position
	root.Parent = model
	table.insert(cleanup, function()
		model:Destroy()
	end)
	return model
end

local function received(sim, face: string)
	local got = {}
	sim.Server[face].On(function(player, value)
		table.insert(got, { player, value })
	end)
	return got
end

local function guardReports(sim, player)
	local out = {}
	for _, violation in sim.Violations(player) do
		if violation.Kind == "Guard" then
			table.insert(out, violation)
		end
	end
	return out
end

describe("SignetGuards on Signet faces", function()
	it("Cooldown refuses a forged too-fast second fire and accepts after the cooldown", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.Server.Swing.Guard(Guards.Cooldown(0.5))
		local got = received(sim, "Swing")
		sim.Forge(alice, "Swing", { n = 1 })
		sim.Step()
		sim.Forge(alice, "Swing", { n = 2 })
		-- Bob has a separate cooldown.
		sim.Forge(bob, "Swing", { n = 3 })
		sim.Step()
		expect(#got).toBe(2)
		expect(got[1][1]).toBe(alice)
		expect(got[1][2].n).toBe(1)
		expect(got[2][1]).toBe(bob)
		expect(got[2][2].n).toBe(3)
		local reports = guardReports(sim, alice)
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("Info")
		expect(reports[1].Event).toBe(`{DEFINE}.Swing`)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
		expect(sim.Stats().Definitions[`{DEFINE}.Swing`].Dropped.Guard).toBe(1)

		sim.Run(0.5)
		sim.Forge(alice, "Swing", { n = 4 })
		sim.Step()
		expect(#got).toBe(3)
		expect(got[3][2].n).toBe(4)
	end)

	it("an honest client firing too fast is refused by the same rule", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Swing.Guard(Guards.Cooldown(0.5))
		local got = received(sim, "Swing")
		sim.As(alice).Swing.Fire({ n = 1 })
		sim.As(alice).Swing.Fire({ n = 2 })
		sim.Step()
		expect(#got).toBe(1)
		sim.Run(0.5)
		sim.As(alice).Swing.Fire({ n = 3 })
		sim.Step()
		expect(#got).toBe(2)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
	end)

	it("an event that another Guard refuses never starts the cooldown", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Swing.Guard(Guards.Cooldown(0.5))
		sim.Server.Swing.Guard(function(_, swing)
			return swing.n ~= 99
		end)
		local got = received(sim, "Swing")
		sim.Forge(alice, "Swing", { n = 1 })
		sim.Step()
		sim.Run(0.5)
		-- The cooldown passes but the second Guard refuses this event.
		sim.Forge(alice, "Swing", { n = 99 })
		sim.Step()
		sim.Forge(alice, "Swing", { n = 2 })
		sim.Step()
		expect(#got).toBe(2)
		expect(got[2][2].n).toBe(2)
		expect(#guardReports(sim, alice)).toBe(1)
	end)

	it("a refused call answers Rejected; the handler runs only for accepted calls", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local handled = 0
		sim.Server.Buy.Handle(function(_, item)
			handled += 1
			return item < 10
		end)
		sim.Server.Buy.Guard(Guards.All(
			Guards.Range(function(_, item)
				return item
			end, 1, 20),
			Guards.Cooldown(1)
		))
		local client = sim.As(alice)
		local first = sim.Await(function()
			return client.Buy.Try(3)
		end)
		expect(first.Ok).toBe(true)
		expect(first.Value).toBe(true)
		local second = sim.Await(function()
			return client.Buy.Try(4)
		end)
		expect(second.Ok).toBe(false)
		expect(second.Error).toBe("Rejected")
		local outOfRange = sim.Await(function()
			-- Range refuses this request before the cooldown runs.
			return client.Buy.Try(50)
		end)
		expect(outOfRange.Error).toBe("Rejected")
		sim.Run(1)
		local later = sim.Await(function()
			return client.Buy.Try(12)
		end)
		expect(later.Ok).toBe(true)
		expect(later.Value).toBe(false)
		expect(handled).toBe(2)
	end)

	it("Distance measures from the character the sim player carries", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Strike.Guard(Guards.Distance(function(_, strike)
			return strike.at
		end, 8))
		local got = received(sim, "Strike")
		sim.Forge(alice, "Strike", { at = Vector3.new(1, 0, 0) })
		sim.Step()
		expect(#got).toBe(0)
		alice.Character = character(Vector3.new(100, 0, 0))
		-- With ping 0, the reach is 8 studs plus 2 studs of slack.
		sim.Forge(alice, "Strike", { at = Vector3.new(109, 0, 0) })
		sim.Forge(alice, "Strike", { at = Vector3.new(111, 0, 0) })
		sim.Step()
		expect(#got).toBe(1)
		expect(got[1][2].at).toEqual(Vector3.new(109, 0, 0))
		expect(sim.Stats().Definitions[`{DEFINE}.Strike`].Dropped.Guard).toBe(2)
	end)

	it("a simulated player is a target of Distance and LineOfSight, at their character", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local function targetOf(_, tag)
			return tag.target
		end
		local bodies = {}
		sim.Server.Tag.Guard(Guards.Distance(targetOf, 8))
		sim.Server.Tag.Guard(Guards.LineOfSight(targetOf, {
			Raycast = function(_, _, _, body)
				table.insert(bodies, body)
				return nil
			end,
		}))
		local got = received(sim, "Tag")
		alice.Character, bob.Character = character(Vector3.zero), character(Vector3.new(9, 0, 0))
		sim.As(alice).Tag.Fire({ target = bob })
		sim.Step()
		expect(#got).toBe(1)
		expect(bodies).toEqual({ bob.Character })
		bob.Character = character(Vector3.new(11, 0, 0))
		sim.As(alice).Tag.Fire({ target = bob })
		sim.Step()
		expect(#got).toBe(1)
		expect(guardReports(sim, alice)[1].Reason).toBe("Distance: 11 studs away, 10 allowed")
	end)

	it("HitAt judges a simulated player by the history of their tracked character", function()
		local sim = track.Loopback(Bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		sim.Server.Snipe.Guard(Guards.HitAt(function(_, shot)
			return shot.target
		end, function(_, shot)
			return shot.at
		end, function(_, shot)
			return shot.when
		end))
		local got = received(sim, "Snipe")
		local function snipe(at: Vector3)
			sim.As(alice).Snipe.Fire({ target = bob, at = at, when = sim.ClientNet(alice).Now() })
			sim.Step()
		end
		-- The guard does not see simulated players join, so their character needs Track.
		bob.Character = character(Vector3.new(50, 0, 0))
		bob.Character.Parent = Workspace
		snipe(Vector3.new(50, 0, 0))
		expect(#got).toBe(0)
		expect(guardReports(sim, alice)[1].Reason).toBe('HitAt: "Player2" is neither a character nor tracked')
		Guards.Track(bob.Character)
		sim.Run(1)
		Guards.Sample(sim.ServerNet.Now())
		snipe(Vector3.new(50, 0, 0))
		snipe(Vector3.new(60, 0, 0))
		expect(#got).toBe(1)
		expect(got[1][2].at).toEqual(Vector3.new(50, 0, 0))
	end)

	it("Owner finds what a simulated player carries, in the hand or in a Backpack that the spec gives them", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local function itemOf(_, drop)
			return drop.item
		end
		local owner = Guards.Owner(itemOf)
		sim.Server.Drop.Guard(owner)
		local got = received(sim, "Drop")
		local body, backpack, tool = character(Vector3.zero), Instance.new("Backpack"), Instance.new("Tool")
		-- An event drops an Instance that is outside the game.
		backpack.Parent = Workspace
		table.insert(cleanup, function()
			backpack:Destroy()
			tool:Destroy()
		end)
		local passed = {}
		for _, holder in { Workspace, body, backpack } :: { Instance } do
			tool.Parent = holder
			for _, has in { false, true } do
				alice.Character, alice.Backpack = if has then body else nil, if has then backpack else nil
				table.insert(passed, (owner(alice, { item = tool })))
				table.insert(passed, (Guards.Not(owner)(alice, { item = tool })))
			end
		end
		-- Pairs of Owner and Not(Owner), without and with a character and a Backpack.
		expect(passed).toEqual({ false, true, false, true, false, true, true, false, false, true, true, false })
		sim.As(alice).Drop.Fire({ item = tool })
		sim.Step()
		expect(#got).toBe(1)
	end)

	it("a tuple face passes no context: Cooldown keeps its own clock (the server's GetServerTimeNow)", function()
		TestHost.Pause()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Emote.Guard(Guards.Cooldown(2))
		local got = received(sim, "Emote")
		sim.Forge(alice, "Emote", 1)
		sim.Step()
		sim.Forge(alice, "Emote", 2)
		sim.Step()
		expect(#got).toBe(1)
		-- The Guard reads the server's Workspace:GetServerTimeNow(), so advancing the
		-- simulation alone cannot expire the cooldown.
		TestHost.Advance(2)
		sim.Forge(alice, "Emote", 3)
		sim.Step()
		expect(#got).toBe(2)
		expect(got[2][2]).toBe(3)
	end)
end)

describe("SignetGuards.For on Signet faces", function()
	it("a two-argument tuple face: getters see both arguments, MaxSpeed keeps its own clock", function()
		TestHost.Pause()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		alice.Character = character(Vector3.zero)
		local move = Guards.For(sim.Server.Move)
		sim.Server.Move.Guard(move.All(
			move.Range(function(_, _to, speed)
				return speed
			end, 0, 30),
			move.MaxSpeed(function(_, to)
				return to
			end, 30)
		))
		local got = received(sim, "Move")
		sim.Forge(alice, "Move", Vector3.zero, 16)
		sim.Step()
		sim.Forge(alice, "Move", Vector3.new(1, 0, 0), 31)
		sim.Forge(alice, "Move", Vector3.new(500, 0, 0), 16) -- 500 studs at once
		sim.Step()
		TestHost.Advance(1)
		sim.Forge(alice, "Move", Vector3.new(30, 0, 0), 20)
		sim.Step()
		expect(#got).toBe(2)
		expect(got[2][2]).toEqual(Vector3.new(30, 0, 0))
		expect(sim.Stats().Definitions[`{DEFINE}.Move`].Dropped.Guard).toBe(2)
	end)

	it("keyed cooldowns and unique shots on a struct face, refusals as Info reports", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local cast = Guards.For(sim.Server.Cast)
		sim.Server.Cast.Guard(cast.All(
			cast.Cooldown(1, {
				Key = function(_, c)
					return c.spell
				end,
			}),
			cast.Unique(function(_, c)
				return c.shot
			end, 60)
		))
		local got = received(sim, "Cast")
		sim.Forge(alice, "Cast", { spell = "Fireball", shot = 1 })
		sim.Forge(alice, "Cast", { spell = "Heal", shot = 2 })
		sim.Forge(alice, "Cast", { spell = "Fireball", shot = 3 })
		sim.Forge(alice, "Cast", { spell = "Frost", shot = 2 })
		sim.Step()
		expect(#got).toBe(2)
		expect(got[1][2].spell).toBe("Fireball")
		expect(got[2][2].spell).toBe("Heal")
		sim.Run(1)
		-- Reuse the shot id that the cooldown refused.
		sim.Forge(alice, "Cast", { spell = "Fireball", shot = 3 })
		sim.Step()
		expect(#got).toBe(3)
		for _, report in guardReports(sim, alice) do
			expect(report.Severity).toBe("Info")
		end
		expect(#guardReports(sim, alice)).toBe(2)
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)

	it("a client's look-alike context on a two-argument tuple face never sets the guards' clock", function()
		TestHost.Pause()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		local dash = Guards.For(sim.Server.Dash)
		-- TestHost.Advance waits out the cooldown in real time in Studio.
		sim.Server.Dash.Guard(dash.Cooldown(2))
		sim.Server.Dash.Guard(dash.Rate(2, 60))
		local got = received(sim, "Dash")
		for i = 1, 5 do
			sim.Forge(alice, "Dash", Vector3.zero, { Event = "x", Now = i * 1000, LastAccepted = 0 })
			sim.Step()
		end
		expect(#got).toBe(1)
		TestHost.Advance(2.5)
		sim.Forge(alice, "Dash", Vector3.zero, { Event = "x", Now = 0, LastAccepted = 1e9 })
		sim.Step()
		-- The server's clock decides whether the cooldown has expired.
		expect(#got).toBe(2)
		expect(sim.Stats().Definitions[`{DEFINE}.Dash`].Dropped.Guard).toBe(4)

		local moved = track.Loopback(Bundle)
		local bob = moved.Players[1]
		bob.Character = character(Vector3.zero)
		local speed = Guards.For(moved.Server.Dash)
		moved.Server.Dash.Guard(speed.MaxSpeed(function(_, to)
			return to
		end, 16))
		local landed = received(moved, "Dash")
		moved.Forge(bob, "Dash", Vector3.zero, { Event = "x", Now = 1, LastAccepted = 0 })
		moved.Step()
		moved.Forge(bob, "Dash", Vector3.new(200000, 0, 0), { Event = "x", Now = 1e9, LastAccepted = 0 })
		moved.Step()
		expect(#landed).toBe(1)
	end)

	it("a call face: Rate, Budget and a named Custom answer Rejected when they refuse", function()
		local sim = track.Loopback(Bundle)
		local alice = sim.Players[1]
		sim.Server.Trade.Handle(function()
			return true
		end)
		local trade = Guards.For(sim.Server.Trade)
		sim.Server.Trade.Guard(trade.All(
			trade.Custom("ShopOpen", function(_, request)
				return request.item ~= "closed"
			end),
			trade.Rate(2, 60, {
				Key = function(_, request)
					return request.item
				end,
			}),
			-- 10 items a minute
			trade.Budget(function(_, request)
				return request.count
			end, 10 / 60, { Burst = 10 })
		))
		local client = sim.As(alice)
		local function try(item: string, count: number)
			return sim.Await(function()
				return client.Trade.Try({ item = item, count = count })
			end)
		end
		expect(try("sword", 4).Ok).toBe(true)
		expect(try("closed", 1).Error).toBe("Rejected")
		expect(try("sword", 4).Ok).toBe(true)
		expect(try("sword", 1).Error).toBe("Rejected")
		-- The third request would spend 4 + 4 + 3 items against a limit of 10 a minute.
		expect(try("bow", 3).Error).toBe("Rejected")
		expect(try("bow", 2).Ok).toBe(true)
		expect(try("bow", 1).Error).toBe("Rejected")
		expect(sim.Stats().Definitions[`{DEFINE}.Trade`].Dropped.Guard).toBe(4)
	end)

	it("HitAt judges a t.Timestamp shot on the target's recorded path, sampled on the sim's clock", function()
		local sim = track.Loopback(Bundle, { Conditions = { Latency = 0.05 } })
		local alice = sim.Players[1]
		local target = Instance.new("Part")
		target.Parent = Workspace
		table.insert(cleanup, function()
			target:Destroy()
		end)
		local function path(time: number): Vector3
			return Vector3.new(32 * time, 3, 0)
		end
		Guards.Track(target)
		local function step(frames: number)
			for _ = 1, frames do
				sim.Step()
				local now = sim.ServerNet.Now()
				target.Position = path(now)
				-- Sample on the simulation's server clock so the time agrees with the
				-- context's Now.
				Guards.Sample(now)
			end
		end
		sim.Server.Shoot.Guard(Guards.HitAt(function(_, shot)
			return shot.target
		end, function(_, shot)
			return shot.at
		end, function(_, shot)
			return shot.when
		end))
		local got = received(sim, "Shoot")
		step(30)
		local fired = sim.ClientNet(alice).Now()
		-- Alice sees the target 0.1 s earlier after downstream delay and interpolation.
		local seen = path(fired - 0.1)
		sim.As(alice).Shoot.Fire({ target = target, at = seen, when = fired })
		-- At the same instant, claim a hit 8 studs to the side of the target.
		sim.Forge(alice, "Shoot", { target = target, at = seen + Vector3.new(0, 0, 8), when = fired })
		step(10)
		expect(#got).toBe(1)
		expect(got[1][2].at).toEqual(seen)
		expect(sim.Stats().Definitions[`{DEFINE}.Shoot`].Dropped.Guard).toBe(1)
		local reports = guardReports(sim, alice)
		expect(#reports).toBe(1)
		expect(reports[1].Severity).toBe("Info")
		expect(sim.ServerNet.Server.Score(alice)).toBe(0)
	end)
end)
