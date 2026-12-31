--!nonstrict
-- Check how the Roblox host and transport handle a departure, a stop and a client that
-- starts early.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Transport = require(Signet.Platform.Transport)
local Platform = require(Signet.Platform.Roblox)
local Log = require(Signet.Features.Log)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip

local cleanup = {}
afterEach(function()
	for i = #cleanup, 1, -1 do
		cleanup[i]()
	end
	table.clear(cleanup)
end)

describe("Transport.Roblox on lane H", function()
	itLune("does not report a sandboxed remote for a player who left during the handshake", function()
		local reports = 0
		local connection = Log.OnLog(function(record)
			if record.Code == "SANDBOXED_REMOTE" then
				reports += 1
			end
		end)
		table.insert(cleanup, function()
			connection:Disconnect()
		end)
		local root = Instance.new("Folder")
		root.Name = "SignetScratchEdges"
		root.Parent = ReplicatedStorage
		table.insert(cleanup, function()
			root:Destroy()
		end)
		local server = Transport.Roblox("Server", root)
		table.insert(cleanup, server.Release)
		local player = TestHost.AddPlayer({ Name = "LeavingPlayer", UserId = 9001 })
		TestHost.RemovePlayer(player)
		expect(player.Parent).toBeNil()

		server.FireClient("H", player, buffer.create(4))
		expect(reports).toBe(0)
		expect(server.SelfCheck()).toBeNil()
	end)

	it("sends no Hello once Release ran while the H remote was still replicating", function()
		local sent = 0
		local remote = {
			IsA = function(_, class)
				return class == "RemoteEvent"
			end,
			FireServer = function()
				sent += 1
			end,
		}
		local folder = {
			FindFirstChild = function()
				return nil
			end,
			WaitForChild = function()
				coroutine.yield()
				return remote
			end,
		}
		local root = {
			FindFirstChild = function()
				return folder
			end,
		}
		local client = Transport.Roblox("Client", root)
		local ok, problem
		local thread = coroutine.create(function()
			ok, problem = pcall(client.FireServer, "H", buffer.create(1))
		end)
		expect((coroutine.resume(thread))).toBe(true)
		expect(coroutine.status(thread)).toBe("suspended")
		client.Release()
		expect((coroutine.resume(thread))).toBe(true)
		expect(coroutine.status(thread)).toBe("dead")
		expect(sent).toBe(0)
		expect(ok).toBe(false)
		expect(tostring(problem)).toMatch("FireServer after Release")
	end)
end)

describe("Platform.Host on a client", function()
	itLune("answers UserId for a LocalPlayer set after the host was made", function()
		local added
		table.insert(cleanup, function()
			if added ~= nil then
				TestHost.RemovePlayer(added)
			end
			TestHost.SetRealm("Server", nil)
		end)
		TestHost.SetRealm("Client", nil)
		local host = Platform.Host("Client")
		expect(host.LocalPlayer).toBeNil()
		added = TestHost.AddPlayer({ Name = "LatePlayer", UserId = 424242 })
		TestHost.SetRealm("Client", added)

		-- The client's key exchange asks for the local player's id this way.
		local ok, userId = pcall(host.UserId, host.LocalPlayer)
		expect(ok).toBe(true)
		expect(userId).toBe(424242)
	end)
end)
