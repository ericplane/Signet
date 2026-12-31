--!nonstrict
-- Measures the cost of signing server-to-client frames alongside the default Integrity
-- profile. Each profile runs on its own package copy.

local Signet = require(script.Parent.Signet)

return Signet.Variant({
	Name = "SignetSigned",
	Package = "SignetSigned",
	Version = "signed S2C",
	ServerToClient = "Signed",
	Notes = "Server-to-client frames signed (Profile.ServerToClient on this copy only; the default is unsigned), client-to-server frames signed; setup checks the mode the copy publishes to its clients.",
})
