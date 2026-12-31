--!nonstrict
-- These smoke checks cover the Roblox services and engine behaviour
-- the test host supplies.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local itLune = if TestHost.IsLune then it else it.skip

describe("services", function()
	it("exposes every service a networking library touches", function()
		for _, name in
			{
				"Players",
				"RunService",
				"ReplicatedStorage",
				"ServerStorage",
				"ServerScriptService",
				"HttpService",
				"EncodingService",
				"Workspace",
				"StarterPlayer",
			}
		do
			local service = game:GetService(name)
			expect(service).never.toBeNil()
			expect(service.ClassName).toBe(name)
			expect(typeof(service)).toBe("Instance")
		end
		expect(workspace).toBe(game:GetService("Workspace"))
		expect(game:GetService("RunService"):IsServer()).toBe(true)
		expect(game:GetService("RunService"):IsRunning()).toBe(true)
		expect(type(workspace:GetServerTimeNow())).toBe("number")
	end)

	itLune("mirrors test.project.json", function()
		local packages = ReplicatedStorage:FindFirstChild("Packages")
		expect(packages).never.toBeNil()
		expect(packages:FindFirstChild("Signet")).never.toBeNil()
		expect(packages.Signet:IsA("ModuleScript")).toBe(true)
		expect(ReplicatedStorage.DevPackages:FindFirstChild("Jest")).never.toBeNil()
		expect(ReplicatedStorage.DevPackages:FindFirstChild("SignetTest")).never.toBeNil()
		expect(ReplicatedStorage.SignetDev.Test:FindFirstChild("Specs")).never.toBeNil()
		expect(ReplicatedStorage.SignetDev.TestBridge:IsA("RemoteEvent")).toBe(true)
		expect(game:GetService("ServerScriptService"):FindFirstChild("RunSignetTests")).never.toBeNil()
	end)

	it("generates GUIDs in Roblox's format", function()
		local HttpService = game:GetService("HttpService")
		local plain = HttpService:GenerateGUID(false)
		expect(string.match(plain, "^%x+%-%x+%-4%x+%-%x+%-%x+$")).toBe(plain)
		expect(#plain).toBe(36)
		local wrapped = HttpService:GenerateGUID()
		expect(string.sub(wrapped, 1, 1) .. string.sub(wrapped, -1)).toBe("{}")
	end)
end)

describe("instances", function()
	it("creates remotes with the BaseRemoteEvent surface", function()
		local folder = Instance.new("Folder")
		folder.Name = "SmokeRemotes"
		local reliable = Instance.new("RemoteEvent")
		reliable.Name = "R"
		reliable.Parent = folder
		local unreliable = Instance.new("UnreliableRemoteEvent")
		unreliable.Name = "U"
		unreliable.Parent = folder
		expect(reliable:IsA("BaseRemoteEvent")).toBe(true)
		expect(unreliable:IsA("BaseRemoteEvent")).toBe(true)
		expect(unreliable.ClassName).toBe("UnreliableRemoteEvent")
		expect(folder:FindFirstChild("R")).toBe(reliable)
		expect(reliable:GetFullName()).toBe("SmokeRemotes.R")
		local connection = reliable.OnServerEvent:Connect(function() end)
		expect(connection.Connected).toBe(true)
		connection:Disconnect()
		expect(connection.Connected).toBe(false)
		folder:Destroy()
		expect(reliable.Parent).toBeNil()
		expect(function()
			reliable.Parent = workspace
		end).toThrow("locked")
	end)

	it("keeps attributes and resolves WaitForChild when the child arrives", function()
		local folder = Instance.new("Folder")
		folder:SetAttribute("Count", 3)
		expect(folder:GetAttribute("Count")).toBe(3)
		task.delay(0.05, function()
			local child = Instance.new("Configuration")
			child.Name = "Late"
			child.Parent = folder
		end)
		local found = folder:WaitForChild("Late", 2)
		expect(found).never.toBeNil()
		expect(found.ClassName).toBe("Configuration")
		expect(folder:WaitForChild("Never", 0.05)).toBeNil()
		folder:Destroy()
	end)

	it("uses Roblox datatypes", function()
		local position = Vector3.new(1, 2, 3)
		expect(typeof(position)).toBe("Vector3")
		expect(position).toEqual(vector.create(1, 2, 3))
		expect(position.X + position.Y + position.Z).toBe(6)
		local frame = CFrame.new(position) * CFrame.Angles(0, math.pi / 2, 0)
		expect(typeof(frame)).toBe("CFrame")
		expect(frame.Position).toEqual(position)
		expect(frame:ToWorldSpace(CFrame.identity)).toEqual(frame)
		expect(typeof(Color3.fromRGB(255, 0, 0))).toBe("Color3")
		expect(Enum.Material.Plastic).toBe(Enum.Material.Plastic)
		local keyed = { [Enum.KeyCode.W] = true }
		expect(keyed[Enum.KeyCode.W]).toBe(true)
		expect(typeof(Enum.KeyCode.W)).toBe("EnumItem")
		expect(Enum.CompressionAlgorithm.Zstd.EnumType).toBe(Enum.CompressionAlgorithm)
	end)
end)

describe("frames", function()
	it("advances Heartbeat", function()
		local RunService = game:GetService("RunService")
		TestHost.Pause()
		local beats, total = 0, 0
		local connection = RunService.Heartbeat:Connect(function(dt)
			beats += 1
			total += dt
		end)
		local before = TestHost.Now()
		TestHost.Step(3)
		connection:Disconnect()
		if TestHost.IsLune then
			expect(beats).toBe(3)
			expect(total).toBeWithin(3 / 60, 1e-9)
			expect(TestHost.Now() - before).toBeWithin(3 / 60, 1e-9)
		else
			-- Step's third wait resumes before this older listener hears that beat.
			expect(beats >= 2).toBe(true)
		end
	end)

	itLune("fires the frame signals in engine order", function()
		local RunService = game:GetService("RunService")
		TestHost.Pause()
		local order = {}
		local connections = {}
		for _, name in { "Heartbeat", "PreSimulation", "Stepped", "PreAnimation", "PostSimulation" } do
			table.insert(
				connections,
				RunService[name]:Connect(function()
					table.insert(order, name)
				end)
			)
		end
		TestHost.Step(1)
		for _, connection in connections do
			connection:Disconnect()
		end
		expect(order).toEqual({ "PreAnimation", "Stepped", "PreSimulation", "Heartbeat", "PostSimulation" })
	end)
end)

describe("EncodingService", function()
	local EncodingService = game:GetService("EncodingService")

	it("round-trips zstd and reports the decompressed size", function()
		local raw = buffer.create(4096)
		for index = 0, 4095 do
			buffer.writeu8(raw, index, index % 7)
		end
		local packed = EncodingService:CompressBuffer(raw, Enum.CompressionAlgorithm.Zstd, 1)
		expect(buffer.len(packed) < buffer.len(raw)).toBe(true)
		expect(EncodingService:GetDecompressedBufferSize(packed, Enum.CompressionAlgorithm.Zstd)).toBe(4096)
		expect(EncodingService:DecompressBuffer(packed, Enum.CompressionAlgorithm.Zstd)).toEqualBuffer(raw)
		expect(EncodingService:GetDecompressedBufferSize(buffer.create(16), Enum.CompressionAlgorithm.Zstd)).toBeNil()
	end)

	it("hashes and Base64-encodes", function()
		local digest = EncodingService:ComputeBufferHash(buffer.fromstring("abc"), Enum.HashAlgorithm.Sha256)
		expect(digest).toEqualHex("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
		local encoded = EncodingService:Base64Encode(buffer.fromstring("Signet!"))
		expect(buffer.tostring(encoded)).toBe("U2lnbmV0IQ==")
		expect(buffer.tostring(EncodingService:Base64Decode(encoded))).toBe("Signet!")
	end)
end)

describe("buffers", function()
	it("round-trip bytes", function()
		local b = buffer.create(16)
		buffer.writeu32(b, 0, 0xDEADBEEF)
		buffer.writef32(b, 4, 1.5)
		buffer.writestring(b, 8, "sealed!!")
		local copy = buffer.create(16)
		buffer.copy(copy, 0, b)
		expect(copy).toEqualBuffer(b)
		expect(buffer.readu32(copy, 0)).toBe(0xDEADBEEF)
		expect(buffer.readf32(copy, 4)).toBe(1.5)
		expect(buffer.readstring(copy, 8, 8)).toBe("sealed!!")
	end)

	itLune("travel through a remote as a copy (host remote log)", function()
		local Players = game:GetService("Players")
		local added = {}
		local connection = Players.PlayerAdded:Connect(function(player)
			table.insert(added, player)
		end)
		local player = TestHost.AddPlayer({ UserId = 77 })
		TestHost.FlushDeferred()
		connection:Disconnect()
		expect(added[1]).toBe(player)
		expect(Players:GetPlayerByUserId(77)).toBe(player)

		local remote = Instance.new("RemoteEvent")
		remote.Parent = ReplicatedStorage
		local payload = buffer.fromstring("frame")
		remote:FireClient(player, payload)
		remote:FireAllClients(payload)
		local log = TestHost.RemoteLog()
		local last = log[#log]
		expect(last.Method).toBe("FireAllClients")
		expect(log[#log - 1].Player).toBe(player)
		expect(last.Args[1]).toEqualBuffer(payload)
		expect(rawequal(last.Args[1], payload)).toBe(false)
		expect(function()
			remote:FireServer(payload)
		end).toThrow("client")
		remote:Destroy()
		TestHost.RemovePlayer(player)
		expect(player.Parent).toBeNil()
	end)
end)
