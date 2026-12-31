--!nonstrict
-- These cases check the public Guards against controlled player
-- positions, clocks and pings.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Guards = require(ReplicatedStorage.Packages.SignetGuards)

local Support = require(script.Parent.Support)

local describe, it = JestGlobals.describe, JestGlobals.it
local afterEach = JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip

local S = Support.new(Guards)
afterEach(S.Cleanup)
local expect = S.expect
local fakePlayer, scratch, character, part = S.fakePlayer, S.scratch, S.character, S.part
local context, identity, raised, each, contains = S.context, S.identity, S.raised, S.each, S.contains
local captureWarnings, count = S.captureWarnings, S.count

describe("SignetGuards: the package", function()
	it("exports the documented guards in a frozen table", function()
		local keys = {}
		for key, value in Guards do
			expect(type(value)).toBe("function")
			table.insert(keys, key)
		end
		table.sort(keys)
		expect(keys).toEqual({
			"All",
			"Any",
			"Budget",
			"Configure",
			"Cooldown",
			"Custom",
			"Distance",
			"For",
			"Forget",
			"ForgetAll",
			"HitAt",
			"Increasing",
			"LineOfSight",
			"Matches",
			"MaxSpeed",
			"Not",
			"OneOf",
			"Owner",
			"PositionAt",
			"Range",
			"Rate",
			"Sample",
			"Teleported",
			"Track",
			"Unique",
			"Untrack",
			"Within",
		})
		expect(table.isfrozen(Guards)).toBe(true)
	end)

	itLune("refuses to load on a client", function()
		TestHost.SetRealm("Client")
		local fresh = TestHost.Raw.NewRequireScope()
		local ok, err = pcall(fresh, ReplicatedStorage.Packages.SignetGuards)
		expect(ok).toBe(false)
		expect(contains(tostring(err), "SignetGuards is server-only")).toBe(true)
	end)

	it("raises argument errors on the caller's line", function()
		local line = 0
		local err = raised(function()
			line = debug.info(1, "l") + 1
			Guards.Cooldown(0)
		end)
		expect(contains(err, "SignetGuards.Cooldown: seconds must be a positive finite number, got 0")).toBe(true)
		expect(contains(err, `Specs.Guards.Guards.spec"]:{line}:`) or contains(err, `Specs.Guards.Guards.spec:{line}:`)).toBe(
			true
		)
		for _, case in
			{
				{
					function()
						Guards.Cooldown(-1)
					end,
					"seconds must be a positive finite number",
				},
				{
					function()
						Guards.Cooldown(0 / 0)
					end,
					"seconds must be a positive finite number",
				},
				{
					function()
						Guards.Cooldown(math.huge)
					end,
					"seconds must be a positive finite number",
				},
				{
					function()
						Guards.Cooldown("1" :: any)
					end,
					"seconds must be a positive finite number",
				},
				{
					function()
						Guards.Cooldown(1, 5 :: any)
					end,
					"options must be a table, got number",
				},
				{
					function()
						Guards.Cooldown(1, { slack = 1 } :: any)
					end,
					"unknown option slack (options: Slack, Key, MaxKeys)",
				},
				{
					function()
						Guards.Cooldown(1, { Slack = -0.1 })
					end,
					"Slack must be a finite number >= 0",
				},
				{
					function()
						Guards.Cooldown(1, { Slack = 1 })
					end,
					"Slack (1) must be smaller than seconds (1)",
				},
				{
					function()
						Guards.Distance(5 :: any, 8)
					end,
					"getTarget must be a function, got number",
				},
				{
					function()
						Guards.Distance(identity, -1)
					end,
					"maxStuds must be a finite number >= 0",
				},
				{
					function()
						Guards.Distance(identity, 8, { Slack = 0 / 0 })
					end,
					"Slack must be a finite number",
				},
				{
					function()
						Guards.Distance(identity, 8, { PingSpeed = -1 })
					end,
					"PingSpeed must be a finite",
				},
				{
					function()
						Guards.Distance(identity, 8, { From = 1 } :: any)
					end,
					"From must be a function",
				},
				{
					function()
						Guards.Distance(identity, 8, { Reach = 1 } :: any)
					end,
					"unknown option Reach",
				},
				{
					function()
						Guards.MaxSpeed(nil :: any, 10)
					end,
					"getPosition must be a function, got nil",
				},
				{
					function()
						Guards.MaxSpeed(identity, 0)
					end,
					"studsPerSecond must be a positive finite number",
				},
				{
					function()
						Guards.MaxSpeed(identity, 10, { Slack = -1 })
					end,
					"Slack must be a finite number >= 0",
				},
				{
					function()
						Guards.MaxSpeed(identity, 10, { From = 5 } :: any)
					end,
					"From must be a function, got number",
				},
				{
					function()
						Guards.MaxSpeed(identity, 10, { Reach = 1 } :: any)
					end,
					"unknown option Reach (options: Slack, From, MaxPause)",
				},
				{
					function()
						Guards.Range(identity, 5, 1)
					end,
					"min (5) is greater than max (1)",
				},
				{
					function()
						Guards.Range(identity, 0 / 0, 1)
					end,
					"min and max must be numbers",
				},
				{
					function()
						Guards.Range("x" :: any, 0, 1)
					end,
					"getValue must be a function, got string",
				},
				{
					function()
						Guards.Owner(identity, { Attribute = "" })
					end,
					"Attribute must be a non-empty string",
				},
				{
					function()
						Guards.Owner(identity, { Owner = "Self" } :: any)
					end,
					"unknown option Owner",
				},
				{
					function()
						Guards.Within(identity, "Workspace" :: any)
					end,
					"container must be an Instance or a function",
				},
				{
					function()
						Guards.All()
					end,
					"SignetGuards.All: needs at least one guard",
				},
				{
					function()
						Guards.Any(identity, 3 :: any)
					end,
					"SignetGuards.Any: guard 2 must be a function, got number",
				},
				{
					function()
						Guards.Teleported(nil :: any)
					end,
					"SignetGuards.Teleported: player is nil",
				},
				{
					function()
						Guards.Teleported(fakePlayer() :: any, Vector3.new(0 / 0, 0, 0))
					end,
					"SignetGuards.Teleported: position must be a finite Vector3",
				},
				{
					function()
						Guards.Teleported(fakePlayer() :: any, "lobby" :: any)
					end,
					"SignetGuards.Teleported: position must be a finite Vector3, got lobby",
				},
				{
					function()
						Guards.Teleported(fakePlayer() :: any, Vector3.new(0, math.huge, 0))
					end,
					"SignetGuards.Teleported: position must be a finite Vector3",
				},
				{
					function()
						Guards.MaxSpeed(identity, 10, { MaxPause = 0.9 })
					end,
					"SignetGuards.MaxSpeed: MaxPause must be a finite number >= 1, got 0.9",
				},
				{
					function()
						Guards.Owner(identity, {
							Attribute = "OwnerUserId",
							OwnerOf = function()
								return nil
							end,
						})
					end,
					"SignetGuards.Owner: ",
				},
				{
					function()
						Guards.Increasing(identity, { Start = 0 / 0 })
					end,
					"SignetGuards.Increasing: Start must be",
				},
				{
					function()
						Guards.Forget(Guards.Cooldown(1), nil :: any)
					end,
					"SignetGuards.Forget: ",
				},
				{
					function()
						Guards.Forget(identity, fakePlayer() :: any)
					end,
					"SignetGuards.Forget: ",
				},
				{
					function()
						Guards.ForgetAll(identity)
					end,
					"SignetGuards.ForgetAll: ",
				},
				{
					function()
						Guards.Cooldown(1, { Key = "id" } :: any)
					end,
					"SignetGuards.Cooldown: Key must be a function, got string",
				},
				{
					function()
						Guards.Cooldown(1, { Key = identity, MaxKeys = 0 })
					end,
					"MaxKeys must be a whole number >= 1, got 0",
				},
				{
					function()
						Guards.Cooldown(1, { MaxKeys = 1.5 })
					end,
					"MaxKeys must be a whole number >= 1, got 1.5",
				},
				{
					function()
						Guards.Distance(identity, 8, { PingSpeed = "fast" } :: any)
					end,
					"PingSpeed must be a number or a function, got string",
				},
				{
					function()
						Guards.Owner(identity, { OwnerOf = true } :: any)
					end,
					"OwnerOf must be a function, got boolean",
				},
				{
					function()
						Guards.Rate(0, 1)
					end,
					"SignetGuards.Rate: count must be a whole number >= 1, got 0",
				},
				{
					function()
						Guards.Rate(2.5, 1)
					end,
					"count must be a whole number >= 1, got 2.5",
				},
				{
					function()
						Guards.Rate(3, 0)
					end,
					"SignetGuards.Rate: seconds must be a positive finite number",
				},
				{
					function()
						Guards.Rate(3, 1, { Slack = 1 } :: any)
					end,
					"unknown option Slack (options: Key, MaxKeys)",
				},
				{
					function()
						Guards.Budget(5 :: any, 10)
					end,
					"SignetGuards.Budget: getCost must be a function, got number",
				},
				{
					function()
						Guards.Budget(identity, math.huge)
					end,
					"perSecond must be a positive finite number",
				},
				{
					function()
						Guards.Budget(identity, 10, { Burst = 0 })
					end,
					"Burst must be a positive finite number, got 0",
				},
				{
					function()
						Guards.Unique(identity, 0)
					end,
					"SignetGuards.Unique: seconds must be a positive number (math.huge for the session), got 0",
				},
				{
					function()
						Guards.Unique(identity, 0 / 0)
					end,
					"seconds must be a positive number",
				},
				{
					function()
						Guards.Unique(identity, 1, { MaxKeys = -1 })
					end,
					"MaxKeys must be a whole number >= 1, got -1",
				},
				{
					function()
						Guards.Increasing(identity, { MaxStep = 0 })
					end,
					"SignetGuards.Increasing: MaxStep must be a positive finite number, got 0",
				},
				{
					function()
						Guards.Increasing(nil :: any)
					end,
					"getValue must be a function, got nil",
				},
				{
					function()
						Guards.Matches(identity, 5 :: any)
					end,
					"SignetGuards.Matches: getTruth must be a function, got number",
				},
				{
					function()
						Guards.Matches(identity, identity, -1)
					end,
					"tolerance must be a finite number >= 0, got -1",
				},
				{
					function()
						Guards.OneOf(identity, { "Sword", "Bow" } :: any)
					end,
					"SignetGuards.OneOf: allowed must be a set ([value] = true), got a string value (a list?)",
				},
				{
					function()
						Guards.OneOf(identity, "Sword" :: any)
					end,
					"allowed must be a set table or a function, got string",
				},
				{
					function()
						Guards.LineOfSight(identity, { Raycast = workspace } :: any)
					end,
					"SignetGuards.LineOfSight: Raycast must be a function, got Instance",
				},
				{
					function()
						Guards.LineOfSight(identity, { Slack = -1 })
					end,
					"Slack must be a finite number >= 0",
				},
				{
					function()
						Guards.Custom("", identity)
					end,
					"SignetGuards.Custom: name must be a non-empty string",
				},
				{
					function()
						Guards.Custom("Stunned", nil :: any)
					end,
					"SignetGuards.Custom: check must be a function, got nil",
				},
				{
					function()
						Guards.Not(true :: any)
					end,
					"SignetGuards.Not: guard must be a function, got boolean",
				},
				{
					function()
						Guards.For({} :: any)
					end,
					"SignetGuards.For: face must be a Signet server face (one with Guard), got table",
				},
				{
					function()
						Guards.Configure(nil :: any)
					end,
					"SignetGuards.Configure: options must be a table, got nil",
				},
				{
					function()
						Guards.Configure({ Position = identity } :: any)
					end,
					"unknown option Position (options: PlayerPosition, PingSpeed)",
				},
				{
					function()
						Guards.Configure({ PlayerPosition = Vector3.zero } :: any)
					end,
					"PlayerPosition must be a function, got Vector3",
				},
				{
					function()
						Guards.Configure({ PingSpeed = -2 })
					end,
					"PingSpeed must be a finite number >= 0, got -2",
				},
			}
		do
			local message = raised(case[1])
			expect({ message = message, has = contains(message, case[2]) }).toEqual({ message = message, has = true })
			expect(contains(message, "Specs.Guards.Guards.spec")).toBe(true)
		end
	end)
end)

describe("SignetGuards.Cooldown", function()
	it("keeps its own record per player, on the clock of Signet's context", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(0.5, { Slack = 0 })
		expect(guard(player, nil, context(0.1, 0))).toBe(true) -- the simulation clock starts at 0
		expect(guard(player, nil, context(0.5, 0.1))).toBe(false)
		expect(guard(player, nil, context(0.7, 0.1))).toBe(true)
		expect(guard(fakePlayer(), nil, context(0.7, 0.1))).toBe(true)
	end)

	it("ignores context.LastAccepted", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(0.5)
		expect(guard(player, nil, context(100, 99.9))).toBe(true)
		expect(guard(player, nil, context(100.1, 0))).toBe(false)
		expect(guard(player, nil, context(101, 0 / 0))).toBe(true)
	end)

	it("refuses a context time that is not finite, and records nothing", function()
		local player = fakePlayer()
		local guard = Guards.Cooldown(0.5)
		expect(guard(player, nil, context(0 / 0, 0))).toBe(false)
		expect(guard(player, nil, context(100, 0))).toBe(true)
	end)

	it("reads the server's clock when a plain table stands where the context would", function()
		TestHost.Pause()
		local player = fakePlayer()
		local guard = Guards.Cooldown(0.5)
		expect(guard(player, nil, S.forged(100, 0))).toBe(true)
		expect(guard(player, nil, S.forged(200, 0))).toBe(false)
	end)

	it("keeps its own per-player clock without a context (tuple faces), recorded only on a pass", function()
		TestHost.Pause()
		local alice, bob = fakePlayer(), fakePlayer()
		local guard = Guards.Cooldown(1)
		expect(guard(alice, 7)).toBe(true)
		expect(guard(alice, 7)).toBe(false)
		expect(guard(bob, 7)).toBe(true)
		TestHost.Advance(0.5)
		expect(guard(alice, 7)).toBe(false)
		TestHost.Advance(0.55)
		expect(guard(alice, 7)).toBe(true)
		expect(guard(alice, 7)).toBe(false)
		expect(guard(bob, 7, { Now = "soon" } :: any)).toBe(true)
		expect(guard(bob, 7, { Now = "soon" } :: any)).toBe(false)
	end)

	it("records nothing for a player who already left", function()
		TestHost.Pause()
		local gone = fakePlayer()
		gone.Parent = nil
		local guard = Guards.Cooldown(10)
		expect(guard(gone, nil)).toBe(true)
		expect(guard(gone, nil)).toBe(true)
	end)
end)

describe("SignetGuards.Distance", function()
	it("allows maxStuds + Slack (2 studs) from the HumanoidRootPart", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.Distance(identity, 8)
		expect(guard(player, Vector3.new(9.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(0, 0, 10))).toBe(true)
		expect(guard(player, Vector3.new(10.1, 0, 0))).toBe(false)
		local tight = Guards.Distance(identity, 8, { Slack = 0 })
		expect(tight(player, Vector3.new(8, 0, 0))).toBe(true)
		expect(tight(player, Vector3.new(8.1, 0, 0))).toBe(false)
	end)

	it("adds PingSpeed x ping: the Humanoid's WalkSpeed by default, at least 16, ping capped at 1 s", function()
		local player = fakePlayer({ Character = character(Vector3.zero, 16), Ping = 0.25 })
		local guard = Guards.Distance(identity, 8)
		-- The reach is 8 + 2 + 16 x 0.25 = 14 studs.
		expect(guard(player, Vector3.new(13.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(14.1, 0, 0))).toBe(false)
		-- A slowed player keeps the allowance for a target that still runs.
		player.Character = character(Vector3.zero, 4)
		expect(guard(player, Vector3.new(13.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(14.1, 0, 0))).toBe(false)
		player.Character = character(Vector3.zero, 40)
		-- The reach is 8 + 2 + 40 x 0.25 = 20 studs.
		expect(guard(player, Vector3.new(19.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(20.1, 0, 0))).toBe(false)
		-- Without a Humanoid the speed defaults to 16 studs/s.
		player.Character = character(Vector3.zero)
		expect(guard(player, Vector3.new(13.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(14.1, 0, 0))).toBe(false)
		player.Ping = 30
		expect(guard(player, Vector3.new(25.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(26.1, 0, 0))).toBe(false)
		player.Ping = 0 / 0
		expect(guard(player, Vector3.new(10.1, 0, 0))).toBe(false)
		local still = Guards.Distance(identity, 8, { PingSpeed = 0 })
		player.Ping = 0.25
		expect(still(player, Vector3.new(10.1, 0, 0))).toBe(false)
		-- A player without GetNetworkPing gets no ping allowance.
		local bare = { Character = character(Vector3.zero), Parent = Players }
		expect(guard(bare, Vector3.new(9.9, 0, 0))).toBe(true)
		expect(guard(bare, Vector3.new(10.1, 0, 0))).toBe(false)
	end)

	it("measures to a Vector3, the box of a BasePart or a Model's pivot", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.Distance(identity, 8)
		-- The part's near face is 2 studs closer than its Position.
		local slab = Vector3.new(4, 1, 1)
		expect(guard(player, part(Vector3.new(11.9, 0, 0), slab))).toBe(true)
		expect(guard(player, part(Vector3.new(12.1, 0, 0), slab))).toBe(false)
		local near = scratch("Model", Workspace)
		local primary = part(Vector3.new(0, 9, 0))
		primary.Parent = near
		near.PrimaryPart = primary
		expect(guard(player, near)).toBe(true)
		primary.Position = Vector3.new(0, 11, 0)
		expect(guard(player, near)).toBe(false)
		expect(guard(player, scratch("Folder", Workspace))).toBe(false)
		expect(guard(player, "here")).toBe(false)
		expect(guard(player, { X = 0, Y = 0, Z = 0 })).toBe(false)
		expect(guard(player, nil)).toBe(false)
		expect(guard(player, Vector3.new(0 / 0, 0, 0))).toBe(false)
		expect(guard(player, Vector3.new(math.huge, 0, 0))).toBe(false)
	end)

	it("needs a position: options.From, else the HumanoidRootPart, else the PrimaryPart", function()
		local guard = Guards.Distance(identity, 8)
		expect(guard(fakePlayer(), Vector3.zero)).toBe(false)
		local noRoot = character(nil)
		local player = fakePlayer({ Character = noRoot })
		expect(guard(player, Vector3.zero)).toBe(false)
		local primary = part(Vector3.new(50, 0, 0))
		primary.Parent = noRoot
		noRoot.PrimaryPart = primary
		expect(guard(player, Vector3.new(55, 0, 0))).toBe(true)
		expect(guard(player, Vector3.zero)).toBe(false)

		local seat = Vector3.new(100, 0, 0)
		local custom = Guards.Distance(identity, 8, {
			From = function(p)
				return if p == player then seat else nil
			end,
		})
		expect(custom(player, Vector3.new(105, 0, 0))).toBe(true)
		expect(custom(player, Vector3.new(55, 0, 0))).toBe(false)
		expect(custom(fakePlayer({ Character = character(Vector3.zero) }), Vector3.zero)).toBe(false)
	end)

	it("refuses on payloads its getter cannot read, and warns once per guard when the getter raises", function()
		local warned = captureWarnings()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.Distance(function(_, hit)
			return hit.target
		end, 8)
		expect(guard(player, { target = Vector3.new(1, 0, 0) })).toBe(true)
		for _, payload in each(nil, 5, "x", true, {}, { target = "here" }) do
			expect(guard(player, payload)).toBe(false)
		end
		expect(count(warned, "SignetGuards.Distance: getTarget raised")).toBe(1)
		local position = Guards.Distance(identity, 8, {
			From = function()
				error("no seat")
			end,
		})
		expect(position(player, Vector3.zero)).toBe(false)
		expect(position(player, Vector3.zero)).toBe(false)
		expect(count(warned, "SignetGuards.Distance: options.From raised (")).toBe(1)
		expect(#warned).toBe(2)
	end)
end)

describe("SignetGuards.MaxSpeed", function()
	it("judges each claim against the last accepted one: studsPerSecond x elapsed + the carried allowance", function()
		local player = fakePlayer({ Character = character(Vector3.new(500, 0, 0)) })
		local guard = Guards.MaxSpeed(identity, 10)
		expect(guard(player, Vector3.new(500, 0, 0), context(10, 0))).toBe(true)
		-- One second at 10 studs/s plus 2 studs of slack and no ping gives 12 studs.
		-- Moving 11 leaves 1.
		expect(guard(player, Vector3.new(511, 0, 0), context(11, 0))).toBe(true)
		-- Moving 10.5 of the available 10 + 1 studs leaves 0.5.
		expect(guard(player, Vector3.new(521.5, 0, 0), context(12, 0))).toBe(true)
		-- The claim needs 10.75 studs and only 10 + 0.5 are available.
		expect(guard(player, Vector3.new(532.25, 0, 0), context(13, 0))).toBe(false)
		-- A refused claim leaves the last position at 521.5 and the time at 12 s.
		expect(guard(player, Vector3.new(531.5, 0, 0), context(13, 0))).toBe(true)
		-- A clock that runs backwards adds no time, so only the 0.5
		-- studs carried over remain.
		expect(guard(player, Vector3.new(531.9, 0, 0), context(12, 0))).toBe(true)
		expect(guard(player, Vector3.new(532.25, 0, 0), context(12, 0))).toBe(false)
		-- Nor does the second from 12 to 13 count twice.
		expect(guard(player, Vector3.new(532.25, 0, 0), context(13, 0))).toBe(false)
	end)

	it("grants the lag allowance once: a burst or stream of maximum claims fails after the first", function()
		-- Even a 30 s ping counts as only 1 s.
		local player = fakePlayer({ Character = character(Vector3.zero), Ping = 30 })
		-- The allowance is 60 x 1 + 2 = 62 studs.
		local guard = Guards.MaxSpeed(identity, 60, { MaxPause = 20 })
		expect(guard(player, Vector3.zero, context(100, 0))).toBe(true)
		expect(guard(player, Vector3.new(62.5, 0, 0), context(100, 0))).toBe(false)
		expect(guard(player, Vector3.new(61.5, 0, 0), context(100, 0))).toBe(true)
		expect(guard(player, Vector3.new(62.5, 0, 0), context(100, 0))).toBe(false)
		-- Send eight claims a second at the limit. Only elapsed time
		-- can refill the allowance.
		local x, t = 61.5, 100
		for _ = 1, 8 do
			t += 0.125 -- 60 x 0.125 = 7.5 studs
			-- The 8.5 studs exceed the 7.5 + 0.5 available.
			expect(guard(player, Vector3.new(x + 8.5, 0, 0), context(t, 0))).toBe(false)
			x += 7.5
			expect(guard(player, Vector3.new(x, 0, 0), context(t, 0))).toBe(true)
		end
		-- A fresh allowance on every claim would multiply the distance a player could
		-- cover in one second.
		t += 10
		-- The move spends 10 of 600.5 studs.
		expect(guard(player, Vector3.new(x + 10, 0, 0), context(t, 0))).toBe(true)
		-- The extra 62.5 studs exceed the cap of 62.
		expect(guard(player, Vector3.new(x + 72.5, 0, 0), context(t, 0))).toBe(false)
		expect(guard(player, Vector3.new(x + 71.5, 0, 0), context(t, 0))).toBe(true)
	end)

	it("lets an honest client at full speed through network jitter up to its ping", function()
		local player = fakePlayer({ Character = character(Vector3.zero), Ping = 0.2 })
		local guard = Guards.MaxSpeed(identity, 10, { Slack = 0 }) -- allowance of 10 x 0.2 studs
		-- Send 20 claims per second at 9.9 studs/s. Keep them in order while varying
		-- the one-way delay from 0 to 0.2 s.
		local delays = { 0, 0.2, 0, 0.2, 0.1, 0, 0.2, 0.2, 0, 0.15, 0.05, 0.2 }
		local arrived = 0
		for i = 0, 199 do
			local sent = i * 0.05
			arrived = math.max(arrived, 50 + sent + delays[i % #delays + 1])
			expect({ i, (guard(player, Vector3.new(sent * 9.9, 0, 0), context(arrived, 0))) }).toEqual({ i, true })
		end
	end)

	it("sizes the allowance studsPerSecond x ping + Slack, the ping capped at 1 s", function()
		local player = fakePlayer({ Character = character(Vector3.zero), Ping = 0.5 })
		local guard = Guards.MaxSpeed(identity, 10, { Slack = 0, MaxPause = 2 })
		expect(guard(player, Vector3.zero, context(1, 0))).toBe(true)
		-- The 15.5 studs exceed the 10 + 5 available.
		expect(guard(player, Vector3.new(15.5, 0, 0), context(2, 0))).toBe(false)
		expect(guard(player, Vector3.new(14.5, 0, 0), context(2, 0))).toBe(true)
		player.Ping = 10 -- counts as 1 s
		-- Moving 5 of 20.5 studs leaves 15.5, but only 10 can carry over.
		expect(guard(player, Vector3.new(19.5, 0, 0), context(4, 0))).toBe(true)
		-- The 10.5 studs exceed the 10 carried over.
		expect(guard(player, Vector3.new(30, 0, 0), context(4, 0))).toBe(false)
		expect(guard(player, Vector3.new(29, 0, 0), context(4, 0))).toBe(true)
	end)

	it("judges a join or a respawn from the character's root: an arbitrary or stale first claim fails", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		-- The first claim may be 10 x 1 s + 2 studs from the root.
		local guard = Guards.MaxSpeed(identity, 10)
		local other = Guards.MaxSpeed(identity, 10)
		expect(guard(player, Vector3.new(5000, 0, 0), context(1, 0))).toBe(false)
		expect(other(player, Vector3.new(5, 0, 0), context(1, 0))).toBe(true)
		expect(guard(player, Vector3.new(12.5, 0, 0), context(1, 0))).toBe(false)
		expect(guard(player, Vector3.new(11.5, 0, 0), context(1, 0))).toBe(true)
		expect(guard(player, Vector3.new(20, 0, 0), context(2, 0))).toBe(true)
		-- A respawn starts at the new Character. Claims from the previous life or an
		-- unrelated position must fail.
		player.Character = character(Vector3.new(1000, 0, 0))
		-- The client sends this claim before respawning.
		expect(guard(player, Vector3.new(22, 0, 0), context(2.05, 0))).toBe(false)
		expect(guard(player, Vector3.new(-3000, 0, 0), context(2.05, 0))).toBe(false)
		expect(guard(player, Vector3.new(1002, 0, 0), context(2.05, 0))).toBe(true)
		expect(other(player, Vector3.new(10, 0, 0), context(2.05, 0))).toBe(false)
		expect(other(player, Vector3.new(1005, 0, 0), context(2.05, 0))).toBe(true)
		-- A refusal stores nothing, so waiting after it buys no distance.
		player.Character = character(Vector3.new(-1000, 0, 0))
		expect(guard(player, Vector3.zero, context(3, 0))).toBe(false)
		expect(guard(player, Vector3.new(-987.5, 0, 0), context(4, 0))).toBe(false)
		expect(guard(player, Vector3.new(-988.5, 0, 0), context(4, 0))).toBe(true)
		-- Without a HumanoidRootPart the character's PrimaryPart gives the position.
		local model = character(nil)
		local primary = part(Vector3.new(0, 300, 0))
		primary.Parent = model
		model.PrimaryPart = primary
		player.Character = model
		expect(guard(player, Vector3.new(-988.5, 0, 0), context(5, 0))).toBe(false)
		expect(guard(player, Vector3.new(0, 310, 0), context(5, 0))).toBe(true)
	end)

	it("Teleported restarts every MaxSpeed from the destination: a claim sent before the move fails", function()
		TestHost.Pause()
		local player = fakePlayer({ Character = character(Vector3.zero), Ping = 0.1 })
		local root = player.Character:FindFirstChild("HumanoidRootPart")
		-- The client drives a vehicle at 40 studs/s and sends 20 claims per second.
		local vehicle = Guards.MaxSpeed(identity, 60)
		local dash = Guards.MaxSpeed(identity, 60)
		local x = 0
		for _ = 1, 20 do
			x += 2
			expect(vehicle(player, Vector3.new(x, 0, 0))).toBe(true)
			TestHost.Advance(0.05)
		end
		expect(dash(player, Vector3.new(x, 0, 0))).toBe(true)
		-- The server moves the root 1,000 studs before calling Teleported, so the root
		-- gives the destination.
		local lobby = Vector3.new(x + 1000, 0, 0)
		root.Position = lobby
		Guards.Teleported(player)
		TestHost.Advance(0.05)
		-- The client sends this claim before it sees the move.
		expect(vehicle(player, Vector3.new(x + 2, 0, 0))).toBe(false)
		expect(dash(player, Vector3.new(x + 4, 0, 0))).toBe(false)
		-- Claims from the destination must pass immediately.
		for i = 1, 20 do
			expect(vehicle(player, lobby + Vector3.new(2 * i, 0, 0))).toBe(true)
			TestHost.Advance(0.05)
		end
		expect(dash(player, lobby + Vector3.new(10, 0, 0))).toBe(true)
		-- The server leaves the root in place. The explicit
		-- destination must take precedence.
		Guards.Teleported(player, Vector3.new(0, 500, 0))
		expect(vehicle(player, lobby + Vector3.new(42, 0, 0))).toBe(false)
		expect(vehicle(player, Vector3.new(0, 502, 0))).toBe(true)
		-- With neither a destination nor a character, no claim can be judged.
		player.Character = nil
		Guards.Teleported(player)
		expect(vehicle(player, Vector3.new(0, 502, 0))).toBe(false)
	end)

	it("takes the known position from options.From, and refuses while there is none", function()
		local seats = {}
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local seated = Guards.MaxSpeed(identity, 10, {
			From = function(p)
				return seats[p]
			end,
		})
		seats[player] = Vector3.new(0, 0, 300)
		expect(seated(player, Vector3.new(0, 0, 11), context(1, 0))).toBe(false)
		expect(seated(player, Vector3.new(0, 0, 311), context(1, 0))).toBe(true)
		-- The character's root is no substitute for a From that answers nil.
		local other = fakePlayer({ Character = character(Vector3.zero) })
		expect(seated(other, Vector3.zero, context(1, 0))).toBe(false)
		expect(Guards.Not(seated)(other, Vector3.zero, context(1, 0))).toBe(false)
		-- A non-finite position counts as none.
		seats[player] = Vector3.new(0 / 0, 0, 0)
		Guards.Teleported(player)
		expect(seated(player, Vector3.new(0, 0, 311), context(1, 0))).toBe(false)
	end)

	it("refuses and warns once when options.From raises", function()
		local warned = captureWarnings()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local broken = Guards.MaxSpeed(identity, 10, {
			From = function()
				error("no seat")
			end,
		})
		expect(broken(player, Vector3.zero, context(1, 0))).toBe(false)
		Guards.Teleported(player)
		expect(broken(player, Vector3.zero, context(1, 0))).toBe(false)
		expect(count(warned, "SignetGuards.MaxSpeed: options.From raised (")).toBe(1)
		expect(#warned).toBe(1)
	end)

	it("refuses non-finite claims, which never become the start", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.MaxSpeed(identity, 10)
		for _, claim in { Vector3.new(0 / 0, 0, 0), Vector3.new(0, math.huge, 0), Vector3.new(0, 0, -math.huge) } do
			expect(guard(player, claim, context(1, 0))).toBe(false)
		end
		expect(guard(player, Vector3.new(7, 0, 0), context(1, 0))).toBe(true)
		expect(guard(player, Vector3.new(7.5, 0, 0), context(1, 0))).toBe(true)
		expect(guard(player, Vector3.new(0 / 0, 0, 0), context(2, 0))).toBe(false)
		expect(guard(player, Vector3.new(19, 0, 0), context(2, 0))).toBe(true)
	end)

	it("uses its own clock without a context, and records nothing for a departed player", function()
		TestHost.Pause()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.MaxSpeed(identity, 10)
		expect(guard(player, Vector3.zero)).toBe(true)
		expect(guard(player, Vector3.new(6, 0, 0))).toBe(false)
		TestHost.Advance(0.5)
		expect(guard(player, Vector3.new(6, 0, 0))).toBe(true)
		-- Each claim is judged from the root, so 22 studs apart is no contradiction.
		local gone = fakePlayer({ Character = character(Vector3.zero) })
		gone.Parent = nil
		expect(guard(gone, Vector3.new(11, 0, 0))).toBe(true)
		expect(guard(gone, Vector3.new(-11, 0, 0))).toBe(true)
	end)

	it("refuses claims its getter cannot read, warning once", function()
		local warned = captureWarnings()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.MaxSpeed(function(_, dash)
			return dash.to
		end, 10)
		for _, payload in each(nil, 1, "x", {}, { to = "there" }, { to = { X = 1, Y = 2, Z = 3 } }) do
			expect(guard(player, payload, context(1, 0))).toBe(false)
		end
		expect(guard(player, { to = Vector3.zero }, context(1, 0))).toBe(true)
		expect(#warned).toBe(1)
		expect(count(warned, "SignetGuards.MaxSpeed: getPosition raised (")).toBe(1)
	end)
end)

describe("SignetGuards.Range", function()
	it("accepts finite numbers in [min, max] only", function()
		local player = fakePlayer()
		local guard = Guards.Range(identity, 1, 4)
		for _, value in { 1, 2.5, 4 } do
			expect(guard(player, value)).toBe(true)
		end
		for _, value in each(0.99, 4.01, 0 / 0, math.huge, -math.huge, "2", nil, true, {}) do
			expect(guard(player, value)).toBe(false)
		end
		-- A range may have infinite bounds, but each value must be finite.
		local open = Guards.Range(identity, 0, math.huge)
		expect(open(player, 1e300)).toBe(true)
		expect(open(player, math.huge)).toBe(false)
		local warned = captureWarnings()
		local nested = Guards.Range(function(_, place)
			return place.height
		end, 0, 64)
		expect(nested(player, { height = 10 })).toBe(true)
		expect(nested(player, nil)).toBe(false)
		expect(nested(player, false)).toBe(false)
		expect(count(warned, "SignetGuards.Range: getValue raised (")).toBe(1)
	end)
end)

describe("SignetGuards.Owner", function()
	it("accepts what is in the Character or the Backpack, or carries the owner attribute", function()
		local model = character(Vector3.zero)
		local player = fakePlayer({ Character = model })
		local backpack = scratch("Folder")
		local gui = scratch("Folder")
		player.Children.Backpack = backpack
		player.Children.PlayerGui = gui
		local guard = Guards.Owner(identity)
		local sword = scratch("Tool", model)
		local spare = scratch("Tool", backpack)
		local frame = scratch("Frame", gui)
		local elsewhere = scratch("Tool", Workspace)
		expect(guard(player, sword)).toBe(true)
		expect(guard(player, model)).toBe(true)
		expect(guard(player, spare)).toBe(true)
		-- A tool shown in a shop's ViewportFrame lies in PlayerGui and is not owned.
		expect(guard(player, frame)).toBe(false)
		expect(guard(player, elsewhere)).toBe(false)
		expect(guard(fakePlayer({ Character = character(Vector3.zero) }), sword)).toBe(false)
		local stamped = Guards.Owner(identity, { Attribute = "OwnerUserId" })
		elsewhere:SetAttribute("OwnerUserId", player.UserId)
		expect(stamped(player, elsewhere)).toBe(true)
		expect(guard(player, elsewhere)).toBe(false)
		elsewhere:SetAttribute("OwnerUserId", player.UserId + 1)
		expect(stamped(player, elsewhere)).toBe(false)
		for _, payload in each(nil, "Tool", 5, {}, Vector3.zero) do
			expect(guard(player, payload)).toBe(false)
		end
		-- A player without a character or containers owns nothing.
		expect(guard({ UserId = 1, Parent = Players }, sword)).toBe(false)
	end)
end)

describe("SignetGuards.Within", function()
	it("accepts descendants of a fixed or per-player container, never the container itself", function()
		local arena = scratch("Folder", Workspace)
		local block = scratch("Part", arena)
		local outside = scratch("Part", Workspace)
		local player = fakePlayer()
		local guard = Guards.Within(identity, arena)
		expect(guard(player, block)).toBe(true)
		expect(guard(player, arena)).toBe(false)
		expect(guard(player, outside)).toBe(false)
		for _, payload in each(nil, "Part", {}, 3) do
			expect(guard(player, payload)).toBe(false)
		end
		local plots = { [player] = arena }
		local own = Guards.Within(identity, function(p)
			return plots[p]
		end)
		expect(own(player, block)).toBe(true)
		expect(own(fakePlayer(), block)).toBe(false)
		local warned = captureWarnings()
		local broken = Guards.Within(identity, function()
			error("no plots yet")
		end)
		expect(broken(player, block)).toBe(false)
		expect(broken(player, block)).toBe(false)
		expect(count(warned, "SignetGuards.Within: container raised (")).toBe(1)
		expect(#warned).toBe(1)
	end)
end)

describe("SignetGuards.All and Any", function()
	local function spy(result, log, name)
		return function(_player, _data, ...)
			table.insert(log, { name, select("#", ...), (...) })
			return result
		end
	end

	it("All: every guard in order, stopping at the first refusal, context passed through", function()
		local player = fakePlayer()
		local log = {}
		local ctx = context(1, 0)
		expect(Guards.All(spy(true, log, "a"), spy(true, log, "b"))(player, 1, ctx)).toBe(true)
		expect(log).toEqual({ { "a", 1, ctx }, { "b", 1, ctx } })
		table.clear(log)
		expect(Guards.All(spy(false, log, "a"), spy(true, log, "b"))(player, 1, ctx)).toBe(false)
		expect(log).toEqual({ { "a", 1, ctx } })
		-- A tuple face supplies no context, so the combinators must pass none on.
		table.clear(log)
		expect(Guards.All(spy(true, log, "a"))(player, 1)).toBe(true)
		expect(log).toEqual({ { "a", 0 } })
		-- Only the boolean true passes.
		for _, result in each(nil, 1, "yes") do
			expect(Guards.All(spy(result, {}, "x"))(player, 1)).toBe(false)
		end
	end)

	it("All: a refusal before the cooldown never spends it", function()
		TestHost.Pause()
		local player = fakePlayer()
		local open = false
		local guard = Guards.All(function()
			return open
		end, Guards.Cooldown(5))
		expect(guard(player, nil)).toBe(false)
		open = true
		expect(guard(player, nil)).toBe(true)
		expect(guard(player, nil)).toBe(false)
	end)

	it("All: the order of its guards decides nothing, because a refused event uses up nothing", function()
		local function shot(_, d)
			return d.shot
		end
		local function power(_, d)
			return d.power
		end
		local range = Guards.Range(power, 0, 10)
		for _, guard in
			{
				Guards.All(Guards.Unique(shot, math.huge), Guards.Rate(1, 1), range),
				Guards.All(range, Guards.Rate(1, 1), Guards.Unique(shot, math.huge)),
			}
		do
			local player = fakePlayer()
			expect(guard(player, { shot = 7, power = 50 }, context(1, 0))).toBe(false)
			expect(guard(player, { shot = 7, power = 5 }, context(1, 0))).toBe(true)
			expect(guard(player, { shot = 8, power = 5 }, context(1, 0))).toBe(false)
			expect(guard(player, { shot = 8, power = 5 }, context(2, 0))).toBe(true)
			expect(guard(player, { shot = 8, power = 5 }, context(3, 0))).toBe(false)
		end
	end)

	it("Any: the first pass wins, in order", function()
		local player = fakePlayer()
		local log = {}
		expect(Guards.Any(spy(false, log, "a"), spy(true, log, "b"), spy(true, log, "c"))(player, 1)).toBe(true)
		expect(log).toEqual({ { "a", 0 }, { "b", 0 } })
		expect(Guards.Any(spy(false, {}, "a"), spy("yes", {}, "b"))(player, 1)).toBe(false)
	end)
end)

describe("SignetGuards: position sources", function()
	it("Distance measures from From: a Vector3, a BasePart or a Model, with or without a character", function()
		local vehicle = scratch("Model", Workspace)
		local seat = part(Vector3.new(500, 0, 0))
		seat.Parent = vehicle
		vehicle.PrimaryPart = seat
		local mounts = {}
		local guard = Guards.Distance(identity, 8, {
			From = function(p)
				return mounts[p]
			end,
		})
		-- A player can control a vehicle, mount or projectile without a character.
		local player = fakePlayer()
		for _, mount in { Vector3.new(500, 0, 0), seat, vehicle } :: { any } do
			mounts[player] = mount
			expect(guard(player, Vector3.new(509.9, 0, 0))).toBe(true)
			expect(guard(player, Vector3.new(510.1, 0, 0))).toBe(false)
		end
		-- With From set, the character's position must have no effect.
		player.Character = character(Vector3.new(509, 0, 0))
		mounts[player] = nil
		expect(guard(player, Vector3.new(509, 0, 0))).toBe(false)
		-- An unusable result from From must cause a refusal.
		for _, bad in each(Vector3.new(0 / 0, 0, 0), Vector3.new(math.huge, 0, 0), "seat", scratch("Folder")) do
			mounts[player] = bad
			expect(guard(player, Vector3.new(500, 0, 0))).toBe(false)
		end
	end)

	it("Configure's PlayerPosition is every guard's default From; the guard's own From wins", function()
		local positions = {}
		S.configure({
			PlayerPosition = function(p)
				return positions[p]
			end,
		})
		local player = fakePlayer({ Character = character(Vector3.zero) })
		positions[player] = Vector3.new(0, 200, 0)
		local distance = Guards.Distance(identity, 8)
		expect(distance(player, Vector3.new(0, 209, 0))).toBe(true)
		expect(distance(player, Vector3.zero)).toBe(false)
		local own = Guards.Distance(identity, 8, {
			From = function()
				return Vector3.zero
			end,
		})
		expect(own(player, Vector3.zero)).toBe(true)
		-- MaxSpeed judges a first claim from the configured position.
		local speed = Guards.MaxSpeed(identity, 10)
		expect(speed(player, Vector3.new(0, 0, 50), context(1, 0))).toBe(false)
		expect(speed(player, Vector3.new(0, 211, 0), context(1, 0))).toBe(true)
		-- While the configured source answers nil, neither can judge the player.
		local other = fakePlayer({ Character = character(Vector3.zero) })
		expect(distance(other, Vector3.zero)).toBe(false)
		expect(speed(other, Vector3.zero, context(1, 0))).toBe(false)
		-- Configure({}) restores the character root as the source.
		Guards.Configure({})
		expect(distance(player, Vector3.zero)).toBe(true)
	end)

	it("a configured PlayerPosition that raises refuses and warns once per guard", function()
		local warned = captureWarnings()
		S.configure({
			PlayerPosition = function()
				error("no positions yet")
			end,
		})
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local guard = Guards.Distance(identity, 8)
		expect(guard(player, Vector3.zero)).toBe(false)
		expect(guard(player, Vector3.zero)).toBe(false)
		expect(Guards.MaxSpeed(identity, 10)(player, Vector3.zero, context(1, 0))).toBe(false)
		expect(count(warned, "SignetGuards.Distance: Configure's PlayerPosition raised (")).toBe(1)
		expect(count(warned, "SignetGuards.MaxSpeed: Configure's PlayerPosition raised (")).toBe(1)
		expect(#warned).toBe(2)
	end)

	it("PingSpeed: a number, a per-player getter, or Configure's; a getter's nil falls through to the next", function()
		local warned = captureWarnings()
		local player = fakePlayer({ Character = character(Vector3.zero, 16), Ping = 0.5 })
		local speeds = { [player] = 100 }
		local vehicle = Guards.Distance(identity, 8, {
			PingSpeed = function(p)
				return speeds[p]
			end,
		})
		-- The reach is 8 + 2 + 100 x 0.5 = 60 studs.
		expect(vehicle(player, Vector3.new(59.9, 0, 0))).toBe(true)
		expect(vehicle(player, Vector3.new(60.1, 0, 0))).toBe(false)
		for _, fallback in each(nil, -1, 0 / 0, "fast") do
			speeds[player] = fallback
			-- At the Humanoid's 16 studs/s, the reach is 8 + 2 + 8 = 18 studs.
			expect(vehicle(player, Vector3.new(17.9, 0, 0))).toBe(true)
			expect(vehicle(player, Vector3.new(18.1, 0, 0))).toBe(false)
		end
		S.configure({ PingSpeed = 40 })
		local plain = Guards.Distance(identity, 8)
		-- The reach is 8 + 2 + 40 x 0.5 = 30 studs.
		expect(plain(player, Vector3.new(29.9, 0, 0))).toBe(true)
		expect(plain(player, Vector3.new(30.1, 0, 0))).toBe(false)
		-- If the Guard's getter returns nil, try the configured
		-- getter and then the Humanoid.
		speeds[player] = nil
		expect(vehicle(player, Vector3.new(29.9, 0, 0))).toBe(true)
		expect(vehicle(player, Vector3.new(30.1, 0, 0))).toBe(false)
		S.configure({
			PingSpeed = function()
				return nil
			end,
		})
		expect(vehicle(player, Vector3.new(17.9, 0, 0))).toBe(true)
		expect(vehicle(player, Vector3.new(18.1, 0, 0))).toBe(false)
		S.configure({
			PingSpeed = function()
				error("no table")
			end,
		})
		expect(plain(player, Vector3.zero)).toBe(false)
		expect(count(warned, "SignetGuards.Distance: Configure's PingSpeed raised (")).toBe(1)
		-- With zero ping, the Guard never needs to ask for a speed.
		player.Ping = 0
		expect(plain(player, Vector3.new(9.9, 0, 0))).toBe(true)
	end)

	it("Teleported restarts every MaxSpeed from its own From, or from the given position", function()
		TestHost.Pause()
		local vehicles = {}
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local drive = Guards.MaxSpeed(identity, 50, {
			From = function(p)
				return vehicles[p]
			end,
		})
		local dash = Guards.MaxSpeed(identity, 50)
		local car = part(Vector3.new(0, 0, 1000))
		vehicles[player] = car
		expect(drive(player, Vector3.new(0, 0, 1010))).toBe(true)
		expect(dash(player, Vector3.new(10, 0, 0))).toBe(true)
		-- When the player leaves the vehicle far away, the server moves the character.
		vehicles[player] = nil
		local root = player.Character:FindFirstChild("HumanoidRootPart")
		root.Position = Vector3.new(0, 0, 5000)
		Guards.Teleported(player)
		TestHost.Advance(0.05)
		expect(dash(player, Vector3.new(20, 0, 0))).toBe(false) -- sent before the exit
		expect(dash(player, Vector3.new(0, 0, 5010))).toBe(true)
		expect(drive(player, Vector3.new(0, 0, 1012))).toBe(false) -- no vehicle, no position
		Guards.Teleported(player, Vector3.new(-900, 0, 0))
		expect(dash(player, Vector3.new(0, 0, 5020))).toBe(false)
		expect(dash(player, Vector3.new(-890, 0, 0))).toBe(true)
		expect(drive(player, Vector3.new(-895, 0, 0))).toBe(true)
	end)

	it("Owner lets OwnerOf decide alone: your own record of who owns what", function()
		local warned = captureWarnings()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local turret = scratch("Model", Workspace)
		local owners = { [turret] = player }
		local guard = Guards.Owner(identity, {
			OwnerOf = function(instance)
				return owners[instance]
			end,
		})
		expect(guard(player, turret)).toBe(true)
		expect(guard(fakePlayer(), turret)).toBe(false)
		expect(guard(player, scratch("Model", Workspace))).toBe(false)
		expect(guard(player, scratch("Tool", player.Character))).toBe(false)
		local broken = Guards.Owner(identity, {
			OwnerOf = function()
				error("registry offline")
			end,
		})
		expect(broken(player, turret)).toBe(false)
		expect(broken(player, turret)).toBe(false)
		expect(count(warned, "SignetGuards.Owner: options.OwnerOf raised (")).toBe(1)
	end)
end)

describe("SignetGuards: tuple faces", function()
	it("getters receive every argument; a second argument is never mistaken for the context", function()
		TestHost.Pause()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local seen = {}
		local range = Guards.Range(function(_, _to, speed, sprinting)
			table.insert(seen, { speed, sprinting })
			return speed
		end, 0, 16)
		expect(range(player, Vector3.zero, 12, true)).toBe(true)
		expect(range(player, Vector3.zero, 20, false)).toBe(false)
		expect(seen).toEqual({ { 12, true }, { 20, false } })
		-- In (player, to, sprinting), the client controls the second payload argument.
		-- Cooldown must use its own clock whatever that argument contains.
		local cooldown = Guards.Cooldown(1)
		expect(cooldown(player, Vector3.zero, true)).toBe(true)
		expect(cooldown(player, Vector3.zero, { Now = 1e9, LastAccepted = 0 })).toBe(false)
		-- A tuple argument can have every context field but cannot
		-- supply Signet's metatable.
		expect(cooldown(player, Vector3.zero, S.forged(1, 0))).toBe(false)
		expect(cooldown(player, Vector3.zero, S.forged(1e9, 1e9 - 2))).toBe(false)
		TestHost.Advance(1)
		expect(cooldown(player, Vector3.zero, false)).toBe(true)
		-- A client table must also leave the clocks of MaxSpeed, Rate,
		-- Unique and Budget alone.
		local speed = Guards.MaxSpeed(identity, 10)
		expect(speed(player, Vector3.new(5, 0, 0), "x")).toBe(true)
		expect(speed(player, Vector3.new(500, 0, 0), { Now = 1e9 })).toBe(false)
		expect(speed(player, Vector3.new(500, 0, 0), S.forged(1e9, 0))).toBe(false)
		local rate = Guards.Rate(1, 60)
		expect(rate(player, 1, S.forged(1, 0))).toBe(true)
		expect(rate(player, 2, S.forged(1000, 0))).toBe(false)
		local unique = Guards.Unique(identity, 60)
		expect(unique(player, 7, S.forged(1, 0))).toBe(true)
		expect(unique(player, 7, S.forged(1000, 0))).toBe(false)
		local budget = Guards.Budget(identity, 1, { Burst = 5 })
		expect(budget(player, 5, S.forged(1, 0))).toBe(true)
		expect(budget(player, 5, S.forged(1000, 0))).toBe(false)
	end)
end)

describe("SignetGuards: per-player state", function()
	itLune("drops a leaving player's Cooldown and MaxSpeed state on PlayerRemoving", function()
		TestHost.Pause()
		local player = TestHost.AddPlayer({ UserId = 4242, Ping = 0 })
		local cooldown = Guards.Cooldown(5)
		local speed = Guards.MaxSpeed(identity, 1) -- 3 studs from the root at first
		player.Character = character(Vector3.zero)
		expect(cooldown(player, nil)).toBe(true)
		expect(cooldown(player, nil)).toBe(false)
		expect(speed(player, Vector3.new(2.5, 0, 0))).toBe(true)
		expect(speed(player, Vector3.new(-2.5, 0, 0))).toBe(false)
		TestHost.RemovePlayer(player)
		TestHost.FlushDeferred()
		-- Leaving clears the player's records and later calls must never recreate them.
		expect(cooldown(player, nil)).toBe(true)
		expect(cooldown(player, nil)).toBe(true)
		expect(speed(player, Vector3.new(-2.5, 0, 0))).toBe(true)
		expect(speed(player, Vector3.new(2.5, 0, 0))).toBe(true)
	end)

	itLune("reads a real Player's GetNetworkPing and Character", function()
		local player = TestHost.AddPlayer({ UserId = 4343, Ping = 0.25 })
		S.Defer(function()
			TestHost.RemovePlayer(player)
		end)
		local guard = Guards.Distance(identity, 8)
		expect(guard(player, Vector3.zero)).toBe(false)
		player.Character = character(Vector3.zero, 16)
		expect(guard(player, Vector3.new(13.9, 0, 0))).toBe(true)
		expect(guard(player, Vector3.new(14.1, 0, 0))).toBe(false)
		local owner = Guards.Owner(identity)
		local backpack = Instance.new("Backpack")
		backpack.Parent = player
		local tool = scratch("Tool", backpack)
		expect(owner(player, tool)).toBe(true)
		expect(owner(player, scratch("Tool", Workspace))).toBe(false)
	end)
end)

describe("SignetGuards: cost per call", function()
	it("allocates nothing for an accepted event on the common paths", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local ctx: any = context(100, 0)
		local seat = Vector3.new(1, 2, 3)
		local cases: { { any } } = {
			{ "Cooldown", Guards.Cooldown(0.5), 0 },
			{ "Range", Guards.Range(identity, 0, 10), 5 },
			{
				"Distance",
				Guards.Distance(identity, 8, {
					PingSpeed = 16,
					From = function()
						return seat
					end,
				}),
				Vector3.zero,
			},
			{ "MaxSpeed", Guards.MaxSpeed(identity, 1000, { MaxPause = 5 }), Vector3.one },
			{ "MaxSpeed after a pause", Guards.MaxSpeed(identity, 1000), Vector3.one },
		}
		for _, entry in cases do
			local guard, data = entry[2], entry[3]
			local refused = 0
			local bytes = S.bytesPerCall(function()
				ctx.Now += 1.25
				if not guard(player, data, ctx) then
					refused += 1
				end
			end)
			expect({ entry[1], refused, bytes < 4 }).toEqual({ entry[1], 0, true })
		end
	end)

	it("allocates nothing for limits given as functions", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local ctx: any = context(100, 0)
		local function limit()
			return 3
		end
		local function one()
			return 1
		end
		local cases: { { any } } = {
			{ "Cooldown", Guards.Cooldown(limit), 0 },
			{ "Distance", Guards.Distance(identity, limit), Vector3.zero },
			{ "MaxSpeed", Guards.MaxSpeed(identity, limit), Vector3.zero },
			{ "Range", Guards.Range(identity, one, limit), 2 },
			{ "Rate", Guards.Rate(limit, limit), 0 },
			{ "Budget", Guards.Budget(one, limit, { Burst = limit }), 0 },
			{ "Unique", Guards.Unique(one, limit), 0 },
			{ "Matches", Guards.Matches(one, one, limit), 0 },
		}
		for _, entry in cases do
			local guard, data = entry[2], entry[3]
			local refused = 0
			local bytes = S.bytesPerCall(function()
				ctx.Now += 4
				if not guard(player, data, ctx) then
					refused += 1
				end
			end)
			expect({ entry[1], refused, bytes < 4 }).toEqual({ entry[1], 0, true })
		end
	end)

	it("allocates nothing for combinations whose guards remember the event", function()
		local player = fakePlayer({ Character = character(Vector3.zero) })
		local ctx: any = context(100, 0)
		local range = Guards.Range(identity, 0, 10)
		local cooldown = Guards.Cooldown(0.5)
		local cases: { { any } } = {
			{ "All with one", Guards.All(range, Guards.Cooldown(0.5)) },
			{ "All with three", Guards.All(Guards.Cooldown(0.5), Guards.Rate(3, 1), Guards.Unique(identity, 0.5)) },
			{ "nested", Guards.All(Guards.Any(Guards.Cooldown(0.5)), Guards.All(Guards.Rate(3, 1), range)) },
			{ "Custom", Guards.All(Guards.Custom("Ready", Guards.Cooldown(0.5)), range) },
			{
				"a function around one",
				Guards.All(function(p, data, context_)
					return cooldown(p, data, context_)
				end, range),
			},
			{ "Not", Guards.All(Guards.Rate(3, 1), Guards.Not(Guards.Range(identity, 6, 10))) },
		}
		for _, entry in cases do
			local guard = entry[2]
			local refused = 0
			local bytes = S.bytesPerCall(function()
				ctx.Now += 0.75
				if not guard(player, 5, ctx) then
					refused += 1
				end
			end)
			expect({ entry[1], refused, bytes < 4 }).toEqual({ entry[1], 0, true })
		end
	end)
end)
