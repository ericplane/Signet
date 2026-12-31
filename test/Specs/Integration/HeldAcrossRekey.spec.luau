--!nonstrict
-- A rekey must preserve records waiting for the server to register a define.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local track = Harness.Tracker()
afterEach(track.Cleanup)

local ServerSession = require(ReplicatedStorage.Packages.Signet.Session.Server)

local Base = Net.Define("HeldAcrossRekeyBase", { Ping = Net.ToServer(t.U8) })
local Late = Net.Define("HeldAcrossRekeyLate", { Note = Net.ToServer(t.U8) })
local lateRecord = Harness.Internal.BundleRecord(Late)

local function start(mode)
	local Runtime = Harness.Internal.Runtime
	local Faces = Harness.Internal.Faces
	local sim = track.Loopback(Base, { Mode = mode })
	local alice = sim.Players[1]
	local client = Harness.Client(sim, alice)
	Runtime.Register(client, lateRecord)
	local face = Faces.Build(client, lateRecord, "Client")
	for i = 1, 3 do
		-- No server script has required the define, so these records wait.
		face.Note.Fire(i)
	end
	sim.Step(3)
	local got = {}
	local function serverRequires()
		local server = Harness.Server(sim)
		Runtime.Register(server, lateRecord)
		Faces.Build(server, lateRecord, "Server").Note.On(function(_, v)
			table.insert(got, v)
		end)
	end
	return sim, alice, face, got, serverRequires
end

for _, mode in Harness.Modes do
	describe(`Records held for a define the server requires late (Mode {mode})`, function()
		it("arrive once the server requires it (the control)", function()
			local sim, _, face, got, serverRequires = start(mode)
			serverRequires()
			sim.Step(6)
			face.Note.Fire(4)
			sim.Step(6)
			expect(got).toEqual({ 1, 2, 3, 4 })
		end)

		it("arrive when the server requires it as the session re-keys", function()
			local sim, alice, face, got, serverRequires = start(mode)
			local session = Harness.Session(sim, alice)
			local generation = session.Generation
			ServerSession.Rehello(Harness.Server(sim), session, 2)
			-- DEFINES follows REHELLO under the previous keys. The new Welcome
			-- includes the define.
			serverRequires()
			Harness.StepUntil(sim, function()
				return Harness.Ready(sim, alice) and session.Generation > generation
			end, 1200, "Ready after the re-key")
			sim.Run(1)
			face.Note.Fire(4)
			sim.Step(6)
			expect(got).toEqual({ 1, 2, 3, 4 })
		end)
	end)
end
