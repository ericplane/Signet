--!nonstrict
-- Uses NetRay Compile's generated codecs with basic validation and table decoding. The
-- generated runtime flushes on Heartbeat.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local ROT_NOTE = "rot is vector<f16>, 6 bytes an entity fewer than f32"

local MANY_PARTS = 2
local PER_PART = 50

-- Each generated S11 module holds 50 events. Event indices start at one.
local function many(ctx, side: string, count: number, suffix: string)
	local modules = {}
	for part = 1, MANY_PARTS do
		if (part - 1) * PER_PART < count then
			modules[part] = require(ctx.Generated.NetRayCompile["Many" .. part][side])
		end
	end
	local events = table.create(count)
	for i = 1, count do
		events[i] = modules[math.ceil(i / PER_PART)][string.format("Event%03d%s", i, suffix)]
	end
	return events
end

return {
	Name = "NetRayCompile",
	Version = "0.2.1",
	Kind = "IDL",
	Source = "https://github.com/AstaWasTaken/NetRay-Compile",
	Remotes = "ReplicatedStorage.BENCH_NETRAY_RELIABLE / _UNRELIABLE / _FUNCTION, BENCH_NETRAY_REFS_* for S10 and BENCH_NETRAY_MANY1_* and BENCH_NETRAY_MANY2_* for S11, BENCH_NETRAY_STATE_* for S12 (generated server modules, at require)",
	CreatesAtRequire = true,
	Notes = "rot = vector<f16>; RPC over a RemoteFunction; Validate = Basic.",
	ScenarioNotes = {
		InstanceRefs = "Instances only as top-level passthrough arguments (an Instance in a struct or array does not compile): the target list's Instances ride as one argument next to the encoded fields, in a schema of its own (own remotes)",
		ManyEvents = "the 100 events are two schemas of their own (Event001-050, Event051-100), with their own remotes, so each generated module fits the native code ceiling of one module",
		EntitiesMoving20 = ROT_NOTE,
		EntitiesMoving60 = ROT_NOTE,
		EntitiesStatic = ROT_NOTE,
	},

	Server = function(ctx)
		local net = require(ctx.Generated.NetRayCompile.Server)
		local refs = require(ctx.Generated.NetRayCompile.Refs.Server)
		local sync = require(ctx.Generated.NetRayCompile.State.Server)
		local down = many(ctx, "Server", ctx.Config.ManyEvents, "Down")
		local up = many(ctx, "Server", ctx.Config.ManyEvents, "Up")
		return {
			SendEntities = function(list)
				net.Entities.FireAll(list)
			end,
			SendBools = function(list)
				net.Bools.FireAll(list)
			end,
			SendMixed = function(value)
				net.MixedDown.FireAll(value)
			end,
			OnSmall = function(cb)
				net.Small.On(cb)
			end,
			OnMixed = function(cb)
				net.MixedUp.On(cb)
			end,
			HandleEcho = function(handler)
				net.Echo.On(handler)
			end,
			SendInventory = function(value)
				net.Inventory.FireAll(value)
			end,
			OnUpload = function(cb)
				net.Upload.On(cb)
			end,
			SendTargets = function(list)
				local n = #list
				local targets = table.create(n)
				local states = table.create(n)
				for i = 1, n do
					local entry = list[i]
					targets[i] = entry.target
					states[i] = { hp = entry.hp, pos = entry.pos }
				end
				refs.Targets.FireAll(targets, states)
			end,
			OnHit = function(cb)
				refs.Hit.On(cb)
			end,
			SendMany = function(index, a, b)
				down[index].FireAll(a, b)
			end,
			OnMany = function(cb)
				for index, event in up do
					event.On(function(player, a, b)
						cb(player, index, a, b)
					end)
				end
			end,
			-- The runtime packs unreliable messages into bounded sends, so each entity
			-- gets its own FireAll.
			SendCrowd = function(list)
				local crowd = sync.Crowd
				for i = 1, #list do
					crowd.FireAll(list[i])
				end
			end,
			SendRecords = function(changes)
				sync.Records.FireAll(changes)
			end,
			-- Sharing the event preserves the order of the join snapshot and subsequent
			-- changes.
			JoinRecords = function(player, all)
				sync.Records.Fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local net = require(ctx.Generated.NetRayCompile.Client)
		local refs = require(ctx.Generated.NetRayCompile.Refs.Client)
		local sync = require(ctx.Generated.NetRayCompile.State.Client)
		local down = many(ctx, "Client", ctx.Config.ManyEvents, "Down")
		local up = many(ctx, "Client", ctx.Config.ManyEvents, "Up")
		return {
			OnEntities = function(cb)
				net.Entities.On(cb)
			end,
			OnBools = function(cb)
				net.Bools.On(cb)
			end,
			OnMixed = function(cb)
				net.MixedDown.On(cb)
			end,
			SendSmall = function(code, value)
				net.Small.Fire(code, value)
			end,
			SendMixed = function(value)
				net.MixedUp.Fire(value)
			end,
			Echo = function(n)
				local ok, reply = pcall(net.Echo.Call, n)
				return ok, reply
			end,
			OnInventory = function(cb)
				net.Inventory.On(cb)
			end,
			SendUpload = function(value)
				net.Upload.Fire(value)
			end,
			OnTargets = function(cb)
				refs.Targets.On(function(targets, states)
					local n = #states
					local list = table.create(n)
					for i = 1, n do
						local state = states[i]
						list[i] = { target = targets[i], hp = state.hp, pos = state.pos }
					end
					cb(list)
				end)
			end,
			SendHit = function(target, pos, normal, weapon)
				refs.Hit.Fire(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, event in down do
					event.On(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				up[index].Fire(a, b)
			end,
			OnCrowd = function(cb)
				sync.Crowd.On(cb)
			end,
			OnRecords = function(cb)
				sync.Records.On(Kit.EachRecord(cb))
			end,
		}
	end,
}
