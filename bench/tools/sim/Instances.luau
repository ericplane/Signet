--!nocheck
-- Models Roblox instances and their hierarchy for one simulated world. Network
-- operations delegate to the world's transport.

local Scheduler = require("./Scheduler")
local Signal = require("./Signal")

local Instances = {}

local SUPER = {
	Folder = "Instance",
	Configuration = "Instance",
	PVInstance = "Instance",
	Model = "PVInstance",
	Actor = "Model",
	BasePart = "PVInstance",
	Part = "BasePart",
	Camera = "Instance",
	BaseRemoteEvent = "Instance",
	RemoteEvent = "BaseRemoteEvent",
	UnreliableRemoteEvent = "BaseRemoteEvent",
	RemoteFunction = "Instance",
	BindableEvent = "Instance",
	BindableFunction = "Instance",
	LuaSourceContainer = "Instance",
	ModuleScript = "LuaSourceContainer",
	BaseScript = "LuaSourceContainer",
	Script = "BaseScript",
	LocalScript = "Script",
	ValueBase = "Instance",
	StringValue = "ValueBase",
	IntValue = "ValueBase",
	NumberValue = "ValueBase",
	BoolValue = "ValueBase",
	ObjectValue = "ValueBase",
	Player = "Instance",
	BasePlayerGui = "Instance",
	PlayerGui = "BasePlayerGui",
	PlayerScripts = "Instance",
	Backpack = "Instance",
	PackageLink = "Instance",
	ServiceProvider = "Instance",
	DataModel = "ServiceProvider",
	WorldRoot = "Model",
	Workspace = "WorldRoot",
	StarterPlayerScripts = "Instance",
	StarterCharacterScripts = "Instance",
	LayerCollector = "GuiBase2d",
	GuiBase2d = "GuiBase",
	GuiBase = "Instance",
	ScreenGui = "LayerCollector",
	GuiObject = "GuiBase2d",
	Frame = "GuiObject",
	TextLabel = "GuiObject",
	TextButton = "GuiButton",
	GuiButton = "GuiObject",
	ScrollingFrame = "GuiObject",
	UIComponent = "Instance",
	UICorner = "UIComponent",
	UIPadding = "UIComponent",
	UIListLayout = "UIComponent",
}

local EVENTS = {
	ChildAdded = true,
	ChildRemoved = true,
	DescendantAdded = true,
	DescendantRemoving = true,
	AttributeChanged = true,
	Changed = true,
	AncestryChanged = true,
	Destroying = true,
}

local CLASS_EVENTS = {
	RemoteEvent = { OnServerEvent = true, OnClientEvent = true },
	UnreliableRemoteEvent = { OnServerEvent = true, OnClientEvent = true },
	BindableEvent = { Event = true },
	Players = { PlayerAdded = true, PlayerRemoving = true },
	RunService = {
		Heartbeat = true,
		PostSimulation = true,
		PreSimulation = true,
		Stepped = true,
		RenderStepped = true,
		PreRender = true,
		PreAnimation = true,
	},
	DataModel = { Loaded = true, Close = true },
	CollectionService = { TagAdded = true, TagRemoved = true },
	-- The simulator fires MessageOut for injected errors and for worlds with capture
	-- enabled.
	LogService = { MessageOut = true },
	StringValue = {},
	-- The GUI probe creates leaderboard rows with mouse handlers. The simulator never
	-- fires these events.
	TextButton = { Activated = true, MouseButton1Click = true, MouseEnter = true, MouseLeave = true },
}

local DEFAULT_PROPS = {
	Player = { UserId = 1, DisplayName = "Player", Character = false, Team = false, AccountAge = 1 },
	Workspace = { StreamingEnabled = false, SignalBehavior = "Deferred" },
	StringValue = { Value = "" },
	IntValue = { Value = 0 },
	NumberValue = { Value = 0 },
	BoolValue = { Value = false },
	ObjectValue = { Value = false },
	BindableFunction = {},
	RemoteFunction = {},
}

local FALSE_IS_NIL = { Character = true, Team = true, Value = true }

function Instances.isA(className: string, target: string): boolean
	local c = className
	while c do
		if c == target then
			return true
		end
		c = SUPER[c] or (if c ~= "Instance" then "Instance" else nil)
	end
	return target == "Instance"
end

function Instances.newWorld(label: string)
	local W = {
		label = label,
		state = setmetatable({}, { __mode = "k" }),
		services = {},
		net = nil,
		onReplicate = nil, -- (op, inst, ...) -> (), server worlds only
		idCounter = 0,
		tagged = {} :: { [string]: { any } },
	}
	local state = W.state
	local InstMT = {}
	W.InstMT = InstMT

	local function st(inst)
		return state[inst]
	end

	local function signal(inst, name: string)
		local s = st(inst)
		local sig = s.signals[name]
		if not sig then
			local onConnect = nil
			if name == "OnServerEvent" or name == "OnClientEvent" then
				onConnect = function()
					if W.net and W.net.onListen then
						W.net.onListen(W, inst, name)
					end
				end
			end
			sig = Signal.new(name, onConnect)
			s.signals[name] = sig
		end
		return sig
	end
	W.signal = signal

	local function fullName(inst): string
		local parts = {}
		local cur = inst
		while cur do
			local s = st(cur)
			if not s or s.ClassName == "DataModel" then
				break
			end
			table.insert(parts, 1, s.Name)
			cur = s.Parent
		end
		return table.concat(parts, ".")
	end
	W.fullName = fullName

	local function isDescendantOf(inst, ancestor): boolean
		local cur = st(inst).Parent
		while cur do
			if cur == ancestor then
				return true
			end
			cur = st(cur).Parent
		end
		return false
	end

	local function replicate(op: string, inst, ...)
		if W.onReplicate then
			W.onReplicate(op, inst, ...)
		end
	end

	local function fireDescendantAdded(ancestorStart, inst)
		local cur = ancestorStart
		while cur do
			local s = st(cur)
			if s.signals.DescendantAdded then
				s.signals.DescendantAdded:Fire(inst)
			end
			cur = s.Parent
		end
	end

	local function fireDescendantTree(parent, inst)
		fireDescendantAdded(parent, inst)
		for _, child in st(inst).children do
			fireDescendantTree(parent, child)
		end
	end

	local function setParent(inst, parent)
		local s = st(inst)
		if s.locked then
			error(`The Parent property of {s.Name} is locked`, 3)
		end
		if parent ~= nil and not st(parent) then
			error("Parent must be an Instance of this world", 3)
		end
		local old = s.Parent
		if old == parent then
			return
		end
		if old then
			local os_ = st(old)
			local i = table.find(os_.children, inst)
			if i then
				table.remove(os_.children, i)
			end
			if os_.signals.ChildRemoved then
				os_.signals.ChildRemoved:Fire(inst)
			end
		end
		s.Parent = parent
		if parent then
			local ps = st(parent)
			table.insert(ps.children, inst)
			local waiters = ps.waiters[s.Name]
			if waiters then
				ps.waiters[s.Name] = nil
				for _, w in waiters do
					if not w.done then
						w.done = true
						Scheduler.resume(w.thread, inst)
					end
				end
			end
			if ps.signals.ChildAdded then
				ps.signals.ChildAdded:Fire(inst)
			end
			fireDescendantTree(parent, inst)
		end
		if s.signals.AncestryChanged then
			s.signals.AncestryChanged:Fire(inst, parent)
		end
		replicate("parent", inst, parent)
	end

	local methods = {}

	function methods.FindFirstChild(self, name: string, recursive: boolean?)
		for _, c in st(self).children do
			if st(c).Name == name then
				return c
			end
		end
		if recursive then
			for _, c in st(self).children do
				local found = methods.FindFirstChild(c, name, true)
				if found then
					return found
				end
			end
		end
		return nil
	end

	function methods.FindFirstChildOfClass(self, className: string)
		for _, c in st(self).children do
			if st(c).ClassName == className then
				return c
			end
		end
		return nil
	end

	function methods.FindFirstChildWhichIsA(self, className: string, recursive: boolean?)
		for _, c in st(self).children do
			if Instances.isA(st(c).ClassName, className) then
				return c
			end
		end
		if recursive then
			for _, c in st(self).children do
				local f = methods.FindFirstChildWhichIsA(c, className, true)
				if f then
					return f
				end
			end
		end
		return nil
	end

	function methods.FindFirstAncestor(self, name: string)
		local cur = st(self).Parent
		while cur do
			if st(cur).Name == name then
				return cur
			end
			cur = st(cur).Parent
		end
		return nil
	end

	function methods.FindFirstAncestorOfClass(self, className: string)
		local cur = st(self).Parent
		while cur do
			if st(cur).ClassName == className then
				return cur
			end
			cur = st(cur).Parent
		end
		return nil
	end

	function methods.FindFirstAncestorWhichIsA(self, className: string)
		local cur = st(self).Parent
		while cur do
			if Instances.isA(st(cur).ClassName, className) then
				return cur
			end
			cur = st(cur).Parent
		end
		return nil
	end

	function methods.WaitForChild(self, name: string, timeout: number?)
		local found = methods.FindFirstChild(self, name)
		if found then
			return found
		end
		local s = st(self)
		local w = { thread = coroutine.running(), done = false, timer = nil :: thread?, infinite = timeout == nil }
		s.waiters[name] = s.waiters[name] or {}
		table.insert(s.waiters[name], w)
		local limit = timeout or 60
		-- Give each wait its world's label so dropOwner can release a departed client's
		-- waits.
		w.timer = Scheduler.delayFor(W.label, limit, function()
			if not w.done then
				w.done = true
				if not timeout then
					warn(`[sim {W.label}] Infinite yield: {fullName(self)}:WaitForChild("{name}") after {limit}s`)
				end
				Scheduler.resume(w.thread, nil)
			end
		end)
		return coroutine.yield()
	end

	function methods.GetChildren(self)
		return table.clone(st(self).children)
	end

	function methods.GetDescendants(self)
		local out = {}
		local function walk(i)
			for _, c in st(i).children do
				table.insert(out, c)
				walk(c)
			end
		end
		walk(self)
		return out
	end

	function methods.IsA(self, className: string)
		return Instances.isA(st(self).ClassName, className)
	end

	function methods.IsDescendantOf(self, ancestor)
		return isDescendantOf(self, ancestor)
	end

	function methods.IsAncestorOf(self, descendant)
		return isDescendantOf(descendant, self)
	end

	function methods.GetFullName(self)
		return fullName(self)
	end

	function methods.GetDebugId(self)
		return st(self).id
	end

	function methods.GetActor(_self)
		return nil
	end

	function methods.Destroy(self)
		local s = st(self)
		if s.destroyed then
			return
		end
		if s.signals.Destroying then
			s.signals.Destroying:Fire()
		end
		for _, c in table.clone(s.children) do
			methods.Destroy(c)
		end
		setParent(self, nil)
		s.destroyed = true
		s.locked = true
		-- Destroy disconnects signals and removes the Instance from CollectionService.
		-- An unbounded WaitForChild on the destroyed Instance never resumes.
		for _, sig in s.signals do
			sig:DisconnectAll()
		end
		for _, sig in s.attrSignals do
			sig:DisconnectAll()
		end
		for _, sig in s.propSignals do
			sig:DisconnectAll()
		end
		s.signals, s.attrSignals, s.propSignals = {}, {}, {}
		for _, list in s.waiters do
			for _, w in list do
				if w.infinite and not w.done and w.timer then
					w.done = true
					Scheduler.dropTimer(w.timer)
				end
			end
		end
		s.waiters = {}
		for tag in s.tags do
			local list = W.tagged[tag]
			local i = if list then table.find(list, self) else nil
			if i then
				table.remove(list, i)
			end
		end
		replicate("destroy", self)
	end

	function methods.ClearAllChildren(self)
		for _, c in table.clone(st(self).children) do
			methods.Destroy(c)
		end
	end

	function methods.Clone(self)
		local s = st(self)
		local copy = W.new(s.ClassName)
		local cs = st(copy)
		cs.Name = s.Name
		for k, v in s.props do
			cs.props[k] = v
		end
		for k, v in s.attrs do
			cs.attrs[k] = v
		end
		for t in s.tags do
			cs.tags[t] = true
		end
		for _, c in s.children do
			local cc = methods.Clone(c)
			setParent(cc, copy)
		end
		return copy
	end

	function methods.SetAttribute(self, key: string, value: any)
		local s = st(self)
		if s.attrs[key] == value then
			return
		end
		s.attrs[key] = value
		if s.signals.AttributeChanged then
			s.signals.AttributeChanged:Fire(key)
		end
		local a = s.attrSignals[key]
		if a then
			a:Fire()
		end
		replicate("attr", self, key, value)
	end

	function methods.GetAttribute(self, key: string)
		return st(self).attrs[key]
	end

	function methods.GetAttributes(self)
		return table.clone(st(self).attrs)
	end

	function methods.GetAttributeChangedSignal(self, key: string)
		local s = st(self)
		local sig = s.attrSignals[key]
		if not sig then
			sig = Signal.new("AttributeChanged:" .. key)
			s.attrSignals[key] = sig
		end
		return sig
	end

	function methods.GetPropertyChangedSignal(self, prop: string)
		local s = st(self)
		local sig = s.propSignals[prop]
		if not sig then
			sig = Signal.new("PropertyChanged:" .. prop)
			s.propSignals[prop] = sig
		end
		return sig
	end

	-- Instance and CollectionService share the same tag operations.
	local function tagTarget(self, a, b)
		if st(self).ClassName == "CollectionService" then
			return a, b
		end
		return self, a
	end

	function methods.GetTags(self, maybeInst)
		local target = tagTarget(self, maybeInst)
		local out = {}
		for t in st(target).tags do
			table.insert(out, t)
		end
		return out
	end

	function methods.HasTag(self, a, b)
		local target, tag = tagTarget(self, a, b)
		return st(target).tags[tag] == true
	end

	function methods.AddTag(self, a, b)
		local target, tag = tagTarget(self, a, b)
		self = target
		st(self).tags[tag] = true
		W.tagged[tag] = W.tagged[tag] or {}
		if not table.find(W.tagged[tag], self) then
			table.insert(W.tagged[tag], self)
		end
		replicate("tag", self, tag)
	end

	function methods.RemoveTag(self, a, b)
		local target, tag = tagTarget(self, a, b)
		self = target
		st(self).tags[tag] = nil
		local list = W.tagged[tag]
		if list then
			local i = table.find(list, self)
			if i then
				table.remove(list, i)
			end
		end
		replicate("untag", self, tag)
	end

	function methods.FireServer(self, ...)
		W.net.fireServer(W, self, table.pack(...))
	end
	function methods.FireClient(self, player, ...)
		W.net.fireClient(W, self, player, table.pack(...))
	end
	function methods.FireAllClients(self, ...)
		W.net.fireAllClients(W, self, table.pack(...))
	end
	function methods.InvokeServer(self, ...)
		return W.net.invokeServer(W, self, table.pack(...))
	end
	function methods.InvokeClient(self, player, ...)
		return W.net.invokeClient(W, self, player, table.pack(...))
	end

	function methods.Fire(self, ...)
		local s = st(self)
		if s.ClassName == "BindableEvent" then
			signal(self, "Event"):Fire(...)
		else
			error("Fire is not a valid member of " .. s.ClassName)
		end
	end
	function methods.Invoke(self, ...)
		local cb = st(self).props.OnInvoke
		if not cb then
			error("BindableFunction has no OnInvoke")
		end
		return cb(...)
	end

	function methods.Kick(self, message: string?)
		print(`[sim {W.label}] Kick {st(self).Name}: {message}`)
	end
	function methods.GetNetworkPing(self)
		return if W.net and W.net.ping then W.net.ping(W, self) else 0
	end
	function methods.GetService(_self, name: string)
		return W.getService(name)
	end
	methods.FindService = methods.GetService
	function methods.BindToClose(_self, _fn) end
	function methods.IsLoaded(_self)
		return true
	end
	function methods.GetPlayers(self)
		local out = {}
		for _, c in st(self).children do
			if st(c).ClassName == "Player" then
				table.insert(out, c)
			end
		end
		return out
	end
	function methods.GetPlayerFromCharacter(_self, _character)
		return nil
	end
	function methods.GetPlayerByUserId(self, userId: number)
		for _, p in methods.GetPlayers(self) do
			if st(p).props.UserId == userId then
				return p
			end
		end
		return nil
	end
	function methods.GetServerTimeNow(_self)
		return 1.7e9 + Scheduler.now
	end
	function methods.GetRealPhysicsFPS(_self)
		return 60
	end
	function methods.IsServer(_self)
		return W.isServer
	end
	function methods.IsClient(_self)
		return not W.isServer
	end
	function methods.IsStudio(_self)
		return true
	end
	function methods.IsRunning(_self)
		return true
	end
	function methods.IsRunMode(_self)
		return false
	end
	function methods.IsEdit(_self)
		return false
	end
	function methods.BindToRenderStep(_self, _name, _priority, fn)
		signal(W.getService("RunService"), "RenderStepped"):Connect(fn)
	end
	function methods.UnbindFromRenderStep(_self, _name) end
	function methods.JSONEncode(_self, value)
		return W.json.encode(value)
	end
	function methods.JSONDecode(_self, text)
		return W.json.decode(text)
	end
	function methods.GenerateGUID(_self, braces: boolean?)
		W.idCounter += 1
		local g = string.format("%08x-0000-4000-8000-%012x", W.idCounter, math.random(0, 2 ^ 30))
		return if braces == false then g else "{" .. g .. "}"
	end
	function methods.UrlEncode(_self, s)
		return s
	end
	function methods.GetTagged(_self, tag: string)
		return table.clone(W.tagged[tag] or {})
	end
	function methods.GetInstanceAddedSignal(_self, tag: string)
		return Signal.new("InstanceAdded:" .. tag)
	end
	function methods.GetInstanceRemovedSignal(_self, tag: string)
		return Signal.new("InstanceRemoved:" .. tag)
	end
	function methods.GetTotalMemoryUsageMb(_self)
		return collectgarbage("count") / 1024
	end
	function methods.GetMemoryUsageMbForTag(_self, _tag)
		return collectgarbage("count") / 1024
	end
	local function digest(input: string): string
		-- A wrong digest makes Signet's Blake3 self-test fail in this world.
		if W.blake3Fault then
			return string.rep("\0", 32)
		end
		local hex = W.serde.hash("blake3", input)
		return (string.gsub(hex, "%x%x", function(pair)
			return string.char(tonumber(pair, 16) :: number)
		end))
	end
	function methods.ComputeStringHash(_self, input: string, _algorithm)
		return digest(input)
	end
	function methods.ComputeBufferHash(_self, input: buffer, _algorithm)
		return buffer.fromstring(digest(buffer.tostring(input)))
	end
	function methods.CompressBuffer(_self, input: buffer, _algorithm, _level)
		return buffer.fromstring(W.serde.compress("zstd", buffer.tostring(input)))
	end
	function methods.DecompressBuffer(_self, input: buffer, _algorithm)
		return buffer.fromstring(W.serde.decompress("zstd", buffer.tostring(input)))
	end
	function methods.GetDecompressedBufferSize(_self, input: buffer, _algorithm)
		return #W.serde.decompress("zstd", buffer.tostring(input))
	end
	function methods.Base64Encode(_self, input: buffer)
		return buffer.fromstring(W.serde.encode("base64", buffer.tostring(input)))
	end
	function methods.Base64Decode(_self, input: buffer)
		return buffer.fromstring(W.serde.decode("base64", buffer.tostring(input)))
	end
	function methods.SetCoreGuiEnabled(_self) end
	function methods.SetCore(_self) end
	function methods.GetCore(_self)
		return nil
	end
	function methods.ExperimentalSolverIsEnabled(_self)
		return true
	end

	InstMT.__index = function(self, key)
		local s = state[self]
		if key == "Name" then
			return s.Name
		elseif key == "ClassName" then
			return s.ClassName
		elseif key == "Parent" then
			return s.Parent
		end
		local m = methods[key]
		if m then
			return m
		end
		local v = s.props[key]
		if v ~= nil then
			if v == false and FALSE_IS_NIL[key] then
				return nil
			end
			return v
		end
		if EVENTS[key] then
			return signal(self, key)
		end
		local ce = CLASS_EVENTS[s.ClassName]
		if ce and ce[key] then
			return signal(self, key)
		end
		if s.extra then
			local e = s.extra(self, key)
			if e ~= nil then
				return e
			end
		end
		local child = methods.FindFirstChild(self, key)
		if child then
			return child
		end
		if key == "OnServerInvoke" or key == "OnClientInvoke" or key == "OnInvoke" then
			return nil
		end
		error(`{key} is not a valid member of {s.ClassName} "{fullName(self)}"`, 2)
	end

	InstMT.__newindex = function(self, key, value)
		local s = state[self]
		if key == "Parent" then
			setParent(self, value)
			return
		elseif key == "Name" then
			s.Name = tostring(value)
			replicate("name", self, s.Name)
		else
			s.props[key] = value
			if key == "Value" or key == "Source" then
				replicate("prop", self, key, value)
			end
			if key == "OnServerInvoke" and W.net and W.net.onInvokeSet then
				W.net.onInvokeSet(W, self)
			end
		end
		local ps = s.propSignals[key]
		if ps then
			ps:Fire()
		end
		if s.signals.Changed then
			if s.ClassName == "StringValue" or Instances.isA(s.ClassName, "ValueBase") then
				if key == "Value" then
					s.signals.Changed:Fire(value)
				end
			else
				s.signals.Changed:Fire(key)
			end
		end
	end

	InstMT.__tostring = function(self)
		return state[self].Name
	end

	InstMT.__type = "Instance"

	-- Some libraries reject tables where Roblox expects an Instance. Use newproxy so
	-- type returns "userdata" as in Roblox.
	function W.new(className: string, parent: any?)
		W.idCounter += 1
		local inst = newproxy(true)
		local mt = getmetatable(inst)
		mt.__index = InstMT.__index
		mt.__newindex = InstMT.__newindex
		mt.__tostring = InstMT.__tostring
		mt.__metatable = "The metatable is locked"
		local props = table.clone(DEFAULT_PROPS[className] or {})
		state[inst] = {
			ClassName = className,
			Name = className,
			Parent = nil,
			children = {},
			attrs = {},
			tags = {},
			props = props,
			signals = {},
			attrSignals = {},
			propSignals = {},
			waiters = {},
			id = W.label .. ":" .. W.idCounter,
		}
		if parent then
			setParent(inst, parent)
		end
		return inst
	end

	function W.isInstance(v: any): boolean
		return state[v] ~= nil
	end

	function W.setExtra(inst, fn)
		state[inst].extra = fn
	end

	function W.rawSetParent(inst, parent)
		setParent(inst, parent)
	end

	W.methods = methods
	return W
end

return Instances
