--!nonstrict
-- The bench uses red-blox's Red 2.3.2, the archived predecessor of Zap. The server
-- assigns event identifiers in declaration order.

local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local function define(Red, V, manyCount: number)
	local any = function(...)
		return ...
	end
	local net = {
		Entities = Red.Event("BenchEntities", any),
		Bools = Red.Event("BenchBools", any),
		MixedDown = Red.Event("BenchMixedDown", any),
		MixedUp = Red.Event("BenchMixedUp", V.AssertMixed),
		Small = Red.Event("BenchSmall", V.AssertSmall),
		Echo = Red.Function("BenchEcho", V.AssertEcho, V.AssertEcho),
		Inventory = Red.Event("BenchInventory", any),
		Upload = Red.Event("BenchUpload", V.AssertUpload),
		Targets = Red.Event("BenchTargets", any),
		Hit = Red.Event("BenchHit", V.AssertHit),
		Many = table.create(manyCount),
	}
	for i = 1, manyCount do
		net.Many[i] = Red.Event(Payloads.ManyName(i), V.AssertMany)
	end
	net.Crowd = Red.Event({ Name = "BenchCrowd", Unreliable = true }, any)
	net.Records = Red.Event("BenchRecords", any)
	return net
end

-- S11 needs the Server or Client interface of every event.
local function faces(events, side: string)
	local list = table.create(#events)
	for i, event in events do
		list[i] = event[side](event)
	end
	return list
end

return {
	Name = "Red",
	Version = "2.3.2",
	Kind = "Wrapper",
	Source = "https://github.com/red-blox/Red (archived)",
	Remotes = "ReplicatedStorage.ReliableRedEvent / UnreliableRedEvent (at require)",
	CreatesAtRequire = true,
	Notes = "Archived; tables batched per frame; validate callbacks run the bench hand checks.",

	Server = function(ctx)
		local Red = require(ctx.Vendor.Red.Red)
		local V = require(ctx.Bench.Shared.Validate)
		local net = define(Red, V, ctx.Config.ManyEvents)
		local S = {
			Entities = net.Entities:Server(),
			Bools = net.Bools:Server(),
			MixedDown = net.MixedDown:Server(),
			MixedUp = net.MixedUp:Server(),
			Small = net.Small:Server(),
			Inventory = net.Inventory:Server(),
			Upload = net.Upload:Server(),
			Targets = net.Targets:Server(),
			Hit = net.Hit:Server(),
			Many = faces(net.Many, "Server"),
			Crowd = net.Crowd:Server(),
			Records = net.Records:Server(),
		}
		return {
			SendEntities = function(list)
				S.Entities:FireAll(list)
			end,
			SendBools = function(list)
				S.Bools:FireAll(list)
			end,
			SendMixed = function(value)
				S.MixedDown:FireAll(value)
			end,
			OnSmall = function(cb)
				S.Small:On(cb)
			end,
			OnMixed = function(cb)
				S.MixedUp:On(cb)
			end,
			HandleEcho = function(handler)
				net.Echo:SetCallback(handler)
			end,
			SendInventory = function(value)
				S.Inventory:FireAll(value)
			end,
			OnUpload = function(cb)
				S.Upload:On(cb)
			end,
			SendTargets = function(list)
				S.Targets:FireAll(list)
			end,
			OnHit = function(cb)
				S.Hit:On(cb)
			end,
			SendMany = function(index, a, b)
				S.Many[index]:FireAll(a, b)
			end,
			OnMany = function(cb)
				for index, event in S.Many do
					event:On(function(player, a, b)
						cb(player, index, a, b)
					end)
				end
			end,
			SendCrowd = function(list)
				local crowd = S.Crowd
				for i = 1, #list do
					local s = list[i]
					crowd:FireAll(s.id, s.seq, s.pos, s.yaw)
				end
			end,
			SendRecords = function(changes)
				S.Records:FireAll(changes)
			end,
			JoinRecords = function(player, all)
				S.Records:Fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local Red = require(ctx.Vendor.Red.Red)
		local V = require(ctx.Bench.Shared.Validate)
		local net = define(Red, V, ctx.Config.ManyEvents)
		local C = {
			Entities = net.Entities:Client(),
			Bools = net.Bools:Client(),
			MixedDown = net.MixedDown:Client(),
			MixedUp = net.MixedUp:Client(),
			Small = net.Small:Client(),
			Inventory = net.Inventory:Client(),
			Upload = net.Upload:Client(),
			Targets = net.Targets:Client(),
			Hit = net.Hit:Client(),
			Many = faces(net.Many, "Client"),
			Crowd = net.Crowd:Client(),
			Records = net.Records:Client(),
		}
		return {
			OnEntities = function(cb)
				C.Entities:On(cb)
			end,
			OnBools = function(cb)
				C.Bools:On(cb)
			end,
			OnMixed = function(cb)
				C.MixedDown:On(cb)
			end,
			SendSmall = function(code, value)
				C.Small:Fire(code, value)
			end,
			SendMixed = function(value)
				C.MixedUp:Fire(value)
			end,
			Echo = function(n)
				local ok, success, reply = pcall(function()
					return net.Echo:Call(n):Await()
				end)
				return ok and success == true, reply
			end,
			OnInventory = function(cb)
				C.Inventory:On(cb)
			end,
			SendUpload = function(value)
				C.Upload:Fire(value)
			end,
			OnTargets = function(cb)
				C.Targets:On(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				C.Hit:Fire(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, event in C.Many do
					event:On(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				C.Many[index]:Fire(a, b)
			end,
			OnCrowd = function(cb)
				C.Crowd:On(Kit.StateOf(cb))
			end,
			OnRecords = function(cb)
				C.Records:On(Kit.EachRecord(cb))
			end,
		}
	end,
}
