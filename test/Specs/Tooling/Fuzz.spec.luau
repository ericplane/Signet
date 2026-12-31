--!nonstrict
-- A fresh simulation runs setup before fuzzing each client-reachable member.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
local Fuzz = require(script.Parent.Cli.Fuzz)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

local Shop = Net.Define("ToolingFuzzShop", {
	Buy = Net.Call({ item = t.U8 }, t.Bool),
	Drop = Net.ToServer({ slot = t.U8 }),
	Admin = Net.Call(t.U8, t.Bool),
	Ping = Net.ToServer(t.None),
	Notice = Net.ToClient(t.U8),
})
local Chat = Net.Define("ToolingFuzzChat", {
	Say = Net.ToServer(t.String(20)),
})

local setups = 0
local function setup(sim)
	setups += 1
	sim.ServerOf(Shop).Buy.Handle(function(_player, request)
		if request.item == 255 then
			error("no item 255")
		end
		return true
	end)
	return nil
end

local function run(extra)
	local input = { SignetTest = SignetTest, Net = Net, Bundles = { Shop, Chat }, Cases = 30, Seed = 3, Setup = setup }
	for key, value in extra or {} do
		input[key] = value
	end
	return Fuzz.Run(input)
end

local function byPath(outcome)
	local out = {}
	for _, entry in outcome.Entries do
		out[entry.Path] = entry
	end
	return out
end

describe("signet fuzz", function()
	it("fuzzes every client-to-server member in its own sim and finds the handler's bug", function()
		setups = 0
		local outcome = run()
		local paths = {}
		for _, entry in outcome.Entries do
			table.insert(paths, entry.Path)
		end
		expect(paths).toEqual({
			"ToolingFuzzChat.Say",
			"ToolingFuzzShop.Admin",
			"ToolingFuzzShop.Buy",
			"ToolingFuzzShop.Drop",
			"ToolingFuzzShop.Ping",
		})
		expect(outcome.Failed).toBe(true)
		expect(setups).toBe(4)
		local entries = byPath(outcome)
		expect(entries["ToolingFuzzShop.Admin"].Skipped).toBe("no handler (install one in the --setup module)")
		expect(entries["ToolingFuzzShop.Ping"].Skipped).toBe("it carries t.None, no value to vary")
		for _, path in { "ToolingFuzzChat.Say", "ToolingFuzzShop.Drop" } do
			local report = entries[path].Report
			expect(report.Failure).toBeNil()
			expect(report.Cases).toBe(30)
			expect(report.Accepted).toBe(30)
		end
		local failure = entries["ToolingFuzzShop.Buy"].Report.Failure
		expect(failure.Kind).toBe("HandlerError")
		expect(failure.Shrunk).toEqual({ item = 255 })
		expect(failure.Reproduced).toBe(true)

		local text = table.concat(Fuzz.Format(outcome), "\n")
		expect(text).toContain("Signet: fuzz ToolingFuzzChat.Say (ToServer): 30 case(s), 30 accepted, 0 refused.")
		expect(text).toContain(
			"Signet: fuzz ToolingFuzzShop.Admin (Call): skipped, no handler (install one in the --setup module)."
		)
		expect(text).toContain(
			`Signet: fuzz ToolingFuzzShop.Buy (Call): FAILED on case {failure.Case} (HandlerError): `
		)
		expect(text).toContain("no item 255")
		expect(text).toContain(
			"  a spec that replays it, in the command's sim (SignetTest.Loopback(ToolingFuzzShop, { Players = 2, Seed = 3, "
				.. "Defines = { ToolingFuzzChat } }) and the --setup function run on it):\n    "
		)
		expect(text).toContain("item = 255")
		expect(text).toContain("Signet: fuzz FAILED: 5 member(s), 1 failed, 2 skipped (seed 3).")
	end)

	it("says of a failure on a Vector3 member that the CLI's world has none", function()
		local outcome = {
			Seed = 3,
			Defines = { "ToolingFuzzShop" },
			Entries = {
				{
					Path = "ToolingFuzzShop.Drop",
					Kind = "ToServer",
					Report = {
						Cases = 30,
						Accepted = 0,
						Refused = 0,
						Failure = {
							Case = 1,
							Kind = "HandlerError",
							Message = "ServerScriptService.Shop:12: attempt to index vector with 'Magnitude'",
							Reproduced = true,
						},
					},
				},
				{
					Path = "ToolingFuzzShop.Buy",
					Kind = "Call",
					Report = {
						Cases = 30,
						Accepted = 0,
						Refused = 0,
						Failure = { Case = 2, Kind = "HandlerError", Message = "no item 255", Reproduced = true },
					},
				},
			},
		}
		local lines = Fuzz.Format(outcome)
		local hint = "  the CLI's world is not Roblox: a Vector3 there has .X, .Y and .Z and no .Magnitude"
		local hints = 0
		for i, line in lines do
			if string.sub(line, 1, #hint) == hint then
				hints += 1
				expect(lines[i - 1]).toContain("ToolingFuzzShop.Drop (ToServer): FAILED on case 1 (HandlerError)")
			end
		end
		-- Only the vector failure should carry the hint.
		expect(hints).toBe(1)
	end)

	it("replays one member exactly with --paths, and takes a define's name for all of its members", function()
		local full = byPath(run())["ToolingFuzzShop.Buy"].Report.Failure
		local alone = run({ Paths = { "ToolingFuzzShop.Buy" } })
		expect(#alone.Entries).toBe(1)
		local failure = alone.Entries[1].Report.Failure
		expect(failure.Case).toBe(full.Case)
		expect(failure.Value).toEqual(full.Value)
		expect(failure.Spec).toBe(full.Spec)

		local chat = run({ Paths = { "ToolingFuzzChat" } })
		expect(#chat.Entries).toBe(1)
		expect(chat.Entries[1].Path).toBe("ToolingFuzzChat.Say")
		expect(chat.Failed).toBe(false)
		expect(Fuzz.Format(chat)[2]).toBe("Signet: fuzz passed: 1 member(s), 0 failed, 0 skipped (seed 3).")

		local none = run({ Paths = { "ToolingFuzzShop.Notice", "ToolingFuzzChat" } })
		expect(none.Unmatched).toEqual({ "ToolingFuzzShop.Notice" })
		expect(#none.Entries).toBe(0)
	end)

	it("passes the setup's options to every run; the command line's Cases win", function()
		local function withOptions(sim)
			setup(sim)
			return { Cases = 5 }
		end
		local own = byPath(run({ Cases = false, Setup = withOptions }))
		expect(own["ToolingFuzzShop.Drop"].Report.Cases).toBe(5)
		local flag = byPath(run({ Cases = 7, Setup = withOptions }))
		expect(flag["ToolingFuzzShop.Drop"].Report.Cases).toBe(7)
	end)

	it("runs an event with no listener through the full path, and stops when the setup raises", function()
		local plain = byPath(run({ Setup = false, Paths = { "ToolingFuzzShop" } }))
		expect(plain["ToolingFuzzShop.Drop"].Report.Accepted).toBe(30)
		expect(plain["ToolingFuzzShop.Buy"].Skipped).toBe("no handler (install one in the --setup module)")

		local ok, err = pcall(run, {
			Setup = function()
				error("the shop service is missing")
			end,
		})
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("Signet: the --setup function raised: ")
		expect(tostring(err)).toContain("the shop service is missing")
	end)
end)
