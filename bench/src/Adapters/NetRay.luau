--!nonstrict
-- NetRay serialises one value per event and queues it by priority. Requests use andThen
-- and catch to collect the library's Promise result.

local function avoidStructArrayBug(ctx)
	local ok, DynamicSender = pcall(require, ctx.Vendor.NetRay.NetRay.Shared.DynamicSender)
	if ok and type(DynamicSender) == "table" and DynamicSender.Config then
		DynamicSender.Config.StructArrayMaxSize = 0
	end
end

local Players = game:GetService("Players")

local Validate = require(script.Parent.Parent.Shared.Validate)
local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

local scenarioNotes = {}

-- Both peers visit S9 to S11 events in order. The server passes RegisterEvent as get
-- and the client passes GetEvent.
local function workEvents(get, manyCount: number)
	local work = {
		Inventory = get("BenchInventory"),
		Upload = get("BenchUpload"),
		Targets = get("BenchTargets"),
		Hit = get("BenchHit"),
		Many = table.create(manyCount),
	}
	for i = 1, manyCount do
		work.Many[i] = get(Payloads.ManyName(i))
	end
	return work
end

local function await(promise): (boolean, any)
	local thread = coroutine.running()
	local done = false
	local okResult, value = false, nil
	promise
		:andThen(function(v)
			if not done then
				done = true
				okResult, value = true, v
				task.spawn(thread)
			end
		end)
		:catch(function(err)
			if not done then
				done = true
				okResult, value = false, err
				task.spawn(thread)
			end
		end)
	if not done then
		coroutine.yield()
	end
	return okResult, value
end

return {
	Name = "NetRay",
	Version = "1.1.6",
	Kind = "Dynamic",
	Source = "https://github.com/AstaWasTaken/NetRay",
	Remotes = "ReplicatedStorage.NetRayRemotes.* (per registered event)",
	Notes = "Deprecated runtime; (u8, f32) as a table; struct-array path disabled (library bug, see adapter); client send throttle raised and client handler priority CRITICAL with RelaxLimits; S12 crowd one reliable list per send at the shipped priority.",
	ScenarioNotes = scenarioNotes,

	Server = function(ctx)
		local NetRay = require(ctx.Vendor.NetRay.NetRay)
		avoidStructArrayBug(ctx)
		scenarioNotes.ManyEvents = if ctx.Relax
			then nil
			else "the client runs at most about 30 event handlers per second at the default priority (3 per 0.1 s queue cycle, all events together); S11 delivers 100 per second, so its queue falls behind and the backlog stays queued into the next pair"
		scenarioNotes.StateCrowd = if ctx.Relax
			then nil
			else "the client runs at most about 30 event handlers per second at the default priority (3 per 0.1 s queue cycle, all events together), so the crowd goes as one reliable list per send (30 a second) instead of one unreliable message per entity; it queues behind whatever an earlier pair left (S11's backlog when S11 ran before)"
		scenarioNotes.StateKeyed = if ctx.Relax
			then nil
			else "the client runs at most about 30 event handlers per second at the default priority (3 per 0.1 s queue cycle, all events together), behind whatever an earlier pair left queued (S11's backlog when S11 ran before)"
		local ev = {
			Entities = NetRay:RegisterEvent("BenchEntities"),
			Bools = NetRay:RegisterEvent("BenchBools"),
			MixedDown = NetRay:RegisterEvent("BenchMixedDown"),
			MixedUp = NetRay:RegisterEvent("BenchMixedUp"),
			Small = NetRay:RegisterEvent("BenchSmall"),
		}
		local echo = NetRay:RegisterRequestEvent("BenchEcho")
		local work = workEvents(function(name)
			return NetRay:RegisterEvent(name)
		end, ctx.Config.ManyEvents)
		local crowd = if ctx.Relax
			then NetRay:RegisterEvent("BenchCrowd", { UnreliableRemoteEvent = true })
			else NetRay:RegisterEvent("BenchCrowd")
		local records = NetRay:RegisterEvent("BenchRecords")
		return {
			SendEntities = function(list)
				ev.Entities:FireAllClients(list)
			end,
			SendBools = function(list)
				ev.Bools:FireAllClients(list)
			end,
			SendMixed = function(value)
				ev.MixedDown:FireAllClients(value)
			end,
			OnSmall = function(cb)
				ev.Small:OnEvent(function(player, data)
					if type(data) == "table" and Validate.Small(data.code, data.value) then
						cb(player, data.code, data.value)
					end
				end)
			end,
			OnMixed = function(cb)
				ev.MixedUp:OnEvent(function(player, data)
					if Validate.Mixed(data) then
						cb(player, data)
					end
				end)
			end,
			HandleEcho = function(handler)
				echo:OnRequest(function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end)
			end,
			SendInventory = function(value)
				work.Inventory:FireAllClients(value)
			end,
			OnUpload = function(cb)
				work.Upload:OnEvent(function(player, data)
					if Validate.Upload(data) then
						cb(player, data)
					end
				end)
			end,
			SendTargets = function(list)
				work.Targets:FireAllClients(list)
			end,
			OnHit = function(cb)
				work.Hit:OnEvent(function(player, data)
					if type(data) == "table" and Validate.Hit(data.target, data.pos, data.normal, data.weapon) then
						cb(player, data.target, data.pos, data.normal, data.weapon)
					end
				end)
			end,
			SendMany = function(index, a, b)
				work.Many[index]:FireAllClients({ a = a, b = b })
			end,
			OnMany = function(cb)
				for index, event in work.Many do
					event:OnEvent(function(player, data)
						if type(data) == "table" and Validate.Many(data.a, data.b) then
							cb(player, index, data.a, data.b)
						end
					end)
				end
			end,
			-- At the shipped priority the client caps handler dispatch. Send the crowd
			-- as one list so it fits the queue's rate.
			SendCrowd = function(list)
				if not ctx.Relax then
					crowd:FireAllClients(list)
					return
				end
				local players = Players:GetPlayers()
				for i = 1, #list do
					local s = list[i]
					for _, player in players do
						crowd:FireClient(player, s)
					end
				end
			end,
			SendRecords = function(changes)
				records:FireAllClients(changes)
			end,
			JoinRecords = function(player, all)
				records:FireClient(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local NetRay = require(ctx.Vendor.NetRay.NetRay)
		avoidStructArrayBug(ctx)
		if ctx.Relax and NetRay.Client and NetRay.Client.OutgoingRequests then
			NetRay.Client.OutgoingRequests.Limit = 1e9
			NetRay.Client.OutgoingRequests.Burst.Limit = 1e9
		end
		local ev = {
			Entities = NetRay:GetEvent("BenchEntities"),
			Bools = NetRay:GetEvent("BenchBools"),
			MixedDown = NetRay:GetEvent("BenchMixedDown"),
			MixedUp = NetRay:GetEvent("BenchMixedUp"),
			Small = NetRay:GetEvent("BenchSmall"),
		}
		local echo = NetRay:RegisterRequestEvent("BenchEcho")
		local work = workEvents(function(name)
			return NetRay:GetEvent(name)
		end, ctx.Config.ManyEvents)
		local crowd = NetRay:GetEvent("BenchCrowd")
		local records = NetRay:GetEvent("BenchRecords")
		if ctx.Relax then
			local critical = NetRay.Priority.CRITICAL
			for _, event in ev do
				event.Priority = critical
			end
			for _, event in { work.Inventory, work.Upload, work.Targets, work.Hit } do
				event.Priority = critical
			end
			for _, event in work.Many do
				event.Priority = critical
			end
			crowd.Priority = critical
			records.Priority = critical
		end
		return {
			OnEntities = function(cb)
				ev.Entities:OnEvent(cb)
			end,
			OnBools = function(cb)
				ev.Bools:OnEvent(cb)
			end,
			OnMixed = function(cb)
				ev.MixedDown:OnEvent(cb)
			end,
			SendSmall = function(code, value)
				ev.Small:FireServer({ code = code, value = value })
			end,
			SendMixed = function(value)
				ev.MixedUp:FireServer(value)
			end,
			Echo = function(n)
				return await(echo:Request(n))
			end,
			OnInventory = function(cb)
				work.Inventory:OnEvent(cb)
			end,
			SendUpload = function(value)
				work.Upload:FireServer(value)
			end,
			OnTargets = function(cb)
				work.Targets:OnEvent(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				work.Hit:FireServer({ target = target, pos = pos, normal = normal, weapon = weapon })
			end,
			OnMany = function(cb)
				for index, event in work.Many do
					event:OnEvent(function(data)
						cb(index, data.a, data.b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				work.Many[index]:FireServer({ a = a, b = b })
			end,
			OnCrowd = function(cb)
				crowd:OnEvent(if ctx.Relax then cb else Kit.EachState(cb))
			end,
			OnRecords = function(cb)
				records:OnEvent(Kit.EachRecord(cb))
			end,
		}
	end,
}
