--!nonstrict
-- Remo 1.5.3 (littensy). Each receiving remote validates its arguments. Async remotes
-- return evaera Promises.

local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local function define(Remo, V, manyCount: number)
	local function check(fn)
		return function(...)
			return fn(...), "invalid"
		end
	end
	local anyTable = function(v)
		return type(v) == "table", "expected table"
	end
	local u8 = function(v)
		return type(v) == "number" and v == v and v >= 0 and v <= 255 and v % 1 == 0, "expected u8"
	end
	local u16 = function(v)
		return type(v) == "number" and v == v and v >= 0 and v <= 65535 and v % 1 == 0, "expected u16"
	end
	local num = function(v)
		return type(v) == "number" and v == v, "expected number"
	end
	local instance = function(v)
		return typeof(v) == "Instance", "expected Instance"
	end
	local vector = function(v)
		if typeof(v) ~= "Vector3" then
			return false, "expected Vector3"
		end
		local x, y, z = v.X, v.Y, v.Z
		return x == x
			and y == y
			and z == z
			and math.abs(x) ~= math.huge
			and math.abs(y) ~= math.huge
			and math.abs(z) ~= math.huge,
			"expected finite Vector3"
	end
	local builders = {
		entities = Remo.remote(anyTable),
		bools = Remo.remote(anyTable),
		mixedDown = Remo.remote(anyTable),
		mixedUp = Remo.remote(check(V.Mixed)),
		small = Remo.remote(u8, num),
		echo = Remo.remote(check(V.Echo)).returns(num),
		inventory = Remo.remote(anyTable),
		upload = Remo.remote(check(V.Upload)),
		targets = Remo.remote(anyTable),
		hit = Remo.remote(instance, vector, vector, u8),
	}
	for i = 1, manyCount do
		builders[Payloads.ManyName(i)] = Remo.remote(u16, num)
	end
	builders.crowd = Remo.remote(u16, u16, vector, num).unreliable()
	builders.records = Remo.remote(anyTable)
	local remotes = Remo.createRemotes(builders)
	local many = table.create(manyCount)
	for i = 1, manyCount do
		many[i] = remotes[Payloads.ManyName(i)]
	end
	return remotes, many
end

return {
	Name = "Remo",
	Version = "1.5.3",
	Kind = "Wrapper",
	Source = "https://github.com/littensy/remo",
	Remotes = "Vendor.Remo._Index.littensy_remo@1.5.3.remo.container.* (createRemotes)",
	Notes = "Validators on receive; RPC = RemoteFunction wrapped in a Promise.",

	Server = function(ctx)
		local Remo = require(ctx.Vendor.Remo.Remo)
		local remotes, many = define(Remo, require(ctx.Bench.Shared.Validate), ctx.Config.ManyEvents)
		return {
			SendEntities = function(list)
				remotes.entities:fireAll(list)
			end,
			SendBools = function(list)
				remotes.bools:fireAll(list)
			end,
			SendMixed = function(value)
				remotes.mixedDown:fireAll(value)
			end,
			OnSmall = function(cb)
				remotes.small:connect(cb)
			end,
			OnMixed = function(cb)
				remotes.mixedUp:connect(cb)
			end,
			HandleEcho = function(handler)
				remotes.echo:onRequest(handler)
			end,
			SendInventory = function(value)
				remotes.inventory:fireAll(value)
			end,
			OnUpload = function(cb)
				remotes.upload:connect(cb)
			end,
			SendTargets = function(list)
				remotes.targets:fireAll(list)
			end,
			OnHit = function(cb)
				remotes.hit:connect(cb)
			end,
			SendMany = function(index, a, b)
				many[index]:fireAll(a, b)
			end,
			OnMany = function(cb)
				for index, remote in many do
					remote:connect(function(player, a, b)
						cb(player, index, a, b)
					end)
				end
			end,
			SendCrowd = function(list)
				local crowd = remotes.crowd
				for i = 1, #list do
					local s = list[i]
					crowd:fireAll(s.id, s.seq, s.pos, s.yaw)
				end
			end,
			SendRecords = function(changes)
				remotes.records:fireAll(changes)
			end,
			JoinRecords = function(player, all)
				remotes.records:fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local Remo = require(ctx.Vendor.Remo.Remo)
		local remotes, many = define(Remo, require(ctx.Bench.Shared.Validate), ctx.Config.ManyEvents)
		return {
			OnEntities = function(cb)
				remotes.entities:connect(cb)
			end,
			OnBools = function(cb)
				remotes.bools:connect(cb)
			end,
			OnMixed = function(cb)
				remotes.mixedDown:connect(cb)
			end,
			SendSmall = function(code, value)
				remotes.small:fire(code, value)
			end,
			SendMixed = function(value)
				remotes.mixedUp:fire(value)
			end,
			Echo = function(n)
				local ok, reply = remotes.echo:request(n):await()
				return ok, reply
			end,
			OnInventory = function(cb)
				remotes.inventory:connect(cb)
			end,
			SendUpload = function(value)
				remotes.upload:fire(value)
			end,
			OnTargets = function(cb)
				remotes.targets:connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				remotes.hit:fire(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, remote in many do
					remote:connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				many[index]:fire(a, b)
			end,
			OnCrowd = function(cb)
				remotes.crowd:connect(Kit.StateOf(cb))
			end,
			OnRecords = function(cb)
				remotes.records:connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
