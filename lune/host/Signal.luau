--!nonstrict
-- Emulates immediate and deferred Roblox signal delivery in the test host.
local task = require("@lune/task")

return function(H)
	local Signal = {}
	Signal.__index = Signal

	local Connection = {}
	Connection.__index = Connection

	H.SignalBehavior = "Deferred"

	local queue = {} -- array of { fn, n, ...args } records
	local head = 1
	local drainScheduled = false
	local MAX_DRAIN = 1000000

	local function runHandler(record)
		local connection = record.connection
		if connection ~= nil and not connection.Connected then
			return
		end
		task.spawn(record.fn, table.unpack(record.args, 1, record.args.n))
	end

	--- Runs every queued deferred handler, including handlers queued by those handlers.
	function H.FlushDeferred()
		local ran = 0
		while head <= #queue do
			local record = queue[head]
			-- With nil here, a handler could overwrite the front of an empty queue when
			-- it fires another signal.
			queue[head] = false
			head += 1
			ran += 1
			if ran > MAX_DRAIN then
				queue = {}
				head = 1
				error("Signet host: deferred event queue did not settle (an event handler re-fires itself?)", 2)
			end
			runHandler(record)
		end
		queue = {}
		head = 1
		drainScheduled = false
	end

	local function schedule(record)
		table.insert(queue, record)
		if not drainScheduled then
			drainScheduled = true
			task.defer(function()
				if drainScheduled then
					H.FlushDeferred()
				end
			end)
		end
	end
	H.ScheduleDeferred = function(fn, ...)
		schedule({ fn = fn, args = table.pack(...) })
	end

	function Signal.new(name: string?)
		return setmetatable({
			[H.DT] = "RBXScriptSignal",
			_name = name or "Signal",
			_connections = {},
		}, Signal)
	end

	function Connection:Disconnect()
		if not self.Connected then
			return
		end
		self.Connected = false
		local list = self._signal._connections
		local index = table.find(list, self)
		if index then
			table.remove(list, index)
		end
	end
	Connection.disconnect = Connection.Disconnect

	local function connect(self, fn, once)
		if type(fn) ~= "function" then
			error(`Attempt to connect failed: Passed value is not a function`, 3)
		end
		local connection = setmetatable({
			[H.DT] = "RBXScriptConnection",
			Connected = true,
			_signal = self,
			_fn = fn,
			_once = once,
		}, Connection)
		table.insert(self._connections, connection)
		return connection
	end

	function Signal:Connect(fn)
		return connect(self, fn, false)
	end
	Signal.connect = Signal.Connect
	Signal.ConnectParallel = Signal.Connect

	function Signal:Once(fn)
		return connect(self, fn, true)
	end

	function Signal:Wait()
		local thread = coroutine.running()
		local connection
		connection = connect(self, function(...)
			connection:Disconnect()
			task.spawn(thread, ...)
		end, false)
		return coroutine.yield()
	end
	Signal.wait = Signal.Wait

	--- Fires a signal from the host. Game scripts cannot fire engine signals.
	function Signal:Fire(...)
		local list = self._connections
		if #list == 0 then
			return
		end
		local snapshot = table.clone(list)
		local args = table.pack(...)
		local immediate = H.SignalBehavior == "Immediate"
		for _, connection in snapshot do
			if not connection.Connected then
				continue
			end
			local fn = connection._fn
			if connection._once then
				connection:Disconnect()
				-- A Once handler that was disconnected by firing still runs this time.
				if immediate then
					task.spawn(fn, table.unpack(args, 1, args.n))
				else
					schedule({ fn = fn, args = args })
				end
			elseif immediate then
				task.spawn(fn, table.unpack(args, 1, args.n))
			else
				schedule({ fn = fn, args = args, connection = connection })
			end
		end
	end

	--- Disconnects all listeners as Instance:Destroy does for the instance's events.
	function Signal:DisconnectAll()
		for _, connection in table.clone(self._connections) do
			connection:Disconnect()
		end
	end

	function Signal:HasConnections(): boolean
		return #self._connections > 0
	end

	Signal.__tostring = function(self)
		return "Signal " .. self._name
	end
	Connection.__tostring = function()
		return "Connection"
	end

	H.Signal = Signal
	return Signal
end
