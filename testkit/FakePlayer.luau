--!strict
-- Provides player stand-ins with simulated positions, ownership and network ping.

type Private = {
	Ping: (() -> number)?,
	Position: Vector3?,
	Owned: { [any]: true },
	KickMessage: string?,
}

local FakePlayer = {}

-- The binding tag in Codec/Refs needs only the parent's name, "Players". All players
-- still in the simulation share this parent.
FakePlayer.Players = table.freeze({ Name = "Players", ClassName = "Players" })

-- Weak keys let the simulation state go when a test drops its player.
local private: { [any]: Private } = setmetatable({}, { __mode = "k" }) :: any

local Methods = {}

function Methods.IsA(_self: any, className: string): boolean
	return className == "Player" or className == "Instance"
end

-- A spec sets the player's Backpack as a field, as it does the Character.
function Methods.FindFirstChildOfClass(self: any, className: string): any
	local child = rawget(self, className)
	return if typeof(child) == "Instance" then child else nil
end

-- Returns the simulated round-trip ping in seconds.
function Methods.GetNetworkPing(self: any): number
	local s = private[self]
	local ping = if s ~= nil then s.Ping else nil
	return if ping ~= nil then ping() else 0
end

local Meta = {
	SimPlayer = true, -- recognised by Raise.SimPlayer
	__index = Methods,
	__tostring = function(self: any): string
		return self.Name
	end,
}

-- Roblox can inline helper frames, so Raise finds the caller by source.
local function raise(message: string): never
	local signet: any = (require :: any)((script.Parent :: any).Parent.Signet)
	return signet._Internal.Raise.Outside(script.Parent, message)
end

local function state(player: any, verb: string): Private
	local s = private[player]
	if s == nil then
		raise(`SignetTest: FakePlayer.{verb}: expected a FakePlayer, got {typeof(player)}`)
	end
	return s :: Private
end

-- Creates a simulated player with the given ID and optional codec registry.
function FakePlayer.New(id: number, userId: number?, registry: { [any]: true }?): any
	if type(id) ~= "number" or id ~= id // 1 or id < 1 then
		error(`SignetTest: FakePlayer.New: id must be a positive integer, got {tostring(id)}`, 2)
	end
	local uid = if userId == nil then id else userId
	if type(uid) ~= "number" or uid ~= uid // 1 then
		error(`SignetTest: FakePlayer.New: userId must be an integer, got {tostring(userId)}`, 2)
	end
	local name = "Player" .. id
	local player = setmetatable({
		Name = name,
		DisplayName = name,
		UserId = uid,
		ClassName = "Player",
		Parent = FakePlayer.Players :: any,
		Character = nil :: any,
	}, Meta)
	private[player] =
		{ Ping = nil, Position = nil, Owned = setmetatable({}, { __mode = "k" }) :: any, KickMessage = nil }
	if registry ~= nil then
		registry[player] = true
	end
	return player
end

-- Reports whether this VM created the value as a fake player.
function FakePlayer.IsFake(value: any): boolean
	return private[value] ~= nil
end

-- Removes the player from the simulated game and the supplied codec registry.
function FakePlayer.Detach(player: any, registry: { [any]: true }?): ()
	state(player, "Detach")
	player.Parent = nil
	if registry ~= nil then
		registry[player] = nil
	end
end

-- Sets the simulated root position. Nil returns to the character's own.
function FakePlayer.SetPosition(player: any, position: Vector3?): ()
	local s = state(player, "SetPosition")
	if position ~= nil and typeof(position) ~= "Vector3" then
		error(`SignetTest: FakePlayer.SetPosition: expected a Vector3 or nil, got {typeof(position)}`, 2)
	end
	s.Position = position
end

-- Sets the source of the player's simulated round-trip ping.
function FakePlayer.SetPing(player: any, source: () -> number): ()
	state(player, "SetPing").Ping = source
end

-- Returns the simulated root position, or nil when the player has no character.
function FakePlayer.Position(player: any): Vector3?
	local position, character = state(player, "Position").Position, player.Character
	if position ~= nil or typeof(character) ~= "Instance" then
		return position
	end
	local root = (character :: any):FindFirstChild("HumanoidRootPart")
	return if root ~= nil and root:IsA("BasePart") then root.Position else nil
end

-- Grants the player ownership of the instance and its descendants.
function FakePlayer.Own(player: any, instance: Instance): ()
	local s = state(player, "Own")
	if instance == nil then
		error("SignetTest: FakePlayer.Own: instance is nil", 2)
	end
	s.Owned[instance] = true
end

local function holds(container: any, instance: Instance): boolean
	if typeof(container) ~= "Instance" then
		return false
	end
	-- A destroyed or locked instance counts as unowned if the ancestry check raises.
	local ok, inside = pcall(instance.IsDescendantOf, instance, container)
	return instance == container or (ok and inside)
end

-- A player owns what their Character and Backpack hold, as in a live game, and what Own
-- granted.
function FakePlayer.Owns(player: any, instance: any): boolean
	local s = private[player]
	if s == nil or instance == nil then
		return false
	end
	if s.Owned[instance] then
		return true
	end
	if typeof(instance) ~= "Instance" then
		return false
	end
	if holds(player.Character, instance) or holds(player.Backpack, instance) then
		return true
	end
	for owned in s.Owned do
		if holds(owned, instance) then
			return true
		end
	end
	return false
end

-- Records the message passed to the simulated kick.
function FakePlayer.Kicked(player: any, message: string): ()
	state(player, "Kicked").KickMessage = message
end

-- Returns the latest kick message, or nil if the player has never been kicked.
function FakePlayer.KickMessage(player: any): string?
	return state(player, "KickMessage").KickMessage
end

return FakePlayer
