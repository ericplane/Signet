--!nonstrict
-- The engine gives a new thread its creator's script. Once the script is destroyed, a
-- thread that waits never resumes. Load the package through Require so the spec can
-- track calls to coroutine.create.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TestHost = require(script.Parent.TestHost)

local ScriptOwners = {}

function ScriptOwners.New()
	local owners = setmetatable({}, { __mode = "k" })
	local dead = {}
	local waiting = {}
	local real = coroutine

	local function create(fn)
		local thread = real.create(fn)
		owners[thread] = owners[real.running()]
		return thread
	end
	local overlay = table.clone(real)
	overlay.create = create

	local self = {}
	self.Require = TestHost.Raw.NewRequireScope({ coroutine = table.freeze(overlay) })
	self.Net = self.Require(ReplicatedStorage.Packages.Signet)
	self.SignetTest = self.Require(ReplicatedStorage.DevPackages.SignetTest)

	--- Runs fn as the named script. The function must return without yielding.
	function self.As(name: string, fn: () -> ...any): ...any
		local thread = real.create(fn)
		owners[thread] = name
		local results = table.pack(real.resume(thread))
		if not results[1] then
			error(results[2], 0)
		end
		assert(real.status(thread) == "dead", "ScriptOwners.As: the function yielded")
		return table.unpack(results, 2, results.n)
	end

	function self.Destroy(name: string)
		dead[name] = true
	end

	function self.OwnerOf(thread: thread): string?
		return owners[thread]
	end

	--- Stands in for task.wait. The next Frame resumes the thread
	--- unless its script is gone.
	function self.Wait()
		table.insert(waiting, real.running())
		return real.yield()
	end

	function self.Frame()
		local list = waiting
		waiting = {}
		for _, thread in list do
			if not dead[owners[thread]] then
				real.resume(thread)
			end
		end
	end

	return self
end

return ScriptOwners
