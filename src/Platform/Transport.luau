--!strict
-- Signet binds Roblox remotes on demand so requiring the library never waits for
-- replication.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Log = require(script.Parent.Parent.Features.Log)

type Lane = Shapes.Lane

local FOLDER_NAME = "Remotes"
local REPLICATION_TIMEOUT = 10
local SANDBOX_HINT = "move Signet out of the Creator Store insert container (for example to "
	.. "ReplicatedStorage.Packages), or grant its container the RemoteEvent capability"

local Transport = {}

local function sandboxMessage(detail: string): string
	return `{Const.Prefix}cannot fire Signet's remotes from this context ({detail}); {SANDBOX_HINT}`
end

function Transport.Roblox(realm: Shapes.Realm, packageRoot: Instance): Shapes.Transport
	local isServer = realm == "Server"
	local remotes: { [string]: any } = {}
	local connections: { RBXScriptConnection } = {}
	-- Parent fallback remotes only after their listeners connect.
	local unparented: { [string]: Instance } = {}
	local folder: Instance? = nil
	local released = false
	local fireFailure: string? = nil

	-- Report a late remote after REPLICATION_TIMEOUT and keep waiting for it.
	local function replicated(parent: Instance, name: string): Instance
		local found = parent:WaitForChild(name, REPLICATION_TIMEOUT)
		if found == nil then
			local message = `{Const.Prefix}{parent:GetFullName()}.{name} has not replicated after `
				.. `{REPLICATION_TIMEOUT} s (INCOMPLETE_REPLICATION); Signet starts when it arrives`
			Log.Emit(nil, "INCOMPLETE_REPLICATION", "Error", message)
			found = parent:WaitForChild(name)
			if found == nil then
				error(message, 0)
			end
		end
		return found :: Instance
	end

	local function getFolder(): Instance
		if folder ~= nil then
			return folder
		end
		local found = packageRoot:FindFirstChild(FOLDER_NAME)
		if found == nil and not isServer then
			found = replicated(packageRoot, FOLDER_NAME)
		end
		if found == nil then
			-- An empty folder is safe to replicate before its remotes are listening.
			local created = Instance.new("Folder")
			created.Name = FOLDER_NAME
			created.Parent = packageRoot
			found = created
		end
		folder = found
		return found :: Instance
	end

	local function resolve(lane: Lane): any
		local remote = remotes[lane]
		if remote ~= nil then
			return remote
		end
		local parent = getFolder()
		local className: string = (Const.RemoteClass :: any)[lane]
		local found = parent:FindFirstChild(lane)
		if found == nil and not isServer then
			found = replicated(parent, lane)
		end
		if found ~= nil and not found:IsA(className) then
			error(`{Const.Prefix}{found:GetFullName()} must be a {className}, got {found.ClassName}`, 0)
		end
		if found == nil then
			local created = Instance.new(className)
			created.Name = lane
			unparented[lane] = created
			found = created
		end
		remotes[lane] = found
		return found
	end

	local function reportFireFailure(err: any)
		if fireFailure ~= nil then
			return
		end
		local failure = tostring(err)
		fireFailure = failure
		Log.Emit(nil, "SANDBOXED_REMOTE", "Error", sandboxMessage(failure))
	end

	local transport: Shapes.Transport = {
		Realm = realm,
		-- Remotes copy their arguments when fired, so buffers can be reused.
		Spares = {},
		FireClient = function(lane: Lane, player: any, frame: buffer, ...: any)
			local remote = remotes[lane] or resolve(lane)
			if lane == "H" then
				local ok, err = pcall(remote.FireClient, remote, player, frame, ...)
				if not ok then
					if typeof(player) == "Instance" and player.Parent == nil then
						-- A player leaving during the handshake gives no evidence that
						-- the remote is sandboxed.
						return
					end
					reportFireFailure(err)
				end
				return
			end
			remote:FireClient(player, frame, ...)
		end,
		FireAllClients = function(lane: Lane, frame: buffer, ...: any)
			local remote = remotes[lane] or resolve(lane)
			remote:FireAllClients(frame, ...)
		end,
		FireServer = function(lane: Lane, frame: buffer, ...: any)
			local remote = remotes[lane] or resolve(lane)
			if lane == "H" then
				-- The runtime can stop while the remote replicates.
				if released then
					error(`{Const.Prefix}Transport.FireServer after Release`, 2)
				end
				local ok, err = pcall(remote.FireServer, remote, frame, ...)
				if not ok then
					reportFireFailure(err)
				end
				return
			end
			remote:FireServer(frame, ...)
		end,
		Connect = function(lane: Lane, handler: (...any) -> ()): Shapes.Disconnect
			local remote = resolve(lane)
			-- The runtime can stop while the remote replicates.
			if released then
				error(`{Const.Prefix}Transport.Connect after Release`, 2)
			end
			local connection: RBXScriptConnection = if isServer
				then remote.OnServerEvent:Connect(handler)
				else remote.OnClientEvent:Connect(handler)
			table.insert(connections, connection)
			local pending = unparented[lane]
			if pending ~= nil then
				unparented[lane] = nil
				pending.Parent = getFolder()
			end
			return function()
				connection:Disconnect()
				local index = table.find(connections, connection)
				if index ~= nil then
					table.remove(connections, index)
				end
			end
		end,
		SelfCheck = function(): string?
			if fireFailure ~= nil then
				return sandboxMessage(fireFailure :: string)
			end
			-- Sandboxed threads need RemoteEvent capability. Skip the check on engines
			-- without this probe.
			local ok, allowed = pcall(function(): boolean
				-- selene: allow(undefined_variable) -- a Roblox global missing from selene's std
				local caps = (SecurityCapabilities :: any).fromCurrent()
				return caps:Contains((Enum :: any).SecurityCapability.RemoteEvent)
			end)
			if ok and allowed == false then
				return sandboxMessage("the current thread lacks the RemoteEvent capability")
			end
			return nil
		end,
		Release = function()
			released = true
			for _, connection in connections do
				connection:Disconnect()
			end
			table.clear(connections)
			-- The next runtime can reuse parented fallback remotes. Destroy only those
			-- that never became visible.
			for lane, remote in unparented do
				remote:Destroy()
				unparented[lane] = nil
				remotes[lane] = nil
			end
		end,
	}
	return transport
end

return Transport
