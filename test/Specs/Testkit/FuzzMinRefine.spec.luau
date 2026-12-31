--!nonstrict
-- Fuzz must respect Min, optional wrappers, t.Refine and converters that refuse a value,
-- both when generating values and when shrinking them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local t = Net.T

local function same(v)
	return v
end

local Nickname = t.Refine(t.String(16, { Min = 3 }), function(s: string)
	return string.match(s, "^%a") ~= nil
end, "a nickname starting with a letter")
local AlnumName = t.Refine(t.String(20, { Min = 3 }), function(s: string)
	return string.match(s, "^[%w]+$") ~= nil
end, "letters and digits only")
local EvenByte = t.Refine(t.U8, function(n: number)
	return n % 2 == 0
end, "an even byte")

local Bundle = Net.Define("TestkitFuzzMinRefine", {
	Letters = Net.ToServer(t.String(6, { Min = 3 })),
	Bytes = Net.ToServer(t.Buffer(6, { Min = 3 })),
	List = Net.ToServer(t.Array(t.U8, 6, { Min = 3 })),
	Index = Net.ToServer(t.Map(t.U8, t.U8, 6, { Min = 3 })),
	Members = Net.ToServer(t.Set(t.U8, 6, { Min = 3 })),
	Flags = Net.ToServer(t.Set(t.Bool, 2, { Min = 2 })),
	Fixed = Net.ToServer(t.Buffer(5, { Min = 5 })),
	Transform = Net.ToServer({ v = t.Optional(t.Wrap(t.U8, same, same)) }),
	Choice = Net.ToServer({ v = t.Optional(t.Either(t.U8, t.String(8))) }),
	Positive = Net.ToServer(t.Refine(t.U8, function(v)
		return v > 0
	end, "positive")),
	Bounds = Net.ToServer({
		s = t.String(20, { Min = 3 }),
		b = t.Buffer(16, { Min = 4 }),
		a = t.Array(t.U8, 8, { Min = 2 }),
		m = t.Map(t.U8, t.U8, 8, { Min = 2 }),
		set = t.Set(t.U8, 8, { Min = 2 }),
	}),
	SetNick = Net.ToServer({ name = Nickname }),
	SetName = Net.ToServer({ name = AlnumName, ticket = t.Optional(EvenByte) }),
	Even = Net.ToServer(EvenByte),
	Never = Net.ToServer(t.Refine(t.U8, function()
		return false
	end, "nothing at all")),
	Turn = Net.ToServer({ facing = t.Rotation(), power = t.U8 }),
	Broken = Net.ToServer(t.Wrap(t.U8, same, function()
		error("no such item", 0)
	end)),
})

local sim
afterEach(function()
	if sim ~= nil then
		sim.Destroy()
		sim = nil
	end
end)

local function count(map): number
	local n = 0
	for _ in map do
		n += 1
	end
	return n
end

local function run(name: string, check: ((case: any) -> boolean)?)
	sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
	sim.Server[name].On(function() end)
	return SignetTest.Fuzz(sim, name, { Cases = 10, Seed = 9, Raise = false, MaxCpu = 1, Check = check, Shrinks = 12 })
end

describe("SignetTest.Fuzz with Min, optional wrappers and t.Refine", function()
	for _, name in
		{ "Letters", "Bytes", "List", "Index", "Members", "Flags", "Fixed", "Transform", "Choice", "Positive" }
	do
		it(`sends only valid {name} samples`, function()
			local report = run(name)
			expect(report.Failure).toBeNil()
			expect(report.Accepted).toBe(10)
		end)

		it(`replays and shrinks a failing {name} case`, function()
			local report = run(name, function(case)
				if name == "Transform" or name == "Choice" then
					return case.Value.v == nil
				end
				return false
			end)
			expect(report.Failure.Kind).toBe("Invariant")
		end)
	end

	it("keeps every length at or above its Min, in the samples and in the shrunk case", function()
		sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 41 })
		local short = {}
		sim.Server.Bounds.On(function(_player, data)
			if #data.s < 3 or buffer.len(data.b) < 4 or #data.a < 2 or count(data.m) < 2 or count(data.set) < 2 then
				table.insert(short, data)
			end
			if #data.s >= 5 then
				error("too long", 0)
			end
		end)
		local report = SignetTest.Fuzz(sim, "Bounds", { Cases = 40, Seed = 1, Raise = false })
		expect(short).toEqual({})
		expect(report.Failure.Kind).toBe("HandlerError")
		local shrunk = report.Failure.Shrunk
		expect(#shrunk.s).toBe(5)
		expect(buffer.len(shrunk.b)).toBe(4)
		expect(#shrunk.a).toBe(2)
		expect(count(shrunk.m)).toBe(2)
		expect(count(shrunk.set)).toBe(2)
	end)

	it("finds values a t.Refine accepts, also a narrow one, and shrinks inside it", function()
		sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 43 })
		local bad = 0
		sim.Server.SetNick.On(function(_player, data)
			if #data.name < 3 or string.match(data.name, "^%a") == nil then
				bad += 1
			end
		end)
		sim.Server.SetName.On(function(_player, data)
			if #data.name < 3 or string.match(data.name, "^[%w]+$") == nil then
				bad += 1
			end
		end)
		local nick = SignetTest.Fuzz(sim, "SetNick", { Cases = 30, Seed = 1 })
		expect(nick.Accepted).toBe(30)
		local name = SignetTest.Fuzz(sim, "SetName", { Cases = 60, Seed = 2 })
		expect(name.Accepted).toBe(60)
		expect(bad).toBe(0)

		sim.Server.Even.On(function(_player, n)
			if n % 2 ~= 0 or n >= 10 then
				error("boom", 0)
			end
		end)
		local even = SignetTest.Fuzz(sim, "Even", { Cases = 30, Seed = 1, Raise = false })
		expect(even.Failure.Shrunk).toBe(10)
	end)

	it("draws again when a converter refuses a value, and shrinks to one it accepts", function()
		sim = SignetTest.Loopback(Bundle, { Players = 1, Seed = 44 })
		sim.Server.Turn.On(function(_player, data)
			if data.power >= 10 then
				error("boom", 0)
			end
		end)
		local report = SignetTest.Fuzz(sim, "Turn", { Cases = 60, Seed = 1, Raise = false })
		expect(report.Failure.Kind).toBe("HandlerError")
		expect({ typeof(report.Failure.Shrunk.facing), report.Failure.Shrunk.power }).toEqual({ "CFrame", 10 })
	end)

	it("names the t.Refine or the converter no value passes and asks for Cases", function()
		sim = SignetTest.Loopback(Bundle, { Mode = "Off" })
		for name, why in { Never = "t.Refine (nothing at all)", Broken = "t.Wrap's FromWire (no such item)" } do
			sim.Server[name].On(function() end)
			expect(function()
				SignetTest.Fuzz(sim, name, { Cases = 4, Seed = 3 })
			end).toThrow(`no value passed {why}`)
		end
	end)
end)
