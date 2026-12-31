--!nonstrict
-- Packet 1.7 (Suphi Kaner). Flag arrays use groups of eight Boolean1 fields so they
-- pack into bytes.

local Kit = require(script.Parent.Parent.Shared.AdapterKit)

return {
	Name = "Packet",
	Version = "1.7",
	Kind = "Schema",
	Source = "https://devforum.roblox.com/t/3573907 (mirror github.com/mrchigurh/Suphi-Packet)",
	Remotes = "Vendor.Packet.Packet.RemoteEvent (inside the module, at require)",
	CreatesAtRequire = true,
	Notes = "Optionals as Any; bools as Boolean1 groups of 8; rot Vector3F24; fixed 8 KB/heartbeat inbound budget.",
	ScenarioNotes = {
		Booleans = "the list goes in groups of eight booleans (Boolean1); the adapter refills one set of groups instead of building new ones for each send",
		LargePayload = "client upload (~16 KB) is over the library's fixed 8,000 B per player per Heartbeat inbound budget: the server drops it",
	},

	Server = function(ctx)
		local Packet = require(ctx.Vendor.Packet.Packet)
		local net = Kit.PacketDefinitions(Packet, function(name, ...)
			return Packet(name, ...)
		end, ctx.Config.ManyEvents)
		return Kit.PacketServer(net)
	end,

	Client = function(ctx)
		local Packet = require(ctx.Vendor.Packet.Packet)
		local net = Kit.PacketDefinitions(Packet, function(name, ...)
			return Packet(name, ...)
		end, ctx.Config.ManyEvents)
		return Kit.PacketClient(net, ctx.Config.BoolCount)
	end,
}
