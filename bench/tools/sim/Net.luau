--!nocheck
-- Replicates instances and delivers remote calls between simulated peers. Each
-- direction queues sends for delivery on the next frame.

local Scheduler = require("./Scheduler")
local World = require("./World")

local Net = {}
Net.__index = Net

local CALL_OVERHEAD = 9
local C2S_EXTRA = 5
local PACKET_BYTES = 1200
local RESEND_MS = 33

local function sizeOf(v: any, depth: number?): number
	local d = depth or 0
	local t = type(v)
	if t == "nil" then
		return 1
	elseif t == "boolean" then
		return 2
	elseif t == "number" then
		return 9
	elseif t == "string" then
		return 2 + #v
	elseif t == "buffer" then
		return 2 + buffer.len(v)
	elseif t == "vector" then
		return 13
	elseif t == "table" and getmetatable(v) == World.InstanceHandleMT then
		return 17
	elseif t == "table" then
		if d > 32 then
			return 0
		end
		local n = 2
		for k, x in v do
			n += sizeOf(k, d + 1) + sizeOf(x, d + 1)
		end
		return n
	end
	return 17
end
Net.sizeOf = sizeOf

function Net.new(server)
	local self = setmetatable({}, Net)
	self.server = server
	self.clients = {} :: { any }
	self.toClient = {}
	self.toServer = {}
	self.pinned = {}
	self.serverQueue = {}
	self.clientQueues = {}
	self.pendingServerEvents = setmetatable({}, { __mode = "k" })
	self.pendingClientEvents = {}
	self.pendingInvokes = setmetatable({}, { __mode = "k" })
	self.playerOf = {}
	self.clientOfPlayer = {}
	self.bytes = {}
	self.dropped = 0
	self.warned = {}
	self.idleProbe = false
	self.idleFires = {}
	-- The live meter settles over seconds. --stats-alpha sets the smoothing per frame.
	self.statsAlpha = 0.25
	-- The --server-recv-zero option models a missing receive meter that always reads
	-- zero.
	self.serverRecvZero = false
	self:_bindWorld(server)
	server.onReplicate = function(op, inst, ...)
		self:_onReplicate(op, inst, ...)
	end
	return self
end

-- During the idle probe, count every fire by remote.
function Net:_noteFire(W, remote)
	if not self.idleProbe then
		return
	end
	local name = W.fullName(remote)
	local lib = W.state[remote] and W.state[remote].attrs.BenchLib
	local key = (if lib then "[" .. tostring(lib) .. "] " else "")
		.. name
		.. (if W == self.server then " (server->client)" else " (client->server)")
	self.idleFires[key] = (self.idleFires[key] or 0) + 1
end

function Net:_count(W, field: string, n: number)
	local b = self.bytes[W]
	if not b then
		b = { send = 0, recv = 0, rateS = 0, rateR = 0 }
		self.bytes[W] = b
	end
	b[field] += n
end

function Net:_warnOnce(key: string, msg: string)
	if not self.warned[key] then
		self.warned[key] = true
		print("[sim net] " .. msg)
	end
end

function Net:addClient(clientWorld)
	table.insert(self.clients, clientWorld)
	self.toClient[clientWorld] = setmetatable({}, { __mode = "k" })
	self.toServer[clientWorld] = setmetatable({}, { __mode = "k" })
	self.pinned[clientWorld] = {}
	self.clientQueues[clientWorld] = {}
	self.pendingClientEvents[clientWorld] = setmetatable({}, { __mode = "k" })
	self:_bindWorld(clientWorld)
end

function Net:pair(clientWorld, serverInst, clientInst, pin: boolean?)
	self.toClient[clientWorld][serverInst] = clientInst
	self.toServer[clientWorld][clientInst] = serverInst
	if pin then
		self.pinned[clientWorld][serverInst] = true
	end
end

function Net:bindPlayer(clientWorld, serverPlayer, clientPlayer)
	self:pair(clientWorld, serverPlayer, clientPlayer, true)
	self.playerOf[clientWorld] = serverPlayer
	self.clientOfPlayer[serverPlayer] = clientWorld
end

local function without(list, drop: (any) -> boolean)
	local keep = {}
	for _, item in list do
		if not drop(item) then
			table.insert(keep, item)
		end
	end
	return keep
end

function Net:removeClient(client)
	local i = table.find(self.clients, client)
	if i then
		table.remove(self.clients, i)
	end
	local player = self.playerOf[client]
	self.playerOf[client] = nil
	if player then
		self.clientOfPlayer[player] = nil
	end
	self.toClient[client] = nil
	self.toServer[client] = nil
	self.pinned[client] = nil
	self.clientQueues[client] = nil
	self.pendingClientEvents[client] = nil
	self.bytes[client] = nil
	if self.pipes then
		self.pipes[client] = nil
		self.inflightS2C[client] = nil
		self.inflightC2S = without(self.inflightC2S, function(item)
			return item.from == client
		end)
	end
	self.serverQueue = without(self.serverQueue, function(item)
		return item.from == client
	end)
	for remote, pend in self.pendingServerEvents do
		self.pendingServerEvents[remote] = without(pend, function(p)
			return p.player == player
		end)
	end
	for remote, pend in self.pendingInvokes do
		self.pendingInvokes[remote] = without(pend, function(item)
			return item.from == client
		end)
	end
	if player then
		for _, other in self.clients do
			local copy = self.toClient[other][player]
			if copy then
				self.toServer[other][copy] = nil
			end
			self.toClient[other][player] = nil
			self.pinned[other][player] = nil
		end
	end
end

function Net:mirrorClient(client)
	local server = self.server
	for name in World.REPLICATED do
		local sSvc = server.getService(name)
		local cSvc = client.getService(name)
		self:pair(client, sSvc, cSvc, true)
		for _, child in server.state[sSvc].children do
			local cs = server.state[child]
			if name == "Workspace" and (cs.ClassName == "Camera" or cs.ClassName == "Terrain") then
				continue
			end
			if not self.toClient[client][child] then
				client.rawSetParent(self:_buildDetached(client, child), cSvc)
			end
		end
	end
	for _, name in { "Players", "Workspace", "ReplicatedStorage" } do
		self:pair(client, server.getService(name), client.getService(name), true)
	end
end

local function snapshot(fromWorld, v: any, depth: number?)
	local t = type(v)
	local d = depth or 0
	if t == "userdata" and fromWorld.state[v] then
		return { __simInstance = v }
	elseif t == "table" and getmetatable(v) == World.InstanceHandleMT then
		return { __simHandle = true, inst = snapshot(fromWorld, rawget(v, "_inst"), d + 1) }
	elseif t == "table" then
		if d > 64 then
			error("cyclic table passed to a remote")
		end
		local out = {}
		for k, x in v do
			local tk = type(k)
			if tk == "string" or tk == "number" then
				out[k] = snapshot(fromWorld, x, d + 1)
			end
		end
		return out
	elseif t == "buffer" then
		local copy = buffer.create(buffer.len(v))
		buffer.copy(copy, 0, v)
		return copy
	elseif t == "function" or t == "thread" then
		return nil
	end
	return v
end

local function materialize(map, v: any)
	if type(v) == "table" then
		local ref = rawget(v, "__simInstance")
		if ref ~= nil then
			return map[ref]
		end
		if rawget(v, "__simHandle") then
			return World.newInstanceHandle(materialize(map, rawget(v, "inst")))
		end
		for k, x in v do
			v[k] = materialize(map, x)
		end
	end
	return v
end

local function packArgs(fromWorld, args)
	local out = { n = args.n }
	local bytes = 0
	for i = 1, args.n do
		out[i] = snapshot(fromWorld, args[i])
		bytes += sizeOf(args[i])
	end
	return out, bytes
end

-- Each connection gets a separate copy of the delivered value. The snapshot already has
-- no cycles or metatables.
local function copyArg(v: any): any
	local t = type(v)
	if t == "table" and getmetatable(v) == World.InstanceHandleMT then
		return v
	elseif t == "table" then
		local out = {}
		for k, x in v do
			out[k] = copyArg(x)
		end
		return out
	elseif t == "buffer" then
		local copy = buffer.create(buffer.len(v))
		buffer.copy(copy, 0, v)
		return copy
	end
	return v
end

local function unpackArgs(map, args)
	for i = 1, args.n do
		args[i] = materialize(map, args[i])
	end
	return args
end

function Net:_bindWorld(W)
	local net = self
	W.net = {
		fireServer = function(world, remote, args)
			net:_noteFire(world, remote)
			if net.toServer[world] == nil then
				return
			end
			local serverRemote = net.toServer[world][remote]
			if not serverRemote then
				net:_warnOnce(
					"fs:" .. world.fullName(remote),
					"FireServer on a remote the server does not know: " .. world.fullName(remote)
				)
				return
			end
			local packed, bytes = packArgs(world, args)
			bytes += CALL_OVERHEAD + C2S_EXTRA
			net:_count(world, "send", bytes)
			table.insert(
				net.serverQueue,
				{ kind = "event", from = world, remote = serverRemote, args = packed, bytes = bytes }
			)
		end,
		fireClient = function(world, remote, player, args)
			net:_noteFire(world, remote)
			local client = net.clientOfPlayer[player]
			if not client then
				return
			end
			local packed, bytes = packArgs(world, args)
			bytes += CALL_OVERHEAD
			net:_count(world, "send", bytes)
			table.insert(net.clientQueues[client], { kind = "event", remote = remote, args = packed, bytes = bytes })
		end,
		fireAllClients = function(world, remote, args)
			net:_noteFire(world, remote)
			for _, client in net.clients do
				local packed, bytes = packArgs(world, args)
				bytes += CALL_OVERHEAD
				net:_count(world, "send", bytes)
				table.insert(
					net.clientQueues[client],
					{ kind = "event", remote = remote, args = packed, bytes = bytes }
				)
			end
		end,
		invokeServer = function(world, remote, args)
			if net.toServer[world] == nil then
				return coroutine.yield() -- a departed client: never answered
			end
			local serverRemote = net.toServer[world][remote]
			if not serverRemote then
				error("InvokeServer on a remote the server does not know: " .. world.fullName(remote), 2)
			end
			local packed, bytes = packArgs(world, args)
			bytes += CALL_OVERHEAD + C2S_EXTRA
			net:_count(world, "send", bytes)
			local thread = coroutine.running()
			table.insert(
				net.serverQueue,
				{ kind = "invoke", from = world, remote = serverRemote, args = packed, thread = thread, bytes = bytes }
			)
			local reply = coroutine.yield()
			if not reply.ok then
				error(reply.err, 2)
			end
			return table.unpack(reply.values, 1, reply.values.n)
		end,
		invokeClient = function(world, remote, player, args)
			local client = net.clientOfPlayer[player]
			if not client then
				error("InvokeClient: player has no client", 2)
			end
			local packed, bytes = packArgs(world, args)
			bytes += CALL_OVERHEAD
			net:_count(world, "send", bytes)
			local thread = coroutine.running()
			table.insert(
				net.clientQueues[client],
				{ kind = "invokeClient", remote = remote, args = packed, thread = thread, bytes = bytes }
			)
			local reply = coroutine.yield()
			if not reply.ok then
				error(reply.err, 2)
			end
			return table.unpack(reply.values, 1, reply.values.n)
		end,
		onListen = function(world, remote, signalName)
			if world == net.server then
				local pending = net.pendingServerEvents[remote]
				if pending and signalName == "OnServerEvent" then
					net.pendingServerEvents[remote] = nil
					for _, p in pending do
						Scheduler.defer(function()
							world
								.signal(remote, "OnServerEvent")
								:FireCopies(copyArg, p.player, table.unpack(p.args, 1, p.args.n))
						end)
					end
				end
			elseif net.pendingClientEvents[world] then
				local pending = net.pendingClientEvents[world][remote]
				if pending and signalName == "OnClientEvent" then
					net.pendingClientEvents[world][remote] = nil
					for _, args in pending do
						Scheduler.defer(function()
							world.signal(remote, "OnClientEvent"):FireCopies(copyArg, table.unpack(args, 1, args.n))
						end)
					end
				end
			end
		end,
		ping = function(world, player)
			return net:pingOf(world, player)
		end,
		onInvokeSet = function(world, remote)
			if world ~= net.server then
				return
			end
			local pending = net.pendingInvokes[remote]
			if pending then
				net.pendingInvokes[remote] = nil
				for _, item in pending do
					net:_runInvoke(item)
				end
			end
		end,
	}
end

function Net:_runInvoke(item)
	local server = self.server
	local cb = server.state[item.remote].props.OnServerInvoke
	if not cb then
		self.pendingInvokes[item.remote] = self.pendingInvokes[item.remote] or {}
		table.insert(self.pendingInvokes[item.remote], item)
		return
	end
	local client = item.from
	local player = self.playerOf[client]
	local args = unpackArgs(self:_mapToServer(client), item.args)
	Scheduler.spawn(function()
		local results = table.pack(pcall(cb, player, table.unpack(args, 1, args.n)))
		local reply
		if results[1] then
			local values = { n = results.n - 1 }
			local bytes = CALL_OVERHEAD
			for i = 2, results.n do
				values[i - 1] = snapshot(server, results[i])
				bytes += sizeOf(results[i])
			end
			reply = { ok = true, values = values }
			self:_count(server, "send", bytes)
			-- Leaving removes the client queue even if a delivery is pending.
			if self.clientQueues[client] then
				table.insert(
					self.clientQueues[client],
					{ kind = "reply", thread = item.thread, reply = reply, bytes = bytes }
				)
			end
		elseif self.clientQueues[client] then
			reply = { ok = false, err = tostring(results[2]) }
			table.insert(
				self.clientQueues[client],
				{ kind = "reply", thread = item.thread, reply = reply, bytes = CALL_OVERHEAD }
			)
		end
	end)
end

function Net:_mapToServer(client)
	return self.toServer[client]
end

function Net:_onReplicate(op: string, inst, ...)
	local args = table.pack(...)
	for _, client in self.clients do
		table.insert(self.clientQueues[client], { kind = "repl", op = op, inst = inst, args = args, bytes = 0 })
	end
end

function Net:_isReplicated(serverInst): boolean
	local server = self.server
	local cur = serverInst
	while cur do
		local s = server.state[cur]
		if not s then
			return false
		end
		local parent = s.Parent
		if parent == server.game then
			return World.REPLICATED[s.Name] == true
		end
		cur = parent
	end
	return false
end

function Net:_ensureMirror(client, serverInst)
	local map = self.toClient[client]
	local existing = map[serverInst]
	if existing then
		return existing
	end
	local server = self.server
	local s = server.state[serverInst]
	if not s or not s.Parent or not self:_isReplicated(serverInst) then
		return nil
	end
	local parentMirror = self:_ensureMirror(client, s.Parent)
	if not parentMirror then
		return nil
	end
	local built = map[serverInst]
	if built then
		return built
	end
	local mirror = client.new(s.ClassName)
	local ms = client.state[mirror]
	ms.Name = s.Name
	for k, v in s.attrs do
		ms.attrs[k] = v
	end
	for t in s.tags do
		ms.tags[t] = true
		client.tagged[t] = client.tagged[t] or {}
		table.insert(client.tagged[t], mirror)
	end
	if s.props.Value ~= nil then
		local v = s.props.Value
		ms.props.Value = if v ~= nil and server.state[v] then (map[v] or false) else v
	end
	if s.props.Source ~= nil then
		ms.props.Source = s.props.Source
	end
	self:pair(client, serverInst, mirror)
	-- Copy children first so ChildAdded and WaitForChild see a complete subtree.
	for _, child in s.children do
		local cs = server.state[child]
		if cs and not map[child] then
			local cm = self:_buildDetached(client, child)
			client.rawSetParent(cm, mirror)
		end
	end
	client.rawSetParent(mirror, parentMirror)
	return mirror
end

function Net:_buildDetached(client, serverInst)
	local server = self.server
	local map = self.toClient[client]
	local s = server.state[serverInst]
	local mirror = client.new(s.ClassName)
	local ms = client.state[mirror]
	ms.Name = s.Name
	for k, v in s.attrs do
		ms.attrs[k] = v
	end
	for t in s.tags do
		ms.tags[t] = true
		client.tagged[t] = client.tagged[t] or {}
		table.insert(client.tagged[t], mirror)
	end
	if s.props.Value ~= nil then
		local v = s.props.Value
		ms.props.Value = if v ~= nil and server.state[v] then (map[v] or false) else v
	end
	if s.props.Source ~= nil then
		ms.props.Source = s.props.Source
	end
	self:pair(client, serverInst, mirror)
	for _, child in s.children do
		if not map[child] then
			local cm = self:_buildDetached(client, child)
			client.rawSetParent(cm, mirror)
		end
	end
	return mirror
end

function Net:_applyRepl(client, item)
	local map = self.toClient[client]
	local inst = item.inst
	local op = item.op
	local args = item.args
	if op == "parent" then
		if self.pinned[client][inst] then
			return
		end
		local mirror = map[inst]
		local server = self.server
		local s = server.state[inst]
		if s and s.Parent and self:_isReplicated(inst) then
			if mirror then
				local pm = self:_ensureMirror(client, s.Parent)
				if pm and client.state[mirror] and not client.state[mirror].destroyed then
					client.rawSetParent(mirror, pm)
				end
			else
				self:_ensureMirror(client, inst)
			end
		elseif mirror then
			if client.state[mirror] and not client.state[mirror].destroyed then
				client.methods.Destroy(mirror)
			end
			map[inst] = nil
		end
	elseif op == "destroy" then
		local mirror = map[inst]
		if mirror and not self.pinned[client][inst] then
			if client.state[mirror] and not client.state[mirror].destroyed then
				client.methods.Destroy(mirror)
			end
			map[inst] = nil
		end
	else
		local mirror = map[inst]
		if not mirror then
			return
		end
		if op == "attr" then
			client.methods.SetAttribute(mirror, args[1], args[2])
		elseif op == "name" then
			client.state[mirror].Name = args[1]
		elseif op == "prop" then
			local v = args[2]
			if self.server.state[v] then
				v = map[v]
			end
			mirror[args[1]] = v
		elseif op == "tag" then
			client.methods.AddTag(mirror, args[1])
		elseif op == "untag" then
			client.methods.RemoveTag(mirror, args[1])
		end
	end
end

function Net:setConditions(c)
	for _, dir in { "S2C", "C2S" } do
		-- Reliable loss retries until delivery. A loss rate of 100% would never finish.
		assert(c[dir].Loss >= 0 and c[dir].Loss < 100, "Net:setConditions: Loss is a percent from 0 to below 100")
	end
	self.conditions = c
	self.netSeed = 20261027
	self.pipes = {}
	self.inflightS2C = {}
	self.inflightC2S = {}
	self.netSeq = 0
	self.netStats = { Batches = 0, Packets = 0, LostReliable = 0, LostUnreliable = 0, DroppedItems = 0, Reordered = 0 }
end

function Net:pingOf(_world, _player): number
	local c = self.conditions
	if not c then
		return 0
	end
	return (c.S2C.Delay + c.C2S.Delay + (c.S2C.Jitter + c.C2S.Jitter) / 2) / 1000
end

-- A fixed Park-Miller seed makes repeated runs draw the same jitter and losses.
function Net:_rand(): number
	self.netSeed = self.netSeed * 16807 % 2147483647
	return self.netSeed / 2147483647
end

function Net:_unreliable(item): boolean
	if item.kind ~= "event" then
		return false
	end
	local s = self.server.state[item.remote]
	return s ~= nil and s.ClassName == "UnreliableRemoteEvent"
end

-- Schedule one frame of sends in order for this connection and direction. Set arrival
-- times and omit unreliable items in lost packets.
function Net:_schedule(items, client, dir: string, now: number)
	if #items == 0 then
		return items
	end
	local c = self.conditions
	local d = c[dir]
	local pipes = self.pipes[client]
	if not pipes then
		pipes = { S2C = { wire = 0, rel = 0 }, C2S = { wire = 0, rel = 0 } }
		self.pipes[client] = pipes
	end
	local pipe = pipes[dir]
	local stats = self.netStats
	stats.Batches += 1
	local base = math.max(now + (d.Delay + d.Jitter * self:_rand()) / 1000 + c.Lag, pipe.wire)
	pipe.wire = base
	local loss = d.Loss / 100
	local resend = (c.S2C.Delay + c.C2S.Delay + d.Jitter + RESEND_MS) / 1000
	-- Both packets track bytes used. The reliable one tracks arrival time and the
	-- unreliable one tracks loss.
	local rel = { used = 0, open = false, at = base }
	local unrel = { used = 0, open = false, lost = false }
	local out = {}
	for _, item in items do
		self.netSeq += 1
		item.seq = self.netSeq
		local reliable = not self:_unreliable(item)
		local pk = if reliable then rel else unrel
		local bytes = item.bytes or 0
		if not pk.open or pk.used + bytes > PACKET_BYTES then
			local n = math.max(1, math.ceil(bytes / PACKET_BYTES))
			pk.open, pk.used = true, bytes - (n - 1) * PACKET_BYTES
			if reliable then
				pk.at = base
			else
				pk.lost = false
			end
			for _ = 1, n do
				stats.Packets += 1
				if reliable then
					local at = base
					while self:_rand() < loss do
						stats.LostReliable += 1
						at += resend
					end
					pk.at = math.max(pk.at, at)
				elseif self:_rand() < loss then
					stats.LostUnreliable += 1
					pk.lost = true
				end
			end
		else
			pk.used += bytes
		end
		if reliable then
			-- A reliable item must never overtake the previous one.
			item.at = math.max(pk.at, pipe.rel)
			pipe.rel = item.at
			table.insert(out, item)
		elseif pk.lost then
			stats.DroppedItems += 1
		else
			item.at = base
			local reorder = self.reorder
			if reorder and dir == "S2C" and self:_rand() * 100 < reorder.Pct then
				item.at += reorder.Hold
				stats.Reordered += 1
			end
			table.insert(out, item)
		end
	end
	return out
end

local function byArrival(a, b)
	if a.at ~= b.at then
		return a.at < b.at
	end
	return a.seq < b.seq
end

function Net:_arrive(queue, client, dir: string)
	if not self.conditions then
		return queue
	end
	local now = Scheduler.now
	local inflight
	if dir == "S2C" then
		inflight = self.inflightS2C[client] or {}
		for _, item in self:_schedule(queue, client, dir, now) do
			table.insert(inflight, item)
		end
	else
		inflight = self.inflightC2S
		local byClient, order = {}, {}
		for _, item in queue do
			local from = item.from
			if not byClient[from] then
				byClient[from] = {}
				table.insert(order, from)
			end
			table.insert(byClient[from], item)
		end
		for _, from in order do
			for _, item in self:_schedule(byClient[from], from, dir, now) do
				table.insert(inflight, item)
			end
		end
	end
	local due, kept = {}, {}
	for _, item in inflight do
		table.insert(if item.at <= now then due else kept, item)
	end
	if dir == "S2C" then
		self.inflightS2C[client] = kept
	else
		self.inflightC2S = kept
	end
	table.sort(due, byArrival)
	return due
end

function Net:deliver()
	local live = self.liveOrder == true
	local serverQueue = nil
	if live then
		serverQueue = self.serverQueue
		self.serverQueue = {}
	end
	for _, client in self.clients do
		local queue = self.clientQueues[client]
		self.clientQueues[client] = {}
		queue = self:_arrive(queue, client, "S2C")
		local map = self.toClient[client]
		for _, item in queue do
			if item.kind == "repl" then
				self:_applyRepl(client, item)
			elseif item.kind == "event" then
				self:_count(client, "recv", item.bytes)
				local remote = map[item.remote]
				if not remote then
					self.dropped += 1
					self:_warnOnce(
						"nomirror:" .. self.server.fullName(item.remote),
						"event for a remote the client does not have: " .. self.server.fullName(item.remote)
					)
				else
					local args = unpackArgs(map, item.args)
					local sig = client.signal(remote, "OnClientEvent")
					if sig:HasConnections() then
						if live then
							sig:DeferCopies(copyArg, true, table.unpack(args, 1, args.n))
						else
							sig:FireCopies(copyArg, table.unpack(args, 1, args.n))
						end
					else
						local pend = self.pendingClientEvents[client]
						pend[remote] = pend[remote] or {}
						if #pend[remote] < 256 then
							table.insert(pend[remote], args)
						else
							self.dropped += 1
						end
					end
				end
			elseif item.kind == "reply" then
				self:_count(client, "recv", item.bytes)
				local reply = item.reply
				if reply.ok then
					unpackArgs(map, reply.values)
				end
				Scheduler.resume(item.thread, reply)
			elseif item.kind == "invokeClient" then
				local remote = map[item.remote]
				local cb = remote and client.state[remote].props.OnClientInvoke
				local args = unpackArgs(map, item.args)
				local thread = item.thread
				Scheduler.spawn(function()
					local reply
					if not cb then
						reply = { ok = false, err = "OnClientInvoke is not set" }
					else
						local r = table.pack(pcall(cb, table.unpack(args, 1, args.n)))
						if r[1] then
							local values = { n = r.n - 1 }
							for i = 2, r.n do
								values[i - 1] = snapshot(client, r[i])
							end
							reply = { ok = true, values = values }
						else
							reply = { ok = false, err = tostring(r[2]) }
						end
					end
					-- Leaving removes the queue to the server too.
					if self.toServer[client] then
						table.insert(self.serverQueue, {
							kind = "clientReply",
							from = client,
							thread = thread,
							reply = reply,
							bytes = CALL_OVERHEAD,
						})
					end
				end)
			end
		end
		if live then
			Scheduler.runDeferred()
		end
	end
	local queue = serverQueue
	if not live then
		queue = self.serverQueue
		self.serverQueue = {}
	end
	queue = self:_arrive(queue, nil, "C2S")
	local server = self.server
	for _, item in queue do
		self:_count(server, "recv", item.bytes or 0)
		if item.kind == "event" then
			local client = item.from
			local player = self.playerOf[client]
			if player and server.state[player] and server.state[player].Parent then
				local args = unpackArgs(self.toServer[client], item.args)
				local sig = server.signal(item.remote, "OnServerEvent")
				if sig:HasConnections() then
					if live then
						sig:DeferCopies(copyArg, true, player, table.unpack(args, 1, args.n))
					else
						sig:FireCopies(copyArg, player, table.unpack(args, 1, args.n))
					end
				else
					self.pendingServerEvents[item.remote] = self.pendingServerEvents[item.remote] or {}
					local pend = self.pendingServerEvents[item.remote]
					if #pend < 256 then
						table.insert(pend, { player = player, args = args })
					else
						self.dropped += 1
					end
				end
			end
		elseif item.kind == "invoke" then
			self:_runInvoke(item)
		elseif item.kind == "clientReply" then
			local reply = item.reply
			if reply.ok then
				unpackArgs(self.toServer[item.from], reply.values)
			end
			Scheduler.resume(item.thread, reply)
		end
	end
	if live then
		Scheduler.runDeferred()
	end
end

-- Updates each world's Stats.Data*Kbps stand-in (smoothed kilobytes per second).
function Net:endFrame(dt: number)
	local worlds = { self.server }
	for _, c in self.clients do
		table.insert(worlds, c)
	end
	for _, W in worlds do
		local b = self.bytes[W]
		if not b then
			b = { send = 0, recv = 0, rateS = 0, rateR = 0 }
			self.bytes[W] = b
		end
		local alpha = self.statsAlpha
		b.rateS = b.rateS + alpha * (b.send / dt / 1000 - b.rateS)
		b.rateR = b.rateR + alpha * (b.recv / dt / 1000 - b.rateR)
		b.send, b.recv = 0, 0
		local sp = W.state[W.stats].props
		sp.DataSendKbps = b.rateS
		sp.DataReceiveKbps = if W == self.server and self.serverRecvZero then 0 else b.rateR
	end
end

return Net
