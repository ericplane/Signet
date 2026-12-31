--!nonstrict
-- After a serial U8 encode, an Actor can first use other codecs in parallel with or
-- without a face.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local host = require(script.Parent.Parent.Parent.Helpers.TestHost)
local root = RS.Packages.Signet
local mainNet = require(root)
local it = if host.IsLune then Jest.it else Jest.it.skip
local function schema(net, kind)
	if kind == "Unknown" then
		return net.T.Unknown(96)
	elseif kind == "Compact" then
		return net.T.String(16, { Compact = true })
	end
	return net.T.Custom({
		Id = "ReviewActorU8",
		MinSize = 1,
		MaxSize = 1,
		Write = function(b, c, v)
			buffer.writeu8(b, c, v)
			return 1
		end,
		Read = function(b, c)
			return buffer.readu8(b, c), 1
		end,
	})
end

for _, buildFace in { false, true } do
	for _, kind in { "Unknown", "Custom", "Compact" } do
		local value: any = if kind == "Compact" then "Iron Sword" else 17
		for _, operation in { "Encode", "Decode" } do
			it(
				"uses standalone "
					.. operation
					.. " for a first "
					.. kind
					.. " in parallel after serial U8 (U8-only face "
					.. tostring(buildFace)
					.. ")",
				function()
					local expected = mainNet.Encode(schema(mainNet, kind), value)
					host.Raw.SetActor(true)
					local fresh, loaded = host.Raw.NewRequireScope()
					local net = fresh(root)
					local plan = schema(net, kind)
					net.Encode(net.T.U8, 1)
					if buildFace then
						local def = net.Define("ReviewU8Actor196", { E = net.ToClient(net.T.U8) })
						local face = def.Server
						Jest.expect({ face.E ~= nil, loaded(root.Codec.Generic) }).toEqual({ true, true })
					end
					host.Raw.SetParallel(true)
					local ok, result = pcall(function()
						if operation == "Encode" then
							return buffer.tostring(net.Encode(plan, value)) == buffer.tostring(expected)
						end
						local decoded = net.Decode(plan, expected)
						return if decoded.Ok then decoded.Value == value else decoded.Error
					end)
					host.Raw.SetParallel(false)
					host.Raw.SetActor(false)
					if not ok then
						error(result, 0)
					end
					Jest.expect(result).toBe(true)
				end
			)
		end
	end
end

it("names a class and an enum first in parallel, and compiles them there", function()
	host.Raw.SetActor(true)
	local net = host.Raw.NewRequireScope()(root)
	net.Encode(net.T.U8, 1)
	host.Raw.SetParallel(true)
	local ok, result = pcall(function()
		local t = net.T
		local item = net.Decode(t.EnumItem.KeyCode, net.Encode(t.EnumItem.KeyCode, Enum.KeyCode.A))
		return { item.Value == Enum.KeyCode.A, t.Instance.BasePart == t.Instance.BasePart }
	end)
	host.Raw.SetParallel(false)
	host.Raw.SetActor(false)
	Jest.expect({ ok, result }).toEqual({ true, { true, true } })
end)
