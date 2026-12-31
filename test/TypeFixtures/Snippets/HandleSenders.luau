--!strict
-- A server sends a model, or forwards a handle it received, through every codec that carries a t.Handle.
local Net = require(game:GetService("ReplicatedStorage").Packages.Signet)
local t = Net.T
local handle = t.Handle(t.Instance.Model)
local selection = Net.Define("HandleSenders", {
	Choose = Net.ToClient(handle),
	Many = Net.ToClient({ handle }),
	List = Net.ToClient(t.Array(handle, 4)),
	Batch = Net.ToClient(t.Set(handle, 4)),
	Counts = Net.ToClient(t.Map(handle, t.U8, 4)),
})
return function(player: Player, model: Model, received: Net.Handle<Model>)
	local send = selection.Server
	send.Choose.Fire(player, received)
	send.List.Fire(player, { model })
	send.Many.Fire(player, { model })
	send.Batch.Fire(player, { [model] = true })
	send.Counts.Fire(player, { [model] = 2 })
end
