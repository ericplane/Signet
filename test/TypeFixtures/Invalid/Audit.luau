--!strict
-- Line-precise sentinels for Net.Debug.Audit and the Validated option. `-- ERR` lines must
-- error; every other line must be clean.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

Net.ToServer(t.U8, { Validated = "Handler" })
Net.Call(t.U8, t.Bool, { Validated = "Handler" })
Net.ToServer(t.U8, { Validated = "Middleware" })
Net.ToServer(t.U8, { Validated = "handler" }) -- ERR the acknowledgement is PascalCase "Handler"
Net.ToServer(t.U8, { Validated = true }) -- ERR a string, not a boolean
Net.Call(t.U8, t.Bool, { Validated = "Guard" }) -- ERR "Handler" and "Middleware" are the only acknowledgements

local findings = Net.Debug.Audit()
local first = findings[1]
local _member: string = first.Member
local _field: string? = first.Field
local _rule: string = first.Rule
local _fix: string = first.Fix
local _count: number = Net.Debug.Audit() -- ERR a list of findings, not a number
local _required: string = first.Field -- ERR Field is optional
Net.Debug.Audit("Shop") -- ERR Audit takes no argument
local _code: Net.LogCode = "ATTACK_SURFACE"
local _wrong: Net.LogCode = "ATTACK" -- ERR not a LogCode
