--!strict
-- Encodes lockfiles with sorted keys so identical definitions produce identical files.

local Json = {}

local ARRAY_MARKER = table.freeze({})

--- Marks `t` as an array so an empty list encodes as "[]" even when it has no keys.
function Json.Array<T>(t: { T }): { T }
	return setmetatable(t, { __metatable = ARRAY_MARKER }) :: any
end

local function isArray(t: { [any]: any }): boolean
	if getmetatable(t) == ARRAY_MARKER then
		return true
	end
	local n = #t
	if n == 0 then
		return false
	end
	local count = 0
	for key in t do
		if type(key) ~= "number" or key < 1 or key > n or key % 1 ~= 0 then
			return false
		end
		count += 1
	end
	return count == n
end

local ESCAPES: { [string]: string } = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local function encodeString(s: string): string
	local escaped = string.gsub(s, '[%c"\\]', function(c: string): string
		return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
	end)
	return '"' .. escaped .. '"'
end

local function encodeNumber(n: number, path: string): string
	if n ~= n or n == math.huge or n == -math.huge then
		error(`Signet: cannot encode non-finite number at {path} as JSON`, 0)
	end
	if n % 1 == 0 and math.abs(n) < 2 ^ 53 then
		return string.format("%d", n)
	end
	return string.format("%.17g", n)
end

local function sortedKeys(t: { [any]: any }, path: string): { string }
	local keys: { string } = {}
	for key in t do
		if type(key) ~= "string" then
			error(`Signet: JSON object keys must be strings, got {typeof(key)} at {path}`, 0)
		end
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

local function encode(value: any, indent: string, path: string, out: { string })
	local kind = type(value)
	if kind == "string" then
		table.insert(out, encodeString(value))
	elseif kind == "number" then
		table.insert(out, encodeNumber(value, path))
	elseif kind == "boolean" then
		table.insert(out, if value then "true" else "false")
	elseif kind == "table" then
		local inner = indent .. "  "
		if isArray(value) then
			if #value == 0 then
				table.insert(out, "[]")
				return
			end
			table.insert(out, "[\n")
			for i, item in value do
				table.insert(out, inner)
				encode(item, inner, `{path}[{i}]`, out)
				table.insert(out, if i < #value then ",\n" else "\n")
			end
			table.insert(out, indent .. "]")
		else
			local keys = sortedKeys(value, path)
			if #keys == 0 then
				table.insert(out, "{}")
				return
			end
			table.insert(out, "{\n")
			for i, key in keys do
				table.insert(out, inner .. encodeString(key) .. ": ")
				encode(value[key], inner, `{path}.{key}`, out)
				table.insert(out, if i < #keys then ",\n" else "\n")
			end
			table.insert(out, indent .. "}")
		end
	else
		error(`Signet: cannot encode {kind} at {path} as JSON`, 0)
	end
end

--- Encodes `value` as sorted, indented JSON with a trailing newline. Throws on values
--- JSON cannot hold.
function Json.Encode(value: any): string
	local out: { string } = {}
	encode(value, "", "$", out)
	table.insert(out, "\n")
	return table.concat(out)
end

return Json
