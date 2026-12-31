--!strict
-- Line-precise sentinels for server-issued tickets (t.Ticket). `-- ERR` lines must error; every other line must be clean.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Shop = Net.Define("TicketFixtures", {
	Offers = Net.ToClient(t.Array(t.Struct({ Item = t.U16, Ticket = t.Ticket("Offer") }), 8)),
	Buy = Net.ToServer(t.Struct({ Ticket = t.Ticket("Offer"), Qty = t.U8 })),
	Purchase = Net.Call(t.Ticket("Offer"), t.Bool),
	Claim = Net.ToServerArgs(function(slot: number, ticket: Net.Ticket) end)(t.U8, t.Ticket("Offer")),
})

-- the server issues; its data keeps its type through TicketData
local ticket = Net.Server.Issue(somePlayer, "Offer", { Item = 1, Price = 5 }, { Expires = 30, Uses = 1 })
Shop.Server.Offers.Fire(somePlayer, { { Item = 1, Ticket = ticket } })
local offer = Net.Server.TicketData(ticket)
local price: number? = if offer then offer.Price else nil
local _wrong = if offer then offer.Prize else nil -- ERR the data keeps its type
local _plain = Net.Server.Issue(somePlayer, "Offer")
Net.Server.Issue(somePlayer, 5) -- ERR the scope is a string
Net.Server.Issue(somePlayer, "Offer", nil, { Expires = "30" }) -- ERR Expires is a number of seconds
local voided: boolean = Net.Server.Void(ticket)
Shop.Server.Buy.On(function(player, request)
	local data = Net.Server.TicketData(request.Ticket)
	print(player, data, request.Qty, price, voided)
end)
Shop.Server.Claim.On(function(player, slot, claimed)
	print(player, slot, Net.Server.TicketData(claimed))
end)

-- clients hold tickets and send them back; they can never make one
Shop.Client.Buy.Fire({ Ticket = "12345678", Qty = 1 }) -- ERR a string is not a ticket: only the server issues them
local _forged: Net.Ticket = "12345678" -- ERR a string is not a ticket
Shop.Client.Offers.On(function(list)
	Shop.Client.Buy.Fire({ Ticket = list[1].Ticket, Qty = 1 })
	Shop.Client.Purchase.Invoke(list[1].Ticket)
	Shop.Client.Claim.Fire(2, list[1].Ticket)
end)
Shop.Client.Claim.Fire(2, 5) -- ERR the second argument is a ticket
local _issue = Net.Client.Issue -- ERR no client API issues tickets
Net.Server.Void("12345678") -- ERR only a ticket can be voided
local _data = Net.Server.TicketData(5) -- ERR only a ticket carries data
local _typed: string? = Net.Server.TicketData(Net.Server.Issue(somePlayer, "Offer", 5)) -- ERR the data is a number
local _phantom = ticket.Data -- ERR a ticket has no readable fields
