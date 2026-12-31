--!nonstrict
-- An encode can yield while another finishes. Only the owner of the suspended line can
-- release it, even after an error or a Heartbeat.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
local action
local function wrap(v)
	local f = action
	action = nil
	if f then
		f()
	end
	return v
end
local entry = t.Struct({ tag = t.Wrap(t.U8, wrap, function(v)
	return v
end), x = t.U8 })
local map = t.Map(t.U8, entry, 64)
local bundle = Net.Define("ValueFollow191b", {
	A = Net.Value(map, { Delta = true, OnInvalid = "Error" }),
	B = Net.Value(map, { Delta = true, OnInvalid = "Error" }),
})
local function setup()
	local sim = track.Loopback(bundle, { Mode = "Off" })
	local orig = {}
	for i = 1, 16 do
		orig[i] = { tag = i, x = i }
	end
	for _, name in { "A", "B" } do
		sim.Server[name].Set(table.clone(orig))
	end
	sim.Step(3)
	return sim, orig
end
local function suspended(face, orig)
	local outer = table.clone(orig)
	outer[2], outer[6] = { tag = 90, x = 90 }, { tag = 60, x = 60 }
	action = function()
		coroutine.yield("held")
	end
	local co = coroutine.create(function()
		face.Set(outer)
	end)
	local ok, v = coroutine.resume(co)
	expect({ ok, v }).toEqual({ true, "held" })
	return co
end
Jest.afterEach(function()
	action = nil
	track.Cleanup()
end)

it("protects a suspended line after an earlier encode of a different line returns out of order", function()
	local sim, orig = setup()
	local a = suspended(sim.Server.A, orig)
	local b = suspended(sim.Server.B, orig)
	local first, why = coroutine.resume(a)
	expect({ first, tostring(why) }).toEqual({ true, "nil" })
	sim.Server.B.Patch({ [1] = { tag = 33, x = 33 } })
	local ok, err = coroutine.resume(b)
	sim.Step(3)
	local v = sim.As(sim.Players[1]).B.Get()
	expect({ ok, if ok then "" else tostring(err), v[1].tag, v[2].tag, v[6].tag }).toEqual({ true, "", 1, 90, 60 })
end)

it("releases the line after a converter suspends, crosses a Heartbeat and is closed", function()
	local sim, orig = setup()
	local co = suspended(sim.Server.A, orig)
	H.Frames(sim, 1)
	coroutine.close(co)
	local delta = require(RS.Packages.Signet.Codec.Delta)
	local original = delta.Image
	local flags = {}
	delta.Image = function(plan, value, s, prev, own, ...)
		if prev ~= nil then
			table.insert(flags, own == true)
		end
		return original(plan, value, s, prev, own, ...)
	end
	local ok, err = pcall(sim.Server.A.Patch, { [1] = { tag = 33, x = 33 } })
	delta.Image = original
	expect({ ok, tostring(err), flags }).toEqual({ true, "nil", { true } })
end)

it("restores normal ownership after a nested same-line error and a successful outer Set", function()
	local sim, orig = setup()
	local a = sim.Server.A
	local bad = false
	action = function()
		bad = not pcall(a.Patch, { [5] = { tag = "no", x = 5 } })
		sim.Server.B.Patch({ [3] = { tag = 30, x = 3 } })
	end
	local outer = table.clone(orig)
	outer[2] = { tag = 22, x = 2 }
	a.Set(outer)
	local delta = require(RS.Packages.Signet.Codec.Delta)
	local original = delta.Image
	local owned
	delta.Image = function(plan, value, s, prev, own, ...)
		owned = own
		return original(plan, value, s, prev, own, ...)
	end
	local ok, why = pcall(a.Patch, { [1] = { tag = 11, x = 1 } })
	delta.Image = original
	sim.Step(3)
	local client = sim.As(sim.Players[1])
	expect({ bad, ok, tostring(why), owned, client.A.Get()[2].tag, client.B.Get()[3].tag }).toEqual({
		true,
		true,
		"nil",
		true,
		22,
		30,
	})
end)
