--!strict
-- Adapts Jest snapshot reads and writes to local spec paths.
local fs = require("@lune/fs")

local function normalize(path: string): string
	return (string.gsub(path, "\\", "/"))
end

return function(H: any, testRoot: any, allowUpdates: boolean)
	local files: { [string]: boolean } = {}
	local directories: { [string]: boolean } = {}
	for _, node in testRoot:GetDescendants() do
		local source = H.SourcePaths[node]
		if source and node:IsA("ModuleScript") and string.sub(node.Name, -5) == ".spec" then
			local parent = string.match(normalize(source), "^(.*)/[^/]+$") or "."
			local directory = parent .. "/__snapshots__"
			directories[directory] = true
			files[directory .. "/" .. node.Name .. ".snap.lua"] = true
		end
	end
	local function checkWrite(path: string, directory: boolean?)
		path = normalize(path)
		assert(allowUpdates, "Snapshot updates require SIGNET_UPDATE_SNAPSHOTS=1 outside CI")
		assert(
			if directory then directories[path] else files[path],
			"Snapshot path is outside the known spec files: " .. path
		)
	end

	H.ExtraClasses.FileSystemService = { Superclass = "Instance", Tags = { "Service", "NotCreatable" } }
	H.ClassMethods.CoreScriptSyncService = {
		GetScriptFilePath = function(_self: any, node: any): string
			local source = H.SourcePaths[node]
			assert(source, "Snapshot test has no source path")
			return source
		end,
	}
	H.ClassMethods.FileSystemService = {
		Exists = function(_self: any, path: string): boolean
			path = normalize(path)
			return fs.isDir(path) or fs.isFile(path)
		end,
		CreateDirectories = function(_self: any, path: string)
			path = normalize(path)
			checkWrite(path, true)
			fs.writeDir(path)
		end,
		WriteFile = function(_self: any, path: string, contents: string)
			path = normalize(path)
			checkWrite(path)
			fs.writeFile(path, contents)
		end,
		IsRegularFile = function(_self: any, path: string): boolean
			path = normalize(path)
			return files[path] == true and fs.isFile(path)
		end,
		Remove = function(_self: any, path: string)
			path = normalize(path)
			checkWrite(path)
			fs.removeFile(path)
		end,
	}
end
