--!nonstrict
-- Bench adapter for Blink's generated events. Splitting ManyEvents across two schemas
-- keeps each generated module within the native code limit.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local CHUNK = 40 -- crowd states per unreliable fire

local MANY_PARTS = 2
local PER_PART = 50

-- Each generated S11 module holds 50 events. Event indices start at one.
local function many(ctx, side: string, count: number, suffix: string)
	local modules = {}
	for part = 1, MANY_PARTS do
		if (part - 1) * PER_PART < count then
			modules[part] = require(ctx.Generated.Blink["Many" .. part][side])
		end
	end
	local events = table.create(count)
	for i = 1, count do
		events[i] = modules[math.ceil(i / PER_PART)][string.format("Event%03d%s", i, suffix)]
	end
	return events
end

return {
	Name = "Blink",
	Version = "0.18.9",
	Kind = "IDL",
	Source = "https://github.com/1Axen/blink",
	Remotes = "ReplicatedStorage.BENCH_BLINK_RELIABLE_REMOTE / _UNRELIABLE_REMOTE, BENCH_MANY1_BLINK_* and BENCH_MANY2_BLINK_* for S11 (generated server modules, at require)",
	CreatesAtRequire = true,
	Notes = "rot = vector<f16>; the boolean list as sets of 8 flags; no server-side rate limits (out of scope per Blink #45).",
	ScenarioNotes = {
		Booleans = "the list goes in groups of eight booleans, which a Blink set packs into a byte, and the adapter regroups it on both sides, as Packet's does; a plain list would take a byte per boolean",
		ManyEvents = "the 100 events are two schemas of 50, each with its own remotes, so each generated module fits the native code ceiling of one module (with the other scenarios in one schema the server module is over it and runs interpreted)",
		StateKeyed = "S11's events are schemas of their own, so the client's decode reaches the change list and the joiner's table (reliable events 10 and 11) without passing the 100 branches that S11 would add before them in one schema; the bytes are the same either way",
	},

	Server = function(ctx)
		local groups = {}
		local net = require(ctx.Generated.Blink.Server)
		local down = many(ctx, "Server", ctx.Config.ManyEvents, "Down")
		local up = many(ctx, "Server", ctx.Config.ManyEvents, "Up")
		return {
			SendEntities = function(list)
				net.Entities.FireAll(list)
			end,
			SendBools = function(list)
				net.Bools.FireAll(Kit.FillFlags8(list, groups))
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
				local n = #list
				for first = 1, n, CHUNK do
					net.Crowd.FireAll(table.move(list, first, math.min(n, first + CHUNK - 1), 1, {}))
				end
			end,
			SendRecords = function(changes)
				net.Records.FireAll(changes)
			end,
			JoinRecords = function(player, all)
				net.Snapshot.Fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local net = require(ctx.Generated.Blink.Client)
		local boolCount = ctx.Config.BoolCount
		local down = many(ctx, "Client", ctx.Config.ManyEvents, "Down")
		local up = many(ctx, "Client", ctx.Config.ManyEvents, "Up")
		return {
			OnEntities = function(cb)
				net.Entities.On(cb)
			end,
			OnBools = function(cb)
				net.Bools.On(function(groups)
					cb(Kit.FlattenFlags8(groups, boolCount))
				end)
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
				net.Crowd.On(function(list)
					for _, state in list do
						cb(state)
					end
				end)
			end,
			OnRecords = function(cb)
				local function each(list)
					for _, rec in list do
						cb(rec.id, rec)
					end
				end
				net.Records.On(each)
				net.Snapshot.On(each)
			end,
		}
	end,
}
