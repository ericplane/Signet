-- Check the MAC suite on every Signet entry. Timed setup must avoid Net.Stats unless
-- Profile.Mac is set. SignetBlake3 must reject every other suite.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

local source = fs.readFile("bench/src/Adapters/Signet.luau")
local function extract(header: string, stop: string): string
	local first = string.find(source, `\n{header}`, 1, true)
	local last = first and string.find(source, stop, first + 1, true)
	assert(first and last, `{header} in Adapters/Signet.luau`)
	return string.sub(source, first + 1, last + #stop - 1)
end
local checkKernel = luau.load(
	extract("local MAC_KERNEL = ", "\n") .. extract("local function checkKernel(", "\nend\n") .. "return checkKernel\n",
	{ debugName = "checkKernel" }
)()

-- Include the base entry alongside the tables passed to Signet.Variant.
local variants = {}
for _, name in { "SignetOff", "SignetSigned", "SignetBlake3", "SignetPrev" } do
	-- selene: allow(global_usage) -- the adapter's globals, with Signet.Variant returning its table
	local env = setmetatable({
		script = { Parent = { Signet = "Signet" } },
		require = function()
			return {
				Variant = function(v)
					return v
				end,
			}
		end,
	}, { __index = _G })
	variants[name] = luau.load(fs.readFile(`bench/src/Adapters/{name}.luau`), { environment = env })()
	is(variants[name].Name, name, `{name}'s variant table`)
end
local own = string.match(source, "\nlocal Signet = build%((%b{})%)")
assert(own, "the Signet entry's variant table")
variants.Signet = luau.load(`return {own}`)()
is(variants.Signet.Name, "Signet", "the Signet entry's variant table")
is(variants.SignetBlake3.Mac, "Blake3", "SignetBlake3 sets Profile.Mac")

-- Make any Stats call fail immediately.
local untouchable = {
	Stats = function()
		error("Net.Stats called", 0)
	end,
}
local function reading(kernel: string)
	local calls = 0
	return {
		Stats = function()
			calls += 1
			return { Kernel = kernel }
		end,
	}, function()
		return calls
	end
end

for name, variant in variants do
	for _, side in { "server", "client" } do
		if variant.Mac == nil then
			local ok, err = pcall(checkKernel, variant, untouchable, side)
			is(ok, true, `{name} ({side}): no Mac, Net.Stats not called ({err})`)
		end
	end
end
for _, side in { "server", "client" } do
	local Net, calls = reading("Blake3All")
	is(pcall(checkKernel, variants.SignetBlake3, Net, side), true, `SignetBlake3 ({side}) with Blake3All passes`)
	is(calls(), 1, `SignetBlake3 ({side}): one Stats read`)
	for _, wrong in { "Blake3", "Poly1305", "None" } do
		local ok, err = pcall(checkKernel, variants.SignetBlake3, (reading(wrong)), side)
		is(ok, false, `SignetBlake3 ({side}) with {wrong} fails setup`)
		is(
			string.find(err, `the {side} of Packages.SignetBlake3 runs the {wrong} MAC suite, not Blake3All`, 1, true)
				~= nil,
			true,
			`SignetBlake3 ({side}) with {wrong}: the reason ({err})`
		)
	end
end

-- Check both peers. ServerReady checks after reading the mode and the client checks
-- after the handshake.
local _, serverCalls = string.gsub(source, '\n\t\t\tcheckKernel%(variant, Net, "server"%)', "")
local _, clientCalls = string.gsub(source, '\n\t\t\tcheckKernel%(variant, Net, "client"%)', "")
is(serverCalls, 1, "ServerReady checks the server's suite")
is(clientCalls, 1, "the client checks its own suite")

-- Run Server, ServerReady and Client with a stub game and package that counts Net.Stats
-- calls. SignetBlake3 needs one read per peer. Entries without Profile.Mac need none.
local function anything(): any
	local p
	p = setmetatable({}, {
		__index = function()
			return p
		end,
		__call = function()
			return p
		end,
	})
	return p
end
local published = "Integrity"
local remotes = {
	GetChildren = function()
		return {}
	end,
	GetAttribute = function()
		return published
	end,
}
local Net = setmetatable({
	_Start = function() end,
	Configure = function() end,
	Client = {
		WaitReady = function()
			return true
		end,
	},
}, {
	__index = function()
		return anything()
	end,
})
local packages = {
	FindFirstChild = function(_, name)
		return {
			Package = name,
			FindFirstChild = function()
				return remotes
			end,
		}
	end,
}
local replicated = {
	FindFirstChild = function(_, name)
		return if name == "Packages" then packages else nil
	end,
}
-- selene: allow(global_usage) -- the adapter's globals
local adapterEnv = setmetatable({
	game = {
		GetService = function()
			return replicated
		end,
	},
	script = anything(),
	require = function(module)
		return if type(module) == "table" and rawget(module, "Package") then Net else anything()
	end,
}, { __index = _G })
local Adapter = luau.load(source, { debugName = "Signet", environment = adapterEnv })()
local ctx = { Relax = false, Config = { ManyEvents = 3, SetupTimeout = 30 } }
for name, variant in variants do
	local adapter = if name == "Signet" then Adapter else Adapter.Variant(variant)
	local wrong = variant.Mac ~= nil
	for _, kernel in { "Blake3All", "Poly1305" } do
		local calls = 0
		Net.Stats = function()
			calls += 1
			return { Kernel = kernel }
		end
		published = variant.Mode or "Integrity"
		local okServer, errServer = pcall(function()
			adapter.Server(ctx)
			adapter.ServerReady(ctx)
		end)
		local serverReads = calls
		local okClient, errClient = pcall(adapter.Client, ctx)
		local bad = wrong and kernel ~= "Blake3All"
		is(okServer, not bad, `{name} with {kernel}: server setup ({errServer})`)
		is(okClient, not bad, `{name} with {kernel}: client setup ({errClient})`)
		is(serverReads, if wrong then 1 else 0, `{name} with {kernel}: Net.Stats reads in the server's setup`)
		is(calls - serverReads, if wrong then 1 else 0, `{name} with {kernel}: Net.Stats reads in the client's setup`)
	end
end

-- Model a package without Compact. Only SignetPrev may use plain text and omit the
-- packing note. Other entries must fail setup.
local options = {}
local OldString = function(_, ...)
	assert((...) == nil, "unknown option 'Compact'")
	return anything()
end
Net.T = setmetatable({}, {
	__index = function(_, name)
		return if name == "String" then options.String else anything()
	end,
})
for name, variant in variants do
	for _, old in { false, true } do
		local adapter = Adapter.Variant(variant)
		options.String = if old then OldString else anything()
		Net.Stats = function()
			return { Kernel = "Blake3All" }
		end
		published = variant.Mode or "Integrity"
		local ok, err = pcall(function()
			adapter.Server(ctx)
			adapter.ServerReady(ctx)
			adapter.Client(ctx)
		end)
		is(ok, not old or name == "SignetPrev", `{name}, old package {old}: setup ({err})`)
		if ok then
			for _, scenario in { "MixedStrings", "MixedBroadcast60" } do
				local note = adapter.ScenarioNotes[scenario]
				is(note ~= nil, not old, `{name}, old package {old}: {scenario}'s note ({note})`)
			end
		end
	end
end

print(`test_signet_kernel: {tests} checks passed`)
