--!nonstrict
-- A reload can give a removed member's wire ID to another member. A retained face must
-- stop sending in every delivery mode, even if its writer is armed.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, Internal = Harness.Net, Harness.Internal
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local MEMBERS = {
	Copies = {},
	Never = { Broadcast = "Never" },
	Always = { Broadcast = "Always" },
	Bulk = { Priority = "Bulk" },
	Puff = { Delivery = "Unreliable" },
	Level = { Delivery = "Latest" },
	Twin = { Delivery = "Unordered" },
}

for _, armed in { false, true } do
	it(`raises for every verb of every delivery; armed: {armed}`, function()
		local members = { Keep = Net.ToClient(t.U8) }
		for name, options in MEMBERS do
			members[name] = Net.ToClient(t.U8, options)
		end
		local sim = track.Loopback(Net.Define("ReloadedAway", members), { Mode = "Integrity" })
		local rt, alice = Harness.Server(sim), sim.Players[1]
		local verbs = {}
		for name in MEMBERS do
			local face = sim.Server[name]
			verbs[`{name}.FireAll`] = face.FireAll
			verbs[`{name}.Fire`] = function(v)
				face.Fire(alice, v)
			end
			verbs[`{name}.FireList`] = function(v)
				face.FireList({ alice }, v)
			end
			verbs[`{name}.FireAllEach`] = function(v)
				face.FireAllEach({ v })
			end
		end
		if armed then
			for _ = 1, 2 do
				for _, send in verbs do
					send(1)
				end
				sim.Step(2)
			end
		end
		-- The replacement event reuses one of the removed members' IDs.
		local record = Internal.BundleRecord(Net.Define("ReloadedAway", { Keep = Net.ToClient(t.U8) }))
		Internal.Runtime.Register(rt, record)
		sim.Step(2)
		local frames = Harness.CaptureS2C(sim, alice, "R")
		local wrong = {}
		for name, send in verbs do
			local ok, err = pcall(send, 2)
			if ok or not string.find(tostring(err), "was reloaded without it; nothing was sent", 1, true) then
				table.insert(wrong, `{name}: {ok} {err}`)
			end
		end
		sim.Step(3)
		table.sort(wrong)
		expect({ table.concat(wrong, "\n"), #frames }).toEqual({ "", 0 })
	end)

	it(`raises for a client's sends and calls; armed: {armed}`, function()
		local members = {
			Keep = Net.ToServer(t.U8),
			Low = Net.ToServer(t.U8, { Priority = "Low" }),
			Puff = Net.ToServer(t.U8, { Delivery = "Unreliable" }),
			Level = Net.ToServer(t.U8, { Delivery = "Latest" }),
			Twin = Net.ToServer(t.U8, { Delivery = "Unordered" }),
			Ask = Net.Call(t.U8, t.U8),
		}
		local sim = track.Loopback(Net.Define("ReloadedAwayClient", members), { Mode = "Integrity" })
		local alice, got = sim.Players[1], 0
		sim.Server.Ask.Handle(function(_, v)
			return v
		end)
		sim.Server.Keep.On(function()
			got += 1
		end)
		local verbs = {}
		for _, name in { "Low", "Puff", "Level", "Twin" } do
			verbs[name] = sim.As(alice)[name].Fire
		end
		verbs.Ask = sim.As(alice).Ask.Invoke
		if armed then
			for _ = 1, 2 do
				for name, send in verbs do
					if name ~= "Ask" then
						send(1)
					end
				end
				sim.Step(2)
			end
		end
		local record = Internal.BundleRecord(Net.Define("ReloadedAwayClient", { Keep = Net.ToServer(t.U8) }))
		Internal.Runtime.Register(Harness.Client(sim, alice), record)
		local wrong = {}
		for name, send in verbs do
			local ok, err = pcall(send, 2)
			if ok or not string.find(tostring(err), "was reloaded without it", 1, true) then
				table.insert(wrong, `{name}: {ok} {err}`)
			end
		end
		sim.Step(3)
		table.sort(wrong)
		expect({ table.concat(wrong, "\n"), got, #sim.Violations(alice) }).toEqual({ "", 0, 0 })
	end)
end
