--!strict
-- ServerScriptService/Decoys.server.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

require(ReplicatedStorage.Shared.Net.Admin) -- registers the define on the server, which arms its decoys
Net.Server.MarkDecoy("Admin.GiveCash")
Net.Server.MarkDecoy("Admin.SetRank")

Net.Server.OnViolation(function(player, violation)
	if violation.Kind == "Decoy" then
		AntiCheat.Report(player, `fired the decoy {violation.Event}`)
	end
end)
