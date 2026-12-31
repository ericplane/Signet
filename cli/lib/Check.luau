--!strict
-- Compares freshly computed locks with each other and the committed lockfile.

local Json = require("./Json")
local Model = require("./Model")

type LockFile = Model.LockFile
type LockEntry = Model.LockEntry
type LockDefine = Model.LockDefine
type Finding = Model.Finding
type Define = Model.Define

export type TypesFile = {
	Define: string,
	File: string,
	Hash: string?, -- DefineHash found in the file (nil when it has none)
	Current: boolean, -- matches the output of signet types --luau
}

export type Options = {
	GrowthBytes: number?, -- threshold in bytes, one by default
	FailOnGrowth: boolean?,
}

export type Input = {
	Server: LockFile,
	Client: LockFile,
	Committed: LockFile?,
	LockPath: string?, -- for messages (default signet.lock.json)
	Defines: { Define }, -- server-mode records (Chunk option, solver units)
	Types: { TypesFile }?,
	BudgetUnits: number,
	Options: Options?,
}

export type Result = { Findings: { Finding }, Failed: boolean }

local Check = {}

local function finding(severity: Model.Severity, code: string, define: string?, path: string?, message: string): Finding
	return { Severity = severity, Code = code, Define = define, Path = path, Message = message }
end

local function sortedNames(map: { [string]: any }): { string }
	local names: { string } = {}
	for name in map do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

local function byPath(define: LockDefine): { [string]: LockEntry }
	local map: { [string]: LockEntry } = {}
	for _, entry in define.Entries do
		map[entry.Path] = entry
	end
	return map
end

local function bytesText(entry: LockEntry): string
	local max = if entry.MaxBytes then tostring(entry.MaxBytes) else "unbounded"
	return if entry.MinBytes == entry.MaxBytes then `{entry.MinBytes} B` else `{entry.MinBytes}..{max} B`
end

--- Reports changes between locks as Info or Warn findings. SIZE_GROWTH can also fail
--- the check.
function Check.Diff(old: LockFile, new: LockFile, options: Options?): { Finding }
	local growthBytes = if options and options.GrowthBytes then options.GrowthBytes else 1
	local growthSeverity: Model.Severity = if options and options.FailOnGrowth then "Fail" else "Warn"
	local out: { Finding } = {}
	local names: { [string]: boolean } = {}
	for name in old.Defines do
		names[name] = true
	end
	for name in new.Defines do
		names[name] = true
	end
	for _, name in sortedNames(names) do
		local before, after = old.Defines[name], new.Defines[name]
		if before == nil then
			table.insert(out, finding("Info", "DEFINE_ADDED", name, nil, `define {name} is new`))
			continue
		elseif after == nil then
			table.insert(out, finding("Info", "DEFINE_REMOVED", name, nil, `define {name} was removed`))
			continue
		end
		local oldEntries, newEntries = byPath(before), byPath(after)
		local paths: { [string]: boolean } = {}
		for path in oldEntries do
			paths[path] = true
		end
		for path in newEntries do
			paths[path] = true
		end
		for _, path in sortedNames(paths) do
			local a, b = oldEntries[path], newEntries[path]
			local full = `{name}.{path}`
			if a == nil then
				table.insert(
					out,
					finding("Info", "ENTRY_ADDED", name, path, `{full} is new ({b.Kind}, {bytesText(b)})`)
				)
			elseif b == nil then
				table.insert(out, finding("Info", "ENTRY_REMOVED", name, path, `{full} was removed`))
			else
				local changes: { string } = {}
				if a.Kind ~= b.Kind then
					table.insert(changes, `kind {a.Kind} -> {b.Kind}`)
				end
				if a.Delivery ~= b.Delivery then
					table.insert(changes, `delivery {a.Delivery} -> {b.Delivery}`)
				end
				if a.Schema ~= b.Schema then
					table.insert(changes, `schema {a.Schema} -> {b.Schema}`)
				end
				if #changes > 0 then
					table.insert(
						out,
						finding(
							"Warn",
							"LAYOUT_CHANGE",
							name,
							path,
							`{full} changed its wire layout ({table.concat(changes, "; ")}); this breaks anything persisted or sent across servers`
						)
					)
				end
				local grewMax = a.MaxBytes ~= nil and (b.MaxBytes == nil or b.MaxBytes - a.MaxBytes >= growthBytes)
				local grewMin = b.MinBytes - a.MinBytes >= growthBytes
				if grewMax or grewMin then
					table.insert(
						out,
						finding(
							growthSeverity,
							"SIZE_GROWTH",
							name,
							path,
							`{full} grew from {bytesText(a)} to {bytesText(b)}`
						)
					)
				end
			end
		end
	end
	return out
end

--- Lists the layout changes that `signet lock` refuses to write without --accept.
function Check.Breaking(old: LockFile, new: LockFile): { Finding }
	local out: { Finding } = {}
	for _, item in Check.Diff(old, new, nil) do
		if item.Code == "LAYOUT_CHANGE" then
			table.insert(out, item)
		end
	end
	return out
end

local function realmDivergence(server: LockFile, client: LockFile, out: { Finding })
	if Json.Encode(server) == Json.Encode(client) then
		return
	end
	local names: { [string]: boolean } = {}
	for name in server.Defines do
		names[name] = true
	end
	for name in client.Defines do
		names[name] = true
	end
	local reported = false
	for _, name in sortedNames(names) do
		local s, c = server.Defines[name], client.Defines[name]
		local message: string? = nil
		if s == nil then
			message = `define {name} exists only when loaded as the client`
		elseif c == nil then
			message = `define {name} exists only when loaded as the server`
		elseif Json.Encode(s) ~= Json.Encode(c) then
			local paths: { string } = {}
			local se, ce = byPath(s), byPath(c)
			for path, entry in se do
				if ce[path] == nil or Json.Encode(entry) ~= Json.Encode(ce[path]) then
					table.insert(paths, path)
				end
			end
			for path in ce do
				if se[path] == nil then
					table.insert(paths, path)
				end
			end
			table.sort(paths)
			message = `define {name} differs between the server and client realms ({if #paths > 0
				then table.concat(paths, ", ")
				else "hash"}); the runtime would fail closed with SCHEMA_MISMATCH. Look for realm checks (RunService:IsServer()) inside the definitions`
		end
		if message then
			reported = true
			table.insert(out, finding("Fail", "REALM_DIVERGENCE", name, nil, message))
		end
	end
	if not reported then
		table.insert(out, finding("Fail", "REALM_DIVERGENCE", nil, nil, "the lockfile header differs between realms"))
	end
end

local IDENT = "^[%a_][%w_]*$"

-- Writes field paths as Schema/Node.FieldPath does, such as `a.b` and `a["odd key"]`.
local function fieldPath(path: string, key: string): string
	if string.match(key, IDENT) then
		return if path == "" then key else `{path}.{key}`
	end
	return `{path}[{string.format("%q", key)}]`
end

-- Walks a schema like Schema/Node.Walk, but only into kinds that can hold an Instance
-- or a length. Numeric components hold neither.
local function walk(node: Model.Node, path: string, visit: (node: Model.Node, path: string) -> ())
	visit(node, path)
	local kind = node.Kind
	if kind == "Struct" then
		for _, key in node.FieldOrder or {} do
			walk((node.Fields :: { [string]: Model.Node })[key], fieldPath(path, key), visit)
		end
	elseif kind == "Array" then
		walk(node.Item :: Model.Node, `{path}[]`, visit)
	elseif kind == "Map" then
		walk(node.Key :: Model.Node, `{path}[key]`, visit)
		walk(node.Value :: Model.Node, `{path}[value]`, visit)
	elseif kind == "Set" then
		walk(node.Key :: Model.Node, `{path}[key]`, visit)
	elseif kind == "Optional" or kind == "Clamp" or kind == "Wrap" then
		walk(node.Inner :: Model.Node, path, visit)
	elseif kind == "Either" then
		walk(node.A :: Model.Node, `{path}.A`, visit)
		walk(node.B :: Model.Node, `{path}.B`, visit)
	elseif kind == "Result" then
		walk(node.Ok :: Model.Node, `{path}.Value`, visit)
		walk(node.Err :: Model.Node, `{path}.Error`, visit)
	elseif kind == "Variant" then
		for _, name in node.CaseOrder or {} do
			walk((node.Cases :: { [string]: Model.Node })[name], fieldPath(path, name), visit)
		end
	end
end

local function eachClientNode(member: Model.Member, visit: (node: Model.Node, field: string) -> ())
	local kind = member.Kind
	local single: Model.Node?
	if kind == "ToServer" or kind == "Duplex" then
		single = member.Schema
	elseif kind == "Call" then
		single = member.RequestSchema
	elseif kind == "CallClient" then
		single = member.ResponseSchema
	else
		return
	end
	if member.Tuple and kind ~= "CallClient" then
		for i, arg in member.Args or {} do
			walk(arg, "", function(node: Model.Node, path: string)
				local sep = if path == "" or string.sub(path, 1, 1) == "[" then "" else "."
				visit(node, `[{i}]{sep}{path}`)
			end)
		end
	elseif single ~= nil then
		walk(single, "", visit)
	end
end

--- Reports the warnings Net.Debug.Audit can find from definitions alone, in member
--- order.
function Check.Security(defines: { Define }): { Finding }
	local out: { Finding } = {}
	for _, define in defines do
		for _, member in define.Members do
			local opts = member.Options
			local function report(code: string, field: string, message: string)
				local text = if field == "" then message else `field {field}: {message}`
				local item = finding("Warn", code, define.Name, member.Path, text)
				item.Field = if field == "" then nil else field
				table.insert(out, item)
			end
			if member.Kind == "Call" and opts.RatePreset == "Economy" and not opts.Idempotent then
				report(
					"SECURITY_ECONOMY_NOT_IDEMPOTENT",
					"",
					"an Economy call that is not Idempotent runs again on a retry or replay: set Idempotent = true and pass InvokeOptions.Key"
				)
			end
			if opts.AllowUnknown then
				report(
					"SECURITY_ALLOW_UNKNOWN",
					"",
					"t.Unknown takes any plain value from a client: prefer a real schema"
				)
			end
			if opts.AllowCustom then
				report(
					"SECURITY_ALLOW_CUSTOM",
					"",
					"a t.Custom Read runs your code on attacker bytes: bound what it reads"
				)
			end
			eachClientNode(member, function(node: Model.Node, field: string)
				local kind = node.Kind
				local policy = node.Policy
				if
					kind == "Instance"
					or kind == "AnyInstance"
					-- Of an InstanceHandle from a client, only the class is checked.
					or kind == "Handle"
					or (kind == "Ref" and (policy == nil or (policy.Within == nil and policy.Owner == nil)))
				then
					report(
						"SECURITY_OPEN_INSTANCE",
						field,
						'a client can name any Instance here: use t.Ref(class, { Owner = "Self" }) or { Within = folder } (also in place of a client-sent t.Handle), or a server-issued id'
					)
				end
				if node.LengthDefaulted then
					report(
						"SECURITY_DEFAULT_MAX",
						field,
						`a client-sent {kind} at its default max ({node.MaxLength or "?"}): give it an explicit max`
					)
				end
			end)
		end
	end
	return out
end

--- Runs every rule. `Failed` is true when any finding is a Fail.
function Check.Run(input: Input): Result
	local out: { Finding } = {}
	realmDivergence(input.Server, input.Client, out)

	for _, define in input.Defines do
		local lockDefine = input.Server.Defines[define.Name]
		local entries = if lockDefine then byPath(lockDefine) else {}
		for _, member in define.Members do
			local entry = entries[member.Path]
			if entry and entry.DatagramFit == false and not member.Options.Chunk then
				local chunk = if member.Kind == "ToClient" and member.Options.Delivery == "Unreliable"
					then ", set Chunk = true on an array payload,"
					else ""
				table.insert(
					out,
					finding(
						"Fail",
						"DATAGRAM_FIT",
						define.Name,
						member.Path,
						`{member.FullName} ({member.Options.Delivery}) can encode to {bytesText(entry)}, which cannot fit one datagram. Lower its bounds{chunk} or use Delivery = "Reliable"`
					)
				)
			end
		end
		if define.Units > input.BudgetUnits then
			table.insert(
				out,
				finding(
					"Warn",
					"BUDGET_UNITS",
					define.Name,
					nil,
					`define {define.Name} uses {define.Units} solver units (budget {input.BudgetUnits}: structs + 4 x tuples); split it by feature or generate static types with signet types --luau`
				)
			)
		end
	end

	local committed = input.Committed
	local lockPath = input.LockPath or "signet.lock.json"
	if committed == nil then
		table.insert(out, finding("Fail", "LOCK_MISSING", nil, nil, `no {lockPath}: run \`signet lock\` and commit it`))
	elseif Json.Encode(committed) ~= Json.Encode(input.Server) then
		table.insert(
			out,
			finding("Fail", "LOCK_STALE", nil, nil, `{lockPath} is stale: run \`signet lock\` and commit the diff`)
		)
		for _, item in Check.Diff(committed, input.Server, input.Options) do
			table.insert(out, item)
		end
	end

	local hashes: { [string]: string } = {}
	for _, define in input.Defines do
		hashes[define.Name] = define.HashHex
	end
	for _, file in input.Types or {} do
		local expected = hashes[file.Define]
		if expected == nil then
			continue
		elseif file.Hash ~= expected then
			table.insert(
				out,
				finding(
					"Fail",
					"TYPES_STALE",
					file.Define,
					nil,
					`{file.File} has DefineHash {file.Hash or "(none)"} but {file.Define} hashes to {expected}: run \`signet types --luau\` and commit the result`
				)
			)
		elseif not file.Current then
			table.insert(
				out,
				finding(
					"Warn",
					"TYPES_OUTDATED",
					file.Define,
					nil,
					`{file.File} matches the define hash but not the current generator output: regenerate it with \`signet types --luau\``
				)
			)
		end
	end

	for _, item in Check.Security(input.Defines) do
		table.insert(out, item)
	end

	local failed = false
	for _, item in out do
		if item.Severity == "Fail" then
			failed = true
		end
	end
	return { Findings = out, Failed = failed }
end

--- Formats each finding on its own line, as in "FAIL LOCK_STALE Combat.Hit: message".
function Check.Format(findings: { Finding }): { string }
	local lines: { string } = {}
	for _, item in findings do
		local where = if item.Define and item.Path
			then ` {item.Define}.{item.Path}`
			elseif item.Define then ` {item.Define}`
			else ""
		table.insert(lines, `{string.upper(item.Severity)} {item.Code}{where}: {item.Message}`)
	end
	return lines
end

return Check
