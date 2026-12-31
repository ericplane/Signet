--!strict
-- Run `lune run lune/convert-fixtures -- [--check] [--blink]` to regenerate or verify
-- the expected converter output.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local Tools = require("./lib/Tools")
local args = require("./lib/Args")()

local Blink = require("../cli/lib/Blink")
local Emit = require("../cli/lib/Emit")
local Packet = require("../cli/lib/Packet")
local Prepass = require("../cli/lib/Prepass")
local Cases = require("../test/Specs/Tooling/ConvertFixtures/Cases")

local ROOT = "test/Specs/Tooling/ConvertFixtures"
local check = table.find(args, "--check") ~= nil
local compile = table.find(args, "--blink") ~= nil

local function read(folder: string, name: string): string
	return fs.readFile(`{ROOT}/{folder}/{name}.txt`)
end

local function load(source: string, environment: { [string]: any }, chunkName: string): () -> any
	return luau.load(source, { debugName = chunkName, environment = environment }) :: any
end

local failures: { string } = {}
local libs = { Blink = Blink, Packet = Packet, Emit = Emit, Prepass = Prepass }

for _, case in Cases.List do
	-- selene: allow(global_usage)
	local output = Cases.Convert(case, libs, read, load, _G)
	local files = {
		[`{ROOT}/generated/{case.Name}.luau`] = output.Source,
		[`{ROOT}/generated/{case.Name}.migration.md.txt`] = output.Report,
	}
	for path, text in files do
		if check then
			if not fs.isFile(path) or fs.readFile(path) ~= text then
				table.insert(failures, `stale: {path}`)
			end
		else
			fs.writeFile(path, text)
		end
	end
end

if compile then
	local dir = ".cache/convert-blink"
	if fs.isDir(dir) then
		fs.removeDir(dir)
	end
	fs.writeDir(dir .. "/Net")
	for _, case in Cases.List do
		if case.From == "blink" then
			local file = case.Name .. ".blink"
			fs.writeFile(`{dir}/Net/{file}`, read("Blink", file))
			local result = Tools.Run("blink", { file, "--yes" }, { cwd = dir .. "/Net" })
			local text = (result.stdout or "") .. (result.stderr or "")
			if not result.ok or not string.find(text, "Network files generated", 1, true) then
				table.insert(failures, `blink rejected {file}:\n{text}`)
			else
				print(`blink {Tools.Version("blink") or "?"} compiled {file}`)
			end
		end
	end
end

for _, failure in failures do
	print("FAIL " .. failure)
end
if #failures > 0 then
	print(if check then "convert fixtures: stale (lune run lune/convert-fixtures)" else "convert fixtures: failed")
	process.exit(1)
end
print(`convert fixtures: {#Cases.List} case(s) {if check then "current" else "written"}`)
