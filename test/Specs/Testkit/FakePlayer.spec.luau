--!nonstrict
-- Fake players must look like Players to both the codec and game code.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)
local Rng = require(ReplicatedStorage.DevPackages.SignetTest.Rng)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

describe("FakePlayer", function()
	it("looks like a Player to the codec and to game code", function()
		local registry = setmetatable({}, { __mode = "k" })
		local p = FakePlayer.New(3, 1234, registry)
		expect(registry[p]).toBe(true)
		expect(p.ClassName).toBe("Player")
		expect(p.Name).toBe("Player3")
		expect(p.DisplayName).toBe("Player3")
		expect(p.UserId).toBe(1234)
		expect(p.Parent.Name).toBe("Players")
		expect(tostring(p)).toBe("Player3")
		expect(p:IsA("Player")).toBe(true)
		expect(p:IsA("Instance")).toBe(true)
		expect(p:IsA("Part")).toBe(false)
		expect(FakePlayer.IsFake(p)).toBe(true)
		expect(FakePlayer.IsFake({ ClassName = "Player" })).toBe(false)
		-- Simulation state must stay out of the fake player's own fields.
		local keys = {}
		for key in p do
			table.insert(keys, key)
		end
		table.sort(keys)
		expect(keys).toEqual({ "ClassName", "DisplayName", "Name", "Parent", "UserId" })
	end)

	it("defaults UserId to the id and leaves the game on Detach", function()
		local registry = {}
		local p = FakePlayer.New(7, nil, registry)
		expect(p.UserId).toBe(7)
		FakePlayer.Detach(p)
		expect(p.Parent).toBeNil()
		expect(registry[p]).toBe(true)
		FakePlayer.Detach(p, registry)
		expect(registry[p]).toBeNil()
	end)

	it("carries a settable position, owned instances and the kick message", function()
		local p = FakePlayer.New(1)
		expect(FakePlayer.Position(p)).toBeNil()
		FakePlayer.SetPosition(p, Vector3.new(1, 2, 3))
		expect(FakePlayer.Position(p)).toEqual(Vector3.new(1, 2, 3))
		FakePlayer.SetPosition(p, nil)
		expect(FakePlayer.Position(p)).toBeNil()
		local tool = { Name = "Tool" }
		expect(FakePlayer.Owns(p, tool)).toBe(false)
		FakePlayer.Own(p, tool)
		expect(FakePlayer.Owns(p, tool)).toBe(true)
		expect(FakePlayer.Owns({}, tool)).toBe(false)
		expect(FakePlayer.KickMessage(p)).toBeNil()
		FakePlayer.Kicked(p, "exploiting")
		expect(FakePlayer.KickMessage(p)).toBe("exploiting")
	end)

	it("answers GetNetworkPing from its source (0 without one), like a Player's round trip", function()
		local p = FakePlayer.New(2)
		expect(p:GetNetworkPing()).toBe(0)
		local rtt = 0.12
		FakePlayer.SetPing(p, function()
			return rtt
		end)
		expect(p:GetNetworkPing()).toBe(0.12)
		rtt = 0.3
		expect(p:GetNetworkPing()).toBe(0.3)
	end)

	it("counts descendants of an owned real Instance as owned", function()
		local p = FakePlayer.New(2)
		local character = Instance.new("Model")
		local hand = Instance.new("Part")
		hand.Parent = character
		FakePlayer.Own(p, character)
		expect(FakePlayer.Owns(p, hand)).toBe(true)
		expect(FakePlayer.Owns(p, Instance.new("Part"))).toBe(false)
	end)

	it("stands where its character does until a spec sets a position", function()
		local p = FakePlayer.New(5)
		local character, root = Instance.new("Model"), Instance.new("Part")
		p.Character = character
		expect(FakePlayer.Position(p)).toBeNil()
		root.Name, root.Position, root.Parent = "HumanoidRootPart", Vector3.new(4, 5, 6), character
		expect(FakePlayer.Position(p)).toEqual(Vector3.new(4, 5, 6))
		FakePlayer.SetPosition(p, Vector3.new(1, 2, 3))
		expect(FakePlayer.Position(p)).toEqual(Vector3.new(1, 2, 3))
		FakePlayer.SetPosition(p, nil)
		expect(FakePlayer.Position(p)).toEqual(Vector3.new(4, 5, 6))
		root:Destroy()
		local folder = Instance.new("Folder")
		folder.Name, folder.Parent = "HumanoidRootPart", character
		expect(FakePlayer.Position(p)).toBeNil()
	end)

	it("owns what its Character and Backpack hold, like a Player", function()
		local p, other = FakePlayer.New(3), FakePlayer.New(4)
		local character, backpack, gui = Instance.new("Model"), Instance.new("Folder"), Instance.new("Folder")
		local tool = Instance.new("Tool")
		tool.Parent = character
		expect(FakePlayer.Owns(p, tool)).toBe(false)
		p.Character, p.Backpack, p.PlayerGui = character, backpack, gui
		expect(FakePlayer.Owns(p, tool)).toBe(true)
		expect(FakePlayer.Owns(p, character)).toBe(true)
		expect(FakePlayer.Owns(other, tool)).toBe(false)
		tool.Parent = backpack
		expect(FakePlayer.Owns(p, tool)).toBe(true)
		tool.Parent = gui
		expect(FakePlayer.Owns(p, tool)).toBe(false)
	end)

	it("rejects misuse", function()
		expect(function()
			FakePlayer.New(0)
		end).toThrow("positive integer")
		expect(function()
			FakePlayer.SetPosition({}, nil)
		end).toThrow("expected a FakePlayer")
		expect(function()
			FakePlayer.SetPosition(FakePlayer.New(1), 5 :: any)
		end).toThrow("Vector3")
	end)
end)

describe("Rng", function()
	it("replays the prototype's xoshiro128** stream", function()
		-- These are the first draws for seeds 1 and 7 under Lune 0.10.5.
		local r = Rng.New(1)
		expect(Rng.U32(r)).toBe(4169133014)
		expect(Rng.U32(r)).toBe(1768268314)
		expect(Rng.U32(r)).toBe(3614173181)
		local seven = Rng.New(7)
		expect(Rng.U32(seven)).toBe(2632617434)
		expect(Rng.U32(seven)).toBe(1672173168)
		for _ = 1, 1000 do
			local x = Rng.U32(r)
			expect(x >= 0 and x < 4294967296 and x == x // 1).toBe(true)
		end
	end)

	it("gives floats in [0, 1), inclusive integer ranges and byte buffers", function()
		local r = Rng.New(42)
		local seenLo, seenHi = false, false
		for _ = 1, 2000 do
			local f = Rng.Float(r)
			expect(f >= 0 and f < 1).toBe(true)
			local i = Rng.Int(r, 3, 5)
			expect(i >= 3 and i <= 5).toBe(true)
			seenLo = seenLo or i == 3
			seenHi = seenHi or i == 5
		end
		expect(seenLo and seenHi).toBe(true)
		local bytes = Rng.Bytes(r, 7)
		expect(buffer.len(bytes)).toBe(7)
		expect(buffer.tostring(Rng.Bytes(Rng.New(9), 16))).toBe(buffer.tostring(Rng.Bytes(Rng.New(9), 16)))
		expect(buffer.tostring(Rng.Bytes(Rng.New(9), 16))).never.toBe(buffer.tostring(Rng.Bytes(Rng.New(10), 16)))
	end)

	it("rejects a non-finite seed", function()
		expect(function()
			Rng.New(math.huge)
		end).toThrow("finite")
	end)
end)
