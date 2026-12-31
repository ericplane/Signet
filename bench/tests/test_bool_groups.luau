-- Reuse one set of eight-flag groups for lengths from 1,024 down to zero. Check padding
-- and make sure neither the previous result nor the caller's list changes.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local source = fs.readFile("bench/src/Shared/AdapterKit.luau")
local Kit = luau.load(source, {
	debugName = "AdapterKit",
	environment = {
		game = {
			GetService = function()
				return {}
			end,
		},
	},
})()

local checks = 0
local function same(a: { boolean }, b: { boolean }, what: string)
	assert(#a == #b, `{what}: {#a} and {#b} booleans`)
	for i, value in a do
		assert(b[i] == value, `{what}: number {i}`)
	end
	for i in b do
		assert(a[i] ~= nil, `{what}: number {i} is extra`)
	end
	checks += 1
end

for _, named in { false, true } do
	local fill = if named then Kit.FillFlags8 else Kit.FillGroups8
	local flatten = if named then Kit.FlattenFlags8 else Kit.FlattenGroups8
	local groups = {}
	local kept, keptWant
	for n = 1024, 0, -1 do
		for case = 1, 3 do
			local list = table.create(n)
			for i = 1, n do
				list[i] = case == 1 or (case == 3 and (i + n) % 3 == 0)
			end
			local want = table.clone(list)
			assert(fill(list, groups) == groups and #groups == math.ceil(n / 8), `{n}: the number of groups`)
			same(want, list, `{n}: the caller's list`)
			for g, group in groups do
				for k = 1, 8 do
					local bit = group[if named then `b{k}` else k]
					assert(bit == (want[(g - 1) * 8 + k] or false), `{n}: group {g}, bit {k}`)
				end
			end
			local got = flatten(groups, n)
			assert(got ~= list and got ~= kept, `{n}: a list of its own`)
			same(want, got, `{n}: the list on arrival`)
			if kept then
				same(keptWant, kept, `{n}: the list before`)
			end
			kept, keptWant = got, want
		end
	end
end
print(`test_bool_groups: {checks} checks passed`)
