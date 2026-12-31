--!nonstrict
-- Another player's dirty value must leave the first player's frame unchanged. Compare
-- the logs too when either send throws.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local describe, it, expect, afterEach = Jest.describe, Jest.it, Jest.expect, Jest.afterEach
local Net = Harness.Net
local t = Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local observed = t.Custom({
	Id = "PlayerDispatchAt",
	MinSize = 2,
	MaxSize = 2,
	Write = function(b, at, _v)
		buffer.writeu16(b, at, at)
		return 2
	end,
	Read = function(b, at)
		return buffer.readu16(b, at), 2
	end,
})
local B = Net.Define("PlayerDispatch", {
	Value = Net.Value(t.U8),
	Rel = Net.ToClient(t.U8, { Hot = true }),
	Custom = Net.ToClient(observed, { Hot = true }),
	Fast = Net.ToClient(t.U8, { Delivery = "Latest" }),
})
local caseId = 81199000
-- The walk follows queue order. Queue P's traffic first and add Q's value unless P is
-- alone.
local function setup(first, alone)
	local sim = track.Loopback(B, { Mode = "Off", Players = 2, Seed = 15 })
	sim.Step(4)
	local rt = Harness.Server(sim)
	for _ = 1, 60 do
		if rt.Sched.Active[1] == nil then
			break -- both players drained and unmarked
		end
		sim.Step(1)
	end
	-- Log.Once uses the user ID for flush failures across the VM, so each case needs a
	-- fresh ID.
	caseId += 1
	rt.Host.UserId = function(_)
		return caseId
	end
	local p = next(rt.Sessions)
	local q = next(rt.Sessions, p)
	if first ~= nil then
		first(sim, p)
	end
	if not alone then
		sim.Server.Value.SetFor(q, 99)
	end
	return sim, rt, p, q
end
local function reliable(sim, p)
	sim.Server.Rel.Fire(p, 5)
end
local function onSend(rt, p, cb)
	local transport = rt.Transport
	local fire = transport.FireClient
	transport.FireClient = function(l, player, ...)
		if l == "R" and p == player then
			transport.FireClient = fire
			cb()
		end
		return fire(l, player, ...)
	end
end
-- Capture FLUSH_ERROR for a throw while sending Q's only dirty value or P's reliable
-- record.
local function thrown(kind)
	local sim, rt, p, q = setup(if kind == "value" then nil else reliable)
	if kind == "value" then
		p = q
	end
	local logs = Harness.Logs()
	onSend(rt, p, function()
		error("send failed", 0)
	end)
	sim.ServerNet.Flush()
	logs.Stop()
	local errors = logs.Find("FLUSH_ERROR")
	expect(#errors).toBe(1)
	return errors[1].Message
end
-- Compare traceback frames without line numbers or the frame that made the call.
local function frames(message, sender)
	local out = {}
	for line in string.gmatch(message, "[^\n]+") do
		-- A ModuleScript's own chunk uses the bare name.
		local at = string.gsub(line, '%[string "([^"]*)"%]', "%1")
		if string.find(at, "ReplicatedStorage", 1, true) == 1 and string.find(at, sender, 1, true) == nil then
			table.insert(out, (string.gsub(at, ":%d+", "")))
		end
	end
	return out
end
describe("a send that throws", function()
	it("logs where the frame was made, for a sole dirty value and for a reliable record", function()
		local value, record = thrown("value"), thrown("reliable")
		expect(value).toContain("function valuesOnly")
		expect(record).toContain("function unicastWhole")
		local around = frames(value, "valuesOnly")
		expect(#around > 2).toBe(true)
		expect(around).toEqual(frames(record, "unicastWhole"))
	end)
end)
describe("one player's frame", function()
	for _, alone in { true, false } do
		local when = if alone then "nothing else waits" else "another player's value waits"
		it(`counts the record of a seal that throws ({when})`, function()
			local sim, rt, p = setup(reliable, alone)
			local frame = require(RS.Packages.Signet.Core.CryptoLink).Frame
			local original = frame.Seal
			local logs = Harness.Logs()
			local function count()
				return sim.ServerNet.Stats().Security.RehandshakeDropped
			end
			local before = count()
			frame.Seal = function(kernels, tx, ...)
				if tx == rt.Sessions[p].TxR then
					error("R seal failed", 0)
				end
				return original(kernels, tx, ...)
			end
			local ok, err = pcall(sim.ServerNet.Flush)
			frame.Seal = original
			logs.Stop()
			assert(ok, err)
			expect(#logs.Find("FLUSH_ERROR")).toBe(1)
			expect(count() - before).toBe(1)
		end)
		it(`leaves a nested flush during its send what was fired before that flush ({when})`, function()
			local sim, rt, p = setup(reliable, alone)
			local got = {}
			sim.As(p).Fast.On(function(v)
				table.insert(got, v)
			end)
			onSend(rt, p, function()
				sim.Server.Fast.Fire(p, 19)
				sim.ServerNet.Flush()
			end)
			sim.ServerNet.Flush()
			sim.Server.Fast.Fire(p, 20)
			sim.ServerNet.Flush()
			sim.Step(4)
			expect(got).toEqual({ 19, 20 })
		end)
		it(`stays ahead of a record appended during its send ({when})`, function()
			local sim, rt, p = setup(reliable, alone)
			local got = {}
			sim.As(p).Custom.On(function(v)
				table.insert(got, v)
			end)
			onSend(rt, p, function()
				sim.Server.Custom.Fire(p, 19)
			end)
			sim.ServerNet.Flush()
			sim.ServerNet.Flush()
			sim.Step(4)
			-- The 2 bytes already in flight put the custom writer's cursor at 3.
			expect(got).toEqual({ 3 })
		end)
	end
end)
