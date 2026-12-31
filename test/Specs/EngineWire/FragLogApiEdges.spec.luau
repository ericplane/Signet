--!nonstrict
-- Check fragment size limits, the log throttle and boundary values in public calls.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Frag = require(Signet.Wire.Frag)
local Log = require(Signet.Features.Log)
local Net = require(Signet)
local Const = require(Signet.Core.Const)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local t = Net.T

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

afterEach(function()
	Net.Stop()
	Log.Reset()
	TestHost.SetEcho(true)
end)

describe("Wire/Frag EOF and MIN_CHUNK boundaries", function()
	it("rejects exact-EOF truncated Frag records cleanly", function()
		-- End the input before the first byte of the fragment.
		local b = buffer.create(1)
		buffer.writeu8(b, 0, Const.FragFlags.First)
		local st0 = Frag.ReadRecord(b, 0, 0)
		expect(st0).toBe(Const.Status.Truncated)
		-- Include only the flags. Without a total, readVarUInt returns nil and the
		-- record is malformed.
		local st1 = Frag.ReadRecord(b, 0, 1)
		expect(st1).toBe(Const.Status.Malformed)
	end)

	it("splits at exact MIN_CHUNK = 64 boundary and refuses 63-byte non-final chunks", function()
		local src = Fixtures.Stream(128)
		local body = buffer.create(100)
		buffer.fill(body, 0, 0x41, 100)
		buffer.copy(src.Buf, 0, body, 0, 100)
		src.N = 100
		src.Count = 1
		src.Ends[1] = 100
		src.RefEnds[1] = 0

		-- The first unicast header takes 5 bytes for 0, Frag, flags and two one-byte
		-- lengths. Of 68 bytes only 63 remain, below MIN_CHUNK of 64 and too few to
		-- finish the 100-byte record.
		local dst63 = Fixtures.Stream(128)
		expect(Frag.Split(dst63, src, 1, 68, false)).toBe(0)

		-- With 69 bytes the same header leaves exactly 64, so the split must succeed.
		local dst64 = Fixtures.Stream(128)
		local used = Frag.Split(dst64, src, 1, 69, false)
		expect(used).toBe(69)
		expect(src.HeadOff).toBe(64)
	end)
end)

describe("Features/Log >1,024-key throttle sweep", function()
	it("sweeps expired keys once past 1,024 distinct keys while keeping active throttling working", function()
		local now = 10
		local fakeRt: any = {
			Clock = {
				Now = function()
					return now
				end,
			},
			Studio = false,
		}
		local emitted = 0
		local conn = Log.OnLog(function()
			emitted += 1
		end, true)

		-- Cross the 1,024-key sweep threshold with 1,030 keys in 103 groups of 10.
		-- Advancing 2 seconds per group keeps within the global limit of 10 per second
		-- and expires earlier keys.
		for i = 1, 1030 do
			if i % 10 == 1 then
				now += 2 -- past both one-second throttle windows
			end
			Log.Throttled(fakeRt, "k" .. i, "SEND_INVALID", "Warn", "msg")
		end
		expect(emitted).toBe(1030)

		-- The sweep must still leave the most recent key throttled.
		Log.Throttled(fakeRt, "k1030", "SEND_INVALID", "Warn", "msg")
		expect(emitted).toBe(1030)
		conn:Disconnect()
	end)
end)

describe("Api boundary validations", function()
	it("validates WaitReady(0), Near(origin, 0), Iter Max = 1, and OnLog non-function", function()
		expect(function()
			Net.OnLog("not-a-function" :: any)
		end).toThrow('got "not-a-function"')

		local pred = Net.Near(Vector3.new(0, 0, 0), 0)
		expect(type(pred)).toBe("function")

		local ev = Net.Define("ApiBoundaries", {
			Ping = Net.ToServer(t.U8),
		})
		local iter = Net.Iter(ev.Server.Ping, { Max = 1 })
		expect(type(iter)).toBe("function")
		expect(function()
			Net.Iter(ev.Server.Ping, { Max = 0 })
		end).toThrow()

		local Api = require(Signet.Api)
		expect(function()
			Api.Client.WaitReady({ Realm = "Client" } :: any, 0)
		end).toThrow("number of seconds > 0")
	end)
end)
