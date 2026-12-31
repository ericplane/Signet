--!strict
-- docs/guide/recipes/common-cases.md: the client half of "Enemies that move"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local net = require(ReplicatedStorage.Shared.Net.Dungeon).Client

-- on the client
local ARRIVE = 0.1 -- seconds to a new position: twice the time between two sends, so one of them may get lost

type Entry = { kind: number, health: number, at: Vector3 }
type Enemy = { model: Model, from: Vector3, to: Vector3, since: number }
local enemies: { [number]: Enemy } = {}
local moving: { [number]: Enemy } = {}

local function show(id: number, entry: Entry?)
	local enemy = enemies[id]
	if entry == nil then -- it is gone
		if enemy ~= nil then
			enemy.model:Destroy()
			enemies[id], moving[id] = nil, nil
		end
		return
	end
	if enemy == nil then
		local model = EnemyModels[entry.kind]:Clone()
		model:PivotTo(CFrame.new(entry.at))
		model.Parent = workspace
		enemy = { model = model, from = entry.at, to = entry.at, since = 0 }
		enemies[id] = enemy
	end
	enemy.model:SetAttribute("Health", entry.health)
end

net.Enemies.Observe(function(list, _, changed)
	if changed ~= nil then
		for _, id in changed do
			show(id, list[id])
		end
		return
	end
	for id in enemies do -- the whole list came: the first time, or after a gap
		if list[id] == nil then
			show(id, nil)
		end
	end
	for id, entry in list do
		show(id, entry)
	end
end)

local function positionOf(enemy: Enemy, now: number): Vector3
	local way = math.min((now - enemy.since) / ARRIVE, 1)
	return enemy.from + (enemy.to - enemy.from) * way
end

net.Moved.On(function(state)
	local enemy = enemies[state.id]
	if enemy ~= nil and state.position ~= enemy.to then -- nil: it is gone, or its entry has not arrived yet
		local now = os.clock()
		enemy.from, enemy.to, enemy.since = positionOf(enemy, now), state.position, now
		moving[state.id] = enemy
	end
end)

RunService.PreRender:Connect(function()
	local now = os.clock()
	for id, enemy in moving do
		enemy.model:PivotTo(CFrame.new(positionOf(enemy, now)))
		if now - enemy.since >= ARRIVE then
			moving[id] = nil -- it is there
		end
	end
end)

return nil
