--!nonstrict
-- A failed write can leave bytes visible to later writers. Listener errors and
-- disconnects also have observable effects on logs and batch delivery.

local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local Net, t = H.Net, H.Net.T
local it, expect = Jest.it, Jest.expect
local track = H.Tracker()
Jest.afterEach(track.Cleanup)

local bufferSeen, offsetSeen
local witness = t.Custom({
	Id = "ReviewEncoderWitness",
	MinSize = 1,
	MaxSize = 1,
	Write = function(b, c, value)
		buffer.writeu8(b, c, value)
		bufferSeen, offsetSeen = b, c
		return 1
	end,
	Read = function(b, c)
		return buffer.readu8(b, c), 1
	end,
})

it("preserves bytes visible to an earlier custom writer when the following UDim2 refuses", function()
	local record = t.Struct({ a = witness, z = t.UDim2 })
	bufferSeen = nil
	local ok = pcall(Net.Encode, record, { a = 37, z = UDim2.new(0.5, 5, 0 / 0, 0) })
	expect(ok).toBe(false)
	expect(bufferSeen ~= nil).toBe(true)
	expect({
		buffer.readu8(bufferSeen, offsetSeen),
		buffer.readf32(bufferSeen, offsetSeen + 1),
		buffer.readi32(bufferSeen, offsetSeen + 5),
	}).toEqual({ 37, 0.5, 5 })
	bufferSeen = nil
end)

local bundle = Net.Define("ReviewObservables196", {
	Three = Net.ToClientArgs(function(_a, _b, _c) end)(t.U8, t.U16, t.U8),
	Four = Net.ToClientArgs(function(_a, _b, _c, _d) end)(t.U8, t.U16, t.U8, t.U16),
	Reply = Net.ToServer(t.U8),
})
for _, key in { "Three", "Four" } do
	it("keeps the listener traceback on Net.OnLog for " .. key, function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local calls = 0
		local player = sim.Players[1]
		H.Client(sim, player).Studio = false
		local face = sim.As(player)[key]
		face.On(function()
			calls += 1
			if calls == 1 then
				error("review listener", 0)
			end
		end)
		local log = H.Logs()
		for i = 1, 5 do
			if key == "Three" then
				sim.Server.Three.Fire(player, i, 310, 3)
			else
				sim.Server.Four.Fire(player, i, 310, 3, 429)
			end
		end
		sim.Step(3)
		local records = log.Find("LISTENER_ERROR")
		log.Stop()
		expect(calls).toBe(5)
		expect(#records).toBe(1)
		expect(records[1].Message).toContain("review listener")
		expect(records[1].Message).toContain("callListener")
	end)

	it("keeps batch order and arity across disconnect and send for " .. key, function()
		local sim = track.Loopback(bundle, { Mode = "Off" })
		local player = sim.Players[1]
		local face = sim.As(player)
		local heard, replies = {}, {}
		sim.Server.Reply.On(function(p, v)
			expect(p).toBe(player)
			table.insert(replies, v)
		end)
		local m = face[key]
		local first, second
		first = m.On(function(...)
			local args = table.pack(...)
			table.insert(heard, { 1, args.n, args[1] })
			first:Disconnect()
			second:Disconnect()
			m.On(function(v)
				table.insert(heard, { 3, v })
			end)
			face.Reply.Fire(args[1])
		end)
		second = m.On(function(v)
			table.insert(heard, { 2, v })
		end)
		for i = 1, 5 do
			if key == "Three" then
				sim.Server.Three.Fire(player, i, 310, 3)
			else
				sim.Server.Four.Fire(player, i, 310, 3, 429)
			end
		end
		sim.Step(5)
		expect({ heard, replies }).toEqual({
			{ { 1, if key == "Three" then 3 else 4, 1 }, { 3, 2 }, { 3, 3 }, { 3, 4 }, { 3, 5 } },
			{ 1 },
		})
	end)
end

it("reads the previous UDim2 prefix in a later successful custom send", function()
	local echo = t.Custom({
		Id = "ReviewBuffer196",
		MinSize = 8,
		MaxSize = 8,
		Write = function(b, c, dosample)
			local n = if dosample then buffer.readi32(b, c + 4) else 0
			buffer.writei32(b, c, n)
			buffer.writei32(b, c + 4, 0)
			return 8
		end,
		Read = function(b, c)
			return buffer.readi32(b, c), 8
		end,
	})
	local opts = { OnInvalid = "Error", Hot = true, Priority = "Bulk", Broadcast = "Never" }
	local def = Net.Define("ReviewStreamReuse196", {
		Echo = Net.ToClient(echo, opts),
		Bad = Net.ToClient(t.UDim2, opts),
	})
	local sim = track.Loopback(def, { Mode = "Off" })
	local player = sim.Players[1]
	local got = {}
	sim.As(player).Echo.On(function(n)
		table.insert(got, n)
	end)
	sim.Step(3)
	sim.Server.Echo.Fire(player, false)
	sim.Step(3)
	local ok = pcall(sim.Server.Bad.Fire, player, UDim2.new(0.5, 5, 0 / 0, 0))
	expect(ok).toBe(false)
	sim.Server.Echo.Fire(player, true)
	sim.Step(3)
	expect(got).toEqual({ 0, 5 })
end)
