--!nonstrict
-- Edit mode and story viewers can reload a module with different types without ever
-- starting the engine. Check that both faces pick up the changes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Net = require(ReplicatedStorage.Packages.Signet)
local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)

local it, expect = JestGlobals.it, JestGlobals.expect
local Internal, t = Net._Internal, Net.T

for _, realm in { "Client", "Server" } do
	it(`a {string.lower(realm)} takes the new types, and members that come and go`, function()
		local mock = MockNet.New({ Seed = 5 })
		local seams = if realm == "Client"
			then MockNet.ClientSeams(mock, MockNet.AddPlayer(mock))
			else MockNet.ServerSeams(mock)
		local rt = Internal.Runtime.New({
			Realm = realm,
			Name = "ReloadCold",
			Default = false,
			Transport = seams.Transport,
			Clock = seams.Clock,
			Scheduler = seams.Scheduler,
			Entropy = seams.Entropy,
			Host = seams.Host,
		})
		for n, schema in { t.U8, t.U16, t.U16, t.U8 } do
			local record = Internal.BundleRecord(Net.Define("ReloadCold", {
				Both = Net.Duplex(schema),
				Score = Net.Value(schema, { Default = 3 }),
				Odd = if n % 2 == 1 then Net.ToServer(schema) else nil,
			}))
			expect(Internal.Runtime.Register(rt, record).Record).toBe(record)
			local face = Internal.Faces.Build(rt, record, realm)
			expect(face.Score.Get()).toBe(3)
		end
		expect(rt._EngineState).toBe("Cold")
		MockNet.Destroy(mock)
	end)
end
