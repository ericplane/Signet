--!nonstrict
-- Standalone decodes in a custom reader must not set the enclosing frame's error.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local function custom(id, read)
	return t.Custom({
		Id = id,
		MinSize = 1,
		MaxSize = 1,
		Write = function(b, at, v)
			buffer.writeu8(b, at, v)
			return 1
		end,
		Read = read,
	})
end

local fails = custom("NestedBlob", function()
	error("nested blob failed", 0)
end)
local yields = custom("NestedSuspended", function()
	coroutine.yield()
	return 0, 1
end)
local blobs = { [fails] = Net.Encode(fails, 0), [yields] = Net.Encode(yields, 0) }
local calls = 0
-- The sender also runs Read, so distinguish it from the receiver.
local receiving = false
local outer = custom("NestedOuter", function(b, at)
	if not receiving then
		return 0, 1
	end
	local chosen = if buffer.readu8(b, at) == 1 then fails else yields
	local decoded = Net.Decode(chosen, blobs[chosen])
	if not decoded.Ok then
		calls += 1
	end
	-- The outer reader consumes the wrong length independently of the inner failure.
	return 0, 2
end)
local bundle = Net.Define("NestedReadErrors", {
	Load = Net.ToServer(outer, { AllowCustom = true }),
})

describe("a nested standalone decode during a frame", function()
	for _, mode in { "Off", "Integrity" } do
		for i, detail in { "throws", "yields" } do
			it(`keeps an unrelated validation result when the inner read {detail} ({mode})`, function()
				calls = 0
				local sim = SignetTest.Loopback(bundle, { Mode = mode, Seed = 11 })
				local player = sim.Players[1]
				sim.Server.Load.On(function() end)
				receiving = false
				sim.As(player).Load.Fire(i)
				receiving = true
				sim.Step()
				local violations = sim.Violations(player)
				sim.Destroy()
				expect(calls).toBe(1)
				expect(#violations).toBe(1)
				expect(violations[1].Kind).toBe("Malformed")
				expect(violations[1].Reason).toBeNil()
			end)
		end
	end
end)
