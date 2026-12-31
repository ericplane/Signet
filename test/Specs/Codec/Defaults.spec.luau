--!nonstrict
-- A value starts at the game's Default when supplied. Otherwise Signet chooses its
-- starting value.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Net = require(Signet)
local Define = require(Signet.Schema.Define)
local Zero = require(Signet.Codec.Zero)

local H = require(script.Parent.CodecHelper)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t = Net.T

describe("a Value's Default", function()
	it("keeps a wrapped default as the game's own object, methods and all", function()
		local methods = {}
		methods.__index = methods
		function methods:cents()
			return self.n
		end
		local function money(n)
			return setmetatable({ n = n }, methods)
		end
		local codec = t.Wrap(t.U16, function(v)
			return v:cents()
		end, money)
		local initial = money(123)
		local def = Define.Define("DefaultsWrapped", {
			Cash = Define.Spec("Value", codec, nil, { Default = initial }),
			Purse = Define.Spec("Value", { cash = codec }, nil, { Default = { cash = initial } }),
		}, nil, "ReplicatedStorage.Shared.Net.Defaults")
		local saved = Define.Record(def).ByPath.Cash.Default
		expect(saved).toBe(initial)
		expect(table.isfrozen(initial)).toBe(false)
		expect(getmetatable(saved)).toBe(methods)
		expect(H.RoundTrip(H.Codec(codec), saved):cents()).toBe(123)
		local purse = Define.Record(def).ByPath.Purse.Default
		expect(table.isfrozen(purse)).toBe(true)
		expect(purse.cash).toBe(initial)
		expect(purse.cash:cents()).toBe(123)
	end)

	it("owns the bytes of a buffer the game passed", function()
		local initial = buffer.fromstring("a")
		local def = Define.Define("DefaultsBlob", {
			Data = Define.Spec("Value", { blob = t.Buffer(1), twin = t.Buffer(1) }, nil, {
				Default = { blob = initial, twin = initial },
			}),
		}, nil, "ReplicatedStorage.Shared.Net.Defaults")
		buffer.writeu8(initial, 0, 98)
		local saved = Define.Record(def).ByPath.Data.Default
		expect(buffer.readu8(saved.blob, 0)).toBe(97)
		expect(saved.twin).toBe(saved.blob)
	end)
end)

describe("the starting value of a bounded vector", function()
	for _, kind in { "Vector3", "Vector2", "CFrame" } do
		local function of(comp)
			return if kind == "CFrame" then t.CFrame({ Position = comp }) else t[kind](comp)
		end

		it(`{kind}: is the lowest corner when the range leaves zero out`, function()
			for _, comp in { t.Int(1, 50), t.Float(2, 10), t.Float(-9, -3, 0.5) } do
				local codec = of(comp)
				local ok, v = Zero.Of(codec)
				expect(ok).toBe(true)
				expect(Zero.Missing(codec)).toBeNil()
				local at = if kind == "CFrame" then v.Position else v
				expect(at.X).toBe(comp.Min)
				expect(at.Y).toBe(comp.Min)
				local _, _, st = H.Encode(H.Codec(codec), v)
				expect(st).toBeNil()
			end
		end)

		it(`{kind}: stays at zero when the range holds it`, function()
			for _, comp in { t.Int(-50, 50), t.Float(0, 10), t.F32 } do
				local ok, v = Zero.Of(of(comp))
				expect(ok).toBe(true)
				local at = if kind == "CFrame" then v.Position else v
				expect({ at.X, at.Y }).toEqual({ 0, 0 })
			end
		end)
	end
end)

describe("the starting value on a stepped grid", function()
	it("a float starts at 0 when its grid holds 0, also where the division is not exact", function()
		for _, bound in { 0.3, 0.6, 0.7, 1, 1.1, 180 } do
			local _, start = Zero.Of(t.Float(-bound, bound, 0.1))
			expect({ bound, start }).toEqual({ bound, 0 })
			local _, vector = Zero.Of(t.Vector3(t.Float(-bound, bound, 0.1)))
			expect(vector).toEqual(Vector3.zero)
		end
		local _, off = Zero.Of(t.Float(-1, 1, 0.3))
		expect(off).toBe(-1)
	end)

	it("a vector or CFrame whose grid skips 0 starts on the grid", function()
		for _, schema in
			{
				t.Vector3(t.Float(-1, 1, 0.3)),
				t.Vector2(t.Float(-1, 1, 0.3)),
				t.CFrame({ Position = t.Float(-1, 1, 0.3) }),
				t.Vector3(t.Float(-2, 2, 0.7)),
				t.Vector3(t.Float(-0.2, 0.2, 0.3)), -- a bound that f32 rounds outward
				t.Vector3(t.Float(0.7, 2, 0.1)), -- a bound that f32 rounds inward
				t.Vector3(t.Float(0.7, 2)),
			}
		do
			local ok, start = Zero.Of(schema)
			expect(ok).toBe(true)
			expect((H.RoundTrip(H.Codec(schema, "S2C"), start))).toEqual(start)
		end
	end)
end)
