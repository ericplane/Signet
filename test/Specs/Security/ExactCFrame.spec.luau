--!nonstrict
-- Exact CFrame decoding must reject matrices outside the tolerance for a rotation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Parent.Integration.Harness)
local Helper = require(script.Parent.Parent.Codec.CodecHelper)
local Signet = ReplicatedStorage.Packages.Signet
local Frame = require(Signet.Security.Frame)
local Ids = require(Signet.Wire.Ids)
local Forge = require(ReplicatedStorage.DevPackages.SignetTest.Forge)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Runtime = Internal.Runtime
local t = Net.T

local Bundle = Net.Define("ExactCFrame", {
	Pose = Net.ToServer(t.CFrame({ Rotation = "Exact" })),
})

local record = Internal.BundleRecord(Bundle)
local track = Harness.Tracker()
afterEach(track.Cleanup)

-- A Pose has a salted id and a 48-byte body. The supplied rows give
-- the nine rotation floats.
local function forged(sim, player, rows: { number })
	local client = Harness.Client(sim, player)
	local ms = Runtime.Member(client, record.ByPath.Pose)
	local id = Ids.Encode(client.Client.IdsC2S, ms.GlobalC2S)
	local body, len = Forge.Encode(Net, record.ByPath.Pose.Schema, false, "C2S", CFrame.new(1, 2, 3))
	local payload = buffer.create(1 + len)
	buffer.writeu8(payload, 0, id)
	buffer.copy(payload, 1, body, 0, len)
	for i = 1, 9 do
		buffer.writef32(payload, 1 + 12 + 4 * (i - 1), rows[i])
	end
	local profile = { Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
	return Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, buffer.len(payload))
end

local function filled(v: number): { number }
	return table.create(9, v)
end

describe("a received Exact CFrame that is not a rotation", function()
	for _, case in
		{
			{ "all zero", filled(0) },
			{ "every entry 1e30", filled(1e30) },
			{ "every entry 0.5", filled(0.5) },
			{ "a reflection (row 2 = -(row 0 x row 1))", { 1, 0, 0, 0, 1, 0, 0, 0, -1 } },
			{ "rows of length 1.2", { 1.2, 0, 0, 0, 1.2, 0, 0, 0, 1.2 } },
			{ "rows 0.2 from orthogonal", { 1, 0, 0, 0.2, 0.98, 0, 0, 0, 1 } },
		}
	do
		it(`{case[1]}: not delivered, Range strike`, function()
			local sim = track.Loopback(Bundle, { Mode = "Integrity" })
			local alice = sim.Players[1]
			local got = 0
			sim.Server.Pose.On(function()
				got += 1
			end)
			sim.Inject(alice, "R", forged(sim, alice, case[2]))
			sim.Step()
			local kinds = {}
			for _, v in sim.Violations(alice) do
				table.insert(kinds, v.Kind)
			end
			expect({ got, kinds }).toEqual({ 0, { "Range" } })
		end)
	end

	it("an honest rotated CFrame is delivered as sent", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got
		sim.Server.Pose.On(function(_, cf)
			got = cf
		end)
		local sent = CFrame.new(1, 2, 3) * CFrame.Angles(0.3, 1.1, -2)
		sim.As(alice).Pose.Fire(sent)
		sim.Step()
		expect(got).toBe(sent)
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("within the slack: rows 0.09 from unit and from orthogonal are delivered", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local got = 0
		sim.Server.Pose.On(function()
			got += 1
		end)
		local s = math.sqrt(1.09)
		sim.Inject(alice, "R", forged(sim, alice, { s, 0, 0, 0, 1, 0, 0, 0, 1 }))
		sim.Inject(alice, "R", forged(sim, alice, { 1, 0, 0, 0.09, 1, 0, 0, 0, 1 }))
		sim.Step()
		expect({ got, #sim.Violations(alice) }).toEqual({ 2, 0 })
	end)
end)

describe("Exact CFrames through the codec", function()
	local codec = Helper.Codec(Helper.T.CFrame({ Rotation = "Exact" }), "C2S")

	local function roundTrip(cf): boolean
		local bytes, refs, st = Helper.Encode(codec, cf)
		if st ~= nil then
			return false
		end
		local status, _, out = Helper.Decode(codec, bytes, refs)
		return status == 0 and out[1] ~= nil
	end

	it("sampled honest rotations pass after f32 rounding", function()
		local seed = 163
		-- The seeded linear congruential generator returns repeatable values in [0, 1).
		local function rnd(): number
			seed = (seed * 1103515245 + 12345) % 2147483648
			return seed / 2147483648
		end
		local function angle(): number
			return (rnd() * 2 - 1) * math.pi * 4
		end
		local failed = {}
		local function check(what: string, cf)
			if not roundTrip(cf) then
				table.insert(failed, what)
			end
		end
		for i = 1, 2000 do
			check(`Angles {i}`, CFrame.Angles(angle(), angle(), angle()))
			check(`YXZ {i}`, CFrame.fromEulerAnglesYXZ(angle(), angle(), angle()))
			local axis = Vector3.new(rnd() - 0.5, rnd() - 0.5, rnd() - 0.5)
			if vector.magnitude(axis) > 1e-3 then
				check(`axis {i}`, CFrame.fromAxisAngle(vector.normalize(axis), angle()))
			end
			local from = Vector3.new(rnd() * 2e4 - 1e4, rnd() * 2e4 - 1e4, rnd() * 2e4 - 1e4)
			local to = from + Vector3.new(rnd() * 100 - 50, rnd() * 100 - 50, rnd() * 100 - 50)
			check(`lookAt {i}`, CFrame.lookAt(from, to))
			check(`tiny {i}`, CFrame.new(1e-30, -1e-30, 1e-38) * CFrame.Angles(angle(), angle(), angle()))
			check(`huge {i}`, CFrame.new(3e38, -3e38, 1e37) * CFrame.Angles(angle(), angle(), angle()))
		end
		local product = CFrame.new()
		for i = 1, 500 do
			product = CFrame.Angles(angle(), angle(), angle()) * product
			check(`product {i}`, product)
		end
		-- Small rotations accumulate error. Apply one per frame for an hour at 60 Hz
		-- without orthonormalising the CFrame.
		local turned, step = CFrame.new(), CFrame.Angles(0.0131, -0.0207, 0.0093)
		for _ = 1, 216000 do
			turned *= step
		end
		check("an hour of steps", turned)
		check("identity", CFrame.new())
		expect(failed).toEqual({})
	end)

	-- Keep the position at the origin so the reader and writer judge only the supplied
	-- rotation rows. Both must agree.
	local function passes(rows: { number }): boolean
		local bytes = buffer.create(48)
		for i = 1, 9 do
			buffer.writef32(bytes, 8 + 4 * i, rows[i])
		end
		local status, _, out = Helper.Decode(codec, bytes, {})
		local ok = status == 0 and out[1] ~= nil
		local _, _, st = Helper.Encode(codec, CFrame.new(0, 0, 0, table.unpack(rows)))
		expect(st == nil).toBe(ok)
		return ok
	end

	it("each row's squared length and each pair's dot product: 0.08 off either way passes, 0.12 off fails", function()
		local got = {}
		for _, d in { -0.12, -0.08, 0.08, 0.12 } do
			local line = ""
			for row = 0, 2 do
				local rows = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
				rows[row * 4 + 1] = math.sqrt(1 + d) -- squared length 1 + d
				line ..= if passes(rows) then "1" else "0"
			end
			for _, pair in { { 0, 1 }, { 0, 2 }, { 1, 2 } } do
				local rows = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
				-- Lean row b towards row a's axis by d so their dot product is d.
				rows[pair[2] * 3 + pair[1] + 1] = d
				line ..= if passes(rows) then "1" else "0"
			end
			table.insert(got, `{d}: {line}`)
		end
		expect(got).toEqual({ "-0.12: 000000", "-0.08: 111111", "0.08: 111111", "0.12: 000000" })
	end)

	it("the sign: a reflection fails, a quarter turn and a uniform scale of 1.04 pass", function()
		local got = {
			passes({ 0, 1, 0, 1, 0, 0, 0, 0, 1 }), -- rows 0 and 1 exchanged
			passes({ 0, 1, 0, -1, 0, 0, 0, 0, 1 }),
			-- The squared lengths of 1.0816 fall within the slack.
			passes({ 1.04, 0, 0, 0, 1.04, 0, 0, 0, 1.04 }),
		}
		expect(got).toEqual({ false, true, true })
	end)

	it("the sender's own non-rotation fails at its encode, and Explain says why", function()
		local _, _, st = Helper.Encode(codec, CFrame.new(0, 0, 0, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5))
		expect(st).never.toBeNil()
		local why = codec.Explain(CFrame.new(0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, -1))
		expect(string.find(why, "whose matrix is a rotation", 1, true) ~= nil).toBe(true)
		expect(codec.Explain(CFrame.Angles(0.3, 1.1, -2))).toBeNil()
	end)
end)
