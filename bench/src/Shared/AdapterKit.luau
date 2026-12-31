--!nonstrict
--[[
	Helpers shared by several adapters (kept out of the Adapters folder so the registry does not
	mistake them for adapters). Nothing here requires a library.
]]

local Players = game:GetService("Players")

local Kit = {}

-- Packet's Boolean1, Zap's boolean[8] and Blink's set pack eight flags per byte. Each
-- library reads the groups before returning, so the server can refill them. Pad the
-- last group with false. The client knows how many flags to copy into each fresh list.

type Flags8 = { b1: boolean, b2: boolean, b3: boolean, b4: boolean, b5: boolean, b6: boolean, b7: boolean, b8: boolean }

local function dropAfter(groups: { any }, last: number)
	for g = #groups, last + 1, -1 do
		groups[g] = nil
	end
end

function Kit.FillGroups8(list: { boolean }, groups: { { boolean } }): { { boolean } }
	local n = #list
	local g = 0
	for i = 1, n, 8 do
		g += 1
		local group = groups[g]
		if group == nil then
			group = table.create(8)
			groups[g] = group
		end
		table.move(list, i, i + 7, 1, group)
	end
	for i = n + 1, g * 8 do
		groups[g][(i - 1) % 8 + 1] = false
	end
	dropAfter(groups, g)
	return groups
end

function Kit.FlattenGroups8(groups: { { boolean } }, count: number): { boolean }
	local list = table.create(count)
	local i = 1
	for _, group in groups do
		table.move(group, 1, math.min(8, count - i + 1), i, list)
		i += 8
	end
	return list
end

function Kit.FillFlags8(list: { boolean }, groups: { Flags8 }): { Flags8 }
	local n = #list
	local g = 0
	for i = 1, n, 8 do
		g += 1
		local group = groups[g]
		if group == nil then
			group = { b1 = false, b2 = false, b3 = false, b4 = false, b5 = false, b6 = false, b7 = false, b8 = false }
			groups[g] = group
		end
		group.b1, group.b2, group.b3, group.b4 = list[i], list[i + 1], list[i + 2], list[i + 3]
		group.b5, group.b6, group.b7, group.b8 = list[i + 4], list[i + 5], list[i + 6], list[i + 7]
	end
	for i = n + 1, g * 8 do
		(groups[g] :: any)[`b{(i - 1) % 8 + 1}`] = false
	end
	dropAfter(groups, g)
	return groups
end

function Kit.FlattenFlags8(groups: { Flags8 }, count: number): { boolean }
	local list = table.create(count)
	local i = 0
	for _, group in groups do
		list[i + 1], list[i + 2], list[i + 3], list[i + 4] = group.b1, group.b2, group.b3, group.b4
		list[i + 5], list[i + 6], list[i + 7], list[i + 8] = group.b5, group.b6, group.b7, group.b8
		i += 8
	end
	dropAfter(list, count)
	return list
end

--- Both peers create packets in the same order because creation order sets their IDs.
function Kit.PacketDefinitions(T, make, manyCount: number?)
	local Entity = {
		id = T.NumberU16,
		pos = T.Vector3F32,
		rot = T.Vector3F24,
		hp = T.NumberU8,
		alive = T.Boolean8,
		crouching = T.Boolean8,
		sprinting = T.Boolean8,
		grounded = T.Boolean8,
	}
	local Mixed = {
		name = T.String,
		title = T.Any,
		level = T.NumberU16,
		guild = T.Any,
		settings = { volume = T.NumberU8, sensitivity = T.NumberF32, language = T.Any },
		lastMessage = T.Any,
	}
	local net = {
		Entities = make("BenchEntities", { Entity }),
		Bools = make("BenchBools", { T.Boolean1 }),
		MixedDown = make("BenchMixedDown", Mixed),
		MixedUp = make("BenchMixedUp", Mixed),
		Small = make("BenchSmall", T.NumberU8, T.NumberF32),
		Echo = make("BenchEcho", T.NumberU32):Response(T.NumberU32),
	}
	local function inventory()
		local Item = {
			id = T.NumberU16,
			count = T.NumberU16,
			name = T.String,
			rarity = T.NumberU8,
			equipped = T.Boolean8,
		}
		return { rev = T.NumberU16, gold = T.NumberU32, items = { Item } }
	end
	net.Inventory = make("BenchInventory", inventory())
	net.Upload = make("BenchUpload", inventory())
	net.Targets = make("BenchTargets", { { target = T.Instance, hp = T.NumberU8, pos = T.Vector3F32 } })
	net.Hit = make("BenchHit", T.Instance, T.Vector3F32, T.Vector3F32, T.NumberU8)
	net.Many = table.create(manyCount or 0)
	for i = 1, manyCount or 0 do
		net.Many[i] = make(string.format("BenchEvent%03d", i), T.NumberU16, T.NumberF32)
	end
	-- Packet's NumberF16 can decode small angles incorrectly, so yaw uses NumberF24.
	net.Crowd = make("BenchCrowd", { { id = T.NumberU16, seq = T.NumberU16, pos = T.Vector3F32, yaw = T.NumberF24 } })
	net.Records =
		make("BenchRecords", { { id = T.NumberU16, count = T.NumberU16, level = T.NumberU8, equipped = T.Boolean8 } })
	return net
end

function Kit.PacketServer(net)
	local groups = {}
	return {
		SendEntities = function(list)
			net.Entities:Fire(list)
		end,
		SendBools = function(list)
			net.Bools:Fire(Kit.FillGroups8(list, groups))
		end,
		SendMixed = function(value)
			net.MixedDown:Fire(value)
		end,
		OnSmall = function(cb)
			net.Small.OnServerEvent:Connect(cb)
		end,
		OnMixed = function(cb)
			net.MixedUp.OnServerEvent:Connect(cb)
		end,
		HandleEcho = function(handler)
			net.Echo.OnServerInvoke = handler
		end,
		SendInventory = function(value)
			net.Inventory:Fire(value)
		end,
		OnUpload = function(cb)
			net.Upload.OnServerEvent:Connect(cb)
		end,
		SendTargets = function(list)
			net.Targets:Fire(list)
		end,
		OnHit = function(cb)
			net.Hit.OnServerEvent:Connect(cb)
		end,
		SendMany = function(index, a, b)
			net.Many[index]:Fire(a, b)
		end,
		OnMany = function(cb)
			for index, packet in net.Many do
				packet.OnServerEvent:Connect(function(player, a, b)
					cb(player, index, a, b)
				end)
			end
		end,
		SendCrowd = function(list)
			net.Crowd:Fire(list)
		end,
		-- The broadcast queue flushes first. Queue changes with each player's snapshot
		-- to keep them in order.
		SendRecords = function(changes)
			for _, player in Players:GetPlayers() do
				net.Records:FireClient(player, changes)
			end
		end,
		JoinRecords = function(player, all)
			net.Records:FireClient(player, all)
		end,
	}
end

function Kit.PacketClient(net, boolCount: number?)
	local count = boolCount or 1000
	return {
		OnEntities = function(cb)
			net.Entities.OnClientEvent:Connect(cb)
		end,
		OnBools = function(cb)
			net.Bools.OnClientEvent:Connect(function(groups)
				cb(Kit.FlattenGroups8(groups, count))
			end)
		end,
		OnMixed = function(cb)
			net.MixedDown.OnClientEvent:Connect(cb)
		end,
		SendSmall = function(code, value)
			net.Small:Fire(code, value)
		end,
		SendMixed = function(value)
			net.MixedUp:Fire(value)
		end,
		Echo = function(n)
			local ok, reply = pcall(net.Echo.Fire, net.Echo, n)
			return ok and reply ~= nil, reply
		end,
		OnInventory = function(cb)
			net.Inventory.OnClientEvent:Connect(cb)
		end,
		SendUpload = function(value)
			net.Upload:Fire(value)
		end,
		OnTargets = function(cb)
			net.Targets.OnClientEvent:Connect(cb)
		end,
		SendHit = function(target, pos, normal, weapon)
			net.Hit:Fire(target, pos, normal, weapon)
		end,
		OnMany = function(cb)
			for index, packet in net.Many do
				packet.OnClientEvent:Connect(function(a, b)
					cb(index, a, b)
				end)
			end
		end,
		SendMany = function(index, a, b)
			net.Many[index]:Fire(a, b)
		end,
		OnCrowd = function(cb)
			net.Crowd.OnClientEvent:Connect(Kit.EachState(cb))
		end,
		OnRecords = function(cb)
			net.Records.OnClientEvent:Connect(Kit.EachRecord(cb))
		end,
	}
end

-- Keep each chunk within the unreliable payload limit in every adapter that uses this
-- helper.
Kit.CROWD_CHUNK = 40

--- Give each chunk a fresh table because a library can retain it until its flush.
function Kit.CrowdChunks(list: { any }, fire: ({ any }) -> ())
	local n = #list
	for first = 1, n, Kit.CROWD_CHUNK do
		local last = math.min(n, first + Kit.CROWD_CHUNK - 1)
		fire(table.move(list, first, last, 1, table.create(last - first + 1)))
	end
end

--- Calls cb once for each crowd state in a list.
function Kit.EachState(cb: (any) -> ()): (any) -> ()
	return function(list)
		if type(list) ~= "table" then
			return
		end
		for _, state in list do
			cb(state)
		end
	end
end

--- Combines id, seq, pos and yaw into one state for the client callback.
function Kit.StateOf(cb: (any) -> ()): (any, any, any, any) -> ()
	return function(id, seq, pos, yaw)
		cb({ id = id, seq = seq, pos = pos, yaw = yaw })
	end
end

--- Calls cb with each ID and record in a change list or join snapshot.
function Kit.EachRecord(cb: (any, any) -> ()): (any) -> ()
	return function(list)
		if type(list) ~= "table" then
			return
		end
		for _, rec in list do
			cb(if type(rec) == "table" then rec.id else nil, rec)
		end
	end
end

-- Returns the buffer size for an inventory that could exceed a library's retained
-- memory limit as a client-supplied list.

function Kit.InventoryBytesMax(maxItems: number): number
	return 8 + maxItems * (7 + 16)
end

function Kit.EncodeInventory(value): buffer
	local items = value.items
	local n = #items
	local size = 8
	for i = 1, n do
		size += 7 + #items[i].name
	end
	local b = buffer.create(size)
	buffer.writeu16(b, 0, value.rev)
	buffer.writeu32(b, 2, value.gold)
	buffer.writeu16(b, 6, n)
	local o = 8
	for i = 1, n do
		local item = items[i]
		local name = item.name
		buffer.writeu16(b, o, item.id)
		buffer.writeu16(b, o + 2, item.count)
		buffer.writeu8(b, o + 4, item.rarity)
		buffer.writeu8(b, o + 5, if item.equipped then 1 else 0)
		buffer.writeu8(b, o + 6, #name)
		buffer.writestring(b, o + 7, name)
		o += 7 + #name
	end
	return b
end

--- Rejects reads past the buffer, more than maxItems records, names over 16 bytes or
--- trailing bytes.
function Kit.DecodeInventory(b: buffer, maxItems: number)
	local len = buffer.len(b)
	local n = buffer.readu16(b, 6)
	assert(n <= maxItems, "too many items")
	local items = table.create(n)
	local o = 8
	for i = 1, n do
		local nameLen = buffer.readu8(b, o + 6)
		assert(nameLen <= 16, "name too long")
		local flag = buffer.readu8(b, o + 5)
		assert(flag <= 1, "bad boolean")
		items[i] = {
			id = buffer.readu16(b, o),
			count = buffer.readu16(b, o + 2),
			rarity = buffer.readu8(b, o + 4),
			equipped = flag == 1,
			name = buffer.readstring(b, o + 7, nameLen),
		}
		o += 7 + nameLen
	end
	assert(o == len, "trailing bytes")
	return { rev = buffer.readu16(b, 0), gold = buffer.readu32(b, 2), items = items }
end

--- Some libraries disable protections in Studio. In Studio only, add a note to each
--- Attack scenario so readers know what differs on a live server.
function Kit.StudioSecurityNote(notes: { [string]: string }, text: string)
	if not game:GetService("RunService"):IsStudio() then
		return
	end
	local Scenarios = require(script.Parent.Scenarios) :: any
	for _, scen in Scenarios.List do
		if scen.Direction == "Attack" then
			local note = notes[scen.Id]
			if note == nil or note == "" then
				notes[scen.Id] = text
			elseif not string.find(note, text, 1, true) then
				notes[scen.Id] = `{note}; {text}`
			end
		end
	end
end

return Kit
