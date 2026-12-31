--!nonstrict
-- ByteNet Max applies MAX_BUFFER_SIZE to both individual uploads and each client's byte
-- budget. RelaxLimits sets the attribute before the library starts.

local Players = game:GetService("Players")

local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

-- Server records drops under the shipped upload limit for the orchestrator to report.
local scenarioNotes = {}

local function schema(B)
	-- ByteNet Max registers structs in the current namespace. Create them inside its
	-- callback in the order the client expects.
	return B.defineNamespace("BenchByteNetMax", function()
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
			packets = {
				Entities = B.definePacket({ value = B.array(Entity) }),
				Bools = B.definePacket({ value = B.array(B.bool) }),
				MixedDown = B.definePacket({ value = Mixed }),
				MixedUp = B.definePacket({ value = Mixed }),
				Small = B.definePacket({ value = Small }),
			},
			queries = {
				Echo = B.defineQuery({ request = B.uint32, response = B.uint32 }),
			},
		}
	end)
end

local function workSchema(B)
	return B.defineNamespace("BenchByteNetMaxWork", function()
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
			packets = {
				Inventory = B.definePacket({ value = Inventory }),
				Upload = B.definePacket({ value = Inventory }),
				Targets = B.definePacket({ value = B.array(Target) }),
				Hit = B.definePacket({ value = Hit }),
			},
		}
	end).packets
end

local function manySchema(B, count: number)
	local net = B.defineNamespace("BenchByteNetMaxMany", function()
		local packets = {}
		for i = 1, count do
			packets[Payloads.ManyName(i)] = B.definePacket({ value = B.struct({ a = B.uint16, b = B.float32 }) })
		end
		return { packets = packets }
	end).packets
	local many = table.create(count)
	for i = 1, count do
		many[i] = net[Payloads.ManyName(i)]
	end
	return many
end

-- S12 adds two packet IDs in a fourth namespace after S11, bringing the total to 111.
local function stateSchema(B)
	return B.defineNamespace("BenchByteNetMaxState", function()
		local CrowdState = B.struct({ id = B.uint16, seq = B.uint16, pos = B.vec3, yaw = B.float32 })
		local KeyedRecord = B.struct({ id = B.uint16, count = B.uint16, level = B.uint8, equipped = B.bool })
		return {
			packets = {
				Crowd = B.definePacket({ value = B.array(CrowdState) }),
				Records = B.definePacket({ value = B.array(KeyedRecord) }),
			},
		}
	end).packets
end

return {
	Name = "ByteNetMax",
	Version = "0.2.7",
	Kind = "Schema",
	Source = "https://github.com/Elitriare/ByteNet-Max",
	Remotes = "Vendor.ByteNetMax.ByteNetMax.system.* (inside the module, at require)",
	CreatesAtRequire = true,
	Notes = "Queries ride a RemoteFunction; MAX_BUFFER_SIZE raised to 1 MB with RelaxLimits.",
	ScenarioNotes = scenarioNotes,

	Server = function(ctx)
		local module = ctx.Vendor.ByteNetMax.ByteNetMax
		if ctx.Relax then
			module:SetAttribute("MAX_BUFFER_SIZE", 1048576)
		end
		local limit = module:GetAttribute("MAX_BUFFER_SIZE") or 8192
		if limit < 16384 then
			scenarioNotes.LargePayload =
				`client upload (~16 KB) is over the library's MAX_BUFFER_SIZE ({limit} B, its cap on one incoming buffer and on a client's bytes per second): the server drops it`
		end
		local B = require(module)
		local ns = schema(B)
		local net, q = ns.packets, ns.queries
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
			HandleEcho = function(handler)
				q.Echo.listen(function(n, player)
					return handler(player, n)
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
			-- The unreliable buffer flushes in a single message, so a full crowd needs
			-- the reliable lane.
			SendCrowd = function(list)
				state.Crowd.sendToAll(list)
			end,
			-- Queue changes with each player's snapshot. A broadcast could arrive first
			-- and be overwritten.
			SendRecords = function(changes)
				state.Records.sendToList(changes, Players:GetPlayers())
			end,
			JoinRecords = function(player, all)
				state.Records.sendTo(all, player)
			end,
		}
	end,

	Client = function(ctx)
		local B = require(ctx.Vendor.ByteNetMax.ByteNetMax)
		local ns = schema(B)
		local net, q = ns.packets, ns.queries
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
			Echo = function(n)
				local ok, reply = pcall(q.Echo.invoke, n)
				return ok and reply ~= nil, reply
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
