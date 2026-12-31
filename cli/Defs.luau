--!strict
-- Loads Roblox definitions from --defs, LUAU_DEFS or the versioned cache at
-- .cache/luau-lsp-<version>.globalTypes.d.luau. A cache miss downloads the pinned
-- version.

local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Paths = require("./Paths")

local Defs = {}

export type Found = {
	Path: string,
	Origin: string, -- version and cache location or explicit path for messages
}

--- Returns the luau-lsp version pinned in rokit.toml, or nil if no pin is present.
function Defs.PinnedVersion(): string?
	if not fs.isFile("rokit.toml") then
		return nil
	end
	local ok, manifest = pcall(serde.decode, "toml", fs.readFile("rokit.toml"))
	if not ok or type(manifest) ~= "table" or type(manifest.tools) ~= "table" then
		return nil
	end
	local spec = manifest.tools["luau-lsp"]
	return if type(spec) == "string" then string.match(spec, "@(.+)$") else nil
end

--- Finds the definitions file and downloads it at most once. Raises a user-facing error
--- on failure.
function Defs.Find(explicit: string?, log: ((string) -> ())?): Found
	local override = if explicit and explicit ~= "" then explicit else process.env.LUAU_DEFS
	if override and override ~= "" then
		if not Paths.IsFile(override) then
			error(`Signet: definitions file {override} not found`, 0)
		end
		return { Path = override, Origin = override }
	end
	local version = Defs.PinnedVersion()
	if version == nil then
		error("Signet: no luau-lsp pin in rokit.toml; pass --defs <globalTypes.d.luau> or set LUAU_DEFS", 0)
	end
	local cached = `.cache/luau-lsp-{version}.globalTypes.d.luau`
	local origin = `luau-lsp {version} ({cached})`
	if fs.isFile(cached) then
		return { Path = cached, Origin = origin }
	end
	local url = `https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/{version}/scripts/globalTypes.d.luau`
	if log then
		log(`Signet: downloading {url}`)
	end
	local ok, response = pcall(net.request, url)
	if not ok or not response.ok then
		error(`Signet: could not download the luau-lsp {version} definitions; pass --defs or set LUAU_DEFS`, 0)
	end
	if not fs.isDir(".cache") then
		fs.writeDir(".cache")
	end
	fs.writeFile(cached, response.body)
	return { Path = cached, Origin = origin }
end

return Defs
