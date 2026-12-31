-- Machine load affects timing, so check loader results and profile metadata without a
-- timing threshold.
local makeHost = require("./test-host")
local Bundle = require("./bundle")
local host = makeHost({ RequireJest = false })
local module = host.Globals.Instance.new("ModuleScript")
module.Name = "NativeAttributeProbe"
module.Parent = host.Game.ReplicatedStorage
local tests = 0
local function check(source, mode, expected, override)
	module.Source = source
	local profile = {}
	local scope = Bundle.Scope(host, { Native = mode, Profile = profile, Override = override })
	assert(scope.Require(module) == 42, "compiled module returned the wrong value")
	assert(#profile == 1 and profile[1].Native == expected, "wrong codegen selection")
	tests += 1
end
local marked = "@native\nlocal function hot() return 42 end\nreturn hot()"
check(marked, "Directive", true)
check(marked, false, false)
check(marked, true, true)
check(marked, "Directive", false, { NativeAttributeProbe = false })
check(marked, "Directive", true, { NativeAttributeProbe = true })
check("--!native\nreturn 42", "Directive", true)
check("return 42", "Directive", false)
check("return 42", "Directive", true, { NativeAttributeProbe = true })
check("-- @native\nreturn 42", "Directive", false)
check("--[=[\n@native\n]=]\nreturn 42", "Directive", false)
check('local text = "@native"\nreturn 42', "Directive", false)
check("local text = [==[\n@native\n]==]\nreturn 42", "Directive", false)
check("local text = `@native`\nreturn 42", "Directive", false)
check("--[=[\n@native\n]=]\n" .. marked, "Directive", true)
print(`bundle: {tests} checks passed`)
