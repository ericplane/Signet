--!nonstrict
-- Lync requires definitions and query responders at startup, so the adapter registers
-- forwarding callbacks. The harness flushes Lync on each active Heartbeat.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local PI = math.pi
local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

local function define(Lync, manyCount: number)
	local u8 = Lync.int(0, 255)
	local u16 = Lync.int(0, 65535)
	local u32 = Lync.int(0, 4294967295)
	local qang = Lync.quant(-PI, PI, 2 * PI / 65535) -- 16 bits per component
	local Entity = Lync.struct({
		id = u16,
		pos = Lync.vec3(),
		rot = Lync.vec3(qang),
		hp = u8,
		alive = Lync.bool(),
		crouching = Lync.bool(),
		sprinting = Lync.bool(),
		grounded = Lync.bool(),
	})
	local Mixed = Lync.struct({
		name = Lync.str.alphabet(LETTERS .. "0123456789_", 0, 32),
		title = Lync.optional(Lync.str.alphabet(LETTERS .. " ", 0, 32)),
		level = u16,
		guild = Lync.optional(Lync.struct({
			name = Lync.str(0, 32),
			rank = u8,
			motto = Lync.optional(Lync.str(0, 64)),
		})),
		settings = Lync.struct({
			volume = u8,
			sensitivity = Lync.f32(),
			language = Lync.optional(Lync.str.alphabet(LETTERS .. "-", 0, 16)),
		}),
		lastMessage = Lync.optional(Lync.str(0, 128)),
	})
	local net = Lync.define("bench", {
		Entities = Lync.packet(Lync.array(Entity, 0, 128)),
		Bools = Lync.packet(Lync.array(Lync.bool(), 0, 1024)),
		MixedDown = Lync.packet(Mixed),
		MixedUp = Lync.packet(Mixed),
		Small = Lync.packet(Lync.struct({ code = u8, value = Lync.f32() })),
		Echo = Lync.query(u32, u32),
	})

	local Item = Lync.struct({
		id = u16,
		count = u16,
		name = Lync.str(0, 16),
		rarity = u8,
		equipped = Lync.bool(),
	})
	local function inventory(max: number)
		return Lync.struct({ rev = u16, gold = u32, items = Lync.array(Item, 0, max) })
	end
	local work = Lync.define("benchwork", {
		Inventory = Lync.packet(inventory(4096)),
		Upload = Lync.packet(inventory(1024)),
		Targets = Lync.packet(Lync.array(Lync.struct({ target = Lync.inst(), hp = u8, pos = Lync.vec3() }), 0, 32)),
		Hit = Lync.packet(Lync.struct({ target = Lync.inst(), pos = Lync.vec3(), normal = Lync.vec3(), weapon = u8 })),
	})

	local manyDefs = {}
	for i = 1, manyCount do
		manyDefs[string.format("Event%03d", i)] = Lync.packet(Lync.struct({ a = u16, b = Lync.f32() }))
	end
	local manyNet = Lync.define("benchmany", manyDefs)
	local many = table.create(manyCount)
	for i = 1, manyCount do
		many[i] = manyNet[string.format("Event%03d", i)]
	end

	local chunk = Lync.array(Lync.struct({ id = u16, seq = u16, pos = Lync.vec3(), yaw = qang }), 0, Kit.CROWD_CHUNK)
	local state = Lync.define("benchstate", {
		Crowd1 = Lync.packet(chunk):newest(),
		Crowd2 = Lync.packet(chunk):newest(),
		Crowd3 = Lync.packet(chunk):newest(),
		Crowd4 = Lync.packet(chunk):newest(),
		Records = Lync.replicate(Lync.struct({ room = u8, count = u16, level = u8, equipped = Lync.bool() }))
			:keyBy("room"),
	})
	return net, work, many, state
end

local ROOM = 1
local RELAXED_BUDGET = 65536 -- bytes of set state per client per relaxed flush

local function recordFields(rec)
	return { room = ROOM, count = rec.count, level = rec.level, equipped = rec.equipped }
end

local TEXT_NOTE = "Packed texts: name, title and language as str.alphabet, six bits a character"

return {
	Name = "Lync",
	Version = "4.0.3",
	Kind = "Schema",
	Source = "https://github.com/Axp3cter/Lync",
	Remotes = "ReplicatedStorage.<Lync folder>.bench.*, .benchwork.*, .benchmany.* (created by Lync.start)",
	Notes = "Bit-packed; (u8, f32) sent as a struct (Lync packets carry one value); rot quant(-pi, pi) 16 bit; user name, title and language str.alphabet.",
	ScenarioNotes = { MixedStrings = TEXT_NOTE, MixedBroadcast60 = TEXT_NOTE },

	Server = function(ctx)
		local Lync = require(ctx.Vendor.Lync.Lync)
		local net, work, many, state = define(Lync, ctx.Config.ManyEvents)
		local budget = if ctx.Relax then RELAXED_BUDGET else nil
		local onSmall, onMixed, echo, onUpload, onHit, onMany
		net.Small:onServer(function(value, player)
			if onSmall then
				onSmall(player, value.code, value.value)
			end
		end)
		net.MixedUp:onServer(function(value, player)
			if onMixed then
				onMixed(player, value)
			end
		end)
		net.Echo:onServer(function(value, player)
			if echo then
				return echo(player, value)
			end
			return value
		end)
		work.Upload:onServer(function(value, player)
			if onUpload then
				onUpload(player, value)
			end
		end)
		work.Hit:onServer(function(value, player)
			if onHit then
				onHit(player, value.target, value.pos, value.normal, value.weapon)
			end
		end)
		for index, packet in many do
			packet:onServer(function(value, player)
				if onMany then
					onMany(player, index, value.a, value.b)
				end
			end)
		end
		Lync.start()
		local away = Lync.group()
		state.Records:audience(ROOM, Lync.except(away))
		local crowd = { state.Crowd1, state.Crowd2, state.Crowd3, state.Crowd4 }
		local held: { [number]: any } = {}
		return {
			SendEntities = function(list)
				net.Entities:fireClient(Lync.all, list)
			end,
			SendBools = function(list)
				net.Bools:fireClient(Lync.all, list)
			end,
			SendMixed = function(value)
				net.MixedDown:fireClient(Lync.all, value)
			end,
			OnSmall = function(cb)
				onSmall = cb
			end,
			OnMixed = function(cb)
				onMixed = cb
			end,
			HandleEcho = function(handler)
				echo = handler
			end,
			SendInventory = function(value)
				work.Inventory:fireClient(Lync.all, value)
			end,
			OnUpload = function(cb)
				onUpload = cb
			end,
			SendTargets = function(list)
				work.Targets:fireClient(Lync.all, list)
			end,
			OnHit = function(cb)
				onHit = cb
			end,
			SendMany = function(index, a, b)
				many[index]:fireClient(Lync.all, { a = a, b = b })
			end,
			OnMany = function(cb)
				onMany = cb
			end,
			-- Each chunk uses its own newest packet so the next chunk cannot replace it
			-- before the flush.
			SendCrowd = function(list)
				assert(#list <= #crowd * Kit.CROWD_CHUNK, "[Bench] Lync: its schema holds 160 entities")
				local k = 0
				Kit.CrowdChunks(list, function(chunk)
					k += 1
					crowd[k]:fireClient(Lync.all, chunk)
				end)
			end,
			-- Pass only the changed field to set:update so Lync can send a field delta.
			SendRecords = function(changes, fields)
				local records = state.Records
				for i, rec in changes do
					local id = rec.id
					local field = fields and fields[i]
					if held[id] == nil then
						records:add(id, recordFields(rec))
					elseif field == nil or field == "*" then
						records:update(id, { count = rec.count, level = rec.level, equipped = rec.equipped })
					else
						records:update(id, { [field] = rec[field] })
					end
					held[id] = rec
				end
			end,
			JoinRecords = function(player, all)
				local records = state.Records
				for _, rec in all do
					local id = rec.id
					local had = held[id]
					if had == nil then
						records:add(id, recordFields(rec))
					elseif had.count ~= rec.count or had.level ~= rec.level or had.equipped ~= rec.equipped then
						records:update(id, { count = rec.count, level = rec.level, equipped = rec.equipped })
					end
					held[id] = rec
				end
				away:remove(player)
			end,
			LeaveRecords = function(player)
				away:add(player)
			end,
			EndRecords = function()
				state.Records:clear()
				table.clear(held)
			end,
			Flush = function()
				Lync.flush(budget)
			end,
		}
	end,

	Client = function(ctx)
		local Lync = require(ctx.Vendor.Lync.Lync)
		local net, work, many, state = define(Lync, ctx.Config.ManyEvents)
		local onEntities, onBools, onMixed, onInventory, onTargets, onMany, onCrowd, onRecords
		net.Entities:onClient(function(value)
			if onEntities then
				onEntities(value)
			end
		end)
		net.Bools:onClient(function(value)
			if onBools then
				onBools(value)
			end
		end)
		net.MixedDown:onClient(function(value)
			if onMixed then
				onMixed(value)
			end
		end)
		work.Inventory:onClient(function(value)
			if onInventory then
				onInventory(value)
			end
		end)
		work.Targets:onClient(function(value)
			if onTargets then
				onTargets(value)
			end
		end)
		for index, packet in many do
			packet:onClient(function(value)
				if onMany then
					onMany(index, value.a, value.b)
				end
			end)
		end
		for _, packet in { state.Crowd1, state.Crowd2, state.Crowd3, state.Crowd4 } do
			packet:onClient(function(list)
				if onCrowd then
					for _, s in list do
						onCrowd(s)
					end
				end
			end)
		end
		-- Lync mutates the live record later, so the game handler in Shared/StateSync
		-- copies it.
		local function record(id, rec)
			if onRecords then
				onRecords(id, { id = id, count = rec.count, level = rec.level, equipped = rec.equipped })
			end
		end
		state.Records:onAdded(record)
		state.Records:onChanged(record)
		state.Records:onRemoved(function(id)
			if onRecords then
				onRecords(id, nil)
			end
		end)
		Lync.start()
		return {
			OnEntities = function(cb)
				onEntities = cb
			end,
			OnBools = function(cb)
				onBools = cb
			end,
			OnMixed = function(cb)
				onMixed = cb
			end,
			SendSmall = function(code, value)
				net.Small:fireServer({ code = code, value = value })
			end,
			SendMixed = function(value)
				net.MixedUp:fireServer(value)
			end,
			Echo = function(n)
				local ok, reply = net.Echo:request(n)
				return ok, reply
			end,
			OnInventory = function(cb)
				onInventory = cb
			end,
			SendUpload = function(value)
				work.Upload:fireServer(value)
			end,
			OnTargets = function(cb)
				onTargets = cb
			end,
			SendHit = function(target, pos, normal, weapon)
				work.Hit:fireServer({ target = target, pos = pos, normal = normal, weapon = weapon })
			end,
			OnMany = function(cb)
				onMany = cb
			end,
			SendMany = function(index, a, b)
				many[index]:fireServer({ a = a, b = b })
			end,
			OnCrowd = function(cb)
				onCrowd = cb
			end,
			OnRecords = function(cb)
				onRecords = cb
			end,
			Flush = function()
				Lync.flush()
			end,
		}
	end,
}
