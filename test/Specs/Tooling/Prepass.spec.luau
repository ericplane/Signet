--!strict
-- The pre-pass accepts Roblox Luau syntax while preserving strings and comments.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Prepass = require(script.Parent.Cli.Prepass)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function apply(source: string): (string, number)
	return Prepass.Apply(source)
end

describe("explicit instantiation", function()
	it("strips type arguments after a call target, keeping columns", function()
		local out, n = apply("local x = f<<T>>(1)")
		expect(n).toBe(1)
		expect(out).toBe("local x = f     (1)")
		expect(#out).toBe(#"local x = f<<T>>(1)")
	end)

	it("balances nested generics and skips function-type arrows", function()
		local out = apply("local y = g<<(a: A) -> B<C>>>(x)")
		expect(out).toBe("local y = g" .. string.rep(" ", 18) .. "(x)")
	end)

	it("works after method calls and keeps newlines inside type arguments", function()
		local out = apply("local z = a.b:c<<{\n x: number }>>(1)")
		expect(select(2, string.gsub(out, "\n", ""))).toBe(1)
		expect((string.find(out, "<<", 1, true))).toBeNil()
		expect(string.match(out, "c%s+%(1%)$")).never.toBeNil()
	end)

	it("leaves strings, comments and long strings alone", function()
		local source = 'local s = "f<<T>>(1)" -- f<<A>>()\nlocal w = [[ g<<B>>() ]]\n--[==[ h<<C>>() ]==]'
		local out, n = apply(source)
		expect(n).toBe(0)
		expect(out).toBe(source)
	end)

	it("rewrites inside interpolated-string holes only", function()
		local out = apply("local s = `f<<T>>() {f<<T>>(1)}`")
		expect(out).toBe("local s = `f<<T>>() {f     (1)}`")
	end)
end)

describe("const", function()
	it("rewrites a const declaration to local", function()
		local out, n = apply("const x = 5\nconst  y: number = 2")
		expect(n).toBe(2)
		expect(out).toBe("local x = 5\nlocal  y: number = 2")
	end)

	it("keeps locals, fields and assignments named const", function()
		local source = "local const = 3\nprint(t.const)\nconst = 4\nconst(1)"
		local out, n = apply(source)
		expect(n).toBe(0)
		expect(out).toBe(source)
	end)
end)

describe("Apply", function()
	it("returns the source unchanged when there is nothing to rewrite", function()
		local source = "local a = b < c and d > e\nreturn a"
		local out, n = apply(source)
		expect(n).toBe(0)
		expect(out).toBe(source)
	end)

	it("is idempotent", function()
		local once = apply("const a = f<<T>>(1)")
		local twice, n = apply(once)
		expect(twice).toBe(once)
		expect(n).toBe(0)
	end)
end)
