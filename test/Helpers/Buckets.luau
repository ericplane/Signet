--!strict
-- Specs can read and write a player's Gate/Bank buckets as tables. For example,
-- Buckets(ps).Events.Tokens = 0 empties the event bucket and Buckets(ps).CpuUntil = t
-- holds frames until t. A client's mirror and a member's own bucket are already tables.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Bank = require(ReplicatedStorage.Packages.Signet.Gate.Bank)

local AT: { [string]: number } = {
	RFrames = Bank.Slots.RFRAMES,
	RBytes = Bank.Slots.RBYTES,
	UFrames = Bank.Slots.UFRAMES,
	UBytes = Bank.Slots.UBYTES,
	Heap = Bank.Slots.HEAP,
	Events = Bank.Slots.EVENTS,
	Cpu = Bank.Slots.CPU,
}

local function Buckets(ps: any): any
	return setmetatable({}, {
		__index = function(_, name: string): any
			local at = AT[name] or error(`no bucket "{name}"`)
			return setmetatable({}, {
				__index = function(_, field: string): any
					return (Bank.Get(ps, at) :: any)[field]
				end,
				__newindex = function(_, field: string, value: any)
					local b: any = Bank.Get(ps, at)
					b[field] = value
					Bank.Set(ps, at, b)
				end,
				__call = function(): any -- the whole bucket
					return Bank.Get(ps, at)
				end,
			})
		end,
		__newindex = function(_, name: string, value: any)
			if name == "CpuUntil" then -- the same hold as Gate/Shield.Debt
				ps.CpuUntil = value
				Bank.Close(ps)
			else
				Bank.Set(ps, AT[name], value)
			end
		end,
	})
end

return Buckets
