--!nonstrict
-- Check how the Roblox transport finds and creates remotes and orders listeners.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Transport = require(Signet.Platform.Transport)
local Platform = require(Signet.Platform.Roblox)
local Log = require(Signet.Features.Log)
local Const = require(Signet.Core.Const)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local afterEach = JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip

local cleanup = {}
afterEach(function()
	for i = #cleanup, 1, -1 do
		cleanup[i]()
	end
	table.clear(cleanup)
end)

-- Use a scratch package with or without existing remotes to leave the real package
-- untouched.
local function packageRoot(withRemotes: boolean)
	local root = Instance.new("Folder")
	root.Name = "SignetScratch"
	if withRemotes then
		local folder = Instance.new("Folder")
		folder.Name = "Remotes"
		for _, lane in Const.Lanes do
			local remote = Instance.new(Const.RemoteClass[lane])
			remote.Name = lane
			remote.Parent = folder
		end
		folder.Parent = root
	end
	root.Parent = ReplicatedStorage
	table.insert(cleanup, function()
		root:Destroy()
	end)
	return root
end

describe("Transport.Roblox", function()
	it("claims the pre-authored remotes and connects every lane", function()
		local root = packageRoot(true)
		local transport = Transport.Roblox("Server", root)
		table.insert(cleanup, transport.Release)
		expect(transport.Realm).toBe("Server")
		for _, lane in Const.Lanes do
			local disconnect = transport.Connect(lane, function() end)
			expect(type(disconnect)).toBe("function")
		end
		expect(#root.Remotes:GetChildren()).toBe(5)
		expect(transport.SelfCheck()).toBeNil()
	end)

	it("falls back to creating the remotes inside the package, parenting each after its listener", function()
		local root = packageRoot(false)
		local transport = Transport.Roblox("Server", root)
		table.insert(cleanup, transport.Release)
		transport.Connect("R", function() end)
		local folder = root:FindFirstChild("Remotes")
		expect(folder).never.toBeNil()
		expect(folder:FindFirstChild("R").ClassName).toBe("RemoteEvent")
		expect(folder:FindFirstChild("U")).toBeNil()
		transport.Connect("U", function() end)
		transport.Connect("V", function() end)
		expect(folder:FindFirstChild("U").ClassName).toBe("UnreliableRemoteEvent")
		expect(folder:FindFirstChild("V").ClassName).toBe("UnreliableRemoteEvent")
	end)

	it("refuses a pre-authored remote of the wrong class", function()
		local root = packageRoot(true)
		root.Remotes.U:Destroy()
		local wrong = Instance.new("RemoteEvent")
		wrong.Name = "U"
		wrong.Parent = root.Remotes
		local transport = Transport.Roblox("Server", root)
		table.insert(cleanup, transport.Release)
		expect(function()
			transport.Connect("U", function() end)
		end).toThrow("must be a UnreliableRemoteEvent")
	end)

	itLune("a client waits past 10 s for a late remote: INCOMPLETE_REPLICATION once, then it connects", function()
		TestHost.Raw.Remotes.SetMode("Loopback")
		local emitted = {}
		table.insert(
			cleanup,
			Fixtures.Patch(Log, "Emit", function(_rt, code, level, message)
				table.insert(emitted, { code, level, message })
			end)
		)
		local root = packageRoot(true)
		local waits = {}
		-- Let Remotes arrive only during the wait without a timeout.
		local late = {
			FindFirstChild = function()
				return nil
			end,
			WaitForChild = function(_, _name, timeout)
				table.insert(waits, timeout or "forever")
				return if timeout == nil then root.Remotes else nil
			end,
			GetFullName = function()
				return "ReplicatedStorage.Packages.Signet"
			end,
		}
		local client = Transport.Roblox("Client", late :: any)
		table.insert(cleanup, client.Release)
		expect(type(client.Connect("R", function() end))).toBe("function")
		expect(waits).toEqual({ 10, "forever" })
		expect(emitted).toEqual({
			{
				"INCOMPLETE_REPLICATION",
				"Error",
				"Signet: ReplicatedStorage.Packages.Signet.Remotes has not replicated after 10 s "
					.. "(INCOMPLETE_REPLICATION); Signet starts when it arrives",
			},
		})
		-- If even that wait gives up, raise the same diagnostic as an error.
		local never = table.clone(late)
		never.WaitForChild = function()
			return nil
		end
		expect(function()
			Transport.Roblox("Client", never :: any).Connect("R", function() end)
		end).toThrow("has not replicated after 10 s")
	end)

	itLune("carries (frame, ...refs) both ways and stops after Release", function()
		local host = TestHost.Raw
		host.Remotes.SetMode("Loopback")
		local root = packageRoot(true)
		local player = TestHost.AddPlayer({ UserId = 501 })
		table.insert(cleanup, function()
			TestHost.RemovePlayer(player)
		end)
		local server = Transport.Roblox("Server", root)
		local client = Transport.Roblox("Client", root)
		table.insert(cleanup, server.Release)
		table.insert(cleanup, client.Release)
		local atServer, atClient = {}, {}
		server.Connect("R", function(...)
			table.insert(atServer, table.pack(...))
		end)
		client.Connect("R", function(...)
			table.insert(atClient, table.pack(...))
		end)
		local frame = buffer.fromstring("frame")
		server.FireClient("R", player, frame, root, nil, root)
		TestHost.FlushDeferred()
		expect(#atClient).toBe(1)
		expect(atClient[1].n).toBe(4)
		expect(atClient[1][1]).toEqualBuffer(frame)
		expect(rawequal(atClient[1][1], frame)).toBe(false)
		expect(atClient[1][2]).toBe(root)
		expect(atClient[1][3]).toBeNil()
		expect(atClient[1][4]).toBe(root)

		TestHost.SetRealm("Client", player)
		client.FireServer("R", frame, root)
		TestHost.SetRealm("Server")
		TestHost.FlushDeferred()
		expect(#atServer).toBe(1)
		expect(atServer[1][1]).toBe(player)
		expect(atServer[1][2]).toEqualBuffer(frame)
		expect(atServer[1][3]).toBe(root)

		server.FireAllClients("R", frame)
		TestHost.FlushDeferred()
		expect(#atClient).toBe(2)

		client.Release()
		server.FireClient("R", player, frame)
		TestHost.FlushDeferred()
		expect(#atClient).toBe(2)
		expect(function()
			client.Connect("R", function() end)
		end).toThrow("after Release")
	end)

	itLune("a per-lane Disconnect stops only that listener", function()
		local host = TestHost.Raw
		host.Remotes.SetMode("Loopback")
		local root = packageRoot(true)
		local player = TestHost.AddPlayer({ UserId = 502 })
		table.insert(cleanup, function()
			TestHost.RemovePlayer(player)
		end)
		local server = Transport.Roblox("Server", root)
		local client = Transport.Roblox("Client", root)
		table.insert(cleanup, server.Release)
		table.insert(cleanup, client.Release)
		local u, b = 0, 0
		local disconnectU = client.Connect("U", function()
			u += 1
		end)
		client.Connect("B", function()
			b += 1
		end)
		disconnectU()
		server.FireClient("U", player, buffer.create(4))
		server.FireAllClients("B", buffer.create(4))
		TestHost.FlushDeferred()
		expect(u).toBe(0)
		expect(b).toBe(1)
	end)

	itLune("pcalls H-lane fires and reports SANDBOXED_REMOTE once", function()
		local emitted = {}
		table.insert(
			cleanup,
			Fixtures.Patch(Log, "Emit", function(_rt, code, level, message)
				table.insert(emitted, { code, level, message })
			end)
		)
		local root = packageRoot(true)
		local server = Transport.Roblox("Server", root)
		table.insert(cleanup, server.Release)
		-- The engine throws for a disconnected player. The transport must contain the
		-- error.
		server.FireClient("H", {} :: any, buffer.create(3))
		server.FireClient("H", {} :: any, buffer.create(3))
		expect(#emitted).toBe(1)
		expect(emitted[1][1]).toBe("SANDBOXED_REMOTE")
		expect(emitted[1][2]).toBe("Error")
		expect(emitted[1][3]).toMatch("^Signet: cannot fire Signet's remotes")
		expect(server.SelfCheck()).toMatch("RemoteEvent capability")
	end)
end)

describe("Platform seams", function()
	it("Seams bundles all five seams over the package root", function()
		local root = packageRoot(true)
		local seams = Platform.Seams("Server", root)
		table.insert(cleanup, seams.Transport.Release)
		for _, key in { "Transport", "Clock", "Scheduler", "Entropy", "Host" } do
			expect(type(seams[key])).toBe("table")
		end
		expect(seams.Transport.Realm).toBe("Server")
	end)

	itLune("Clock: ServerTime runs on when the engine's clock throws (a client that lost its connection)", function()
		local lost = false
		local fresh = TestHost.Raw.NewRequireScope({
			workspace = {
				GetServerTimeNow = function()
					if lost then
						error("GetServerTimeNow: not connected")
					end
					return 1.7e9
				end,
			},
		})
		local clock = fresh(Signet.Platform.Roblox).Clock()
		expect(clock.ServerTime()).toBe(1.7e9)
		lost = true
		expect(clock.ServerTime()).toBeWithin(1.7e9, 1)
	end)

	it("Clock: Now and Cpu are os.clock, ServerTime is the synced time", function()
		local clock = Platform.Clock()
		local a = clock.Now()
		local b = clock.Now()
		expect(b >= a).toBe(true)
		expect(type(clock.ServerTime())).toBe("number")
		expect(clock.Cpu).toBe(os.clock)
	end)

	it("Entropy gives at least 64 bytes that differ between calls", function()
		local entropy = Platform.Entropy()
		local a, b = entropy.Seed(), entropy.Seed()
		expect(buffer.len(a) >= 64).toBe(true)
		expect(buffer.tostring(a) == buffer.tostring(b)).toBe(false)
		expect(buffer.len(entropy.Jitter()) >= 64).toBe(true)
	end)

	itLune("Scheduler: OnHeartbeat follows the Heartbeat and disconnects", function()
		TestHost.Pause()
		local scheduler = Platform.Scheduler()
		local beats = 0
		local disconnect = scheduler.OnHeartbeat(function(dt)
			expect(dt > 0).toBe(true)
			beats += 1
		end)
		TestHost.Step(2)
		disconnect()
		TestHost.Step(1)
		expect(beats).toBe(2)
		local ran = false
		scheduler.Spawn(function()
			ran = true
		end)
		expect(ran).toBe(true)
		local handle = scheduler.Delay(5, function()
			error("cancelled delays never run")
		end)
		scheduler.Cancel(handle)
		scheduler.Cancel(handle)
	end)

	itLune("Host wraps players without throwing", function()
		local root = packageRoot(true)
		local host = Platform.Host("Server", root)
		local player = TestHost.AddPlayer({ UserId = 777, Name = "Seven", Ping = 0.08 })
		table.insert(cleanup, function()
			TestHost.RemovePlayer(player)
		end)
		expect(host.IsRunning).toBe(true)
		expect(host.IsLive).toBe(false)
		expect(table.find(host.GetPlayers(), player)).never.toBeNil()
		expect(host.IsPlayer(player)).toBe(true)
		expect(host.IsPlayer({ ClassName = "Player" })).toBe(false)
		expect(host.InPlayers(player)).toBe(true)
		expect(host.UserId(player)).toBe(777)
		expect(host.Name(player)).toBe("Seven")
		expect(host.Ping(player)).toBe(0.08)
		expect(host.RootPosition(player)).toBeNil()
		expect(host.OwnsInstance(player, root)).toBe(false)
		expect(host.IsResimulating()).toBe(false)
		-- Every Fire checks IsResimulating. Resolve the method once so repeated calls
		-- allocate no closures.
		local before = collectgarbage("count")
		for _ = 1, 2000 do
			host.IsResimulating()
		end
		expect((collectgarbage("count") - before) * 1024 / 2000 < 4).toBe(true)
		expect(host.LocalPlayer).toBeNil()

		local added = {}
		local disconnect = host.OnPlayerAdded(function(p)
			table.insert(added, p)
		end)
		local second = TestHost.AddPlayer({ UserId = 778 })
		TestHost.FlushDeferred()
		disconnect()
		expect(added[1]).toBe(second)
		host.Kick(second, "bye")
		expect(second.Parent).toBeNil()
		host.Kick(second, "again")
		expect(host.InPlayers(second)).toBe(false)
	end)

	itLune("Host reads the character root part and owned containers", function()
		local host = Platform.Host("Server", packageRoot(true))
		local player = TestHost.AddPlayer({ UserId = 779 })
		table.insert(cleanup, function()
			TestHost.RemovePlayer(player)
		end)
		local character = Instance.new("Model")
		local rootPart = Instance.new("Part")
		rootPart.Name = "HumanoidRootPart"
		rootPart.Position = Vector3.new(1, 2, 3)
		rootPart.Parent = character
		character.Parent = workspace
		player.Character = character
		table.insert(cleanup, function()
			character:Destroy()
		end)
		expect(host.RootPosition(player)).toEqual(Vector3.new(1, 2, 3))
		local tool = Instance.new("Part")
		tool.Parent = character
		expect(host.OwnsInstance(player, tool)).toBe(true)
		expect(host.OwnsInstance(player, workspace)).toBe(false)
		local backpack, gui = Instance.new("Backpack"), TestHost.Raw.NewInstance("PlayerGui")
		backpack.Parent, gui.Parent = player, player
		tool.Parent = backpack
		expect(host.OwnsInstance(player, tool)).toBe(true)
		-- The preview of a shop lies in PlayerGui and belongs to nobody.
		tool.Parent = gui
		expect(player:FindFirstChildOfClass("PlayerGui")).toBe(gui)
		expect(host.OwnsInstance(player, tool)).toBe(false)
		-- A respawn invalidates the cached root part.
		rootPart.Parent = nil
		expect(host.RootPosition(player)).toBeNil()
	end)

	it("Host stamps owner attributes on the Remotes folder and exposes no compression seam", function()
		local root = packageRoot(true)
		local host = Platform.Host("Server", root)
		expect(host.OwnerStamp("Server", nil)).toBeNil()
		expect(host.OwnerStamp("Server", "token|1")).toBe("token|1")
		expect(root.Remotes:GetAttribute(Const.OwnerAttribute.Server)).toBe("token|1")
		expect(host.OwnerStamp("Client", nil)).toBeNil()
		local missing = Platform.Host("Server", packageRoot(false))
		expect(missing.OwnerStamp("Server", "x")).toBeNil()

		-- The folder stores the static server key as 64 hex digits. The client must
		-- recover 32 bytes.
		local key = buffer.create(32)
		for i = 0, 31 do
			buffer.writeu8(key, i, (37 * i + 5) % 256)
		end
		expect(host.ServerKey(nil)).toBeNil()
		expect(host.ServerKey(key)).toBe(key)
		local hex = root.Remotes:GetAttribute(Const.ServerKeyAttribute)
		expect(#hex).toBe(64)
		expect(string.sub(hex, 1, 6)).toBe("052a4f")
		local clientHost = Platform.Host("Client", root)
		expect(buffer.tostring(clientHost.ServerKey(nil) :: buffer)).toBe(buffer.tostring(key))
		for _, bad in { "zz" .. string.sub(hex, 3), string.sub(hex, 2), string.upper(hex), 12 } do
			root.Remotes:SetAttribute(Const.ServerKeyAttribute, bad)
			expect(clientHost.ServerKey(nil)).toBeNil()
		end
		expect(missing.ServerKey(key)).toBeNil()
		expect(missing.ServerKey(nil)).toBeNil()

		-- Only Off and Integrity are valid modes for the client to read from the same
		-- folder.
		expect(host.ServerMode(nil)).toBeNil()
		expect(host.ServerMode("Off")).toBe("Off")
		expect(root.Remotes:GetAttribute(Const.ServerModeAttribute)).toBe("Off")
		expect(clientHost.ServerMode(nil)).toBe("Off")
		host.ServerMode("Integrity")
		expect(clientHost.ServerMode(nil)).toBe("Integrity")
		for _, bad in { "off", "Full", 0, true } do
			root.Remotes:SetAttribute(Const.ServerModeAttribute, bad)
			expect(clientHost.ServerMode(nil)).toBeNil()
		end
		expect(missing.ServerMode("Off")).toBeNil()
		expect(missing.ServerMode(nil)).toBeNil()

		-- The transport leaves compression to the engine.
		expect((host :: any).Compress).toBeNil()
		expect((host :: any).Decompress).toBeNil()
		expect((host :: any).DecompressedSize).toBeNil()
	end)

	it("Host.Blake3 is EncodingService Blake3: a 32-byte digest of the whole buffer, built per call", function()
		local host = Platform.Host("Server", packageRoot(true))
		expect(type(host.Blake3)).toBe("function")
		local built = Platform.Blake3()
		expect(built).never.toBe(host.Blake3)
		local input = buffer.fromstring("signet")
		local digest = (host.Blake3 :: any)(input)
		expect(buffer.len(digest)).toBe(32)
		local service: any = game:GetService("EncodingService")
		expect(buffer.tostring(digest)).toBe(
			buffer.tostring(service:ComputeBufferHash(input, (Enum :: any).HashAlgorithm.Blake3))
		)
		expect(buffer.tostring(input)).toBe("signet")
	end)

	itLune("Host on a client exposes the local player", function()
		local player = TestHost.AddPlayer({ UserId = 780 })
		table.insert(cleanup, function()
			TestHost.RemovePlayer(player)
		end)
		TestHost.SetRealm("Client", player)
		local host = Platform.Host("Client", packageRoot(true))
		TestHost.SetRealm("Server")
		expect(host.LocalPlayer).toBe(player)
		expect(Players.LocalPlayer).toBeNil()
	end)

	-- Scripts can only read Workspace.AuthorityMode, so supply the mode through the
	-- test host.
	local function authority(mode: any)
		local place: any = workspace
		local before = place.AuthorityMode
		place.AuthorityMode = mode
		table.insert(cleanup, function()
			place.AuthorityMode = before
		end)
	end

	itLune("IsResimulating calls the engine directly on a client once its first call worked", function()
		local player = TestHost.AddPlayer({ UserId = 781 })
		table.insert(cleanup, function()
			TestHost.RemovePlayer(player)
		end)
		authority((Enum :: any).AuthorityMode.Server)
		local control = TestHost.Raw
		TestHost.SetRealm("Client", player)
		local client = Platform.Host("Client", packageRoot(true))
		-- If detection fails, later checks must always return false.
		control.SetResimulating("error")
		local unsupported = Platform.Host("Client", packageRoot(true))
		TestHost.SetRealm("Server")
		local server = Platform.Host("Server", packageRoot(true))
		control.SetResimulating(true)
		expect(unsupported.IsResimulating()).toBe(false)
		control.SetResimulating(false)
		expect(client.IsResimulating()).toBe(false)
		control.SetResimulating(true)
		expect(client.IsResimulating()).toBe(true)
		expect(server.IsResimulating()).toBe(false)
		local before = collectgarbage("count")
		for _ = 1, 2000 do
			client.IsResimulating()
		end
		expect((collectgarbage("count") - before) * 1024 / 2000 < 4).toBe(true)
	end)

	itLune(
		"NeverResimulates is what Workspace.AuthorityMode says on a client, and spares it the engine's answer",
		function()
			local player = TestHost.AddPlayer({ UserId = 782 })
			table.insert(cleanup, function()
				TestHost.RemovePlayer(player)
			end)
			local control = TestHost.Raw
			control.SetResimulating(true)
			for _, item in (Enum :: any).AuthorityMode:GetEnumItems() do
				authority(item)
				local under = item == (Enum :: any).AuthorityMode.Server
				TestHost.SetRealm("Client", player)
				local client = Platform.Host("Client", packageRoot(true))
				TestHost.SetRealm("Server")
				expect({ item.Name, client.NeverResimulates, client.IsResimulating() }).toEqual({
					item.Name,
					not under,
					under,
				})
				local server = Platform.Host("Server", packageRoot(true))
				expect(server.NeverResimulates).toBeNil()
				expect(server.IsResimulating()).toBe(false)
			end
			control.SetResimulating(false)
		end
	)
end)
