--!strict
-- Line-precise sentinels for the 0.1.0 additions: t.None call handlers, CallClient replies with AllowUnknown, the
-- exact Stats counters, the shield options and the new violation / log names. `-- ERR` lines must error; every
-- other line must be clean.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local defs = Net.Define("SurfaceFixtures", {
	Ping = Net.Call(t.None, t.Bool),
	Maybe = Net.Call(t.Optional(t.U8), t.Bool),
	Poll = Net.CallClient(t.None, t.U8),
	Ask = Net.CallClient(t.String(16), t.Unknown(256), { AllowUnknown = true }),
	Move = Net.ToServer(t.Vector3(), { HandlerCpu = { PerSecond = 0.001, Burst = 0.02 } }),
	Buy = Net.Call(t.U16, t.Bool, { HandlerCpu = { PerSecond = 0.004 }, Idempotent = true }),
})

-- a t.None request reaches its handler as nil: the handler is (player, request, call) / (request, call)
defs.Server.Ping.Handle(function(player, _request, call)
	return call.Deadline > 0 and not call.Cancelled and player.UserId > 0
end)
defs.Server.Ping.Handle(function(player, call) return call.Cancelled end) -- ERR the second argument is the nil request
defs.Server.Maybe.Handle(function(player, request, call)
	local slot: number? = request
	return slot ~= nil and call.Deadline > 0
end)
defs.Client.Poll.Handle(function(_request, call) return if call.Cancelled then 0 else 1 end)
defs.Client.Poll.Handle(function(call) return call.Deadline end) -- ERR the first argument is the nil request
local pinged: boolean = defs.Client.Ping.Invoke(nil, { Timeout = 5 })

-- a CallClient reply is client data; with AllowUnknown it may be any plain value
defs.Client.Ask.Handle(function(question) return { question, #question } end)
local answer = defs.Server.Ask.Try(somePlayer, "q")
if answer.Ok then
	local value: unknown = answer.Value
	print(value)
end
local _forced: number = defs.Server.Ask.Invoke(somePlayer, "q") -- ERR unknown is not a number
Net.CallClient(t.String(16), t.Unknown(), { AllowUnknown = "yes" }) -- ERR AllowUnknown is a boolean
Net.Call(t.U8, t.Bool, { AllowCustom = 1 }) -- ERR AllowCustom is a boolean

-- the stats counters are exact
local stats = Net.Stats()
local security: Net.SecurityStats = stats.Security
local redeemed: number = security.Tickets.Redeemed + security.Tickets.Reused + security.Tickets.Evicted
local shield: number = security.Shield.Engaged + security.Shield.Deferred + security.Shield.Shed
local signals: number = security.Signals.HandlerCpu + security.Signals.SeqGap + security.Signals.RateBypass
local lanes: number = security.MacFailures.R + security.GateDrops.V + security.DecodeFailures.Structural
local _bogusTicket = security.Tickets.Forged -- ERR no such outcome
local _bogusLane = security.MacFailures.X -- ERR no such lane
local _bogusCounter = security.Bogus -- ERR no such counter
local dropped = stats.Definitions["SurfaceFixtures.Buy"].Dropped
local tickets: number = dropped.Ticket
local _plural = dropped.Tickets -- ERR the field is Ticket
local queues = Net.Server.StatsFor(somePlayer).Queues
local backlog: number = queues.InboundBacklog
local _strikes: number? = Net.Server.StatsFor(somePlayer).Strikes.HandlerCpu
local _badStrike = Net.Server.StatsFor(somePlayer).Strikes.Cpu -- ERR not a ViolationKind

-- the shield options
Net.Configure({ Server = { HandlerCpu = { PerSecond = 0.004, Burst = 0.1 }, ShieldCpu = 0.01 } })
Net.Configure({ Server = { ShieldCpu = "fast" } }) -- ERR seconds per Heartbeat
Net.Configure({ Server = { HandlerCpu = 0.002 } }) -- ERR a CpuBudget table
Net.Configure({ Server = { HandlerCpu = { Burst = 0.05 } } }) -- ERR PerSecond is required
Net.Configure({ Profile = { AllowOffLive = "yes" } }) -- ERR a boolean
Net.ToServer(t.U8, { HandlerCpu = { PerSecond = "1" } }) -- ERR CPU seconds are numbers
local budget: Net.CpuBudget = { PerSecond = 0.002 }

-- the 0.1.0 violation kinds and log codes
local kinds: { Net.ViolationKind } = { "Ticket", "TicketReused", "RateBypass", "SeqGap", "HandlerCpu" }
local _cpu: Net.ViolationKind = "Cpu" -- ERR not a ViolationKind
local codes: { Net.LogCode } = { "TICKET_CAP", "TICKET_FOREIGN", "SHIELD_ON", "SHIELD_OFF", "HANDLER_CPU" }
local _shield: Net.LogCode = "SHIELD" -- ERR not a LogCode
Net.Server.OnViolation(function(player, violation)
	if violation.Kind == "HandlerCpu" and violation.Severity == "Info" then
		print(player, violation.Count)
	end
end)

-- the exported face types annotate faces
local ping: Net.ClientRequester<nil, boolean> = defs.Client.Ping
local move: Net.ServerListener<Vector3> = defs.Server.Move
local _wrongFace: Net.ServerListener<string> = defs.Server.Move -- ERR the payload is a Vector3

return { pinged, redeemed, shield, signals, lanes, tickets, backlog, budget, kinds, codes, ping, move }
