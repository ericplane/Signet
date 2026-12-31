--!nonstrict
-- A misspelt optional field raises an error on every sender in Studio and the
-- simulator. A live sender ignores the field like any other extra key.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Signet = ReplicatedStorage.Packages.Signet

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local itLune = if TestHost.IsLune then it else it.skip
local Env = require(Signet.Core.Env)
local Define = require(Signet.Schema.Define)
local Net, t = Harness.Net, Harness.Net.T
local track = Harness.Tracker()
afterEach(track.Cleanup)

local Stat = { Id = t.U8, Health = t.Optional(t.U8) }
local Loose = { PerSecond = 600, Burst = 1200 }
local bundle = Net.Define("MisnamedField", {
	Up = Net.ToServer(Stat, { RateLimit = Loose }),
	UpArgs = Net.ToServerArgs(function(_id: number, _stat: any) end, { RateLimit = Loose })(t.U8, t.Struct(Stat)),
	UpLatest = Net.ToServer(Stat, { RateLimit = Loose, Delivery = "Latest" }),
	UpUnordered = Net.ToServer(Stat, { RateLimit = Loose, Delivery = "Unordered" }),
	Down = Net.ToClient(Stat),
	DownBig = Net.ToClient({ Id = t.U8, Health = t.Optional(t.U8), Name = t.String(200) }),
	DownLatest = Net.ToClient(Stat, { Delivery = "Latest" }),
	DownNear = Net.ToClient(Stat, { Delivery = "Latest", LatestKey = "Id" }),
	DownUnreliable = Net.ToClient(Stat, { Delivery = "Unreliable" }),
	DownRows = Net.ToClient(t.Array(t.Struct(Stat), 200), { Delivery = "Unreliable", Chunk = true }),
	Quiet = Net.ToClient(Stat, { OnInvalid = "Drop" }),
	Ask = Net.Call(Stat, Stat, { RateLimit = Loose }),
	AskClient = Net.CallClient(Stat, Stat),
	Plain = Net.Value(t.Struct(Stat), { Default = { Id = 0 } }),
	Delta = Net.Value(t.Struct(Stat), { Default = { Id = 0 }, Delta = true }),
	Keyed = Net.Value(t.Map(t.U8, t.Struct(Stat), 8), { Default = {}, Delta = true }),
})
local WRONG = { Id = 1, Helth = 5 }
local SAID = "Helth is not in the schema and would not be sent (did you mean 'Health'?)"

local function raises(verb: string, path: string, fn: (...any) -> ...any, ...)
	local ok, err = pcall(fn, ...)
	expect(ok).toBe(false)
	expect((string.gsub(tostring(err), "^[^\n]-:%d+: ", ""))).toBe(`Signet: MisnamedField.{verb}: {path}{SAID}`)
end

describe("a misspelled optional field", function()
	it("raises on every event verb, again after a right send armed the member", function()
		local sim = track.Loopback(bundle, { Players = 2 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local server, client = sim.Server, sim.As(alice)
		local group = sim.ServerNet.Group("Team")
		group:Add(alice)
		local got = {}
		client.Down.On(function(v)
			table.insert(got, v)
		end)
		for _ = 1, 3 do
			for _, name in { "Up", "UpLatest", "UpUnordered" } do
				raises(`{name}.Fire`, "data.", client[name].Fire, WRONG)
				client[name].Fire({ Id = 1, Health = 5 })
				client[name].Fire({ Id = 1, Armor = 5 })
			end
			raises("UpArgs.Fire", "argument 2.", client.UpArgs.Fire, 1, WRONG)
			for _, name in { "Down", "DownLatest", "DownNear", "DownUnreliable" } do
				local face = server[name]
				raises(`{name}.Fire`, "data.", face.Fire, alice, WRONG)
				raises(`{name}.FireAll`, "data.", face.FireAll, WRONG)
				local ok, err = pcall(face.FireAllEach, { { Id = 2 }, WRONG })
				expect(ok).toBe(false)
				local tail = `Signet: MisnamedField.{name}.FireAll: data.{SAID} (value 2 of FireAllEach's list)`
				expect(string.sub(tostring(err), -#tail)).toBe(tail)
				raises(`{name}.FireList`, "data.", face.FireList, { alice, bob }, WRONG)
				raises(`{name}.FireExcept`, "data.", face.FireExcept, bob, WRONG)
				raises(`{name}.FireFilter`, "data.", face.FireFilter, function()
					return true
				end, WRONG)
				raises(`{name}.FireGroup`, "data.", face.FireGroup, group, WRONG)
			end
			raises("DownBig.FireAll", "data.", server.DownBig.FireAll, { Id = 1, Helth = 5, Name = "x" })
			raises("DownRows.Fire", "data[2].", server.DownRows.Fire, alice, { { Id = 1 }, WRONG })
			raises("DownRows.FireAll", "data[2].", server.DownRows.FireAll, { { Id = 1 }, WRONG })
			sim.Step()
			table.clear(got)
			server.Down.Fire(alice, { Id = 3, Health = 7 })
			server.Down.FireAll({ Id = 4, Speed = 7 })
			sim.Step()
			expect(got).toEqual({ { Id = 3, Health = 7 }, { Id = 4 } })
		end
	end)

	it("raises on calls and fails a reply", function()
		local sim = track.Loopback(bundle, { Players = 1 })
		local alice = sim.Players[1]
		local logs = Harness.Logs()
		sim.Server.Ask.Handle(function(_, v)
			return if v.Id == 1 then WRONG else { Id = v.Id, Health = 9 }
		end)
		sim.As(alice).AskClient.Handle(function(v)
			return v
		end)
		local ok, err = sim.Await(function()
			return pcall(sim.As(alice).Ask.Invoke, WRONG)
		end)
		expect(ok).toBe(false)
		expect(err).toContain(`MisnamedField.Ask.Invoke: data.{SAID}`)
		ok, err = sim.Await(function()
			return pcall(sim.Server.AskClient.Invoke, alice, WRONG)
		end)
		expect(ok).toBe(false)
		expect(err).toContain(`MisnamedField.AskClient.Invoke: data.{SAID}`)
		local result = sim.Await(function()
			return sim.As(alice).Ask.Try({ Id = 1 })
		end)
		expect(result.Ok).toBe(false)
		result = sim.Await(function()
			return sim.As(alice).Ask.Try({ Id = 2 })
		end)
		expect(result).toEqual({ Ok = true, Value = { Id = 2, Health = 9 } })
		local said = 0
		for _, record in logs.Records do
			if string.find(record.Message, `reply failed the response schema: data.{SAID}`, 1, true) then
				said += 1
			end
		end
		logs.Stop()
		expect(said).toBe(1)
	end)

	it("raises on every value verb, with and without Delta", function()
		local sim = track.Loopback(bundle, { Players = 1 })
		local alice = sim.Players[1]
		local group = sim.ServerNet.Group("Team")
		group:Add(alice)
		for _, name in { "Plain", "Delta" } do
			local face = sim.Server[name]
			raises(`{name}.Set`, "data.", face.Set, WRONG)
			raises(`{name}.SetFor`, "data.", face.SetFor, alice, WRONG)
			raises(`{name}.SetForGroup`, "data.", face.SetForGroup, group, WRONG)
			face.Set({ Id = 1, Health = 5, Helth = 6 })
			raises(`{name}.Set`, "data.", face.Set, WRONG)
			sim.Step()
			expect(sim.As(alice)[name].Get()).toEqual({ Id = 1, Health = 5 })
		end
		local keyed = sim.Server.Keyed
		raises("Keyed.Set", "data[3].", keyed.Set, { [3] = WRONG })
		raises("Keyed.Patch", "data[3].", keyed.Patch, { [3] = WRONG })
		raises("Keyed.PatchFor", "data[3].", keyed.PatchFor, alice, { [3] = WRONG })
		raises("Keyed.PatchForGroup", "data[3].", keyed.PatchForGroup, group, { [3] = WRONG })
		keyed.Patch({ [3] = { Id = 1, Health = 5 } })
		sim.Step()
		expect(sim.As(alice).Keyed.Get()).toEqual({ [3] = { Id = 1, Health = 5 } })
	end)

	it("OnInvalid = Drop drops it and says so, as any invalid value", function()
		local sim = track.Loopback(bundle, { Players = 1 })
		local logs = Harness.Logs()
		sim.Server.Quiet.FireAll(WRONG)
		sim.Server.Quiet.Fire(sim.Players[1], { Id = 1, Health = 5 })
		logs.Stop()
		local stats = sim.ServerNet.Stats().Definitions["MisnamedField.Quiet"]
		expect({ stats.Sent, stats.Dropped.Invalid, #logs.Records }).toEqual({ 1, 1, 1 })
		expect(logs.Records[1].Code).toBe("SEND_INVALID")
		expect(logs.Records[1].Message).toBe(`Signet: MisnamedField.Quiet.FireAll: data.{SAID}`)
	end)

	it("raises in Net.Encode, and for a Default when Studio defines it", function()
		track.Loopback(bundle, { Players = 1 })
		local ok, err = pcall(Net.Encode, t.Struct({ Seed = t.U8, Health = t.Optional(t.U8) }), { Seed = 1, Helth = 2 })
		expect(ok).toBe(false)
		expect(err).toContain(`Signet: Net.Encode: data.{SAID}`)
		local function define(name)
			return pcall(Net.Define, name, { V = Net.Value(t.Struct(Stat), { Default = WRONG }) })
		end
		Env.Override({ Studio = false })
		expect((define("MisnamedFieldLive"))).toBe(true)
		Env.Override({ Studio = true })
		ok, err = define("MisnamedFieldStudio")
		Env.Override(nil)
		expect(ok).toBe(false)
		expect(err).toContain(`MisnamedFieldStudio.V: default.{SAID}`)
	end)
end)

itLune("raises in a Studio script that encodes before Signet has started", function()
	local read = TestHost.Raw.NewRequireScope({})
	local net = read(Signet)
	read(Signet.Core.Env).Override({ Studio = true })
	local schema = net.T.Struct({ Seed = net.T.U8, Health = net.T.Optional(net.T.U8) })
	local ok, err = pcall(net.Encode, schema, { Seed = 1, Helth = 2 })
	expect(ok).toBe(false)
	expect(err).toContain(SAID)
	expect((pcall(net.Encode, schema, { Seed = 1, Health = 2 }))).toBe(true)
end)

describe("a live server", function()
	it("sends the value without the field", function()
		Env.CheckNames = false
		Env.Override({ Studio = false })
		local live = Net.Define("MisnamedFieldOff", { Down = Net.ToClient(Stat) })
		local payload = Define.Record(live).ByPath.Down.Payload.S2C
		-- Check the payload before the simulator can enable name checks.
		expect(payload.Misnamed).toBeNil()
		Env.Override(nil)
		local sim = track.Loopback(live, { Players = 1 })
		local got
		sim.As(sim.Players[1]).Down.On(function(v)
			got = v
		end)
		sim.Server.Down.FireAll(WRONG)
		sim.Step()
		expect(got).toEqual({ Id = 1 })
	end)
end)
