--!strict
-- Stand-in for ReplicatedStorage.Packages.Scribe in the type fixtures: only the custom-transport type the
-- Scribe-over-Signet recipe (docs/guide/recipes/scribe-transport.md) implements, copied from Scribe 2.x's
-- src/Types.luau. The adapter fixture (Shared/ScribeOverSignet.luau) must satisfy it.
export type ScribeTransport = {
	Name: string,
	MaxFrameBytes: number?,
	SendToClient: (self: any, player: Player, bytes: buffer) -> (),
	SendToAllClients: ((self: any, bytes: buffer) -> ())?,
	ListenServer: (self: any, callback: (player: Player, bytes: buffer) -> ()) -> (),
	SendToServer: (self: any, bytes: buffer) -> (),
	ListenClient: (self: any, callback: (bytes: buffer) -> ()) -> (),
	Release: ((self: any) -> ())?,
}

return {}
