--!nonstrict
-- Runs the same adapter against the Signet source in bench/prev/src. Lockstep can then
-- time both versions in the same frames.

local Signet = require(script.Parent.Signet)

return Signet.Variant({
	Name = "SignetPrev",
	Package = "SignetPrev",
	Version = "prev",
	Earlier = true,
	Notes = "An earlier Signet tree (bench/prev/src) on its own package copy, for a before/after column. User name and title packed only if it knows t.String's Compact.",
})
