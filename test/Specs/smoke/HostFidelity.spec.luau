--!nonstrict
-- The other specs depend on Lune reproducing these Roblox behaviours.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local describeLune = if TestHost.IsLune then describe else describe.skip
local host = TestHost.Raw

describeLune("CFrame", function()
	it("round-trips Euler angles and orientation", function()
		local cf = CFrame.Angles(0.3, -0.7, 1.1)
		local rx, ry, rz = cf:ToEulerAnglesXYZ()
		expect(rx).toBeWithin(0.3, 1e-5)
		expect(ry).toBeWithin(-0.7, 1e-5)
		expect(rz).toBeWithin(1.1, 1e-5)
		local o = CFrame.fromOrientation(0.2, 0.5, -0.4)
		local ox, oy, oz = o:ToOrientation()
		expect(ox).toBeWithin(0.2, 1e-5)
		expect(oy).toBeWithin(0.5, 1e-5)
		expect(oz).toBeWithin(-0.4, 1e-5)
	end)

	it("composes, inverts and transforms points", function()
		local a = CFrame.new(1, 2, 3) * CFrame.Angles(0.4, 0.1, -0.2)
		local b = CFrame.new(-5, 0, 2) * CFrame.Angles(-1, 0.3, 0)
		expect((a:Inverse() * a):FuzzyEq(CFrame.identity, 1e-5)).toBe(true)
		expect(a:ToObjectSpace(a * b):FuzzyEq(b, 1e-5)).toBe(true)
		local point = vector.create(4, -2, 9)
		local back = a:PointToObjectSpace(a:PointToWorldSpace(point))
		-- Vector3 and CFrame components are single precision, in Roblox and here.
		expect(vector.magnitude(back - point)).toBeWithin(0, 1e-5)
		expect((CFrame.new(1, 1, 1) + vector.create(1, 2, 3)).Position).toEqual(vector.create(2, 3, 4))
	end)

	it("looks at targets and converts axis-angle and quaternions", function()
		local cf = CFrame.lookAt(vector.create(0, 0, 0), vector.create(0, 0, -10))
		expect(vector.magnitude(cf.LookVector - vector.create(0, 0, -1))).toBeWithin(0, 1e-5)
		local turn = CFrame.fromAxisAngle(vector.create(0, 1, 0), math.pi / 2)
		local axis, angle = turn:ToAxisAngle()
		expect(angle).toBeWithin(math.pi / 2, 1e-5)
		expect(vector.magnitude(axis - vector.create(0, 1, 0))).toBeWithin(0, 1e-5)
		local q = CFrame.new(0, 0, 0, 0, math.sin(math.pi / 4), 0, math.cos(math.pi / 4))
		expect(q:FuzzyEq(turn, 1e-5)).toBe(true)
		local half = CFrame.new():Lerp(CFrame.new(10, 0, 0) * turn, 0.5)
		expect(half.X).toBeWithin(5, 1e-5)
		local _, halfAngle = half:ToAxisAngle()
		expect(halfAngle).toBeWithin(math.pi / 4, 1e-5)
		expect(select("#", cf:GetComponents())).toBe(12)
	end)
end)

-- These numbers are the engine's, so this one runs in Studio as well.
it("Random draws the engine's numbers from a seed", function()
	local rng = Random.new(151)
	local drawn = {}
	for i = 1, 6 do
		drawn[i] = rng:NextInteger(1, 1000)
	end
	expect(drawn).toEqual({ 551, 732, 828, 451, 843, 1 })
	expect(rng:NextNumber()).toBe(0.13362036434447222)
end)

describeLune("Random, Enum, DateTime", function()
	it("is deterministic per seed", function()
		local a, b = Random.new(42), Random.new(42)
		for _ = 1, 20 do
			expect(a:NextNumber()).toBe(b:NextNumber())
		end
		local clone = a:Clone()
		expect(clone:NextInteger(1, 6)).toBe(a:NextInteger(1, 6))
		for _ = 1, 200 do
			local roll = a:NextInteger(3, 5)
			expect(roll >= 3 and roll <= 5 and roll % 1 == 0).toBe(true)
		end
		expect(typeof(a)).toBe("Random")
	end)

	it("keeps enum items unique and searchable", function()
		local items = Enum.Material:GetEnumItems()
		expect(table.find(items, Enum.Material.Plastic)).never.toBeNil()
		expect(Enum.Material:FromValue(Enum.Material.Plastic.Value)).toBe(Enum.Material.Plastic)
		expect(Enum.KeyCode:FromName("W")).toBe(Enum.KeyCode.W)
		expect(Enum.KeyCode.W:IsA("KeyCode")).toBe(true)
		expect(tostring(Enum.KeyCode.W)).toBe("Enum.KeyCode.W")
		local missing = "NotAKey"
		expect(function()
			return (Enum.KeyCode :: any)[missing]
		end).toThrow("not a valid member")
	end)

	it("builds DateTimes with Roblox field names", function()
		local moment = DateTime.fromUnixTimestampMillis(1700000000123)
		expect(moment.UnixTimestampMillis).toBe(1700000000123)
		expect(moment:ToUniversalTime().Year).toBe(2023)
		expect(typeof(moment)).toBe("DateTime")
	end)
end)

describeLune("Instances", function()
	it("follows the reflection class hierarchy and defaults", function()
		local part = Instance.new("Part")
		expect(part:IsA("BasePart")).toBe(true)
		expect(part:IsA("PVInstance")).toBe(true)
		expect(part:IsA("Model")).toBe(false)
		expect(typeof(part.Size)).toBe("Vector3")
		part.Position = vector.create(1, 2, 3)
		expect(part.CFrame.Position).toEqual(vector.create(1, 2, 3))
		expect(function()
			return part.NotAProperty
		end).toThrow("is not a valid member of Part")
		local service = "Players"
		expect(function()
			return Instance.new(service)
		end).toThrow("Unable to create")
		part:Destroy()
	end)

	it("fires instance events through the deferred queue", function()
		local folder = Instance.new("Folder")
		local seen = {}
		folder.ChildAdded:Connect(function(child)
			table.insert(seen, "added:" .. child.Name)
		end)
		folder.ChildRemoved:Connect(function(child)
			table.insert(seen, "removed:" .. child.Name)
		end)
		folder:GetPropertyChangedSignal("Name"):Connect(function()
			table.insert(seen, "renamed")
		end)
		folder.AttributeChanged:Connect(function(name)
			table.insert(seen, "attribute:" .. name)
		end)
		folder.Destroying:Connect(function()
			table.insert(seen, "destroying")
		end)
		local child = Instance.new("Folder")
		child.Name = "Kid"
		child.Parent = folder
		expect(#seen).toBe(0)
		host.FlushDeferred()
		child.Parent = nil
		folder.Name = "Renamed"
		folder:SetAttribute("Mode", "Integrity")
		host.FlushDeferred()
		-- Destroy disconnects the Instance's connections, but Destroying must still
		-- reach its handlers.
		folder:Destroy()
		host.FlushDeferred()
		expect(seen).toEqual({ "added:Kid", "removed:Kid", "renamed", "attribute:Mode", "destroying" })
	end)

	it("runs handlers at once in Immediate mode, once for Once", function()
		host.SetSignalBehavior("Immediate")
		local event = Instance.new("BindableEvent")
		local calls = 0
		event.Event:Once(function()
			calls += 1
		end)
		event:Fire()
		event:Fire()
		expect(calls).toBe(1)
		local got
		task.defer(function()
			event:Fire("payload", { 1 })
		end)
		got = table.pack(event.Event:Wait())
		expect(got[1]).toBe("payload")
		event:Destroy()
	end)

	it("clones deeply and rejects circular parenting", function()
		local root = Instance.new("Model")
		local inner = Instance.new("Configuration")
		inner.Name = "Inner"
		inner.Parent = root
		inner:SetAttribute("Level", 3)
		local copy = root:Clone()
		expect(copy.Inner).never.toBe(inner)
		expect(copy.Inner:GetAttribute("Level")).toBe(3)
		expect(function()
			root.Parent = inner
		end).toThrow("circular")
		expect(root:FindFirstChildWhichIsA("Configuration")).toBe(inner)
		expect(function()
			inner:SetAttribute("Bad", {})
		end).toThrow("not a supported attribute type")
		root:Destroy()
		copy:Destroy()
	end)

	it("resolves require-by-string the Roblox way", function()
		local folder = Instance.new("Folder")
		folder.Name = "RequireProbe"
		local helper = Instance.new("ModuleScript")
		helper.Name = "Helper"
		helper.Source = "return { Value = 41 }"
		helper.Parent = folder
		local main = Instance.new("ModuleScript")
		main.Name = "Main"
		main.Source = 'return require("./Helper").Value + require("@self/Child").Value'
		main.Parent = folder
		local child = Instance.new("ModuleScript")
		child.Name = "Child"
		child.Source = "return { Value = 1 }"
		child.Parent = main
		folder.Parent = game:GetService("ServerStorage")
		local requireFresh = host.NewRequireScope()
		expect(requireFresh(main)).toBe(42)
		expect(host.Resolve(main, "@game/ServerStorage/RequireProbe/Helper")).toBe(helper)
		folder:Destroy()
	end)
end)

describeLune("scripts, chunk names and Actors", function()
	local function module(name: string, source: string, parent: Instance): ModuleScript
		local m = Instance.new("ModuleScript")
		m.Name = name
		m.Source = source
		m.Parent = parent
		return m
	end

	it("names chunks by their bare instance path, like Roblox", function()
		local probe = module(
			"AdminNet",
			'return { Source = debug.info(1, "s"), Error = select(2, pcall(function() error("boom") end)) }',
			game:GetService("ServerStorage")
		)
		local result = host.NewRequireScope()(probe)
		expect(result.Source).toBe("ServerStorage.AdminNet")
		expect(result.Error).toBe("ServerStorage.AdminNet:1: boom")
		probe:Destroy()
	end)

	it("classifies define audiences by module location the way Studio does", function()
		local Net = require(ReplicatedStorage.Packages.Signet)
		local body = 'local Net = require(game:GetService("ReplicatedStorage").Packages.Signet)\n'
			.. 'return Net.Define("%s", { Ping = Net.ToServer(Net.T.U8) })'
		local server = module("AdminNet", string.format(body, "HostFidelityAdmin"), game:GetService("ServerStorage"))
		local shared = Instance.new("Folder")
		shared.Name = "HostFidelityShared"
		shared.Parent = ReplicatedStorage
		local everyone = module("CombatNet", string.format(body, "HostFidelityCombat"), shared)
		local adminRecord = Net._Internal.BundleRecord(require(server))
		local combatRecord = Net._Internal.BundleRecord(require(everyone))
		expect(adminRecord.ModuleName).toBe("ServerStorage.AdminNet")
		expect(adminRecord.Audience).toBe("Granted")
		expect(combatRecord.ModuleName).toBe("ReplicatedStorage.HostFidelityShared.CombatNet")
		expect(combatRecord.Audience).toBe("Everyone")
		server:Destroy()
		shared:Destroy()
	end)

	it("refuses task.desynchronize outside an Actor, so Env.InActor() is false", function()
		local Env = require(ReplicatedStorage.Packages.Signet)._Internal.Env
		expect((pcall(task.desynchronize))).toBe(false)
		Env.Override(nil)
		expect(Env.InActor()).toBe(false)
		host.SetActor(true)
		Env.Override(nil)
		expect((pcall(task.desynchronize))).toBe(true)
		expect(Env.InActor()).toBe(true)
		host.SetActor(false)
		Env.Override(nil)
		expect(Env.InActor()).toBe(false)
	end)

	it("refuses require and game:GetService in an emulated parallel phase, and lets task.defer through", function()
		-- A spec uses Jest's require. Load a module in a scope
		-- to exercise the host's require.
		local Env = ReplicatedStorage.Packages.Signet.Core.Env
		local fresh = host.NewRequireScope()
		fresh(Env)
		local ran = false
		host.SetParallel(true)
		local okRequire = pcall(fresh, Env)
		local okService = pcall(game.GetService, game, "RunService")
		task.defer(function()
			ran = true
		end)
		host.SetParallel(false)
		expect({ okRequire, okService }).toEqual({ false, false })
		expect((pcall(fresh, Env))).toBe(true)
		-- The host uses Lune's task.defer, which runs when this thread yields.
		task.wait()
		expect(ran).toBe(true)
	end)
end)

describeLune("realms, players and remotes", function()
	it("switches realm and reports the local player", function()
		local RunService = game:GetService("RunService")
		local player = TestHost.AddPlayer({ UserId = 501, Name = "Alice" })
		host.SetRealm("Client", player)
		expect(RunService:IsClient()).toBe(true)
		expect(RunService:IsServer()).toBe(false)
		expect(game:GetService("Players").LocalPlayer).toBe(player)
		host.SetRealm("Server")
		expect(RunService:IsServer()).toBe(true)
		expect(game:GetService("Players").LocalPlayer).toBeNil()
	end)

	it("delivers in Loopback mode with Roblox's argument copying", function()
		local player = TestHost.AddPlayer({ UserId = 502 })
		local remote = Instance.new("RemoteEvent")
		remote.Parent = ReplicatedStorage
		local serverGot, clientGot
		remote.OnServerEvent:Connect(function(sender, value)
			serverGot = { sender, value }
		end)
		remote.OnClientEvent:Connect(function(value)
			clientGot = value
		end)
		host.Remotes.SetMode("Loopback")
		local sent = { list = { 1, 2 }, fn = function() end }
		host.SetRealm("Client", player)
		remote:FireServer(sent)
		host.SetRealm("Server")
		remote:FireClient(player, buffer.fromstring("hi"))
		host.FlushDeferred()
		expect(serverGot[1]).toBe(player)
		expect(serverGot[2].list).toEqual({ 1, 2 })
		expect(serverGot[2]).never.toBe(sent)
		expect(serverGot[2].fn).toBeNil()
		expect(buffer.tostring(clientGot :: any)).toBe("hi")
		remote:Destroy()
	end)

	it("drops oversized unreliable fires and refuses departed players", function()
		local player = TestHost.AddPlayer({ UserId = 503 })
		local remote = Instance.new("UnreliableRemoteEvent")
		remote:FireClient(player, buffer.create(5000))
		local log = TestHost.RemoteLog()
		expect(log[#log].Dropped).toBe(true)
		player:Kick("bye")
		expect(player.Parent).toBeNil()
		expect(function()
			remote:FireClient(player, buffer.create(1))
		end).toThrow("not connected")
		local kicks = host.Players.Kicks()
		expect(kicks[#kicks].Message).toBe("bye")
		remote:Destroy()
	end)
end)

describeLune("services", function()
	it("rejects bad EncodingService input like Roblox", function()
		local EncodingService = game:GetService("EncodingService")
		expect(function()
			EncodingService:CompressBuffer(buffer.create(8), Enum.CompressionAlgorithm.Zstd, 23)
		end).toThrow("level")
		expect(function()
			EncodingService:DecompressBuffer(buffer.fromstring("garbage!"), Enum.CompressionAlgorithm.Zstd)
		end).toThrow("DecompressBuffer")
		expect(#EncodingService:ComputeStringHash("abc", Enum.HashAlgorithm.Blake3)).toBe(32)
	end)

	it("moves server time with the virtual clock and runs BindToClose", function()
		TestHost.Pause()
		local before = workspace:GetServerTimeNow()
		TestHost.Step(30)
		expect(workspace:GetServerTimeNow() - before).toBeWithin(0.5, 1e-9)
		expect(workspace.DistributedGameTime).toBe(TestHost.Now())
		local closed = false
		game:BindToClose(function()
			closed = true
		end)
		-- A Signet server started by another spec may still be waiting for these
		-- players to leave.
		for _, player in game:GetService("Players"):GetPlayers() do
			TestHost.RemovePlayer(player)
		end
		expect(host.Close(1)).toBe(true)
		expect(closed).toBe(true)
	end)
end)

describeLune("Deferred signals", function()
	it("delivers an event fired by the last handler of a drain", function()
		local first, second = Instance.new("BindableEvent"), Instance.new("BindableEvent")
		local heard = {}
		second.Event:Connect(function(value)
			table.insert(heard, value)
		end)
		first.Event:Connect(function()
			second:Fire(1)
			second:Fire(2)
		end)
		host.SetSignalBehavior("Deferred")
		first:Fire()
		host.FlushDeferred()
		expect(heard).toEqual({ 1, 2 })
	end)
end)
