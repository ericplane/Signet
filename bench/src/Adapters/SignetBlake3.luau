--!nonstrict
-- Measures every signed frame under the engine's Blake3 tag (Profile.Mac "Blake3")
-- beside the default hybrid. Each profile runs on its own package copy.

local Signet = require(script.Parent.Signet)

return Signet.Variant({
	Name = "SignetBlake3",
	Package = "SignetBlake3",
	Version = "Blake3 MAC",
	Mac = "Blake3",
	Notes = "Every signed frame takes the Blake3 tag (Profile.Mac on this copy only; the default is the hybrid, Poly1305 below 512 B), client-to-server frames signed, server-to-client frames unsigned as by default; setup checks the mode the copy publishes and the MAC suite both sides run.",
})
