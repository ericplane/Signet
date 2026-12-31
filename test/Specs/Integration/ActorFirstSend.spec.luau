--!nonstrict
-- Building a face in serial prepares the Actor for its first parallel send, even when
-- the face uses only U8.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local host = require(script.Parent.Parent.Parent.Helpers.TestHost)
local root = RS.Packages.Signet
local it, expect = if host.IsLune then Jest.it else Jest.it.skip, Jest.expect

local function withActor(f)
	host.Raw.SetActor(true)
	local fresh, ran = host.Raw.NewRequireScope()
	local net = fresh(root)
	local ok, why = pcall(f, net, fresh, ran)
	host.Raw.SetParallel(false)
	pcall(net.Stop)
	host.Raw.SetActor(false)
	host.Raw.SetRealm("Server")
	if not ok then
		error(why, 0)
	end
end

it("loads Codec/Generic when a serial Actor builds a face holding only U8", function()
	withActor(function(net, _, ran)
		local def = net.Define("ActorNoGeneric191b", { E = net.ToClient(net.T.U8) })
		local face = def.Server
		expect({ ran(root.Codec.Generic), face.E ~= nil }).toEqual({ true, true })
	end)
end)

for _, case in { { "Server", "Unknown" }, { "Server", "Custom" }, { "Client", "Unknown" }, { "Client", "Custom" } } do
	local side, kind = case[1], case[2]
	it("accepts the " .. side .. " Actor's first " .. kind .. " send in the Lune parallel phase", function()
		if side == "Client" then
			host.Raw.SetRealm("Client", host.AddPlayer({ UserId = 117 }))
		end
		withActor(function(net, fresh, ran)
			local writes = 0
			local t = net.T
			local schema = if kind == "Unknown"
				then t.Unknown(100)
				else t.Custom({
					Id = "ActorTestCustom191b",
					MinSize = 1,
					MaxSize = 1,
					Write = function(b, c, v)
						writes += 1
						buffer.writeu8(b, c, v)
						return 1
					end,
					Read = function(b, c)
						return buffer.readu8(b, c), 1
					end,
				})
			local event = if side == "Server"
				then net.ToClient({ v = schema })
				else net.ToServer({ v = schema }, { AllowUnknown = true, AllowCustom = true })
			local def = net.Define("ActorFirst191b" .. kind, { E = event })
			local face = def[side]
			local outbox = fresh(root.Features.ActorOutbox)
			local scheduled = 0
			outbox.Schedule = function()
				scheduled += 1
			end
			writes = 0
			local before = ran(root.Codec.Generic)
			host.Raw.SetParallel(true)
			local send = if side == "Server" then face.E.FireAll else face.E.Fire
			local ok, err = pcall(send, { v = if kind == "Unknown" then { hello = "world" } else 42 })
			host.Raw.SetParallel(false)
			expect({ before, ok, tostring(err), scheduled, writes }).toEqual({
				true,
				true,
				"nil",
				1,
				if kind == "Custom" then 1 else 0,
			})
		end)
	end)
end
