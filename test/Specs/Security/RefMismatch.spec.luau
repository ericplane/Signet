--!nonstrict
-- A single Instance mismatch can be an honest race. Only repeated mismatches in
-- distinct seconds escalate.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("RefMismatch", {
	Hit = Net.ToServer(
		{ target = t.Instance.BasePart, damage = t.U16 },
		{ RateLimit = { PerSecond = 600, Burst = 1200 } }
	),
})

local record = Internal.BundleRecord(Bundle)
local track = Harness.Tracker()
local made = {}
afterEach(function()
	for _, folder in made do
		folder:Destroy()
	end
	table.clear(made)
	track.Cleanup()
end)

local function part(parentName: string, name: string)
	local folder = Instance.new("Folder")
	folder.Name = parentName
	folder.Parent = workspace
	local p = Instance.new("Part")
	p.Name = name
	p.Parent = folder
	table.insert(made, folder)
	return p
end

-- Keep the sealed Hit intact and swap only the Instance argument from sealed to sent,
-- as a remote hook can do.
local function swapped(sim, player, sealed, sent)
	local client = Harness.Client(sim, player)
	local ms = Runtime.Member(client, record.ByPath.Hit)
	local id = Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S)
	local body, len = Forge.Encode(Net, record.ByPath.Hit.Schema, false, "C2S", { target = sealed, damage = 1 })
	local payload = buffer.create(1 + len)
	buffer.writeu8(payload, 0, id)
	buffer.copy(payload, 1, body, 0, len)
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	sim.Inject(
		player,
		"R",
		Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, len + 1),
		sent
	)
end

local function reports(sim, player)
	local out = {}
	for _, v in sim.Violations(player) do
		table.insert(out, `{v.Kind} {v.Severity}`)
	end
	return out
end

local function world(players: number?)
	local sim = track.Loopback(Bundle, { Mode = "Integrity", Players = players or 1 })
	local got = 0
	sim.Server.Hit.On(function()
		got += 1
	end)
	return sim, function()
		return got
	end, part("Backpack", "Sword"), part("Vault", "Gold")
end

describe("a detected Instance swap", function()
	it("once: dropped, no strike", function()
		local sim, got, mine, other = world()
		local alice = sim.Players[1]
		swapped(sim, alice, mine, other)
		sim.Step()
		expect({ got(), reports(sim, alice), sim.ServerNet.Server.Score(alice) }).toEqual({ 0, {}, 0 })
		expect(sim.Stats().Definitions["RefMismatch.Hit"].Dropped.RefMismatch).toBe(1)
	end)

	it("50 in one second: one second's drops, no strike", function()
		local sim, got, mine, other = world()
		local alice = sim.Players[1]
		for _ = 1, 50 do
			swapped(sim, alice, mine, other)
		end
		sim.Step()
		expect({ got(), reports(sim, alice), sim.ServerNet.Server.Score(alice) }).toEqual({ 0, {}, 0 })
	end)

	it("in 3 distinct seconds within 30 s: a Low RefMismatch strike", function()
		local sim, got, mine, other = world()
		local alice = sim.Players[1]
		for i = 1, 3 do
			swapped(sim, alice, mine, other)
			sim.Step()
			expect(#sim.Violations(alice)).toBe(if i < 3 then 0 else 1)
			sim.Run(1)
		end
		expect({ got(), reports(sim, alice), sim.ServerNet.Server.Score(alice) }).toEqual({
			0,
			{ "RefMismatch Low" },
			1,
		})
	end)

	local function swapsAt(times: { number }): { number }
		local sim, _, mine, other = world()
		local alice = sim.Players[1]
		local clock = Harness.Server(sim).Clock
		local start = math.ceil(clock.Now()) + 0.2
		local seen = {}
		for i, time in times do
			sim.Run(start + time - clock.Now())
			swapped(sim, alice, mine, other)
			sim.Step()
			seen[i] = #sim.Violations(alice)
		end
		return seen
	end

	it("the edge: seconds 0, 15 and 29 strike; 0, 15 and 30 do not", function()
		expect({ swapsAt({ 0, 15, 29 }), swapsAt({ 0, 15, 30 }) }).toEqual({ { 0, 0, 1 }, { 0, 0, 0 } })
	end)

	it("the window rolls: seconds 0, 28, 30 and 31 strike at 31", function()
		expect(swapsAt({ 0, 28, 30, 31 })).toEqual({ 0, 0, 0, 1 })
	end)

	it("every second for a minute: Low points stop at the cap and never quarantine", function()
		local sim, _, mine, other = world()
		local alice = sim.Players[1]
		for _ = 1, 60 do
			swapped(sim, alice, mine, other)
			sim.Step()
			sim.Run(1)
		end
		expect(sim.ServerNet.Server.Score(alice)).toBe(Harness.Const.Violation.LowCap)
		expect(sim.ServerNet.Server.IsQuarantined(alice)).toBe(false)
		local seen = {}
		for _, v in sim.Violations(alice) do
			seen[`{v.Kind} {v.Severity}`] = true
		end
		expect(seen).toEqual({ ["RefMismatch Low"] = true })
	end)

	it("counts per player: Alice's three seconds strike her, Bob's two do not", function()
		local sim, _, mine, other = world(2)
		local alice, bob = sim.Players[1], sim.Players[2]
		for i = 1, 3 do
			swapped(sim, alice, mine, other)
			if i < 3 then
				swapped(sim, bob, mine, other)
			end
			sim.Step()
			sim.Run(1)
		end
		expect({ reports(sim, alice), reports(sim, bob) }).toEqual({ { "RefMismatch Low" }, {} })
	end)

	it("an honest rename while 20 records are in flight: dropped, no strike", function()
		local sim, got, mine = world()
		local alice = sim.Players[1]
		local client = sim.As(alice)
		for _ = 1, 20 do
			client.Hit.Fire({ target = mine, damage = 1 })
		end
		mine.Name = "Renamed"
		sim.Step(4)
		expect({ got(), reports(sim, alice) }).toEqual({ 0, {} })
		expect(sim.Stats().Definitions["RefMismatch.Hit"].Dropped.RefMismatch).toBe(20)
	end)

	it("an honest rename in flight in 3 distinct seconds: a Low strike, as for a swap, and no quarantine", function()
		local sim, got, mine = world()
		local alice = sim.Players[1]
		local client = sim.As(alice)
		for i = 1, 3 do
			client.Hit.Fire({ target = mine, damage = 1 })
			mine.Name = `Renamed{i}`
			sim.Step(4)
			sim.Run(1)
		end
		expect({ got(), reports(sim, alice), sim.ServerNet.Server.IsQuarantined(alice) }).toEqual({
			0,
			{ "RefMismatch Low" },
			false,
		})
	end)
end)
