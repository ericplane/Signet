--!nonstrict
-- Datagram.Whole can send the stream directly when one frame holds all the player's
-- waiting records. Replay each random game with packing to compare frames, balances,
-- counts and deliveries.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local DatagramGame = require(script.Parent.DatagramGame)
local Datagram = require(ReplicatedStorage.Packages.Signet.Sched.Datagram)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local track = Harness.Tracker()
local whole = Datagram.Whole
afterEach(function()
	Datagram.Whole = whole
	track.Cleanup()
end)

local GAMES, FIRST = 3, 1

local function play(seed: number, mode: string, kind: string, short: boolean): ({ string }, number, number)
	local hits = 0
	Datagram.Whole = function(...)
		if not short then
			return nil, 0, nil
		end
		local buf, len, refs = whole(...)
		hits += if buf ~= nil then 1 else 0
		return buf, len, refs
	end
	local out, calls = DatagramGame.Play(track, seed, mode, kind)
	Datagram.Whole = whole
	track.Cleanup()
	return out, calls, hits
end

describe("a datagram sealed from the stream", function()
	for _, mode in { "Off", "Integrity", "Signed", "Blake3" } do
		for _, kind in { "rich", "poor", "raises", "acts", "joins" } do
			it(`is the one that Pack would have made: {mode}, {kind}`, function()
				local calls, hits = 0, 0
				for seed = FIRST, FIRST + GAMES - 1 do
					local packed = play(seed, mode, kind, false)
					local direct, n, h = play(seed, mode, kind, true)
					expect(direct).toEqual(packed)
					calls += n
					hits += h
				end
				expect(hits > calls / 4).toBe(true)
				expect(hits < calls).toBe(true)
			end)
		end
	end
end)

it("a balance around one datagram buys the same with either", function()
	local Bundle = Harness.Net.Define("OneDatagramEdge", {
		Big = Harness.Net.ToClient(Harness.Net.T.Buffer(940), { Delivery = "Unreliable" }),
		Puff = Harness.Net.ToClient(Harness.Net.T.U8, { Delivery = "Unreliable" }),
		Hit = Harness.Net.ToClient(Harness.Net.T.U8),
	})
	local function sent(balance: number, reliable: boolean): string
		local sim = track.Loopback(Bundle, { Mode = "Off" })
		sim.Step(10)
		local rt, player = Harness.Server(sim), sim.Players[1]
		local session, out, fire = rt.Sessions[player], {}, rt.Transport.FireClient
		rt.Transport.FireClient = function(lane, to, frame, ...)
			table.insert(out, `{lane}{buffer.len(frame)}`)
			return fire(lane, to, frame, ...)
		end
		session.Bucket.Tokens, session.Bucket.Last = balance, rt.FrameNow
		session.Reserve.Tokens, session.Reserve.Last = 0, rt.FrameNow
		sim.Server.Big.Fire(player, buffer.create(935))
		while session.Dgram.N < 955 do -- 958 bytes fill one frame
			sim.Server.Puff.Fire(player, 1)
		end
		if reliable then
			sim.Server.Hit.Fire(player, 1)
		end
		sim.ServerNet.Flush()
		local left = session.Bucket.Tokens
		rt.Transport.FireClient = fire
		track.Cleanup()
		return `{table.concat(out, " ")} {left}`
	end
	local kinds = {}
	for _, reliable in { false, true } do
		for balance = 950, 990 do
			Datagram.Whole = whole
			local direct = sent(balance, reliable)
			Datagram.Whole = function()
				return nil, 0, nil
			end
			expect(`{balance}: {direct}`).toBe(`{balance}: {sent(balance, reliable)}`)
			kinds[if string.find(direct, "U") then "sent" else "kept back"] = true
		end
	end
	expect(kinds).toEqual({ sent = true, ["kept back"] = true })
end)

it("a player without a datagram key gets none, and the records count as shed", function()
	local Bundle = Harness.Net.Define("OneDatagramKeyless", {
		Puff = Harness.Net.ToClient(Harness.Net.T.U8, { Delivery = "Unreliable" }),
	})
	local sim = track.Loopback(Bundle, {})
	sim.Step(10)
	local rt, player = Harness.Server(sim), sim.Players[1]
	local session, frames = rt.Sessions[player], rt.Stats.Lanes.U.FramesOut
	local shed, key = rt.Stats.Security.DgramShed, session.TxU
	session.TxU = nil
	sim.Server.Puff.Fire(player, 1)
	sim.ServerNet.Flush()
	session.TxU = key
	expect(rt.Stats.Security.DgramShed).toBe(shed + 1)
	expect(rt.Stats.Lanes.U.FramesOut).toBe(frames)
	expect(session.Dgram.Count).toBe(0)
end)
