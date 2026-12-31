--!strict
-- Source definitions and game scripts for Blink and Packet conversion tests.
-- `lune run lune/convert-fixtures` writes their expected output into `generated`.

export type Case = { Name: string, From: "blink" | "packet" }

export type Libraries = { Blink: any, Packet: any, Emit: any, Prepass: any }

-- read(folder, name): the text of ConvertFixtures/<folder>/<name>.txt
export type Read = (folder: string, name: string) -> string

-- load(source, environment, chunkName): the compiled chunk, running in `environment`
export type Load = (source: string, environment: { [string]: any }, chunkName: string) -> () -> any

local Cases = {}

Cases.List = table.freeze({
	{ Name = "Combat", From = "blink" },
	{ Name = "Shop", From = "blink" },
	{ Name = "Lobby", From = "blink" },
	{ Name = "CombatPackets", From = "packet" },
	{ Name = "ShopPackets", From = "packet" },
	{ Name = "LobbyPackets", From = "packet" },
} :: { Case })

-- The converter's IR for one case (Blink.Parse / Packet.Build), before Emit.
function Cases.Module(case: Case, libs: Libraries, read: Read, load: Load, globals: { [string]: any }): any
	if case.From == "blink" then
		local file = case.Name .. ".blink"
		return libs.Blink.Parse(read("Blink", file), {
			File = file,
			Name = case.Name,
			Sources = { read("Blink", case.Name .. ".game") },
		})
	end
	local file = case.Name .. ".luau"
	local shim, recorder = libs.Packet.Shim()
	local chunk = load(libs.Prepass.Apply(read("Packet", file)), libs.Packet.Environment(shim, globals), file)
	return libs.Packet.Build(recorder, chunk(), {
		Name = case.Name,
		Source = file,
		Sources = { read("Packet", case.Name .. ".game") },
	})
end

-- The define module and migration report `signet convert` writes for one case.
function Cases.Convert(case: Case, libs: Libraries, read: Read, load: Load, globals: { [string]: any }): any
	return libs.Emit.Module(Cases.Module(case, libs, read, load, globals))
end

return Cases
