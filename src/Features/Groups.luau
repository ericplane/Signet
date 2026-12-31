--!strict
-- Named groups index membership by player too, so departing players leave all their
-- groups automatically.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Raise = require(script.Parent.Parent.Core.Raise)
local Signal = require(script.Parent.Parent.Core.Signal)
local Types = require(script.Parent.Parent.Types)
local Log = require(script.Parent.Log)

type GroupObject = Shapes.GroupObject
type ChangeCallback = (player: Shapes.PlayerRef, added: boolean) -> ()
type GroupInternal = GroupObject & { _Listeners: { ChangeCallback }, _Count: number, _Added: any, _Removed: any }
type GroupsState = {
	ByName: { [string]: GroupInternal },
	Of: { [Shapes.PlayerRef]: { [GroupInternal]: boolean } },
}

local Groups = {}

local Methods = {}
local Meta = { __index = Methods }

local EMPTY: { Shapes.PlayerRef } = table.freeze({} :: { Shapes.PlayerRef })

function Meta.__tostring(self: GroupInternal): string
	return `Signet.Group({self.Name})`
end

local describe = Raise.Describe

local function isGroup(value: any): boolean
	return type(value) == "table" and getmetatable(value) == Meta
end

-- Inlining can change the stack depth, so find the caller before reporting an error.
local function checkSelf(self: any, method: string): GroupInternal
	if not isGroup(self) then
		Raise.User(`Signet: Group.{method}: call it with ':' (group:{method}(...)), not '.'`)
	end
	if self._Destroyed then
		Raise.User(`Signet: group '{self.Name}' was destroyed`)
	end
	return self
end

local function checkPlayer(group: GroupInternal, player: any, method: string)
	local rt = group._Runtime
	if not rt.Host.IsPlayer(player) then
		local got = Raise.SimPlayer(player, rt.Default) or describe(player)
		Raise.User(`Signet: {group.Name}:{method} expects a Player, got {got}`)
	end
end

local function notify(group: GroupInternal, player: Shapes.PlayerRef, added: boolean)
	local listeners = group._Listeners
	if #listeners == 0 then
		return
	end
	-- Even internal listeners in Features/Values can fail. Isolate each callback so a
	-- failure cannot leave membership half updated.
	for _, callback in table.clone(listeners) do
		local ok, err = pcall(callback, player, added)
		if not ok then
			Log.Throttled(
				group._Runtime,
				`LISTENER_ERROR:Group:{group.Name}`,
				"LISTENER_ERROR",
				"Error",
				`Signet: group '{group.Name}' change listener failed: {err}`
			)
		end
	end
end

-- With immediate signals a player can still appear in Players during PlayerRemoving.
-- The tombstone marks the start of cleanup, after which no group may retain that
-- player.
local Lifecycle: any = nil
local function departed(rt: Shapes.Runtime, player: Shapes.PlayerRef): boolean
	if Lifecycle == nil then
		Lifecycle = (require :: any)(script.Parent.Parent.Session.Lifecycle)
	end
	return Lifecycle.IsTombstoned(rt, player) or not rt.Host.InPlayers(player)
end
Groups.Departed = departed

local function add(group: GroupInternal, player: Shapes.PlayerRef)
	if group._Members[player] then
		return
	end
	local rt = group._Runtime
	if departed(rt, player) then
		return
	end
	group._Members[player] = true
	group._List = nil
	group._Count += 1
	local state: GroupsState = rt.Groups
	local index = state.Of[player]
	if index == nil then
		index = {}
		state.Of[player] = index
	end
	index[group] = true
	notify(group, player, true)
	if group._Added ~= nil then
		group._Added:Fire(player)
	end
end

local function remove(group: GroupInternal, player: Shapes.PlayerRef)
	if not group._Members[player] then
		return
	end
	group._Members[player] = nil
	group._List = nil
	group._Count -= 1
	local state: GroupsState = group._Runtime.Groups
	local index = state.Of[player]
	if index ~= nil then
		index[group] = nil
		if next(index) == nil then
			state.Of[player] = nil
		end
	end
	notify(group, player, false)
	if group._Removed ~= nil then
		group._Removed:Fire(player)
	end
end

local function members(group: GroupInternal): { Shapes.PlayerRef }
	local list = group._List
	if list == nil then
		local built = {}
		for player in group._Members do
			table.insert(built, player)
		end
		group._List = built
		return built
	end
	return list
end

function Methods.Add(self: GroupInternal, player: Player): ()
	local group = checkSelf(self, "Add")
	checkPlayer(group, player, "Add")
	add(group, player)
end

function Methods.Remove(self: GroupInternal, player: Player): ()
	local group = checkSelf(self, "Remove")
	checkPlayer(group, player, "Remove")
	remove(group, player)
end

function Methods.Has(self: GroupInternal, player: Player): boolean
	local group = checkSelf(self, "Has")
	return group._Members[player] == true
end

function Methods.Players(self: GroupInternal): { Player }
	local group = checkSelf(self, "Players")
	return table.clone(members(group))
end

function Methods.Count(self: GroupInternal): number
	if not isGroup(self) then
		Raise.User("Signet: Group.Count: call it with ':' (group:Count()), not '.'")
	end
	-- OnRemoved callbacks can still ask for the count while a destroyed group loses its
	-- members.
	return self._Count
end

local function membership(group: GroupInternal, key: "_Added" | "_Removed", method: string, callback: any): any
	if type(callback) ~= "function" then
		Raise.User(`Signet: {group.Name}:{method} expects a function, got {describe(callback)}`)
	end
	local fields: any = group
	local signal = fields[key]
	if signal == nil then
		local rt = group._Runtime
		signal = Signal.New(function(err: string)
			local line = `Signet: group '{group.Name}' {method} callback failed: {err}`
			Log.Throttled(rt, `LISTENER_ERROR:Group:{group.Name}`, "LISTENER_ERROR", "Error", line)
		end)
		fields[key] = signal
	end
	return signal:Connect(callback)
end

function Methods.OnAdded(self: GroupInternal, callback: (player: Player) -> ()): Types.Connection
	return membership(checkSelf(self, "OnAdded"), "_Added", "OnAdded", callback)
end

function Methods.OnRemoved(self: GroupInternal, callback: (player: Player) -> ()): Types.Connection
	return membership(checkSelf(self, "OnRemoved"), "_Removed", "OnRemoved", callback)
end

function Methods.Clear(self: GroupInternal): ()
	local group = checkSelf(self, "Clear")
	for _, player in table.clone(members(group)) do
		remove(group, player)
	end
end

function Methods.Destroy(self: GroupInternal): ()
	if not isGroup(self) then
		error("Signet: Group.Destroy: call it with ':' (group:Destroy()), not '.'", 2)
	end
	if self._Destroyed then
		return
	end
	-- Listeners need to see _Destroyed while members leave so they can discard group
	-- state and create a new group with the same name.
	self._Destroyed = true
	local state: GroupsState = self._Runtime.Groups
	if state.ByName[self.Name] == self then
		state.ByName[self.Name] = nil
	end
	if self._Count == 0 then
		-- An empty group has no departures to tell Features/Values to discard its
		-- state.
		notify(self, nil :: any, false)
	end
	for _, player in table.clone(members(self)) do
		remove(self, player)
	end
	table.clear(self._Listeners)
	for _, signal in { self._Added, self._Removed } do
		signal:DisconnectAll()
	end
end

function Groups.Init(rt: Shapes.Runtime): ()
	local state: GroupsState = { ByName = {}, Of = {} }
	rt.Groups = state
end

function Groups.Get(rt: Shapes.Runtime, name: string): Types.Group
	if type(name) ~= "string" or name == "" then
		error(`Signet: Net.Group expects a non-empty name, got {describe(name)}`, 0)
	end
	local state: GroupsState = rt.Groups
	local group = state.ByName[name]
	if group == nil then
		local created: GroupInternal = setmetatable({
			Name = name,
			_Runtime = rt,
			_Members = {},
			_List = nil,
			_Count = 0,
			_Destroyed = false,
			_Listeners = {},
			_Added = nil,
			_Removed = nil,
		}, Meta) :: any
		state.ByName[name] = created
		group = created
	end
	return (group :: any) :: Types.Group
end

--- Returns the engine's read-only list of members. The same list serves every caller
--- until membership changes.
function Groups.Members(group: any): { Shapes.PlayerRef }
	if not isGroup(group) or group._Destroyed then
		return EMPTY
	end
	return members(group)
end

function Groups.IsGroup(value: any): boolean
	return isGroup(value)
end

--- Returns the internal read-only set of this player's groups, or nil if there are
--- none.
function Groups.SetOf(rt: Shapes.Runtime, player: Shapes.PlayerRef): { [Shapes.GroupObject]: boolean }?
	local state: GroupsState? = rt.Groups
	return if state ~= nil then state.Of[player] :: any else nil
end

function Groups.Of(rt: Shapes.Runtime, player: Shapes.PlayerRef): { Shapes.GroupObject }
	local out: { Shapes.GroupObject } = {}
	local state: GroupsState? = rt.Groups
	local index = if state ~= nil then state.Of[player] else nil
	if index ~= nil then
		for group in index do
			table.insert(out, group)
		end
	end
	return out
end

function Groups.OnChanged(group: any, callback: (player: Shapes.PlayerRef, added: boolean) -> ()): Shapes.Disconnect
	assert(isGroup(group), "Signet: Groups.OnChanged expects a group")
	local listeners = (group :: GroupInternal)._Listeners
	table.insert(listeners, callback)
	return function()
		local index = table.find(listeners, callback)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function Groups.PlayerRemoving(rt: Shapes.Runtime, player: Shapes.PlayerRef): ()
	local state: GroupsState? = rt.Groups
	if state == nil then
		return
	end
	local index = state.Of[player]
	if index == nil then
		return
	end
	local list = {}
	for group in index do
		table.insert(list, group)
	end
	for _, group in list do
		remove(group, player)
	end
	state.Of[player] = nil
end

return Groups
