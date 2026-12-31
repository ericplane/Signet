--!strict
-- Exercises the public client and server lifecycle and diagnostics.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local player = somePlayer
Net.Server.OnViolation(function(player, v)
	if v.Severity == "Critical" then
		player:Kick("Connection rejected")
	end
	print(v.Kind, v.Count, v.Score, v.Quarantined, v.Event, v.Reason)
end)
Net.Server.OnReady(function(p, info)
	print(p, info.StartupDropped, info.Rekeyed, info.InboundLost, info.HandshakeSeconds)
end)
Net.Server.OnHandshakeFailed(function(p, reason, define)
	if reason == "Schema" then
		print(define)
	end
end)
Net.Server.OnBacklog(function(p, bytes) print(p, bytes) end)
Net.Server.OnResyncNeeded(function(p) print(p) end)
print(Net.Server.IsReady(player), Net.Server.WaitReady(player, 5), Net.Server.Score(player), Net.Server.IsQuarantined(player))
Net.Server.Unquarantine(player)
Net.Server.Revoke(player, "Admin")
Net.Server.SetBudget(player, 65536)
Net.Server.RotateGroupKey()
local s = Net.Stats()
print(s.Definitions["Combat.Hit"].Dropped.Rate, s.Frames.FlushP95, s.Realm)
local p = Net.Server.StatsFor(player)
print(p.Queues.Startup, p.Strikes.Mac, p.InboundLost, p.Score)
Net.Server.Flag(player, "speed", "High")
Net.Server.Grant(player, "Admin")
Net.Server.MarkDecoy("Admin.GiveCash")
Net.Server.OnViolation(function(who, v)
	if v.Kind == "Decoy" or v.Kind == "RpcRate" then
		print(who, v.Event)
	end
end)
Net.Client.OnQuarantined(function()
	print("connection problem: please rejoin")
end)
Net.Client.OnReady(function(info) print(info.Rekeyed, info.HandshakeSeconds) end)
Net.Client.OnRejected(function(reason) print(reason == "Version") end)
print(Net.Client.IsReady())
local ok, why = Net.Client.WaitReady(5)
if not ok and why == "Timeout" then
	print("slow")
end
local okc, err = pcall(function() end)
if not okc and Net.IsCallFailure(err) then
	print(err)
end
Net.Debug.Why("Combat.Hit")
local trace = Net.Debug.Trace("Combat.*")
trace:Disconnect()
local sink = Net.OnLog(function(record)
	if record.Code == "SEND_INVALID" and record.Level == "Warn" then
		print(record.Message, record.Event, record.At, record.Realm)
	end
end)
sink:Disconnect()
Net.Flush()
print(Net.Now(), Net.Ping(), Net.Ping(player), Net.Version)
Net.Stop()
return { s, p, ok, why }
