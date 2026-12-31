--!strict
-- Precomputed locks let the specs check CLI rules independently of lock generation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Check = require(script.Parent.Cli.Check)
local Fixtures = require(script.Parent.Fixtures)
local Lock = require(script.Parent.Cli.Lock)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local N, Member, Codec = Fixtures.N, Fixtures.Member, Fixtures.Codec

local function lockOf(defines: { any }): any
	return Lock.Build(defines, Fixtures.Internals())
end

local function codes(result: any): { string }
	local out = {}
	for _, item in result.Findings do
		table.insert(out, item.Severity .. " " .. item.Code)
	end
	return out
end

local function run(overrides: { [string]: any }?): any
	local defines = { Fixtures.Combat() }
	local lock = lockOf(defines)
	local input = {
		Server = lock,
		Client = lockOf({ Fixtures.Combat() }),
		Committed = lockOf({ Fixtures.Combat() }),
		Defines = defines,
		Types = {},
		BudgetUnits = 150,
		Options = nil,
	}
	for key, value in overrides or {} do
		input[key] = value
	end
	if input.Committed == false then
		-- An override of false represents a missing committed lockfile.
		input.Committed = nil
	end
	-- Route the t.Instance warning separately so each remaining diagnostic can be
	-- checked in isolation.
	local result = Check.Run(input :: any)
	local kept, security = {}, {}
	for _, item in result.Findings do
		table.insert(if string.sub(item.Code, 1, 9) == "SECURITY_" then security else kept, item)
	end
	result.Findings, result.Security = kept, security
	return result
end

describe("Check.Run", function()
	it("passes when everything is current", function()
		local result = run()
		expect(result.Failed).toBe(false)
		expect(#result.Findings).toBe(0)
	end)

	it("fails on realm divergence and names the members", function()
		local client = Fixtures.Combat()
		client.Members[1].Schema = N("U8")
		local result = run({ Client = lockOf({ client }) })
		expect(result.Failed).toBe(true)
		expect(codes(result)).toContain("Fail REALM_DIVERGENCE")
		expect(result.Findings[1].Message).toMatch("Hit")
		expect(result.Findings[1].Message).toMatch("SCHEMA_MISMATCH")
	end)

	it("fails when a define exists in only one realm", function()
		local result = run({ Client = lockOf({}) })
		expect(result.Findings[1].Code).toBe("REALM_DIVERGENCE")
		expect(result.Findings[1].Message).toMatch("only when loaded as the server")
	end)

	it("fails on datagram overflow but exempts Chunk members", function()
		local function big(chunk: boolean): any
			return Fixtures.Define("Big", {
				Member({
					Path = "Burst",
					Kind = "ToClient",
					S2C = true,
					S2CIndex = 1,
					Schema = N("Array", { Item = N("U32"), MaxLength = 400 }),
					Options = { Delivery = "Unreliable", Chunk = chunk },
					Payload = { S2C = Codec(1, 1602) },
				}),
			})
		end
		local defines = { big(false) }
		local lock = lockOf(defines)
		local failing =
			Check.Run({ Server = lock, Client = lock, Committed = lock, Defines = defines, BudgetUnits = 150 })
		expect(codes(failing)).toEqual({ "Fail DATAGRAM_FIT" })
		expect(failing.Findings[1].Message).toMatch("Chunk = true")

		local chunked = { big(true) }
		local chunkLock = lockOf(chunked)
		local passing = Check.Run({
			Server = chunkLock,
			Client = chunkLock,
			Committed = chunkLock,
			Defines = chunked,
			BudgetUnits = 150,
		})
		expect(passing.Failed).toBe(false)
	end)

	it("fails without a committed lockfile", function()
		local result = run({ Committed = false })
		expect(codes(result)).toEqual({ "Fail LOCK_MISSING" })
	end)

	it("fails on a stale lockfile and explains the diff", function()
		local old = Fixtures.Combat()
		old.Members[1].Schema = Fixtures.Struct({ crit = N("Bool") })
		old.Members[1].Payload = { C2S = Codec(1, 1) }
		table.remove(old.Members, 3)
		local result = run({ Committed = lockOf({ old }) })
		expect(result.Failed).toBe(true)
		local found = codes(result)
		expect(found).toContain("Fail LOCK_STALE")
		expect(found).toContain("Warn LAYOUT_CHANGE")
		expect(found).toContain("Warn SIZE_GROWTH")
		expect(found).toContain("Info ENTRY_ADDED")
	end)

	it("can fail on size growth", function()
		local old = Fixtures.Combat()
		old.Members[1].Payload = { C2S = Codec(3, 3, 1, 176) }
		local result = run({ Committed = lockOf({ old }), Options = { FailOnGrowth = true } })
		local growth = nil
		for _, item in result.Findings do
			if item.Code == "SIZE_GROWTH" then
				growth = item
			end
		end
		expect(growth).never.toBeNil()
		expect(growth.Severity).toBe("Fail")
		expect(growth.Message).toMatch("3 B to 4 B")
	end)

	it("ignores growth below the threshold", function()
		local old = Fixtures.Combat()
		old.Members[1].Payload = { C2S = Codec(3, 3, 1, 176) }
		local diff = Check.Diff(lockOf({ old }), lockOf({ Fixtures.Combat() }), { GrowthBytes = 2 })
		expect(#diff).toBe(0)
	end)

	it("warns above the solver budget", function()
		local define = Fixtures.Combat()
		define.Units = 151
		local result = run({ Defines = { define } })
		expect(codes(result)).toEqual({ "Warn BUDGET_UNITS" })
		expect(result.Failed).toBe(false)
	end)

	it("fails on a stale generated types file and warns on an outdated one", function()
		local stale = run({
			Types = { { Define = "Combat", File = "Combat.types.luau", Hash = "ffffffffffffffff", Current = false } },
		})
		expect(codes(stale)).toEqual({ "Fail TYPES_STALE" })
		expect(stale.Findings[1].Message).toMatch("signet types %-%-luau")

		local outdated = run({
			Types = { { Define = "Combat", File = "Combat.types.luau", Hash = "0123456789abcdef", Current = false } },
		})
		expect(codes(outdated)).toEqual({ "Warn TYPES_OUTDATED" })

		local current = run({
			Types = { { Define = "Combat", File = "Combat.types.luau", Hash = "0123456789abcdef", Current = true } },
		})
		expect(#current.Findings).toBe(0)
	end)
end)

describe("Check.Security (Net.Debug.Audit's static kinds)", function()
	local Struct = Fixtures.Struct

	local function security(members: { any }): { string }
		local out = {}
		for _, item in Check.Security({ Fixtures.Define("Shop", members) }) do
			table.insert(out, `{item.Severity} {item.Code} {item.Path} {item.Field or "-"}`)
		end
		return out
	end

	it("warns on the Combat fixture's client-sent t.Instance, and never fails a check", function()
		local result = run()
		expect(result.Failed).toBe(false)
		expect(#result.Security).toBe(1)
		local item = result.Security[1]
		expect(item.Code).toBe("SECURITY_OPEN_INSTANCE")
		expect(item.Severity).toBe("Warn")
		expect(item.Define).toBe("Combat")
		expect(item.Path).toBe("Hit")
		expect(item.Field).toBe("target")
		expect(item.Message).toMatch(
			'^field target: a client can name any Instance here: use t%.Ref%(class, { Owner = "Self" }%)'
		)
	end)

	it("names each static kind once, on client-sent data only", function()
		expect(security({
			Member({
				Path = "Buy",
				Kind = "Call",
				RequestSchema = Struct({ item = N("U16") }),
				Options = { Delivery = "Reliable", RatePreset = "Economy" },
			}),
			Member({
				Path = "Claim",
				Kind = "Call",
				RequestSchema = Struct({ item = N("U16") }),
				Options = { Delivery = "Reliable", RatePreset = "Economy", Idempotent = true },
			}),
			Member({
				Path = "Blob",
				Kind = "ToServer",
				Schema = Struct({ data = N("Unknown", { MaxLength = 64 }) }),
				Options = { Delivery = "Reliable", AllowUnknown = true, AllowCustom = true },
			}),
			Member({
				Path = "Aim",
				Kind = "ToServer",
				Tuple = true,
				Args = { N("AnyInstance"), N("U8") },
				Options = { Delivery = "Reliable" },
			}),
			Member({
				Path = "Grab",
				Kind = "Duplex",
				Schema = Struct({
					any = N("Ref", { ClassName = "Part", Policy = {} }),
					handle = N("Handle", { ClassName = "Model" }),
					mine = N("Ref", { ClassName = "Tool", Policy = { Owner = "Self" } }),
					near = N("Ref", { ClassName = "Part", Policy = { Within = "Workspace" } }),
					notes = N(
						"Array",
						{ Item = N("String", { MaxLength = 32 }), MaxLength = 256, LengthDefaulted = true }
					),
				}),
				Options = { Delivery = "Reliable" },
			}),
			Member({
				Path = "Pick",
				Kind = "CallClient",
				RequestSchema = N("Instance", { ClassName = "Part" }),
				ResponseSchema = N("Optional", { Inner = N("Instance", { ClassName = "Part" }) }),
				Options = { Delivery = "Reliable" },
			}),
			Member({
				Path = "Show",
				Kind = "ToClient",
				Schema = Struct({
					part = N("Instance", { ClassName = "Part" }),
					text = N("String", { LengthDefaulted = true }),
				}),
				Options = { Delivery = "Reliable" },
			}),
		})).toEqual({
			"Warn SECURITY_ECONOMY_NOT_IDEMPOTENT Buy -",
			"Warn SECURITY_ALLOW_UNKNOWN Blob -",
			"Warn SECURITY_ALLOW_CUSTOM Blob -",
			"Warn SECURITY_OPEN_INSTANCE Aim [1]",
			"Warn SECURITY_OPEN_INSTANCE Grab any",
			"Warn SECURITY_OPEN_INSTANCE Grab handle",
			"Warn SECURITY_DEFAULT_MAX Grab notes",
			"Warn SECURITY_OPEN_INSTANCE Pick -",
		})
	end)
end)

describe("Check.Breaking", function()
	it("lists only layout changes", function()
		local old = Fixtures.Combat()
		old.Members[2].Options = { Delivery = "Unreliable" }
		old.Members[1].Payload = { C2S = Codec(2, 2, 1, 176) }
		local breaking = Check.Breaking(lockOf({ old }), lockOf({ Fixtures.Combat() }))
		expect(#breaking).toBe(1)
		expect(breaking[1].Path).toBe("Aim")
		expect(breaking[1].Message).toMatch("delivery Unreliable %-> Latest")
	end)
end)

describe("Check.Format", function()
	it("prints one line per finding", function()
		local lines = Check.Format({
			{ Severity = "Fail", Code = "LOCK_STALE", Message = "m" },
			{ Severity = "Warn", Code = "LAYOUT_CHANGE", Define = "Combat", Path = "Hit", Message = "x" },
		})
		expect(lines).toEqual({ "FAIL LOCK_STALE: m", "WARN LAYOUT_CHANGE Combat.Hit: x" })
	end)
end)
