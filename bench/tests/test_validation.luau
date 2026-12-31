-- Check untimed preflight in the headless simulator. These checks cannot measure Roblox
-- performance.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local makeHost = require("../../lune/test-host")
local host = makeHost({ RequireJest = false })
local stubs = {
	Latency = {
		MAX_CLIENT_FPS = 240,
		Now = function()
			return 0
		end,
	},
}
local services = {
	RunService = {
		RenderStepped = {
			Connect = function()
				return { Disconnect = function() end }
			end,
		},
	},
}
local loaded = {}
local function load(name)
	if stubs[name] then
		return stubs[name]
	end
	if loaded[name] then
		return loaded[name]
	end
	-- selene: allow(global_usage) -- standalone benchmark-module loader, mirroring the Lune host
	local env = setmetatable({
		script = { Parent = { Types = "Types", Payloads = "Payloads", StateSync = "StateSync", Latency = "Latency" } },
		require = load,
		game = {
			GetService = function(_, service)
				return assert(services[service], service)
			end,
		},
		Random = host.Globals.Random,
		Vector3 = host.Globals.Vector3,
		typeof = host.Globals.typeof,
	}, { __index = _G })
	loaded[name] = luau.load(fs.readFile("bench/src/Shared/" .. name .. ".luau"), { environment = env })()
	return loaded[name]
end
local V = load("Validation")
local config = {
	Seed = 20261006,
	EntityCount = 100,
	BoolCount = 1000,
	InventoryItems = 4000,
	UploadItems = 1000,
	TargetCount = 20,
	ManyEvents = 100,
	InventoryRate = 1,
	UploadRate = 0.5,
	ManyRate = 1,
}
local tests = 0
local function finish(kind, change, order)
	local state = V.New(kind, config)
	for _, sequence in order or { 251, 252, 253 } do
		local payload = V.Fixture(kind, sequence, config)
		if change then
			payload = change(payload, sequence)
		end
		assert(V.Record(state, kind, payload, sequence), "fixture was not recorded")
	end
	tests += 1
	return V.Finish(state)
end
for _, kind in { "Entities", "Bools", "Mixed", "Small", "Echo" } do
	assert(finish(kind).Ok, kind)
end
assert(not finish("Entities", function(p)
	p[#p].hp += 1
	return p
end).Ok, "entity corruption must fail")
assert(not finish("Bools", function(p)
	p[#p] = not p[#p]
	return p
end).Ok, "boolean corruption must fail")
assert(not finish("Mixed", function(p, sequence)
	if sequence == 252 then
		p.guild.motto = "corrupt"
	end
	return p
end).Ok, "nested optional corruption must fail")
assert(
	finish("Entities", function(p)
		p[2].rot += host.Globals.Vector3.new(0.001, 0, 0)
		return p
	end).Ok,
	"rotation quantization must pass"
)
assert(not finish("Entities", function(p)
	p[2].pos += host.Globals.Vector3.new(0.01, 0, 0)
	return p
end).Ok, "position corruption must fail")
assert(
	finish("Entities", function(p)
		p[2].rot += host.Globals.Vector3.new(2 * math.pi, -2 * math.pi, 0)
		return p
	end).Ok,
	"wrapped rotations must pass"
)
assert(not finish("Entities", function(p)
	p[2].rot = host.Globals.Vector3.new(math.huge, 0, 0)
	return p
end).Ok, "nonfinite rotation must fail")
assert(not finish("Entities", function(p)
	p[2].pos = host.Globals.Vector3.new(0 / 0, 0, 0)
	return p
end).Ok, "nonfinite position must fail")
assert(finish("Small", nil, { 251, 252, 253, 251 }).Duplicate == 1, "duplicate must be detected")
assert(finish("Small", nil, { 253, 251, 252 }).OutOfOrder == 2, "reordering must be detected")
assert(finish("Small", nil, { 251 }).Missing == 2, "loss must be detected")
for _, kind in { "Inventory", "Upload" } do
	assert(finish(kind).Ok, kind)
	assert(not finish(kind, function(p)
		p.items[#p.items].name ..= "x"
		return p
	end).Ok, kind .. " item corruption must fail")
end
local function many(order, change)
	local state = V.New("Many", config)
	for _, sequence in order do
		for _, entry in V.Fixture("Many", sequence, config) do
			if change then
				entry = change(entry)
			end
			assert(V.Record(state, "Many", entry), "many fixture was not recorded")
		end
	end
	tests += 1
	return V.Finish(state)
end
assert(many({ 251, 252, 253 }).Ok, "Many")
assert(many({ 251, 252 }).Missing == 100, "Many loss must be detected per event")
assert(many({ 252, 251, 253 }).OutOfOrder == 100, "Many reordering is checked per event")
assert(not many({ 251, 252, 253 }, function(entry)
	return { index = entry.index % 100 + 1, a = entry.a, b = entry.b }
end).Ok, "Many events delivered to the wrong handler must fail")
-- Each S12 fixture has four states keyed by entity or record.
local function each(kind, order, change)
	local state = V.New(kind, config)
	for _, sequence in order do
		for _, entry in V.Fixture(kind, sequence, config) do
			if change then
				entry = change(entry, sequence)
			end
			if entry then
				assert(V.Record(state, kind, entry), kind .. " fixture was not recorded")
			end
		end
	end
	tests += 1
	return V.Finish(state)
end
local function copy(entry)
	return table.clone(entry)
end
for _, kind in { "Crowd", "Records" } do
	assert(each(kind, { 251, 252, 253 }).Ok, kind)
	-- A keyframe can legitimately repeat a state.
	local again = each(kind, { 251, 252, 252, 253 })
	assert(again.Ok and again.Duplicate == 4, kind .. " resent states pass")
end
-- Unreliable crowd updates may arrive out of order or go missing if an exact state
-- still arrives.
assert(each("Crowd", { 253, 251 }).Ok, "crowd states may go missing or arrive reordered")
assert(
	each("Crowd", { 251 }, function(entry)
		return if entry.id == 1 then entry else nil
	end).Ok,
	"one crowd state that arrived is enough"
)
assert(not each("Crowd", {}).Ok, "a crowd preflight with nothing delivered fails")
assert(not each("Crowd", { 251, 252, 253 }, function(entry)
	local out = copy(entry)
	out.pos += host.Globals.Vector3.new(0.01, 0, 0)
	return out
end).Ok, "crowd position corruption must fail")
assert(
	each("Crowd", { 251, 252, 253 }, function(entry)
		local out = copy(entry)
		out.yaw += 0.001
		return out
	end).Ok,
	"a yaw within the rotation's quantization passes"
)
assert(not each("Crowd", { 251, 252, 253 }, function(entry)
	local out = copy(entry)
	out.yaw += 0.01
	return out
end).Ok, "crowd yaw corruption must fail")
-- Reliable records must all arrive intact and in order.
assert(not each("Records", { 251, 252 }).Ok, "a missing record must fail")
assert(not each("Records", { 252, 251, 253 }).Ok, "reordered records must fail")
assert(not each("Records", { 251, 252, 253 }, function(entry)
	local out = copy(entry)
	out.equipped = not out.equipped
	return out
end).Ok, "record corruption must fail")
-- S9 preflight must pace large fixtures no faster than the measured workload.
assert(V.Interval("Inventory", config) == 1 and V.Interval("Upload", config) == 2, "S9 fixtures are paced")
assert(V.Interval("Entities", config) == nil and V.Interval("Many", config) == nil, "other kinds keep two Heartbeats")
assert(math.abs(V.Span("Upload", config) - (4 + 2 / 60)) < 1e-9, "upload preflight spans two intervals")
assert(V.Span(nil, config) == 0 and V.Span("Small", config) > 0, "span of no message / small fixtures")
tests += 4
print(`validation: {tests} checks passed`)
