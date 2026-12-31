--!strict
-- With RunContext set to Server, this persistent script owns networking even if another
-- script requires Signet first.

local Net = require(script.Parent) :: any
Net._Start()
