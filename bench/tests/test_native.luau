-- Checks attribution of native compilation failures from engine log messages.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local NativeWatch = luau.load(fs.readFile(process.args[1] or "bench/src/Shared/NativeWatch.luau"))()

local tests = 0
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end

local LIVE =
	"Native code generation of script =ReplicatedStorage.Bench.Generated.Blink.Server failed:  Memory allocation limit reached for native code generation.  Script will be interpreted."
local ZAP =
	"Native code generation of script =ReplicatedStorage.Bench.Generated.Zap.Work.Server failed:  Memory allocation limit reached for native code generation.  Script will be interpreted."

local path, reason = NativeWatch.Parse(LIVE)
is(path, "ReplicatedStorage.Bench.Generated.Blink.Server", "the live pilot's script")
is(reason, "Memory allocation limit reached for native code generation.", "its reason")
is(NativeWatch.IsMemoryFull(reason :: string), true, "memory full")
is(NativeWatch.Parse(ZAP), "ReplicatedStorage.Bench.Generated.Zap.Work.Server", "a nested generated module")
local own, why = NativeWatch.Parse(
	"Native code generation of script =ReplicatedStorage.Packages.Signet.Codec.Delta failed: Function is too large.\n"
)
is(own, "ReplicatedStorage.Packages.Signet.Codec.Delta", "a script's own limit")
is(why, "Function is too large.", "its reason, the line break gone")
is(NativeWatch.IsMemoryFull(why :: string), false, "not the VM's memory")
is(NativeWatch.Parse("[Bench] Setting up Blink 0.18.9"), nil, "another line")
is(NativeWatch.Parse("@@BENCH " .. LIVE), nil, "the warning quoted inside another line is not one")
is(NativeWatch.Parse("Native code generation of script  failed: x"), nil, "no script")

local function owner(p: string): string
	local o, s = NativeWatch.Owner(p)
	return `{o} {s}`
end
is(owner("ReplicatedStorage.Packages.Signet.Codec.Delta"), "Signet Packages.Signet", "Signet's entry copy")
is(owner("ReplicatedStorage.Packages.SignetOff.Runtime"), "SignetOff Packages.SignetOff", "the Off copy")
is(owner("ReplicatedStorage.Bench.Generated.Blink.Server"), "Blink Generated.Blink", "generated code")
is(
	owner("ReplicatedStorage.Bench.Vendor.ByteNetMax.ByteNetMax.process"),
	"ByteNetMax Vendor.ByteNetMax",
	"vendored code"
)
is(owner("ReplicatedStorage.Bench.Shared.Measure"), "Harness Bench", "the harness's shared modules")
is(owner("ServerScriptService.BenchOrchestrator"), "Harness BenchOrchestrator", "the orchestrator")
is(owner("Players.Player1.PlayerScripts.BenchRunner.Gui"), "Harness BenchRunner", "the client runner")
is(owner("ServerScriptService.GameScript"), "Other ServerScriptService", "a script outside the bench")
is(owner("ReplicatedStorage.Packages"), "Other ReplicatedStorage", "the Packages folder itself")

-- Prefer the script's owner when registered. Otherwise use the current library.
local entries = { blink = "Blink", signetoff = "SignetOff", netray = "NetRay" }
local function find(name: string): string?
	return entries[string.lower(name)]
end
local f = NativeWatch.Attribute("ReplicatedStorage.Bench.Generated.Blink.Server", "x", find, "Signet")
is(f.Lib, "Blink", "charged to the owner, not to the turn")
is(f.Source, "Generated.Blink", "its folder")
is(f.MemoryFull, false, "reason x")
is(f.During, "Signet", "the turn kept")
is(
	NativeWatch.Attribute("ReplicatedStorage.Packages.signetoff.Codec", "x", find, nil).Lib,
	"SignetOff",
	"the entry's own name"
)
is(
	NativeWatch.Attribute("ReplicatedStorage.Bench.Vendor.SharedDep.Signal", "x", find, "NetRay").Lib,
	"NetRay",
	"a folder no entry owns: the library whose turn it was"
)
is(
	NativeWatch.Attribute("ReplicatedStorage.Bench.Vendor.SharedDep.Signal", "x", find, nil).Lib,
	"SharedDep",
	"no turn: the folder"
)
is(NativeWatch.Attribute("ReplicatedStorage.Bench.Shared.Measure", "x", find, "Blink").Lib, "Harness", "harness stays")
is(NativeWatch.Attribute("Workspace.Script", "x", find, "Blink").Lib, "Other", "a game script stays Other")

-- Read history before MessageOut. Each script counts once with its turn and Take drains
-- the queue.
local handlers = {}
local logService = {
	GetLogHistory = function()
		return { { message = ZAP, messageType = "Warning", timestamp = 0 }, { message = "hello" } }
	end,
	MessageOut = {
		Connect = function(_self, fn)
			table.insert(handlers, fn)
			return {}
		end,
	},
}
NativeWatch.Start(logService, find)
is(#handlers, 1, "connected once")
NativeWatch.Start(logService, find)
is(#handlers, 1, "Start twice connects once")
NativeWatch.SetDuring("Blink")
handlers[1](LIVE, "Warning")
handlers[1](LIVE, "Warning")
handlers[1]("[Bench] library 4 / 4: Blink", "Output")
local taken = NativeWatch.Take()
is(#taken, 2, "the history's failure and the new one, once each")
is(taken[1].Lib, "Zap", "history first (Zap is no entry here: its folder)")
is(taken[1].During, nil, "before any turn")
is(taken[2].Lib, "Blink", "then MessageOut's")
is(taken[2].During, "Blink", "in Blink's turn")
is(taken[2].MemoryFull, true, "memory full")
is(#NativeWatch.Take(), 0, "taken once")

local got = {}
NativeWatch.OnFailure = function(x)
	table.insert(got, x)
end
handlers[1](string.gsub(LIVE, "Blink", "Courier"), "Warning")
is(#got, 1, "OnFailure called")
is(got[1].Lib, "Blink", "with the failure (Courier is no entry here: charged to Blink's turn)")
is(got[1].Source, "Generated.Courier", "its folder kept")
is(#NativeWatch.Take(), 0, "nothing waits")
NativeWatch.OnFailure = nil
NativeWatch.Reset()
local max = NativeWatch.MAX
NativeWatch.MAX = 3
for i = 1, 5 do
	handlers[1](`Native code generation of script =Workspace.S{i} failed: Memory allocation limit reached`, "Warning")
end
is(#NativeWatch.Take(), 3, "MAX kept")
is(NativeWatch.Dropped, 2, "the rest counted")
NativeWatch.MAX = max

-- A run of unrelated lines should need one comparison each and leave nothing queued.
NativeWatch.Reset()
for i = 1, 10000 do
	handlers[1](`@@BENCH \{"Type":"Result","Note":"Native code generation of script {i}"}`, "Output")
end
is(#NativeWatch.Take(), 0, "no other line kept")

-- Rows whose generated schema is split carry a note so readers can identify the code
-- being measured.
do
	local labelOf = {}
	local scenarios = fs.readFile("bench/src/Shared/Scenarios.luau")
	for id, label in string.gmatch(scenarios, '\n\t\tId = "(%w+)",\n\t\tLabel = "(%w+)",') do
		is(labelOf[id], nil, `scenario {id} once`)
		labelOf[id] = label
	end
	is(labelOf.EntitiesMoving20, "S1", "the scenarios read (S1)")
	is(labelOf.StateKeyed, "S12", "the scenarios read (S12)")
	local SPLIT = {
		Blink = { "ManyEvents", "StateKeyed" },
		Zap = { "S9", "S10", "S11" },
		BlinkBlox = { "S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8", "S9", "S10", "S11" },
	}
	for adapter, labels in SPLIT do
		local source = fs.readFile(`bench/src/Adapters/{adapter}.luau`)
		local body = string.match(source, "\n\tScenarioNotes = (%b{})")
		assert(body, `{adapter}'s ScenarioNotes`)
		local noted = {}
		for id in string.gmatch(body, "\n\t\t(%w+) = ") do
			noted[id] = true
		end
		local count = 0
		for id, label in labelOf do
			if table.find(labels, label) or table.find(labels, id) then
				count += 1
				is(noted[id], true, `{adapter} {id} ({label}): its row notes the split schema`)
			end
		end
		is(count >= #labels, true, `{adapter}: every label found`)
	end
end

print(`native watch: {tests} checks passed`)
