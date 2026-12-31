--!strict
-- The define of docs/guide/security.md, "Tickets"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Loot", {
	ChestFound = Net.ToClient({ chest = t.U16, ticket = t.Ticket("OpenChest") }),
	OpenChest = Net.ToServer({ ticket = t.Ticket("OpenChest") }, { RateLimit = "Action" }),
})
