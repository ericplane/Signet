--!nonstrict
-- Measures Signet with Mode Off on the same server as Integrity. A separate package
-- copy lets both profiles complete their own handshakes.

local Signet = require(script.Parent.Signet)

return Signet.Variant({
	Name = "SignetOff",
	Package = "SignetOff",
	Mode = "Off",
	Notes = "Profile.AllowOffLive on this copy only; setup checks the mode the copy publishes to its clients.",
})
