--!nonstrict
-- The smallest legal budgets and frames must still carry the protocol's own traffic.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Options = require(Signet.Schema.Options)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function messageOf(fn)
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

describe("Options.Config protocol bounds", function()
	it("refuses RelBpsBurst below MinFrameCharge (64) and UnrelBpsBurst below its client mirror floor (72)", function()
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { RelBpsBurst = 63 } } })
		end)).toContain("RelBpsBurst")
		expect(Options.Config({ Server = { Limits = { RelBpsBurst = 64 } } }).Server.Limits.RelBpsBurst).toBe(64)

		expect(messageOf(function()
			Options.Config({ Server = { Limits = { UnrelBpsBurst = 71 } } })
		end)).toContain("UnrelBpsBurst")
		expect(Options.Config({ Server = { Limits = { UnrelBpsBurst = 72 } } }).Server.Limits.UnrelBpsBurst).toBe(72)
	end)

	it("refuses MaxRelFrame too small for CONFIRM and MaxUnrel too small for datagram overhead", function()
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { MaxRelFrame = 15 } } })
		end)).toContain("MaxRelFrame")
		expect(Options.Config({ Server = { Limits = { MaxRelFrame = 16 } } }).Server.Limits.MaxRelFrame).toBe(16)

		expect(messageOf(function()
			Options.Config({ Profile = { TagBytes = 8 }, Server = { Limits = { MaxRelFrame = 19 } } })
		end)).toContain("MaxRelFrame")
		expect(
			Options.Config({ Profile = { TagBytes = 8 }, Server = { Limits = { MaxRelFrame = 20 } } }).Server.Limits.MaxRelFrame
		).toBe(20)

		expect(messageOf(function()
			Options.Config({ Profile = { Mode = "Off" }, Server = { Limits = { MaxRelFrame = 10 } } })
		end)).toContain("MaxRelFrame")
		expect(
			Options.Config({ Profile = { Mode = "Off" }, Server = { Limits = { MaxRelFrame = 11 } } }).Server.Limits.MaxRelFrame
		).toBe(11)

		expect(messageOf(function()
			Options.Config({ Server = { Limits = { MaxUnrel = 6 } } })
		end)).toContain("MaxUnrel")
		expect(Options.Config({ Server = { Limits = { MaxUnrel = 7 } } }).Server.Limits.MaxUnrel).toBe(7)

		expect(messageOf(function()
			Options.Config({ Profile = { TagBytes = 8 }, Server = { Limits = { MaxUnrel = 10 } } })
		end)).toContain("MaxUnrel")
		expect(
			Options.Config({ Profile = { TagBytes = 8 }, Server = { Limits = { MaxUnrel = 11 } } }).Server.Limits.MaxUnrel
		).toBe(11)

		expect(messageOf(function()
			Options.Config({ Profile = { Mode = "Off" }, Server = { Limits = { MaxUnrel = 2 } } })
		end)).toContain("MaxUnrel")
		expect(
			Options.Config({ Profile = { Mode = "Off" }, Server = { Limits = { MaxUnrel = 3 } } }).Server.Limits.MaxUnrel
		).toBe(3)
	end)

	it("refuses MaxRewind above the 24-bit Timestamp half-period (8388 s)", function()
		expect(messageOf(function()
			Options.Config({ Server = { MaxRewind = 8389 } })
		end)).toContain("MaxRewind")
		expect(messageOf(function()
			Options.Config({ Server = { MaxRewind = 10000 } })
		end)).toContain("MaxRewind")
		expect(Options.Config({ Server = { MaxRewind = 8388 } }).Server.MaxRewind).toBe(8388)
	end)
end)
