--!nocheck
-- The headless simulator uses these signals and connections in place of RBXScriptSignal
-- and RBXScriptConnection.

local Scheduler = require("./Scheduler")

local Signal = {}
Signal.__index = Signal

local Connection = {}
Connection.__index = Connection

function Connection:Disconnect()
	if not self.Connected then
		return
	end
	self.Connected = false
	self._fn = nil
	local list = self._signal._conns
	local i = table.find(list, self)
	if i then
		table.remove(list, i)
	end
end
Connection.disconnect = Connection.Disconnect

--- Remote events queue while nobody listens. The optional onConnect callback runs after
--- each connection to flush the queue.
function Signal.new(name: string?, onConnect: ((any) -> ())?)
	return setmetatable({ _conns = {}, _name = name or "Signal", _onConnect = onConnect }, Signal)
end

function Signal.isSignal(v: any): boolean
	return type(v) == "table" and getmetatable(v) == Signal
end

function Signal.isConnection(v: any): boolean
	return type(v) == "table" and getmetatable(v) == Connection
end

function Signal:Connect(fn)
	assert(type(fn) == "function", "Attempt to connect failed: Passed value is not a function")
	local conn = setmetatable({ Connected = true, _fn = fn, _signal = self }, Connection)
	table.insert(self._conns, conn)
	if self._onConnect then
		self._onConnect(self)
	end
	return conn
end
Signal.ConnectParallel = Signal.Connect

function Signal:Once(fn)
	local conn
	conn = self:Connect(function(...)
		conn:Disconnect()
		fn(...)
	end)
	return conn
end

function Signal:Wait()
	local thread = coroutine.running()
	local conn
	conn = self:Connect(function(...)
		conn:Disconnect()
		Scheduler.resume(thread, ...)
	end)
	return coroutine.yield()
end

function Signal:Fire(...)
	local n = #self._conns
	if n == 0 then
		return
	end
	local snapshot = table.clone(self._conns)
	if self._newestFirst then
		for i = n, 1, -1 do
			local conn = snapshot[i]
			if conn.Connected then
				Scheduler.spawn(conn._fn, ...)
			end
		end
		return
	end
	for _, conn in snapshot do
		if conn.Connected then
			Scheduler.spawn(conn._fn, ...)
		end
	end
end

-- The copies are made before any handler runs.
function Signal:FireCopies(copy: (any) -> any, ...)
	if #self._conns == 0 then
		return
	end
	local snapshot = table.clone(self._conns)
	local n = select("#", ...)
	local args = table.pack(...)
	local perConn = table.create(#snapshot)
	for i in snapshot do
		if i == 1 then
			perConn[i] = args
		else
			local own = table.create(n)
			for j = 1, n do
				own[j] = copy(args[j])
			end
			perConn[i] = own
		end
	end
	for i, conn in snapshot do
		if conn.Connected then
			Scheduler.spawn(conn._fn, table.unpack(perConn[i], 1, n))
		end
	end
end

-- Skip connections removed before their turn.
function Signal:DeferCopies(copy: (any) -> any, newestFirst: boolean, ...)
	if #self._conns == 0 then
		return
	end
	local snapshot = table.clone(self._conns)
	local n = select("#", ...)
	local args = table.pack(...)
	local m = #snapshot
	for k = 1, m do
		local conn = snapshot[if newestFirst then m - k + 1 else k]
		local own = args
		if k > 1 then
			own = table.create(n)
			for j = 1, n do
				own[j] = copy(args[j])
			end
		end
		Scheduler.defer(function()
			if conn.Connected then
				conn._fn(table.unpack(own, 1, n))
			end
		end)
	end
end

function Signal:HasConnections(): boolean
	return #self._conns > 0
end

-- Destroying an Instance disconnects all its signal handlers.
function Signal:DisconnectAll()
	for _, conn in self._conns do
		conn.Connected = false
		conn._fn = nil
	end
	self._conns = {}
end

return Signal
