--!nonstrict
-- Stand-in players expose the character and ping methods the Guards need on both hosts.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local Support = {}

-- Physics runs in Studio, where a loose part would fall during a test.
local function anchored(name: string, position: Vector3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Position = position
	return part
end

--- Jest gives each spec its own package copy. Pass that copy to the helpers.
function Support.new(Guards)
	local helpers = {}
	local cleanup = {}

	function helpers.Cleanup()
		for i = #cleanup, 1, -1 do
			cleanup[i]()
		end
		table.clear(cleanup)
	end

	--- Guards answer with more than one value and Jest's expect takes only one.
	function helpers.expect(value: any)
		return JestGlobals.expect(value)
	end

	--- Returns the text of a refusal.
	function helpers.why(guard, player, ...): any
		local ok, text = guard(player, ...)
		assert(ok == false, `expected a refusal, got {tostring(ok)}`)
		return text
	end

	function helpers.Defer(fn)
		table.insert(cleanup, fn)
	end

	local nextId = 0
	function helpers.fakePlayer(options: { Character: Model?, Ping: number?, UserId: number? }?)
		local opts = options or {}
		nextId += 1
		local player = {
			Name = `Guarded{nextId}`,
			UserId = opts.UserId or 9000 + nextId,
			Parent = Players,
			Character = opts.Character,
			Ping = opts.Ping or 0,
			Children = {},
		}
		function player.GetNetworkPing(self)
			return self.Ping
		end
		function player.FindFirstChildOfClass(self, className)
			return self.Children[className]
		end
		return player
	end

	function helpers.scratch(className: string, parent: Instance?): any
		local instance = Instance.new(className)
		if parent ~= nil then
			instance.Parent = parent
		end
		table.insert(cleanup, function()
			instance:Destroy()
		end)
		return instance
	end

	--- Builds a character with a HumanoidRootPart when position is given and a Humanoid
	--- when walkSpeed is given.
	function helpers.character(position: Vector3?, walkSpeed: number?): Model
		local model = helpers.scratch("Model", Workspace)
		if position ~= nil then
			anchored("HumanoidRootPart", position).Parent = model
		end
		if walkSpeed ~= nil then
			local humanoid = Instance.new("Humanoid")
			humanoid.WalkSpeed = walkSpeed
			humanoid.Parent = model
		end
		return model
	end

	--- Builds a character whose PrimaryPart is its Head, as on an R6 rig.
	function helpers.headed(position: Vector3, head: Vector3): Model
		local model = helpers.character(position)
		local part = anchored("Head", head)
		part.Parent = model
		model.PrimaryPart = part
		return model
	end

	--- Without a size the part keeps the engine's default of 4 x 1.2 x 2 studs.
	function helpers.part(position: Vector3, size: Vector3?): BasePart
		local p = helpers.scratch("Part", Workspace)
		if size ~= nil then
			p.Size = size
		end
		p.Anchored = true
		p.Position = position
		return p
	end

	-- Signet recognises a context by its protected metatable. Fields
	-- alone cannot identify it.
	local CONTEXT = table.freeze({ __metatable = "Signet.GuardContext" })
	function helpers.context(now: number, lastAccepted: number)
		return setmetatable({ Event = "Spec.Hit", Now = now, LastAccepted = lastAccepted }, CONTEXT)
	end

	--- Returns what a client can send as the second tuple argument, with every context
	--- field but no metatable.
	function helpers.forged(now: number, lastAccepted: number)
		return { Event = "Spec.Hit", Now = now, LastAccepted = lastAccepted }
	end

	--- Luau disallows collectgarbage("collect"). Allocate until the collector clears
	--- fresh weak entries.
	function helpers.collect(): boolean
		for _ = 1, 3 do
			local sentinel = setmetatable({}, { __mode = "k" })
			sentinel[{}] = true
			local spins = 0
			while next(sentinel) ~= nil do
				local _ = table.create(32)
				spins += 1
				if spins > 50000000 then
					return false
				end
			end
		end
		return true
	end

	--- Returns the bytes one call of `fn` leaves behind on average.
	function helpers.bytesPerCall(fn: (index: number) -> ()): number
		local calls = 2000
		for i = 1, 20 do
			fn(i)
		end
		local before = collectgarbage("count")
		for i = 21, 20 + calls do
			fn(i)
		end
		return (collectgarbage("count") - before) * 1024 / calls
	end

	function helpers.identity(_, value)
		return value
	end

	function helpers.raised(fn): string
		local ok, err = pcall(fn)
		assert(not ok, "expected an error")
		return tostring(err)
	end

	--- Returns every argument, including nils that a table loop would skip.
	function helpers.each(...): () -> (number?, any)
		local values = table.pack(...)
		local i = 0
		return function()
			i += 1
			if i > values.n then
				return nil, nil
			end
			return i, values[i]
		end
	end

	function helpers.contains(text: string, fragment: string): boolean
		return string.find(text, fragment, 1, true) ~= nil
	end

	--- Patches the module's own environment so the spec can see calls to warn.
	function helpers.captureWarnings(): { string }
		local env = getfenv(Guards.Cooldown)
		local original = env.warn
		local seen = {}
		env.warn = function(...)
			table.insert(seen, table.concat({ ... }, " "))
		end
		table.insert(cleanup, function()
			env.warn = original
		end)
		return seen
	end

	function helpers.count(list: { string }, fragment: string): number
		local found = 0
		for _, message in list do
			if helpers.contains(message, fragment) then
				found += 1
			end
		end
		return found
	end

	--- Applies Guards.Configure for one spec and schedules a return
	--- to the defaults afterwards.
	function helpers.configure(settings)
		Guards.Configure(settings)
		table.insert(cleanup, function()
			Guards.Configure({})
		end)
	end

	return helpers
end

return Support
