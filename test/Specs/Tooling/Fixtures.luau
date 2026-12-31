--!strict
-- Small define records stand in for the CLI's engine inputs.

local Fixtures = {}

--- Builds a schema node such as Fixtures.N("Int", { Min = 0, Max = 100 }).
function Fixtures.N(kind: string, fields: { [string]: any }?): any
	local node: { [string]: any } = if fields then table.clone(fields) else {}
	node.Kind = kind
	return node
end

function Fixtures.Struct(fields: { [string]: any }): any
	local order = {}
	for name in fields do
		table.insert(order, name)
	end
	table.sort(order)
	return { Kind = "Struct", Fields = fields, FieldOrder = order }
end

--- Returns a compiled codec stub with only its SizeInfo.
function Fixtures.Codec(min: number, max: number?, refs: number?, retained: number?): any
	return { Size = { MinSize = min, MaxSize = max, Refs = refs or 0, MaxRetained = retained or 0 } }
end

--- Builds a member record with any fields overridden by spec. Payload, Request and
--- Response default to empty groups.
function Fixtures.Member(spec: { [string]: any }): any
	local member = {
		Name = spec.Name or string.match(spec.Path or "X", "([^%.]+)$"),
		Path = spec.Path or spec.Name or "X",
		Kind = spec.Kind or "ToServer",
		Tuple = spec.Tuple or false,
		Arity = spec.Arity or 1,
		C2S = false,
		S2C = false,
		Options = { Delivery = "Reliable" },
		Payload = {},
		Request = {},
		Response = {},
	}
	for key, value in spec do
		member[key] = value
	end
	member.FullName = member.FullName or ("Test." .. member.Path)
	return member
end

--- Returns loadstring where the host permits it, otherwise nil.
function Fixtures.Loadstring(): ((source: string) -> (any, string?))?
	-- selene: allow(incorrect_standard_library_use)
	local loader: any = loadstring
	return loader
end

function Fixtures.Define(name: string, members: { any }, extra: { [string]: any }?): any
	local define = {
		Name = name,
		Members = members,
		HashHex = "0123456789abcdef",
		Audience = "Everyone",
		Units = #members,
		ModuleName = "ReplicatedStorage.Shared.Net." .. name,
	}
	for key, value in extra or {} do
		define[key] = value
	end
	return define
end

-- The CLI needs readable schema text without loading the codec. Use the kind and
-- parameters in place of Canon.Text.
local function text(node: any): string
	local kind = node.Kind
	if kind == "Struct" then
		local parts = {}
		for _, name in node.FieldOrder do
			table.insert(parts, name .. ":" .. text(node.Fields[name]))
		end
		return "struct{" .. table.concat(parts, ",") .. "}"
	elseif kind == "Array" then
		return "array{" .. text(node.Item) .. ",0.." .. tostring(node.MaxLength or 256) .. "}"
	elseif kind == "Int" or kind == "Float" then
		return string.lower(kind) .. "(" .. tostring(node.Min) .. "," .. tostring(node.Max) .. ")"
	elseif kind == "Instance" then
		return "inst(" .. tostring(node.ClassName) .. ")"
	end
	return string.lower(kind)
end
Fixtures.Text = text

function Fixtures.Internals(overrides: { [string]: any }?): any
	local internals = {
		Canon = { Text = text },
		DatagramCost = nil,
		Wire = { DatagramCheckU = 950, DatagramCheckV = 949, RefReserve = 6, BudgetUnits = 150 },
		Version = { Package = "1.0.0", Protocol = 1, Lock = 1 },
	}
	for key, value in overrides or {} do
		internals[key] = value
	end
	return internals
end

--- Builds the Combat define shared by the CLI specs.
function Fixtures.Combat(): any
	local N, Struct, Codec, Member = Fixtures.N, Fixtures.Struct, Fixtures.Codec, Fixtures.Member
	local hit = Struct({
		charge = N("Float", { Min = 0, Max = 1, Step = 1 / 255 }),
		crit = N("Bool"),
		target = N("Instance", { ClassName = "BasePart" }),
	})
	return Fixtures.Define("Combat", {
		Member({
			Path = "Hit",
			Kind = "ToServer",
			C2S = true,
			C2SIndex = 3,
			Schema = hit,
			Options = { Delivery = "Reliable", RateLimit = { PerSecond = 10, Burst = 20 }, RatePreset = "Action" },
			Payload = { C2S = Codec(4, 4, 1, 176) },
		}),
		Member({
			Path = "Aim",
			Kind = "ToServer",
			C2S = true,
			C2SIndex = 1,
			Schema = N("Vector3"),
			Options = { Delivery = "Latest", RateLimit = { PerSecond = 60, Burst = 120 }, RatePreset = "Default" },
			Payload = { C2S = Codec(6, 6) },
		}),
		Member({
			Path = "Snapshot",
			Kind = "ToClient",
			S2C = true,
			S2CIndex = 2,
			Schema = N("Array", { Item = N("U16"), MaxLength = 40 }),
			Options = { Delivery = "Latest" },
			Payload = { S2C = Codec(1, 841) },
		}),
		Member({
			Path = "Effect",
			Kind = "ToClient",
			Tuple = true,
			Arity = 2,
			S2C = true,
			S2CIndex = 3,
			Args = { N("String", { MaxLength = 24 }), N("Vector3") },
			Payload = { S2C = Codec(13, 37) },
		}),
		Member({
			Path = "Ability.Cast",
			Kind = "Call",
			C2S = true,
			C2SIndex = 2,
			RequestSchema = Struct({ slot = N("Int", { Min = 1, Max = 4 }) }),
			ResponseSchema = N("Bool"),
			Options = { Delivery = "Reliable", RateLimit = { PerSecond = 20, Burst = 40 }, RatePreset = "Rpc" },
			Request = { C2S = Codec(1, 1) },
			Response = { S2C = Codec(1, 1) },
		}),
	})
end

return Fixtures
