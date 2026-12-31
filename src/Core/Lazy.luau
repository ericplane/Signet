--!strict
-- A top-level require can close a cycle or load the other realm's modules. Load each
-- engine module on first use instead.

local root: any = script.Parent.Parent
local FOLDER = {
	ActorIntake = "Features",
	Backlog = "Gate",
	Bank = "Gate",
	Bucket = "Gate",
	Budget = "Sched",
	Classes = "Schema",
	Client = "Session",
	Compact = "Codec",
	Datagram = "Sched",
	Delta = "Codec",
	Dispatch = "Sched",
	Enums = "Schema",
	Fanout = "Sched",
	Flush = "Sched",
	Gate = "Gate",
	GroupKey = "Session",
	Hold = "Sched",
	Lifecycle = "Session",
	OldKeys = "Sched",
	Phase = "Sched",
	PlayerState = "Session",
	Records = "Wire",
	Registry = "Schema",
	Rpc = "Rpc",
	Server = "Session",
	Stream = "Sched",
	Tickets = "Security",
	Violations = "Gate",
	Wake = "Sched",
	Why = "Debug",
}
export type Name = keyof<typeof(FOLDER)>

local Lazy = {}
Lazy.Loaded = {} :: { [string]: any } -- callers use Load only on a cache miss

function Lazy.Load(name: Name): any
	local module = (require :: any)(root[FOLDER[name]][name])
	Lazy.Loaded[name] = module
	return module
end

return table.freeze(Lazy)
