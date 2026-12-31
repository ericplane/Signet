--!strict
-- Looks up paths that the user names. When a path runs through a file (a.json/b.json),
-- Lune raises on Linux and macOS and finds nothing on Windows.

local fs = require("@lune/fs")

local Paths = {}

function Paths.IsFile(path: string): boolean
	local ok, found = pcall(fs.isFile, path)
	return ok and found
end

function Paths.IsDir(path: string): boolean
	local ok, found = pcall(fs.isDir, path)
	return ok and found
end

return Paths
