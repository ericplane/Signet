-- Checks that raising the limits leaves RelFps unset, so Signet keeps its shipped 60
-- reliable frames per second.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local tests = 0
local function is(got: any, want: any, what: string)
	tests += 1
	if got ~= want then
		error(`{what}: expected {tostring(want)}, got {tostring(got)}`, 2)
	end
end

local source = fs.readFile(process.args[1] or "bench/src/Server/SignetConfig.luau")
local function config(bench: { [string]: any }): { [string]: any }
	local services = {}
	function services.WaitForChild(self)
		return self
	end
	-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_rotation_sim.luau
	local env = setmetatable({
		game = {
			GetService = function()
				return services
			end,
		},
		require = function()
			return bench
		end,
	}, { __index = _G })
	return luau.load(source, { environment = env :: any })()
end

local function limits(bench: { [string]: any }): { [string]: any }
	return (config(bench).Server or {}).Limits or {}
end

is(limits({ RelaxLimits = true }).RelFps, nil, "raised limits: RelFps as shipped (no key)")
is(limits({ RelaxLimits = true }).RelFpsBurst, nil, "raised limits: RelFpsBurst as shipped")
is(limits({ RelaxLimits = true }).EventsPerSecond, 65535, "raised limits: the event buckets still raised")
is(config({ RelaxLimits = false }).Server.Limits, nil, "shipped limits: no Limits")

print(`test_signet_limits: {tests} checks passed`)
