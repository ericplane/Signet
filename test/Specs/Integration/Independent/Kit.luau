--!nonstrict
-- These examples use the public faces a game receives from its define modules.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local FakePlayer = require(ReplicatedStorage.DevPackages.SignetTest.FakePlayer)

local Kit = {}

Kit.Net = Net
Kit.SignetTest = SignetTest
Kit.FakePlayer = FakePlayer
Kit.Modes = { "Off", "Integrity" }

-- Loss and reordering apply only to unreliable lanes.
Kit.Realistic = table.freeze({ Latency = 0.05, Jitter = 0.1, Loss = 0.02 })
-- Long enough for one round trip plus the client's flush pacing under Kit.Realistic.
Kit.RoundTrip = 0.5

--- Builds sims and destroys them all in afterEach.
function Kit.Tracker()
	local sims = {}
	local track = {}
	function track.Loopback(bundle, options)
		local sim = SignetTest.Loopback(bundle, options)
		table.insert(sims, sim)
		return sim
	end
	function track.Cleanup()
		local first = nil
		for _, sim in sims do
			local ok, err = pcall(sim.Destroy)
			if not ok and first == nil then
				first = err
			end
		end
		table.clear(sims)
		if first ~= nil then
			error(first, 0)
		end
	end
	return track
end

--- Runs sim time until `predicate()` holds (checked every frame), failing after `seconds`.
function Kit.Until(sim, predicate, seconds: number?, what: string?)
	local frames = math.ceil((seconds or 5) * 60)
	for _ = 1, frames do
		if predicate() then
			return
		end
		sim.Run(1 / 60)
	end
	if not predicate() then
		error(`not reached within {seconds or 5} simulated seconds: {what or "condition"}`, 2)
	end
end

--- A Part in workspace (the Lune host's Roblox mock and Studio both replicate nothing: the sim shares one DataModel).
function Kit.Part(name: string, position: Vector3?): BasePart
	local part = Instance.new("Part")
	part.Name = name
	if position ~= nil then
		part.Position = position
	end
	part.Parent = workspace
	return part
end

--- Distance between two Vector3s (the Lune host's Vector3 arithmetic yields plain vectors without .Magnitude).
function Kit.Distance(a: Vector3, b: Vector3): number
	local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- Collects every call of a listener as packed argument lists.
function Kit.Collect(face)
	local got = {}
	face.On(function(...)
		table.insert(got, table.pack(...))
	end)
	return got
end

-- Walk strong keys and values to count reachable entries and buffer bytes. Skip weak tables.
function Kit.Census(roots: { [string]: any }): { Entries: number, Tables: number, BufferBytes: number }
	local seen = {}
	local census = { Entries = 0, Tables = 0, BufferBytes = 0 }
	local function walk(value)
		local kind = type(value)
		if (kind ~= "table" and kind ~= "buffer") or seen[value] then
			return
		end
		seen[value] = true
		if kind == "buffer" then
			census.BufferBytes += buffer.len(value)
			return
		end
		local meta = getmetatable(value)
		local mode = if type(meta) == "table" then rawget(meta, "__mode") else nil
		if type(mode) == "string" then
			return
		end
		census.Tables += 1
		for key, inner in next, value do
			census.Entries += 1
			walk(key)
			walk(inner)
		end
		if type(meta) == "table" then
			walk(meta)
		end
	end
	for _, root in roots do
		walk(root)
	end
	return census
end

--- Net.Debug.Why's report for a definition on one of the sim's runtimes (server: sim._ServerRuntime).
function Kit.WhyReport(runtime, path: string): string
	return Net._Internal.Why.Report(runtime, path)
end

function Kit.ShapeProblems(value, shape, path: string?): { string }
	local problems = {}
	local function walk(v, s, p)
		if type(s) == "string" then
			if type(v) ~= s then
				table.insert(problems, `{p}: expected {s}, got {type(v)}`)
			end
			return
		end
		if type(v) ~= "table" then
			table.insert(problems, `{p}: expected a table, got {type(v)}`)
			return
		end
		for key, inner in s do
			walk(v[key], inner, `{p}.{key}`)
		end
	end
	walk(value, shape, path or "value")
	return problems
end

return Kit
