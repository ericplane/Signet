--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
Net.Use({
	Name = "analytics",
	Inbound = function(ctx, data) Analytics.Count(ctx.Event, ctx.Bytes) end,
	Outbound = function(ctx, data) end, -- runs after encode, before commit; a veto discards the record
})
Net.Use({
	Name = "veto",
	Inbound = function(ctx, data)
		if ctx.Bytes > 4096 or (ctx.Direction == "In" and ctx.Player == nil) then
			return false
		end
		return nil
	end,
})
return nil
