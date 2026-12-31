--!strict
-- Lock entries record canonical member order and whether the payload
-- fits every lane it uses.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)
local Lock = require(script.Parent.Cli.Lock)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local N, Member, Codec = Fixtures.N, Fixtures.Member, Fixtures.Codec

local function entry(lock: any, define: string, path: string): any
	for _, item in lock.Defines[define].Entries do
		if item.Path == path then
			return item
		end
	end
	return nil
end

describe("Lock.Build", function()
	it("writes the header and the define hash", function()
		local lock = Lock.Build({ Fixtures.Combat() }, Fixtures.Internals())
		expect(lock.LockVersion).toBe(1)
		expect(lock.Signet).toBe("1.0.0")
		expect(lock.Protocol).toBe(1)
		expect(lock.Defines.Combat.Hash).toBe("0123456789abcdef")
	end)

	it("sorts entries by Path and records 0-based canonical indices per direction", function()
		local lock = Lock.Build({ Fixtures.Combat() }, Fixtures.Internals())
		local paths = {}
		for _, item in lock.Defines.Combat.Entries do
			table.insert(paths, item.Path)
		end
		expect(paths).toEqual({ "Ability.Cast", "Aim", "Effect", "Hit", "Snapshot" })
		expect(entry(lock, "Combat", "Aim").C2S).toBe(0)
		expect(entry(lock, "Combat", "Hit").C2S).toBe(2)
		expect(entry(lock, "Combat", "Hit").S2C).toBeNil()
		expect(entry(lock, "Combat", "Snapshot").S2C).toBe(1)
	end)

	it("records the exact PascalCase keys of the contract", function()
		local hit = entry(Lock.Build({ Fixtures.Combat() }, Fixtures.Internals()), "Combat", "Hit")
		expect(hit).toEqual({
			Path = "Hit",
			Kind = "ToServer",
			C2S = 2,
			Delivery = "Reliable",
			Schema = "struct{charge:float(0,1),crit:bool,target:inst(BasePart)}",
			MinBytes = 4,
			MaxBytes = 4,
			Refs = 1,
			MaxRetained = 176,
			RateLimit = "Action",
			Audience = "Everyone",
		})
	end)

	it("renders tuple payloads and calls", function()
		local lock = Lock.Build({ Fixtures.Combat() }, Fixtures.Internals())
		expect(entry(lock, "Combat", "Effect").Schema).toBe("(string,vector3)")
		expect(entry(lock, "Combat", "Ability.Cast").Schema).toBe("struct{slot:int(1,4)}->bool")
		expect(entry(lock, "Combat", "Ability.Cast").RateLimit).toBe("Rpc")
		expect(entry(lock, "Combat", "Effect").RateLimit).toBeNil()
	end)

	it("spells a custom rate limit as PerSecond/Burst", function()
		local define = Fixtures.Define("Rates", {
			Member({
				Path = "Spin",
				C2S = true,
				C2SIndex = 1,
				Schema = N("U8"),
				Options = { Delivery = "Reliable", RateLimit = { PerSecond = 5, Burst = 12 } },
				Payload = { C2S = Codec(1, 1) },
			}),
		})
		expect(entry(Lock.Build({ define }, Fixtures.Internals()), "Rates", "Spin").RateLimit).toBe("5/12")
	end)

	it("takes sizes over every codec the member compiles", function()
		local define = Fixtures.Define("Both", {
			Member({
				Path = "Ping",
				Kind = "Duplex",
				C2S = true,
				S2C = true,
				C2SIndex = 1,
				S2CIndex = 1,
				Schema = N("Instance", { ClassName = "Part" }),
				Payload = { C2S = Codec(2, 2, 1, 10), S2C = Codec(0, 0, 1, 40) },
			}),
		})
		local ping = entry(Lock.Build({ define }, Fixtures.Internals()), "Both", "Ping")
		expect(ping.MinBytes).toBe(0)
		expect(ping.MaxBytes).toBe(2)
		expect(ping.MaxRetained).toBe(40)
	end)

	it("omits MaxBytes when a codec is unbounded (t.Unknown)", function()
		local define = Fixtures.Define("Loose", {
			Member({
				Path = "Any",
				Kind = "ToClient",
				S2C = true,
				S2CIndex = 1,
				Schema = N("Unknown"),
				Payload = { S2C = Codec(1, nil) },
			}),
		})
		expect(entry(Lock.Build({ define }, Fixtures.Internals()), "Loose", "Any").MaxBytes).toBeNil()
	end)

	it("reports DatagramFit for Unreliable and Latest members only", function()
		local lock = Lock.Build({ Fixtures.Combat() }, Fixtures.Internals())
		expect(entry(lock, "Combat", "Aim").DatagramFit).toBe(true)
		expect(entry(lock, "Combat", "Snapshot").DatagramFit).toBe(true)
		expect(entry(lock, "Combat", "Hit").DatagramFit).toBeNil()
	end)

	it("fails DatagramFit on the broadcast lane before the unicast lane", function()
		-- On U the 2-byte id and 947-byte body take 949 of 950 bytes. On V the 2
		-- lenRefs bytes raise the cost to 951, over the 949-byte limit.
		local define = Fixtures.Define("Big", {
			Member({
				Path = "Blob",
				Kind = "ToClient",
				S2C = true,
				S2CIndex = 1,
				Schema = N("Buffer"),
				Options = { Delivery = "Unreliable" },
				Payload = { S2C = Codec(1, 947) },
			}),
		})
		expect(entry(Lock.Build({ define }, Fixtures.Internals()), "Big", "Blob").DatagramFit).toBe(false)
	end)

	it("fits an Unordered member on the unicast lane alone, with four bytes less room", function()
		local function fit(size: number): boolean?
			local define = Fixtures.Define("Raced", {
				Member({
					Path = "Blob",
					Kind = "ToClient",
					S2C = true,
					S2CIndex = 1,
					Schema = N("Buffer"),
					Options = { Delivery = "Unordered" },
					Payload = { S2C = Codec(1, size) },
				}),
			})
			return entry(Lock.Build({ define }, Fixtures.Internals()), "Raced", "Blob").DatagramFit
		end
		local room = Fixtures.Internals().Wire.DatagramCheckU
		-- Unordered uses only unicast. Reserve 2 bytes for the id and 4 for the
		-- sequence number.
		expect(fit(room - 6)).toBe(true)
		expect(fit(room - 5)).toBe(false)
	end)

	it("uses Compile.DatagramCost when the internals provide it", function()
		local seen = {}
		local internals = Fixtures.Internals({
			DatagramCost = function(_codec: any, idBytes: number, lane: string): number
				table.insert(seen, lane .. idBytes)
				return 10000
			end,
		})
		local lock = Lock.Build({ Fixtures.Combat() }, internals)
		expect(entry(lock, "Combat", "Aim").DatagramFit).toBe(false)
		-- Net.Define allows 2 bytes for the id.
		expect(table.find(seen, "U2")).never.toBeNil()
	end)

	it("refuses two defines with the same name", function()
		expect(function()
			Lock.Build({ Fixtures.Combat(), Fixtures.Combat() }, Fixtures.Internals())
		end).toThrow('two modules define "Combat"')
	end)

	it("encodes byte-identically for the same records", function()
		local a = Lock.Encode(Lock.Build({ Fixtures.Combat() }, Fixtures.Internals()))
		local b = Lock.Encode(Lock.Build({ Fixtures.Combat() }, Fixtures.Internals()))
		expect(a).toBe(b)
		expect((string.find(a, '"Entries": [', 1, true))).never.toBeNil()
	end)
end)
