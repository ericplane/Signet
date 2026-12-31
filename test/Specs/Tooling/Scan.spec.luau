--!strict
-- The CLI reads parameter names from tuple signatures and handler
-- callbacks in the source.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Scan = require(script.Parent.Cli.Scan)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

describe("Scan.Params", function()
	it("takes the names before annotations, across commas inside types", function()
		expect(Scan.Params("player: Player, map: { [string]: number }, cb: (a: number, b: string) -> (), ...")).toEqual({
			"player",
			"map",
			"cb",
		})
		expect(Scan.Params("")).toEqual({})
		expect(Scan.Params("a, b")).toEqual({ "a", "b" })
	end)
end)

describe("Scan.SignatureParams", function()
	it("finds every curried tuple constructor of a define module", function()
		local source = [[
return Net.Define("Combat", {
	Effect = Net.ToClientArgs(function(name: string, at: Vector3) end)(t.String(24), t.Vector3(t.F16)),
	Move = Signet.ToServerArgs(function(position: Vector3, speed: number, sprinting: boolean) end, {
		Delivery = "Latest",
	})(t.Vector3(), t.F32, t.Bool),
	Sell = Net.CallArgs(function(item: string, qty: number) end, { Timeout = 5 })(t.Bool, t.String(32), t.U8),
	Hit = Net.ToServer({ target = t.Instance.BasePart }),
})]]
		local found = Scan.SignatureParams(source)
		expect(found.Effect).toEqual({ "name", "at" })
		expect(found.Move).toEqual({ "position", "speed", "sprinting" })
		expect(found.Sell).toEqual({ "item", "qty" })
		expect(found.Hit).toBeNil()
	end)

	it("ignores commented-out definitions", function()
		local found = Scan.SignatureParams(
			"-- Old = Net.ToServerArgs(function(a: number) end)(t.U8)\n--[[ X = Net.ToServerArgs(function(b) end) ]]"
		)
		expect(next(found)).toBeNil()
	end)

	it("drops a leaf name defined twice with different parameters", function()
		local found = Scan.SignatureParams([[
A = { Cast = Net.ToServerArgs(function(slot: number) end)(t.U8) },
B = { Cast = Net.ToServerArgs(function(spell: string) end)(t.String(8)) },
C = { Same = Net.ToServerArgs(function(x: number) end)(t.U8) },
D = { Same = Net.ToServerArgs(function(x: number) end)(t.U8) },]])
		expect(found.Cast).toBeNil()
		expect(found.Same).toEqual({ "x" })
	end)
end)

describe("Scan.CallbackParams", function()
	it("returns the first matching callback's parameters across files", function()
		local sources = {
			"local x = 1",
			"Packets.Hit.OnServerEvent:Connect(function(player, target: BasePart, damage)\nend)",
		}
		expect(Scan.CallbackParams(sources, "%.Hit%.OnServerEvent:Connect%s*%(%s*")).toEqual({
			"player",
			"target",
			"damage",
		})
		expect(Scan.CallbackParams(sources, "%.Miss%.On%s*%(%s*")).toBeNil()
	end)

	it("escapes names for patterns", function()
		expect(Scan.Escape("a.b-c")).toBe("a%.b%-c")
	end)
end)
