--!strict
-- Converted by `signet convert --from blink` from Lobby.blink.
-- Review Lobby.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Channel = t.Enum("All", "Team", "Whisper", "System")
local MapId = t.Enum("Harbor", "Foundry", "Canyon", "Station", "Glacier")
local ChatMessage = {
	Author = t.Optional(t.Player),
	Channel = Channel,
	Color = t.Optional(t.Color3),
	SentAt = t.DateTime,
	Text = t.String(200, { Min = 1 }),
}
local VoteOption = {
	Map = MapId,
	Thumbnail = t.String(64),
	Votes = t.U8,
}

return Net.Define("Lobby", {
	SendChat = Net.ToServerArgs(function(channel: "All" | "Team" | "Whisper" | "System", text: string) end, { RateLimit = "Default" })(Channel, t.String(200, { Min = 1 })),
	Whisper = Net.ToServerArgs(function(target: Player, text: string) end, { RateLimit = "Default" })(t.Player, t.String(200, { Min = 1 })),
	ChatReceived = Net.ToClient(ChatMessage),
	ChatHistory = Net.ToClient(t.Array(ChatMessage, 50)),
	Typing = Net.ToServer(t.Bool, { Delivery = "Unreliable", RateLimit = "Default" }),
	TypingState = Net.ToClientArgs(function(who: Player, typing: boolean) end, { Delivery = "Unreliable" })(t.Player, t.Bool),
	SaveSettings = Net.ToServer(t.Map(t.String(24), t.Unknown(125)), { RateLimit = "Default", AllowUnknown = true }),
	Vote = {
		Started = Net.ToClient({
			EndsAt = t.DateTime,
			Options = t.Array(VoteOption, 4, { Min = 2 }),
			Round = t.U16,
		}),
		Cast = Net.ToServer(MapId, { RateLimit = "Default" }),
		Tally = Net.ToClient(t.Map(MapId, t.U8), { Delivery = "Unreliable" }),
		Ended = Net.ToClientArgs(function(winner: "Harbor" | "Foundry" | "Canyon" | "Station" | "Glacier", votes: number) end)(MapId, t.U8),
	},
	GetPlayerCard = Net.Call(t.Player, {
		Accent = t.Color3,
		Badges = {
			Champion = t.Bool,
			Founder = t.Bool,
			Tester = t.Bool,
			Veteran = t.Bool,
		},
		Level = t.Int(1, 500),
		TeamColor = t.BrickColor,
		Title = t.Optional(t.String(32)),
	}, { RateLimit = "Rpc" }),
})
