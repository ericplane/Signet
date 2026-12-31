--!strict
-- The benchmark server, clients and adapters share these payload and interface types.

export type Entity = {
	id: number, -- u16
	pos: Vector3, -- studs, f32 range
	rot: Vector3, -- euler radians, each in [-pi, pi]
	hp: number, -- u8, 0..100
	alive: boolean,
	crouching: boolean,
	sprinting: boolean,
	grounded: boolean,
}

export type Guild = { name: string, rank: number, motto: string? }
export type Settings = { volume: number, sensitivity: number, language: string? }

export type Mixed = {
	name: string, -- <= 32 bytes
	title: string?, -- up to 32 bytes
	level: number, -- u16 (carries the phase epoch)
	guild: Guild?,
	settings: Settings,
	lastMessage: string?, -- up to 128 bytes
}

export type Item = {
	id: number, -- u16
	count: number, -- u16
	name: string, -- <= 16 bytes
	rarity: number, -- u8
	equipped: boolean,
}
export type Inventory = {
	rev: number, -- u16 (carries the phase epoch)
	gold: number, -- u32
	items: { Item }, -- up to 4,096 downstream or 1,024 upstream
}

export type TargetState = {
	target: Instance, -- one of Workspace.BenchTargets' parts, or a Player
	hp: number, -- u8 (list[1].hp carries the phase epoch)
	pos: Vector3, -- f32
}

export type ServerApi = {
	SendEntities: ((list: { Entity }) -> ())?,
	SendBools: ((list: { boolean }) -> ())?,
	SendMixed: ((value: Mixed) -> ())?,
	-- Register client message listeners once at setup.
	OnSmall: ((callback: (player: Player, code: number, value: number) -> ()) -> ())?,
	OnMixed: ((callback: (player: Player, value: Mixed) -> ()) -> ())?,
	-- Echo returns the request unchanged.
	HandleEcho: ((handler: (player: Player, n: number) -> number) -> ())?,
	SendInventory: ((value: Inventory) -> ())?,
	OnUpload: ((callback: (player: Player, value: Inventory) -> ()) -> ())?,
	SendTargets: ((list: { TargetState }) -> ())?,
	OnHit: ((callback: (player: Player, target: Instance, pos: Vector3, normal: Vector3, weapon: number) -> ()) -> ())?,
	-- One OnMany listener receives every event with its one-based index.
	SendMany: ((index: number, a: number, b: number) -> ())?,
	OnMany: ((callback: (player: Player, index: number, a: number, b: number) -> ()) -> ())?,
	-- The harness flushes the active library after its sends.
	Flush: (() -> ())?,
	-- Clear a block only after the health check fails, so later scenarios can still
	-- run.
	ResetClient: ((player: Player) -> ())?,
	-- Drop queued work after a stall. This hook must not yield.
	DropQueued: (() -> ())?,
}

export type ClientApi = {
	OnEntities: ((callback: (list: { Entity }) -> ()) -> ())?,
	OnBools: ((callback: (list: { boolean }) -> ()) -> ())?,
	OnMixed: ((callback: (value: Mixed) -> ()) -> ())?,
	SendSmall: ((code: number, value: number) -> ())?,
	SendMixed: ((value: Mixed) -> ())?,
	-- Yields until the reply and returns success and the value.
	Echo: ((n: number) -> (boolean, number?))?,
	OnInventory: ((callback: (value: Inventory) -> ()) -> ())?,
	SendUpload: ((value: Inventory) -> ())?,
	OnTargets: ((callback: (list: { TargetState }) -> ()) -> ())?,
	SendHit: ((target: Instance, pos: Vector3, normal: Vector3, weapon: number) -> ())?,
	OnMany: ((callback: (index: number, a: number, b: number) -> ()) -> ())?,
	SendMany: ((index: number, a: number, b: number) -> ())?,
	Flush: (() -> ())?,
}

export type Context = {
	Lib: string,
	Bench: Instance,
	Vendor: Instance,
	Generated: Instance,
	Folder: Instance, -- Bench_<Lib> for adapter remotes
	Relax: boolean,
	Config: any,
	IsServer: boolean,
	-- Calibration entries can inject work here. Measured libraries must behave the same
	-- in every window.
	Measuring: (() -> boolean)?,
}

export type Adapter = {
	Name: string,
	Version: string,
	-- Kind is Baseline, Signet, IDL, Schema, Dynamic, Wrapper or Calibration.
	Kind: string,
	-- Calibration entries run by name and are excluded from rankings.
	Calibration: boolean?,
	Source: string,
	Notes: string?,
	-- The result carries any library limit or adapter workaround for its scenario.
	ScenarioNotes: { [string]: string }?,
	Remotes: string?,
	-- Requiring the library creates remotes on the server and waits for them on the
	-- client.
	CreatesAtRequire: boolean?,
	-- Preload runs before players join for libraries that initialise only through
	-- PlayerAdded.
	Preload: ((ctx: Context) -> ())?,
	-- Record the kick reason when the adapter suppresses a kick to keep the client
	-- available for later scenarios.
	WouldKick: string?,
	Server: (ctx: Context) -> ServerApi,
	-- Wait for asynchronous server startup to complete before client setup begins.
	ServerReady: ((ctx: Context) -> ())?,
	-- Lockstep separates entries with the same code family so one copy cannot warm the
	-- next. Defaults to Name.
	Family: string?,
	-- The server reports the signing implementation after client setup.
	Kernel: ((ctx: Context) -> string)?,
	-- Take differences between cumulative counters over the window to calculate traffic
	-- rates.
	Frames: (() -> { [string]: number })?,
	-- The library times its own frame work on this peer.
	Clock: (() -> { [string]: number })?,
	-- Return the reason setup must wait for this library's turn, or nil if it can be
	-- loaded early.
	LoadAtTurn: ((config: any) -> string?)?,
	Client: (ctx: Context) -> ClientApi,
}

return {}
