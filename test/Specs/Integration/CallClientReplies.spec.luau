--!nonstrict
-- A malformed client reply fails the server's call immediately.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local Frame = require(ReplicatedStorage.Packages.Signet.Security.Frame)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Byte = t.Custom({
	Id = "CallClientReplyByte",
	MinSize = 1,
	MaxSize = 1,
	Write = function(b, offset, value)
		buffer.writeu8(b, offset, value)
		return 1
	end,
	Read = function(b, offset)
		return buffer.readu8(b, offset), 1
	end,
})

local Bundle = Net.Define("CallClientReplies", {
	Unknown = Net.CallClient(t.None, t.Unknown(256), { AllowUnknown = true }),
	Custom = Net.CallClient(t.None, Byte, { AllowCustom = true }),
	-- Two length bytes bring the encoded size to 16,384 bytes.
	Boundary = Net.CallClient(t.None, t.Buffer(16382)),
	Measure = Net.CallClient(t.None, t.F32, { Timeout = 5 }),
})

describe("CallClient response permissions", function()
	it("requires each generic response opt-in instead of accepting untrusted codecs by default", function()
		expect(function()
			Net.Define("CallClientUnknownDenied", { Get = Net.CallClient(t.None, t.Unknown(256)) })
		end).toThrow("AllowUnknown = true")
		expect(function()
			Net.Define("CallClientCustomDenied", { Get = Net.CallClient(t.None, Byte) })
		end).toThrow("AllowCustom = true")
		expect(function()
			Net.Define("CallClientWrongPermission", {
				Get = Net.CallClient(t.None, Byte, { AllowUnknown = true }),
			})
		end).toThrow("AllowCustom = true")
	end)

	it("names the response as client-sent data, and accepts generic requests and responses together", function()
		expect(function()
			Net.Define("CallClientUnknownWhere", { Pick = Net.CallClient(t.Unknown(4096), t.Unknown(4096)) })
		end).toThrow(
			"t.Unknown is not allowed in a CallClient response (the client sends it) (set AllowUnknown = true)"
		)
		expect(function()
			Net.Define("CallClientCustomWhere", { Pick = Net.CallClient(t.None, Byte) })
		end).toThrow(
			"t.Custom is not allowed in a CallClient response (the client sends it) (set AllowCustom = true)"
		)
		expect(function()
			Net.Define("CallUnknownWhere", { Ask = Net.Call(t.Unknown(64), t.None) })
		end).toThrow("t.Unknown is not allowed in a Call request (the client sends it) (set AllowUnknown = true)")
		expect(function()
			Net.Define("ToClientAllowUnknown", { Tell = Net.ToClient(t.Unknown(64), { AllowUnknown = true }) })
		end).toThrow("AllowUnknown only applies to definitions that decode client data")
		-- The server sends the request, so only the response needs AllowUnknown.
		local ok, result = pcall(Net.Define, "CallClientUnknownBoth", {
			Pick = Net.CallClient(t.Unknown(4096), t.Unknown(4096), { AllowUnknown = true }),
		})
		expect(if ok then "" else tostring(result)).toBe("")
	end)

	it("gives oversized replies an actionable cap instead of suggesting a forbidden RateLimit", function()
		expect(function()
			Net.Define("CallClientReplyTooLarge", { Get = Net.CallClient(t.None, t.Buffer(16383)) })
		end).toThrow("CallClient responses are capped at 16,384 B")
	end)

	for _, mode in Harness.Modes do
		it(`round-trips opted-in generic replies and the size boundary in {mode}`, function()
			local sim = track.Loopback(Bundle, { Mode = mode })
			local player = sim.Players[1]
			local client = sim.As(player)
			client.Unknown.Handle(function()
				return { Items = { 3, "apple", true } }
			end)
			client.Custom.Handle(function()
				return 42
			end)
			client.Boundary.Handle(function()
				return buffer.fromstring(string.rep("x", 16382))
			end)
			expect(sim.Await(function()
				return sim.Server.Unknown.Try(player)
			end)).toEqual({ Ok = true, Value = { Items = { 3, "apple", true } } })
			expect(sim.Await(function()
				return sim.Server.Custom.Try(player)
			end)).toEqual({ Ok = true, Value = 42 })
			local reply = sim.Await(function()
				return sim.Server.Boundary.Try(player)
			end)
			expect(reply.Ok).toBe(true)
			expect(buffer.len(reply.Value)).toBe(16382)
			expect(buffer.readu8(reply.Value, 16381)).toBe(string.byte("x"))
		end)
	end
end)

describe("a client's reply that breaks its schema", function()
	-- Seal RPC_RES as the client's next R frame. Its fields are 0, 3, the correlation
	-- id, twice the length and an f32.
	local function reply(sim, player, corr: number, value: number)
		local client = Harness.Client(sim, player)
		local payload = buffer.create(8)
		buffer.writeu8(payload, 0, 0)
		buffer.writeu8(payload, 1, 3)
		buffer.writeu8(payload, 2, corr)
		buffer.writeu8(payload, 3, 8)
		buffer.writef32(payload, 4, value)
		local profile =
			{ Mode = client.Profile.Mode, TagBytes = client.Profile.TagBytes, Blake3 = client.Profile.Blake3 }
		sim.Inject(player, "R", Frame.Seal(client.Crypto, client.Client.TxR, profile, false, 0, 0, payload, 0, 8))
	end

	local function kinds(sim, player)
		local out = {}
		for _, v in sim.Violations(player) do
			table.insert(out, v.Kind)
		end
		return out
	end

	-- A handler that never answers leaves the call pending so we can read its
	-- correlation id.
	local function pending(sim, player)
		sim.As(player).Measure.Handle(function()
			coroutine.yield()
			return 0
		end)
		local box = {}
		sim.Spawn(function()
			box.Result = sim.Server.Measure.Try(player)
		end)
		sim.Step(3)
		local corr = next(Harness.Session(sim, player).RpcOut)
		expect(corr).never.toBeNil()
		return box, corr
	end

	it("the call fails BadResponse at once, the sender is struck, and a later reply changes nothing", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local box, corr = pending(sim, alice)
		reply(sim, alice, corr, 0 / 0)
		sim.Step()
		expect(box.Result).toEqual({ Ok = false, Error = "BadResponse" })
		expect({ kinds(sim, alice), sim.ServerNet.Server.Score(alice) }).toEqual({ { "NonFinite" }, 8 })
		local rejected = Harness.Security(Harness.Server(sim)).RpcRejected or 0
		reply(sim, alice, corr, 1.5)
		sim.Step()
		expect(box.Result).toEqual({ Ok = false, Error = "BadResponse" })
		expect({ kinds(sim, alice), sim.ServerNet.Server.Score(alice) }).toEqual({ { "NonFinite" }, 8 })
		expect(Harness.Security(Harness.Server(sim)).RpcRejected).toBe(rejected + 1)
	end)

	it("a bad reply to a call the server never made changes nothing and strikes no one", function()
		local sim = track.Loopback(Bundle, { Mode = "Integrity" })
		local alice = sim.Players[1]
		local box, corr = pending(sim, alice)
		reply(sim, alice, corr + 1, 0 / 0)
		sim.Step()
		expect({ box.Result, kinds(sim, alice), sim.ServerNet.Server.Score(alice) }).toEqual({ nil, {}, 0 })
		reply(sim, alice, corr, 1.5)
		sim.Step()
		expect(box.Result).toEqual({ Ok = true, Value = 1.5 })
	end)
end)
