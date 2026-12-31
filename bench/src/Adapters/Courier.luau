--!nonstrict
-- Courier binds one schema per runtime, so the workloads share the generated schema.
-- Each side requires its own generated module. Its Heartbeat flush batches outgoing
-- messages for each recipient.

local RAISED_FRAME_BYTES = 1048576
-- The 960-byte limit leaves the same 40 bytes of headroom as Signet's datagrams.
local RAISED_UNRELIABLE_BYTES = 960

local function many(net, count: number, suffix: string)
	local events = table.create(count)
	for i = 1, count do
		events[i] = net[string.format("Event%03d%s", i, suffix)]
	end
	return events
end

-- Set capacities before the generated module binds its schema. The runtime reads
-- MaxFrameBytes on each frame and UnreliableCapacity when it makes a player's streams.
local function load(ctx)
	local runtime = require(ctx.Vendor.Courier.Courier)
	if ctx.IsServer and ctx.Relax then
		runtime.Config.MaxFrameBytes = RAISED_FRAME_BYTES
		runtime.Config.UnreliableCapacity = RAISED_UNRELIABLE_BYTES
	end
	return require(if ctx.IsServer then ctx.Generated.Courier.Server else ctx.Generated.Courier.Client)
end

local TEXT_NOTE = "Packed texts: name and title as ascii, seven bits a character"

return {
	Name = "Courier",
	Version = "0.3.2",
	Kind = "IDL",
	Source = "https://github.com/XoifaiI/Courier",
	Remotes = "ReplicatedStorage.Bench.Vendor.Courier.Courier.Remotes.Reliable / .Unreliable (the runtime, when the generated module binds: server at require)",
	CreatesAtRequire = true,
	Notes = "rot = vector(-3.1416..3.1416, 0.0001) (16-bit fixed point per axis); bit-packed; floats @finite, strings @utf8, user name and title ascii (checked on Fire and on the server's read); handlers @sync (on the reader's thread); the S12 crowd one @batch send (FireAllBatch); validates every client value while reading; no rate limits (middleware the game writes); MaxFrameBytes 64 KB shipped, 1 MiB with RelaxLimits, UnreliableCapacity 900 B and 960.",
	ScenarioNotes = { MixedStrings = TEXT_NOTE, MixedBroadcast60 = TEXT_NOTE },

	Server = function(ctx)
		local net = load(ctx)
		local down = many(net, ctx.Config.ManyEvents, "Down")
		local up = many(net, ctx.Config.ManyEvents, "Up")
		-- FireAllBatch reads every column before returning, so the next call can reuse
		-- them.
		local ids, seqs, positions, yaws = {}, {}, {}, {}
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
				local count = #list
				for i = 1, count do
					local s = list[i]
					ids[i], seqs[i], positions[i], yaws[i] = s.id, s.seq, s.pos, s.yaw
				end
				net.Crowd.FireAllBatch(count, ids, seqs, positions, yaws)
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
		local net = load(ctx)
		local down = many(net, ctx.Config.ManyEvents, "Down")
		local up = many(net, ctx.Config.ManyEvents, "Up")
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
			-- Wait returns whether the call succeeded, then the reply.
			Echo = function(n)
				return net.Echo.Invoke(n):Wait()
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
				net.Crowd.On(function(id, seq, pos, yaw)
					cb({ id = id, seq = seq, pos = pos, yaw = yaw })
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
