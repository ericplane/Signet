--!nonstrict
-- A client waiting for remotes has no flush owner to lose. Nothing should report
-- OWNER_DESTROYED or take over the flush. A failed connection must leave Start free to
-- retry.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Runtime = require(Signet.Runtime)
local Flush = require(Signet.Sched.Flush)
local Log = require(Signet.Features.Log)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

-- Run the callback before Transport.Connect completes on each lane to simulate a wait
-- for replication.
local function slowClient(before)
	local mock = MockNet.New({ Seed = 31 })
	local player = MockNet.AddPlayer(mock)
	local seams = MockNet.ClientSeams(mock, player)
	local connect = seams.Transport.Connect
	local transport = table.clone(seams.Transport)
	transport.Connect = function(lane, handler)
		before(lane, seams.Scheduler)
		return connect(lane, handler)
	end
	local rt = Runtime.New({
		Realm = "Client",
		Name = "ConnectingClient",
		Default = false,
		Transport = transport,
		Clock = seams.Clock,
		Scheduler = seams.Scheduler,
		Entropy = seams.Entropy,
		Host = seams.Host,
	})
	return mock, seams, rt
end

describe("Runtime.Start while the client's remotes replicate", function()
	it("reports no destroyed owner and starts no second flush for a Flush, a send tick or a WaitReady", function()
		local codes = {}
		local connection = Log.OnLog(function(record)
			table.insert(codes, record.Code)
		end)
		local mock, seams, rt = slowClient(function(lane, scheduler)
			if lane == "H" then
				scheduler.Wait()
				scheduler.Wait()
			end
		end)
		local started, problem = false, nil
		seams.Scheduler.Spawn(function()
			local ok, err = pcall(Runtime.Start, rt)
			started, problem = true, if ok then nil else err
		end)
		expect(started).toBe(false)

		Runtime.Flush(rt)
		seams.Scheduler.Spawn(function()
			Runtime.WaitReady(rt, nil, 0.05)
		end)
		expect(Flush.Alive(rt)).toBe(false)
		expect(table.find(codes, "OWNER_DESTROYED")).toBeNil()

		for _ = 1, 5 do
			MockNet.Step(mock)
		end
		expect(problem).toBeNil()
		expect(started).toBe(true)
		expect(rt.State).toBe("Started")
		expect(Flush.Alive(rt)).toBe(true)
		expect(table.find(codes, "OWNER_DESTROYED")).toBeNil()
		Runtime.Stop(rt)
		connection:Disconnect()
	end)

	it("still restarts the flush when its owner really is gone after startup", function()
		local codes = {}
		local connection = Log.OnLog(function(record)
			table.insert(codes, record.Code)
		end)
		local _mock, _seams, rt = slowClient(function() end)
		Runtime.Start(rt)
		expect(Flush.Alive(rt)).toBe(true)
		Flush.Stop(rt)
		Runtime.Flush(rt)
		expect(table.find(codes, "OWNER_DESTROYED")).never.toBeNil()
		expect(Flush.Alive(rt)).toBe(true)
		Runtime.Stop(rt)
		connection:Disconnect()
	end)

	it("rolls back a connect that fails after a wait, without a false report", function()
		local codes = {}
		local connection = Log.OnLog(function(record)
			table.insert(codes, record.Code)
		end)
		local mock, seams, rt = slowClient(function(lane, scheduler)
			if lane == "H" then
				scheduler.Wait()
				error("Signet: Remotes.H must be a RemoteEvent, got Folder", 0)
			end
		end)
		local ok, problem
		seams.Scheduler.Spawn(function()
			ok, problem = pcall(Runtime.Start, rt)
		end)
		Runtime.Flush(rt)
		for _ = 1, 5 do
			MockNet.Step(mock)
		end
		expect(ok).toBe(false)
		expect(tostring(problem)).toMatch("must be a RemoteEvent")
		expect(rt.State).toBe("Created")
		expect(table.find(codes, "OWNER_DESTROYED")).toBeNil()
		Runtime.Stop(rt)
		connection:Disconnect()
	end)
end)
