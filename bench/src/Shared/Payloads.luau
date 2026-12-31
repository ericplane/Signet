--!strict
-- Generates identical payloads for all adapters from the scenario, round and phase. A
-- library's position in the run cannot affect its inputs.

local Types = require(script.Parent.Types)

type Entity = Types.Entity
type Mixed = Types.Mixed

local Payloads = {}

local PI = math.pi
local TWO_PI = 2 * math.pi

local f32buf = buffer.create(4)
local function f32(x: number): number
	buffer.writef32(f32buf, 0, x)
	return buffer.readf32(f32buf, 0)
end
Payloads.F32 = f32

local function wrapAngle(a: number): number
	a = (a + PI) % TWO_PI
	return a - PI
end

--- The seed depends on scenario, phase and round up to 255 rounds apart. Earlier pairs
--- cannot change it.
function Payloads.Seed(seed: number, scenario: string, round: number, measuring: boolean): number
	local h = 0
	for i = 1, #scenario do
		h = (h * 31 + string.byte(scenario, i)) % 1000003
	end
	return (seed * 31 + h * 512 + round % 256 * 2 + if measuring then 1 else 0) % 2147483647
end

--- Adjacent pairs need different epochs even on a retry. If the same scenario repeats
--- immediately, use the other round's values when last matches the measured epoch.
function Payloads.Epochs(scenario: number, round: number, attempt: number, last: number?): (number, number)
	local slot = ((scenario - 1) * 2 + (round - 1) % 2) * 2 + (attempt - 1) % 2
	if slot % 63 + 1 == last then
		slot = bit32.bxor(slot, 2)
	end
	local epoch = slot % 63 + 1
	return epoch + 64, epoch
end

export type EntityWorld = {
	Rng: Random,
	Count: number,
	Pos: { Vector3 },
	Vel: { Vector3 },
	Rot: { Vector3 },
	Spin: { Vector3 },
	Hp: { number },
	Flags: { { boolean } },
}

function Payloads.NewWorld(seed: number, count: number): EntityWorld
	local rng = Random.new(seed)
	local world: EntityWorld = {
		Rng = rng,
		Count = count,
		Pos = table.create(count) :: { Vector3 },
		Vel = table.create(count) :: { Vector3 },
		Rot = table.create(count) :: { Vector3 },
		Spin = table.create(count) :: { Vector3 },
		Hp = table.create(count) :: { number },
		Flags = table.create(count) :: { { boolean } },
	}
	for i = 1, count do
		world.Pos[i] = Vector3.new(rng:NextNumber(-500, 500), rng:NextNumber(0, 200), rng:NextNumber(-500, 500))
		world.Vel[i] = Vector3.new(rng:NextNumber(-16, 16), rng:NextNumber(-2, 2), rng:NextNumber(-16, 16))
		world.Rot[i] =
			Vector3.new(rng:NextNumber(-PI * 0.5, PI * 0.5), rng:NextNumber(-PI, PI), rng:NextNumber(-0.3, 0.3))
		world.Spin[i] = Vector3.new(rng:NextNumber(-0.5, 0.5), rng:NextNumber(-3, 3), rng:NextNumber(-0.5, 0.5))
		world.Hp[i] = rng:NextInteger(0, 100)
		world.Flags[i] =
			{ rng:NextNumber() < 0.9, rng:NextNumber() < 0.2, rng:NextNumber() < 0.4, rng:NextNumber() < 0.7 }
	end
	return world
end

--- Advances the simulation by dt seconds (positions, rotations, hp and flags all
--- change).
function Payloads.Step(world: EntityWorld, dt: number)
	local rng = world.Rng
	for i = 1, world.Count do
		local p = world.Pos[i] + world.Vel[i] * dt
		local v = world.Vel[i]
		-- Bounce inside the arena to keep positions in range.
		local x, y, z = p.X, p.Y, p.Z
		local vx, vy, vz = v.X, v.Y, v.Z
		if x < -500 or x > 500 then
			vx = -vx
			x = math.clamp(x, -500, 500)
		end
		if y < 0 or y > 200 then
			vy = -vy
			y = math.clamp(y, 0, 200)
		end
		if z < -500 or z > 500 then
			vz = -vz
			z = math.clamp(z, -500, 500)
		end
		world.Pos[i] = Vector3.new(x, y, z)
		world.Vel[i] = Vector3.new(vx + rng:NextNumber(-1, 1), vy, vz + rng:NextNumber(-1, 1))
		local r = world.Rot[i] + world.Spin[i] * dt
		world.Rot[i] = Vector3.new(math.clamp(r.X, -PI * 0.5, PI * 0.5), wrapAngle(r.Y), math.clamp(r.Z, -0.3, 0.3))
		if rng:NextNumber() < 0.05 then
			world.Hp[i] = math.clamp(world.Hp[i] + rng:NextInteger(-10, 10), 0, 100)
		end
		local flags = world.Flags[i]
		if rng:NextNumber() < 0.02 then
			flags[2] = not flags[2]
		end
		if rng:NextNumber() < 0.05 then
			flags[3] = not flags[3]
		end
		if rng:NextNumber() < 0.05 then
			flags[4] = not flags[4]
		end
	end
end

--- Some libraries retain the list until their frame flush, so return a fresh one.
function Payloads.Entities(world: EntityWorld, epoch: number): { Entity }
	local count = world.Count
	local list = table.create(count) :: { Entity }
	for i = 1, count do
		local flags = world.Flags[i]
		list[i] = {
			id = if i == 1 then epoch else 1000 + i,
			pos = world.Pos[i],
			rot = world.Rot[i],
			hp = world.Hp[i],
			alive = flags[1],
			crouching = flags[2],
			sprinting = flags[3],
			grounded = flags[4],
		}
	end
	return list
end

function Payloads.Bools(rng: Random, count: number, epoch: number): { boolean }
	local list = table.create(count) :: { boolean }
	for i = 1, count do
		if i <= 8 then
			list[i] = bit32.extract(epoch, i - 1) == 1
		else
			list[i] = rng:NextNumber() < 0.5
		end
	end
	return list
end

function Payloads.BoolsEpoch(list: { boolean }): number
	local epoch = 0
	for i = 1, 8 do
		if list[i] then
			epoch += bit32.lshift(1, i - 1)
		end
	end
	return epoch
end

local NAMES = {
	"Builderman",
	"Shedletsky",
	"Telamon",
	"Stickmasterluke",
	"Merely",
	"Roblox",
	"Guest",
	"Noob",
	"Ninja",
	"Pixel",
	"Voxel",
	"Comet",
	"Nova",
	"Ember",
	"Frost",
	"Echo",
}
local TITLES = { "Grand Champion", "Rookie", "Veteran", "Speedrunner", "Builder", "Trader", "Mythic" }
local GUILDS = { "Night Owls", "Red Team", "Blue Team", "The Guild", "Sky Pirates", "Ironclad" }
local MOTTOS = { "Never give up", "Fortune favours the bold", "Build, break, repeat", "gg" }
local LANGUAGES = { "en-US", "de-DE", "pt-BR", "ja-JP", "es-ES" }
local WORDS = {
	"hello",
	"anyone",
	"trading",
	"rare",
	"sword",
	"for",
	"pets",
	"meet",
	"at",
	"spawn",
	"lol",
	"gg",
	"wp",
	"brb",
	"need",
	"help",
	"with",
	"the",
	"boss",
	"fight",
	"who",
	"wants",
	"to",
	"team",
	"up",
}

function Payloads.Mixed(rng: Random, epoch: number): Mixed
	local message: string? = nil
	if rng:NextNumber() < 0.7 then
		local n = rng:NextInteger(3, 14)
		local parts = table.create(n)
		for i = 1, n do
			parts[i] = WORDS[rng:NextInteger(1, #WORDS)]
		end
		message = string.sub(table.concat(parts, " "), 1, 128)
	end
	local guild = nil
	if rng:NextNumber() < 0.6 then
		guild = {
			name = GUILDS[rng:NextInteger(1, #GUILDS)],
			rank = rng:NextInteger(0, 10),
			motto = if rng:NextNumber() < 0.5 then MOTTOS[rng:NextInteger(1, #MOTTOS)] else nil,
		}
	end
	return {
		name = NAMES[rng:NextInteger(1, #NAMES)] .. "_" .. tostring(rng:NextInteger(1, 9999)),
		title = if rng:NextNumber() < 0.5 then TITLES[rng:NextInteger(1, #TITLES)] else nil,
		level = epoch,
		guild = guild,
		settings = {
			volume = rng:NextInteger(0, 100),
			sensitivity = f32(rng:NextNumber(0.05, 2)),
			language = if rng:NextNumber() < 0.8 then LANGUAGES[rng:NextInteger(1, #LANGUAGES)] else nil,
		},
		lastMessage = message,
	}
end

function Payloads.SmallValue(rng: Random): number
	return f32(rng:NextNumber(-1000, 1000))
end

-- Names average nine bytes and never exceed 16. Two u16 fields, a length byte, a u8
-- rarity and a boolean bring a tightly packed record to about 16 bytes.
local ITEM_NAMES = {
	"Wooden Sword",
	"Iron Sword",
	"Steel Axe",
	"Pickaxe",
	"Fishing Rod",
	"Health Potion",
	"Mana Potion",
	"Bread",
	"Apple",
	"Cooked Fish",
	"Iron Ore",
	"Gold Ore",
	"Diamond",
	"Oak Log",
	"Stone",
	"Rope",
	"Torch",
	"Arrow",
	"Longbow",
	"Shield",
	"Helmet",
	"Chestplate",
	"Boots",
	"Ring of Speed",
	"Amulet",
	"Pet Egg",
	"Mythic Egg",
	"Dragon Scale",
	"Phoenix Feather",
	"Map Fragment",
	"Old Key",
	"Gem",
}

--- Return count fresh inventory records with the phase epoch in rev.
function Payloads.Inventory(rng: Random, count: number, epoch: number): Types.Inventory
	local items = table.create(count) :: { Types.Item }
	for i = 1, count do
		items[i] = {
			id = rng:NextInteger(1, 5000),
			count = if rng:NextNumber() < 0.8 then rng:NextInteger(1, 99) else rng:NextInteger(100, 9999),
			name = ITEM_NAMES[rng:NextInteger(1, #ITEM_NAMES)],
			rarity = rng:NextInteger(0, 5),
			equipped = rng:NextNumber() < 0.1,
		}
	end
	return { rev = epoch, gold = rng:NextInteger(0, 10000000), items = items }
end

-- The orchestrator creates the anchored targets before the run. A persistent Model
-- keeps them from streaming out.
Payloads.TARGET_FOLDER = "BenchTargets"

function Payloads.TargetName(index: number): string
	return string.format("Target%02d", index)
end

--- Both peers need identical S10 indices. List parts first, then players by UserId.
--- Clients wait up to timeout seconds for replication.
function Payloads.TargetPool(count: number, timeout: number?): { Instance }
	local pool = {}
	local folder = workspace:FindFirstChild(Payloads.TARGET_FOLDER)
	if folder == nil and timeout then
		folder = workspace:WaitForChild(Payloads.TARGET_FOLDER, timeout)
	end
	if folder then
		for i = 1, count do
			local name = Payloads.TargetName(i)
			local part = folder:FindFirstChild(name)
			if part == nil and timeout then
				part = folder:WaitForChild(name, timeout)
			end
			if part then
				table.insert(pool, part)
			end
		end
	end
	local players: { Player } = game:GetService("Players"):GetPlayers()
	table.sort(players, function(a: Player, b: Player): boolean
		return a.UserId < b.UserId
	end)
	for _, player in players do
		table.insert(pool, player)
	end
	return pool
end

--- Rotate through the pool with wraparound so every part and player appears. The first
--- target's hp carries the phase epoch.
function Payloads.Targets(
	pool: { Instance },
	rng: Random,
	count: number,
	epoch: number,
	shift: number
): { Types.TargetState }
	local n = math.max(#pool, 1)
	local list = table.create(count) :: { Types.TargetState }
	for i = 1, count do
		list[i] = {
			target = pool[(i - 1 + shift) % n + 1],
			hp = if i == 1 then epoch else rng:NextInteger(0, 100),
			pos = Vector3.new(rng:NextNumber(-500, 500), rng:NextNumber(0, 200), rng:NextNumber(-500, 500)),
		}
	end
	return list
end

--- Return the target, position, unit normal and weapon. The weapon carries the phase
--- epoch.
function Payloads.Hit(pool: { Instance }, rng: Random, epoch: number): (Instance, Vector3, Vector3, number)
	local target = pool[rng:NextInteger(1, math.max(#pool, 1))]
	local pos = Vector3.new(rng:NextNumber(-500, 500), rng:NextNumber(0, 200), rng:NextNumber(-500, 500))
	local x, y, z = rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), rng:NextNumber(-1, 1)
	local m = math.sqrt(x * x + y * y + z * z)
	local normal = if m > 0.001 then Vector3.new(x / m, y / m, z / m) else Vector3.new(0, 1, 0)
	return target, pos, normal, epoch
end

function Payloads.ManyName(index: number): string
	return string.format("Event%03d", index)
end

function Payloads.ManyValue(rng: Random): number
	return f32(rng:NextNumber(-1000, 1000))
end

return Payloads
