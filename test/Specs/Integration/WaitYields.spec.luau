--!nonstrict
-- A sort comparator or metamethod cannot yield. Wait must raise like Invoke and leave
-- no waiter behind, or the next event could resume the thread during an unrelated wait.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Harness = require(script.Parent.Harness)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local t = Net.T

local Bundle = Net.Define("IntegrationWaitYields", {
	Up = Net.ToServer(t.U8),
	Down = Net.ToClient(t.U8),
})

local track = Harness.Tracker()
afterEach(track.Cleanup)

describe("Wait in code that cannot yield", function()
	for _, side in { "server", "client" } do
		it(`raises on the {side} and registers nothing`, function()
			local sim = track.Loopback(Bundle)
			local alice = sim.Players[1]
			local event = if side == "server" then sim.Server.Up else sim.As(alice).Down
			local function fire(value: number)
				if side == "server" then
					sim.As(alice).Up.Fire(value)
				else
					sim.Server.Down.Fire(alice, value)
				end
				sim.Step(2)
			end
			local raised, resumed = nil, "waiting"
			sim.Spawn(function()
				local _
				_, raised = pcall(function()
					return #setmetatable({}, {
						__len = function()
							event.Wait()
							return 1
						end,
					})
				end)
				resumed = tostring(sim.Wait(0.5)) -- unrelated wait on the same thread
			end)
			expect(raised).toContain("Wait yields; call it from a task or script thread")
			fire(7)
			expect(resumed).toBe("waiting")
			sim.Run(0.6)
			expect(resumed).never.toBe("waiting")

			local got = {}
			sim.Spawn(function()
				for _ = 1, 2 do
					local args = table.pack(event.Wait())
					table.insert(got, args[args.n])
				end
			end)
			fire(8)
			-- No listener sees 7 on arrival, so it waits for the first caller.
			expect(got).toEqual({ 7, 8 })
		end)
	end
end)
