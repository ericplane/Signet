--!nonstrict
-- A codec stub keeps codec work out of the Net.Define timings.

local DEFINES = 40
local PER_DEFINE = 20

-- The 40 defines contain 800 members split evenly among ToServer,
-- ToClient, Call and Value.
local function defineAll(state, withOptions: boolean)
	local Define = state.Define
	local struct = state.Struct
	local options = if withOptions then { RateLimit = "Action" } else nil
	for d = 1, DEFINES do
		local defs = {}
		for m = 1, PER_DEFINE do
			local kind = m % 4
			local name = state.Members[m]
			if kind == 0 then
				defs[name] = Define.Spec("ToServer", struct, nil, options)
			elseif kind == 1 then
				defs[name] =
					Define.Spec("ToClient", struct, nil, if withOptions then { Delivery = "Unreliable" } else nil)
			elseif kind == 2 then
				defs[name] = Define.Spec("Call", struct, struct, options)
			else
				defs[name] = Define.Spec("Value", struct)
			end
		end
		Define.Define(state.Names[d], defs, nil, "ReplicatedStorage.Bench")
	end
end

return {
	Name = "Net.Define (api share, codec stubbed)",
	Setup = function(require)
		local Signet = game:GetService("ReplicatedStorage").Packages.Signet
		local Define = require(Signet.Schema.Define)
		local Node = require(Signet.Schema.Node)
		local Compile = require(Signet.Schema.Compile)
		local Canon = require(Signet.Schema.Canon)
		local Validate = require(Signet.Codec.Validate)
		local Zero = require(Signet.Codec.Zero)
		local Options = require(Signet.Schema.Options)
		local codec = { Arity = 1, Size = { MinSize = 1, MaxSize = 1, Refs = 0, MaxRetained = 0 } }
		Node.Normalize = function(value)
			return value
		end
		Compile.Payload = function()
			return codec
		end
		Compile.Args = function()
			return codec
		end
		Compile.CheckMember = function() end
		Canon.MemberHash = function()
			return 1, 2
		end
		Canon.DefineHash = function()
			return 3, 4
		end
		Canon.HashString = function()
			return 5, 6
		end
		Canon.Hex = function()
			return "0000000000000000"
		end
		Validate.Default = function()
			return nil
		end
		Zero.Of = function()
			return true, 0
		end
		local struct = Node.Leaf("Struct", {
			Fields = { a = Node.Leaf("U8"), b = Node.Leaf("F32") },
			FieldOrder = { "a", "b" },
		})
		local names, members = {}, {}
		for d = 1, DEFINES do
			names[d] = `Bench{d}`
		end
		for m = 1, PER_DEFINE do
			members[m] = `Event{m}`
		end
		local member = { Name = "E", Path = "E", FullName = "Bench.E", Tuple = false, Arity = 1, Schema = struct }
		return {
			Define = Define,
			Options = Options,
			Member = member,
			Struct = struct,
			Names = names,
			Members = members,
		}
	end,
	Cases = {
		{
			Name = `{DEFINES * PER_DEFINE} constructor calls`,
			Iterations = 20,
			Run = function(state, iterations)
				local Define = state.Define
				local struct = state.Struct
				for _ = 1, iterations do
					for _ = 1, DEFINES * PER_DEFINE do
						Define.Spec("ToServer", struct, nil, { RateLimit = "Action" })
					end
				end
			end,
		},
		{
			Name = `{DEFINES * PER_DEFINE} Options.Event with options`,
			Iterations = 20,
			Run = function(state, iterations)
				local Options = state.Options
				local member = state.Member
				local raw = { RateLimit = "Action" }
				for _ = 1, iterations do
					for _ = 1, DEFINES * PER_DEFINE do
						Options.Event(raw, "ToServer", member, "Bench.E")
					end
				end
			end,
		},
		{
			Name = `{DEFINES * PER_DEFINE} definitions, no options`,
			Iterations = 20,
			Run = function(state, iterations)
				for _ = 1, iterations do
					state.Define.Reset()
					defineAll(state, false)
				end
			end,
		},
		{
			Name = `{DEFINES * PER_DEFINE} definitions with options`,
			Iterations = 20,
			Run = function(state, iterations)
				for _ = 1, iterations do
					state.Define.Reset()
					defineAll(state, true)
				end
			end,
		},
	},
}
