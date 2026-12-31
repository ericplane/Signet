--!strict
-- The documentation generators must agree with the engine's limits and drop reasons.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local ByteCost = require(script.Parent.Cli.ByteCost)
-- The frozen Const tables have literal field types. The generators
-- expect string-keyed maps.
local Const: any = require(ReplicatedStorage.Packages.Signet.Core.Const)
local Defaults: any = require(ReplicatedStorage.Packages.Signet.Core.Defaults)
local Flowchart = require(script.Parent.Cli.Flowchart)
local Limits = require(script.Parent.Cli.Limits)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function contains(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

describe("Limits", function()
	it("documents every knob in Core/Defaults and nothing else", function()
		expect(Limits.Missing(Defaults)).toEqual({})
		expect(Limits.Unknown(Defaults)).toEqual({})
	end)

	it("renders defaults, live markers and reasons", function()
		local page = Limits.Generate({ Defaults = Defaults })
		expect(contains(page, "# Limits and defaults")).toBe(true)
		expect(contains(page, "| `Server.HelloTimeout` | 60 |  | Seconds from session creation")).toBe(true)
		expect(contains(page, "Never a kick by default")).toBe(true)
		expect(contains(page, '| `Server.Policy` | `"Quarantine"` | live |')).toBe(true)
		expect(contains(page, "| `Server.Limits.RelBps` | 32,768 |")).toBe(true)
		expect(contains(page, '| `"Action"` | 10 | 20 |')).toBe(true)
		expect(contains(page, '| `Profile.Mode` | `"Integrity"` |')).toBe(true)
		expect(contains(page, "BroadcastMode")).toBe(false)
		expect(contains(page, "Zstd")).toBe(false)
		expect(contains(page, "| `HoldRecordsPerDefine` | 256 |")).toBe(true)
	end)

	it("gives FlushHz's UnrelBps floor from Core/Defaults (Schema/Options refuses less)", function()
		local caps = Defaults.Caps
		local limits = Defaults.Config.Server.Limits
		local most = caps.ClientFlushHzMax
		local floor = math.ceil(most * caps.MinFrameCharge / caps.BucketRefillClientMirror - 1e-6)
		local covers = math.floor(limits.UnrelBps * caps.BucketRefillClientMirror / caps.MinFrameCharge)
		local function commas(n: number): string
			local text = tostring(n)
			return (string.reverse((string.gsub(string.reverse(text), "(%d%d%d)(%d)", "%1,%2"))))
		end
		local row = Limits.Basis["Config.Server.Limits.FlushHz"]
		local needle = `UnrelBps at least FlushHz x {caps.MinFrameCharge} / {caps.BucketRefillClientMirror} ({commas(
			floor
		)} at {most}; the default {commas(limits.UnrelBps)} covers {covers})`
		expect(row).toContain(needle)
		expect(Limits.Basis["Caps.ClientFlushHzMax"]).toContain(
			`UnrelBps at least FlushHz x {caps.MinFrameCharge} / {caps.BucketRefillClientMirror}`
		)
	end)

	it("gives Phase's figures as a timing model's, not as measurements of a live server", function()
		-- Live runs establish no upper bound, so the timing model cannot promise one.
		local row = Limits.Basis["Config.Server.ClientFlush"]
		expect(row).toContain("In a timing model (60 Hz server, 3.65 ms each way) a stream of 1,200 events a second")
		expect(row).toContain("Live it depends on the server: two runs of November 2026 read 14.9 ms, one with each")
		expect(row).toContain("a server whose own frames run long takes most of the gain away")
		expect(contains(row, "never more than")).toBe(false)
		expect(Defaults.Config.Server.ClientFlush).toBe("Phase")
	end)

	it("catches drift in both directions", function()
		local extra = table.clone(Defaults) :: any
		extra.Caps = table.clone(Defaults.Caps) :: any
		extra.Caps.NewKnob = 1
		expect(Limits.Missing(extra)).toEqual({ "Caps.NewKnob" })
		local fewer = table.clone(Defaults) :: any
		fewer.Caps = table.clone(Defaults.Caps) :: any
		fewer.Caps.WhyRing = nil
		expect(Limits.Unknown(fewer)).toEqual({ "Caps.WhyRing" })
	end)
end)

describe("Flowchart", function()
	it("places every drop reason of Core/Const", function()
		expect(Flowchart.Unplaced(Const.Drop)).toEqual({})
		expect(Flowchart.Stale(Const.Drop)).toEqual({})
	end)

	it("uses Why hints, filling template slots, and falls back when one is missing", function()
		local page, report = Flowchart.Generate({
			Drop = Const.Drop,
			DropField = Const.DropField,
			Hints = { RateLocal = "fired faster than its RateLimit ({rate}): raise it" },
		})
		expect(contains(page, "| `RateLocal` | `Rate` | fired faster than its RateLimit ([rate]): raise it |")).toBe(
			true
		)
		expect(contains(page, "```mermaid\nflowchart TD")).toBe(true)
		expect(contains(page, "CQ1 -- no --> CQ2")).toBe(true)
		expect(table.find(report.MissingHints, "Guard")).never.toBeNil()
		expect(table.find(report.MissingHints, "RateLocal")).toBeNil()
	end)

	it("keeps mermaid labels intact when hints contain quotes", function()
		local page = Flowchart.Generate({
			Drop = Const.Drop,
			DropField = Const.DropField,
			Hints = { Invalid = 'see "SEND_INVALID"' },
		})
		expect(contains(page, "Invalid: see #quot;SEND_INVALID#quot;")).toBe(true)
	end)
end)

describe("ByteCost", function()
	it("falls back to the promised sizes when the codec modules are unavailable", function()
		local page, report = ByteCost.Generate({ DefaultMax = Const.DefaultMax })
		expect(report.Measured).toBe(0)
		expect(report.Unmeasured > 40).toBe(true)
		expect(contains(page, "# Types and byte costs")).toBe(true)
		expect(contains(page, "| `t.Vector3(t.F16)` | `Vector3` | 6 | 6 \\* |")).toBe(true)
		expect(contains(page, "\\* Not measured")).toBe(true)
		expect(contains(page, "string 256 B, buffer 1024 B, array 256, map 64, set 64")).toBe(true)
	end)

	it("measures through Net.T and Size, and reports drift from the promise", function()
		-- The fake size lookup uses each node's name to supply a known result.
		local fakeT = setmetatable({}, {
			__index = function(self: any, key: string): any
				if key == "Raw" or key == "Instance" or key == "EnumItem" then
					return self
				end
				local node = { Name = key }
				return setmetatable(node, {
					__call = function(): any
						return node
					end,
				})
			end,
		})
		local function measure(node: any, direction: string): (number, number?)
			if node.Name == "Vector3" then
				return 7, 7
			end
			if node.Name == "BasePart" and direction == "C2S" then
				return 2, 2
			end
			return 0, 0
		end
		local page, report = ByteCost.Generate({ T = fakeT, Measure = measure })
		expect(report.Unmeasured).toBe(0)
		expect(contains(page, "\\* Not measured")).toBe(false)
		local drift = table.concat(report.Mismatches, "\n")
		expect(drift).toMatch("t.Vector3%(%): measured 7 B, the codec contract promises 12 B")
		expect(contains(page, "| 0 (C2S 2) |")).toBe(true)
	end)
end)
