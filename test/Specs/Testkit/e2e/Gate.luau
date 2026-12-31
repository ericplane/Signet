--!nonstrict
-- End-to-end specs require a working engine. Try a one-player loopback to detect one.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)

local REQUIRE_ENGINE = true

local Gate = {}

local function message(err: any): string
	if type(err) == "table" then
		local text = err.message or err.Message
		if type(text) == "string" and text ~= "" then
			return text
		end
	end
	local text = tostring(err)
	return string.match(text, "^[^\n]*") or text
end

local probed = false
local ready = false
local reason = "not probed"
local Net, SignetTest = nil, nil

local function probe()
	if probed then
		return
	end
	probed = true
	local ok, err = pcall(function()
		Net = require(ReplicatedStorage.Packages.Signet)
		SignetTest = require(ReplicatedStorage.DevPackages.SignetTest)
		local bundle = Net.Define("TestkitE2EGate", { Ping = Net.ToServer(Net.T.U8) })
		local sim = SignetTest.Loopback(bundle, { Players = 1 })
		local got = 0
		sim.Server.Ping.On(function()
			got += 1
		end)
		sim.As(sim.Players[1]).Ping.Fire(1)
		sim.Step()
		sim.Destroy()
		assert(got == 1, "a fire did not arrive through the loopback")
	end)
	ready = ok
	if not ok then
		reason = message(err)
		if REQUIRE_ENGINE then
			error("Testkit e2e: the engine probe failed: " .. reason, 0)
		end
	end
end

--- Runs describe when the engine is available. Otherwise the skipped
--- suite names the reason.
function Gate.Describe(name: string, body: () -> ())
	probe()
	if ready then
		JestGlobals.describe(name, body)
	else
		-- Jest still runs a skipped suite's body to collect tests. Register one
		-- placeholder because the real body needs the engine.
		JestGlobals.describe.skip(`{name} (skipped until the engine is integrated: {reason})`, function()
			JestGlobals.it("needs the integrated engine", function() end)
		end)
	end
end

--- Returns Signet and SignetTest, or nil while the gate is closed.
function Gate.Modules(): (any, any)
	probe()
	return Net, SignetTest
end

return Gate
