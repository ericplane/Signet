--!strict
-- Recovers tuple parameter names from definition source when runtime records omit them.

local Scan = {}

--- Removes comments and leaves strings alone. It assumes that no string contains a
--- signature.
function Scan.StripComments(source: string): string
	local out: { string } = {}
	local i, n = 1, #source
	while i <= n do
		local c = string.sub(source, i, i)
		if c == "-" and string.sub(source, i + 1, i + 1) == "-" then
			local eqs = string.match(source, "^%[(=*)%[", i + 2)
			if eqs then
				local _, finish = string.find(source, "]" .. eqs .. "]", i + 4 + #eqs, true)
				i = if finish then finish + 1 else n + 1
			else
				local newline = string.find(source, "\n", i, true)
				i = if newline then newline else n + 1
			end
		elseif c == '"' or c == "'" or c == "`" then
			local j = i + 1
			while j <= n do
				local d = string.sub(source, j, j)
				if d == "\\" then
					j += 2
				elseif d == c then
					break
				else
					j += 1
				end
			end
			table.insert(out, string.sub(source, i, j))
			i = j + 1
		else
			table.insert(out, c)
			i += 1
		end
	end
	return table.concat(out)
end

--- Returns parameter names in order from a list such as "player: Player, slot: number,
--- ...". Skips `...` and unnamed entries.
function Scan.Params(list: string): { string }
	local names: { string } = {}
	local depth = 0
	local start = 1
	local function take(piece: string)
		local name = string.match(piece, "^%s*([%a_][%w_]*)")
		if name then
			table.insert(names, name)
		end
	end
	for i = 1, #list do
		local c = string.sub(list, i, i)
		if c == "(" or c == "{" or c == "[" or c == "<" then
			depth += 1
		elseif c == ")" or c == "}" or c == "]" or (c == ">" and string.sub(list, i - 1, i - 1) ~= "-") then
			depth -= 1
		elseif c == "," and depth == 0 then
			take(string.sub(list, start, i - 1))
			start = i + 1
		end
	end
	take(string.sub(list, start))
	return names
end

--- Returns the text inside the balanced parentheses starting at `open` and the index
--- after the closing parenthesis.
function Scan.Balanced(source: string, open: number): (string?, number)
	local depth = 0
	for i = open, #source do
		local c = string.sub(source, i, i)
		if c == "(" then
			depth += 1
		elseif c == ")" then
			depth -= 1
			if depth == 0 then
				return string.sub(source, open + 1, i - 1), i + 1
			end
		end
	end
	return nil, #source + 1
end

--- Maps each curried tuple constructor's member name to its signature parameter names.
function Scan.SignatureParams(source: string): { [string]: { string } }
	local code = Scan.StripComments(source)
	local found: { [string]: { string } } = {}
	local ambiguous: { [string]: boolean } = {}
	for name, open in string.gmatch(code, "([%a_][%w_]*)%s*=%s*[%a_][%w_%.]*Args%s*%(%s*function%s*()%(") do
		-- The position capture `open` is a number at runtime even though gmatch types
		-- it as a string.
		local list = Scan.Balanced(code, (open :: any) :: number)
		if list then
			local params = Scan.Params(list)
			local previous = found[name]
			if previous and table.concat(previous, ",") ~= table.concat(params, ",") then
				ambiguous[name] = true
			end
			found[name] = params
		end
	end
	for name in ambiguous do
		found[name] = nil
	end
	return found
end

--- Searches the sources in order and returns the first callback's parameter names after
--- `pattern`.
function Scan.CallbackParams(sources: { string }, pattern: string): { string }?
	for _, source in sources do
		local code = Scan.StripComments(source)
		local _, finish = string.find(code, pattern .. "function%s*%(")
		if finish then
			local list = Scan.Balanced(code, finish)
			if list then
				return Scan.Params(list)
			end
		end
	end
	return nil
end

--- Escapes a name for use inside a Lua pattern.
function Scan.Escape(name: string): string
	return (string.gsub(name, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

return Scan
