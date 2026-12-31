--!nonstrict
-- The bench uses ffrostfall's ByteNet 0.4.6 from Wally. Packet IDs span namespaces, so
-- both peers define them in the same order.

local Players = game:GetService("Players")

local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local function schema(B)
	-- ByteNet registers structs in the current namespace. Create them inside its
	-- callback in the order the client expects.
	return B.defineNamespace("BenchByteNet", function()
		local Entity = B.struct({
			id = B.uint16,
			pos = B.vec3,
			rot = B.vec3,
			hp = B.uint8,
			alive = B.bool,
			crouching = B.bool,
			sprinting = B.bool,
			grounded = B.bool,
		})
		local Mixed = B.struct({
			name = B.string,
			title = B.optional(B.string),
			level = B.uint16,
			guild = B.optional(B.struct({ name = B.string, rank = B.uint8, motto = B.optional(B.string) })),
			settings = B.struct({ volume = B.uint8, sensitivity = B.float32, language = B.optional(B.string) }),
			lastMessage = B.optional(B.string),
		})
		local Small = B.struct({ code = B.uint8, value = B.float32 })
		return {
			Entities = B.definePacket({ value = B.array(Entity) }),
			Bools = B.definePacket({ value = B.array(B.bool) }),
			MixedDown = B.definePacket({ value = Mixed }),
			MixedUp = B.definePacket({ value = Mixed }),
			Small = B.definePacket({ value = Small }),
		}
	end)
end

local function workSchema(B)
	return B.defineNamespace("BenchByteNetWork", function()
		local Item = B.struct({
			id = B.uint16,
			count = B.uint16,
			name = B.string,
			rarity = B.uint8,
			equipped = B.bool,
		})
		local Inventory = B.struct({ rev = B.uint16, gold = B.uint32, items = B.array(Item) })
		local Target = B.struct({ target = B.inst, hp = B.uint8, pos = B.vec3 })
		local Hit = B.struct({ target = B.inst, pos = B.vec3, normal = B.vec3, weapon = B.uint8 })
		return {
			Inventory = B.definePacket({ value = Inventory }),
			Upload = B.definePacket({ value = Inventory }),
			Targets = B.definePacket({ value = B.array(Target) }),
			Hit = B.definePacket({ value = Hit }),
		}
	end)
end

local function manySchema(B, count: number)
	local net = B.defineNamespace("BenchByteNetMany", function()
		local packets = {}
		for i = 1, count do
			packets[Payloads.ManyName(i)] = B.definePacket({ value = B.struct({ a = B.uint16, b = B.float32 }) })
		end
		return packets
	end)
	local many = table.create(count)
	for i = 1, count do
		many[i] = net[Payloads.ManyName(i)]
	end
	return many
end

-- S12 adds two packet IDs in a fourth namespace after S11, bringing the total to 111.
local function stateSchema(B)
	return B.defineNamespace("BenchByteNetState", function()
		local CrowdState = B.struct({ id = B.uint16, seq = B.uint16, pos = B.vec3, yaw = B.float32 })
		local KeyedRecord = B.struct({ id = B.uint16, count = B.uint16, level = B.uint8, equipped = B.bool })
		return {
			Crowd = B.definePacket({ value = B.array(CrowdState) }),
			Records = B.definePacket({ value = B.array(KeyedRecord) }),
		}
	end)
end

return {
	Name = "ByteNet",
	Version = "0.4.6",
	Kind = "Schema",
	Source = "https://github.com/ffrostfall/ByteNet",
	Remotes = "ReplicatedStorage.ByteNetReliable / ByteNetUnreliable (at require)",
	CreatesAtRequire = true,
	Notes = "rot vec3 (f32); (u8, f32) as a struct; no RPC; 1 byte per boolean.",

	Server = function(ctx)
		local B = require(ctx.Vendor.ByteNet.ByteNet)
		local net = schema(B)
		local work = workSchema(B)
		local many = manySchema(B, ctx.Config.ManyEvents)
		local state = stateSchema(B)
		return {
			SendEntities = function(list)
				net.Entities.sendToAll(list)
			end,
			SendBools = function(list)
				net.Bools.sendToAll(list)
			end,
			SendMixed = function(value)
				net.MixedDown.sendToAll(value)
			end,
			OnSmall = function(cb)
				net.Small.listen(function(data, player)
					cb(player, data.code, data.value)
				end)
			end,
			OnMixed = function(cb)
				net.MixedUp.listen(function(data, player)
					cb(player, data)
				end)
			end,
			SendInventory = function(value)
				work.Inventory.sendToAll(value)
			end,
			OnUpload = function(cb)
				work.Upload.listen(function(data, player)
					cb(player, data)
				end)
			end,
			SendTargets = function(list)
				work.Targets.sendToAll(list)
			end,
			OnHit = function(cb)
				work.Hit.listen(function(data, player)
					cb(player, data.target, data.pos, data.normal, data.weapon)
				end)
			end,
			SendMany = function(index, a, b)
				many[index].sendToAll({ a = a, b = b })
			end,
			OnMany = function(cb)
				for index, packet in many do
					packet.listen(function(data, player)
						cb(player, index, data.a, data.b)
					end)
				end
			end,
			-- An unreliable frame is a single unsplit buffer. Use the reliable lane
			-- because the full crowd exceeds the unreliable limit.
			SendCrowd = function(list)
				state.Crowd.sendToAll(list)
			end,
			-- The broadcast buffer flushes first. Keep changes and join snapshots in
			-- each player's buffer to preserve order.
			SendRecords = function(changes)
				state.Records.sendToList(changes, Players:GetPlayers())
			end,
			JoinRecords = function(player, all)
				state.Records.sendTo(all, player)
			end,
		}
	end,

	Client = function(ctx)
		local B = require(ctx.Vendor.ByteNet.ByteNet)
		local net = schema(B)
		local work = workSchema(B)
		local many = manySchema(B, ctx.Config.ManyEvents)
		local state = stateSchema(B)
		return {
			OnEntities = function(cb)
				net.Entities.listen(cb)
			end,
			OnBools = function(cb)
				net.Bools.listen(cb)
			end,
			OnMixed = function(cb)
				net.MixedDown.listen(cb)
			end,
			SendSmall = function(code, value)
				net.Small.send({ code = code, value = value })
			end,
			SendMixed = function(value)
				net.MixedUp.send(value)
			end,
			OnInventory = function(cb)
				work.Inventory.listen(cb)
			end,
			SendUpload = function(value)
				work.Upload.send(value)
			end,
			OnTargets = function(cb)
				work.Targets.listen(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				work.Hit.send({ target = target, pos = pos, normal = normal, weapon = weapon })
			end,
			OnMany = function(cb)
				for index, packet in many do
					packet.listen(function(data)
						cb(index, data.a, data.b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				many[index].send({ a = a, b = b })
			end,
			OnCrowd = function(cb)
				state.Crowd.listen(Kit.EachState(cb))
			end,
			OnRecords = function(cb)
				state.Records.listen(Kit.EachRecord(cb))
			end,
		}
	end,
}
