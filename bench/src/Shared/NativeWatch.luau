--!strict
-- Attributes native compilation failures to the library loading on each peer so the
-- report can identify interpreted timings.

local NativeWatch = {}

NativeWatch.PREFIX = "Native code generation of script "
-- The engine reports the same reason for a module limit and an exhausted VM budget.
NativeWatch.MEMORY_FULL = "Memory allocation limit reached"
NativeWatch.HARNESS = "Harness"
NativeWatch.OTHER = "Other"
-- A run loads about 40 libraries at most. Queue up to MAX failures between client
-- replies and count any excess in Dropped.
NativeWatch.MAX = 200
NativeWatch.PATH_CHARS = 300
NativeWatch.REASON_CHARS = 200

local PREFIX = NativeWatch.PREFIX
local PREFIX_LEN = #PREFIX
local PREFIX_BYTE = string.byte(PREFIX, 1)

export type Failure = {
	Lib: string,
	Source: string,
	Path: string, -- full script name without the leading equals sign
	Reason: string, -- reason without the interpreter notice
	MemoryFull: boolean, -- module or VM memory limit
	During: string?, -- active library when the warning arrives
}

--- Return the script and reason for a native compilation failure or nil for any other
--- line.
function NativeWatch.Parse(text: string): (string?, string?)
	if string.sub(text, 1, PREFIX_LEN) ~= PREFIX then
		return nil, nil
	end
	local path, reason = string.match(string.sub(text, PREFIX_LEN + 1), "^(.-)%s+failed:%s*(.-)%s*$")
	if path == nil or reason == nil then
		return nil, nil
	end
	path = (string.gsub(path, "^=", ""))
	if path == "" then
		return nil, nil
	end
	reason = (string.gsub(reason, "%s*Script will be interpreted%.?$", ""))
	reason = (string.gsub(reason, "%s+", " "))
	return string.sub(path, 1, NativeWatch.PATH_CHARS), string.sub(reason, 1, NativeWatch.REASON_CHARS)
end

--- Match only the memory limit message. The engine cannot distinguish the per-module
--- ceiling from the shared VM budget in this message.
function NativeWatch.IsMemoryFull(reason: string): boolean
	return string.find(reason, NativeWatch.MEMORY_FULL, 1, true) ~= nil
end

function NativeWatch.Owner(path: string): (string, string)
	local parts = string.split(path, ".")
	local a, b, c, d = parts[1], parts[2], parts[3], parts[4]
	if a == "ReplicatedStorage" then
		if b == "Packages" and c ~= nil and c ~= "" then
			return c, `Packages.{c}`
		elseif b == "Bench" then
			if (c == "Vendor" or c == "Generated") and d ~= nil and d ~= "" then
				return d, `{c}.{d}`
			end
			return NativeWatch.HARNESS, "Bench"
		end
	elseif a == "ServerScriptService" and (b == "BenchOrchestrator" or b == "SignetConfig") then
		return NativeWatch.HARNESS, b
	elseif
		(a == "Players" and c == "PlayerScripts" and d == "BenchRunner")
		or (a == "StarterPlayer" and b == "StarterPlayerScripts" and c == "BenchRunner")
	then
		return NativeWatch.HARNESS, "BenchRunner"
	end
	return NativeWatch.OTHER, a or path
end

function NativeWatch.Attribute(path: string, reason: string, find: ((string) -> string?)?, during: string?): Failure
	local owner, source = NativeWatch.Owner(path)
	local lib = owner
	if owner ~= NativeWatch.HARNESS and owner ~= NativeWatch.OTHER then
		local entry = if find then find(owner) else owner
		if entry ~= nil then
			lib = entry
		elseif during ~= nil then
			lib = during
		end
	end
	return {
		Lib = lib,
		Source = source,
		Path = path,
		Reason = reason,
		MemoryFull = NativeWatch.IsMemoryFull(reason),
		During = during,
	}
end

local pending: { Failure } = {}
local seen: { [string]: boolean } = {}
local during: string? = nil
local finder: ((string) -> string?)? = nil
local started = false

-- The orchestrator records failures immediately and logs them between pairs. Without a
-- callback, failures wait for Take.
NativeWatch.OnFailure = nil :: ((Failure) -> ())?
-- Clients count failures that arrive while the queue is full.
NativeWatch.Dropped = 0

--- Accept a live Output message or a line from log history.
function NativeWatch.Note(text: string)
	if string.byte(text, 1) ~= PREFIX_BYTE or string.sub(text, 1, PREFIX_LEN) ~= PREFIX then
		-- Routine bench lines need only a byte or prefix comparison.
		return
	end
	local path, reason = NativeWatch.Parse(text)
	if path == nil or reason == nil then
		return
	end
	local key = path .. "\0" .. reason
	if seen[key] then
		return
	end
	seen[key] = true
	local failure = NativeWatch.Attribute(path, reason, finder, during)
	local onFailure = NativeWatch.OnFailure
	if onFailure then
		onFailure(failure)
	elseif #pending < NativeWatch.MAX then
		table.insert(pending, failure)
	else
		NativeWatch.Dropped += 1
	end
end

--- Read log history once and follow new lines. Attribute uses find to look up an entry
--- by name.
function NativeWatch.Start(logService: any, find: ((string) -> string?)?)
	if started then
		return
	end
	started = true
	finder = find
	local ok, history = pcall(function()
		-- The simulator lacks GetLogHistory, so look it up inside pcall.
		return logService:GetLogHistory()
	end)
	if ok and type(history) == "table" then
		for _, entry in history do
			if type(entry) == "table" and type(entry.message) == "string" then
				NativeWatch.Note(entry.message)
			end
		end
	end
	logService.MessageOut:Connect(function(text: any)
		if type(text) == "string" then
			NativeWatch.Note(text)
		end
	end)
end

--- Stamp each failure with the active library or nil between turns.
function NativeWatch.SetDuring(lib: string?)
	during = lib
end

--- Return queued failures oldest first. OnFailure takes them directly when set.
function NativeWatch.Take(): { Failure }
	if #pending == 0 then
		return {}
	end
	local out = pending
	pending = {}
	return out
end

--- Clear failures, the seen set and the current turn between headless tests.
function NativeWatch.Reset()
	table.clear(pending)
	table.clear(seen)
	during = nil
	NativeWatch.Dropped = 0
end

return NativeWatch
