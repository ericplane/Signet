--!strict
-- These Guards run on the server and refuse events with malformed payloads or failing
-- getters.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

-- Edit mode may report both realms.
if RunService:IsClient() and not RunService:IsServer() then
	error("SignetGuards is server-only: require it from a server Script (Signet runs Guards on the server)", 2)
end

--- Struct Guards receive the current server time and the time of the player's last
--- accepted event. LastAccepted is zero before the first.
export type GuardContext = { read Event: string, read Now: number, read LastAccepted: number }
--- A Guard accepts an event by returning true. When it returns false, a short text
--- after it can say why.
export type Guard<A...> = (player: Player, A...) -> (boolean, ...string?)
--- A getter reads the value to check from the player and the same arguments `A...` that
--- the face passes to its Guard.
export type Get<R, A...> = (player: Player, A...) -> R
--- A limit is a number or a getter that supplies one for each event, such as the
--- cooldown of the weapon in use. Returning `math.huge` lifts the limit, except that a
--- wait of that length never ends.
export type Limit<A...> = number | Get<number?, A...>
--- A target supplies a Vector3, the nearest point of a BasePart, a character's or
--- Player's root part, or the pivot of any other Model. Non-finite positions fail the
--- check.
export type Target = Vector3 | BasePart | Model | Player
--- A key identifies an ability, item or entity. Values outside these types fail the
--- check.
export type Key = string | number | boolean | Instance | EnumItem
--- Supply a fixed container or look one up per player.
export type Container = Instance | (player: Player) -> Instance?
--- Returns the server's position for the player or what they control, such as a
--- vehicle, mount, seat or turret.
export type From = (player: Player) -> Target?
--- Supplies a ray test for LineOfSight, such as
--- `Workspace:Raycast(origin, direction, params)` with your own params. The last
--- argument is the target's character or model, if it has one, for you to exclude.
export type Raycast = (origin: Vector3, direction: Vector3, player: Player, target: Instance?) -> RaycastResult?

--- Configures `Guards.Cooldown`.
export type CooldownOptions<A...> = {
	--- Lets an event come this many seconds early and adds them to the next wait. The
	--- default is 0.1. The allowance must be less than `seconds` and counts for at most
	--- half of it.
	read Slack: number?,
	--- Tracks a separate cooldown for each of the player's keys, such as an ability or
	--- item id.
	read Key: Get<Key?, A...>?,
	--- Stores up to 128 keys per player by default. Once full, the Guard refuses new
	--- keys until one cools down.
	read MaxKeys: number?,
}
--- Configures `Guards.Distance`.
export type DistanceOptions = {
	--- Adds this many studs to `maxStuds`. The default is 2.
	read Slack: number?,
	--- Sets the speed in studs per second allowed during the round trip. A missing
	--- speed falls back to the configured speed or the faster WalkSpeed of player and
	--- target, but at least 16.
	read PingSpeed: (number | (player: Player) -> number?)?,
	--- Supplies the player's position. The default is Configure's PlayerPosition or, if
	--- unset, the character's root part.
	read From: From?,
}
--- Configures `Guards.MaxSpeed`.
export type MaxSpeedOptions = {
	--- Allows 2 studs for lag by default.
	read Slack: number?,
	--- Supplies the server position from which movement checks restart after a reset or
	--- a pause. The default is Configure's PlayerPosition or, if unset, the character's
	--- root part.
	read From: From?,
	--- Compares a claim with the last accepted one for this many seconds. After a
	--- longer pause the check restarts from the server position. The default of 1 is
	--- also the least.
	read MaxPause: number?,
}
--- Configures `Guards.Owner` with either setting. Without one, a player owns what their
--- Character and Backpack hold.
export type OwnerOptions = {
	--- Names the attribute that stores the owner's UserId on the instance or on an
	--- ancestor, such as a turret or plot. The nearest one decides.
	read Attribute: string?,
	--- Looks up the instance's owner in your records. Returns the Player or their
	--- UserId, or nil if there is none.
	read OwnerOf: ((instance: Instance) -> (Player | number)?)?,
}
--- Configures `Guards.Rate`.
export type RateOptions<A...> = {
	--- Tracks a separate rate limit for each of the player's keys.
	read Key: Get<Key?, A...>?,
	--- Stores up to 128 keys per player by default. Once full, the Guard refuses new
	--- keys until a window ends.
	read MaxKeys: number?,
}
--- Configures `Guards.Budget`.
export type BudgetOptions<A...> = {
	--- Limits how much a player can save and spend at once. The default is one second's
	--- allowance, `perSecond`, but at least 1.
	read Burst: Limit<A...>?,
	--- Tracks a separate budget for each of the player's keys.
	read Key: Get<Key?, A...>?,
	--- Stores up to 128 keys per player by default. Once full, the Guard refuses new
	--- keys until a budget refills.
	read MaxKeys: number?,
}
--- Configures `Guards.Unique`.
export type UniqueOptions = {
	--- Stores up to 128 keys per player by default. Once full, the Guard refuses new
	--- keys until a window ends.
	read MaxKeys: number?,
}
--- Configures `Guards.Increasing`.
export type IncreasingOptions<A...> = {
	--- Tracks a separate counter for each of the player's keys.
	read Key: Get<Key?, A...>?,
	--- Counters never expire. The Guard refuses new keys at the limit, which defaults
	--- to 128 counters per player.
	read MaxKeys: number?,
	--- Limits how far a counter can advance in one event. By default there is no limit.
	read MaxStep: Limit<A...>?,
	--- Sets where a counter stands before its first event, such as a saved checkpoint.
	--- The default is 0 with `MaxStep`. Without either, any first value passes.
	read Start: Limit<A...>?,
}
--- Configures `Guards.LineOfSight`.
export type LineOfSightOptions = {
	--- Sets the ray's origin. The default is Configure's PlayerPosition or, if unset,
	--- the character's Head.
	read From: From?,
	--- Allows the ray to stop this many studs short of the target. The default is 1.
	read Slack: number?,
	--- Supplies a ray test. By default `Workspace:Raycast` stops at parts that collide
	--- and ignores water, the player's character, the target's body and any Instance
	--- returned by `From` such as a vehicle or turret.
	read Raycast: Raycast?,
}
--- Configures `Guards.HitAt`.
export type HitAtOptions<A...> = {
	--- Sets how far a hit can land from the target's recorded root or pivot in studs.
	--- The default of 3 covers a character from root to feet.
	read Radius: Limit<A...>?,
	--- Adds this many studs to `Radius`. The default is 1.
	read Slack: number?,
	--- Allows for engine interpolation and a client frame. By default the target on
	--- screen can lag the received position by 0.2 seconds.
	read Interp: number?,
	--- A timestamp may be at most `ping + Band` seconds old on arrival. Band allows 0.1
	--- seconds by default for jitter and frame time.
	read Band: number?,
}
--- Guards.Configure sets defaults for all Guards. Omitted settings return to their
--- original defaults.
export type Settings = {
	--- Supplies the player's position when a Guard has no `From`. Pass the same
	--- function as Signet's `Config.Server.PlayerPosition`. The default uses the
	--- character's HumanoidRootPart or, failing that, its PrimaryPart.
	read PlayerPosition: ((player: Player) -> Vector3?)?,
	--- Sets Distance's default PingSpeed in studs per second as a number or per-player
	--- getter. The fallback is the faster WalkSpeed of player and target, but at least
	--- 16.
	read PingSpeed: (number | (player: Player) -> number?)?,
}

--- With `Guards.For(face)`, each getter receives exactly the arguments the face passes
--- to its Guard.
export type Kit<A...> = {
	--- Accepts one event per `seconds`, allowing Slack seconds of jitter.
	read Cooldown: (seconds: Limit<A...>, options: CooldownOptions<A...>?) -> Guard<A...>,
	--- Checks the target's distance in studs with slack and a round-trip ping
	--- allowance.
	read Distance: (
		getTarget: Get<Target?, A...>,
		maxStuds: Limit<A...>,
		options: DistanceOptions?
	) -> Guard<A...>,
	--- Bounds movement between accepted positions by elapsed time and a carried lag
	--- allowance.
	read MaxSpeed: (
		getPosition: Get<Vector3?, A...>,
		studsPerSecond: Limit<A...>,
		options: MaxSpeedOptions?
	) -> Guard<A...>,
	--- Accepts finite values in the inclusive range.
	read Range: (getValue: Get<number?, A...>, min: Limit<A...>, max: Limit<A...>) -> Guard<A...>,
	--- Checks ownership through the player's containers, an owner attribute or a
	--- supplied lookup.
	read Owner: (getInstance: Get<Instance?, A...>, options: OwnerOptions?) -> Guard<A...>,
	--- Accepts descendants of the container and excludes the container itself.
	read Within: (getInstance: Get<Instance?, A...>, container: Container) -> Guard<A...>,
	--- Limits accepted events to a count per sliding window, per player or key.
	read Rate: (count: Limit<A...>, seconds: Limit<A...>, options: RateOptions<A...>?) -> Guard<A...>,
	--- Charges a token bucket for the event's cost, up to the configured burst.
	read Budget: (
		getCost: Get<number?, A...>,
		perSecond: Limit<A...>,
		options: BudgetOptions<A...>?
	) -> Guard<A...>,
	--- Accepts each key once per player within the configured window.
	read Unique: (getKey: Get<Key?, A...>, seconds: Limit<A...>, options: UniqueOptions?) -> Guard<A...>,
	--- Accepts finite counters that advance within the configured step limit.
	read Increasing: (getValue: Get<number?, A...>, options: IncreasingOptions<A...>?) -> Guard<A...>,
	--- Compares a claim with the server value, allowing tolerance for numbers and
	--- vectors.
	read Matches: <T>(getClaim: Get<T?, A...>, getTruth: Get<T?, A...>, tolerance: Limit<A...>?) -> Guard<A...>,
	--- Checks a value against a live server-side set or predicate.
	read OneOf: <V>(
		getValue: Get<V?, A...>,
		allowed: { [V]: boolean } | (player: Player, value: V) -> boolean
	) -> Guard<A...>,
	--- Accepts a target visible from the player's origin within the configured slack.
	read LineOfSight: (getTarget: Get<Target?, A...>, options: LineOfSightOptions?) -> Guard<A...>,
	--- Checks the claimed hit against the target's recorded position within the rewind
	--- window.
	read HitAt: (
		getTarget: Get<Instance?, A...>,
		getPoint: Get<Vector3?, A...>,
		getStamp: Get<number?, A...>,
		options: HitAtOptions<A...>?
	) -> Guard<A...>,
	--- Wraps a named predicate and refuses the event if the predicate fails.
	read Custom: (name: string, check: Guard<A...>) -> Guard<A...>,
	--- Inverts the Guard's verdict unless the input was unreadable. Malformed input
	--- stays refused.
	read Not: (guard: Guard<A...>) -> Guard<A...>,
	--- Runs Guards in order until one refuses the event.
	read All: (...Guard<A...>) -> Guard<A...>,
	--- Runs Guards in order until one accepts the event.
	read Any: (...Guard<A...>) -> Guard<A...>,
}

-- A check accepts with `true, nil, undo`. Whoever refuses the same event later calls
-- `undo`, so a refused event uses up no cooldown, budget or key. Signet does the same
-- between the Guards of a face.
type Check = (player: Player, ...any) -> (boolean, ...any)
-- Each player has a set of keys. When a key reaches its `Until` time, another key can
-- take its place.
type Slots = { Count: number, Values: { [any]: any }, Until: { [any]: number } }
-- Only accepted claims advance the history. Elapsed time replenishes the lag allowance.
-- Teleported leaves Carry open because the speed limit may depend on the next event.
type History = { Position: Vector3, Time: number, Character: Model?, Carry: number? }
-- Every Guard has a record. Slots to Until hold what its last accepted event replaced.
type State = {
	Name: string,
	Check: Check,
	Inside: { State },
	Players: { [any]: any }?,
	MaxKeys: number,
	Raised: boolean,
	Full: boolean,
	Slots: Slots?,
	Key: any,
	Value: any,
	Until: number?,
}

local COOLDOWN_SLACK = 0.1 -- seconds of jitter between two events
local DISTANCE_SLACK = 2 -- studs
local SPEED_SLACK = 2 -- studs
local SIGHT_SLACK = 1 -- studs
local DEFAULT_WALK_SPEED = 16 -- studs per second, the Humanoid default
local MAX_PING = 1 -- seconds of ping that count towards an allowance
local MAX_KEYS = 128
local MAX_PAUSE = 1 -- seconds between claims that MaxSpeed compares
-- Allow one second of movement from the reset anchor for network delay.
local RESET_WINDOW = 1
-- An unlimited speed times zero seconds would be NaN.
local FASTEST = 1e15
-- Rounding can make two times differ by less than they should.
local ROUNDING = 1e-6 -- seconds
local RATE_RING = 16
-- The samples cover two seconds, the longest that HitAt can look back. Heartbeats
-- faster than SAMPLE_STEP replace the newest sample until it is far enough from the one
-- before.
local HISTORY_SAMPLES = 162
local SAMPLE_BYTES = 20
local SAMPLE_STEP = 0.0125 -- seconds
-- A target may have been anywhere between two samples this many seconds apart.
local SAMPLE_GAP = 1
local HIT_RADIUS = 3 -- studs from a character's root to its feet
local HIT_SLACK = 1 -- studs
-- Allow for the engine's undocumented interpolation delay and one client frame, in
-- seconds.
local HIT_INTERP = 0.2
local HIT_BAND = 0.1 -- seconds for jitter, the client flush and the server frame
-- Match t.Timestamp's allowance in seconds for a stamp ahead of the server.
local HIT_AHEAD = 0.05
local PING_TAU = 2 -- seconds for the per-player ping average's time constant
local QUOTED = 40 -- bytes of client text that a reason repeats

local WEAK_KEYS = table.freeze({ __mode = "k" })
-- Dispatch marks the Guard context with this __metatable.
local CONTEXT = "Signet.GuardContext"
local NOKEY = table.freeze({})
-- Only these limits can be below zero.
local SIGNED: { [string]: boolean } = table.freeze({ min = true, max = true, ["options.Start"] = true }) :: any

--- These server checks run before listeners or a handler. Attach one to a face with
--- `arena.Swing.Guard(Guards.Cooldown(0.5))`. Malformed payloads and failing getters
--- also cause refusals.
local Guards = {}

local settings: Settings = {}

-- Weak keys let unused Guards go.
local stores: { [{ [any]: any }]: true } = setmetatable({}, WEAK_KEYS) :: any
local histories: { [{ [any]: any }]: true } = setmetatable({}, WEAK_KEYS) :: any
local made: { [any]: State } = setmetatable({}, WEAK_KEYS) :: any

-- Records keep their players and keys. Roblox can collect the Luau wrapper of an
-- Instance that still lives, and a weak key could then lose the record of a claimed
-- reward. PlayerRemoving clears the records of a player.
local function newStore(): { [any]: any }
	local store: { [any]: any } = {}
	stores[store] = true
	return store
end

Players.PlayerRemoving:Connect(function(player: Player)
	for store in stores do
		store[player] = nil
	end
end)

local function finite(value: any): boolean
	return type(value) == "number" and value - value == 0
end

-- Test players are tables with a UserId.
local function isPlayer(value: any): boolean
	return (typeof(value) == "Instance" and (value :: Instance):IsA("Player"))
		or (typeof(value) == "table" and type(rawget(value :: any, "UserId")) == "number")
end

-- Refusals and their reasons --------------------------------------------------

-- A bad payload or a failing getter can make input unreadable. `Guards.Not` must
-- preserve the refusal in that case.
local unread = false

-- Only the outermost Guard puts a refusal into words, so a refusal inside `Any` costs
-- no text when a later Guard accepts. Without a form, `first` is the finished text.
local lead = ""
local form: string? = nil
local first: any, second: any, third: any = nil, nil, nil

local function refuse(text: string?, a: any?, b: any?, c: any?): boolean
	lead, form, first, second, third = "", text, a, b, c
	return false
end

local function unreadable(text: string?, a: any?): boolean
	unread = true
	return refuse(text, a)
end

local function digits(value: number): string
	if value % 1 == 0 and math.abs(value) < 2 ^ 53 then
		return string.format("%d", value)
	elseif not (math.abs(value) < 2 ^ 53) then
		return tostring(value)
	elseif math.abs(value) < 0.01 then
		return string.format("%.2g", value)
	end
	local text = string.gsub(string.format("%.2f", value), "%.?0+$", "")
	return text
end

-- Names and payloads can come from a client. A line break in one could forge a log
-- line.
local function quoted(text: string): string?
	if #text > QUOTED or utf8.len(text) == nil or string.find(text, "%c") ~= nil then
		return nil
	end
	return `"{text}"`
end

local function show(value: any): string
	local kind = typeof(value)
	if kind == "number" then
		return digits(value)
	elseif kind == "string" then
		return quoted(value) or `a string of {#value} bytes`
	elseif kind == "Instance" then
		return quoted(value.Name) or `a {value.ClassName}`
	elseif kind == "Vector3" then
		return `({digits(value.X)}, {digits(value.Y)}, {digits(value.Z)})`
	elseif kind == "nil" or kind == "boolean" or kind == "EnumItem" then
		return tostring(value)
	end
	return `a {kind}`
end

-- Names a value that a Guard cannot use.
local function noun(value: any): string
	local kind = typeof(value)
	if kind == "number" or kind == "Vector3" then
		return "not finite"
	elseif isPlayer(value) then
		return "a Player without a known position"
	elseif kind == "Instance" then
		return `a {value.ClassName}`
	end
	return if kind == "nil" then "nil" else `a {kind}`
end

local function reason(): string
	return lead .. if form ~= nil then string.format(form, show(first), show(second), show(third)) else tostring(first)
end

local function newState(name: string, maxKeys: number?): State
	return {
		Name = name,
		Check = nil :: any,
		Inside = {},
		Players = nil,
		MaxKeys = maxKeys or MAX_KEYS,
		Raised = false,
		Full = false,
		Slots = nil,
		Key = nil,
		Value = nil,
		Until = nil,
	}
end

local function expose(self: State, check: Check): any
	self.Check = check
	local function guard(player: Player, ...: any): (boolean, ...any)
		local passed, _, undo = check(player, ...)
		if passed then
			return true, nil, undo
		end
		return false, reason()
	end
	made[guard] = self
	return guard
end

-- A getter that raises needs fixing. Warn once per Guard so repeated bad payloads
-- cannot flood the log.
local function raised(self: State, what: string, err: any): boolean
	local text = `{self.Name}: {what} raised ({tostring(err)})`
	if not self.Raised then
		self.Raised = true
		warn(`SignetGuards.{text}; the event is refused. Shown once per guard.`)
	end
	return unreadable(nil, text)
end

-- A full table silently refuses every new key, including legitimate ones. Warn once per
-- Guard.
local function full(self: State, frees: string): boolean
	local maxKeys = self.MaxKeys
	if not self.Full then
		self.Full = true
		warn(
			`SignetGuards.{self.Name}: a player reached {maxKeys} keys (MaxKeys); a new key is refused until {frees}. `
				.. "Raise MaxKeys if honest players need more. Shown once per guard."
		)
	end
	return unreadable(nil, `{self.Name}: the player has {maxKeys} keys (MaxKeys) and none is free`)
end

-- Guard arguments and errors --------------------------------------------------

-- Match instance paths and quoted loadstring chunk names.
local function inPackage(source: string, rootName: string): boolean
	local from = 1
	while true do
		local at = string.find(source, rootName, from, true)
		if at == nil then
			return false
		end
		local before = if at > 1 then string.sub(source, at - 1, at - 1) else ""
		local after = string.sub(source, at + #rootName, at + #rootName)
		if
			(before == "" or before == '"' or before == "=" or before == "@")
			and (after == "" or after == "." or after == '"')
		then
			return true
		end
		from = at + 1
	end
end

-- Inlining changes stack depth, so find the caller by source.
local function argError(name: string, message: string): never
	local text = `SignetGuards.{name}: {message}`
	local rootName = script:GetFullName()
	local level = 2
	while true do
		local source = debug.info(level, "s")
		if source == nil then
			error(text, 2)
		end
		if source ~= "[C]" and not inPackage(source, rootName) then
			error(text, level)
		end
		level += 1
	end
end

local function badOptions(options: any, known: { string }): string?
	if options == nil then
		return nil
	end
	if type(options) ~= "table" then
		return `options must be a table, got {typeof(options)}`
	end
	for key in options do
		if type(key) ~= "string" or table.find(known, key) == nil then
			return `unknown option {tostring(key)} (options: {table.concat(known, ", ")})`
		end
	end
	return nil
end

local function badAmount(value: any, label: string, positive: boolean): string?
	if not finite(value) or value < 0 or (positive and value == 0) then
		local wanted = if positive then "a positive finite number" else "a finite number >= 0"
		return `{label} must be {wanted}, got {tostring(value)}`
	end
	return nil
end

local function badLimit(value: any, label: string, positive: boolean): string?
	return if type(value) == "function" then nil else badAmount(value, label, positive)
end

local function badFunction(value: any, label: string, optional: boolean): string?
	if (value == nil and optional) or type(value) == "function" then
		return nil
	end
	return `{label} must be a function, got {typeof(value)}`
end

local function badSpeed(value: any, label: string): string?
	if value == nil or type(value) == "function" then
		return nil
	end
	return if type(value) == "number"
		then badAmount(value, label, false)
		else `{label} must be a number or a function, got {typeof(value)}`
end

local function badMaxKeys(value: any): string?
	if value ~= nil and not (finite(value) and value >= 1 and value % 1 == 0) then
		return `MaxKeys must be a whole number >= 1, got {tostring(value)}`
	end
	return nil
end

local function validate(name: string, ...: string?)
	for i = 1, select("#", ...) do
		local problem = select(i, ...)
		if problem ~= nil then
			argError(name, problem)
		end
	end
end

-- Reading an event ------------------------------------------------------------

-- Struct faces pass the event's time in a context after the payload. A tuple argument
-- can copy the context's fields but not its metatable. The arguments are those of the
-- event without the player. A context without a finite time gives nil and refuses.
local function clock(self: State, _: any, ...: any): number?
	if select("#", ...) == 1 then
		local context = ...
		if type(context) == "table" and getmetatable(context) == CONTEXT then
			local now = context.Now
			if finite(now) then
				return now
			end
			unreadable(nil, `{self.Name}: the event has no time`)
			return nil
		end
	end
	return Workspace:GetServerTimeNow()
end

-- A limit that cannot be read gives nil and refuses.
local function ask(self: State, limit: any, what: string, player: Player, ...: any): number?
	if type(limit) == "number" then
		return limit
	end
	local ok, value = pcall(limit, player, ...)
	if not ok then
		raised(self, what, value)
		return nil
	end
	local signed = SIGNED[what]
	if type(value) == "number" and value == value and (signed or value >= 0) then
		return value
	end
	unreadable(nil, `{self.Name}: {what} is {show(value)}, not a number{if signed then "" else " >= 0"}`)
	return nil
end

local function finiteVector(value: any): Vector3?
	if typeof(value) ~= "Vector3" then
		return nil
	end
	local x, y, z = value.X, value.Y, value.Z
	return if x - x == 0 and y - y == 0 and z - z == 0 then value else nil
end

-- The squared distance between two points.
local function apart(a: Vector3, b: Vector3): number
	local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
	return dx * dx + dy * dy + dz * dz
end

-- Positions and ping ----------------------------------------------------------

local function partIn(model: Instance, name: string): BasePart?
	local part = model:FindFirstChild(name)
	return if part ~= nil and part:IsA("BasePart") then part else nil
end

local function rootPosition(player: Player): Vector3?
	local character = player.Character
	if character == nil then
		return nil
	end
	local root = partIn(character, "HumanoidRootPart") or character.PrimaryPart
	return if root ~= nil then finiteVector(root.Position) else nil
end

-- An R6 character's pivot is its Head. Measure characters from the root.
local function modelPosition(model: Model): Vector3?
	local root = partIn(model, "HumanoidRootPart")
	return finiteVector(if root ~= nil then root.Position else model:GetPivot().Position)
end

local function targetPosition(target: any): Vector3?
	local kind = typeof(target)
	if kind == "Vector3" then
		return finiteVector(target)
	elseif target == Workspace or (kind == "Instance" and target:IsA("Terrain")) then
		-- A client can name these too, and both report the centre of the world.
		return nil
	elseif kind == "Instance" and target:IsA("BasePart") then
		return finiteVector(target.Position)
	elseif kind == "Instance" and target:IsA("Model") then
		return modelPosition(target)
	elseif isPlayer(target) then
		local position = settings.PlayerPosition
		return if position ~= nil then finiteVector(position(target)) else rootPosition(target)
	end
	return nil
end

-- LineOfSight needs to exclude the Instance returned by From, so keep the getter's
-- answer alongside the position.
local function resolveTarget(get: (...any) -> any, player: Player, ...: any): (Vector3?, any)
	local target = get(player, ...)
	return targetPosition(target), target
end

-- The point in the part's box that is nearest to `from`.
local function nearestIn(part: BasePart, from: Vector3): Vector3
	local frame, half = part.CFrame, part.Size / 2
	local at = frame:PointToObjectSpace(from)
	return frame
		* Vector3.new(
			math.clamp(at.X, -half.X, half.X),
			math.clamp(at.Y, -half.Y, half.Y),
			math.clamp(at.Z, -half.Z, half.Z)
		)
end

-- Use From, then the configured PlayerPosition, then the character root in order of
-- preference. A getter error returns false.
local function locate(self: State, from: From?, player: Player): (boolean, Vector3?, Instance?)
	local source: ((player: Player) -> any)? = from
	local label = "options.From"
	if source == nil then
		source = settings.PlayerPosition
		label = "Configure's PlayerPosition"
	end
	if source == nil then
		return true, rootPosition(player), nil
	end
	local ok, value, answer = pcall(resolveTarget, source, player)
	if not ok then
		return raised(self, label, value), nil, nil
	end
	return true, value, if typeof(answer) == "Instance" then answer else nil
end

-- Returns the WalkSpeed of a Player, a character or its limb, or zero for anything
-- else.
local function walkSpeed(value: any): number
	local body: any = value
	if isPlayer(value) then
		body = value.Character
	elseif typeof(value) == "Instance" and (value :: Instance):IsA("BasePart") then
		body = (value :: Instance).Parent
	end
	if typeof(body) ~= "Instance" then
		return 0
	end
	local humanoid = (body :: Instance):FindFirstChildOfClass("Humanoid")
	return if humanoid ~= nil and finite(humanoid.WalkSpeed) then humanoid.WalkSpeed else 0
end

-- A getter error returns false, nil. A missing source or unusable answer returns true,
-- nil so another source can supply the speed.
local function askSpeed(self: State, source: any, label: string, player: Player): (boolean, number?)
	if type(source) == "number" or source == nil then
		return true, source
	end
	local ok, value = pcall(source, player)
	if not ok then
		return raised(self, label, value), nil
	end
	return true, if finite(value) and (value :: number) >= 0 then value else nil
end

-- Try the Guard's PingSpeed, Configure's PingSpeed and WalkSpeed in order. A getter
-- that raises stops the search and refuses the event.
local function pingSpeed(self: State, option: any, player: Player, target: any): number?
	local ok, speed = askSpeed(self, option, "options.PingSpeed", player)
	if ok and speed == nil then
		ok, speed = askSpeed(self, settings.PingSpeed, "Configure's PingSpeed", player)
	end
	if not ok then
		return nil
	end
	-- The target can move while the player stands still.
	return speed or math.max(walkSpeed(player), walkSpeed(target), DEFAULT_WALK_SPEED)
end

-- Cap the round trip. An unavailable ping adds no allowance.
local function ping(player: Player): number
	local ok, value = pcall((player :: any).GetNetworkPing, player)
	if not ok or not finite(value) or value <= 0 then
		return 0
	end
	return if value > MAX_PING then MAX_PING else value
end

-- Per-player keys -------------------------------------------------------------

local function validKey(key: any): boolean
	local kind = typeof(key)
	return finite(key) or kind == "string" or kind == "boolean" or kind == "Instance" or kind == "EnumItem"
end

-- Without a Key option, all events share NOKEY. A failing getter or unusable key gives
-- nil and refuses.
local function keyOf(self: State, get: any, what: string, player: Player, ...: any): any
	if get == nil then
		return NOKEY
	end
	local ok, key = pcall(get, player, ...)
	if not ok then
		raised(self, what, key)
		return nil
	elseif validKey(key) then
		return key
	end
	unreadable(nil, `{self.Name}: the key is {noun(key)}`)
	return nil
end

-- Treat each event from a departed player as their first. Never allocate slots to
-- record it.
local function slotsOf(self: State, player: Player): Slots?
	local store = self.Players :: { [any]: any }
	local slots = store[player]
	if slots == nil and player.Parent ~= nil then
		slots = { Count = 0, Values = {}, Until = {} }
		store[player] = slots
	end
	return slots
end

-- A full table can still admit a new key if an expired entry frees a slot.
local function room(self: State, slots: Slots, key: any, now: number): boolean
	if slots.Values[key] ~= nil or slots.Count < self.MaxKeys then
		return true
	end
	local count = 0
	for entry, expires in slots.Until do
		if expires <= now then
			slots.Values[entry] = nil
			slots.Until[entry] = nil
		else
			count += 1
		end
	end
	slots.Count = count
	return count < self.MaxKeys
end

-- Keeps what the new value replaces. Until the next `put`, `takeBack` can restore it.
local function put(self: State, slots: Slots, key: any, value: any, expires: number)
	local old = slots.Values[key]
	self.Slots, self.Key, self.Value, self.Until = slots, key, old, slots.Until[key]
	if old == nil then
		slots.Count += 1
	end
	slots.Values[key], slots.Until[key] = value, expires
end

local function takeBack(self: State)
	local slots = self.Slots
	if slots == nil then
		return
	end
	local key, old = self.Key, self.Value
	slots.Values[key], slots.Until[key] = old, self.Until :: any
	if old == nil then
		slots.Count -= 1
	end
	self.Slots, self.Key, self.Value = nil, nil, nil
end

local function remembering(name: string, maxKeys: number?): (State, () -> ())
	local self = newState(name, maxKeys)
	self.Players = newStore()
	return self, function()
		takeBack(self)
	end
end

-- Cooldowns and movement ------------------------------------------------------

--- Accepts one event per `seconds`, allowing Slack seconds of jitter.
function Guards.Cooldown<A...>(seconds: Limit<A...>, options: CooldownOptions<A...>?): Guard<A...>
	validate("Cooldown", badLimit(seconds, "seconds", true), badOptions(options, { "Slack", "Key", "MaxKeys" }))
	local opts: any = options or {}
	local slack = if opts.Slack ~= nil then opts.Slack else COOLDOWN_SLACK
	local problem = badAmount(slack, "Slack", false)
	if problem == nil and opts.Slack ~= nil and type(seconds) == "number" and slack >= seconds then
		problem = `Slack ({slack}) must be smaller than seconds ({seconds})`
	end
	validate("Cooldown", problem, badFunction(opts.Key, "Key", true), badMaxKeys(opts.MaxKeys))
	local getKey = opts.Key
	local self, undo = remembering("Cooldown", opts.MaxKeys)
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local now = clock(self, ...)
		local wait = ask(self, seconds, "seconds", player, ...)
		local key = if wait ~= nil then keyOf(self, getKey, "options.Key", player, ...) else nil
		if now == nil or wait == nil or key == nil then
			return false
		end
		local slots = slotsOf(self, player)
		if slots == nil then
			return true
		end
		-- An event that comes early starts its own wait when it was due. Jitter then
		-- costs an honest player nothing, and nobody gains events by coming early.
		local due = slots.Until[key]
		if due ~= nil and now < due - slots.Values[key] then
			return if getKey == nil
				then refuse("Cooldown: %s s left", due - now)
				else refuse("Cooldown: %s s left for %s", due - now, key)
		end
		if not room(self, slots, key, now) then
			return full(self, "one cools down")
		end
		-- Each wait keeps how early the next event may come, at most half of the wait.
		local early = math.min(slack, wait / 2) + ROUNDING
		put(self, slots, key, early, (if due ~= nil and due > now then due else now) + wait)
		return true, nil, undo
	end)
end

--- Checks the target's distance in studs with slack and a round-trip ping allowance.
function Guards.Distance<A...>(getTarget: Get<Target?, A...>, maxStuds: Limit<A...>, options: DistanceOptions?): Guard<A...>
	local opts: any = options or {}
	validate(
		"Distance",
		badFunction(getTarget, "getTarget", false),
		badLimit(maxStuds, "maxStuds", false),
		badOptions(options, { "Slack", "PingSpeed", "From" })
	)
	validate(
		"Distance",
		if opts.Slack ~= nil then badAmount(opts.Slack, "Slack", false) else nil,
		badSpeed(opts.PingSpeed, "PingSpeed"),
		badFunction(opts.From, "From", true)
	)
	local slack = if opts.Slack ~= nil then opts.Slack else DISTANCE_SLACK
	local speedOption, from = opts.PingSpeed, opts.From
	local get: any = getTarget
	local self = newState("Distance")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, point, target = pcall(resolveTarget, get, player, ...)
		if not ok then
			return raised(self, "getTarget", point)
		elseif point == nil then
			return unreadable(nil, `Distance: the target is {noun(target)}`)
		end
		local okFrom, origin = locate(self, from, player)
		if not okFrom then
			return false
		elseif origin == nil then
			return unreadable("Distance: no known position for the player")
		end
		local most = ask(self, maxStuds, "maxStuds", player, ...)
		if most == nil then
			return false
		end
		local allowed = most + slack
		local rtt = ping(player)
		if rtt > 0 then
			local speed = pingSpeed(self, speedOption, player, target)
			if speed == nil then
				return false
			end
			allowed += speed * rtt
		end
		local away = apart(origin, point)
		if away > allowed * allowed and typeof(target) == "Instance" and (target :: Instance):IsA("BasePart") then
			-- The middle of a long wall can be far from the end that the player
			-- touches.
			away = apart(origin, nearestIn(target :: any, origin))
		end
		if away <= allowed * allowed then
			return true
		end
		return refuse("Distance: %s studs away, %s allowed", math.sqrt(away), allowed)
	end)
end

--- Bounds movement between accepted positions by elapsed time and a carried lag
--- allowance.
function Guards.MaxSpeed<A...>(
	getPosition: Get<Vector3?, A...>,
	studsPerSecond: Limit<A...>,
	options: MaxSpeedOptions?
): Guard<A...>
	local opts: any = options or {}
	validate(
		"MaxSpeed",
		badFunction(getPosition, "getPosition", false),
		badLimit(studsPerSecond, "studsPerSecond", true),
		badOptions(options, { "Slack", "From", "MaxPause" })
	)
	validate(
		"MaxSpeed",
		if opts.Slack ~= nil then badAmount(opts.Slack, "Slack", false) else nil,
		badFunction(opts.From, "From", true),
		-- A new start allows a second of movement. After shorter pauses that would add
		-- up to more than the limit.
		if opts.MaxPause ~= nil and not (finite(opts.MaxPause) and opts.MaxPause >= RESET_WINDOW)
			then `MaxPause must be a finite number >= {RESET_WINDOW}, got {tostring(opts.MaxPause)}`
			else nil
	)
	local slack = if opts.Slack ~= nil then opts.Slack else SPEED_SLACK
	local pause = if opts.MaxPause ~= nil then opts.MaxPause else MAX_PAUSE
	local from = opts.From
	local get: any = getPosition
	local self = newState("MaxSpeed")
	local store: { [Player]: History } = newStore()
	self.Players = store
	histories[store] = true
	-- The record that the last accepted claim replaced. The next one can reuse it.
	local spare: History? = nil
	local spent: Player? = nil
	local function undo()
		if spent ~= nil then
			store[spent] = spare :: any
			spare, spent = nil, nil
		end
	end
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, claimed = pcall(get, player, ...)
		if not ok then
			return raised(self, "getPosition", claimed)
		end
		local position = finiteVector(claimed)
		if position == nil then
			return unreadable(nil, `MaxSpeed: the position is {noun(claimed)}`)
		end
		local now = clock(self, ...)
		local limit = ask(self, studsPerSecond, "studsPerSecond", player, ...)
		if now == nil or limit == nil then
			return false
		end
		local speed = math.min(limit, FASTEST)
		local character = player.Character
		local last: History? = store[player]
		if last ~= nil and last.Character ~= character then
			last = nil
		end
		-- A simulated clock can be far behind the one that Teleported reads.
		local elapsed = if last ~= nil then now - last.Time else 0
		local start: Vector3, seconds: number, carry: number? = position, 0, nil
		local known: Vector3? = nil
		if last ~= nil and elapsed <= pause and (elapsed >= -pause or last.Carry == nil) then
			start, seconds, carry = last.Position, math.max(elapsed, 0), last.Carry
		else
			-- The last claim says little after a pause, a respawn or a teleport.
			-- Without a limit on the pause, waiting would save up distance for one long
			-- jump.
			local okFrom, anchor = locate(self, from, player)
			if not okFrom then
				return false
			end
			known = anchor
			if anchor ~= nil then
				start = anchor
			elseif last ~= nil then
				start, seconds, carry = last.Position, pause, last.Carry
			else
				return unreadable("MaxSpeed: no known position for the player")
			end
		end
		-- A new start allows a second of movement, or the time since a teleport if that
		-- is longer. What a higher limit left over is worth no more than a new start.
		local allowed = if carry ~= nil
			then speed * seconds + math.min(carry, speed * RESET_WINDOW + slack)
			else speed * math.max(seconds, RESET_WINDOW) + slack
		if limit == math.huge then
			allowed = math.huge
		end
		local moved = math.sqrt(apart(position, start))
		if not (moved <= allowed) then
			return if known ~= nil
				then refuse("MaxSpeed: %s studs from the player's known position, %s allowed", moved, allowed)
				else refuse("MaxSpeed: moved %s studs in %s s, %s allowed", moved, seconds, allowed)
		end
		if player.Parent == nil then
			return true
		end
		local record: History = spare or { Position = position, Time = now, Character = character, Carry = 0 }
		spent, spare = player, store[player]
		-- A clock that goes backwards must not count the same time twice.
		record.Time = if last ~= nil and elapsed < 0 and elapsed >= -pause then last.Time else now
		record.Position, record.Character = position, character
		record.Carry = math.min(allowed - moved, speed * ping(player) + slack)
		store[player] = record
		return true, nil, undo
	end)
end

-- Values and ownership --------------------------------------------------------

--- Accepts finite values in the inclusive range.
function Guards.Range<A...>(getValue: Get<number?, A...>, min: Limit<A...>, max: Limit<A...>): Guard<A...>
	local problem: string? = badFunction(getValue, "getValue", false)
	local fixedMin, fixedMax = type(min) == "number", type(max) == "number"
	if
		problem == nil
		and not (
			(fixedMin and min == min or type(min) == "function")
			and (fixedMax and max == max or type(max) == "function")
		)
	then
		problem = `min and max must be numbers, got {tostring(min)} and {tostring(max)}`
	elseif problem == nil and fixedMin and fixedMax and (min :: number) > (max :: number) then
		problem = `min ({tostring(min)}) is greater than max ({tostring(max)})`
	end
	validate("Range", problem)
	local get: any = getValue
	local self = newState("Range")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, value = pcall(get, player, ...)
		if not ok then
			return raised(self, "getValue", value)
		elseif not finite(value) then
			return unreadable(nil, `Range: the value is {noun(value)}`)
		end
		local low = ask(self, min, "min", player, ...)
		local high = if low ~= nil then ask(self, max, "max", player, ...) else nil
		if low == nil or high == nil then
			return false
		elseif value >= low and value <= high then
			return true
		end
		return refuse("Range: %s is not in %s to %s", value, low, high)
	end)
end

local function inside(instance: Instance, root: Instance?): boolean
	return root ~= nil and (instance == root or instance:IsDescendantOf(root))
end

local function ownedBy(player: Player, instance: Instance, attribute: string?, ownerOf: any): boolean
	if ownerOf ~= nil then
		local owner = (ownerOf :: any)(instance)
		return owner ~= nil and (owner == player or owner == player.UserId)
	elseif attribute == nil then
		return inside(instance, player.Character) or inside(instance, player:FindFirstChildOfClass("Backpack"))
	end
	-- A button belongs to whoever owns the plot around it, so look outwards until an
	-- Instance names an owner.
	local node: Instance? = instance
	while node ~= nil and node ~= game do
		local owner = node:GetAttribute(attribute)
		if owner ~= nil then
			return owner == player.UserId
		end
		node = node.Parent
	end
	return false
end

--- Checks ownership through the player's containers, an owner attribute or a supplied
--- lookup.
function Guards.Owner<A...>(getInstance: Get<Instance?, A...>, options: OwnerOptions?): Guard<A...>
	local opts: any = options or {}
	validate("Owner", badFunction(getInstance, "getInstance", false), badOptions(options, { "Attribute", "OwnerOf" }))
	local attribute, ownerOf = opts.Attribute, opts.OwnerOf
	validate(
		"Owner",
		if attribute ~= nil and (type(attribute) ~= "string" or attribute == "")
			then `Attribute must be a non-empty string, got {tostring(attribute)}`
			else nil,
		badFunction(ownerOf, "OwnerOf", true),
		if attribute ~= nil and ownerOf ~= nil
			then "Attribute and OwnerOf each decide alone: make a guard with each and join them with Any or All"
			else nil
	)
	local get: any = getInstance
	local self = newState("Owner")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, instance = pcall(get, player, ...)
		if not ok then
			return raised(self, "getInstance", instance)
		elseif typeof(instance) ~= "Instance" then
			return unreadable(nil, `Owner: the instance is {noun(instance)}`)
		end
		local okOwned, owned = pcall(ownedBy, player, instance, attribute, ownerOf)
		if not okOwned then
			return raised(self, if ownerOf ~= nil then "options.OwnerOf" else "the lookup", owned)
		elseif owned then
			return true
		end
		return refuse("Owner: %s is not theirs", instance)
	end)
end

--- Accepts descendants of the container and excludes the container itself.
function Guards.Within<A...>(getInstance: Get<Instance?, A...>, container: Container): Guard<A...>
	validate(
		"Within",
		badFunction(getInstance, "getInstance", false),
		if typeof(container) ~= "Instance" and type(container) ~= "function"
			then `container must be an Instance or a function, got {typeof(container)}`
			else nil
	)
	local fixed: any = if typeof(container) == "Instance" then container else nil
	local get: any = getInstance
	local self = newState("Within")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, instance = pcall(get, player, ...)
		if not ok then
			return raised(self, "getInstance", instance)
		elseif typeof(instance) ~= "Instance" then
			return unreadable(nil, `Within: the instance is {noun(instance)}`)
		end
		local root = fixed
		if root == nil then
			local okRoot, value = pcall(container :: any, player)
			if not okRoot then
				return raised(self, "container", value)
			elseif typeof(value) ~= "Instance" then
				return unreadable(nil, `Within: the container is {noun(value)}`)
			end
			root = value
		end
		if (instance :: Instance):IsDescendantOf(root) then
			return true
		end
		return refuse("Within: %s is not inside %s", instance, root)
	end)
end

-- Rates, budgets and counters -------------------------------------------------

-- Doubles a full ring, up to the limit. The new slots come where the oldest time was,
-- so the next events fill them first.
local function widen(ring: any, most: number)
	local size, at = #ring, ring.Next
	local more = math.min(most, size * 2) - size
	table.move(ring, at, size, at + more)
	for i = at, at + more - 1 do
		ring[i] = -math.huge
	end
end

--- Limits accepted events to a count per sliding window, per player or key.
function Guards.Rate<A...>(count: Limit<A...>, seconds: Limit<A...>, options: RateOptions<A...>?): Guard<A...>
	local opts: any = options or {}
	validate(
		"Rate",
		if type(count) ~= "function"
				and not (finite(count) and (count :: number) >= 1 and (count :: number) % 1 == 0)
			then `count must be a whole number >= 1, got {tostring(count)}`
			else nil,
		badLimit(seconds, "seconds", true),
		badOptions(options, { "Key", "MaxKeys" })
	)
	validate("Rate", badFunction(opts.Key, "Key", true), badMaxKeys(opts.MaxKeys))
	local getKey = opts.Key
	local self = remembering("Rate", opts.MaxKeys)
	-- Each key keeps its last accepted times in a ring. The next one replaces the
	-- oldest.
	local function undo()
		local slots = self.Slots
		if slots ~= nil then
			local ring = slots.Values[self.Key]
			ring.Next = (ring.Next - 2) % #ring + 1
			ring[ring.Next] = ring.Replaced
			takeBack(self)
		end
	end
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local now = clock(self, ...)
		local limit = ask(self, count, "count", player, ...)
		local window = if limit ~= nil then ask(self, seconds, "seconds", player, ...) else nil
		if now == nil or limit == nil or window == nil then
			return false
		end
		local key = keyOf(self, getKey, "options.Key", player, ...)
		if key == nil then
			return false
		end
		local slots = slotsOf(self, player)
		local most = limit // 1
		local opened = now - window + ROUNDING
		local ring: any = if slots ~= nil then slots.Values[key] else nil
		if most < 1 or (ring ~= nil and most <= #ring and ring[(ring.Next - 1 - most) % #ring + 1] > opened) then
			return refuse("Rate: more than %s in %s s", most, window)
		elseif slots == nil or most == math.huge then
			return true
		end
		if ring == nil then
			if not room(self, slots, key, now) then
				return full(self, "one has its window end")
			end
			ring = table.create(math.min(most, RATE_RING), -math.huge)
			ring.Next, ring.Replaced = 1, 0
		elseif #ring < most and ring[ring.Next] > opened then
			widen(ring, most)
		end
		local at = ring.Next
		ring.Replaced = ring[at]
		-- The times stay in order when the clock goes backwards.
		ring[at] = math.max(now, ring[(at - 2) % #ring + 1])
		ring.Next = at % #ring + 1
		put(self, slots, key, ring, math.max(now + window, slots.Until[key] or 0))
		return true, nil, undo
	end)
end

--- Charges a token bucket for the event's cost, up to the configured burst.
function Guards.Budget<A...>(getCost: Get<number?, A...>, perSecond: Limit<A...>, options: BudgetOptions<A...>?): Guard<A...>
	local opts: any = options or {}
	validate(
		"Budget",
		badFunction(getCost, "getCost", false),
		badLimit(perSecond, "perSecond", true),
		badOptions(options, { "Burst", "Key", "MaxKeys" })
	)
	validate(
		"Budget",
		if opts.Burst ~= nil then badLimit(opts.Burst, "Burst", true) else nil,
		badFunction(opts.Key, "Key", true),
		badMaxKeys(opts.MaxKeys)
	)
	local burst, getKey = opts.Burst, opts.Key
	local get: any = getCost
	local self, undo = remembering("Budget", opts.MaxKeys)
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, cost = pcall(get, player, ...)
		if not ok then
			return raised(self, "getCost", cost)
		elseif not finite(cost) or cost < 0 then
			return unreadable(nil, `Budget: the cost is {show(cost)}, not a number >= 0`)
		end
		local now = clock(self, ...)
		local limit = ask(self, perSecond, "perSecond", player, ...)
		if now == nil or limit == nil then
			return false
		end
		local most = if burst ~= nil then ask(self, burst, "options.Burst", player, ...) else math.max(limit, 1)
		local key = if most ~= nil then keyOf(self, getKey, "options.Key", player, ...) else nil
		if most == nil or key == nil then
			return false
		end
		local slots = slotsOf(self, player)
		local last: any = if slots ~= nil then slots.Values[key] else nil
		local tokens, time = most, now
		if last ~= nil then
			-- A clock that goes backwards must not count the same time twice.
			time = math.max(now, last.Time)
			if limit ~= math.huge then
				tokens = math.min(last.Tokens + (time - last.Time) * limit, most)
			end
		end
		if cost > most then
			return refuse("Budget: cost %s, but Burst is %s", cost, most)
		elseif not (cost <= tokens + limit * ROUNDING) then
			return refuse("Budget: cost %s, %s left", cost, tokens)
		elseif slots == nil then
			return true
		elseif not room(self, slots, key, now) then
			return full(self, "one refills")
		end
		tokens -= cost
		-- The bucket that the last accepted event replaced is free for this one.
		local bucket = self.Value or {}
		bucket.Tokens, bucket.Time = tokens, time
		local expires = if tokens >= most then time elseif limit > 0 then time + (most - tokens) / limit else math.huge
		put(self, slots, key, bucket, expires)
		return true, nil, undo
	end)
end

--- Accepts each key once per player within the configured window.
function Guards.Unique<A...>(getKey: Get<Key?, A...>, seconds: Limit<A...>, options: UniqueOptions?): Guard<A...>
	local opts: any = options or {}
	validate(
		"Unique",
		badFunction(getKey, "getKey", false),
		if type(seconds) ~= "function" and (type(seconds) ~= "number" or not (seconds > 0))
			then `seconds must be a positive number (math.huge for the session), got {tostring(seconds)}`
			else nil,
		badOptions(options, { "MaxKeys" })
	)
	validate("Unique", badMaxKeys(opts.MaxKeys))
	local self, undo = remembering("Unique", opts.MaxKeys)
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local now = clock(self, ...)
		local key = if now ~= nil then keyOf(self, getKey, "getKey", player, ...) else nil
		local window = if key ~= nil then ask(self, seconds, "seconds", player, ...) else nil
		if now == nil or key == nil or window == nil then
			return false
		end
		local slots = slotsOf(self, player)
		if slots == nil then
			return true
		end
		local expires = slots.Until[key]
		if expires ~= nil and now < expires - ROUNDING then
			return refuse("Unique: %s was already used", key)
		elseif not room(self, slots, key, now) then
			return full(self, "one has its window end")
		end
		put(self, slots, key, true, now + window)
		return true, nil, undo
	end)
end

--- Accepts finite counters that advance within the configured step limit.
function Guards.Increasing<A...>(getValue: Get<number?, A...>, options: IncreasingOptions<A...>?): Guard<A...>
	local opts: any = options or {}
	validate(
		"Increasing",
		badFunction(getValue, "getValue", false),
		badOptions(options, { "Key", "MaxKeys", "MaxStep", "Start" })
	)
	local maxStep = opts.MaxStep
	local start = if opts.Start == nil and maxStep ~= nil then 0 else opts.Start
	validate(
		"Increasing",
		badFunction(opts.Key, "Key", true),
		badMaxKeys(opts.MaxKeys),
		if maxStep ~= nil then badLimit(maxStep, "MaxStep", true) else nil,
		if start ~= nil
				and type(start) ~= "function"
				and not finite(start)
			then `Start must be a finite number or a function, got {tostring(start)}`
			else nil
	)
	local getKey = opts.Key
	local get: any = getValue
	local self, undo = remembering("Increasing", opts.MaxKeys)
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, value = pcall(get, player, ...)
		if not ok then
			return raised(self, "getValue", value)
		elseif not finite(value) then
			return unreadable(nil, `Increasing: the value is {noun(value)}`)
		end
		local key = keyOf(self, getKey, "options.Key", player, ...)
		if key == nil then
			return false
		end
		local slots = slotsOf(self, player)
		local last: any = if slots ~= nil then slots.Values[key] else nil
		if last == nil and start ~= nil then
			last = ask(self, start, "options.Start", player, ...)
			if last == nil then
				return false
			end
		end
		if last ~= nil then
			local step = if maxStep ~= nil then ask(self, maxStep, "options.MaxStep", player, ...) else math.huge
			if step == nil then
				return false
			elseif not (value > last) then
				return refuse("Increasing: %s is not above %s", value, last)
			elseif not (value - last <= step) then
				return refuse("Increasing: %s is more than %s above %s", value, step, last)
			end
		end
		if slots == nil then
			return true
		elseif not room(self, slots, key, -math.huge) then
			return full(self, "the player leaves (counters never expire)")
		end
		put(self, slots, key, value, math.huge)
		return true, nil, undo
	end)
end

-- Server values and visibility ------------------------------------------------

local function usable(value: any): boolean
	local kind = typeof(value)
	if kind == "number" then
		return finite(value)
	end
	return value ~= nil and (kind ~= "Vector3" or finiteVector(value) ~= nil)
end

--- Compares a claim with the server value, allowing tolerance for numbers and vectors.
function Guards.Matches<T, A...>(getClaim: Get<T?, A...>, getTruth: Get<T?, A...>, tolerance: Limit<A...>?): Guard<A...>
	validate(
		"Matches",
		badFunction(getClaim, "getClaim", false),
		badFunction(getTruth, "getTruth", false),
		if tolerance ~= nil then badLimit(tolerance, "tolerance", false) else nil
	)
	local claimOf: any, truthOf: any = getClaim, getTruth
	local self = newState("Matches")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, claim = pcall(claimOf, player, ...)
		if not ok then
			return raised(self, "getClaim", claim)
		end
		local okTruth, truth = pcall(truthOf, player, ...)
		if not okTruth then
			return raised(self, "getTruth", truth)
		end
		local kind = typeof(truth)
		if not usable(truth) then
			return unreadable(nil, `Matches: the server's value is {noun(truth)}`)
		elseif not usable(claim) then
			return unreadable(nil, `Matches: the claim is {noun(claim)}`)
		elseif typeof(claim) ~= kind then
			return unreadable(nil, `Matches: the claim is a {typeof(claim)}, the server's value a {kind}`)
		end
		local same = claim == truth
		if kind == "number" or kind == "Vector3" then
			local slack = ask(self, tolerance or 0, "tolerance", player, ...)
			if slack == nil then
				return false
			end
			same = if kind == "number" then math.abs(claim - truth) <= slack else apart(claim, truth) <= slack * slack
		end
		return if same then true else refuse("Matches: claimed %s, the server has %s", claim, truth)
	end)
end

--- Checks a value against a live server-side set or predicate.
function Guards.OneOf<V, A...>(
	getValue: Get<V?, A...>,
	allowed: { [V]: boolean } | (player: Player, value: V) -> boolean
): Guard<A...>
	local problem = badFunction(getValue, "getValue", false)
	if problem == nil and type(allowed) == "table" then
		for _, member in allowed :: any do
			if type(member) ~= "boolean" then
				problem = `allowed must be a set ([value] = true), got a {typeof(member)} value (a list?)`
				break
			end
		end
	elseif problem == nil and type(allowed) ~= "function" then
		problem = `allowed must be a set table or a function, got {typeof(allowed)}`
	end
	validate("OneOf", problem)
	local set: any = if type(allowed) == "table" then allowed else nil
	local get: any = getValue
	local self = newState("OneOf")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, value = pcall(get, player, ...)
		if not ok then
			return raised(self, "getValue", value)
		elseif not usable(value) then
			return unreadable(nil, `OneOf: the value is {noun(value)}`)
		end
		local member: any
		if set ~= nil then
			member = set[value] == true
		else
			local okMember, answer = pcall(allowed :: any, player, value)
			if not okMember then
				return raised(self, "allowed", answer)
			elseif type(answer) ~= "boolean" then
				return unreadable(nil, `OneOf: allowed returned {show(answer)}, not a boolean`)
			end
			member = answer
		end
		return if member then true else refuse("OneOf: %s is not allowed", value)
	end)
end

-- Position history ------------------------------------------------------------

type Ring = {
	Data: buffer,
	Count: number,
	Next: number,
	Part: boolean,
	Root: BasePart?,
	Gone: RBXScriptConnection?,
}
local rings: { [Instance]: Ring } = {}
local recording = false
-- Manual sampling disables Heartbeat recording.
local manual = false
local warnedPivot = false
-- HitAt averages each player's round-trip ping and its deviation. PlayerRemoving clears
-- both.
local pings: { [Player]: { Rtt: number, Dev: number, At: number } } = newStore()

-- Index zero holds the oldest sample.
local function timeAt(ring: Ring, index: number): number
	return buffer.readf64(ring.Data, ((ring.Next - ring.Count + index) % HISTORY_SAMPLES) * SAMPLE_BYTES)
end

local function pointAt(ring: Ring, index: number): (number, number, number)
	local at = ((ring.Next - ring.Count + index) % HISTORY_SAMPLES) * SAMPLE_BYTES
	local data = ring.Data
	return buffer.readf32(data, at + 8), buffer.readf32(data, at + 12), buffer.readf32(data, at + 16)
end

-- Keep samples in time order and ignore times before the newest one. A sample too close
-- to the one before the newest replaces the newest.
local function record(ring: Ring, time: number, position: Vector3)
	local count, slot = ring.Count, ring.Next
	if count > 0 then
		local newest = timeAt(ring, count - 1)
		if time < newest then
			return
		elseif time == newest or (count > 1 and newest - timeAt(ring, count - 2) < SAMPLE_STEP) then
			slot = (slot - 1) % HISTORY_SAMPLES
			count -= 1
		end
	end
	local data, at = ring.Data, slot * SAMPLE_BYTES
	buffer.writef64(data, at, time)
	buffer.writef32(data, at + 8, position.X)
	buffer.writef32(data, at + 12, position.Y)
	buffer.writef32(data, at + 16, position.Z)
	ring.Next = (slot + 1) % HISTORY_SAMPLES
	ring.Count = if count < HISTORY_SAMPLES then count + 1 else HISTORY_SAMPLES
end

local function sampleAll(time: number)
	for instance, ring in rings do
		if not instance:IsDescendantOf(Workspace) then
			-- A character waiting for its spawn, or an NPC put away for later, comes
			-- back somewhere else.
			ring.Count, ring.Next = 0, 0
			continue
		end
		local position: Vector3?
		if ring.Part then
			position = finiteVector((instance :: BasePart).Position)
		else
			local root = ring.Root
			if root == nil or root.Parent ~= instance then
				root = partIn(instance, "HumanoidRootPart")
				ring.Root = root
			end
			position = finiteVector(if root ~= nil then root.Position else (instance :: Model):GetPivot().Position)
		end
		if position ~= nil then
			record(ring, time, position)
		end
	end
end

local function untrack(instance: Instance)
	local ring = rings[instance]
	if ring ~= nil then
		rings[instance] = nil
		if ring.Gone ~= nil then
			ring.Gone:Disconnect()
		end
	end
end

local function track(instance: Instance)
	if rings[instance] == nil then
		rings[instance] = {
			Data = buffer.create(HISTORY_SAMPLES * SAMPLE_BYTES),
			Count = 0,
			Next = 0,
			Part = instance:IsA("BasePart"),
			Root = nil,
			Gone = instance.Destroying:Connect(function()
				untrack(instance)
			end),
		}
	end
end

local function watch(player: Player)
	if player.Character ~= nil then
		track(player.Character)
	end
	player.CharacterAdded:Connect(track)
	player.CharacterRemoving:Connect(untrack)
end

-- Start on the first history request so servers that never ask incur no recording cost.
local function startRecording()
	if recording then
		return
	end
	recording = true
	RunService.Heartbeat:Connect(function()
		if not manual then
			sampleAll(Workspace:GetServerTimeNow())
		end
	end)
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
end

-- Look up the target's own history or its nearest tracked ancestor's, as for a limb.
-- For a Player, use the character.
local function ringOf(target: any): Ring?
	local node: any = if isPlayer(target) then target.Character else target
	if typeof(node) ~= "Instance" then
		return nil
	end
	while node ~= nil do
		local ring = rings[node]
		if ring ~= nil then
			return ring
		end
		node = node.Parent
	end
	return nil
end

-- Returns the first index at or after `time`, or Count if every sample is older.
local function firstFrom(ring: Ring, time: number): number
	local low, high = 0, ring.Count
	while low < high do
		local middle = (low + high) // 2
		if timeAt(ring, middle) < time then
			low = middle + 1
		else
			high = middle
		end
	end
	return low
end

-- Tells whether the target's path from the sample before `index` to `index` is known.
local function joined(ring: Ring, index: number): boolean
	return index > 0 and timeAt(ring, index) - timeAt(ring, index - 1) <= SAMPLE_GAP
end

-- Interpolates linearly at `time` between samples `index - 1` and `index`.
local function between(ring: Ring, index: number, time: number): (number, number, number)
	local t0, t1 = timeAt(ring, index - 1), timeAt(ring, index)
	local x0, y0, z0 = pointAt(ring, index - 1)
	local x1, y1, z1 = pointAt(ring, index)
	local f = if t1 > t0 then (time - t0) / (t1 - t0) else 1
	return x0 + (x1 - x0) * f, y0 + (y1 - y0) * f, z0 + (z1 - z0) * f
end

local function positionIn(ring: Ring, time: number): Vector3?
	local count = ring.Count
	if count == 0 or time < timeAt(ring, 0) then
		return nil
	end
	local index = firstFrom(ring, time)
	if index < count and timeAt(ring, index) == time then
		return Vector3.new(pointAt(ring, index))
	elseif index < count then
		return if joined(ring, index) then Vector3.new(between(ring, index, time)) else nil
	end
	-- Beyond the recorded interval, use the newest sample.
	return if time - timeAt(ring, count - 1) <= SAMPLE_GAP then Vector3.new(pointAt(ring, count - 1)) else nil
end

-- The squared distance from (px, py, pz) to the segment from a to b.
local function toSegment(
	px: number,
	py: number,
	pz: number,
	ax: number,
	ay: number,
	az: number,
	bx: number,
	by: number,
	bz: number
): number
	local dx, dy, dz = bx - ax, by - ay, bz - az
	local wx, wy, wz = px - ax, py - ay, pz - az
	local length2 = dx * dx + dy * dy + dz * dz
	local s = if length2 > 0 then math.clamp((wx * dx + wy * dy + wz * dz) / length2, 0, 1) else 0
	local ex, ey, ez = wx - s * dx, wy - s * dy, wz - s * dz
	return ex * ex + ey * ey + ez * ez
end

-- The squared distance from the point to the recorded path between server times `from`
-- and `to`, or nil if nothing is known of that time. A piece within `enough` ends the
-- search.
local function toPath(ring: Ring, point: Vector3, from: number, to: number, enough: number): number?
	local count = ring.Count
	if count == 0 then
		return nil
	end
	local px, py, pz = point.X, point.Y, point.Z
	local index = firstFrom(ring, from)
	if index >= count then
		-- The target stands where it was last seen, unless that is too long ago.
		if to - timeAt(ring, count - 1) > SAMPLE_GAP then
			return nil
		end
		local x, y, z = pointAt(ring, count - 1)
		return toSegment(px, py, pz, x, y, z, x, y, z)
	end
	local best: number? = nil
	local open = joined(ring, index)
	local ax, ay, az = 0, 0, 0
	if open then
		ax, ay, az = between(ring, index, from)
	end
	for i = index, count - 1 do
		local time = timeAt(ring, i)
		if i > index then
			open = joined(ring, i)
		end
		if time > to and not open then
			break
		end
		local bx, by, bz
		if time > to then
			bx, by, bz = between(ring, i, to)
		else
			bx, by, bz = pointAt(ring, i)
		end
		if not open then
			ax, ay, az = bx, by, bz
		end
		local away = toSegment(px, py, pz, ax, ay, az, bx, by, bz)
		if best == nil or away < best then
			best = away
		end
		if away <= enough or time >= to then
			break
		end
		ax, ay, az = bx, by, bz
	end
	return best
end

-- Use the larger of the current and average ping plus twice the average deviation. Cap
-- the allowance at one second.
local function bandPing(player: Player, now: number): number
	local rtt = ping(player)
	local entry = pings[player]
	if entry == nil then
		if player.Parent ~= nil then
			pings[player] = { Rtt = rtt, Dev = 0, At = now }
		end
		return rtt
	end
	local elapsed = now - entry.At
	if elapsed > 0 then
		-- Move the average first. Measured from the old one, a spike before a pause
		-- would count as deviation long after it ended.
		local weight = 1 - math.exp(-elapsed / PING_TAU)
		entry.Rtt += weight * (rtt - entry.Rtt)
		entry.Dev += weight * (math.abs(rtt - entry.Rtt) - entry.Dev)
		entry.At = now
	end
	local band = (if rtt > entry.Rtt then rtt else entry.Rtt) + 2 * entry.Dev
	return if band > MAX_PING then MAX_PING else band
end

local function badTracked(value: any): string?
	if typeof(value) ~= "Instance" then
		return `instance must be a Model or a BasePart, got {typeof(value)}`
	end
	local instance = value :: Instance
	if instance:IsA("Model") or instance:IsA("BasePart") then
		return nil
	end
	local kind = instance.ClassName
	return `instance must be a Model or a BasePart, got {kind}`
end

-- Tracking and hit checks -----------------------------------------------------

--- Records an instance's position on Heartbeat for historical queries, while it is in
--- Workspace.
function Guards.Track(instance: Model | BasePart): ()
	validate("Track", badTracked(instance))
	startRecording()
	track(instance)
	if
		not warnedPivot
		and instance:IsA("Model")
		and instance.PrimaryPart == nil
		and partIn(instance, "HumanoidRootPart") == nil
	then
		warnedPivot = true
		warn(
			`SignetGuards.Track: {instance:GetFullName()} has no PrimaryPart. Physics moves its parts but not its pivot, `
				.. "so its recorded position can stay behind. Set PrimaryPart. Shown once per server."
		)
	end
end

--- Stops recording the instance and discards its position history.
function Guards.Untrack(instance: Model | BasePart): ()
	validate("Untrack", badTracked(instance))
	untrack(instance)
end

--- Records tracked positions at the supplied time and switches to manual sampling.
--- Without a time, records them at the server time and keeps sampling on Heartbeat.
function Guards.Sample(time: number?): ()
	validate(
		"Sample",
		if time ~= nil and not finite(time) then `time must be a finite number, got {tostring(time)}` else nil
	)
	startRecording()
	if manual ~= (time ~= nil) then
		-- The times recorded so far belong to the other clock.
		manual = not manual
		table.clear(pings)
		for _, ring in rings do
			ring.Count, ring.Next = 0, 0
		end
	end
	sampleAll(if time ~= nil then time else Workspace:GetServerTimeNow())
end

--- Interpolates a tracked target's position at the requested server time. Returns nil
--- if nothing was recorded within a second of it.
function Guards.PositionAt(target: Instance, time: number): Vector3?
	validate(
		"PositionAt",
		if typeof(target) ~= "Instance" and not isPlayer(target)
			then `target must be an Instance, got {typeof(target)}`
			else nil,
		if not finite(time) then `time must be a finite number, got {tostring(time)}` else nil
	)
	startRecording()
	local ring = ringOf(target)
	return if ring ~= nil then positionIn(ring, time) else nil
end

--- Checks the claimed hit against the target's recorded position within the rewind
--- window.
function Guards.HitAt<A...>(
	getTarget: Get<Instance?, A...>,
	getPoint: Get<Vector3?, A...>,
	getStamp: Get<number?, A...>,
	options: HitAtOptions<A...>?
): Guard<A...>
	local opts: any = options or {}
	validate(
		"HitAt",
		badFunction(getTarget, "getTarget", false),
		badFunction(getPoint, "getPoint", false),
		badFunction(getStamp, "getStamp", false),
		badOptions(options, { "Radius", "Slack", "Interp", "Band" })
	)
	validate(
		"HitAt",
		if opts.Radius ~= nil then badLimit(opts.Radius, "Radius", false) else nil,
		if opts.Slack ~= nil then badAmount(opts.Slack, "Slack", false) else nil,
		if opts.Interp ~= nil then badAmount(opts.Interp, "Interp", false) else nil,
		if opts.Band ~= nil then badAmount(opts.Band, "Band", false) else nil
	)
	local radius = if opts.Radius ~= nil then opts.Radius else HIT_RADIUS
	local slack = if opts.Slack ~= nil then opts.Slack else HIT_SLACK
	local interp = if opts.Interp ~= nil then opts.Interp else HIT_INTERP
	local band = if opts.Band ~= nil then opts.Band else HIT_BAND
	validate(
		"HitAt",
		if interp + band > 1
			then `Interp + Band must be at most 1 second, the history HitAt keeps beyond the ping, got {interp + band}`
			else nil
	)
	local targetOf: any, pointOf: any, stampOf: any = getTarget, getPoint, getStamp
	local untrackedWarned = false
	startRecording()
	local self = newState("HitAt")
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, target = pcall(targetOf, player, ...)
		if not ok then
			return raised(self, "getTarget", target)
		end
		local okPoint, claimed = pcall(pointOf, player, ...)
		if not okPoint then
			return raised(self, "getPoint", claimed)
		end
		local okStamp, stamp = pcall(stampOf, player, ...)
		if not okStamp then
			return raised(self, "getStamp", stamp)
		end
		local now = clock(self, ...)
		if now == nil then
			return false
		end
		local point = finiteVector(claimed)
		if point == nil then
			return unreadable(nil, `HitAt: the point is {noun(claimed)}`)
		elseif not finite(stamp) then
			return unreadable(nil, `HitAt: the stamp is {noun(stamp)}`)
		elseif typeof(target) ~= "Instance" and not isPlayer(target) then
			return unreadable(nil, `HitAt: the target is {noun(target)}`)
		end
		-- A test player is a table, which has no text of its own.
		local named: any = if typeof(target) == "Instance" then target else target.Name
		if isPlayer(target) and target.Character == nil then
			return unreadable("HitAt: %s has no character", named)
		end
		local ring = ringOf(target)
		if ring == nil then
			-- A missing Track call is useful to report in Studio. In a live game any
			-- client could trigger the warning.
			if not untrackedWarned and RunService:IsStudio() then
				untrackedWarned = true
				local path = if typeof(target) == "Instance" then (target :: Instance):GetFullName() else named
				warn(
					`SignetGuards.HitAt: {path} is neither a character nor tracked; the event is refused. `
						.. "Call Guards.Track for an NPC or a vehicle. A shot at a wall hits nobody, so the client should not send it. "
						.. "Shown once per guard, in Studio."
				)
			end
			return unreadable("HitAt: %s is neither a character nor tracked", named)
		end
		local reach = ask(self, radius, "options.Radius", player, ...)
		if reach == nil then
			return false
		end
		local rtt = bandPing(player, now)
		local lag = now - stamp
		if lag > rtt + band then
			return refuse("HitAt: the stamp is %s s old, %s allowed", lag, rtt + band)
		elseif lag < -HIT_AHEAD then
			return refuse("HitAt: the stamp is %s s ahead of the server", -lag)
		end
		reach += slack
		local to = math.min(stamp + HIT_AHEAD, now)
		local from = math.max(stamp - (rtt + interp), now - (rtt + interp + band))
		local away = toPath(ring, point, from, to, reach * reach)
		if away == nil then
			return unreadable("HitAt: %s has no recorded position at that time", named)
		elseif away <= reach * reach then
			return true
		end
		return refuse("HitAt: %s studs from the target's path, %s allowed", math.sqrt(away), reach)
	end)
end

-- Hitting any limb of a character, or any part of a tracked model, reaches the target.
local function bodyOf(target: Instance): Instance
	local body = target
	local node: Instance? = target
	while node ~= nil and node ~= Workspace do
		local tracked = rings[node] ~= nil
		if node:IsA("Model") and (tracked or node:FindFirstChildOfClass("Humanoid") ~= nil) then
			return node
		elseif tracked then
			body = node
		end
		node = node.Parent
	end
	return body
end

--- Accepts a target visible from the player's origin within the configured slack.
function Guards.LineOfSight<A...>(getTarget: Get<Target?, A...>, options: LineOfSightOptions?): Guard<A...>
	local opts: any = options or {}
	validate(
		"LineOfSight",
		badFunction(getTarget, "getTarget", false),
		badOptions(options, { "From", "Slack", "Raycast" })
	)
	validate(
		"LineOfSight",
		badFunction(opts.From, "From", true),
		if opts.Slack ~= nil then badAmount(opts.Slack, "Slack", false) else nil,
		badFunction(opts.Raycast, "Raycast", true)
	)
	local from, raycast = opts.From, opts.Raycast
	local slack = if opts.Slack ~= nil then opts.Slack else SIGHT_SLACK
	local get: any = getTarget
	local params: RaycastParams? = nil
	local filter: { Instance } = {}
	local self = newState("LineOfSight")
	local function cast(
		origin: Vector3,
		direction: Vector3,
		player: Player,
		target: Instance?,
		source: Instance?
	): RaycastResult?
		if raycast ~= nil then
			return (raycast :: any)(origin, direction, player, target)
		end
		local exclude: RaycastParams = params or RaycastParams.new()
		if params == nil then
			exclude.FilterType = Enum.RaycastFilterType.Exclude
			exclude.IgnoreWater = true
			exclude.RespectCanCollide = true
			params = exclude
		end
		table.clear(filter)
		local character = player.Character
		if character ~= nil then
			table.insert(filter, character)
		end
		if source ~= nil then
			table.insert(filter, source) -- the vehicle or turret the ray starts in
		end
		if target ~= nil then
			table.insert(filter, target)
		end
		exclude.FilterDescendantsInstances = filter
		return Workspace:Raycast(origin, direction, exclude)
	end
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local ok, point, claimed = pcall(resolveTarget, get, player, ...)
		if not ok then
			return raised(self, "getTarget", point)
		elseif point == nil then
			return unreadable(nil, `LineOfSight: the target is {noun(claimed)}`)
		end
		local okFrom, origin, source = locate(self, from, player)
		if not okFrom then
			return false
		end
		if from == nil and settings.PlayerPosition == nil and player.Character ~= nil then
			-- Low cover hides the root but not what the player sees over it.
			local head = partIn(player.Character, "Head")
			origin = if head ~= nil then finiteVector(head.Position) else origin
		end
		if origin == nil then
			return unreadable("LineOfSight: no known position for the player")
		end
		local target: Instance? = nil
		local instance: any = if isPlayer(claimed) then claimed.Character else claimed
		if typeof(instance) == "Instance" then
			if (instance :: Instance):IsA("BasePart") then
				point = nearestIn(instance :: any, origin)
			end
			target = bodyOf(instance)
		end
		local okCast, result = pcall(cast, origin, point - origin, player, target, source)
		if not okCast then
			return raised(self, "Raycast", result)
		elseif result == nil then
			return true
		elseif typeof(result) ~= "RaycastResult" and type(result) ~= "table" then
			return raised(self, "Raycast", `expected a RaycastResult or nil, got {typeof(result)}`)
		end
		local hit: any, at: any
		if typeof(result) == "table" then
			hit, at = rawget(result :: any, "Instance"), rawget(result :: any, "Position")
		else
			hit, at = result.Instance, result.Position
		end
		if typeof(hit) ~= "Instance" or finiteVector(at) == nil then
			return raised(self, "Raycast", "expected a hit with an Instance and a finite Vector3 position")
		end
		if inside(hit, target) or apart(at, point) <= slack * slack then
			return true
		end
		return refuse("LineOfSight: %s is in the way", hit)
	end)
end

-- Predicates and combinations -------------------------------------------------

-- Makes a function of the game's own answer like a check. The game may add a reason to
-- its refusal, or pass on the answer of a Guard that it calls.
local function adapt(fn: any, name: string): Check
	return function(player: Player, ...: any): (boolean, ...any)
		local passed, why, undo = fn(player, ...)
		if passed == true then
			return true, nil, if type(undo) == "function" then undo else nil
		elseif passed ~= false then
			unread = true
		end
		return if type(why) == "string" then refuse(nil, why) else refuse(nil, `{name} returned {show(passed)}`)
	end
end

-- Returns the check of a Guard that a combination runs, and keeps the Guard's record so
-- that Forget reaches it.
local function join(self: State, guard: any, name: string): Check
	local inner = made[guard]
	if inner == nil then
		return adapt(guard, name)
	end
	table.insert(self.Inside, inner)
	return inner.Check
end

local function joinAll(self: State, prefix: string, ...: any): { Check }
	local count = select("#", ...)
	if count == 0 then
		argError(self.Name, "needs at least one guard")
	end
	local checks: { Check } = table.create(count) :: any
	for i = 1, count do
		local guard = (select(i, ...))
		if type(guard) ~= "function" then
			argError(self.Name, `guard {i} must be a function, got {typeof(guard)}`)
		end
		checks[i] = join(self, guard, `{prefix}guard {i} of {count}`)
	end
	return checks
end

--- Wraps a named predicate and refuses the event if the predicate fails.
function Guards.Custom<A...>(name: string, check: Guard<A...>): Guard<A...>
	if type(name) ~= "string" or name == "" then
		argError("Custom", `name must be a non-empty string, got {tostring(name)}`)
	end
	if type(check) ~= "function" then
		argError("Custom", `check must be a function, got {typeof(check)}`)
	end
	local self = newState(`Custom("{name}")`)
	local inner = made[check]
	if inner ~= nil then
		table.insert(self.Inside, inner)
	end
	local run: any = if inner ~= nil then inner.Check else check
	local prefix = name .. ": "
	local warned = false
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local before = unread
		unread = false
		local ok, passed, why, undo = pcall(run, player, ...)
		unread = before or (unread and passed ~= true)
		if not ok then
			return raised(self, "check", passed)
		elseif passed == true then
			return true, nil, if type(undo) == "function" then undo else nil
		elseif passed ~= false then
			if not warned then
				warned = true
				warn(
					`SignetGuards.Custom("{name}"): check returned {typeof(passed)} instead of a boolean; the event is refused. Shown once per guard.`
				)
			end
			return unreadable(nil, `{prefix}check returned {show(passed)}`)
		elseif inner ~= nil then
			lead = prefix .. lead
			return false
		end
		return refuse(nil, if type(why) == "string" then prefix .. why else name)
	end)
end

--- Inverts the Guard's verdict unless the input was unreadable. Malformed input stays
--- refused.
function Guards.Not<A...>(guard: Guard<A...>): Guard<A...>
	if type(guard) ~= "function" then
		argError("Not", `guard must be a function, got {typeof(guard)}`)
	end
	local self = newState("Not")
	local run = join(self, guard, "Not: its guard")
	local inner = made[guard]
	local accepted = `Not: {if inner ~= nil then inner.Name else "its guard"} passed`
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local before = unread
		unread = false
		local passed, _, undo = run(player, ...)
		if passed then
			unread = before
			if undo ~= nil then
				(undo :: any)()
			end
			return refuse(nil, accepted)
		elseif unread then
			return false
		end
		unread = before
		return true
	end)
end

--- Runs Guards in order until one refuses the event.
function Guards.All<A...>(...: Guard<A...>): Guard<A...>
	local self = newState("All")
	local checks = joinAll(self, "All: ", ...)
	local count = #checks
	local undos: { any } = table.create(count, false)
	local function takeBackFrom(last: number)
		for i = last, 1, -1 do
			local undo = undos[i]
			undos[i] = false
			if undo ~= false then
				(undo :: any)()
			end
		end
	end
	local function undoAll()
		takeBackFrom(count)
	end
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local before = unread
		for i = 1, count do
			unread = false
			local ok, passed, _, undo = pcall(checks[i], player, ...)
			if not (ok and passed) then
				takeBackFrom(i - 1)
				if not ok then
					error(passed, 0)
				end
				unread = unread or before
				return false
			end
			undos[i] = undo or false
		end
		unread = before
		return true, nil, undoAll
	end)
end

--- Runs Guards in order until one accepts the event.
function Guards.Any<A...>(...: Guard<A...>): Guard<A...>
	local self = newState("Any")
	local checks = joinAll(self, "", ...)
	local count = #checks
	local prefix = `Any: none of {count} passed, the last: `
	return expose(self, function(player: Player, ...: any): (boolean, ...any)
		local before, blind = unread, unread
		for i = 1, count do
			unread = false
			local passed, _, undo = checks[i](player, ...)
			if passed then
				unread = before
				return true, nil, undo
			end
			blind = blind or unread
		end
		unread = blind
		lead = if lead == "" then prefix else prefix .. lead
		return false
	end)
end

-- Configuration, teleports and memory -----------------------------------------

--- Types Guard getters to match the supplied server face.
function Guards.For<A...>(face: { read Guard: (guard: Guard<A...>) -> any }): Kit<A...>
	if type(face) ~= "table" or type((face :: any).Guard) ~= "function" then
		argError("For", `face must be a Signet server face (one with Guard), got {typeof(face)}`)
	end
	return Guards :: any
end

--- Sets defaults for all Guards. Omitted settings return to their original defaults.
function Guards.Configure(options: Settings): ()
	validate(
		"Configure",
		if type(options) ~= "table" then `options must be a table, got {typeof(options)}` else nil,
		badOptions(options, { "PlayerPosition", "PingSpeed" })
	)
	validate(
		"Configure",
		badFunction(options.PlayerPosition, "PlayerPosition", true),
		badSpeed(options.PingSpeed, "PingSpeed")
	)
	settings = table.freeze({ PlayerPosition = options.PlayerPosition, PingSpeed = options.PingSpeed })
end

-- A server jump must leave no path through the skipped positions. Restart history at
-- the next sample, including tracked ancestors even if the moved part has its own
-- history.
local function restart(instance: Instance?)
	if instance == nil then
		return
	end
	for tracked, ring in rings do
		if tracked == instance or tracked:IsDescendantOf(instance) or instance:IsDescendantOf(tracked) then
			ring.Count, ring.Next = 0, 0
		end
	end
end

-- Returns the player whose character is or contains the instance, or nil for an NPC or
-- vehicle.
local function characterOwner(instance: Instance): Player?
	local node: Instance? = instance
	while node ~= nil do
		if node:IsA("Model") then
			local owner = Players:GetPlayerFromCharacter(node :: Model)
			if owner ~= nil then
				return owner
			end
		end
		node = node.Parent
	end
	return nil
end

--- Restarts every MaxSpeed and the recorded positions after your server moves a player,
--- NPC or vehicle. The next claim is judged from `position` or, without one, from the
--- player's position on the server.
function Guards.Teleported(player: Player | Model | BasePart, position: Vector3?): ()
	local target: any = player
	if target == nil then
		argError("Teleported", "player is nil")
	end
	if position ~= nil and finiteVector(position) == nil then
		argError("Teleported", `position must be a finite Vector3, got {tostring(position)}`)
	end
	if badTracked(target) == nil then
		restart(target)
		-- Moving a character or one of its parts also resets the player's MaxSpeed
		-- checks.
		target = characterOwner(target)
		if target == nil then
			return
		end
	elseif not isPlayer(target) then
		argError("Teleported", `target must be a Player, Model or BasePart, got {typeof(target)}`)
	end
	local now, character = Workspace:GetServerTimeNow(), target.Character
	for store in histories do
		store[target] = if position ~= nil and target.Parent ~= nil
			then { Position = position, Time = now, Character = character, Carry = nil }
			else nil
	end
	restart(character)
end

local function forget(self: State, player: Player?)
	local store = self.Players
	if store ~= nil and player ~= nil then
		store[player] = nil
	elseif store ~= nil then
		table.clear(store)
	end
	for _, inner in self.Inside do
		forget(inner, player)
	end
end

local function stateOf(name: string, guard: any): State
	local self = if guard ~= nil then made[guard] else nil
	if self == nil then
		local got = if type(guard) == "function"
			then "a function of your own: keep the guard it calls in a variable and pass that"
			else typeof(guard)
		argError(name, `guard must be one that SignetGuards made, got {got}`)
	end
	return self :: State
end

--- Clears what a Guard remembers about a player, such as checkpoints for a new lap.
--- Reaches the Guards inside All, Any, Not and Custom.
function Guards.Forget<A...>(guard: Guard<A...>, player: Player): ()
	local self = stateOf("Forget", guard)
	if not isPlayer(player) then
		argError("Forget", `player must be a Player, got {typeof(player)} (ForgetAll clears every player)`)
	end
	forget(self, player)
end

--- Clears what a Guard remembers about every player, such as before a new round.
function Guards.ForgetAll<A...>(guard: Guard<A...>): ()
	forget(stateOf("ForgetAll", guard), nil)
end

return table.freeze(Guards)
