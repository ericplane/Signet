--!nonstrict
-- The bench uses imezx's Warp 1.0.14 from the archived 1.0 series. The server validates
-- dynamically decoded arguments.

local Validate = require(script.Parent.Parent.Shared.Validate)
local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local HAND_NOTE = "server listener hand-validates (Shared/Validate), which counts in the server CPU"

local NAMES = {
	"BenchEntities",
	"BenchBools",
	"BenchMixedDown",
	"BenchMixedUp",
	"BenchSmall",
	"BenchEcho",
	"BenchInventory",
	"BenchUpload",
	"BenchTargets",
	"BenchHit",
}

local function manyNames(count: number): { string }
	local names = table.create(count)
	for i = 1, count do
		names[i] = Payloads.ManyName(i)
	end
	return names
end

return {
	Name = "Warp10",
	Version = "1.0.14",
	Kind = "Dynamic",
	Source = "https://github.com/imezx/Warp (1.0.x, archived)",
	Remotes = "Vendor.Warp10._Index.imezx_warp@1.0.14.warp.* (inside the module, at require)",
	CreatesAtRequire = true,
	Notes = "Archived 1.0 line; dynamic types; rate limit raised to 1e6/s with RelaxLimits; server listeners "
		.. "hand-validate (Shared/Validate).",
	ScenarioNotes = {
		SmallEvents = HAND_NOTE,
		SmallEventsStress = HAND_NOTE,
		MixedStrings = HAND_NOTE,
		RpcRoundTrip = HAND_NOTE,
		Burst = HAND_NOTE,
		LargePayload = "dynamic format (keys and type tags per value); the library's buffer writer copies the whole buffer on every write, so packing time grows with the square of the payload size",
		ManyEvents = "the client polls every 0.04 s for each event's replicated id at setup, so client setup grows with the event count",
	},

	Server = function(ctx)
		local Warp = require(ctx.Vendor.Warp10.Warp)
		local many = manyNames(ctx.Config.ManyEvents)
		local function event(name)
			-- Warp freezes its configuration, so each event needs a fresh table.
			local conf = if ctx.Relax then { rateLimit = { maxEntrance = 1000000, interval = 1 } } else nil
			return Warp.Server(name, conf)
		end
		local ev = {}
		for _, name in NAMES do
			ev[name] = event(name)
		end
		local manyEv = table.create(#many)
		for i, name in many do
			manyEv[i] = event(name)
		end
		local crowd, records = event("BenchCrowd"), event("BenchRecords")
		-- Warp clears _buffer at creation. Without a replacement, Destroy raises before
		-- it can drop the queue.
		local function destroy(e)
			e._buffer = { remove = function() end }
			e:Destroy()
		end
		return {
			DropQueued = function()
				-- Each Destroy releases the newest identifier, so destroy events in
				-- reverse order.
				for _, e in { records, crowd } do
					pcall(destroy, e)
				end
				for i = #manyEv, 1, -1 do
					pcall(destroy, manyEv[i])
				end
				for i = #NAMES, 1, -1 do
					pcall(destroy, ev[NAMES[i]])
				end
			end,
			SendEntities = function(list)
				ev.BenchEntities:Fires(true, list)
			end,
			SendBools = function(list)
				ev.BenchBools:Fires(true, list)
			end,
			SendMixed = function(value)
				ev.BenchMixedDown:Fires(true, value)
			end,
			OnSmall = function(cb)
				ev.BenchSmall:Connect(function(player, code, value)
					if Validate.Small(code, value) then
						cb(player, code, value)
					end
				end)
			end,
			OnMixed = function(cb)
				ev.BenchMixedUp:Connect(function(player, value)
					if Validate.Mixed(value) then
						cb(player, value)
					end
				end)
			end,
			HandleEcho = function(handler)
				ev.BenchEcho:Connect(function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end)
			end,
			SendInventory = function(value)
				ev.BenchInventory:Fires(true, value)
			end,
			OnUpload = function(cb)
				ev.BenchUpload:Connect(function(player, value)
					if Validate.Upload(value) then
						cb(player, value)
					end
				end)
			end,
			SendTargets = function(list)
				ev.BenchTargets:Fires(true, list)
			end,
			OnHit = function(cb)
				ev.BenchHit:Connect(function(player, target, pos, normal, weapon)
					if Validate.Hit(target, pos, normal, weapon) then
						cb(player, target, pos, normal, weapon)
					end
				end)
			end,
			SendMany = function(index, a, b)
				manyEv[index]:Fires(true, a, b)
			end,
			OnMany = function(cb)
				for index, e in manyEv do
					e:Connect(function(player, a, b)
						if Validate.Many(a, b) then
							cb(player, index, a, b)
						end
					end)
				end
			end,
			SendCrowd = function(list)
				for i = 1, #list do
					local s = list[i]
					crowd:Fires(false, s.id, s.seq, s.pos, s.yaw)
				end
			end,
			SendRecords = function(changes)
				records:Fires(true, changes)
			end,
			JoinRecords = function(player, all)
				records:Fire(true, player, all)
			end,
		}
	end,

	Client = function(ctx)
		local Warp = require(ctx.Vendor.Warp10.Warp)
		local many = manyNames(ctx.Config.ManyEvents)
		local ev = {}
		for _, name in NAMES do
			ev[name] = Warp.Client(name)
		end
		local manyEv = table.create(#many)
		for i, name in many do
			manyEv[i] = Warp.Client(name)
		end
		local crowd, records = Warp.Client("BenchCrowd"), Warp.Client("BenchRecords")
		return {
			OnEntities = function(cb)
				ev.BenchEntities:Connect(cb)
			end,
			OnBools = function(cb)
				ev.BenchBools:Connect(cb)
			end,
			OnMixed = function(cb)
				ev.BenchMixedDown:Connect(cb)
			end,
			SendSmall = function(code, value)
				ev.BenchSmall:Fire(true, code, value)
			end,
			SendMixed = function(value)
				ev.BenchMixedUp:Fire(true, value)
			end,
			Echo = function(n)
				local ok, reply = pcall(ev.BenchEcho.Invoke, ev.BenchEcho, 10, n)
				return ok and reply ~= nil, reply
			end,
			OnInventory = function(cb)
				ev.BenchInventory:Connect(cb)
			end,
			SendUpload = function(value)
				ev.BenchUpload:Fire(true, value)
			end,
			OnTargets = function(cb)
				ev.BenchTargets:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				ev.BenchHit:Fire(true, target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, e in manyEv do
					e:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				manyEv[index]:Fire(true, a, b)
			end,
			OnCrowd = function(cb)
				crowd:Connect(Kit.StateOf(cb))
			end,
			OnRecords = function(cb)
				records:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
