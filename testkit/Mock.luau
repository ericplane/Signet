--!strict
-- Provides local call answers and event delivery for edit-mode tests.

local Mock = {}

type Internal = { [string]: any }

local function internalOf(net: any, verb: string): Internal
	local internal = if type(net) == "table" then net._Internal else nil
	if type(internal) ~= "table" then
		error(
			`SignetTest.{verb}: this Signet copy has no _Internal seam (SignetTest and Signet versions must match; a`
				.. " live client never has it)",
			3
		)
	end
	return internal
end

-- The face's __index builds namespaces on demand as we follow the dotted path.
local function resolve(tree: any, path: string): any
	local node = tree
	for part in string.gmatch(path, "[^%.]+") do
		if type(node) ~= "table" then
			return nil
		end
		local ok, child = pcall(function()
			return node[part]
		end)
		if not ok then
			return nil
		end
		node = child
	end
	return node
end

-- The client invokes Call and the server invokes CallClient.
local function callerSide(kind: string): string?
	if kind == "Call" then
		return "Client"
	elseif kind == "CallClient" then
		return "Server"
	end
	return nil
end

local function mockedFace(internal: Internal, original: any, ms: any, side: string, answer: (...any) -> ...any): any
	local record = ms.Record
	local fullName: string = ms.FullName or record.FullName
	local tuple: boolean = record.Tuple
	local withPlayer = side == "Server"

	-- The handler never sees InvokeOptions, so the local answer must receive only the
	-- request arguments.
	local function answerFor(...: any): (boolean, any)
		local args = table.pack(...)
		local n = args.n
		if not tuple then
			-- A struct request has an optional trailing options table. Only the server
			-- also passes the player first.
			n = if withPlayer then 2 else 1
		end
		local results = table.pack(pcall(answer, table.unpack(args, 1, n)))
		return results[1], results
	end

	local face = {}
	-- Returns the configured local answer or raises the handler's error.
	function face.Invoke(...: any): any
		local ok, results = answerFor(...)
		if not ok then
			error(internal.Failure("HandlerError", fullName, tostring(results[2])), 2)
		end
		return table.unpack(results, 2, results.n)
	end
	-- Returns the configured local answer or error as a call result.
	function face.Try(...: any): any
		local ok, results = answerFor(...)
		if not ok then
			return { Ok = false, Error = "HandlerError" }
		end
		return { Ok = true, Value = results[2] }
	end
	return setmetatable(face, {
		__index = original,
		__tostring = function()
			return `SignetTest.Mock({fullName})`
		end,
	})
end

-- Copies a face tree and answers the specified calls locally.
function Mock.Mock(net: any, face: any, answers: any): any
	local internal = internalOf(net, "Mock")
	if type(face) ~= "table" then
		error(
			`SignetTest.Mock: expected a face tree (bundle.Client, bundle.Server or a namespace), got {typeof(face)}`,
			3
		)
	end
	if type(answers) ~= "table" then
		error(`SignetTest.Mock: answers must be a table of functions keyed by member path, got {typeof(answers)}`, 3)
	end

	-- Check every answer up front so a typo fails even if the story never calls that
	-- member.
	local mocked: { [string]: any } = {}
	local prefixes: { [string]: true } = {}
	for path, answer in answers do
		if type(path) ~= "string" or path == "" then
			error(`SignetTest.Mock: answer keys are member paths like "Buy" or "Ability.Cast", got {tostring(path)}`, 3)
		end
		if type(answer) ~= "function" then
			error(`SignetTest.Mock: answers["{path}"] must be a function, got {typeof(answer)}`, 3)
		end
		local member = resolve(face, path)
		local rt, ms, side = nil, nil, nil
		if member ~= nil then
			rt, ms, side = internal.FaceInfo(member)
		end
		if rt == nil or ms == nil then
			error(`SignetTest.Mock: this face has no call '{path}'`, 3)
		end
		local kind = ms.Record.Kind
		if callerSide(kind) ~= side then
			error(
				`SignetTest.Mock: '{path}' is a {kind} member; only calls this side invokes can be mocked (Net.Call on Client, Net.CallClient on Server)`,
				3
			)
		end
		mocked[path] = mockedFace(internal, member, ms, side :: string, answer)
		local prefix = ""
		for part in string.gmatch(path, "([^%.]+)%.") do
			prefix ..= part
			prefixes[prefix] = true
			prefix ..= "."
		end
	end

	local function proxy(original: any, prefix: string): any
		local built: { [string]: any } = {}
		return setmetatable({}, {
			__index = function(_, key: any): any
				if type(key) ~= "string" then
					return original[key]
				end
				local cached = built[key]
				if cached ~= nil then
					return cached
				end
				local path = prefix .. key
				local value = mocked[path]
				if value == nil and prefixes[path] then
					value = proxy(original[key], path .. ".")
				end
				if value == nil then
					return original[key] -- original members and miss handlers
				end
				built[key] = value
				return value
			end,
			__iter = function(self: any)
				local values = {}
				for key in original do
					values[key] = self[key]
				end
				return next, values
			end,
		})
	end
	return proxy(face, "")
end

-- Delivers the values to the receiving face's local listeners. A server face takes the
-- sender first.
function Mock.Emit(net: any, face: any, ...: any): ()
	local internal = internalOf(net, "Emit")
	local rt, ms, side = nil, nil, nil
	if type(face) == "table" then
		rt, ms, side = internal.FaceInfo(face)
	end
	if rt == nil or ms == nil then
		error("SignetTest.Emit: expected an event face (e.g. bundle.Client.Stock), got " .. typeof(face), 3)
	end
	local record = ms.Record
	-- A client face receives server traffic and a server face receives client traffic.
	local direction = if side == "Client" then "S2C" else "C2S"
	local canReceive = if direction == "S2C" then record.S2C else record.C2S
	if not canReceive or record.Kind == "Call" or record.Kind == "CallClient" or record.Kind == "Value" then
		error(`SignetTest.Emit: {ms.FullName} has no listeners on the {side} (Emit feeds On / Once / Wait)`, 3)
	end
	local values = table.pack(...)
	local player, from = nil, 1
	if side == "Server" then
		player, from = values[1], 2
		if not rt.Host.IsPlayer(player) then
			local sims = internal.Raise.SimPlayer(player, rt.Default)
			if sims ~= nil then
				error(`SignetTest.Emit: {ms.FullName} expects a Player, got {sims}`, 3)
			end
			error(`SignetTest.Emit: {ms.FullName} is a server face: pass the sending player before the data`, 3)
		end
	end
	if rt.Studio then
		local codec = record.Payload and record.Payload[direction]
		if codec ~= nil then
			local problem = codec.Explain(table.unpack(values, from, values.n))
			if problem ~= nil then
				error(`Signet: {ms.FullName}.Emit: {problem}`, 3)
			end
		end
	end
	internal.Runtime.Emit(rt, ms, player, table.unpack(values, from, values.n))
end

return Mock
