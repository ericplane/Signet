--!nonstrict
-- Each message must tell a new user what went wrong and what to write instead.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local t: any = Net.T

local function message(fn: () -> ()): string
	local ok, err = pcall(fn)
	expect(ok).toBe(false)
	return tostring(err)
end

local function defining(schema: () -> any): string
	return message(function()
		Net.Define("NewcomerTexts", { Hit = Net.ToServer(schema()) })
	end)
end

describe("a schema", function()
	it("says that a codec without options takes no ()", function()
		local line = debug.info(1, "l") + 2
		local text = defining(function()
			return { amount = t.U8() }
		end)
		expect(text).toContain(`:{line}: Signet: t.U8 is a codec, not a function`)
		expect(text).toContain("write it without the ()")
		expect(defining(function()
			return t.String(20)()
		end)).toContain("is a codec, not a function")
		expect(defining(function()
			return t.Struct({ a = t.U8 })()
		end)).toContain("Signet: struct is a codec, not a function: write it without the ()")
	end)

	it("still lets a codec be looped over, as any table", function()
		for _, node in { t.U8, t.Array(t.U8, 4), t.Struct({ a = t.Bool }) } do
			local kind = nil
			for key, value in node do
				if key == "Kind" then
					kind = value
				end
			end
			expect(kind).toBe(node.Kind)
		end
	end)

	it("refuses a codec name that does not exist, inside a struct too", function()
		local line = debug.info(1, "l") + 2
		local text = defining(function()
			return { name = t.String(20), amount = t.Strng }
		end)
		expect(text).toContain(`:{line}: Signet: t.Strng is not a codec (did you mean t.String?)`)
		for name, hint in
			{
				number = "t.U8, t.U16",
				Number = "t.F32",
				boolean = "(t.Bool)",
				table = "a plain table of codecs",
				any = "t.Unknown()",
				["nil"] = "t.None",
			}
		do
			text = defining(function()
				return t[name]
			end)
			expect(text).toContain(`Signet: t.{name} is not a codec (`)
			expect(text).toContain(hint)
		end
		for _, bogus in { "Quaternionic", "cf", "str", "vec", "buf", "dict", "uint8", "id" } do
			expect(defining(function()
				return t[bogus]
			end)).toMatch(`t%.{bogus} is not a codec$`)
		end
	end)

	it("asks for a class, enum or Raw float when called or used bare", function()
		expect(defining(function()
			return { target = t.Instance }
		end)).toContain(
			"NewcomerTexts.Hit.target: expected a codec (t.*) or a table of codecs, got t.Instance itself: name a"
		)
		expect(defining(function()
			return t.EnumItem
		end)).toContain(
			"NewcomerTexts.Hit: expected a codec (t.*) or a table of codecs, got t.EnumItem itself: name an"
		)
		expect(defining(function()
			return t.Raw
		end)).toContain(
			"NewcomerTexts.Hit: expected a codec (t.*) or a table of codecs, got t.Raw itself: use t.Raw.F32 or t.Raw.F64"
		)
		expect(defining(function()
			return t.Instance("BasePart")
		end)).toContain("Signet: t.Instance is indexed with '.', not called: write t.Instance.BasePart")
		expect(defining(function()
			return t.EnumItem("Material")
		end)).toContain("Signet: t.EnumItem is indexed with '.', not called: write t.EnumItem.Material")
		expect(defining(function()
			return t.Raw.f32
		end)).toContain("Signet: t.Raw.f32 is not a codec (use t.Raw.F32 or t.Raw.F64)")
	end)

	it("shows how t.Enum takes its strings", function()
		expect(defining(function()
			return t.Enum({ "sword", "bow" })
		end)).toContain('Signet: t.Enum expects its strings one by one, t.Enum("a", "b"), got a table')
	end)

	it("knows a colon on Net.Define and its member constructors", function()
		expect(message(function()
			(Net :: any):Define("NewcomerTexts", {})
		end)).toContain("Signet: Net.Define is called with ':'; call it with '.' not ':'")
		expect(message(function()
			(Net :: any):ToServer(t.U8)
		end)).toContain("Signet: Net.ToServer is called with ':'; call it with '.' not ':'")
		expect(message(function()
			(Net :: any):Value(t.U8)
		end)).toContain("Signet: Net.Value is called with ':'; call it with '.' not ':'")
		expect(message(function()
			(Net :: any):Call(t.U8, t.Bool)
		end)).toContain("Signet: Net.Call is called with ':'; call it with '.' not ':'")
		expect(message(function()
			(Net :: any):ToServerArgs(function(_x: number) end)
		end)).toContain("Signet: Net.ToServerArgs is called with ':'; call it with '.' not ':'")
		expect(message(function()
			(Net :: any).Define({ Hit = Net.ToServer(t.U8) })
		end)).toContain("the define name must be a non-empty string")
	end)
end)

describe("a call", function()
	local Bundle = Net.Define("NewcomerCalls", { Buy = Net.Call(t.U8, t.Bool) })

	it("shows in Studio what a handler returned", function()
		local lines = {}
		local connection = Net.OnLog(function(record)
			if record.Code == "HANDLER_ERROR" then
				table.insert(lines, record.Message)
			end
		end)
		local sim = SignetTest.Loopback(Bundle, { Players = 1 })
		sim.Server.Buy.Handle(function() end)
		local result = sim.Await(function()
			return sim.As(sim.Players[1]).Buy.Try(1)
		end)
		connection:Disconnect()
		sim.Destroy()
		expect(result.Error).toBe("HandlerError")
		expect(lines[1]).toContain("reply failed the response schema: data: expected boolean (t.Bool), got nil")
	end)
end)
