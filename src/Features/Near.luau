--!strict
-- Near caches player positions for one frame. Clients can control their positions, so
-- distance alone cannot decide who may access data.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Log = require(script.Parent.Log)
local Signal = require(script.Parent.Parent.Core.Signal)

-- Nil means no lookup yet. False means this frame's lookup found no position.
type NearState = { Frame: number, Positions: { [Shapes.PlayerRef]: Vector3 | false } }

local Near = {}

function Near.Init(rt: Shapes.Runtime): ()
	local state: NearState = { Frame = -1, Positions = {} }
	rt.Near = state
end

local function positionOf(rt: Shapes.Runtime, state: NearState, player: Shapes.PlayerRef): Vector3 | false
	if state.Frame ~= rt.Frame then
		state.Frame = rt.Frame
		table.clear(state.Positions)
	end
	local cached = state.Positions[player]
	if cached ~= nil then
		return cached
	end
	local custom = rt.Config.Server.PlayerPosition
	local position: any
	if custom ~= nil then
		local ok, result = pcall(custom, player)
		if ok then
			position = result
		else
			Log.Throttled(
				rt,
				"LISTENER_ERROR:PlayerPosition",
				"LISTENER_ERROR",
				"Error",
				`Signet: Config.Server.PlayerPosition failed: {Signal.Text(result)}`
			)
		end
	else
		position = rt.Host.RootPosition(player)
	end
	local value: Vector3 | false = if typeof(position) == "Vector3" then position else false
	state.Positions[player] = value
	return value
end

function Near.Predicate(
	rt: Shapes.Runtime,
	origin: Vector3,
	radius: number,
	exclude: Shapes.PlayerRef?
): (player: Shapes.PlayerRef) -> boolean
	local state: NearState = rt.Near
	local ox, oy, oz = origin.X, origin.Y, origin.Z
	local radiusSquared = radius * radius
	return function(player: Shapes.PlayerRef): boolean
		if player == exclude then
			return false
		end
		local position = positionOf(rt, state, player)
		if position == false then
			return false
		end
		local dx, dy, dz = position.X - ox, position.Y - oy, position.Z - oz
		return dx * dx + dy * dy + dz * dz <= radiusSquared
	end
end

function Near.PlayerRemoving(rt: Shapes.Runtime, player: Shapes.PlayerRef): ()
	local state: NearState? = rt.Near
	if state ~= nil then
		state.Positions[player] = nil
	end
end

return Near
