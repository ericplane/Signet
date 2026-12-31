-- Checks attribution of errors observed during a security scenario.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local task = require("@lune/task")

local handlers = {}
local MessageOut = {
	Connect = function(_self, fn)
		table.insert(handlers, fn)
		return { Disconnect = function() end }
	end,
}
local Enum = { MessageType = { MessageOutput = "Output", MessageWarning = "Warning", MessageError = "Error" } }
local services = { LogService = { MessageOut = MessageOut } }
-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_cpu.luau
local env = setmetatable({
	game = {
		GetService = function(_self, name)
			return services[name] or {}
		end,
	},
	script = { Parent = { Attack = "Attack", LogSource = "LogSource", Measure = "Measure", Validate = "Validate" } },
	require = function(name)
		if name == "LogSource" then
			return luau.load(fs.readFile("bench/src/Shared/LogSource.luau"), { environment = { Enum = Enum } })()
		end
		return { Name = name }
	end,
	Enum = Enum,
	task = task,
}, { __index = _G })
local Security = luau.load(fs.readFile(process.args[1] or "bench/src/Shared/Security.luau"), { environment = env })()
Security.Init({})
assert(#handlers == 1, "Init connects the Output")

local tests = 0
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end
local function out(text: string, kind: string)
	for _, fn in handlers do
		fn(text, kind)
	end
end
local log = Security.ErrorLog
local LogSourceOf = env.require("LogSource").EntryOf
local STREAM = "ReplicatedStorage.Lib.Server:315: attempt to get length of a nil value"

-- Model an earlier failure that logs the same error every idle frame.
log.Start(nil)
for _ = 1, 120 do
	out(STREAM, Enum.MessageType.MessageError)
end
out("[Bench] the harness's own line", Enum.MessageType.MessageError)
local errors, _, _, _, caused, known = log.Take()
is(errors, 120, "the Idle window's errors (the harness's lines left out)")
is(caused, 120, "nothing known before the Idle window: every error counts")
is(known[STREAM], true, "the stream's text is remembered")

log.Start(known)
for frame = 1, 200 do
	out(STREAM, Enum.MessageType.MessageError)
	if frame == 50 or frame == 150 then
		out("ReplicatedStorage.Lib.Server:90: buffer access out of bounds", Enum.MessageType.MessageError)
	end
end
out("a warning", Enum.MessageType.MessageWarning)
out("a print", Enum.MessageType.MessageOutput)
local warnings, first
errors, warnings, first, _, caused = log.Take()
is(errors, 202, "ServerErrors keeps every error")
is(caused, 2, "only the attack's own errors are charged")
is(warnings, 1, "warnings counted apart")
is(#first, 3, "the first three error lines kept")

log.Start({})
out(STREAM, Enum.MessageType.MessageError)
out(STREAM, Enum.MessageType.MessageError)
errors, _, _, _, caused = log.Take()
is(errors, 2, "errors")
is(caused, 2, "no earlier stream: all charged")

out(STREAM, Enum.MessageType.MessageError)
log.Start(nil)
errors = log.Take()
is(errors, 0, "nothing between windows")

-- Only the first line identifies a message, so an appended stack must still match.
log.Start(known)
out(STREAM .. "\nStack Begin", Enum.MessageType.MessageError)
errors, _, _, _, caused = log.Take()
is(errors, 1, "one error")
is(caused, 0, "same first line as the stream: not charged")

log.Lib("Blink")
local ByteNetMax = "ReplicatedStorage.Bench.Vendor.ByteNetMax.ByteNetMax.process.client:113: attempt to index nil"
log.Start({ [ByteNetMax] = true })
out(ByteNetMax, Enum.MessageType.MessageError)
out("Max lua stack size reached", Enum.MessageType.MessageError)
out("Stack Begin", Enum.MessageType.MessageOutput)
out("Script 'ReplicatedStorage.Bench.Vendor.Red._Index.red-blox_red@2.3.2.red.Net.Client', Line 80", "Info")
out("Script 'ReplicatedStorage.Bench.Shared.Security', Line 9", "Info")
out("Stack End", "Info")
out("ReplicatedStorage.Packages.Signet.Net:12: boom", Enum.MessageType.MessageError)
out("ReplicatedStorage.Bench.Generated.Blink.Server:835: invalid argument #1 to 'len'", Enum.MessageType.MessageError)
out("an error naming no code", Enum.MessageType.MessageError)
out("Stack Begin", "Info")
out("Script 'ReplicatedStorage.Bench.Generated.Blink.Server', Line 835", "Info")
out("Stack End", "Info")
out("[BridgeNet2] a warning", Enum.MessageType.MessageWarning)
local others
errors, warnings, _, _, caused, _, others = log.Take()
is(errors, 5, "ServerErrors keeps every error")
is(others, 3, "ByteNetMax's (a known text) and Signet's in their text, Red's in its traceback")
is(caused, 2, "Blink's own and the unnamed one with Blink's traceback")
is(warnings, 1, "warnings counted")
log.Start({ ["Max lua stack size reached"] = true })
out("Max lua stack size reached", Enum.MessageType.MessageError)
out("Stack Begin", "Info")
out("Script 'ReplicatedStorage.Bench.Vendor.Red._Index.red-blox_red@2.3.2.red.Net.Client', Line 80", "Info")
out("Stack End", "Info")
out("Max lua stack size reached", Enum.MessageType.MessageError)
errors, _, _, _, caused, _, others = log.Take()
is(errors, 2, "both errors")
is(others, 1, "the one Red's traceback names")
is(caused, 0, "neither charged: one another's, one a repeat")
-- A traceback crossing the boundary must stay out of the next window's errors.
log.Start(nil)
out("an error naming no code", Enum.MessageType.MessageError)
log.Take()
log.Start({})
out("Stack Begin", "Info")
out("Script 'ReplicatedStorage.Bench.Vendor.Red._Index.red-blox_red@2.3.2.red.Net.Client', Line 80", "Info")
out("Stack End", "Info")
errors, _, _, _, caused, _, others = log.Take()
is(errors, 0, "no error in the window")
is(others, 0, "the earlier window's traceback counts nowhere")
is(LogSourceOf("x Bench.Vendor.Red y Bench.Generated.Blink"), "Red", "the first code named")
is(LogSourceOf("ReplicatedStorage.Packages.SignetSigned.Net"), "SignetSigned", "a Signet variant's package")
is(LogSourceOf("Script 'ReplicatedStorage.Bench.Shared.Security', Line 9"), nil, "the harness's own code")

print(`test_security: {tests} checks passed`)
