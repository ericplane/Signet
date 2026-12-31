--!nonstrict
-- Check refusals, replies, logs and preload checkpoints against recorded results. Omit
-- source positions because any edit can move them.
local RS = game:GetService("ReplicatedStorage")
local Jest = require(RS.DevPackages.JestGlobals)
local H = require(script.Parent.Harness)
local C = require(script.Parent.Parent.Codec.CodecHelper)
local Host = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Net, t, root = H.Net, H.Net.T, RS.Packages.Signet
local it, expect, tracker = Jest.it, Jest.expect, H.Tracker()
-- These cases rely on Lune's test hooks or the wording of its tracebacks.
local itLune = if Host.IsLune then it else it.skip
Jest.afterEach(tracker.Cleanup)

local IDIV = "Codec.Put: attempt to perform arithmetic (idiv) on boolean and number"

local function listenerLog(key: string, viaCall: boolean): string
	local frames = if viaCall then { "callListener", "runner" } else { "runner" }
	local out =
		{ `Signet: ReviewOtherListeners.{key} listener error: runtime error: neighbor listener\nstack traceback:\n` }
	table.insert(out, "\t[C]: in function 'error'\n\tSPEC: in function <SPEC>\n")
	for _, f in frames do
		table.insert(out, `\tSched.Dispatch: in function '{f}'\n`)
	end
	table.insert(out, "SPEC\n")
	for _, f in frames do
		table.insert(out, `Sched.Dispatch function {f}\n`)
	end
	return table.concat(out)
end

local function checkpoints(runs: { { any } }): string
	local out = {}
	for _, run in runs do
		for _ = 1, run[2] do
			table.insert(out, run[1])
		end
	end
	return table.concat(out, ",")
end

local function padded(body: string, fill: string, count: number): string
	local out = if body == "" then {} else string.split(body, " ")
	while #out < count do
		table.insert(out, fill)
	end
	return table.concat(out, " ")
end

local function rejected(at: number, body: string): string
	return `{at}/70/0/262144/0/` .. padded("a5 a5 a5" .. (if body == "" then "" else " " .. body), "a5", 96)
end

local function sampled(body: string): string
	return padded(body, "cd", 16)
end

local Expected = {
	["actor-Custom-false"] = "SPEC: Signet: Net.Encode: custom diagnostic",
	["actor-Custom-true"] = "Signet: ReviewExplain.E.FireAll: the encode raised: custom diagnostic",
	["actor-Unknown-false"] = "SPEC: Signet: Net.Encode: the value could not be encoded",
	["actor-Unknown-true"] = "Signet: ReviewExplain.E.FireAll: data: expected nil, a boolean, a finite number, "
		.. "a string, a buffer, a Vector3 or a table of them, at most 16 levels deep and 16 bytes (t.Unknown), got inf",
	["error-array"] = "SPEC: Signet: Net.Encode: " .. IDIV,
	["error-array-send"] = "Signet: ReviewArrayReason.E.Fire: the encode raised: " .. IDIV,
	["handler-trace"] = "Signet: ReviewOtherListeners.Call handler error: neighbor handler\nSPEC\n"
		.. "Rpc.Rpc function runHandler\nRpc.Rpc function OnRequest\n"
		.. "Sched.Dispatch function runEntry\nSched.Dispatch function runner\n",
	["listener-C0"] = listenerLog("C0", true),
	["listener-C1"] = listenerLog("C1", false),
	["listener-C2"] = listenerLog("C2", false),
	["listener-C3"] = listenerLog("C3", true),
	["listener-C4"] = listenerLog("C4", true),
	["listener-C5"] = listenerLog("C5", true),
	["listener-S0"] = listenerLog("S0", true),
	["listener-S1"] = listenerLog("S1", false),
	["listener-S2"] = listenerLog("S2", false),
	["listener-S3"] = listenerLog("S3", true),
	["listener-S4"] = listenerLog("S4", true),
	["listener-S5"] = listenerLog("S5", true),
	["preload-Client-Integrity"] = checkpoints({
		{ "0010000000", 9 },
		{ "0110000000", 2 },
		{ "1110000000", 3 },
		{ "1111000000", 1 },
		{ "1111100000", 1 },
		{ "1111110000", 4 },
		{ "1111110010", 10 },
		{ "1111110011", 1 },
	}),
	["preload-Client-Off"] = checkpoints({
		{ "0010000000", 9 },
		{ "0110000000", 2 },
		{ "1110000000", 3 },
		{ "1111000000", 1 },
		{ "1111100000", 1 },
		{ "1111110000", 4 },
		{ "1111110010", 10 },
		{ "1111110011", 1 },
	}),
	["preload-Server-Integrity"] = checkpoints({
		{ "0010000000", 9 },
		{ "0110000000", 2 },
		{ "1110000000", 3 },
		{ "1111000000", 1 },
		{ "1111100000", 1 },
		{ "1111110000", 3 },
		{ "1111110010", 13 },
		{ "1111110011", 4 },
	}),
	["preload-Server-Off"] = checkpoints({
		{ "0010000000", 4 },
		{ "0110000000", 2 },
		{ "1110000000", 3 },
		{ "1111000000", 1 },
		{ "1111100000", 1 },
		{ "1111110000", 3 },
		{ "1111110010", 13 },
		{ "1111110011", 4 },
	}),
	["reject-CF-Aligned"] = rejected(3, ""),
	["reject-CF-AutoPos"] = rejected(10, "00 17 00"),
	["reject-CF-Exact"] = rejected(3, ""),
	["reject-CF-QuatPos"] = rejected(15, "ff 3c a7 8a 56 57 02 00 03 00"),
	["reject-CF-nonfinite"] = rejected(3, ""),
	["reject-Items-max"] = rejected(13, "02 a5 02 6f 6b 01 71 01 74 04"),
	["reject-Items-policy"] = rejected(19, "02 a5 02 6f 6b 01 71 01 74 04 02 61 62 01 01 03 3c 62 3e"),
	["reject-Items-type"] = rejected(16, "02 a5 02 6f 6b 01 71 01 74 04 02 61 62"),
	["reject-UDim-nan"] = rejected(3, ""),
	["reject-UDim-type"] = rejected(3, ""),
	["reject-UDim2-X"] = rejected(3, ""),
	["reject-UDim2-Y"] = rejected(3, "00 00 80 be fb ff ff ff"),
	["reject-array-F32"] = rejected(8, "03 00 00 00 40"),
	["reject-array-I16"] = rejected(6, "03 02 00"),
	["reject-array-I32"] = rejected(8, "03 02 00 00 00"),
	["reject-array-U16"] = rejected(6, "03 02 00"),
	["reject-array-U32"] = rejected(8, "03 02 00 00 00"),
	["reject-array-U8"] = rejected(5, "03 02"),
	["reject-array-Vector3"] = rejected(16, "03 00 00 80 3f 00 00 00 40 00 00 40 40"),
	["scratch-Bool"] = sampled(""),
	["scratch-F32"] = sampled(""),
	["scratch-Idem"] = sampled("2c 01"),
	["scratch-InvalidNumber"] = sampled(""),
	["scratch-InvalidPlain"] = sampled(""),
	["scratch-InvalidTrio"] = sampled("85 03 00 00 86 03 00 00"),
	["scratch-LongText"] = sampled("03 61 62 63"),
	["scratch-None"] = sampled(""),
	["scratch-ShortStruct"] = sampled("fb 01 23 c1 ab 00"),
	["scratch-Text"] = sampled(""),
	["scratch-U16"] = sampled(""),
	["scratch-U32"] = sampled(""),
	["scratch-U8"] = sampled(""),
	["scratch-WrongType"] = sampled(""),
	["scratch-interrupted-custom"] = sampled("18 17 16 15"),
}

local function normalize(s: string): string
	-- A ModuleScript's own chunk uses the bare name.
	s = string.gsub(s, '%[string "([^"]*)"%]', "%1")
	s = string.gsub(s, "(ReplicatedStorage%.[%w%.]+):%d+", "%1")
	s = string.gsub(s, "ReplicatedStorage%.[%w%.]+%.spec", "SPEC")
	s = string.gsub(s, "ReplicatedStorage%.Packages%.Signet%.([%w%.]+)", "%1")
	return s
end

local function match(key, value)
	expect(Expected[key]).never.toBeNil()
	expect(normalize(value)).toBe(Expected[key])
end

for _, face in { false, true } do
	for _, kind in { "Unknown", "Custom" } do
		itLune("explains the first refused parallel " .. kind .. " (face " .. tostring(face) .. ")", function()
			Host.Raw.SetActor(true)
			local fresh, ran = Host.Raw.NewRequireScope()
			local net = fresh(root)
			local ok, why = pcall(function()
				local writes = 0
				local schema = if kind == "Unknown"
					then net.T.Unknown(16)
					else net.T.Custom({
						Id = "ReviewExplainByte",
						MinSize = 1,
						MaxSize = 1,
						Write = function(b, c, v)
							writes += 1
							if v == "bad" then
								error("custom diagnostic", 0)
							end
							buffer.writeu8(b, c, v)
							return 1
						end,
						Read = function(b, c)
							return buffer.readu8(b, c), 1
						end,
					})
				net.Encode(net.T.U8, 1)
				local bad = if kind == "Unknown" then math.huge else "bad"
				local invoke, scheduled = nil, 0
				if face then
					local def = net.Define("ReviewExplain", { E = net.ToClient(schema, { OnInvalid = "Error" }) })
					local server = def.Server
					fresh(root.Features.ActorOutbox).Schedule = function()
						scheduled += 1
					end
					invoke = server.E.FireAll
				else
					invoke = function(v)
						return net.Encode(schema, v)
					end
				end
				expect(ran(root.Codec.Generic)).toBe(true)
				Host.Raw.SetParallel(true)
				local accepted, message = pcall(invoke, bad)
				local recovered = pcall(invoke, 3)
				Host.Raw.SetParallel(false)
				expect({ accepted, recovered, scheduled, writes }).toEqual({
					false,
					true,
					if face then 1 else 0,
					if kind == "Custom" then 2 else 0,
				})
				match("actor-" .. kind .. "-" .. tostring(face), tostring(message))
			end)
			Host.Raw.SetParallel(false)
			pcall(net.Stop)
			Host.Raw.SetActor(false)
			if not ok then
				error(why, 0)
			end
		end)
	end
end

local probe = t.Custom({
	Id = "ReviewScratchBytes",
	MinSize = 16,
	MaxSize = 16,
	Write = function(b, at, readIt)
		if not readIt then
			buffer.fill(b, at, 0xCD, 16)
		else
			local previous = buffer.readstring(b, at, 16)
			buffer.writestring(b, at, previous)
		end
		return 16
	end,
	Read = function(b, at)
		return C.Hex(buffer.fromstring(buffer.readstring(b, at, 16))), 16
	end,
})
local replyCases = {
	{ "U8", t.U8, 31 },
	{ "U16", t.U16, 300 },
	{ "F32", t.F32, -2.5 },
	{ "U32", t.U32, 0xABCD },
	{ "Bool", t.Bool, false },
	{ "Text", t.String(8), "abc" },
	{ "None", t.None, nil },
	{ "LongText", t.String(100), "abc" },
	{ "Idem", t.U16, 300 },
	{ "ShortStruct", { a = t.U16, b = t.U32 }, { a = 507, b = 0xABC123 } },
	{ "InvalidNumber", t.U16, -1 },
	{ "WrongType", t.U16, false },
	{ "InvalidPlain", t.U32, false },
	{ "InvalidTrio", { a = t.U32, b = t.U32, c = t.U32 }, { a = 901, b = 902, c = -1 } },
}
local replyDefs = { Probe = Net.Call(t.U8, probe) }
for _, row in replyCases do
	replyDefs[row[1]] = Net.Call(t.U8, row[2], if row[1] == "Idem" then { Idempotent = true } else nil)
end
local replies = Net.Define("ReviewNearbyReplies", replyDefs)
for _, row in replyCases do
	local name, v = row[1], row[3]
	it("samples the stream after a " .. name .. " reply", function()
		local sim = tracker.Loopback(replies, { Mode = "Off" })
		local player = sim.Players[1]
		sim.Server.Probe.Handle(function(_, flag)
			return flag == 1
		end)
		sim.Server[name].Handle(function()
			return v
		end)
		local cl = sim.As(player)
		local function call(member, arg, options)
			return sim.Await(function()
				return cl[member].Try(arg, options)
			end)
		end
		expect(call("Probe", 0).Value).toBe(string.rep("cd ", 15) .. "cd")
		local reply = call(name, 0, if name == "Idem" then { Key = "k" } else nil)
		if string.find(name, "Invalid", 1, true) or name == "WrongType" then
			expect(reply).toEqual({ Ok = false, Error = "HandlerError" })
		else
			expect(reply).toEqual({ Ok = true, Value = v })
		end
		local following = call("Probe", 1)
		expect(following.Ok).toBe(true)
		expect(H.PlayerState(sim, player).RpcInFlight).toBe(0)
		match("scratch-" .. name, following.Value)
	end)
end

local items = t.Array(
	t.Struct({
		a = t.String(4),
		b = t.String(4, { AllowControl = true }),
		c = t.Optional(t.String(4, { NoRichText = true })),
		n = t.U8,
	}),
	4
)
local previous = { a = "ok", b = "q", c = "t", n = 4 }
local refCases = {
	{ "UDim-nan", t.UDim, UDim.new(0 / 0, 3) },
	{ "UDim-type", t.UDim, false },
	{ "UDim2-X", t.UDim2, UDim2.new(0 / 0, 3, 0.25, 4) },
	{ "UDim2-Y", t.UDim2, UDim2.new(-0.25, -5, math.huge, 3) },
	{ "CF-Aligned", t.CFrame({ Rotation = "Aligned" }), CFrame.Angles(0.1, 0, 0) },
	{ "CF-Exact", t.CFrame({ Rotation = "Exact" }), CFrame.new(2, 3, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0) },
	{ "CF-AutoPos", t.CFrame({ Position = t.I16 }), CFrame.new(23, 32768, 12) },
	{
		"CF-QuatPos",
		t.CFrame({ Rotation = "Quat", Position = t.I16 }),
		CFrame.new(2, 3, 32768) * CFrame.Angles(0.3, 0.2, 0.5),
	},
	{ "CF-nonfinite", t.CFrame(), CFrame.new(1, 2, 3, 0 / 0, 0, 0, 0, 1, 0, 0, 0, 1) },
	{ "Items-max", items, { previous, { a = "abcde", b = "", n = 1 } } },
	{ "Items-policy", items, { previous, { a = "ab", b = string.char(1), c = "<b>", n = 1 } } },
	{ "Items-type", items, { previous, { a = "ab", b = false, c = "", n = 1 } } },
}
for _, row in
	{
		{ "U8", t.U8, 256 },
		{ "I16", t.I16, -32769 },
		{ "I32", t.I32, 2147483648 },
		{ "U16", t.U16, 65536 },
		{ "U32", t.U32, -1 },
		{ "F32", t.F32, math.huge },
		{ "Vector3", t.Vector3(), vector.create(2, 0 / 0, 3) },
	}
do
	local good = if row[1] == "Vector3" then vector.create(1, 2, 3) else 2
	table.insert(refCases, { "array-" .. row[1], t.Array(row[2], 4), { good, row[3], good } })
end
for _, row in refCases do
	local name, schema, value = table.unpack(row)
	it("matches the complete refused " .. name .. " destination", function()
		local codec = C.Codec(schema, "C2S")
		local stream = C.Writer.NewStream(96)
		buffer.fill(stream.Buf, 0, 0xA5, 96)
		local dest, at, status = codec.Encode(stream, stream.Buf, 3, value)
		expect(status).toBe(C.Status.EncodeFail)
		if string.sub(name, 1, 5) == "Items" then
			expect(type(codec.Private.Plan.ItemsWriter)).toBe("function")
		end
		match(
			"reject-" .. name,
			table.concat({ at, status, stream.Heap, stream.GenericLeft, stream.RefN, C.Hex(dest) }, "/")
		)
	end)
end

it("preserves the error reported for a metatable-backed array with a wrong-type element", function()
	local ok, why = pcall(Net.Encode, t.Array(t.U8, 4), setmetatable({ 7, false }, {}))
	expect(ok).toBe(false)
	match("error-array", tostring(why))
end)

local listenerDefs = {}
local signatures = {
	function() end,
	function(_a) end,
	function(_a, _b) end,
	function(_a, _b, _c) end,
	function(_a, _b, _c, _d) end,
	function(_a, _b, _c, _d, _e) end,
}
for _, dir in { "C", "S" } do
	local make = if dir == "C" then Net.ToClientArgs else Net.ToServerArgs
	for n = 0, 5 do
		local argTypes = table.create(n, t.U8)
		listenerDefs[dir .. n] = make(signatures[n + 1])(table.unpack(argTypes))
	end
end
listenerDefs.Call = Net.Call(t.U8, t.U8)
local listen = Net.Define("ReviewOtherListeners", listenerDefs)
for _, dir in { "C", "S" } do
	for n = 0, 5 do
		local key = dir .. n
		itLune("matches the complete log and delivered arity for " .. key, function()
			local sim = tracker.Loopback(listen, { Mode = "Off" })
			local p = sim.Players[1]
			H.Server(sim).Studio, H.Client(sim, p).Studio = false, false
			local server, client = sim.Server[key], sim.As(p)[key]
			local target = if dir == "C" then client else server
			local argc, calls = {}, 0
			target.On(function(...)
				local args = table.pack(...)
				calls += 1
				if dir == "S" then
					expect(args[1]).toBe(p)
				end
				table.insert(argc, args.n)
				if calls == 1 then
					error("neighbor listener", 0)
				end
			end)
			local args = table.create(n, 6)
			local log = H.Logs()
			for _ = 1, 3 do
				if dir == "C" then
					server.Fire(p, table.unpack(args))
				else
					client.Fire(table.unpack(args))
				end
			end
			sim.Step(4)
			local err = log.Find("LISTENER_ERROR")
			log.Stop()
			expect(argc).toEqual(table.create(3, if dir == "C" then n else n + 1))
			expect(#err).toBe(1)
			match("listener-" .. key, err[1].Message)
		end)
	end
end
itLune("matches the complete handler log and the recovery reply", function()
	local sim = tracker.Loopback(listen, { Mode = "Off" })
	local p = sim.Players[1]
	sim.Server.Call.Handle(function(_, v)
		if v == 0 then
			error("neighbor handler", 0)
		end
		return v
	end)
	local log = H.Logs()
	local cl = sim.As(p)
	local bad = sim.Await(function()
		return cl.Call.Try(0)
	end)
	local good = sim.Await(function()
		return cl.Call.Try(2)
	end)
	local errors = log.Find("HANDLER_ERROR")
	log.Stop()
	expect({ bad, good, H.PlayerState(sim, p).RpcInFlight, #errors }).toEqual({
		{ Ok = false, Error = "HandlerError" },
		{ Ok = true, Value = 2 },
		0,
		1,
	})
	match("handler-trace", errors[1].Message)
end)

for _, mode in { "Off", "Integrity" } do
	for _, realm in { "Server", "Client" } do
		itLune("matches every " .. realm .. " preload checkpoint in " .. mode, function()
			local fresh, loaded = Host.Raw.NewRequireScope()
			local net = fresh(root)
			local rtApi, mockApi = net._Internal.Runtime, H.MockNet
			local mock = mockApi.New({ Seed = 1, FakePlayers = net._Internal.FakePlayers })
			local player = if realm == "Client" then mockApi.AddPlayer(mock) else nil
			local seams = if player then mockApi.ClientSeams(mock, player) else mockApi.ServerSeams(mock)
			local paths, clock = {}, 0
			local modules = {
				root.Codec.Generic,
				root.Codec.Quant,
				root.Codec.Refs,
				root.Codec.Writer,
				root.Codec.Reader,
				root.Sched.Stream,
				root.Codec.Items,
				root.Codec.Delta,
				root.Wire.Records,
				root.Rpc.Rpc,
			}
			seams.Clock.Cpu = function()
				clock += 1
				return clock
			end
			local wait = seams.Scheduler.Wait
			seams.Scheduler.Wait = function(...)
				local bits = {}
				for i, m in modules do
					bits[i] = if loaded(m) then "1" else "0"
				end
				table.insert(paths, table.concat(bits))
				return wait(...)
			end
			local rt = rtApi.New({
				Realm = realm,
				Name = "ReviewPreloadCheck",
				Default = false,
				Config = { Profile = { Mode = mode } },
				Transport = seams.Transport,
				Clock = seams.Clock,
				Scheduler = seams.Scheduler,
				Entropy = seams.Entropy,
				Host = seams.Host,
			})
			local bundle = net.Define("ReviewPreloadCheck", { E = net.ToClient(net.T.U8) })
			rtApi.Register(rt, net._Internal.BundleRecord(bundle))
			local done, why = false, nil
			mockApi.Spawn(mock, function()
				local ok, result = pcall(rtApi.Preload, rt, function()
					return rt.State == "Created"
				end)
				done, why = true, if ok then nil else result
			end)
			for _ = 1, 900 do
				if done then
					break
				end
				mockApi.Step(mock)
			end
			rtApi.Stop(rt)
			mockApi.Destroy(mock)
			expect({ done, why == nil, #paths > 10 }).toEqual({ true, true, true })
			match("preload-" .. realm .. "-" .. mode, table.concat(paths, ","))
		end)
	end
end

it("reports the refused array send and delivers the following valid array", function()
	local def = Net.Define(
		"ReviewArrayReason",
		{ E = Net.ToClient(t.Array(t.U8, 4), { OnInvalid = "Error", Broadcast = "Never" }) }
	)
	local sim = tracker.Loopback(def, { Mode = "Off" })
	local p = sim.Players[1]
	local heard = {}
	sim.As(p).E.On(function(v)
		table.insert(heard, v)
	end)
	local ok, why = pcall(sim.Server.E.Fire, p, setmetatable({ 7, false }, {}))
	expect(ok).toBe(false)
	sim.Server.E.Fire(p, { 1, 2 })
	sim.Step(3)
	expect(heard).toEqual({ { 1, 2 } })
	match("error-array-send", tostring(why))
end)

it("samples reply storage after an interrupted custom encoder", function()
	local interrupted = t.Custom({
		Id = "ReviewHalfCustom",
		MinSize = 8,
		MaxSize = 8,
		Write = function(b, c, v)
			buffer.writeu32(b, c, 0x15161718)
			if v then
				error("custom refused mid-write", 0)
			end
			buffer.writeu32(b, c + 4, 0x21222324)
			return 8
		end,
		Read = function(b, c)
			return buffer.readu32(b, c + 4), 8
		end,
	})
	local def =
		Net.Define("ReviewInterruptedReply", { Probe = Net.Call(t.U8, probe), Change = Net.Call(t.U8, interrupted) })
	local sim = tracker.Loopback(def, { Mode = "Off" })
	local p = sim.Players[1]
	local cl = sim.As(p)
	sim.Server.Probe.Handle(function(_, v)
		return v == 1
	end)
	sim.Server.Change.Handle(function(_, v)
		return v == 1
	end)
	local function call(k, v)
		return sim.Await(function()
			return cl[k].Try(v)
		end)
	end
	expect(call("Probe", 0).Ok).toBe(true)
	expect(call("Change", 1)).toEqual({ Ok = false, Error = "HandlerError" })
	local following = call("Probe", 1)
	expect(following.Ok).toBe(true)
	expect(call("Change", 0)).toEqual({ Ok = true, Value = 0x21222324 })
	expect(H.PlayerState(sim, p).RpcInFlight).toBe(0)
	match("scratch-interrupted-custom", following.Value)
end)
