--!strict
-- Converted by `signet convert --from packet` from LobbyPackets.luau.
-- Review LobbyPackets.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("LobbyPackets", {
	Chat = Net.ToServerArgs(function(channel: number, text: string) end, { RateLimit = "Default" })(t.U8, t.String(255)),
	ChatMessage = Net.ToClientArgs(function(author: Instance, channel: number, text: string, color: Color3) end)(t.AnyInstance, t.U8, t.String(255), t.Color3),
	Typing = Net.Duplex(t.Bool, { RateLimit = "Default" }),
	VoteStarted = Net.ToClient({
		EndsAt = t.F64,
		Maps = t.Array(t.String(255, { Compact = true })),
		Round = t.U16,
	}),
	Vote = Net.ToServer(t.U8, { RateLimit = "Default" }),
	Tally = Net.ToClient(t.Array(t.U8)),
	Settings = Net.ToServer({
		Crosshair = t.Array(t.Int(0, 15), 2),
		Keybind = t.EnumItem.KeyCode,
		Sensitivity = t.F32,
		Toggles = t.Array(t.Bool, 8),
		Volume = t.U8,
	}, { RateLimit = "Default" }),
	Analytics = Net.ToServerArgs(function(event: string, payload: unknown) end, { RateLimit = "Default", AllowUnknown = true })(t.String(255), t.Unknown()),
})
