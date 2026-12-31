--!nonstrict
-- Jolt hashes channel names and batches dynamically typed values. The server validates
-- deliveries with the same checks as the other schemaless adapters.

local Players = game:GetService("Players")

local Validate = require(script.Parent.Parent.Shared.Validate)
local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local HAND_NOTE = "server listener hand-validates (Shared/Validate), which counts in the server CPU"
local HAND_SCENARIOS = {
	SmallEvents = HAND_NOTE,
	SmallEventsStress = HAND_NOTE,
	MixedStrings = HAND_NOTE,
	RpcRoundTrip = HAND_NOTE,
	Burst = HAND_NOTE,
}

local function channels(make, manyCount: number)
	local ch = {
		Entities = make("BenchEntities"),
		Bools = make("BenchBools"),
		MixedDown = make("BenchMixedDown"),
		MixedUp = make("BenchMixedUp"),
		Small = make("BenchSmall"),
		Echo = make("BenchEcho"),
		Inventory = make("BenchInventory"),
		Upload = make("BenchUpload"),
		Targets = make("BenchTargets"),
		Hit = make("BenchHit"),
		Many = table.create(manyCount),
	}
	for i = 1, manyCount do
		ch.Many[i] = make(Payloads.ManyName(i))
	end
	ch.Crowd = make("BenchCrowd")
	ch.Records = make("BenchRecords")
	return ch
end

return {
	Name = "Jolt",
	Version = "4.4.1",
	Kind = "Dynamic",
	Source = "https://github.com/ToriumSlurs/Jolt",
	Remotes = "Vendor.Jolt.Jolt.Utils.Remotes.* (at require)",
	CreatesAtRequire = true,
	Notes = "Schemaless: type tags/keys on the wire; boolean arrays bit-packed; 30 s invoke timeout; server "
		.. "listeners hand-validate (Shared/Validate).",
	ScenarioNotes = HAND_SCENARIOS,

	Server = function(ctx)
		local Jolt = require(ctx.Vendor.Jolt.Jolt)
		local ch = channels(function(name)
			return Jolt.Server(name)
		end, ctx.Config.ManyEvents)
		return {
			SendEntities = function(list)
				ch.Entities:FireAll(list)
			end,
			SendBools = function(list)
				ch.Bools:FireAll(list)
			end,
			SendMixed = function(value)
				ch.MixedDown:FireAll(value)
			end,
			OnSmall = function(cb)
				ch.Small:Connect(function(player, code, value)
					if Validate.Small(code, value) then
						cb(player, code, value)
					end
				end)
			end,
			OnMixed = function(cb)
				ch.MixedUp:Connect(function(player, value)
					if Validate.Mixed(value) then
						cb(player, value)
					end
				end)
			end,
			HandleEcho = function(handler)
				ch.Echo.OnInvoke = function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end
			end,
			SendInventory = function(value)
				ch.Inventory:FireAll(value)
			end,
			OnUpload = function(cb)
				ch.Upload:Connect(function(player, value)
					if Validate.Upload(value) then
						cb(player, value)
					end
				end)
			end,
			SendTargets = function(list)
				ch.Targets:FireAll(list)
			end,
			OnHit = function(cb)
				ch.Hit:Connect(function(player, target, pos, normal, weapon)
					if Validate.Hit(target, pos, normal, weapon) then
						cb(player, target, pos, normal, weapon)
					end
				end)
			end,
			SendMany = function(index, a, b)
				ch.Many[index]:FireAll(a, b)
			end,
			OnMany = function(cb)
				for index, channel in ch.Many do
					channel:Connect(function(player, a, b)
						if Validate.Many(a, b) then
							cb(player, index, a, b)
						end
					end)
				end
			end,
			-- Jolt flushes its entire unreliable writer as one message, which exceeds
			-- the unreliable limit for a full crowd.
			SendCrowd = function(list)
				ch.Crowd:FireAll(list)
			end,
			-- The broadcast writer flushes first. FireList queues changes behind each
			-- player's join snapshot.
			SendRecords = function(changes)
				ch.Records:FireList(Players:GetPlayers(), changes)
			end,
			JoinRecords = function(player, all)
				ch.Records:Fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local Jolt = require(ctx.Vendor.Jolt.Jolt)
		local ch = channels(function(name)
			return Jolt.Client(name)
		end, ctx.Config.ManyEvents)
		return {
			OnEntities = function(cb)
				ch.Entities:Connect(cb)
			end,
			OnBools = function(cb)
				ch.Bools:Connect(cb)
			end,
			OnMixed = function(cb)
				ch.MixedDown:Connect(cb)
			end,
			SendSmall = function(code, value)
				ch.Small:Fire(code, value)
			end,
			SendMixed = function(value)
				ch.MixedUp:Fire(value)
			end,
			Echo = function(n)
				local ok, reply = pcall(ch.Echo.Invoke, ch.Echo, n)
				return ok, reply
			end,
			OnInventory = function(cb)
				ch.Inventory:Connect(cb)
			end,
			SendUpload = function(value)
				ch.Upload:Fire(value)
			end,
			OnTargets = function(cb)
				ch.Targets:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				ch.Hit:Fire(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, channel in ch.Many do
					channel:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				ch.Many[index]:Fire(a, b)
			end,
			OnCrowd = function(cb)
				ch.Crowd:Connect(Kit.EachState(cb))
			end,
			OnRecords = function(cb)
				ch.Records:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
