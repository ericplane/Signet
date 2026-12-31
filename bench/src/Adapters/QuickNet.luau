--!nonstrict
-- Registers QuickNet events in the same order on both peers. RelaxLimits configures the
-- server before require because QuickNet caches the limits at load.

local Payloads = require(script.Parent.Parent.Shared.Payloads)
local Kit = require(script.Parent.Parent.Shared.AdapterKit)

-- The orchestrator includes these notes in each scenario's result.
local scenarioNotes = {}

local function configure(ctx)
	local Config = require(ctx.Vendor.QuickNet.QuickNet.Config)
	if ctx.Relax then
		Config.MaxCallsPerFrame = 65535 -- the batch header's call count is a u16
		Config.MaxPacketSize = 1048576
		return
	end
	local limit = Config.DefaultRateLimit
	local perSecond = limit.Max / limit.Time
	if ctx.Config.SmallRate >= perSecond then
		scenarioNotes.SmallEvents =
			`{ctx.Config.SmallRate} events/s reach QuickNet's default rate limit ({limit.Max} per {limit.Time} s per event and client): a window that frame timing gives one call more drops it`
	end
	if ctx.Config.StressRate > perSecond then
		scenarioNotes.SmallEventsStress =
			`{ctx.Config.StressRate} events/s are over QuickNet's default rate limit ({limit.Max} per {limit.Time} s per event and client): the server drops the excess`
	end
	local burst = ctx.Config.BurstSize
	if burst > Config.MaxCallsPerFrame or burst > limit.Max then
		scenarioNotes.Burst =
			`a {burst}-event burst is over QuickNet's Config.MaxCallsPerFrame ({Config.MaxCallsPerFrame} calls per client batch) and its default rate limit ({limit.Max} per {limit.Time} s per event): the server drops the excess`
	end
	scenarioNotes.RpcRoundTrip =
		`the echo loops call faster than QuickNet's default rate limit ({limit.Max} per {limit.Time} s per event and client): rate-limited calls fail`
end

-- QuickNet's parser rewrites schema tables in place, so every register() gets fresh
-- tables.
local function register(QN, relax: boolean, manyCount: number)
	local D = QN.Data
	local function Entity()
		return {
			id = D.NumberU16,
			pos = D.Vector3F32,
			rot = D.Vector3F16,
			hp = D.NumberU8,
			alive = D.Boolean,
			crouching = D.Boolean,
			sprinting = D.Boolean,
			grounded = D.Boolean,
		}
	end
	local function Mixed()
		return {
			name = D.String,
			title = D.optional(D.String),
			level = D.NumberU16,
			guild = D.optional({ name = D.String, rank = D.NumberU8, motto = D.optional(D.String) }),
			settings = { volume = D.NumberU8, sensitivity = D.NumberF32, language = D.optional(D.String) },
			lastMessage = D.optional(D.String),
		}
	end
	local net = {
		Entities = QN:register("BenchEntities", { Entity() }),
		Bools = QN:register("BenchBools", { D.Boolean }),
		MixedDown = QN:register("BenchMixedDown", Mixed()),
		MixedUp = QN:register("BenchMixedUp", Mixed()),
		Small = QN:register("BenchSmall", D.NumberU8, D.NumberF32),
		Echo = QN:register("BenchEcho", D.NumberU32):Response(D.NumberU32),
	}
	local function Inventory()
		return {
			rev = D.NumberU16,
			gold = D.NumberU32,
			items = {
				{ id = D.NumberU16, count = D.NumberU16, name = D.String, rarity = D.NumberU8, equipped = D.Boolean },
			},
		}
	end
	net.Inventory = QN:register("BenchInventory", Inventory())
	net.Upload = QN:register("BenchUpload", Inventory())
	net.Targets = QN:register("BenchTargets", { { target = D.Instance, hp = D.NumberU8, pos = D.Vector3F32 } })
	net.Hit = QN:register("BenchHit", D.Instance, D.Vector3F32, D.Vector3F32, D.NumberU8)
	net.Many = table.create(manyCount)
	for i = 1, manyCount do
		net.Many[i] = QN:register(Payloads.ManyName(i), D.NumberU16, D.NumberF32)
	end
	net.Crowd =
		QN:register("BenchCrowd", { { id = D.NumberU16, seq = D.NumberU16, pos = D.Vector3F32, yaw = D.NumberF16 } })
	net.Records = QN:register(
		"BenchRecords",
		{ { id = D.NumberU16, count = D.NumberU16, level = D.NumberU8, equipped = D.Boolean } }
	)
	if relax then
		net.MixedUp:SetRateLimit(1000000, 1)
		net.Small:SetRateLimit(1000000, 1)
		net.Echo:SetRateLimit(1000000, 1)
		net.Upload:SetRateLimit(1000000, 1)
		net.Hit:SetRateLimit(1000000, 1)
		for _, event in net.Many do
			event:SetRateLimit(1000000, 1)
		end
	end
	return net
end

return {
	Name = "QuickNet",
	Version = "0.4.0-beta",
	Kind = "Schema",
	Source = "https://github.com/breadboardengineer1234/QuickNet",
	Remotes = "Vendor.QuickNet.QuickNet.* (inside the module, at require)",
	CreatesAtRequire = true,
	Notes = "Latest release is a beta (no stable yet); preallocates its buffers at require (Config.ClientAllocationSize "
		.. "2 MB, 1 MB per player and channel on the server); rot Vector3F16; rate limit, MaxCallsPerFrame and "
		.. "MaxPacketSize raised with RelaxLimits.",
	ScenarioNotes = scenarioNotes,

	Server = function(ctx)
		configure(ctx)
		local QN = require(ctx.Vendor.QuickNet.QuickNet)
		local net = register(QN, ctx.Relax, ctx.Config.ManyEvents)
		return {
			SendEntities = function(list)
				net.Entities:FireAllClients(list)
			end,
			SendBools = function(list)
				net.Bools:FireAllClients(list)
			end,
			SendMixed = function(value)
				net.MixedDown:FireAllClients(value)
			end,
			OnSmall = function(cb)
				net.Small.OnServerEvent:Connect(cb)
			end,
			OnMixed = function(cb)
				net.MixedUp.OnServerEvent:Connect(cb)
			end,
			HandleEcho = function(handler)
				net.Echo.OnServerInvoke = handler
			end,
			SendInventory = function(value)
				net.Inventory:FireAllClients(value)
			end,
			OnUpload = function(cb)
				net.Upload.OnServerEvent:Connect(cb)
			end,
			SendTargets = function(list)
				net.Targets:FireAllClients(list)
			end,
			OnHit = function(cb)
				net.Hit.OnServerEvent:Connect(cb)
			end,
			SendMany = function(index, a, b)
				net.Many[index]:FireAllClients(a, b)
			end,
			OnMany = function(cb)
				for index, event in net.Many do
					event.OnServerEvent:Connect(function(player, a, b)
						cb(player, index, a, b)
					end)
				end
			end,
			-- QuickNet sends the whole unreliable queue as one message. The crowd
			-- exceeds that limit, so use a reliable event.
			SendCrowd = function(list)
				net.Crowd:FireAllClients(list)
			end,
			SendRecords = function(changes)
				net.Records:FireAllClients(changes)
			end,
			JoinRecords = function(player, all)
				net.Records:FireClient(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local QN = require(ctx.Vendor.QuickNet.QuickNet)
		local net = register(QN, ctx.Relax, ctx.Config.ManyEvents)
		return {
			OnEntities = function(cb)
				net.Entities.OnClientEvent:Connect(cb)
			end,
			OnBools = function(cb)
				net.Bools.OnClientEvent:Connect(cb)
			end,
			OnMixed = function(cb)
				net.MixedDown.OnClientEvent:Connect(cb)
			end,
			SendSmall = function(code, value)
				net.Small:FireServer(code, value)
			end,
			SendMixed = function(value)
				net.MixedUp:FireServer(value)
			end,
			Echo = function(n)
				local ok, reply = pcall(net.Echo.InvokeServer, net.Echo, n)
				return ok and reply ~= nil, reply
			end,
			OnInventory = function(cb)
				net.Inventory.OnClientEvent:Connect(cb)
			end,
			SendUpload = function(value)
				net.Upload:FireServer(value)
			end,
			OnTargets = function(cb)
				net.Targets.OnClientEvent:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				net.Hit:FireServer(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, event in net.Many do
					event.OnClientEvent:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				net.Many[index]:FireServer(a, b)
			end,
			OnCrowd = function(cb)
				net.Crowd.OnClientEvent:Connect(Kit.EachState(cb))
			end,
			OnRecords = function(cb)
				net.Records.OnClientEvent:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
