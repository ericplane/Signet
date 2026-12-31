--!nonstrict
-- The Wally package stops at 3.0.7, so the bench uses the Luau build from Vorlias's
-- rbx-net 3.0.10 npm package. See vendor/RbxNet/NOTICE.md. ManyEvents uses one
-- bidirectional remote per event.

local Shared = script.Parent.Parent.Shared
local Validate = require(Shared.Validate)
local Payloads = require(Shared.Payloads)
local Kit = require(Shared.AdapterKit)

local function define(Net, manyCount: number)
	local D = Net.Definitions
	local declarations = {
		BenchEntities = D.ServerToClientEvent(),
		BenchBools = D.ServerToClientEvent(),
		BenchMixedDown = D.ServerToClientEvent(),
		BenchMixedUp = D.ClientToServerEvent(),
		BenchSmall = D.ClientToServerEvent(),
		BenchEcho = D.ServerAsyncFunction(),
		BenchInventory = D.ServerToClientEvent(),
		BenchUpload = D.ClientToServerEvent(),
		BenchTargets = D.ServerToClientEvent(),
		BenchHit = D.ClientToServerEvent(),
	}
	for i = 1, manyCount do
		declarations[Payloads.ManyName(i)] = D.BidirectionalEvent()
	end
	declarations.BenchCrowd = D.ServerToClientEvent()
	declarations.BenchRecords = D.ServerToClientEvent()
	return Net.CreateDefinitions(declarations)
end

-- S11 indexes the remotes on each side in event order.
local function many(side, count: number)
	local events = table.create(count)
	for i = 1, count do
		events[i] = side:Get(Payloads.ManyName(i))
	end
	return events
end

return {
	Name = "RbxNet",
	Version = "3.0.10",
	Kind = "Wrapper",
	Source = "https://github.com/roblox-aurora/rbx-net",
	Remotes = "rbx-net managed folder in ReplicatedStorage (first Get)",
	Notes = "Definitions + middleware (none used); async functions return Promises.",

	Server = function(ctx)
		local Net = require(ctx.Vendor.RbxNet.Net)
		local remotes = define(Net, ctx.Config.ManyEvents)
		local S = remotes.Server
		local ev = {
			Entities = S:Get("BenchEntities"),
			Bools = S:Get("BenchBools"),
			MixedDown = S:Get("BenchMixedDown"),
			MixedUp = S:Get("BenchMixedUp"),
			Small = S:Get("BenchSmall"),
			Echo = S:Get("BenchEcho"),
			Inventory = S:Get("BenchInventory"),
			Upload = S:Get("BenchUpload"),
			Targets = S:Get("BenchTargets"),
			Hit = S:Get("BenchHit"),
			Crowd = S:Get("BenchCrowd"),
			Records = S:Get("BenchRecords"),
			Many = many(S, ctx.Config.ManyEvents),
		}
		return {
			SendEntities = function(list)
				ev.Entities:SendToAllPlayers(list)
			end,
			SendBools = function(list)
				ev.Bools:SendToAllPlayers(list)
			end,
			SendMixed = function(value)
				ev.MixedDown:SendToAllPlayers(value)
			end,
			OnSmall = function(cb)
				ev.Small:Connect(function(player, code, value)
					if Validate.Small(code, value) then
						cb(player, code, value)
					end
				end)
			end,
			OnMixed = function(cb)
				ev.MixedUp:Connect(function(player, value)
					if Validate.Mixed(value) then
						cb(player, value)
					end
				end)
			end,
			HandleEcho = function(handler)
				ev.Echo:SetCallback(function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end)
			end,
			SendInventory = function(value)
				ev.Inventory:SendToAllPlayers(value)
			end,
			OnUpload = function(cb)
				ev.Upload:Connect(function(player, value)
					if Validate.Upload(value) then
						cb(player, value)
					end
				end)
			end,
			SendTargets = function(list)
				ev.Targets:SendToAllPlayers(list)
			end,
			OnHit = function(cb)
				ev.Hit:Connect(function(player, target, pos, normal, weapon)
					if Validate.Hit(target, pos, normal, weapon) then
						cb(player, target, pos, normal, weapon)
					end
				end)
			end,
			SendMany = function(index, a, b)
				ev.Many[index]:SendToAllPlayers(a, b)
			end,
			OnMany = function(cb)
				for index, event in ev.Many do
					event:Connect(function(player, a, b)
						if Validate.Many(a, b) then
							cb(player, index, a, b)
						end
					end)
				end
			end,
			SendCrowd = function(list)
				ev.Crowd:SendToAllPlayers(list)
			end,
			SendRecords = function(changes)
				ev.Records:SendToAllPlayers(changes)
			end,
			JoinRecords = function(player, all)
				ev.Records:SendToPlayer(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local Net = require(ctx.Vendor.RbxNet.Net)
		local remotes = define(Net, ctx.Config.ManyEvents)
		local C = remotes.Client
		local ev = {
			Entities = C:Get("BenchEntities"),
			Bools = C:Get("BenchBools"),
			MixedDown = C:Get("BenchMixedDown"),
			MixedUp = C:Get("BenchMixedUp"),
			Small = C:Get("BenchSmall"),
			Echo = C:Get("BenchEcho"),
			Inventory = C:Get("BenchInventory"),
			Upload = C:Get("BenchUpload"),
			Targets = C:Get("BenchTargets"),
			Hit = C:Get("BenchHit"),
			Crowd = C:Get("BenchCrowd"),
			Records = C:Get("BenchRecords"),
			Many = many(C, ctx.Config.ManyEvents),
		}
		return {
			OnEntities = function(cb)
				ev.Entities:Connect(cb)
			end,
			OnBools = function(cb)
				ev.Bools:Connect(cb)
			end,
			OnMixed = function(cb)
				ev.MixedDown:Connect(cb)
			end,
			SendSmall = function(code, value)
				ev.Small:SendToServer(code, value)
			end,
			SendMixed = function(value)
				ev.MixedUp:SendToServer(value)
			end,
			Echo = function(n)
				local ok, reply = ev.Echo:CallServerAsync(n):await()
				return ok, reply
			end,
			OnInventory = function(cb)
				ev.Inventory:Connect(cb)
			end,
			SendUpload = function(value)
				ev.Upload:SendToServer(value)
			end,
			OnTargets = function(cb)
				ev.Targets:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				ev.Hit:SendToServer(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, event in ev.Many do
					event:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				ev.Many[index]:SendToServer(a, b)
			end,
			OnCrowd = function(cb)
				ev.Crowd:Connect(Kit.EachState(cb))
			end,
			OnRecords = function(cb)
				ev.Records:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
