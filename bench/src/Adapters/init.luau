--!nonstrict
-- Registers benchmark adapters by name and defines the default run order. Each adapter
-- loads its library during setup so unselected entries cannot create remotes.

-- Signet loads after other native libraries because all scripts on a peer share one
-- native code budget. This keeps Signet from displacing a competitor.
local ORDER = {
	-- Plain remotes set the baseline without native code.
	"RemoteEvent",
	"Blink",
	"Zap",
	"BlinkBlox",
	"NetRayCompile",
	"Courier",
	"Lync",
	"QuickNet",
	"Packet",
	"ByteNet",
	"ByteNetMax",
	"BitNet",
	"Satset",
	"Warp10",
	"Jolt",
	"NetRay",
	"Red",
	"BridgeNet2",
	"Comm",
	"Remo",
	"RbxNet",
	"Signet",
}

-- These entries run only when requested by name.
local APART = {
	"CpuCalibration",
	"StallTest",
	"LeakTest",
	"PolledTest",
	"DisturbTest",
	"SignetOff",
	"SignetSigned",
	"SignetBlake3",
	"SignetPrev",
	"ColdStart",
}

local Registry = {
	List = {},
	ByName = {},
}

for _, name in APART do
	local module = script:FindFirstChild(name)
	if module then
		local ok, adapter = pcall(require, module)
		if ok and type(adapter) == "table" and type(adapter.Server) == "function" then
			Registry.ByName[string.lower(adapter.Name)] = adapter
		else
			warn(`[Bench] adapter {name} failed to load: {adapter}`)
		end
	end
end

for _, name in ORDER do
	local module = script:FindFirstChild(name)
	if module then
		local ok, adapter = pcall(require, module)
		if ok and type(adapter) == "table" and type(adapter.Server) == "function" then
			table.insert(Registry.List, adapter)
			Registry.ByName[string.lower(adapter.Name)] = adapter
		else
			warn(`[Bench] adapter {name} failed to load: {adapter}`)
		end
	end
end

-- Adapters missing from ORDER still run last.
for _, module in script:GetChildren() do
	if
		module:IsA("ModuleScript")
		and not Registry.ByName[string.lower(module.Name)]
		and not table.find(ORDER, module.Name)
		and not table.find(APART, module.Name)
	then
		local ok, adapter = pcall(require, module)
		if ok and type(adapter) == "table" and type(adapter.Server) == "function" then
			table.insert(Registry.List, adapter)
			Registry.ByName[string.lower(adapter.Name)] = adapter
		end
	end
end

function Registry.Find(name: string)
	return Registry.ByName[string.lower(name)]
end

function Registry.Names(): { string }
	local names = {}
	for _, a in Registry.List do
		table.insert(names, a.Name)
	end
	for _, name in APART do
		if Registry.ByName[string.lower(name)] then
			table.insert(names, name)
		end
	end
	return names
end

return Registry
