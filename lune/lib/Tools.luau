--!strict
-- Locates and runs the tool versions pinned in rokit.toml.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Tools = {}

local ENV_NAMES = {
	lune = "LUNE",
	["luau-lsp"] = "LUAU_LSP",
	rojo = "ROJO",
	wally = "WALLY",
	selene = "SELENE",
	stylua = "STYLUA",
	blink = "BLINK",
	zap = "ZAP",
}

local isWindows = process.os == "windows"
local home = process.env.USERPROFILE or process.env.HOME or ""

local pins: { [string]: { owner: string, version: string } }? = nil

local function readPins()
	if pins then
		return pins
	end
	local found = {}
	if fs.isFile("rokit.toml") then
		local manifest = serde.decode("toml", fs.readFile("rokit.toml"))
		for name, spec in manifest.tools or {} do
			local owner, version = string.match(spec, "^([^/]+)/[^@]+@(.+)$")
			if owner and version then
				found[name] = { owner = string.lower(owner), version = version }
			end
		end
	end
	pins = found
	return found
end

--- Returns the version pinned in rokit.toml or nil if there is no pin.
function Tools.Version(name: string): string?
	local pin = readPins()[name]
	return pin and pin.version
end

--- Returns the tool's absolute path or bare command name.
function Tools.Path(name: string): string
	local envName = ENV_NAMES[name]
	local override = envName and process.env[envName]
	if override and override ~= "" then
		return override
	end
	local pin = readPins()[name]
	if pin and home ~= "" then
		local exe = if isWindows then name .. ".exe" else name
		local candidate = `{home}/.rokit/tool-storage/{pin.owner}/{name}/{pin.version}/{exe}`
		if fs.isFile(candidate) then
			return candidate
		end
	end
	return name
end

--- Runs the tool and returns { ok, code, stdout, stderr }. Set `inherit` to stream
--- output to this terminal.
function Tools.Run(
	name: string,
	args: { string },
	options: { inherit: boolean?, env: { [string]: string }?, cwd: string? }?
)
	local program = Tools.Path(name)
	local execOptions: any = {}
	if options and options.cwd then
		execOptions.cwd = options.cwd
	end
	if options and options.inherit then
		execOptions.stdio = "inherit"
	end
	if options and options.env then
		execOptions.env = options.env
	end
	local ok, result = pcall(process.exec, program, args, execOptions)
	if not ok then
		return { ok = false, code = -1, stdout = "", stderr = `could not start {program}: {result}` }
	end
	return result
end

--- Finds Python 3 with minor version at least `minMinor`. Returns the program, argument
--- prefix and version string, or nil and the programs tried.
function Tools.Python(minMinor: number): (string?, { string }, string)
	local candidates: { { any } } = {}
	if process.env.PYTHON and process.env.PYTHON ~= "" then
		table.insert(candidates, { process.env.PYTHON, {} })
	end
	table.insert(candidates, { "python3", {} })
	table.insert(candidates, { "python", {} })
	if isWindows then
		table.insert(candidates, { "py", { "-3" } })
	end
	local tried = {}
	for _, candidate in candidates do
		local program: string, prefix: { string } = candidate[1], candidate[2]
		local argv = table.clone(prefix)
		table.insert(argv, "--version")
		local ok, result = pcall(process.exec, program, argv)
		local text = if ok then (result.stdout or "") .. (result.stderr or "") else ""
		local minor = tonumber(string.match(text, "Python 3%.(%d+)"))
		if ok and result.ok and minor and minor >= minMinor then
			return program, prefix, string.match(text, "Python [%d%.]+") or "Python 3"
		end
		table.insert(tried, program)
	end
	return nil, {}, table.concat(tried, ", ")
end

--- Reports whether the tool starts.
function Tools.Available(name: string): boolean
	local result = Tools.Run(name, { "--version" })
	return result.code ~= -1
end

return Tools
