--!optimize 1
--!strict
-- Net.Encode stores a digest of what determines the bytes and their meaning. It
-- includes types, names, order, range starts and widths. Raising a limit that only
-- rejects values leaves older bytes readable, so those limits stay out of the digest.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Parent.Codec.Ops)
local Analysis = require(script.Parent.Analysis)
local Canon = require(script.Parent.Canon)

type SchemaNode = Shapes.SchemaNode

local Layout = {}

local function constant(v: any): string
	if type(v) == "string" then
		return string.format("%q", v)
	end
	return if type(v) == "number" then string.format("%.17g", v + 0) else tostring(v)
end

-- Quoting every name and closing each node's own bracket makes the text unambiguous.
local function text(node: SchemaNode): string
	local kind, n = node.Kind, node :: any
	local parts: { string } = {}
	if kind == "Clamp" then -- sender behaviour only
		return text(n.Inner)
	elseif kind == "Int" then
		parts = { constant(n.Min), constant(Analysis.ScalarSize(node)) }
	elseif kind == "Float" then
		if n.Step ~= nil then
			local steps = Ops.FloatSteps(n.Min, n.Max, n.Step)
			parts = { constant(n.Min), constant(n.Step), constant(Ops.Width(steps)) }
			-- A short last step represents Max. The difference between 3 * 0.1 and 0.3
			-- is rounding and adds no step.
			if steps - (n.Max - n.Min) / n.Step > steps * 2 ^ -40 then
				table.insert(parts, constant(n.Max))
			end
		end
	elseif kind == "Enum" or kind == "Literal" then
		for i, value in n.Values do
			parts[i] = constant(value)
		end
	elseif kind == "EnumItem" then
		parts[1] = constant(n.EnumName)
	elseif kind == "String" and n.Compact then
		parts[1] = "compact"
	elseif kind == "Vector3" or kind == "Vector2" then
		parts = if n.Component ~= nil then { text(n.Component) } else {}
	elseif kind == "CFrame" then
		parts = { n.Rotation, constant(n.Bits) }
		if n.Position ~= nil then
			parts[3] = text(n.Position)
		end
	elseif kind == "Optional" then
		parts[1] = text(n.Inner)
	elseif kind == "Wrap" then
		parts = { if n.Refine then "refine" else "wrap", text(n.Inner) }
	elseif kind == "Array" then
		-- Sharing header bits changes the layout, so include the choice Analysis makes.
		parts = { if Analysis.Of(node).RowBits > 0 then "row" else "own", text(n.Item) }
	elseif kind == "Map" then
		parts = { text(n.Key), text(n.Value) }
	elseif kind == "Set" then
		parts[1] = text(n.Key)
	elseif kind == "Struct" then
		local hoist = Analysis.Of(node).Hoist
		for i, key in n.FieldOrder do
			parts[i] = `{constant(key)}{if hoist ~= nil and hoist[i] then "^" else ":"}{text(n.Fields[key])}`
		end
	elseif kind == "Variant" then
		for i, name in n.CaseOrder do
			parts[i] = `{constant(name)}:{text(n.Cases[name])}`
		end
	elseif kind == "Either" then
		parts = { text(n.A), text(n.B) }
	elseif kind == "Result" then
		parts = { text(n.Ok), text(n.Err) }
	elseif kind == "Custom" then
		parts[1] = constant(n.Custom.Id)
	end
	return `{kind}({table.concat(parts, ",")})`
end
Layout.Text = text

local digests: { [SchemaNode]: number } = setmetatable({}, { __mode = "k" }) :: any

function Layout.Digest(node: SchemaNode): number
	local digest = digests[node]
	if digest == nil then
		digest = Canon.HashString(text(node))
		digests[node] = digest
	end
	return digest
end

return Layout
