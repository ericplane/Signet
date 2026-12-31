--!nonstrict
-- Loopback timings include the mock transport. This benchmark measures its cost alone.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PLAYERS = 100

return {
	Name = "MockNet",
	Setup = function(require)
		local MockNet = require(ReplicatedStorage.DevPackages.SignetTest.MockNet)
		local net = MockNet.New({ Seed = 1, C2SBurst = 1e9, C2SRate = 1e9 })
		local server = MockNet.ServerSeams(net)
		local received = 0
		server.Transport.Connect("R", function()
			received += 1
		end)
		local clients = {}
		for _ = 1, PLAYERS do
			local player = MockNet.AddPlayer(net)
			local client = MockNet.ClientSeams(net, player)
			client.Transport.Connect("R", function()
				received += 1
			end)
			client.Transport.Connect("B", function()
				received += 1
			end)
			table.insert(clients, { Player = player, Seams = client })
		end
		return {
			MockNet = MockNet,
			Net = net,
			Server = server,
			Clients = clients,
			Up = buffer.create(40),
			Down = buffer.create(200),
			Broadcast = buffer.create(1024),
		}
	end,
	Cases = {
		{
			Name = "frame, 100 players, 2 unicast + 1 broadcast each",
			Iterations = 200,
			Run = function(state, iterations)
				local MockNet, net, server = state.MockNet, state.Net, state.Server
				for _ = 1, iterations do
					for _, client in state.Clients do
						client.Seams.Transport.FireServer("R", state.Up)
						server.Transport.FireClient("R", client.Player, state.Down)
					end
					server.Transport.FireAllClients("B", state.Broadcast)
					MockNet.Step(net)
				end
			end,
		},
		{
			Name = "idle frame, 100 players",
			Iterations = 2000,
			Run = function(state, iterations)
				local MockNet, net = state.MockNet, state.Net
				for _ = 1, iterations do
					MockNet.Step(net)
				end
			end,
		},
	},
}
