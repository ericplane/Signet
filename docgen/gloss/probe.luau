--!strict
-- Gloss needs concrete schemas to inspect the types Signet produces. One member of each
-- kind covers all twelve faces and the three tuple forms. Mount this fixture in the
-- place and select it with the fixture setting under [probe].
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Item = t.Struct({ id = t.U16, name = t.String(32) })

return Net.Define("Probe", {
	-- Hit pairs ServerListener with ClientFirer.
	Hit = Net.ToServer(t.Struct({ target = t.U16, power = t.F32 })),
	-- Score pairs ServerFirer with ClientListener.
	Score = Net.ToClient(t.U32),
	-- Chat pairs ServerDuplex with ClientDuplex.
	Chat = Net.Duplex(t.String(200)),
	-- Buy pairs ServerResponder with ClientRequester.
	Buy = Net.Call({ item = t.U16, qty = t.Int(1, 99) }, t.Result(Item, t.Enum("sold-out", "poor"))),
	-- Confirm pairs ServerRequester with ClientResponder.
	Confirm = Net.CallClient(t.String(80), t.Bool),
	-- Health pairs ServerValue with ClientValue.
	Health = Net.Value(t.U8),
	-- Move pairs ServerListenerArgs with ClientFirerArgs.
	Move = Net.ToServerArgs(function(position: Vector3, speed: number) end)(t.Vector3(), t.F32),
	-- Shout pairs ServerFirerArgs with ClientListenerArgs.
	Shout = Net.ToClientArgs(function(text: string, loud: boolean) end)(t.String(80), t.Bool),
	-- Sell pairs ServerResponderArgs with ClientRequesterArgs.
	Sell = Net.CallArgs(function(item: string, qty: number) end)(t.Bool, t.String(32), t.U8),
})
