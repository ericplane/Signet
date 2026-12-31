--!nonstrict
-- A non-finite inline Angle in any field must drop only its own row
-- from a FireAllEach run.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local track = H.Tracker()
Jest.afterEach(track.Cleanup)

local OPTS = { Delivery = "Latest", LatestKey = "a", OnInvalid = "Drop" }
local B = Net.Define("LatestInvalidField", {
	B = Net.ToClient({ a = t.U8, b = t.Angle, c = t.U8, d = t.U8 }, OPTS),
	C = Net.ToClient({ a = t.U8, b = t.U8, c = t.Angle, d = t.U8 }, OPTS),
	D = Net.ToClient({ a = t.U8, b = t.U8, c = t.U8, d = t.Angle }, OPTS),
})

for _, key in { "b", "c", "d" } do
	local name = string.upper(key)
	Jest.it(`refuses an infinite angle in field {key} and sends the rows either side of it`, function()
		local sim = track.Loopback(B, { Mode = "Off", Seed = 817 })
		local player = sim.Players[1]
		local received, warnings = {}, 0
		local frames = H.CaptureS2C(sim, player, "V")
		sim.As(player)[name].On(function(v)
			table.insert(received, v.a)
		end)
		local conn = Net.OnLog(function(rec)
			if rec.Code == "SEND_INVALID" then
				warnings += 1
			end
		end)
		local rows = {}
		for i = 1, 3 do
			local row = { a = i, b = 2, c = 2, d = 2 }
			row[key] = if i == 2 then math.huge else i - 1
			rows[i] = row
		end
		sim.Server[name].FireAllEach(rows)
		conn:Disconnect()
		sim.Step(3)
		local stats = sim.ServerNet.Stats().Definitions[`LatestInvalidField.{name}`]
		local bytes = 0
		for _, frame in frames do
			bytes += buffer.len(frame)
		end
		Jest.expect({ warnings, stats.Dropped.Invalid, stats.Sent, received, #frames, bytes })
			.toEqual({ 1, 1, 2, { 1, 3 }, 1, 16 })
	end)
end
