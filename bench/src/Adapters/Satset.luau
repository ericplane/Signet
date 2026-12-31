--!nonstrict
-- Satset packets carry one table and receive their IDs in definition order. Both peers
-- use the same definitions, including the wrapper around array payloads.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)
local Payloads = require(script.Parent.Parent.Shared.Payloads)

-- The orchestrator appends these notes to the matching results. Server adds a Studio
-- note to the security rows.
local scenarioNotes = {
	InstanceRefs = "Satset has no Instance type and sends one buffer per remote call: Instances cannot be carried",
}

local function define(Satset, manyCount: number)
	local T = Satset.Types
	local Entity = Satset.struct({
		id = T.u16,
		pos = T.Vector3,
		rot = T.Vector3Quantized(math.pi),
		hp = T.u8,
		alive = T.bool,
		crouching = T.bool,
		sprinting = T.bool,
		grounded = T.bool,
	})
	local Mixed = {
		name = T.string8,
		title = T.optional(T.string8),
		level = T.u16,
		guild = T.optional(Satset.struct({ name = T.string8, rank = T.u8, motto = T.optional(T.string8) })),
		settings = Satset.struct({ volume = T.u8, sensitivity = T.f32, language = T.optional(T.string8) }),
		lastMessage = T.optional(T.string8),
	}
	local net = {
		Entities = Satset.definePacket({ name = "BenchEntities", schema = { v = T.array(Entity) }, reliable = true }),
		Bools = Satset.definePacket({ name = "BenchBools", schema = { v = T.array(T.bool) }, reliable = true }),
		MixedDown = Satset.definePacket({ name = "BenchMixedDown", schema = Mixed, reliable = true }),
		MixedUp = Satset.definePacket({ name = "BenchMixedUp", schema = Mixed, reliable = true }),
		Small = Satset.definePacket({ name = "BenchSmall", schema = { code = T.u8, value = T.f32 }, reliable = true }),
	}
	local Item = Satset.struct({ id = T.u16, count = T.u16, name = T.string8, rarity = T.u8, equipped = T.bool })
	local Inventory = { rev = T.u16, gold = T.u32, items = T.array(Item) }
	net.Inventory = Satset.definePacket({ name = "BenchInventory", schema = Inventory, reliable = true })
	net.Upload = Satset.definePacket({ name = "BenchUpload", schema = Inventory, reliable = true })
	net.Many = table.create(manyCount)
	for i = 1, manyCount do
		net.Many[i] =
			Satset.definePacket({ name = Payloads.ManyName(i), schema = { a = T.u16, b = T.f32 }, reliable = true })
	end
	local Record = Satset.struct({ id = T.u16, count = T.u16, level = T.u8, equipped = T.bool })
	net.Records = Satset.definePacket({ name = "BenchRecords", schema = { v = T.array(Record) }, reliable = true })
	net.Crowd = Satset.defineChannel({
		name = "BenchCrowd",
		schema = { seq = T.u16, pos = T.Vector3, yaw = T.f16 },
		unreliable = true,
	})
	return net
end

local function start(Satset, relax: boolean)
	Satset.start(if relax then { guard = { maxTokens = 1000000, refillRate = 1000000 } } else nil)
end

return {
	Name = "Satset",
	Version = "0.6.0",
	Kind = "Schema",
	Source = "https://github.com/bookek/satset",
	Remotes = "ReplicatedStorage.__SatsetBridge.* (Satset.start)",
	Notes = "rot Vector3Quantized(math.pi), yaw f16; strings string8; arrays wrapped as { v = list }; Guard bucket raised with RelaxLimits (Studio bypasses it anyway).",
	ScenarioNotes = scenarioNotes,

	Server = function(ctx)
		local Satset = require(ctx.Vendor.Satset.Satset)
		start(Satset, ctx.Relax)
		if not ctx.Relax then
			-- Studio can bypass Guard under the shipped settings, so the results flag
			-- that difference.
			Kit.StudioSecurityNote(
				scenarioNotes,
				"in Studio Satset's Guard (1,000 tokens, 500/s per player) is bypassed by default (Core/Guard.luau DEFAULT_STUDIO_BYPASS): a live server applies it"
			)
		end
		local net = define(Satset, ctx.Config.ManyEvents)
		local crowd: { [number]: any } = {}
		return {
			SendEntities = function(list)
				net.Entities:fireAllClients({ v = list })
			end,
			SendBools = function(list)
				net.Bools:fireAllClients({ v = list })
			end,
			SendMixed = function(value)
				net.MixedDown:fireAllClients(value)
			end,
			OnSmall = function(cb)
				net.Small:listenServer(function(player, data)
					cb(player, data.code, data.value)
				end)
			end,
			OnMixed = function(cb)
				net.MixedUp:listenServer(cb)
			end,
			SendInventory = function(value)
				net.Inventory:fireAllClients(value)
			end,
			OnUpload = function(cb)
				net.Upload:listenServer(cb)
			end,
			SendMany = function(index, a, b)
				net.Many[index]:fireAllClients({ a = a, b = b })
			end,
			OnMany = function(cb)
				for index, packet in net.Many do
					packet:listenServer(function(player, data)
						cb(player, index, data.a, data.b)
					end)
				end
			end,
			SendCrowd = function(list)
				for i = 1, #list do
					local s = list[i]
					local entity = crowd[s.id]
					if entity == nil then
						crowd[s.id] = net.Crowd:create(s.id, { seq = s.seq, pos = s.pos, yaw = s.yaw })
					else
						entity:set("seq", s.seq)
						entity:set("pos", s.pos)
						entity:set("yaw", s.yaw)
					end
				end
			end,
			EndCrowd = function()
				for _, entity in crowd do
					entity:destroy()
				end
				table.clear(crowd)
			end,
			-- A reliable packet lets a joiner receive its snapshot immediately. The
			-- per-player stream flushes ahead of broadcast changes.
			SendRecords = function(changes)
				net.Records:fireAllClients({ v = changes })
			end,
			JoinRecords = function(player, all)
				net.Records:fireClient(player, { v = all })
			end,
		}
	end,

	Client = function(ctx)
		local Satset = require(ctx.Vendor.Satset.Satset)
		start(Satset, ctx.Relax)
		local net = define(Satset, ctx.Config.ManyEvents)
		return {
			OnEntities = function(cb)
				net.Entities:listen(function(data)
					cb(data.v)
				end)
			end,
			OnBools = function(cb)
				net.Bools:listen(function(data)
					cb(data.v)
				end)
			end,
			OnMixed = function(cb)
				net.MixedDown:listen(cb)
			end,
			SendSmall = function(code, value)
				net.Small:fireServer({ code = code, value = value })
			end,
			SendMixed = function(value)
				net.MixedUp:fireServer(value)
			end,
			OnInventory = function(cb)
				net.Inventory:listen(cb)
			end,
			SendUpload = function(value)
				net.Upload:fireServer(value)
			end,
			OnMany = function(cb)
				for index, packet in net.Many do
					packet:listen(function(data)
						cb(index, data.a, data.b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				net.Many[index]:fireServer({ a = a, b = b })
			end,
			OnCrowd = function(cb)
				net.Crowd:subscribe(function(id, state)
					cb({ id = id, seq = state.seq, pos = state.pos, yaw = state.yaw })
				end)
			end,
			OnRecords = function(cb)
				net.Records:listen(function(data)
					for _, rec in data.v do
						cb(rec.id, rec)
					end
				end)
			end,
		}
	end,
}
