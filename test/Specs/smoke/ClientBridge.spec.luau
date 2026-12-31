--!nonstrict
-- This probe needs a Studio server and a connected client to answer it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local ClientBridge = require(script.Parent.Parent.Parent.Helpers.ClientBridge)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local itClients = if ClientBridge.Available() then it else it.skip

describe("real clients", function()
	itClients("answer pings and echo probes", function()
		for _, player in Players:GetPlayers() do
			local info = ClientBridge.Ping(player)
			expect(info).never.toBeNil()
			expect(info.Realm).toBe("Client")
			expect(info.UserId).toBe(player.UserId)
			local echo = ClientBridge.RunProbe(player, "Helpers.ClientProbes.Echo", { Token = 7 })
			expect(echo.Args.Token).toBe(7)
			expect(echo.IsClient).toBe(true)
		end
	end)

	itClients("complete the Signet handshake", function()
		for _, player in Players:GetPlayers() do
			local result = ClientBridge.RunProbe(player, "Helpers.ClientProbes.SignetReady", { Timeout = 20 }, 30)
			expect(result.Error).toBeNil()
			expect(result.Ready).toBe(true)
		end
	end)
end)
