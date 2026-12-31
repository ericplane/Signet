--!nonstrict
-- The log records the runtime's realm and time and keeps an existing message prefix.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Log = require(Signet.Features.Log)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

describe("Features/Log", function()
	local records

	beforeEach(function()
		Log.Reset()
		records = {}
		Log.OnLog(function(record)
			table.insert(records, record)
		end)
	end)

	afterEach(function()
		Log.Reset()
	end)

	it("emits frozen, prefixed records with the runtime's realm and clock", function()
		local rt = Fakes.Runtime({ Realm = "Client" })
		rt._Clock.Now = 12.5
		Log.Emit(rt, "SEND_INVALID", "Warn", "Combat.Hit.Fire: data.charge: expected number", "Combat.Hit")
		expect(#records).toBe(1)
		local record = records[1]
		expect(record.Code).toBe("SEND_INVALID")
		expect(record.Level).toBe("Warn")
		expect(record.Message).toBe("Signet: Combat.Hit.Fire: data.charge: expected number")
		expect(record.Event).toBe("Combat.Hit")
		expect(record.Realm).toBe("Client")
		expect(record.At).toBe(12.5)
		expect(table.isfrozen(record)).toBe(true)
	end)

	it("keeps an existing prefix", function()
		Log.Emit(nil, "NO_BOOT", "Warn", "Signet: already prefixed")
		expect(records[1].Message).toBe("Signet: already prefixed")
	end)

	it("throttles to one line per second per key", function()
		local rt = Fakes.Runtime()
		for _ = 1, 5 do
			Log.Throttled(rt, "k", "SEND_INVALID", "Warn", "x")
		end
		expect(#records).toBe(1)
		rt._Clock.Now = 0.99
		Log.Throttled(rt, "k", "SEND_INVALID", "Warn", "x")
		expect(#records).toBe(1)
		rt._Clock.Now = 1.0
		Log.Throttled(rt, "k", "SEND_INVALID", "Warn", "x")
		expect(#records).toBe(2)
		Log.Throttled(rt, "other", "SEND_INVALID", "Warn", "y")
		expect(#records).toBe(3)
	end)

	it("caps throttled lines at 20 per second globally", function()
		local rt = Fakes.Runtime()
		for index = 1, 50 do
			Log.Throttled(rt, `key{index}`, "LISTENER_ERROR", "Error", "boom")
		end
		expect(#records).toBe(20)
		rt._Clock.Now = 1
		for index = 51, 100 do
			Log.Throttled(rt, `key{index}`, "LISTENER_ERROR", "Error", "boom")
		end
		expect(#records).toBe(40)
	end)

	it("keeps each runtime's throttle in its own clock", function()
		local a = Fakes.Runtime()
		local b = Fakes.Runtime()
		Log.Throttled(a, "k", "BACKLOG", "Warn", "a")
		Log.Throttled(b, "k", "BACKLOG", "Warn", "b")
		expect(#records).toBe(2)
	end)

	it("logs a Once key a single time per VM", function()
		Log.Once(nil, "NO_BOOT", "NO_BOOT", "Warn", "first")
		Log.Once(nil, "NO_BOOT", "NO_BOOT", "Warn", "second")
		expect(#records).toBe(1)
		expect(records[1].Message).toBe("Signet: first")
	end)

	it("isolates a failing sink from the others and from the caller", function()
		local after = 0
		Log.OnLog(function()
			error("sink exploded")
		end)
		Log.OnLog(function()
			after += 1
		end)
		expect(function()
			Log.Emit(nil, "FLUSH_ERROR", "Error", "x")
		end).never.toThrow()
		expect(after).toBe(1)
		expect(#records).toBe(1)
	end)

	it("stops calling a disconnected sink", function()
		local count = 0
		local connection = Log.OnLog(function()
			count += 1
		end)
		Log.Emit(nil, "BACKLOG", "Info", "x")
		connection:Disconnect()
		expect(connection.Connected).toBe(false)
		Log.Emit(nil, "BACKLOG", "Info", "x")
		expect(count).toBe(1)
	end)

	it("turns Signet's own output off while a Replace sink is connected", function()
		local env = getfenv(Log.Emit)
		local original = env.warn
		local warned = 0
		env.warn = function()
			warned += 1
		end
		local ok, err = pcall(function()
			local seen = 0
			local replacing = Log.OnLog(function()
				seen += 1
			end, true)
			local other = Log.OnLog(function() end, true)
			Log.Emit(nil, "BACKLOG", "Warn", "x")
			expect({ seen, warned, #records }).toEqual({ 1, 0, 1 })
			replacing:Disconnect()
			replacing:Disconnect()
			Log.Emit(nil, "BACKLOG", "Error", "x")
			expect({ seen, warned, #records }).toEqual({ 1, 0, 2 })
			other:Disconnect()
			Log.Emit(nil, "BACKLOG", "Warn", "x")
			expect({ seen, warned, #records }).toEqual({ 1, 1, 3 })
		end)
		env.warn = original
		if not ok then
			error(err, 0)
		end
	end)

	it("reports Studio from the runtime when one is given", function()
		expect(Log.Studio(Fakes.Runtime({ Studio = false }))).toBe(false)
		expect(Log.Studio(Fakes.Runtime({ Studio = true }))).toBe(true)
	end)
end)
