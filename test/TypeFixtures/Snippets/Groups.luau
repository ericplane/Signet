--!strict
-- Exercises groups, targeting and proximity queries.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
local net = Net.Define("Chat", { Chat = Net.ToClient(t.String(200)) }).Server
local player: Player, sender: Player, msg = somePlayer, somePlayer, "hi"
local lobby = Net.Group("Lobby") -- server only; the same name returns the same group
lobby:Add(player); lobby:Remove(player); lobby:Has(player); lobby:Players(); lobby:Clear(); lobby:Destroy()
net.Chat.FireGroup(lobby, msg) -- encode once, then copy into each member's frame
net.Chat.FireFilter(function(p) return p ~= sender and lobby:Has(p) end, msg)
net.Chat.FireFilter(Net.Near(Vector3.zero, 120), msg) -- spatial fan-out: a bandwidth tool, not access control
net.Chat.FireList({ player }, msg)
net.Chat.FireExcept(sender, msg)
net.Chat.FireExcept({ sender }, msg)
net.Chat.FireAll(msg)
print(lobby.Name)
local token = Net.CancelToken()
task.delay(2, function() token:Cancel() end) -- colon methods: wrap them in a closure for callbacks
print(token.Cancelled)
return nil
