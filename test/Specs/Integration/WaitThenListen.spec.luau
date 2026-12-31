--!nonstrict
-- A caller can connect Once as soon as Wait returns. It must see the second record
-- whether the first was queued or arrived during the wait.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Bundle = Net.Define("AuditWait", { Note = Net.ToClient(t.U8) })

for _, queued in { false, true } do
	it(`Wait then Once sees the next record, queued = {queued}`, function()
		local sim = track.Loopback(Bundle, {})
		local p = sim.Players[1]
		local face = sim.As(p).Note
		local got = {}
		if queued then
			sim.Server.Note.Fire(p, 1)
			sim.Step(3)
		end
		sim.Spawn(function()
			got[1] = face.Wait()
			face.Once(function(v)
				got[2] = v
			end)
		end)
		if not queued then
			sim.Server.Note.Fire(p, 1)
		end
		sim.Server.Note.Fire(p, 2)
		sim.Step(4)
		expect(got).toEqual({ 1, 2 })
	end)
end
