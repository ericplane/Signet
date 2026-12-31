--!strict
-- Checks audit findings and the validation acknowledgement on client-reachable members.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Shop = Net.Define("AuditSnippet", {
	-- the handler checks the slot against the player's inventory itself
	Drop = Net.ToServer({ slot = t.U8 }, { Validated = "Handler" }),
	-- an inbound Net.Use hook checks the target against the player's position
	Aim = Net.ToServer({ target = t.Vector3() }, { Validated = "Middleware" }),
	Sell = Net.Call({ item = t.U16 }, t.Bool, { RateLimit = "Economy", Idempotent = true, Validated = "Handler" }),
})

-- Studio, while playing: the command bar (server) or a server script
for _, finding in Net.Debug.Audit() do
	print(finding.Member, finding.Kind, finding.Field, finding.Fix)
end

for _, finding in Net.Debug.Audit() do
	local member: string = finding.Member
	local field: string? = finding.Field
	if finding.Kind == "NoGuard" or finding.Kind == "OpenInstance" then
		warn(`{member}{if field then "." .. field else ""}: {finding.Kind}: {finding.Fix} ({finding.Rule})`)
	end
end

local kind: Net.LogCode = "ATTACK_SURFACE"
Net.OnLog(function(record)
	if record.Code == kind then
		print(record.Message)
	end
end)

Shop.Server.Drop.On(function(player, request)
	print(player, request.slot)
end)
Shop.Server.Sell.Handle(function(player, request)
	return player ~= nil and request.item > 0
end)
