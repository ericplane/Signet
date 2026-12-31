--!nonstrict
-- BridgeNet2 1.0.0 (ffrostfall). Preload connects PlayerAdded while the server is empty
-- so the library sees every participant.

local Shared = script.Parent.Parent.Shared
local Validate = require(Shared.Validate)
local Payloads = require(Shared.Payloads)
local Kit = require(Shared.AdapterKit)

local NAMES = {
	"BenchEntities",
	"BenchBools",
	"BenchMixedDown",
	"BenchMixedUp",
	"BenchSmall",
	"BenchEcho",
	"BenchInventory",
	"BenchUpload",
	"BenchTargets",
	"BenchHit",
}

-- Preload creates the remotes outside the measured setup. Tag them explicitly so the
-- harness attributes them to BridgeNet2.
local PACKAGE_FOLDER = "ffrostflame_bridgenet2@1.0.0"

local function tagRemotes()
	local folder = game:GetService("ReplicatedStorage"):FindFirstChild(PACKAGE_FOLDER)
	if folder == nil then
		return
	end
	for _, remote in folder:GetChildren() do
		if remote:IsA("RemoteEvent") or remote:IsA("UnreliableRemoteEvent") or remote:IsA("RemoteFunction") then
			remote:SetAttribute("BenchLib", "BridgeNet2")
		end
	end
end

local function manyBridges(make, count: number)
	local bridges = table.create(count)
	for i = 1, count do
		bridges[i] = make(Payloads.ManyName(i))
	end
	return bridges
end

return {
	Name = "BridgeNet2",
	Version = "1.0.0",
	Kind = "Wrapper",
	Source = "https://github.com/ffrostfall/BridgeNet2",
	Remotes = "ReplicatedStorage.ffrostflame_bridgenet2@1.0.0.* (wally-instance-manager folder, at require)",
	CreatesAtRequire = true,
	Notes = "Tables batched per frame; identifiers instead of names; (u8, f32) as one table.",

	Preload = function(ctx)
		require(ctx.Vendor.BridgeNet2.BridgeNet2)
	end,

	Server = function(ctx)
		local BridgeNet2 = require(ctx.Vendor.BridgeNet2.BridgeNet2)
		tagRemotes()
		local b = {}
		for _, name in NAMES do
			b[name] = BridgeNet2.ServerBridge(name)
		end
		local many = manyBridges(BridgeNet2.ServerBridge, ctx.Config.ManyEvents)
		local crowd, records = BridgeNet2.ServerBridge("BenchCrowd"), BridgeNet2.ServerBridge("BenchRecords")
		local all = BridgeNet2.AllPlayers()
		return {
			SendEntities = function(list)
				b.BenchEntities:Fire(all, list)
			end,
			SendBools = function(list)
				b.BenchBools:Fire(all, list)
			end,
			SendMixed = function(value)
				b.BenchMixedDown:Fire(all, value)
			end,
			OnSmall = function(cb)
				b.BenchSmall:Connect(function(player, data)
					if type(data) == "table" and Validate.Small(data[1], data[2]) then
						cb(player, data[1], data[2])
					end
				end)
			end,
			OnMixed = function(cb)
				b.BenchMixedUp:Connect(function(player, value)
					if Validate.Mixed(value) then
						cb(player, value)
					end
				end)
			end,
			HandleEcho = function(handler)
				b.BenchEcho.OnServerInvoke = function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end
			end,
			SendInventory = function(value)
				b.BenchInventory:Fire(all, value)
			end,
			OnUpload = function(cb)
				b.BenchUpload:Connect(function(player, value)
					if Validate.Upload(value) then
						cb(player, value)
					end
				end)
			end,
			SendTargets = function(list)
				b.BenchTargets:Fire(all, list)
			end,
			OnHit = function(cb)
				b.BenchHit:Connect(function(player, data)
					if type(data) == "table" and Validate.Hit(data[1], data[2], data[3], data[4]) then
						cb(player, data[1], data[2], data[3], data[4])
					end
				end)
			end,
			SendMany = function(index, a, value)
				many[index]:Fire(all, { a, value })
			end,
			OnMany = function(cb)
				for index, bridge in many do
					bridge:Connect(function(player, data)
						if type(data) == "table" and Validate.Many(data[1], data[2]) then
							cb(player, index, data[1], data[2])
						end
					end)
				end
			end,
			SendCrowd = function(list)
				crowd:Fire(all, list)
			end,
			-- Share a bridge with the join snapshot. Messages on separate bridges can
			-- flush in a different order.
			SendRecords = function(changes)
				records:Fire(all, changes)
			end,
			JoinRecords = function(player, snapshot)
				records:Fire(player, snapshot)
			end,
		}
	end,

	Client = function(ctx)
		local BridgeNet2 = require(ctx.Vendor.BridgeNet2.BridgeNet2)
		local b = {}
		for _, name in NAMES do
			b[name] = BridgeNet2.ClientBridge(name)
		end
		local many = manyBridges(BridgeNet2.ClientBridge, ctx.Config.ManyEvents)
		local crowd, records = BridgeNet2.ClientBridge("BenchCrowd"), BridgeNet2.ClientBridge("BenchRecords")
		return {
			OnEntities = function(cb)
				b.BenchEntities:Connect(cb)
			end,
			OnBools = function(cb)
				b.BenchBools:Connect(cb)
			end,
			OnMixed = function(cb)
				b.BenchMixedDown:Connect(cb)
			end,
			SendSmall = function(code, value)
				b.BenchSmall:Fire({ code, value })
			end,
			SendMixed = function(value)
				b.BenchMixedUp:Fire(value)
			end,
			Echo = function(n)
				local ok, reply = pcall(b.BenchEcho.InvokeServerAsync, b.BenchEcho, n)
				return ok and reply ~= nil, reply
			end,
			OnInventory = function(cb)
				b.BenchInventory:Connect(cb)
			end,
			SendUpload = function(value)
				b.BenchUpload:Fire(value)
			end,
			OnTargets = function(cb)
				b.BenchTargets:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				b.BenchHit:Fire({ target, pos, normal, weapon })
			end,
			OnMany = function(cb)
				for index, bridge in many do
					bridge:Connect(function(data)
						cb(index, data[1], data[2])
					end)
				end
			end,
			SendMany = function(index, a, value)
				many[index]:Fire({ a, value })
			end,
			OnCrowd = function(cb)
				crowd:Connect(Kit.EachState(cb))
			end,
			OnRecords = function(cb)
				records:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
