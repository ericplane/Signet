-- Match the build helper's source identity. The broader inputs also include the host
-- and the benchmark being measured.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Provenance = {}
local function filesUnder(path, into)
	if fs.isDir(path) then
		for _, name in fs.readDir(path) do
			filesUnder(path .. "/" .. name, into)
		end
	elseif fs.isFile(path) then
		into[path] = true
	end
end

local function fingerprint(paths, algorithm)
	local names, lines = {}, {}
	for name in paths do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		table.insert(lines, serde.hash(algorithm, fs.readFile(name)) .. "  " .. name .. "\n")
	end
	return serde.hash(algorithm, table.concat(lines))
end

local function capture(host, project)
	local sources = {}
	filesUnder("src", sources)
	sources["default.project.json"] = true
	local inputs = table.clone(sources)
	filesUnder("lune", inputs)
	for _, path in host.H.SourcePaths do
		inputs[string.gsub(path, "\\", "/")] = true
	end
	inputs[project] = true
	if fs.isFile("rokit.toml") then
		inputs["rokit.toml"] = true
	end
	return string.sub(fingerprint(sources, "sha1"), 1, 12), fingerprint(inputs, "sha256")
end

function Provenance.Begin(host, project, details)
	local result = table.clone(details or {})
	result.SourceHash, result.InputsSha256 = capture(host, project)
	result.Project = project
	result.WorkingDirectory = process.cwd
	result.OS = process.os
	result.Arch = process.arch
	-- A Lune run records the host version where Studio records its engine version.
	result.Runtime = _VERSION
	result.Measurement = "Lune model; not Roblox Studio or a live server"
	return result
end

--- The source hash matches the Studio build stamp even when the project maps a
--- different tree.
function Provenance.Line(result, modes: { string }, rounds: number): string
	return string.format(
		"run: Signet src/ %s (inputs %s), %s on %s-%s, modes %s, rounds %d, project %s",
		result.SourceHash,
		string.sub(result.InputsSha256, 1, 12),
		result.Runtime,
		result.OS,
		result.Arch,
		table.concat(modes, ","),
		rounds,
		result.Project
	)
end

function Provenance.Finish(host, result)
	result.SourceHashAfter, result.InputsSha256After = capture(host, result.Project)
	result.Stable = result.SourceHashAfter == result.SourceHash and result.InputsSha256After == result.InputsSha256
end

return Provenance
