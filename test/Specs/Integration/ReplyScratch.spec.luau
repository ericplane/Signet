--!nonstrict
-- A custom writer can see bytes left in its destination by the preceding struct reply.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local track = H.Tracker()
Jest.afterEach(track.Cleanup)
local readback = t.Custom({
	Id = "ReviewReplyBuffer196",
	MinSize = 12,
	MaxSize = 12,
	Write = function(b, c, takePrevious)
		local n = if takePrevious then buffer.readu32(b, c + 8) else 0
		buffer.writeu32(b, c, n)
		buffer.writeu32(b, c + 4, 0)
		buffer.writeu32(b, c + 8, 0)
		return 12
	end,
	Read = function(b, c)
		return buffer.readu32(b, c), 12
	end,
})
local def = Net.Define("ReviewReplyBuffer196", {
	Observe = Net.Call(t.U8, readback),
	Trio = Net.Call(t.U8, t.Struct({ a = t.U32, b = t.U32, c = t.U32 })),
})
Jest.it("keeps the previous complete struct reply visible in a later custom writer's destination", function()
	local sim = track.Loopback(def, { Mode = "Off" })
	local player = sim.Players[1]
	sim.Server.Observe.Handle(function(_, v)
		return v ~= 0
	end)
	sim.Server.Trio.Handle(function()
		return { a = 100, b = 200, c = 300 }
	end)
	local client = sim.As(player)
	local function call(member, arg)
		return sim.Await(function()
			return client[member].Try(arg)
		end)
	end
	Jest.expect(call("Observe", 0)).toEqual({ Ok = true, Value = 0 })
	Jest.expect(call("Trio", 1)).toEqual({ Ok = true, Value = { a = 100, b = 200, c = 300 } })
	Jest.expect(call("Observe", 1)).toEqual({ Ok = true, Value = 300 })
end)
