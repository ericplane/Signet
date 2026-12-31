--!nonstrict
-- The compiler folds only constants into comparisons. Codec/Reader and Codec/Writer
-- spell out the numbers, so they must agree with Codec/Ops.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local H = require(script.Parent.CodecHelper)

local it, expect = JestGlobals.it, JestGlobals.expect
-- A live client cannot read Source, so this check runs in Lune.
local itLune = if TestHost.IsLune then it else it.skip

itLune("the codecs' op numbers are those of Codec/Ops", function()
	local Ops = require(H.Signet.Codec.Ops)
	for _, name in { "Reader", "Writer" } do
		local wrong, found = {}, 0
		for left, right in string.gmatch(H.Signet.Codec[name].Source, "%f[%w]local ([%u%d_, \n\t]+)=([%d, \n\t]+)\n") do
			local names, numbers = {}, {}
			for op in string.gmatch(left, "[%u%d_]+") do
				table.insert(names, op)
			end
			for n in string.gmatch(right, "%d+") do
				table.insert(numbers, tonumber(n))
			end
			if Ops[names[1]] ~= nil then
				expect(#numbers).toBe(#names)
				for i, op in names do
					found += 1
					if Ops[op] ~= numbers[i] then
						table.insert(wrong, `{name}: {op} is {Ops[op]}, not {numbers[i]}`)
					end
				end
			end
		end
		expect(wrong).toEqual({})
		expect(`{name}: {found > 40}`).toBe(`{name}: true`)
	end
end)
