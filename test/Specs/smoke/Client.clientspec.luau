--!nonstrict
-- MiniSpec runs this module on each connected Studio client.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MiniSpec = require(script.Parent.Parent.Parent.Helpers.MiniSpec)

local describe, it, expect = MiniSpec.describe, MiniSpec.it, MiniSpec.expect

describe("client realm", function()
	it("runs as a client with a local player", function()
		expect(game:GetService("RunService"):IsClient()).toBe(true)
		expect(game:GetService("Players").LocalPlayer).never.toBeNil()
	end)

	it("can require the Signet package", function()
		local Net = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Signet"))
		expect(type(Net)).toBe("table")
		expect(Net.Version).never.toBeNil()
	end)
end)
