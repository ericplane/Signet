--!nonstrict
-- A missing Instance or a converter refusal can make a request unreadable. The caller
-- must receive Rejected immediately instead of waiting for Timeout.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local refusing = false
local Wrapped = t.Wrap(t.U8, function(v)
	return v
end, function(v)
	if refusing then
		error("not today")
	end
	return v
end)
local loose = { PerSecond = 100, Burst = 100 }
local Bundle = Net.Define("UnreadableCall", {
	Up = Net.ToServer(t.U16),
	Dn = Net.ToClient(t.U16),
	Open = Net.Call(t.Instance.BasePart, t.U8, { RateLimit = loose, Timeout = 10 }),
	Slow = Net.Call(t.Instance.BasePart, t.U8, { RateLimit = { PerSecond = 1, Burst = 1 }, Timeout = 10 }),
	Buy = Net.Call(t.Instance.BasePart, t.U8, { RateLimit = loose, Idempotent = true, Timeout = 10 }),
	Load = Net.Call(Wrapped, t.U8, { RateLimit = loose, Timeout = 10 }),
	Look = Net.CallClient(t.Instance.BasePart, t.U8, { Timeout = 10 }),
})

for _, mode in Harness.Modes do
	describe(`an unreadable request ({mode})`, function()
		local function world()
			refusing = false
			local sim = track.Loopback(Bundle, { Mode = mode })
			local alice = sim.Players[1]
			local part = Instance.new("Part")
			part.Parent = workspace
			local w = { Sim = sim, Alice = alice, C = sim.As(alice), S = sim.Server, Part = part, Handled = 0 }
			-- Remove the Instance from the next n frames that carry one.
			local function lossy(rt, verb, n)
				local send = rt.Transport[verb]
				rt.Transport[verb] = function(lane, ...)
					local args = table.pack(...)
					local first = if verb == "FireClient" then 3 else 2
					if lane == "R" and args.n >= first and n > 0 then
						n -= 1
						args[first] = nil
					end
					send(lane, table.unpack(args, 1, args.n))
				end
			end
			function w.LoseC2S(n)
				lossy(Harness.Client(sim, alice), "FireServer", n)
			end
			function w.LoseS2C(n)
				lossy(Harness.Server(sim), "FireClient", n)
			end
			local function handle()
				w.Handled += 1
				return 7
			end
			for _, name in { "Open", "Slow", "Buy", "Load" } do
				w.S[name].Handle(handle)
			end
			w.C.Look.Handle(handle)
			return w
		end
		local function try(w, face, ...)
			local box = {}
			local args = table.pack(...)
			w.Sim.Spawn(function()
				box.Result = face.Try(table.unpack(args, 1, args.n))
			end)
			return box
		end

		it("answers a client whose Instance the server no longer has", function()
			local w = world()
			local got = {}
			w.S.Up.On(function(_, v)
				table.insert(got, v)
			end)
			w.LoseC2S(1)
			w.C.Up.Fire(1)
			local box = try(w, w.C.Open, w.Part)
			w.C.Up.Fire(2)
			w.Sim.Step(6)
			expect(box.Result).toEqual({ Ok = false, Error = "Rejected" })
			expect(w.Handled).toBe(0)
			expect(got).toEqual({ 1, 2 }) -- rest of the frame still delivered
			-- A missing Instance need not be the player's fault.
			expect(w.Sim.ServerNet.Server.Score(w.Alice)).toBe(0)
			local open = w.Sim.ServerNet.Stats().Definitions["UnreadableCall.Open"]
			expect(open.Dropped.InstanceMissing).toBe(1)
			expect({ open.Received, open.BytesIn }).toEqual({ 0, 0 })
			local again = try(w, w.C.Open, w.Part)
			w.Sim.Step(6)
			expect(again.Result).toEqual({ Ok = true, Value = 7 })
			expect(w.Sim.ServerNet.Stats().Definitions["UnreadableCall.Open"].Received).toBe(1)
			w.Part:Destroy()
		end)

		it("answers a server whose Instance the client does not have", function()
			local w = world()
			w.LoseS2C(1)
			local box = try(w, w.S.Look, w.Alice, w.Part)
			w.Sim.Step(6)
			expect(box.Result).toEqual({ Ok = false, Error = "Rejected" })
			expect(w.Handled).toBe(0)
			w.Part:Destroy()
		end)

		it("answers when a converter refuses the value", function()
			local w = world()
			refusing = true
			local box = try(w, w.C.Load, 5)
			w.Sim.Step(6)
			expect(box.Result).toEqual({ Ok = false, Error = "Rejected" })
			refusing = false
			local again = try(w, w.C.Load, 5)
			w.Sim.Step(6)
			expect(again.Result).toEqual({ Ok = true, Value = 7 })
			w.Part:Destroy()
		end)

		it("does not use up an idempotency key", function()
			local w = world()
			w.LoseC2S(1)
			local box = try(w, w.C.Buy, w.Part, { Key = "order" })
			w.Sim.Step(6)
			expect(box.Result).toEqual({ Ok = false, Error = "Rejected" })
			local again = try(w, w.C.Buy, w.Part, { Key = "order" })
			w.Sim.Step(6)
			expect(again.Result).toEqual({ Ok = true, Value = 7 })
			expect(w.Handled).toBe(1)
			-- A retry gets the stored reply even if the arguments have become
			-- unreadable.
			w.LoseC2S(1)
			local retry = try(w, w.C.Buy, w.Part, { Key = "order" })
			w.Sim.Step(6)
			expect(retry.Result).toEqual({ Ok = true, Value = 7 })
			expect(w.Handled).toBe(1)
			w.Part:Destroy()
		end)

		it("still says RateLimited when that came first", function()
			local w = world()
			w.LoseC2S(5)
			local first = try(w, w.C.Slow, w.Part)
			w.Sim.Step(1)
			local boxes = {}
			for i = 1, 3 do
				boxes[i] = try(w, w.C.Slow, w.Part)
			end
			w.Sim.Step(6)
			expect(first.Result).toEqual({ Ok = false, Error = "Rejected" })
			local limited = 0
			for _, box in boxes do
				if box.Result ~= nil and box.Result.Error == "RateLimited" then
					limited += 1
				end
			end
			expect(limited > 0).toBe(true)
			w.Part:Destroy()
		end)
	end)
end
