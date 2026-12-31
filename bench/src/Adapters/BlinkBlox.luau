--!nonstrict
-- Bench adapter for BlinkBlox's generated events. ManyEvents has its own schema to
-- leave native code space for the other scenarios.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local SPLIT_NOTE = "S11's events are a schema of their own, so the decode reaches this scenario's events without the "
	.. "4 range compares over S11's events that one schema would add on either side; the ids and bytes are the same either way"
local TEXT_NOTE = "Packed texts: name and title as alphabet, six bits a character; " .. SPLIT_NOTE

local function many(net, count: number, suffix: string)
	local events = table.create(count)
	for i = 1, count do
		events[i] = net[string.format("Event%03d%s", i, suffix)]
	end
	return events
end

return {
	Name = "BlinkBlox",
	Version = "1.9.2",
	Kind = "IDL",
	Source = "https://github.com/XopoIII/BlinkBlox",
	Remotes = "ReplicatedStorage.Bench_BlinkBlox.BENCH_BLINKBLOX_BLINK_*_REMOTE, Bench_BlinkBloxMany.* (S11) and "
		.. "Bench_BlinkBloxState.* (S12) (generated server modules, at require)",
	CreatesAtRequire = true,
	Notes = "rot = vector<f16>; user name and title alphabet; per-player inbound byte budget, bounded parse (compiled with raised limits); only the server module is native.",
	ScenarioNotes = {
		StateCrowd = "a state set with a Newest field, yaw a 16-bit fixed point",
		StateKeyed = "reliable events for changes and a snapshot on rejoin",
		ManyEvents = "the 100 events are a schema of their own, with its own remotes, so each generated module stays well inside the native code ceiling of one module",
		EntitiesMoving20 = SPLIT_NOTE,
		EntitiesMoving60 = SPLIT_NOTE,
		EntitiesStatic = SPLIT_NOTE,
		SmallEvents = SPLIT_NOTE,
		SmallEventsStress = SPLIT_NOTE,
		Booleans = SPLIT_NOTE,
		MixedStrings = TEXT_NOTE,
		RpcRoundTrip = SPLIT_NOTE,
		Burst = SPLIT_NOTE,
		MixedBroadcast60 = TEXT_NOTE,
		LargePayload = SPLIT_NOTE,
		InstanceRefs = SPLIT_NOTE,
	},

	Server = function(ctx)
		local net = require(ctx.Generated.BlinkBlox.Server)
		local manyNet = require(ctx.Generated.BlinkBlox.Many.Server)
		local state = require(ctx.Generated.BlinkBlox.State.Server)
		local down = many(manyNet, ctx.Config.ManyEvents, "Down")
		local up = many(manyNet, ctx.Config.ManyEvents, "Up")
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
				net.Targets.FireAll(list)
			end,
			OnHit = function(cb)
				net.Hit.On(cb)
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
			SendCrowd = function(list)
				local crowd = state.Crowd
				for _, s in list do
					local value = { state = { seq = s.seq, pos = s.pos, yaw = s.yaw } }
					if crowd.Get(s.id) then
						crowd.Update(s.id, value)
					else
						crowd.Add(s.id, value)
					end
				end
			end,
			EndCrowd = function()
				state.Crowd.Clear()
			end,
			SendRecords = function(changes)
				state.Records.FireAll(changes)
			end,
			JoinRecords = function(player, all)
				state.Snapshot.Fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local net = require(ctx.Generated.BlinkBlox.Client)
		local manyNet = require(ctx.Generated.BlinkBlox.Many.Client)
		local state = require(ctx.Generated.BlinkBlox.State.Client)
		local down = many(manyNet, ctx.Config.ManyEvents, "Down")
		local up = many(manyNet, ctx.Config.ManyEvents, "Up")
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
				local ok, reply = pcall(net.Echo.Invoke, n)
				return ok, reply
			end,
			OnInventory = function(cb)
				net.Inventory.On(cb)
			end,
			SendUpload = function(value)
				net.Upload.Fire(value)
			end,
			OnTargets = function(cb)
				net.Targets.On(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				net.Hit.Fire(target, pos, normal, weapon)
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
				local function changed(id, rec)
					local s = rec.state
					cb({ id = id, seq = s.seq, pos = s.pos, yaw = s.yaw })
				end
				state.Crowd.OnAdded(changed)
				state.Crowd.OnChanged(changed)
			end,
			OnRecords = function(cb)
				local each = Kit.EachRecord(cb)
				state.Records.On(each)
				state.Snapshot.On(each)
			end,
		}
	end,
}
