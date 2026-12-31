--!strict
-- Rewrites arithmetic operations as emulator hooks for the crypto checks.

local Xform = {}

export type Site = { file: string, line: number, op: string }

local KEYWORDS = {}
for _, k in
	{
		"and",
		"break",
		"do",
		"else",
		"elseif",
		"end",
		"false",
		"for",
		"function",
		"if",
		"in",
		"local",
		"nil",
		"not",
		"or",
		"repeat",
		"return",
		"then",
		"true",
		"until",
		"while",
	}
do
	KEYWORDS[k] = true
end

-- Try the longest operators first so a prefix cannot take their place.
local OPS = {
	"...",
	"//=",
	"..=",
	"==",
	"~=",
	"<=",
	">=",
	"+=",
	"-=",
	"*=",
	"/=",
	"%=",
	"^=",
	"//",
	"..",
	"::",
	"->",
	"+",
	"-",
	"*",
	"/",
	"%",
	"^",
	"#",
	"<",
	">",
	"=",
	"(",
	")",
	"{",
	"}",
	"[",
	"]",
	";",
	":",
	",",
	".",
	"?",
	"|",
	"&",
	"@",
}

type Tok = { k: string, v: string, pre: string, line: number }

local function tokenize(src: string): { Tok }
	local toks: { Tok } = {}
	local i, n, line = 1, #src, 1
	local function countNl(s: string)
		local _, c = string.gsub(s, "\n", "")
		line += c
	end
	while true do
		local start = i
		while i <= n do
			local c = string.sub(src, i, i)
			if c == " " or c == "\t" or c == "\r" or c == "\n" then
				i += 1
			elseif string.sub(src, i, i + 1) == "--" then
				local eqs = string.match(src, "^%[(=*)%[", i + 2)
				if eqs then
					local close = "]" .. eqs .. "]"
					local e = string.find(src, close, i + 4 + #eqs, true)
					assert(e, "unterminated long comment")
					i = e + #close
				else
					local e = string.find(src, "\n", i, true)
					i = if e then e else n + 1
				end
			else
				break
			end
		end
		local pre = string.sub(src, start, i - 1)
		local tokLine = line
		countNl(pre)
		tokLine = line
		if i > n then
			table.insert(toks, { k = "eof", v = "", pre = pre, line = tokLine })
			break
		end
		local c = string.sub(src, i, i)
		local v: string, k: string
		if string.match(c, "[%a_]") then
			v = string.match(src, "^[%w_]+", i) :: string
			k = if KEYWORDS[v] then "kw" else "name"
		elseif string.match(c, "%d") or (c == "." and string.match(src, "^%.%d", i)) then
			if string.match(src, "^0[xXbB]", i) then
				v = string.match(src, "^0[xXbB][%x_]+", i) :: string
			else
				v = string.match(src, "^[%d_]*%.?[%d_]*", i) :: string
				local ex = string.match(src, "^[eE][%+%-]?%d+", i + #v)
				if ex then
					v ..= ex
				end
			end
			k = "num"
		elseif c == '"' or c == "'" then
			local j = i + 1
			while true do
				local d = string.sub(src, j, j)
				assert(d ~= "", "unterminated string")
				if d == "\\" then
					j += 2
				elseif d == c then
					break
				else
					j += 1
				end
			end
			v = string.sub(src, i, j)
			k = "str"
		elseif c == "`" then
			local j, depth = i + 1, 0
			while true do
				local d = string.sub(src, j, j)
				assert(d ~= "", "unterminated interpolated string")
				if d == "\\" then
					j += 2
				elseif d == "{" then
					depth += 1
					j += 1
				elseif d == "}" then
					depth -= 1
					j += 1
				elseif d == "`" and depth == 0 then
					break
				else
					j += 1
				end
			end
			v = string.sub(src, i, j)
			k = "str"
		elseif c == "[" and string.match(src, "^%[=*%[", i) then
			local eqs = string.match(src, "^%[(=*)%[", i) :: string
			local close = "]" .. eqs .. "]"
			local e = string.find(src, close, i + 2 + #eqs, true)
			assert(e, "unterminated long string")
			v = string.sub(src, i, e + #close - 1)
			k = "str"
		else
			for _, op in OPS do
				if string.sub(src, i, i + #op - 1) == op then
					v = op
					break
				end
			end
			assert(v, "bad char '" .. c .. "' at line " .. line)
			k = "op"
		end
		i += #v
		countNl(v)
		table.insert(toks, { k = k, v = v, pre = pre, line = tokLine })
	end
	return toks
end

local ARITH = {
	["+"] = "__ADD",
	["-"] = "__SUB",
	["*"] = "__MUL",
	["/"] = "__DIV",
	["//"] = "__IDIV",
	["%"] = "__MOD",
	["^"] = "__POW",
}
local BIN: { [string]: { number } } = {
	["+"] = { 6, 6 },
	["-"] = { 6, 6 },
	["*"] = { 7, 7 },
	["/"] = { 7, 7 },
	["//"] = { 7, 7 },
	["%"] = { 7, 7 },
	["^"] = { 10, 9 },
	[".."] = { 5, 4 },
	["=="] = { 3, 3 },
	["~="] = { 3, 3 },
	["<"] = { 3, 3 },
	["<="] = { 3, 3 },
	[">"] = { 3, 3 },
	[">="] = { 3, 3 },
	["and"] = { 2, 2 },
	["or"] = { 1, 1 },
}
local UNARY = 8
local COMPOUND = { ["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/", ["//="] = "//", ["%="] = "%" }
local SHIMS = { math = "__MATH", bit32 = "__B32", buffer = "__BUF" }

type Info = { const: boolean?, mul: { string }?, mulSite: number? }

-- Strip leading whitespace and comments before reusing
-- the text of an assignment target.
local function stripLead(s: string): string
	while true do
		local t = string.gsub(s, "^%s+", "")
		if string.sub(t, 1, 2) == "--" then
			local eqs = string.match(t, "^%-%-%[(=*)%[")
			if eqs then
				local close = "]" .. eqs .. "]"
				local e = string.find(t, close, 1, true) :: number
				t = string.sub(t, e + #close)
			else
				local e = string.find(t, "\n", 1, true)
				t = if e then string.sub(t, e + 1) else ""
			end
			s = t
		else
			return t
		end
	end
end

-- Module transformation -------------------------------------------------------

--- Transforms one module and appends each new site to
--- the shared registry indexed by id.
function Xform.transform(src: string, file: string, sites: { Site }): string
	local toks = tokenize(src)
	local p = 1

	-- Only replace the globals math, bit32 and buffer. A name after a dot or colon
	-- belongs to a field or method.
	for idx, t in toks do
		if t.k == "name" and SHIMS[t.v] then
			local nxt = toks[idx + 1]
			local prev = toks[idx - 1]
			if
				nxt
				and nxt.k == "op"
				and nxt.v == "."
				and not (prev and prev.k == "op" and (prev.v == "." or prev.v == ":"))
			then
				t.v = SHIMS[t.v]
			end
		end
	end

	local function T(): Tok
		return toks[p]
	end
	local function adv(): Tok
		local t = toks[p]
		p += 1
		return t
	end
	local function txt(t: Tok): string
		return t.pre .. t.v
	end
	local function nl(t: Tok): string
		local _, c = string.gsub(t.pre .. t.v, "\n", "")
		return if c > 0 then string.rep("\n", c) else " "
	end
	local function isOp(v: string): boolean
		local t = toks[p]
		return t.k == "op" and t.v == v
	end
	local function isKw(v: string): boolean
		local t = toks[p]
		return t.k == "kw" and t.v == v
	end
	local function fail(msg: string): never
		local t = toks[p]
		error(string.format("xform %s:%d near '%s': %s", file, t.line, t.v, msg))
	end
	local function eatOp(v: string): string
		if not isOp(v) then
			fail("expected '" .. v .. "'")
		end
		return txt(adv())
	end
	local function eatKw(v: string): string
		if not isKw(v) then
			fail("expected '" .. v .. "'")
		end
		return txt(adv())
	end
	local function eatName(): string
		if T().k ~= "name" then
			fail("expected name")
		end
		return txt(adv())
	end
	local function newSite(op: string, line: number): number
		table.insert(sites, { file = file, line = line, op = op })
		return #sites
	end

	local function skipBalanced(open: string, close: string): string
		local s = nl(adv())
		local depth = 1
		while depth > 0 do
			local t = adv()
			if t.k == "eof" then
				fail("unbalanced " .. open)
			end
			if t.k == "op" then
				if t.v == open then
					depth += 1
				elseif t.v == close then
					depth -= 1
				end
			end
			s ..= nl(t)
		end
		return s
	end

	local function skipType(): string
		local s = ""
		if isOp("|") or isOp("&") then
			s ..= nl(adv())
		end
		while true do
			local t = T()
			if t.k == "op" and t.v == "(" then
				s ..= skipBalanced("(", ")")
				if isOp("->") then
					s ..= nl(adv())
					s ..= skipType()
				end
			elseif t.k == "op" and t.v == "{" then
				s ..= skipBalanced("{", "}")
			elseif t.k == "op" and t.v == "<" then
				s ..= skipBalanced("<", ">")
				continue
			elseif t.k == "op" and t.v == "..." then
				s ..= nl(adv())
				s ..= skipType()
				return s
			elseif t.k == "name" or (t.k == "kw" and (t.v == "nil" or t.v == "true" or t.v == "false")) then
				s ..= nl(adv())
				if t.v == "typeof" and isOp("(") then
					s ..= skipBalanced("(", ")")
				else
					while isOp(".") do
						s ..= nl(adv())
						s ..= nl(adv())
					end
					if isOp("<") then
						s ..= skipBalanced("<", ">")
					end
				end
			elseif t.k == "str" then
				s ..= nl(adv())
			else
				fail("cannot parse type")
			end
			while isOp("?") do
				s ..= nl(adv())
			end
			if isOp("|") or isOp("&") then
				s ..= nl(adv())
			else
				break
			end
		end
		return s
	end

	local expr: () -> (string, Info)
	local block: () -> string

	-- Expressions -------------------------------------------------------------

	local function exprList(): string
		local s = (expr())
		while isOp(",") do
			s ..= txt(adv())
			s ..= (expr())
		end
		return s
	end

	local function funcBody(): string
		local s = ""
		if isOp("<") then
			s ..= skipBalanced("<", ">")
		end
		s ..= eatOp("(")
		while not isOp(")") do
			if isOp("...") then
				s ..= txt(adv())
			else
				s ..= eatName()
			end
			if isOp(":") then
				s ..= nl(adv())
				s ..= skipType()
			end
			if isOp(",") then
				s ..= txt(adv())
			end
		end
		s ..= eatOp(")")
		if isOp(":") then
			s ..= nl(adv())
			s ..= skipType()
		end
		s ..= block()
		s ..= eatKw("end")
		return s
	end

	local function tableCons(): string
		local s = eatOp("{")
		while not isOp("}") do
			if isOp("[") then
				s ..= txt(adv())
				s ..= (expr())
				s ..= eatOp("]")
				s ..= eatOp("=")
				s ..= (expr())
			elseif T().k == "name" and toks[p + 1].k == "op" and toks[p + 1].v == "=" then
				s ..= txt(adv())
				s ..= txt(adv())
				s ..= (expr())
			else
				s ..= (expr())
			end
			if isOp(",") or isOp(";") then
				s ..= txt(adv())
			end
		end
		s ..= eatOp("}")
		return s
	end

	local function callArgs(): string
		if isOp("(") then
			local s = txt(adv())
			if not isOp(")") then
				s ..= exprList()
			end
			return s .. eatOp(")")
		elseif isOp("{") then
			return tableCons()
		elseif T().k == "str" then
			return txt(adv())
		end
		return fail("expected call arguments")
	end

	local function suffixedExp(): (string, Info)
		local s: string
		local info: Info = {}
		if T().k == "name" then
			s = txt(adv())
		elseif isOp("(") then
			local open = txt(adv())
			local inner, ii = expr()
			s = open .. inner .. eatOp(")")
			-- Parentheses preserve both constant expressions and products.
			info = ii
		else
			return fail("unexpected token in expression")
		end
		while true do
			if isOp(".") then
				s ..= txt(adv()) .. eatName()
				info = {}
			elseif isOp("[") then
				s ..= txt(adv())
				s ..= (expr())
				s ..= eatOp("]")
				info = {}
			elseif isOp(":") then
				s ..= txt(adv()) .. eatName()
				s ..= callArgs()
				info = {}
			elseif isOp("(") or isOp("{") or T().k == "str" then
				s ..= callArgs()
				info = {}
			else
				break
			end
		end
		return s, info
	end

	local function simpleExp(): (string, Info)
		local t = T()
		local s: string
		local info: Info = {}
		if t.k == "num" then
			s = txt(adv())
			info = { const = true }
		elseif
			t.k == "str"
			or (t.k == "kw" and (t.v == "nil" or t.v == "true" or t.v == "false"))
			or (t.k == "op" and t.v == "...")
		then
			s = txt(adv())
		elseif t.k == "op" and t.v == "{" then
			s = tableCons()
		elseif t.k == "kw" and t.v == "function" then
			s = txt(adv()) .. funcBody()
		elseif t.k == "kw" and t.v == "if" then
			s = txt(adv()) .. (expr()) .. eatKw("then") .. (expr())
			while isKw("elseif") do
				s ..= txt(adv()) .. (expr()) .. eatKw("then") .. (expr())
			end
			s ..= eatKw("else") .. (expr())
		else
			s, info = suffixedExp()
		end
		if isOp("::") then
			s ..= nl(adv())
			s ..= skipType()
		end
		return s, info
	end

	local function subExpr(limit: number): (string, Info)
		local t = T()
		local s: string
		local info: Info
		if (t.k == "kw" and t.v == "not") or (t.k == "op" and (t.v == "-" or t.v == "#")) then
			adv()
			local e, ei = subExpr(UNARY)
			s = t.pre .. t.v .. " " .. e
			info = { const = (t.v == "-" and ei.const) or nil }
		else
			s, info = simpleExp()
		end
		while true do
			local op = T()
			local pri = (op.k == "op" or (op.k == "kw" and (op.v == "and" or op.v == "or"))) and BIN[op.v]
			if not pri or pri[1] <= limit then
				break
			end
			adv()
			local rhs, rinfo = subExpr(pri[2])
			local hook = ARITH[op.v]
			if hook and not (info.const and rinfo.const) then
				local site = newSite(op.v, op.line)
				if (op.v == "+" or op.v == "-") and (info.mul or rinfo.mul) then
					if info.mul then
						-- With the product on the left,
						-- subtraction changes the sign of c.
						s = string.format(
							" __FMA(%s, %s, %s, %d, 1, %d, %d)",
							info.mul[1],
							info.mul[2],
							rhs,
							if op.v == "+" then 1 else -1,
							site,
							info.mulSite :: number
						)
					else
						local m = rinfo.mul :: { string }
						-- With the product on the right, subtraction
						-- changes the sign of the product.
						s = string.format(
							" __FMA(%s, %s, %s, 1, %d, %d, %d)",
							m[1],
							m[2],
							s,
							if op.v == "+" then 1 else -1,
							site,
							rinfo.mulSite :: number
						)
					end
					info = {}
				else
					local lhsText = s
					s = string.format(" %s(%s, %s, %d)", hook, lhsText, rhs, site)
					if op.v == "*" then
						info = { mul = { lhsText, rhs }, mulSite = site }
					else
						info = {}
					end
				end
			else
				s = s .. txt(op) .. rhs
				info = { const = (info.const and rinfo.const and hook ~= nil) or nil }
			end
		end
		return s, info
	end

	expr = function(): (string, Info)
		return subExpr(0)
	end

	-- Statements --------------------------------------------------------------

	local function isBlockEnd(): boolean
		local t = T()
		return t.k == "eof" or (t.k == "kw" and (t.v == "end" or t.v == "else" or t.v == "elseif" or t.v == "until"))
	end

	local function statement(): string
		local t = T()
		if t.k == "op" and t.v == "@" then
			local prefix = txt(adv())
			if T().k ~= "name" or T().v ~= "native" then
				return fail("unsupported function attribute")
			end
			return prefix .. txt(adv()) .. statement()
		end
		if t.k == "op" and t.v == ";" then
			return txt(adv())
		end
		if t.k == "kw" then
			local v = t.v
			if v == "if" then
				local s = txt(adv()) .. (expr()) .. eatKw("then") .. block()
				while isKw("elseif") do
					s ..= txt(adv()) .. (expr()) .. eatKw("then") .. block()
				end
				if isKw("else") then
					s ..= txt(adv()) .. block()
				end
				return s .. eatKw("end")
			elseif v == "while" then
				return txt(adv()) .. (expr()) .. eatKw("do") .. block() .. eatKw("end")
			elseif v == "do" then
				return txt(adv()) .. block() .. eatKw("end")
			elseif v == "for" then
				local s = txt(adv()) .. eatName()
				if isOp(":") then
					s ..= nl(adv()) .. skipType()
				end
				if isOp("=") then
					s ..= txt(adv()) .. exprList()
				else
					while isOp(",") do
						s ..= txt(adv()) .. eatName()
						if isOp(":") then
							s ..= nl(adv()) .. skipType()
						end
					end
					s ..= eatKw("in") .. exprList()
				end
				return s .. eatKw("do") .. block() .. eatKw("end")
			elseif v == "repeat" then
				return txt(adv()) .. block() .. eatKw("until") .. (expr())
			elseif v == "function" then
				local s = txt(adv()) .. eatName()
				while isOp(".") do
					s ..= txt(adv()) .. eatName()
				end
				if isOp(":") then
					s ..= txt(adv()) .. eatName()
				end
				return s .. funcBody()
			elseif v == "local" then
				local s = txt(adv())
				if isKw("function") then
					return s .. txt(adv()) .. eatName() .. funcBody()
				end
				s ..= eatName()
				if isOp(":") then
					s ..= nl(adv()) .. skipType()
				end
				while isOp(",") do
					s ..= txt(adv()) .. eatName()
					if isOp(":") then
						s ..= nl(adv()) .. skipType()
					end
				end
				if isOp("=") then
					s ..= txt(adv()) .. exprList()
				end
				return s
			elseif v == "return" then
				local s = txt(adv())
				if not isBlockEnd() and not isOp(";") then
					s ..= exprList()
				end
				return s
			elseif v == "break" then
				return txt(adv())
			end
			return fail("unexpected keyword")
		end
		if t.k == "name" then
			local nxt = toks[p + 1]
			local nxtIsCont = nxt.k == "op"
				and (
					nxt.v == "="
					or nxt.v == "("
					or nxt.v == "."
					or nxt.v == "["
					or nxt.v == ":"
					or nxt.v == ","
					or COMPOUND[nxt.v] ~= nil
					or nxt.v == "..="
					or nxt.v == "^="
				)
			if t.v == "continue" and not nxtIsCont then
				return txt(adv())
			end
			if (t.v == "type" and nxt.k == "name") or (t.v == "export" and nxt.k == "name" and nxt.v == "type") then
				local s = nl(adv())
				if t.v == "export" then
					s ..= nl(adv())
				end
				s ..= nl(adv())
				if isOp("<") then
					s ..= skipBalanced("<", ">")
				end
				if not isOp("=") then
					fail("expected '=' in type alias")
				end
				s ..= nl(adv())
				s ..= skipType()
				return s
			end
		end
		local lhs = suffixedExp()
		if isOp("=") or isOp(",") then
			local s = lhs
			while isOp(",") do
				s ..= txt(adv()) .. (suffixedExp())
			end
			return s .. eatOp("=") .. exprList()
		end
		local ct = T()
		if ct.k == "op" and COMPOUND[ct.v] then
			adv()
			local op = COMPOUND[ct.v]
			local rhs, rinfo = expr()
			local lv = stripLead(lhs)
			local site = newSite(op, ct.line)
			if (op == "+" or op == "-") and rinfo.mul then
				local m = rinfo.mul
				return string.format(
					"%s = __FMA(%s, %s, %s, 1, %d, %d, %d)",
					lhs,
					m[1],
					m[2],
					lv,
					if op == "+" then 1 else -1,
					site,
					rinfo.mulSite :: number
				)
			end
			return string.format("%s = %s(%s, %s, %d)", lhs, ARITH[op], lv, rhs, site)
		elseif ct.k == "op" and (ct.v == "..=" or ct.v == "^=") then
			return lhs .. txt(adv()) .. (expr())
		end
		return lhs
	end

	block = function(): string
		local parts = {}
		while not isBlockEnd() do
			table.insert(parts, statement())
		end
		return table.concat(parts)
	end

	local out = block()
	if T().k ~= "eof" then
		fail("trailing tokens")
	end
	return out .. T().pre
end

-- The chunk receives the hooks table as its first argument.
-- Bind the hooks before the module runs.
Xform.PRELUDE = table.concat({
	"local __HOOKS = ...",
	"local __ADD, __SUB, __MUL, __DIV, __IDIV, __MOD, __POW, __FMA = __HOOKS.add, __HOOKS.sub, __HOOKS.mul, "
		.. "__HOOKS.div, __HOOKS.idiv, __HOOKS.mod, __HOOKS.pow, __HOOKS.fma",
	"local __MATH, __B32, __BUF = __HOOKS.math, __HOOKS.bit32, __HOOKS.buffer",
}, "\n")

return Xform
