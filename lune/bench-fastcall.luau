--!nonstrict
-- A separate module environment disables Luau's fastcalls. Run
-- `lune run lune/bench-fastcall` to check that the Jest host and benchmark loader
-- retain them and that every loader computes the same result.
local process = require("@lune/process")
local makeHost = require("./test-host")
local Bundle = require("./bundle")

local KERNEL = [[
--!strict
local Kernel = {}
function Kernel.Run(n: number): number
	local acc = 0
	for i = 1, n do
		acc += math.floor(i * 0.5) + bit32.band(i, 7) + bit32.bxor(i, 5) + math.abs(-i) % 3 + math.min(i, 9)
		acc = bit32.band(acc, 0xFFFFFF)
	end
	return acc + (if typeof(script) == "Instance" then 0 else 1)
end
return Kernel
]]

local host = makeHost()
local H = host.H
local folder = H.NewInstance("Folder")
H.StateOf(folder).Name = "FastcallProbe"
local function kernel(name: string)
	local module = H.NewInstance("ModuleScript")
	H.StateOf(module).Name = name
	H.StateOf(module).Props.Source = KERNEL
	H.Instance.SetParent(module, folder)
	return module
end
local module = kernel("Kernel")
local kept = kernel("SignetGuards") -- module listed in KEEPS_ENVIRONMENT
H.Instance.SetParent(folder, host.Game:GetService("ServerStorage"))

local N = 2_000_000
local slow = H.Loader.NewScope(nil):Require(kept)
local jest = H.Loader.NewScope(nil):Require(module)
local fastInterp = Bundle.Scope(host, { Native = false }).Require(module)
local fastNative = Bundle.Scope(host, { Native = true }).Require(module)

-- Other processes can slow any round. Interleave loaders and keep the minimum time for
-- each.
local times = { math.huge, math.huge, math.huge, math.huge }
local outputs = {}
for _ = 1, 7 do
	for index, fn in { slow.Run, fastInterp.Run, fastNative.Run, jest.Run } do
		local started = os.clock()
		outputs[index] = fn(N)
		times[index] = math.min(times[index], os.clock() - started)
	end
end
local slowTime, interpTime, nativeTime, jestTime = times[1], times[2], times[3], times[4]
local slowResult, interpResult, nativeResult, jestResult = outputs[1], outputs[2], outputs[3], outputs[4]

print(string.format("an environment of its own       %8.2f ms", slowTime * 1000))
print(string.format("Jest host                       %8.2f ms   %.2fx faster", jestTime * 1000, slowTime / jestTime))
print(
	string.format("fast loader, interp (O2)        %8.2f ms   %.2fx faster", interpTime * 1000, slowTime / interpTime)
)
print(
	string.format("fast loader, native             %8.2f ms   %.2fx faster", nativeTime * 1000, slowTime / nativeTime)
)

if slowResult ~= interpResult or slowResult ~= nativeResult or slowResult ~= jestResult then
	print(`bench-fastcall: FAIL, results differ ({slowResult} / {jestResult} / {interpResult} / {nativeResult})`)
	process.exit(1)
end
for name, time in { ["the Jest host"] = jestTime, ["the fast loader"] = interpTime } do
	if slowTime / time < 2 then
		print(`bench-fastcall: FAIL, {name} is not keeping fastcalls (expected >= 2x)`)
		process.exit(1)
	end
end
print("bench-fastcall: PASS")
