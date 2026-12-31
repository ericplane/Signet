--!nonstrict
-- Plain Roblox remotes provide the baseline. Each unreliable crowd update carries one
-- entity because an oversized unreliable message is dropped whole.

local Shared = script.Parent.Parent.Shared
local Validate = require(Shared.Validate)
local Payloads = require(Shared.Payloads)

local NAMES = {
	"Entities",
	"Bools",
	"MixedDown",
	"Small",
	"MixedUp",
	"Inventory",
	"Upload",
	"Targets",
	"Hit",
	"Records",
	"Snapshot",
}

-- Each S11 event gets one RemoteEvent for both directions.
local function manyNames(count: number): { string }
	local names = table.create(count)
	for i = 1, count do
		names[i] = Payloads.ManyName(i)
	end
	return names
end

local function create(folder: Instance, many: number)
	local remotes = {}
	for _, name in NAMES do
		local r = Instance.new("RemoteEvent")
		r.Name = name
		r.Parent = folder
		remotes[name] = r
	end
	local rf = Instance.new("RemoteFunction")
	rf.Name = "Echo"
	rf.Parent = folder
	remotes.Echo = rf
	local crowd = Instance.new("UnreliableRemoteEvent")
	crowd.Name = "Crowd"
	crowd.Parent = folder
	remotes.Crowd = crowd
	remotes.Many = {}
	for i, name in manyNames(many) do
		local r = Instance.new("RemoteEvent")
		r.Name = name
		r.Parent = folder
		remotes.Many[i] = r
	end
	return remotes
end

local function find(folder: Instance, many: number)
	local remotes = {}
	for _, name in NAMES do
		remotes[name] = folder:WaitForChild(name, 30)
	end
	remotes.Echo = folder:WaitForChild("Echo", 30)
	remotes.Crowd = folder:WaitForChild("Crowd", 30)
	remotes.Many = {}
	for i, name in manyNames(many) do
		remotes.Many[i] = folder:WaitForChild(name, 30)
	end
	return remotes
end

return {
	Name = "RemoteEvent",
	Version = "engine",
	Kind = "Baseline",
	Source = "https://create.roblox.com/docs/scripting/events/remote",
	Remotes = "ReplicatedStorage.Bench.Remotes_RemoteEvent (created by the adapter)",
	Notes = "Tables through Roblox's serializer; RPC = RemoteFunction (InvokeServer).",

	Server = function(ctx)
		local r = create(ctx.Folder, ctx.Config.ManyEvents)
		return {
			SendEntities = function(list)
				r.Entities:FireAllClients(list)
			end,
			SendBools = function(list)
				r.Bools:FireAllClients(list)
			end,
			SendMixed = function(value)
				r.MixedDown:FireAllClients(value)
			end,
			OnSmall = function(cb)
				r.Small.OnServerEvent:Connect(function(player, code, value)
					if Validate.Small(code, value) then
						cb(player, code, value)
					end
				end)
			end,
			OnMixed = function(cb)
				r.MixedUp.OnServerEvent:Connect(function(player, value)
					if Validate.Mixed(value) then
						cb(player, value)
					end
				end)
			end,
			HandleEcho = function(handler)
				r.Echo.OnServerInvoke = function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end
			end,
			SendInventory = function(value)
				r.Inventory:FireAllClients(value)
			end,
			OnUpload = function(cb)
				r.Upload.OnServerEvent:Connect(function(player, value)
					if Validate.Upload(value) then
						cb(player, value)
					end
				end)
			end,
			SendTargets = function(list)
				r.Targets:FireAllClients(list)
			end,
			OnHit = function(cb)
				r.Hit.OnServerEvent:Connect(function(player, target, pos, normal, weapon)
					if Validate.Hit(target, pos, normal, weapon) then
						cb(player, target, pos, normal, weapon)
					end
				end)
			end,
			SendMany = function(index, a, b)
				r.Many[index]:FireAllClients(a, b)
			end,
			OnMany = function(cb)
				for index, remote in r.Many do
					remote.OnServerEvent:Connect(function(player, a, b)
						if Validate.Many(a, b) then
							cb(player, index, a, b)
						end
					end)
				end
			end,
			SendCrowd = function(list)
				local crowd = r.Crowd
				for i = 1, #list do
					local s = list[i]
					crowd:FireAllClients(s.id, s.seq, s.pos, s.yaw)
				end
			end,
			SendRecords = function(changes)
				r.Records:FireAllClients(changes)
			end,
			JoinRecords = function(player, all)
				r.Snapshot:FireClient(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local r = find(ctx.Folder, ctx.Config.ManyEvents)
		return {
			OnEntities = function(cb)
				r.Entities.OnClientEvent:Connect(cb)
			end,
			OnBools = function(cb)
				r.Bools.OnClientEvent:Connect(cb)
			end,
			OnMixed = function(cb)
				r.MixedDown.OnClientEvent:Connect(cb)
			end,
			SendSmall = function(code, value)
				r.Small:FireServer(code, value)
			end,
			SendMixed = function(value)
				r.MixedUp:FireServer(value)
			end,
			Echo = function(n)
				local ok, reply = pcall(r.Echo.InvokeServer, r.Echo, n)
				return ok, reply
			end,
			OnInventory = function(cb)
				r.Inventory.OnClientEvent:Connect(cb)
			end,
			SendUpload = function(value)
				r.Upload:FireServer(value)
			end,
			OnTargets = function(cb)
				r.Targets.OnClientEvent:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				r.Hit:FireServer(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, remote in r.Many do
					remote.OnClientEvent:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				r.Many[index]:FireServer(a, b)
			end,
			OnCrowd = function(cb)
				r.Crowd.OnClientEvent:Connect(function(id, seq, pos, yaw)
					cb({ id = id, seq = seq, pos = pos, yaw = yaw })
				end)
			end,
			OnRecords = function(cb)
				local function each(list)
					if type(list) ~= "table" then
						return
					end
					for _, rec in list do
						cb(if type(rec) == "table" then rec.id else nil, rec)
					end
				end
				r.Records.OnClientEvent:Connect(each)
				r.Snapshot.OnClientEvent:Connect(each)
			end,
		}
	end,
}
