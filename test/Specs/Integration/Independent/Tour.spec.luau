--!nonstrict
-- Runs the developer tour examples over a simulated three-player connection.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Kit = require(script.Parent.Kit)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Kit.Net
local t = Net.T

local Tour = Net.Define("Tour", {
	-- selene: allow(unused_variable) -- signatures name the tuple arguments; their bodies never run
	Move = Net.ToServerArgs(function(position: Vector3, speed: number, sprinting: boolean) end, {
		Delivery = "Latest",
	})(t.Vector3(), t.F32, t.Bool),
	-- selene: allow(unused_variable)
	Sell = Net.CallArgs(function(item: string, qty: number) end, { Timeout = 5 })(t.Bool, t.String(32), t.U8),
	-- selene: allow(unused_variable)
	Shout = Net.ToServerArgs(function(text: string, volume: number) end)(t.String(64), t.U8),
	Input = Net.ToServer({ key = t.U8, seq = t.U32 }, { RateLimit = "Input" }),
	Vote = Net.ToServer(t.U8),
	Notice = Net.ToClient(t.String(40)),
	Team = Net.Value(t.Enum("none", "red", "blue"), { Default = "none" }),
	Lives = Net.Value(t.U8),
	Lobby = {
		Party = {
			Invite = Net.ToServer({ to = t.Player }),
			Invited = Net.ToClient({ from = t.Player }),
		},
		Chat = Net.Duplex(t.String(64)),
	},
})

local track = Kit.Tracker()
afterEach(track.Cleanup)

for _, mode in Kit.Modes do
	describe(`the developer tour in Mode {mode}`, function()
		it("routes nested namespaces with full paths and Player fields", function()
			local sim = track.Loopback(Tour, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
			sim.Server.Lobby.Party.Invite.On(function(player, invite)
				sim.Server.Lobby.Party.Invited.Fire(invite.to, { from = player })
			end)
			sim.Server.Lobby.Chat.On(function(player, text)
				sim.Server.Lobby.Chat.FireExcept(player, `{player.Name}: {text}`)
			end)
			local invited = {}
			local chat = { [alice] = {}, [bob] = {}, [carol] = {} }
			for _, player in sim.Players do
				sim.As(player).Lobby.Party.Invited.On(function(invite)
					table.insert(invited, { player, invite.from })
				end)
				sim.As(player).Lobby.Chat.On(function(line)
					table.insert(chat[player], line)
				end)
			end
			sim.As(alice).Lobby.Party.Invite.Fire({ to = bob })
			sim.As(carol).Lobby.Chat.Fire("gg")
			sim.Run(Kit.RoundTrip * 2)
			expect(invited).toEqual({ { bob, alice } })
			expect(chat[alice]).toEqual({ "Player3: gg" })
			expect(chat[bob]).toEqual({ "Player3: gg" })
			expect(chat[carol]).toEqual({})
			local stats = sim.Stats().Definitions
			expect(stats["Tour.Lobby.Party.Invite"].Received).toBe(1)
			expect(stats["Tour.Lobby.Chat"].Received).toBe(1)
		end)

		it("carries the tuple form both ways: latest Move and a positional Sell call", function()
			local sim = track.Loopback(Tour, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local alice = sim.Players[1]
			local moves = {}
			sim.Server.Move.On(function(player, position, speed, sprinting)
				table.insert(moves, { player, position, speed, sprinting })
			end)
			sim.Server.Sell.Handle(function(_player, item, qty)
				return item == "sword" and qty <= 2
			end)
			local sold = {}
			sim.Spawn(function()
				sold[1] = sim.As(alice).Sell.Invoke("sword", 2)
				sold[2] = sim.As(alice).Sell.Invoke("sword", 3)
				sold[3] = sim.As(alice).Sell.Try("bow", 1)
			end)
			for frame = 1, 90 do
				sim.As(alice).Move.Fire(Vector3.new(frame, 0, 0), 16, frame % 2 == 0)
				sim.Run(1 / 60)
			end
			Kit.Until(sim, function()
				return sold[3] ~= nil
			end, 3, "three sells")
			expect(sold[1]).toBe(true)
			expect(sold[2]).toBe(false)
			expect(sold[3]).toEqual({ Ok = true, Value = false })
			expect(#moves > 30).toBe(true)
			for k, move in moves do
				expect(move[1]).toBe(alice)
				expect(move[3]).toBe(16)
				expect(move[4]).toBe(move[2].X % 2 == 0)
				if k > 1 then
					expect(move[2].X > moves[k - 1][2].X).toBe(true)
				end
			end
		end)

		it("polls Input fairly with Net.Iter at a 20 Hz system rate", function()
			local sim = track.Loopback(Tour, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local polled = {}
			local function hitSystem()
				for _, player, input in Net.Iter(sim.Server.Input, { Max = 300 }) do
					polled[player] = polled[player] or {}
					table.insert(polled[player], input.seq)
				end
			end
			hitSystem()
			local sent = {}
			for frame = 1, 180 do
				for i, player in sim.Players do
					if frame % i == 0 then -- 60, 30 and 20 Hz senders
						sent[player] = (sent[player] or 0) + 1
						sim.As(player).Input.Fire({ key = i, seq = sent[player] })
					end
				end
				if frame % 3 == 0 then
					hitSystem()
				end
				sim.Run(1 / 60)
			end
			sim.Run(Kit.RoundTrip)
			hitSystem()
			for _, player in sim.Players do
				local list = polled[player]
				expect(#list).toBe(sent[player])
				for k, seq in list do
					expect(seq).toBe(k)
				end
				expect(#sim.Violations(player)).toBe(0)
			end
		end)

		it("runs Guards (struct and tuple) and Net.Use hooks before listeners, as Info reports", function()
			local sim = track.Loopback(Tour, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local alice, bob = sim.Players[1], sim.Players[2]
			local order = {}
			local contexts = {}
			sim.Server.Vote.Guard(function(player, choice, ctx)
				table.insert(order, "guard")
				table.insert(contexts, { ctx.Event, ctx.Now, ctx.LastAccepted })
				return choice <= 3 and player ~= bob
			end)
			sim.Server.Shout.Guard(function(_player, text, volume)
				return #text > 0 and volume <= 10
			end)
			local inbound, outbound = {}, {}
			sim.ServerNet.Use({
				Name = "Analytics",
				Inbound = function(ctx, data)
					table.insert(order, "use")
					table.insert(inbound, { ctx.Event, ctx.Direction, ctx.Player, ctx.Bytes, data })
					return data ~= 2
				end,
				Outbound = function(ctx, data)
					table.insert(outbound, { ctx.Event, ctx.Direction, ctx.Player, data })
				end,
			})
			local votes, shouts = {}, {}
			sim.Server.Vote.On(function(player, choice)
				table.insert(order, "listener")
				table.insert(votes, { player, choice })
				sim.Server.Notice.Fire(player, `vote {choice} counted`)
			end)
			sim.Server.Shout.On(function(player, text, volume)
				table.insert(shouts, { player, text, volume })
			end)
			local notices = {}
			sim.As(alice).Notice.On(function(text)
				table.insert(notices, text)
			end)
			sim.As(alice).Vote.Fire(1)
			sim.As(alice).Vote.Fire(2)
			sim.As(alice).Vote.Fire(7)
			sim.As(bob).Vote.Fire(1)
			sim.As(alice).Shout.Fire("hello", 5)
			sim.As(alice).Shout.Fire("LOUD", 50)
			sim.Run(Kit.RoundTrip * 2)

			expect(votes).toEqual({ { alice, 1 } })
			expect(shouts).toEqual({ { alice, "hello", 5 } })
			expect(notices).toEqual({ "vote 1 counted" })
			-- Use runs before guards, and guards run before listeners.
			expect(order[1]).toBe("use")
			expect(order[2]).toBe("guard")
			expect(table.find(order, "listener") > 2).toBe(true)
			expect(contexts[1][1]).toBe("Tour.Vote")
			expect(type(contexts[1][2])).toBe("number")
			-- inbound context: the event path, "In", the sender and the record size
			local first = inbound[1]
			expect(first[1]).toBe("Tour.Vote")
			expect(first[2]).toBe("In")
			expect(first[4] > 0).toBe(true)
			local notice = nil
			for _, entry in outbound do
				if entry[1] == "Tour.Notice" then
					notice = entry
				end
			end
			expect(notice[2]).toBe("Out")
			expect(notice[3]).toBe(alice)
			expect(notice[4]).toBe("vote 1 counted")

			local dropped = sim.Stats().Definitions["Tour.Vote"].Dropped
			expect(dropped.Guard).toBe(3)
			for _, player in sim.Players do
				expect(sim.ServerNet.Server.Score(player)).toBe(0)
				for _, v in sim.Violations(player) do
					expect(v.Kind).toBe("Guard")
					expect(v.Severity).toBe("Info")
				end
			end
		end)

		it("scopes values by player, group and everyone, and fires to groups and lists", function()
			local sim = track.Loopback(Tour, { Mode = mode, Players = 3, Conditions = Kit.Realistic })
			local alice, bob, carol = sim.Players[1], sim.Players[2], sim.Players[3]
			local teams, notices = {}, {}
			for _, player in sim.Players do
				teams[player] = {}
				notices[player] = {}
				sim.As(player).Team.Observe(function(team)
					table.insert(teams[player], team)
				end)
				sim.As(player).Notice.On(function(text)
					table.insert(notices[player], text)
				end)
			end
			local red = sim.ServerNet.Group("Red")
			red:Add(alice)
			red:Add(bob)
			expect(red:Has(carol)).toBe(false)
			expect(#red:Players()).toBe(2)
			sim.Server.Team.Set("blue")
			sim.Server.Team.SetForGroup(red, "red")
			sim.Server.Team.SetFor(bob, "none")
			sim.Server.Lives.Set(3)
			sim.Server.Notice.FireGroup(red, "red team go")
			sim.Server.Notice.FireList({ carol, carol, alice }, "listed")
			sim.Server.Notice.FireFilter(function(p)
				return p ~= alice
			end, "filtered")
			sim.Run(Kit.RoundTrip * 2)

			expect(sim.As(alice).Team.Get()).toBe("red")
			expect(sim.As(bob).Team.Get()).toBe("none")
			expect(sim.As(carol).Team.Get()).toBe("blue")
			expect(sim.Server.Team.GetFor(alice)).toBe("red")
			expect(sim.Server.Team.Get()).toBe("blue")
			for _, player in sim.Players do
				expect(teams[player][1]).toBe("none") -- Observe fires now with the current value
				expect(sim.As(player).Lives.Get()).toBe(3)
			end
			expect(notices[alice]).toEqual({ "red team go", "listed" })
			expect(notices[bob]).toEqual({ "red team go", "filtered" })
			expect(notices[carol]).toEqual({ "listed", "filtered" })

			-- leaving the group falls back to the everyone value; clearing the override falls back to the group
			red:Remove(alice)
			sim.Server.Team.ClearFor(bob)
			sim.Run(Kit.RoundTrip * 2)
			expect(sim.As(alice).Team.Get()).toBe("blue")
			expect(sim.As(bob).Team.Get()).toBe("red")
			expect(teams[alice][#teams[alice]]).toBe("blue")

			-- a player who leaves leaves the group too
			sim.RemovePlayer(bob)
			expect(#red:Players()).toBe(0)
			red:Destroy()
			for _, player in { alice, carol } do
				expect(#sim.Violations(player)).toBe(0)
			end
		end)
	end)
end

describe("listener objects and hooks", function()
	it("supports Once, Wait, Disconnect and an Observe that stops, over a slow link", function()
		local sim = track.Loopback(Tour, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		local client = sim.As(alice)
		local once, all = {}, {}
		client.Notice.Once(function(text)
			table.insert(once, text)
		end)
		local connection = client.Notice.On(function(text)
			table.insert(all, text)
		end)
		local waited
		sim.Spawn(function()
			waited = client.Notice.Wait()
		end)
		local teams = {}
		local observer = client.Team.Observe(function(team)
			table.insert(teams, team)
		end)
		sim.Server.Notice.Fire(alice, "first")
		sim.Server.Notice.Fire(alice, "second")
		sim.Server.Team.Set("red")
		sim.Run(Kit.RoundTrip)
		expect(once).toEqual({ "first" })
		expect(waited).toBe("first")
		expect(all).toEqual({ "first", "second" })
		expect(teams).toEqual({ "none", "red" })
		connection:Disconnect()
		observer:Disconnect()
		expect(connection.Connected).toBe(false)
		sim.Server.Notice.Fire(alice, "third")
		sim.Server.Team.Set("blue")
		sim.Run(Kit.RoundTrip)
		expect(all).toEqual({ "first", "second" })
		expect(teams).toEqual({ "none", "red" })
		expect(client.Team.Get()).toBe("blue")
	end)

	it("discards a record an outbound Net.Use hook vetoes, on the client too", function()
		local sim = track.Loopback(Tour, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local alice = sim.Players[1]
		sim.ClientNet(alice).Use({
			Name = "Profanity",
			Outbound = function(ctx, data)
				return not (ctx.Event == "Tour.Lobby.Chat" and data == "badword")
			end,
		})
		local lines = {}
		sim.Server.Lobby.Chat.On(function(_player, text)
			table.insert(lines, text)
		end)
		for _, text in { "hi", "badword", "bye" } do
			sim.As(alice).Lobby.Chat.Fire(text)
		end
		sim.Run(Kit.RoundTrip)
		expect(lines).toEqual({ "hi", "bye" })
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("keeps Net.Iter entries of a player who left, with player.Parent == nil", function()
		local sim = track.Loopback(Tour, { Mode = "Integrity", Players = 3, Conditions = Kit.Realistic })
		local bob = sim.Players[2]
		local function poll()
			local got = {}
			for _, player, input in Net.Iter(sim.Server.Input) do
				table.insert(got, { player, input.seq })
			end
			return got
		end
		poll()
		for seq = 1, 3 do
			sim.As(bob).Input.Fire({ key = 1, seq = seq })
		end
		sim.Run(Kit.RoundTrip)
		sim.RemovePlayer(bob)
		local got = poll()
		expect(#got).toBe(3)
		expect(got[3][1]).toBe(bob)
		expect(got[3][2]).toBe(3)
		expect(bob.Parent).toBeNil()
		expect(#poll()).toBe(0)
	end)
end)

describe("late joiners", function()
	it("receive current values and group overrides when they join mid-session", function()
		local sim = track.Loopback(Tour, { Mode = "Integrity", Players = 2, Conditions = Kit.Realistic })
		local blue = sim.ServerNet.Group("Blue")
		sim.Server.Team.Set("red")
		sim.Server.Lives.Set(5)
		sim.Run(Kit.RoundTrip)
		local dave = sim.AddPlayer()
		blue:Add(dave)
		sim.Server.Team.SetForGroup(blue, "blue")
		sim.Run(Kit.RoundTrip * 2)
		expect(sim.As(dave).Team.Get()).toBe("blue")
		expect(sim.As(dave).Lives.Get()).toBe(5)
		expect(sim.As(sim.Players[1]).Team.Get()).toBe("red")
	end)
end)
