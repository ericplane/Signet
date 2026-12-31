--!nonstrict
-- Implements Roblox instances and their events for the Lune test host.
local task = require("@lune/task")

return function(H)
	local DT = H.DT
	local NIL = H.NIL
	local NONE = {} -- "no such property" marker for default lookups
	local GETTER = {}
	local Signal = H.Signal
	local database = H.Reflection

	local STATE = H.STATE

	-- This module registers Instance members. Services.luau registers the other
	-- classes.
	H.ClassMethods = {} -- [className] = { [name] = function(self, ...) }
	H.ClassProps = {} -- [className] = { [name] = default | H.Getter(get, set?) }
	H.ClassEvents = {} -- [className] = { [name] = true }
	-- Classes absent from reflection need their superclass and tags here.
	H.ExtraClasses = {}

	function H.Getter(get, set)
		return { [GETTER] = true, Get = get, Set = set }
	end

	local classes = {}
	local nextDebugId = 0

	local function getClass(name: string)
		local class = classes[name]
		if class then
			return class
		end
		local entry = database:GetClass(name)
		local extra = H.ExtraClasses[name]
		if entry == nil and extra == nil then
			return nil
		end
		local superName = if entry then entry.Superclass else extra.Superclass
		local super = if superName then getClass(superName) else nil
		class = {
			Name = name,
			Super = super,
			Tags = {},
			Is = { [name] = true },
			DbProps = if entry then entry.Properties else {},
			DbDefaults = if entry then entry.DefaultProperties else {},
			MethodCache = {},
			EventCache = {},
			DefaultCache = {},
		}
		if super then
			for ancestorName in super.Is do
				class.Is[ancestorName] = true
			end
		end
		for _, tag in (if entry then entry.Tags else extra.Tags or {}) do
			class.Tags[tag] = true
		end
		classes[name] = class
		return class
	end
	H.GetClass = getClass

	local function resolveMethod(class, key)
		local cache = class.MethodCache
		local hit = cache[key]
		if hit ~= nil then
			return hit or nil
		end
		local node = class
		while node do
			local methods = H.ClassMethods[node.Name]
			local method = methods and methods[key]
			if method then
				cache[key] = method
				return method
			end
			node = node.Super
		end
		cache[key] = false
		return nil
	end

	local function resolveEvent(class, key): boolean
		local cache = class.EventCache
		local hit = cache[key]
		if hit ~= nil then
			return hit
		end
		local node = class
		while node do
			local events = H.ClassEvents[node.Name]
			if events and events[key] then
				cache[key] = true
				return true
			end
			node = node.Super
		end
		cache[key] = false
		return false
	end

	local function lookupDefault(class, key)
		local cache = class.DefaultCache
		local hit = cache[key]
		if hit ~= nil then
			return hit
		end
		local found = NONE
		local node = class
		while node do
			local props = H.ClassProps[node.Name]
			if props and props[key] ~= nil then
				found = props[key]
				break
			end
			local default = node.DbDefaults[key]
			if default ~= nil then
				found = H.FromLune(default)
				break
			end
			if node.DbProps[key] ~= nil then
				found = NIL
				break
			end
			node = node.Super
		end
		cache[key] = found
		return found
	end

	local function isInstance(value): boolean
		return type(value) == "table" and rawget(value, STATE) ~= nil
	end
	H.IsInstance = isInstance

	local function stateOf(instance)
		return rawget(instance, STATE)
	end
	H.StateOf = stateOf

	local function fullName(instance): string
		local parts = {}
		local node = instance
		while node do
			local st = rawget(node, STATE)
			if st.ClassName == "DataModel" and st.Parent == nil and node ~= instance then
				break
			end
			table.insert(parts, 1, st.Name)
			node = st.Parent
		end
		return table.concat(parts, ".")
	end

	-- Events and ancestry -----------------------------------------------------

	local function getEvent(st, name: string)
		local signals = st.Signals
		if signals == nil then
			signals = {}
			st.Signals = signals
		end
		local signal = signals[name]
		if signal == nil then
			signal = Signal.new(name)
			signals[name] = signal
		end
		return signal
	end
	H.GetEvent = function(instance, name)
		return getEvent(rawget(instance, STATE), name)
	end

	local function fire(st, name: string, ...)
		local signals = st.Signals
		local signal = signals and signals[name]
		if signal then
			signal:Fire(...)
		end
	end
	H.FireEvent = function(instance, name, ...)
		fire(rawget(instance, STATE), name, ...)
	end

	local function firePropertyChanged(instance, st, key: string, value)
		local propSignals = st.PropSignals
		local propSignal = propSignals and propSignals[key]
		if propSignal then
			propSignal:Fire()
		end
		local signals = st.Signals
		local changed = signals and signals.Changed
		if changed then
			if st.Class.Is.ValueBase then
				if key == "Value" then
					changed:Fire(value)
				end
			else
				changed:Fire(key)
			end
		end
	end
	H.FirePropertyChanged = function(instance, key, value)
		firePropertyChanged(instance, rawget(instance, STATE), key, value)
	end

	local function descendantsOf(instance, out)
		for _, child in rawget(instance, STATE).Children do
			table.insert(out, child)
			descendantsOf(child, out)
		end
		return out
	end

	local function ancestorsWithSignal(start, name: string)
		local list = nil
		local node = start
		while node do
			local st = rawget(node, STATE)
			local signals = st.Signals
			if signals and signals[name] then
				list = list or {}
				table.insert(list, signals[name])
			end
			node = st.Parent
		end
		return list
	end

	local function isAncestorOf(ancestor, instance): boolean
		local node = rawget(instance, STATE).Parent
		while node do
			if node == ancestor then
				return true
			end
			node = rawget(node, STATE).Parent
		end
		return false
	end

	local function setParent(instance, st, newParent)
		if newParent ~= nil and not isInstance(newParent) then
			error(`Unable to assign property Parent. Object expected, got {typeof(newParent)}`, 3)
		end
		if st.ParentLocked then
			local newName = if newParent then rawget(newParent, STATE).Name else "NULL"
			error(`The Parent property of {st.Name} is locked, current parent: NULL, new parent {newName}`, 3)
		end
		if newParent == instance then
			error(`Attempt to set {fullName(instance)} as its own parent`, 3)
		end
		if newParent ~= nil and isAncestorOf(instance, newParent) then
			error(
				`Attempt to set parent of {fullName(instance)} to {fullName(newParent)} would result in circular reference`,
				3
			)
		end
		local old = st.Parent
		if old == newParent then
			return
		end
		if old ~= nil then
			local removing = ancestorsWithSignal(old, "DescendantRemoving")
			if removing then
				local list = descendantsOf(instance, { instance })
				for _, signal in removing do
					for _, descendant in list do
						signal:Fire(descendant)
					end
				end
			end
			local ost = rawget(old, STATE)
			local index = table.find(ost.Children, instance)
			if index then
				table.remove(ost.Children, index)
			end
			st.Parent = nil
			fire(ost, "ChildRemoved", instance)
		end
		st.Parent = newParent
		if newParent ~= nil then
			local nst = rawget(newParent, STATE)
			table.insert(nst.Children, instance)
			fire(nst, "ChildAdded", instance)
			local adding = ancestorsWithSignal(newParent, "DescendantAdded")
			if adding then
				local list = descendantsOf(instance, { instance })
				for _, signal in adding do
					for _, descendant in list do
						signal:Fire(descendant)
					end
				end
			end
		end
		fire(st, "AncestryChanged", instance, newParent)
		for _, descendant in descendantsOf(instance, {}) do
			fire(rawget(descendant, STATE), "AncestryChanged", instance, newParent)
		end
		firePropertyChanged(instance, st, "Parent", newParent)
	end

	local InstanceMeta = {}

	InstanceMeta.__index = function(self, key)
		local st = rawget(self, STATE)
		if key == "Name" then
			return st.Name
		elseif key == "Parent" then
			return st.Parent
		elseif key == "ClassName" then
			return st.ClassName
		end
		local value = st.Props[key]
		if value ~= nil then
			if value == NIL then
				return nil
			end
			return value
		end
		if type(key) ~= "string" then
			return nil
		end
		local class = st.Class
		local method = resolveMethod(class, key)
		if method then
			return method
		end
		if resolveEvent(class, key) then
			return getEvent(st, key)
		end
		local default = lookupDefault(class, key)
		if default ~= NONE then
			if default == NIL then
				return nil
			elseif type(default) == "table" and rawget(default, GETTER) then
				return default.Get(self, st)
			end
			return default
		end
		for _, child in st.Children do
			if rawget(child, STATE).Name == key then
				return child
			end
		end
		error(`{key} is not a valid member of {st.ClassName} "{fullName(self)}"`, 2)
	end

	InstanceMeta.__newindex = function(self, key, value)
		local st = rawget(self, STATE)
		if key == "Parent" then
			setParent(self, st, value)
			return
		elseif key == "Name" then
			if type(value) == "number" then
				value = tostring(value)
			end
			if type(value) ~= "string" then
				error(`Unable to assign property Name. string expected, got {typeof(value)}`, 2)
			end
			if st.Name ~= value then
				st.Name = value
				firePropertyChanged(self, st, "Name", value)
			end
			return
		elseif key == "ClassName" then
			error("Unable to assign property ClassName. Property is read only", 2)
		end
		local class = st.Class
		local default = lookupDefault(class, key)
		if default == NONE and st.Props[key] == nil then
			error(`{tostring(key)} is not a valid member of {st.ClassName} "{fullName(self)}"`, 2)
		end
		if type(default) == "table" and rawget(default, GETTER) then
			if default.Set == nil then
				error(`Unable to assign property {key}. Property is read only`, 2)
			end
			default.Set(self, st, value)
			firePropertyChanged(self, st, key, value)
			return
		end
		local old = st.Props[key]
		if old == nil then
			old = if default == NONE then nil else default
		end
		if old == NIL then
			old = nil
		end
		st.Props[key] = if value == nil then NIL else value
		if old ~= value then
			firePropertyChanged(self, st, key, value)
		end
	end

	InstanceMeta.__tostring = function(self)
		return rawget(self, STATE).Name
	end
	InstanceMeta.__iter = function(self)
		error(`attempt to iterate over an Instance value ({fullName(self)})`, 2)
	end
	InstanceMeta.__metatable = "The metatable is locked"

	-- Construction and instance methods ---------------------------------------

	local function newInstance(className: string, force: boolean?)
		local class = getClass(className)
		if class == nil then
			error(`Unable to create an Instance of type "{className}"`, 3)
		end
		if not force and (class.Tags.NotCreatable or class.Tags.Service) then
			error(`Unable to create an Instance of type "{className}"`, 3)
		end
		nextDebugId += 1
		local st = {
			Class = class,
			ClassName = className,
			Name = className,
			Parent = nil,
			Children = {},
			Props = {},
			Attributes = {},
			Tags = {},
			DebugId = `0_{nextDebugId}`,
			Destroyed = false,
			ParentLocked = false,
		}
		local instance = setmetatable({ [STATE] = st }, InstanceMeta)
		local chain = {}
		local node = class
		while node do
			table.insert(chain, 1, node.Name)
			node = node.Super
		end
		for _, name in chain do
			local init = H.ClassInit[name]
			if init then
				init(instance, st)
			end
		end
		return instance
	end
	-- Run each class's setup for a new instance, starting at the root class.
	H.ClassInit = {}
	-- The host can create services and NotCreatable classes such as Player.
	H.NewInstance = function(className: string)
		return newInstance(className, true)
	end

	local M = {}
	H.ClassMethods.Instance = M

	local function checkSelf(self, method: string)
		if not isInstance(self) then
			error(`Expected ':' not '.' calling member function {method}`, 3)
		end
		return rawget(self, STATE)
	end

	function M.FindFirstChild(self, name: string, recursive: boolean?)
		local st = checkSelf(self, "FindFirstChild")
		for _, child in st.Children do
			if rawget(child, STATE).Name == name then
				return child
			end
		end
		if recursive then
			for _, child in st.Children do
				local found = M.FindFirstChild(child, name, true)
				if found then
					return found
				end
			end
		end
		return nil
	end

	function M.FindFirstChildOfClass(self, className: string)
		for _, child in checkSelf(self, "FindFirstChildOfClass").Children do
			if rawget(child, STATE).ClassName == className then
				return child
			end
		end
		return nil
	end

	function M.FindFirstChildWhichIsA(self, className: string, recursive: boolean?)
		local st = checkSelf(self, "FindFirstChildWhichIsA")
		for _, child in st.Children do
			if rawget(child, STATE).Class.Is[className] then
				return child
			end
		end
		if recursive then
			for _, child in st.Children do
				local found = M.FindFirstChildWhichIsA(child, className, true)
				if found then
					return found
				end
			end
		end
		return nil
	end

	function M.FindFirstDescendant(self, name: string)
		return M.FindFirstChild(self, name, true)
	end

	function M.FindFirstAncestor(self, name: string)
		local node = checkSelf(self, "FindFirstAncestor").Parent
		while node do
			local st = rawget(node, STATE)
			if st.Name == name then
				return node
			end
			node = st.Parent
		end
		return nil
	end

	function M.FindFirstAncestorOfClass(self, className: string)
		local node = checkSelf(self, "FindFirstAncestorOfClass").Parent
		while node do
			local st = rawget(node, STATE)
			if st.ClassName == className then
				return node
			end
			node = st.Parent
		end
		return nil
	end

	function M.FindFirstAncestorWhichIsA(self, className: string)
		local node = checkSelf(self, "FindFirstAncestorWhichIsA").Parent
		while node do
			local st = rawget(node, STATE)
			if st.Class.Is[className] then
				return node
			end
			node = st.Parent
		end
		return nil
	end

	function M.GetChildren(self)
		return table.clone(checkSelf(self, "GetChildren").Children)
	end

	function M.GetDescendants(self)
		checkSelf(self, "GetDescendants")
		return descendantsOf(self, {})
	end

	function M.IsA(self, className: string): boolean
		return checkSelf(self, "IsA").Class.Is[className] == true
	end

	function M.IsDescendantOf(self, ancestor): boolean
		checkSelf(self, "IsDescendantOf")
		if ancestor == nil then
			return false
		end
		return isAncestorOf(ancestor, self)
	end

	function M.IsAncestorOf(self, descendant): boolean
		checkSelf(self, "IsAncestorOf")
		if descendant == nil then
			return false
		end
		return isAncestorOf(self, descendant)
	end

	function M.GetFullName(self): string
		checkSelf(self, "GetFullName")
		return fullName(self)
	end

	function M.GetDebugId(self): string
		return checkSelf(self, "GetDebugId").DebugId
	end

	function M.GetActor(self)
		return M.FindFirstAncestorWhichIsA(self, "Actor")
	end

	function M.WaitForChild(self, name: string, timeout: number?)
		local st = checkSelf(self, "WaitForChild")
		local existing = M.FindFirstChild(self, name)
		if existing then
			return existing
		end
		local thread = coroutine.running()
		local done = false
		local connection
		connection = getEvent(st, "ChildAdded"):Connect(function(child)
			if not done and rawget(child, STATE).Name == name and rawget(child, STATE).Parent == self then
				done = true
				connection:Disconnect()
				task.spawn(thread, child)
			end
		end)
		local timer
		if timeout ~= nil then
			timer = task.delay(timeout, function()
				if not done then
					done = true
					connection:Disconnect()
					task.spawn(thread, nil)
				end
			end)
		else
			timer = task.delay(5, function()
				if not done then
					H.Warn(`Infinite yield possible on '{fullName(self)}:WaitForChild("{name}")'`)
				end
			end)
		end
		local result = coroutine.yield()
		pcall(task.cancel, timer)
		return result
	end

	function M.ClearAllChildren(self)
		for _, child in table.clone(checkSelf(self, "ClearAllChildren").Children) do
			M.Destroy(child)
		end
	end

	-- Destruction and cloning -------------------------------------------------

	function M.Destroy(self)
		local st = checkSelf(self, "Destroy")
		if st.Destroyed then
			return
		end
		local destroying = st.Signals and st.Signals.Destroying
		if destroying then
			-- Roblox still runs Destroying handlers after destruction. Queue them
			-- without rechecking the connections that destruction disconnects below.
			for _, connection in table.clone(destroying._connections) do
				H.ScheduleDeferred(connection._fn, self)
			end
		end
		for _, child in table.clone(st.Children) do
			M.Destroy(child)
		end
		if st.Parent ~= nil then
			setParent(self, st, nil)
		end
		st.ParentLocked = true
		st.Destroyed = true
		for _, signal in st.Signals or {} do
			signal:DisconnectAll()
		end
		for _, signal in st.PropSignals or {} do
			signal:DisconnectAll()
		end
		for _, signal in st.AttrSignals or {} do
			signal:DisconnectAll()
		end
	end
	M.Remove = M.Destroy

	function M.Clone(self)
		local st = checkSelf(self, "Clone")
		if st.Props.Archivable == false then
			return nil
		end
		local copy = newInstance(st.ClassName, true)
		local cst = rawget(copy, STATE)
		cst.Name = st.Name
		cst.Props = table.clone(st.Props)
		cst.Attributes = table.clone(st.Attributes)
		cst.Tags = table.clone(st.Tags)
		cst.SourcePath, cst.Code = st.SourcePath, st.Code
		for _, child in st.Children do
			local childCopy = M.Clone(child)
			if childCopy then
				setParent(childCopy, rawget(childCopy, STATE), copy)
			end
		end
		return copy
	end

	local ATTRIBUTE_TYPES = {
		string = true,
		boolean = true,
		number = true,
		UDim = true,
		UDim2 = true,
		BrickColor = true,
		Color3 = true,
		Vector2 = true,
		Vector3 = true,
		CFrame = true,
		NumberSequence = true,
		ColorSequence = true,
		NumberRange = true,
		Rect = true,
		Font = true,
		EnumItem = true,
	}

	function M.SetAttribute(self, name: string, value)
		local st = checkSelf(self, "SetAttribute")
		if type(name) ~= "string" or #name > 100 or not string.match(name, "^[%w_]+$") then
			error(`Attribute name '{tostring(name)}' is invalid`, 2)
		end
		if string.sub(name, 1, 3) == "RBX" then
			error(`'{name}' is a reserved attribute name`, 2)
		end
		if value ~= nil and not ATTRIBUTE_TYPES[H.Typeof(value)] then
			error(`{H.Typeof(value)} is not a supported attribute type`, 2)
		end
		if st.Attributes[name] == value then
			return
		end
		st.Attributes[name] = value
		fire(st, "AttributeChanged", name)
		local attrSignal = st.AttrSignals and st.AttrSignals[name]
		if attrSignal then
			attrSignal:Fire()
		end
	end

	function M.GetAttribute(self, name: string)
		return checkSelf(self, "GetAttribute").Attributes[name]
	end

	function M.GetAttributes(self)
		return table.clone(checkSelf(self, "GetAttributes").Attributes)
	end

	function M.GetAttributeChangedSignal(self, name: string)
		local st = checkSelf(self, "GetAttributeChangedSignal")
		st.AttrSignals = st.AttrSignals or {}
		local signal = st.AttrSignals[name]
		if signal == nil then
			signal = Signal.new("AttributeChanged:" .. name)
			st.AttrSignals[name] = signal
		end
		return signal
	end

	function M.GetPropertyChangedSignal(self, property: string)
		local st = checkSelf(self, "GetPropertyChangedSignal")
		if
			property ~= "Name"
			and property ~= "Parent"
			and lookupDefault(st.Class, property) == NONE
			and st.Props[property] == nil
		then
			error(`{property} is not a valid property name.`, 2)
		end
		st.PropSignals = st.PropSignals or {}
		local signal = st.PropSignals[property]
		if signal == nil then
			signal = Signal.new("PropertyChanged:" .. property)
			st.PropSignals[property] = signal
		end
		return signal
	end

	function M.AddTag(self, tag: string)
		local st = checkSelf(self, "AddTag")
		if not st.Tags[tag] then
			st.Tags[tag] = true
			if H.OnTagAdded then
				H.OnTagAdded(self, tag)
			end
		end
	end

	function M.RemoveTag(self, tag: string)
		local st = checkSelf(self, "RemoveTag")
		if st.Tags[tag] then
			st.Tags[tag] = nil
			if H.OnTagRemoved then
				H.OnTagRemoved(self, tag)
			end
		end
	end

	function M.HasTag(self, tag: string): boolean
		return checkSelf(self, "HasTag").Tags[tag] == true
	end

	function M.GetTags(self)
		local out = {}
		for tag in checkSelf(self, "GetTags").Tags do
			table.insert(out, tag)
		end
		table.sort(out)
		return out
	end

	-- Libraries can still call the deprecated lowercase aliases.
	M.isA = M.IsA
	M.findFirstChild = M.FindFirstChild
	M.getChildren = M.GetChildren
	M.children = M.GetChildren
	M.clone = M.Clone
	M.destroy = M.Destroy
	M.remove = M.Destroy
	M.isDescendantOf = M.IsDescendantOf

	H.ClassEvents.Instance = {
		ChildAdded = true,
		ChildRemoved = true,
		DescendantAdded = true,
		DescendantRemoving = true,
		AncestryChanged = true,
		Changed = true,
		AttributeChanged = true,
		Destroying = true,
	}
	H.ClassProps.Instance = {
		Archivable = true,
	}

	H.InstanceLib = {
		new = function(className: string, parent)
			if type(className) ~= "string" then
				error("invalid argument #1 to 'new' (string expected)", 2)
			end
			local instance = newInstance(className, false)
			if parent ~= nil then
				instance.Parent = parent
			end
			return instance
		end,
		fromExisting = function(existing)
			local copy = M.Clone(existing)
			if copy == nil then
				error("Instance.fromExisting: the instance is not Archivable", 2)
			end
			return copy
		end,
	}

	H.Instance = {
		New = newInstance,
		FullName = fullName,
		Methods = M,
		SetParent = function(instance, parent)
			setParent(instance, rawget(instance, STATE), parent)
		end,
	}
	return H.Instance
end
