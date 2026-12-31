--!nonstrict
-- These checks cover write offsets in nested codecs and ownership of refs when streams
-- grow or return to the pool.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local C = require(script.Parent.Parent.Codec.CodecHelper)
local root = RS.Packages.Signet
local Stream = require(root.Sched.Stream)
local Refs = require(root.Codec.Refs)
local t, Net = H.Net.T, H.Net
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
Jest.afterEach(track.Cleanup)
local where = {}
local custom = t.Custom({
	Id = "OffsetDeep191b",
	MinSize = 1,
	MaxSize = 1,
	Write = function(b, c, _v)
		table.insert(where, c)
		buffer.writeu8(b, c, c % 256)
		return 1
	end,
	Read = function(b, c)
		return buffer.readu8(b, c), 1
	end,
})
local identity = function(v)
	return v
end
local cases = {
	{ "top", custom, 9 },
	{ "optional", t.Optional(custom), 9 },
	{ "array", t.Array(t.Optional(custom), 5), { 9, 8 } },
	{ "row", t.Array({ ok = t.Bool, v = custom }, 3), { { ok = true, v = 9 } } },
	{ "mapkey", t.Map(custom, t.U8, 3), { [9] = 8 } },
	{ "mapvalue", t.Map(t.U8, custom, 3), { [8] = 9 } },
	{ "set", t.Set(custom, 3), { [9] = true } },
	{ "left", t.Either(t.Struct({ v = custom }), t.String(8)), { v = 9 } },
	{ "right", t.Either(t.U8, t.Struct({ v = custom })), { v = 9 } },
	{ "success", t.Result(custom, t.U8), { Ok = true, Value = 9 } },
	{ "failure", t.Result(t.U8, custom), { Ok = false, Error = 9 } },
	{ "wrap", t.Wrap(custom, identity, identity), 9 },
	{
		"nested",
		t.Map(
			t.U8,
			t.Array(t.Variant({ A = t.Struct({ v = t.Optional(t.Wrap(custom, identity, identity)) }), B = t.U8 }), 2),
			3
		),
		{ [3] = { { Type = "A", Value = { v = 9 } } } },
	},
}
local defs = {}
for _, row in cases do
	defs[row[1]] = Net.ToClient(row[2], { Delivery = "Unreliable", Hot = true })
end
defs.Tuple = Net.ToClientArgs(function(_n: number, _v: any) end, { Delivery = "Unreliable", Hot = true })(
	t.U8,
	t.Array(custom, 3)
)
local bundle = Net.Define("CustomContainers191b", defs)

it(
	"invokes nested custom writers at canonical offsets for every allowed container and in a later tuple argument",
	function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local rt = H.Server(sim)
		local paths = H.Internal.BundleRecord(bundle).ByPath
		local function check(name, ...)
			local ms = H.Internal.Runtime.Member(rt, paths[name])
			local s = Stream.Acquire()
			table.clear(where)
			local status = Stream.Append(s, ms.Record.Payload.S2C, ms.GlobalS2C, 1, ms, rt.Frame, ...)
			local wanted = table.clone(where)
			Stream.Release(s)
			expect({ name, status == nil, #wanted > 0 }).toEqual({ name, true, true })
			table.clear(where)
			sim.Server[name].FireAll(...)
			sim.Server[name].FireAll(...)
			local doubled = table.clone(wanted)
			table.move(wanted, 1, #wanted, #wanted + 1, doubled)
			expect({ name, where }).toEqual({ name, doubled })
		end
		for _, row in cases do
			check(row[1], row[3])
		end
		check("Tuple", 1, { 9, 8 })
	end
)

it("isolates reference-only first writes, survives growth, resets and reuses pooled streams", function()
	local folder = Instance.new("Folder")
	local scalar = C.Codec(t.Instance.Folder)
	local fields = C.Codec(t.Struct({ a = t.Instance.Folder, b = t.Instance.Folder }))
	local items = C.Codec(t.Array({ a = t.Instance.Folder, label = t.String(400) }, 4))
	local rows = { { a = folder, label = string.rep("x", 300) }, { a = folder, label = "" } }
	local zero = C.Writer.NewStream(0)
	local second = C.Writer.NewStream(0)
	local b, at, status = scalar.Encode(zero, zero.Buf, 0, folder)
	expect({ at, status == nil, zero.RefN, zero.Refs[1] == folder }).toEqual({ 0, true, 1, true })
	-- Even a first write of zero bytes needs private storage for its ref before the
	-- array length makes the stream grow.
	expect({ zero.Refs ~= second.Refs, second.RefN, #second.Refs }).toEqual({ true, 0, 0 })
	local handle = C.Codec(t.Handle(t.Instance.Folder))
	local underlying = {
		Get = function()
			return folder
		end,
	}
	local _, endAt, err = handle.Encode(second, second.Buf, 0, Refs.NewHandle(underlying, "Folder"))
	expect({ endAt, err == nil, second.RefN, second.Refs[1] == underlying, second.Heap > 0 }).toEqual({
		0,
		true,
		1,
		true,
		true,
	})
	local bound = C.Writer.NewStream(0)
	local c2s = C.Codec(t.Instance.Folder, "C2S")
	local _, afterTag, bad = c2s.Encode(bound, bound.Buf, 0, folder)
	expect({ afterTag, bad == nil, bound.RefN, bound.Refs[1] == folder }).toEqual({ 2, true, 1, true })
	local private = zero.Refs
	b, at, status = fields.Encode(zero, b, at, { a = folder, b = folder })
	expect({ at, status == nil, zero.RefN, zero.Refs == private }).toEqual({ 0, true, 3, true })
	b, at, status = items.Encode(zero, b, at, rows)
	expect({ at > 300, status == nil, zero.Refs == private, zero.RefN, #zero.Refs }).toEqual({ true, true, true, 5, 5 })
	for i = 1, 5 do
		expect(zero.Refs[i]).toBe(folder)
	end
	Stream.Clear(zero)
	expect({ zero.RefN, #zero.Refs, zero.Refs == private, zero.Count, zero.Head }).toEqual({ 0, 0, true, 0, 1 })
	local pool = Stream.Acquire()
	local nested = Stream.Acquire()
	expect(Stream.Append(pool, items, 7, 1, nil, 1, rows)).toBeNil()
	expect({ pool.RefCommitted, pool.Refs[1] == folder, nested.RefN }).toEqual({ 2, true, 0 })
	Stream.Release(pool)
	Stream.Release(nested)
	local again = Stream.Acquire()
	expect({ #again.Refs, again.RefN, again.RefCommitted, again.Count, again.Head }).toEqual({ 0, 0, 0, 0, 1 })
	expect(Stream.Append(again, scalar, 8, 1, nil, 2, folder)).toBeNil()
	expect({ again.Born[1], again.RefCommitted, again.Refs[1] == folder }).toEqual({ 2, 1, true })
	Stream.Release(again)
	if Refs.None then
		expect({ table.isfrozen(Refs.None), #Refs.None }).toEqual({ true, 0 })
	end
	folder:Destroy()
end)
