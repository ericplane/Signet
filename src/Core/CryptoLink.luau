--!strict
-- Loads and links the security modules when a runtime first needs signing or tickets.
-- Frame callers share one table whose functions are replaced on load.

local Plain = require(script.Parent.Parent.Wire.Plain)

export type Modules = {
	Frame: typeof(require(script.Parent.Parent.Security.Frame)),
	KeySchedule: typeof(require(script.Parent.Parent.Security.KeySchedule)),
	X25519: typeof(require(script.Parent.Parent.Security.X25519)),
	Drbg: typeof(require(script.Parent.Parent.Security.Drbg)),
	Select: typeof(require(script.Parent.Parent.Security.Select)),
	GroupKeys: typeof(require(script.Parent.Parent.Security.GroupKeys)),
	Salt: typeof(require(script.Parent.Parent.Security.Salt)),
}

-- Keep the table shape stable when linking Security/Frame.
local FRAME_KEYS = {
	"NewTx",
	"NewRx",
	"Overhead",
	"Reconstruct",
	"UsesBlake3",
	"Decoy",
	"Hide",
	"SealRegion",
	"OpenRegion",
	"Seal",
	"Check",
	"Open",
	"Next",
	"DecoyOpens",
}

local CryptoLink = {}

local frame: { [string]: any } = {}
for _, key in FRAME_KEYS do
	frame[key] = (Plain :: any)[key]
end
CryptoLink.Frame = (frame :: any) :: typeof(require(script.Parent.Parent.Security.Frame))

local modules: Modules? = nil
local listeners: { (Modules) -> () } = {}
local folder: Instance | false | nil = nil

function CryptoLink.Loaded(): boolean
	return modules ~= nil
end

--- Listeners run in registration order, or immediately if the modules are loaded.
function CryptoLink.On(listener: (Modules) -> ()): ()
	local loaded = modules
	if loaded ~= nil then
		listener(loaded)
	else
		table.insert(listeners, listener)
	end
end

--- A missing folder on the client may still be replicating.
function CryptoLink.Present(): boolean
	if not folder then
		folder = script.Parent.Parent:FindFirstChild("Security") or false
	end
	return folder ~= false
end

function CryptoLink.Missing(rt: any?, tickets: boolean?): string
	local at = `Security folder ({script.Parent.Parent:GetFullName()}.Security), which this copy does not have`
	if tickets or (rt ~= nil and rt.Realm == "Server" and rt.Config.Profile.Mode == "Off") then
		return `Signet: t.Ticket needs the {at} (a Mode Off build): a ticket's random bytes and tag come from it. `
			.. "Restore it, or remove every t.Ticket and Net.Server.Issue."
	end
	local whose = if rt ~= nil and rt.Realm == "Client" then "the server's " else ""
	return `Signet: {whose}Profile.Mode "Integrity" needs the {at} (a Mode Off build). Restore it, or set Profile = `
		.. '{ Mode = "Off" } in ServerScriptService.SignetConfig. Signet never falls back to Off.'
end

--- Issuing the first ticket loads its store even in Mode Off.
function CryptoLink.Tickets(rt: any?): any
	if not CryptoLink.Present() then
		error(CryptoLink.Missing(rt, true), 0)
	end
	return (require :: any)((folder :: any).Tickets)
end

--- Publish the modules only after every required module loads.
function CryptoLink.Load(rt: any?): Modules
	local loaded = modules
	if loaded ~= nil then
		return loaded
	elseif not CryptoLink.Present() then
		error(CryptoLink.Missing(rt), 0)
	end
	local root = script.Parent.Parent.Security
	local selected = require(root.Select) :: any
	local cryptoFrame = require(root.Frame) :: any
	local fresh: Modules = {
		Frame = cryptoFrame,
		KeySchedule = require(root.KeySchedule) :: any,
		X25519 = require(root.X25519) :: any,
		Drbg = require(root.Drbg) :: any,
		Select = selected,
		GroupKeys = require(root.GroupKeys) :: any,
		Salt = require(root.Salt) :: any,
	}
	for _, key in FRAME_KEYS do
		local fn = cryptoFrame[key]
		if fn ~= nil then
			frame[key] = fn
		end
	end
	modules = fresh
	local waiting = listeners
	listeners = {}
	local ok, problem = pcall(function()
		for _, listener in waiting do
			listener(fresh)
		end
	end)
	if not ok then
		-- Roll back failed listeners so a retry cannot use partially linked functions.
		modules, listeners = nil, waiting
		for _, key in FRAME_KEYS do
			frame[key] = (Plain :: any)[key]
		end
		error(problem, 0)
	end
	return fresh
end

function CryptoLink.Ensure(rt: any): any
	local loaded = CryptoLink.Load(rt)
	if rt.Crypto == nil then
		loaded.Select.Init(rt, rt._Kernel)
	end
	return rt.Crypto
end

return CryptoLink
