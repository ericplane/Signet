--!strict
-- Rewrites Roblox syntax the pinned Lune parser cannot read, preserving source line
-- numbers.

local Prepass = {}

local function isNameStart(c: string): boolean
	return string.match(c, "^[%a_]$") ~= nil
end

local function isNameChar(c: string): boolean
	return string.match(c, "^[%w_]$") ~= nil
end

-- Counts the equals signs in the long-bracket opener at `i`. The level is zero for [[
-- and two for [==[. No opener gives nil.
local function longBracketLevel(source: string, i: number): number?
	if string.sub(source, i, i) ~= "[" then
		return nil
	end
	local j = i + 1
	while string.sub(source, j, j) == "=" do
		j += 1
	end
	if string.sub(source, j, j) == "[" then
		return j - i - 1
	end
	return nil
end

-- Returns the position after the long bracket that opens
-- at `i` with `level` equals signs.
local function skipLongBracket(source: string, i: number, level: number): number
	local closer = "]" .. string.rep("=", level) .. "]"
	local _, finish = string.find(source, closer, i + level + 2, true)
	return if finish then finish + 1 else #source + 1
end

-- Returns the position after the single- or double-quoted string at `i`.
local function skipQuoted(source: string, i: number): number
	local quote = string.sub(source, i, i)
	local j = i + 1
	local n = #source
	while j <= n do
		local c = string.sub(source, j, j)
		if c == "\\" then
			j += 2
		elseif c == quote or c == "\n" then
			return j + 1
		else
			j += 1
		end
	end
	return j
end

-- Returns the position after the comment at `i`.
local function skipComment(source: string, i: number): number
	local level = longBracketLevel(source, i + 2)
	if level then
		return skipLongBracket(source, i + 2, level)
	end
	local newline = string.find(source, "\n", i + 2, true)
	return if newline then newline else #source + 1
end

-- A nil replacement blanks the range but keeps its newlines.
type Edit = { From: number, To: number, Text: string? }

-- The scanner and interpolated string reader call each other.
local skipInterpolated: (source: string, i: number, edits: { Edit }) -> number
local skipTypeArguments: (source: string, i: number) -> number?

-- An interpolation ends at its matching brace, even
-- when it contains nested expressions.
local function scan(source: string, i: number, inHole: boolean, edits: { Edit }): number
	local n = #source
	local braceDepth = 0
	-- The last significant token and, for a name, its spelling.
	local prevKind, prevText = "other", ""
	while i <= n do
		local c = string.sub(source, i, i)
		if c == "-" and string.sub(source, i + 1, i + 1) == "-" then
			i = skipComment(source, i)
		elseif c == '"' or c == "'" then
			i = skipQuoted(source, i)
			prevKind = "other"
		elseif c == "`" then
			i = skipInterpolated(source, i, edits)
			prevKind = "other"
		elseif c == "[" and longBracketLevel(source, i) then
			i = skipLongBracket(source, i, longBracketLevel(source, i) :: number)
			prevKind = "other"
		elseif isNameStart(c) then
			local j = i
			while j <= n and isNameChar(string.sub(source, j, j)) do
				j += 1
			end
			local word = string.sub(source, i, j - 1)
			if word == "const" and prevKind ~= "." and not (prevKind == "name" and prevText == "local") then
				-- Only `const NAME` declares a constant. `const = 1`, `x.const` and
				-- `local const` stay as they are.
				local k = j
				while k <= n and string.match(string.sub(source, k, k), "^%s$") do
					k += 1
				end
				if k > j and isNameStart(string.sub(source, k, k)) then
					table.insert(edits, { From = i, To = j - 1, Text = "local" })
				end
			end
			prevKind, prevText = "name", word
			i = j
		elseif
			c == "<"
			and string.sub(source, i + 1, i + 1) == "<"
			and (prevKind == "name" or prevKind == ")" or prevKind == "]")
		then
			local finish = skipTypeArguments(source, i + 2)
			if finish then
				table.insert(edits, { From = i, To = finish })
				i = finish + 1
				-- The call target stays the previous token, so that `f<<A>>(x)` still
				-- reads as a call.
			else
				i += 2
				prevKind = "other"
			end
		elseif c == "{" then
			braceDepth += 1
			prevKind = "other"
			i += 1
		elseif c == "}" then
			if inHole and braceDepth == 0 then
				return i + 1
			end
			braceDepth -= 1
			prevKind = "other"
			i += 1
		elseif string.match(c, "^%s$") then
			i += 1
		else
			prevKind = if c == ")" or c == "]" or c == "." or c == ":" then c else "other"
			-- A method or field name after ":" or "." must still count as a name.
			if c == "." and string.sub(source, i + 1, i + 1) == "." then
				prevKind = "other" -- concatenation or varargs
			end
			i += 1
		end
	end
	return i
end

-- Returns the position after the interpolated string at `i`. Expressions inside its
-- braces are scanned as code.
function skipInterpolated(source: string, i: number, edits: { Edit }): number
	local n = #source
	local j = i + 1
	while j <= n do
		local c = string.sub(source, j, j)
		if c == "\\" then
			j += 2
		elseif c == "`" then
			return j + 1
		elseif c == "{" then
			j = scan(source, j + 1, true, edits)
		else
			j += 1
		end
	end
	return j
end

-- Starting just after "<<", returns the index of the
-- last ">" in the matching ">>", or nil.
function skipTypeArguments(source: string, i: number): number?
	local n = #source
	local depth = 0
	while i <= n do
		local c = string.sub(source, i, i)
		if c == "-" and string.sub(source, i + 1, i + 1) == ">" then
			i += 2 -- function-type arrow
		elseif c == '"' or c == "'" then
			i = skipQuoted(source, i)
		elseif c == "<" then
			depth += 1
			i += 1
		elseif c == ">" then
			if depth > 0 then
				depth -= 1
				i += 1
			elseif string.sub(source, i + 1, i + 1) == ">" then
				return i + 1
			else
				return nil -- unmatched closing angle bracket
			end
		elseif c == ";" or c == "=" then
			-- Type arguments cannot contain statements or assignments.
			return nil
		else
			i += 1
		end
	end
	return nil
end

--- Applies the pre-pass. Returns the rewritten source and the number of rewrites made.
function Prepass.Apply(source: string): (string, number)
	local edits: { Edit } = {}
	scan(source, 1, false, edits)
	if #edits == 0 then
		return source, 0
	end
	table.sort(edits, function(a: Edit, b: Edit): boolean
		return a.From < b.From
	end)
	local parts: { string } = {}
	local cursor = 1
	for _, edit in edits do
		table.insert(parts, string.sub(source, cursor, edit.From - 1))
		local text = edit.Text
		if text then
			table.insert(parts, text)
		else
			-- Preserve newlines so diagnostics still point to the source lines.
			table.insert(parts, (string.gsub(string.sub(source, edit.From, edit.To), "[^\n]", " ")))
		end
		cursor = edit.To + 1
	end
	table.insert(parts, string.sub(source, cursor))
	return table.concat(parts), #edits
end

return Prepass
