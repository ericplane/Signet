--!nonstrict
-- Uses Zap's generated events and automatic Heartbeat flush. Separate schemas keep
-- ManyEvents within the native module limit and out of the core events' decode chain.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local CHUNK = 40 -- crowd states per unreliable fire

local MANY_PARTS = 2
local PER_PART = 50

local WORK_NOTE = "S11's events are files of their own, so this scenario's file holds S9-S10 only and its server module "
	.. "compiles natively; with S11 in it, that module is over the native code ceiling of one module and runs interpreted. "
	.. "The ids, decode branches and bytes are the same either way"

-- Each generated S11 module holds 50 events. Event indices start at one.
local function many(ctx, side: string, count: number, suffix: string)
	local modules = {}
	for part = 1, MANY_PARTS do
		if (part - 1) * PER_PART < count then
			modules[part] = require(ctx.Generated.Zap["Many" .. part][side])
		end
	end
	local events = table.create(count)
	for i = 1, count do
		events[i] = modules[math.ceil(i / PER_PART)][string.format("Event%03d%s", i, suffix)]
	end
	return events
end

return {
	Name = "Zap",
	Version = "0.6.29",
	Kind = "IDL",
	Source = "https://github.com/red-blox/zap",
	Remotes = "ReplicatedStorage.ZAP.BENCH_ZAP_RELIABLE / _UNRELIABLE_*, BENCH_ZAP_WORK_* for S9-S10, BENCH_ZAP_MANY1_* and BENCH_ZAP_MANY2_* for S11 and BENCH_ZAP_STATE_* for S12 (generated server modules, at require)",
	CreatesAtRequire = true,
	Notes = "rot = vector (f32: Zap 0.6 has no f16); the boolean list as boolean[8] groups; strings string.utf8 (checked on read; write_checks off); no rate limits (Zap #219).",
	ScenarioNotes = {
		Booleans = "the list goes in groups of eight booleans, which a Zap boolean[8] packs into a byte, and the adapter regroups it on both sides, as Packet's does; a plain list would take a byte per boolean",
		ManyEvents = "S9-S10 are a second Zap file and S11's 100 events two more of 50, each with its own remotes (so S9-S11 add no branches to the S1-S8 decode, and each generated module fits the native code ceiling of one module); a game with one file would share the S1-S8 remotes",
		LargePayload = WORK_NOTE,
		InstanceRefs = WORK_NOTE,
	},

	Server = function(ctx)
		local groups = {}
		local net = require(ctx.Generated.Zap.Server)
		local work = require(ctx.Generated.Zap.Work.Server)
		local state = require(ctx.Generated.Zap.State.Server)
		local down = many(ctx, "Server", ctx.Config.ManyEvents, "Down")
		local up = many(ctx, "Server", ctx.Config.ManyEvents, "Up")
		return {
			SendEntities = function(list)
				net.Entities.FireAll(list)
			end,
			SendBools = function(list)
				net.Bools.FireAll(Kit.FillGroups8(list, groups))
			end,
			SendMixed = function(value)
				net.MixedDown.FireAll(value)
			end,
			OnSmall = function(cb)
				net.Small.SetCallback(cb)
			end,
			OnMixed = function(cb)
				net.MixedUp.SetCallback(cb)
			end,
			HandleEcho = function(handler)
				net.Echo.SetCallback(handler)
			end,
			SendInventory = function(value)
				work.Inventory.FireAll(value)
			end,
			OnUpload = function(cb)
				work.Upload.SetCallback(cb)
			end,
			SendTargets = function(list)
				work.Targets.FireAll(list)
			end,
			OnHit = function(cb)
				work.Hit.SetCallback(cb)
			end,
			SendMany = function(index, a, b)
				down[index].FireAll(a, b)
			end,
			OnMany = function(cb)
				for index, event in up do
					event.SetCallback(function(player, a, b)
						cb(player, index, a, b)
					end)
				end
			end,
			SendCrowd = function(list)
				local n = #list
				for first = 1, n, CHUNK do
					state.Crowd.FireAll(table.move(list, first, math.min(n, first + CHUNK - 1), 1, {}))
				end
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
		local net = require(ctx.Generated.Zap.Client)
		local boolCount = ctx.Config.BoolCount
		local work = require(ctx.Generated.Zap.Work.Client)
		local state = require(ctx.Generated.Zap.State.Client)
		local down = many(ctx, "Client", ctx.Config.ManyEvents, "Down")
		local up = many(ctx, "Client", ctx.Config.ManyEvents, "Up")
		return {
			OnEntities = function(cb)
				net.Entities.SetCallback(cb)
			end,
			OnBools = function(cb)
				net.Bools.SetCallback(function(groups)
					cb(Kit.FlattenGroups8(groups, boolCount))
				end)
			end,
			OnMixed = function(cb)
				net.MixedDown.SetCallback(cb)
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
				work.Inventory.SetCallback(cb)
			end,
			SendUpload = function(value)
				work.Upload.Fire(value)
			end,
			OnTargets = function(cb)
				work.Targets.SetCallback(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				work.Hit.Fire(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, event in down do
					event.SetCallback(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				up[index].Fire(a, b)
			end,
			OnCrowd = function(cb)
				state.Crowd.SetCallback(function(list)
					for _, s in list do
						cb(s)
					end
				end)
			end,
			OnRecords = function(cb)
				local function each(list)
					for _, rec in list do
						cb(rec.id, rec)
					end
				end
				state.Records.SetCallback(each)
				state.Snapshot.SetCallback(each)
			end,
		}
	end,
}
