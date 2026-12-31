--!strict
-- Projects memoized schema analysis into public wire-size and retained-heap estimates.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Ops = require(script.Parent.Parent.Codec.Ops)
local Analysis = require(script.Parent.Analysis)

type SchemaNode = Shapes.SchemaNode
type SizeInfo = Shapes.SizeInfo

local Size = {}

local analyze = Analysis.Of

function Size.VarIntLength(n: number): number
	local groups = 1
	while n >= 128 and groups < 8 do
		n //= 128
		groups += 1
	end
	return groups
end

function Size.TableRetained(keys: number, slots: number): number
	return Ops.TableRetained(keys, slots)
end

Size.TagBits = Analysis.TagBits
Size.ScalarSize = Analysis.ScalarSize

function Size.Bits(node: SchemaNode): number
	return analyze(node).Bits
end

-- Embedded header-bearing nodes add their own header bytes to the body record.
local embeddedMemo: { [any]: SizeInfo } = setmetatable({}, { __mode = "k" }) :: any

function Size.Of(node: SchemaNode, direction: Shapes.Direction): SizeInfo
	local a = analyze(node)
	local r = if direction == "C2S" then a.C else a
	local header = r.Header
	if header == 0 then
		return r
	end
	local cached = embeddedMemo[r]
	if cached then
		return cached
	end
	local min = r.MinSize + header
	local result: SizeInfo = table.freeze({
		RefAmp = r.RefAmp,
		MinSize = min,
		MaxSize = r.MaxSize + header,
		Fixed = r.Fixed,
		MinElemBits = r.MinElemBits,
		Refs = r.Refs,
		MaxRetained = r.MaxRetained,
		Amp = r.Amp,
		Generic = r.Generic,
		VarInts = r.VarInts,
	})
	embeddedMemo[r] = result
	return result
end

function Size.MinSize(node: SchemaNode, direction: Shapes.Direction): number
	local a = analyze(node)
	local r = if direction == "C2S" then a.C else a
	return r.MinSize + r.Header
end

function Size.OfArgs(nodes: { SchemaNode }, direction: Shapes.Direction): SizeInfo
	return Analysis.Tuple(nodes, direction == "C2S")
end

return Size
