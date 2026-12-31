--!nonstrict
-- BitNet assigns event and function IDs in registration order. Both peers register the
-- same endpoints, and each crowd update fits in the library's unreliable batch as a
-- separate entity.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local function bitnet(ctx)
	local init = require(ctx.Vendor.BitNet.BitNet)
	local ok, B = pcall(init, {})
	if not ok then
		B = init() -- already initialised in this VM
	end
	return B
end

local function define(B, manyCount: number)
	local T = B.types
	local Entity = T.struct({
		id = T.u16,
		pos = T.vec3,
		rot = T.vec3i16(10000), -- fixed point, +-3.27 rad at 1e-4 rad
		hp = T.u8,
		alive = T.bool,
		crouching = T.bool,
		sprinting = T.bool,
		grounded = T.bool,
	})
	local Mixed = T.struct({
		name = T.string,
		title = T.optional(T.string),
		level = T.u16,
		guild = T.optional(T.struct({ name = T.string, rank = T.u8, motto = T.optional(T.string) })),
		settings = T.struct({ volume = T.u8, sensitivity = T.f32, language = T.optional(T.string) }),
		lastMessage = T.optional(T.string),
	})
	local net = {
		Entities = B.event({ Args = T.tuple(T.array(Entity)) }),
		Bools = B.event({ Args = T.tuple(T.array(T.bool)) }),
		MixedDown = B.event({ Args = T.tuple(Mixed) }),
		MixedUp = B.event({ Args = T.tuple(Mixed) }),
		Small = B.event({ Args = T.tuple(T.u8, T.f32) }),
		Echo = B.func({ Args = T.tuple(T.u32), Returns = T.tuple(T.u32), Timeout = 10 }),
	}

	local Item = T.struct({ id = T.u16, count = T.u16, name = T.string, rarity = T.u8, equipped = T.bool })
	local Inventory = T.struct({ rev = T.u16, gold = T.u32, items = T.array(Item) })
	net.Inventory = B.event({ Args = T.tuple(Inventory) })
	net.Upload = B.event({ Args = T.tuple(Inventory) })
	net.Targets = B.event({ Args = T.tuple(T.array(T.struct({ target = T.instance(), hp = T.u8, pos = T.vec3 }))) })
	net.Hit = B.event({ Args = T.tuple(T.instance(), T.vec3, T.vec3, T.u8) })
	net.Many = table.create(manyCount)
	for i = 1, manyCount do
		net.Many[i] = B.event({ Args = T.tuple(T.u16, T.f32) })
	end

	-- Both peers register the S12 events after S11 so their IDs agree.
	net.Crowd = B.event({ Args = T.tuple(T.u16, T.u16, T.vec3, T.f24), Reliable = false })
	net.Records =
		B.event({ Args = T.tuple(T.array(T.struct({ id = T.u16, count = T.u16, level = T.u8, equipped = T.bool }))) })
	return net
end

return {
	Name = "BitNet",
	Version = "3.3.0",
	Kind = "Schema",
	Source = "https://github.com/minecoiii2/bitnet",
	Remotes = "Vendor.BitNet.BitNet.runtime.remotes.* (created on first use)",
	Notes = "rot vec3i16(10000); bools bit-packed; strict server decode; no rate limit configured.",

	Server = function(ctx)
		local net = define(bitnet(ctx), ctx.Config.ManyEvents)
		return {
			SendEntities = function(list)
				net.Entities:FireAllClients(list)
			end,
			SendBools = function(list)
				net.Bools:FireAllClients(list)
			end,
			SendMixed = function(value)
				net.MixedDown:FireAllClients(value)
			end,
			OnSmall = function(cb)
				net.Small.OnServerEvent:Connect(cb)
			end,
			OnMixed = function(cb)
				net.MixedUp.OnServerEvent:Connect(cb)
			end,
			HandleEcho = function(handler)
				net.Echo:SetServerCallback(handler)
			end,
			SendInventory = function(value)
				net.Inventory:FireAllClients(value)
			end,
			OnUpload = function(cb)
				net.Upload.OnServerEvent:Connect(cb)
			end,
			SendTargets = function(list)
				net.Targets:FireAllClients(list)
			end,
			OnHit = function(cb)
				net.Hit.OnServerEvent:Connect(cb)
			end,
			SendMany = function(index, a, b)
				net.Many[index]:FireAllClients(a, b)
			end,
			OnMany = function(cb)
				for index, event in net.Many do
					event.OnServerEvent:Connect(function(player, a, b)
						cb(player, index, a, b)
					end)
				end
			end,
			SendCrowd = function(list)
				local crowd = net.Crowd
				for i = 1, #list do
					local s = list[i]
					crowd:FireAllClients(s.id, s.seq, s.pos, s.yaw)
				end
			end,
			SendRecords = function(changes)
				net.Records:FireAllClients(changes)
			end,
			JoinRecords = function(player, all)
				net.Records:FireClient(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local net = define(bitnet(ctx), ctx.Config.ManyEvents)
		return {
			OnEntities = function(cb)
				net.Entities.OnClientEvent:Connect(cb)
			end,
			OnBools = function(cb)
				net.Bools.OnClientEvent:Connect(cb)
			end,
			OnMixed = function(cb)
				net.MixedDown.OnClientEvent:Connect(cb)
			end,
			SendSmall = function(code, value)
				net.Small:FireServer(code, value)
			end,
			SendMixed = function(value)
				net.MixedUp:FireServer(value)
			end,
			Echo = function(n)
				local ok, reply = pcall(net.Echo.InvokeServer, net.Echo, n)
				return ok, reply
			end,
			OnInventory = function(cb)
				net.Inventory.OnClientEvent:Connect(cb)
			end,
			SendUpload = function(value)
				net.Upload:FireServer(value)
			end,
			OnTargets = function(cb)
				net.Targets.OnClientEvent:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				net.Hit:FireServer(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, event in net.Many do
					event.OnClientEvent:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				net.Many[index]:FireServer(a, b)
			end,
			OnCrowd = function(cb)
				net.Crowd.OnClientEvent:Connect(Kit.StateOf(cb))
			end,
			OnRecords = function(cb)
				net.Records.OnClientEvent:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
