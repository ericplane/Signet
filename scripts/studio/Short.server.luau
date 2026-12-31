--!nonstrict
-- The probe enables this script, which uses a shared module, and then destroys it.
local home = script.Parent
local shared = require(home.Shared)
shared.UseShort(shared.Maker, home.Bell)
shared.ShortRan = true
