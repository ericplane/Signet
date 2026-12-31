--!nonstrict
-- Delivers RemoteEvent messages one frame late. A queued delivery can reach the
-- listener after PlayerRemoving, which exercises the harness's own cleanup.

local RunService = game:GetService("RunService")

local RemoteEvent = require(script.Parent.RemoteEvent)

return {
	Name = "PolledTest",
	Version = "RemoteEvent + server delivery a frame late",
	Kind = "PolledTest",
	Source = "bench/src/Adapters/PolledTest.luau (the bench's own)",
	Remotes = "ReplicatedStorage.Bench.Remotes_PolledTest (created by the adapter, as RemoteEvent's)",
	Notes = "Not a library: a known answer of the harness's leak check. RemoteEvent whose server hands the game each "
		.. "message a whole frame late, as a polled library does. Never in All, never ranked.",

	Server = function(ctx)
		local api = RemoteEvent.Server(ctx)
		-- Each Heartbeat delivers only the messages queued before the previous
		-- Heartbeat.
		local queue, due = {}, {}
		RunService.Heartbeat:Connect(function()
			local now = due
			due, queue = queue, {}
			for _, item in now do
				item.Cb(table.unpack(item.Args, 1, item.Args.n))
			end
		end)
		for _, name in { "OnSmall", "OnMixed", "OnUpload", "OnHit", "OnMany" } do
			local listen = api[name]
			api[name] = function(cb)
				listen(function(...)
					table.insert(queue, { Cb = cb, Args = table.pack(...) })
				end)
			end
		end
		return api
	end,

	Client = function(ctx)
		return RemoteEvent.Client(ctx)
	end,
}
