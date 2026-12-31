--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
local t = Net.T
local handle = t.Handle(t.Instance.Model)
type Choice = Net.Input<Net.Codec<{ A: number } | { B: number } | { C: number }>>
local function choose(_item: Choice) end
choose({ A = 1 })
choose({ B = 2 })
choose({ C = 3 })
choose({ D = 4 }) -- ERR
-- The shorthand's default of 256 handles exceeds the 255-ref wire ceiling. Test its type in isolation.
local function many(_values: Net.Input<{ typeof(handle) }>) end
local selection = Net.Define("TypedSurfaceExtra", {
	One = Net.ToClient(handle),
	List = Net.ToClient(t.Array(handle, 4)),
	Batch = Net.ToClient(t.Set(handle, 4)),
	Counts = Net.ToClient(t.Map(handle, t.U8, 4)),
	Targets = Net.ToClient(t.Map(handle, handle, 4)),
	Action = Net.ToServer(t.U8),
	Pair = Net.ToClientArgs(function(_code: number, _label: string) end)(t.U8, t.String(32)),
})
return function(
	player: Player,
	models: { Model },
	received: { Net.Handle<Model> },
	set: { [Model]: true },
	counts: { [Model]: number },
	receivedSet: { [Net.Handle<Model>]: true },
	receivedCounts: { [Net.Handle<Model>]: number },
	rawSet: { [InstanceHandle]: true },
	legacy: { Model | InstanceHandle },
	mixed: { [Model | Net.Handle<Model>]: number },
	modelsByHandle: { [Net.Handle<Model>]: Model },
	modelsByModel: { [Model]: Model }
)
	local send = selection.Server
	many(models)
	many(legacy)
	send.One.FireAllEach(legacy)
	send.One.FireAllEach(received)
	send.One.FireAllEach({ "wrong" }) -- ERR
	send.List.Fire(player, models)
	many(received)
	send.List.Fire(player, received)
	send.Batch.Fire(player, set)
	send.Counts.Fire(player, counts)
	send.Counts.Fire(player, mixed)
	send.Targets.Fire(player, modelsByHandle)
	send.Targets.Fire(player, modelsByModel)
	send.Targets.Fire(player, counts) -- ERR
	send.Batch.Fire(player, receivedSet)
	send.Counts.Fire(player, receivedCounts)
	send.Batch.Fire(player, rawSet)
	local bad: { [string]: number } = { a = 1 }
	send.Counts.Fire(player, bad) -- ERR
	SignetTest.Emit(send.Action, player, 7)
	SignetTest.Emit(selection.Client.Pair, 7, "hello")
end
