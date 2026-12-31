--!optimize 1
--!strict
-- In Studio, Audit reports client operations and fields that lack server checks.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Node = require(script.Parent.Parent.Schema.Node)
local Log = require(script.Parent.Parent.Features.Log)

type Finding = Types.AuditFinding
type Kind = Types.AuditKind
type Runtime = Shapes.Runtime

local Audit = {}

local ORDER: { Kind } = {
	"NoGuard",
	"OpenInstance",
	"EconomyNotIdempotent",
	"AllowUnknown",
	"AllowCustom",
	"DefaultMax",
	"NoListener",
	"PolicyReport",
	"ModeOff",
}
local RANK: { [string]: number } = {}
for index, kind in ORDER do
	RANK[kind] = index
end

Audit.Rules = table.freeze({
	NoGuard = "security.md#what-your-game-must-still-do",
	OpenInstance = "types.md#instances",
	EconomyNotIdempotent = "calls.md#idempotency-keys-purchases",
	AllowUnknown = "types.md#escape-hatches",
	AllowCustom = "types.md#escape-hatches",
	DefaultMax = "types.md#bounds-always-give-a-max",
	NoListener = "security.md#audit-the-attack-surface",
	PolicyReport = "security.md#violations-and-policy",
	ModeOff = "security.md#modes",
})

Audit.Fixes = table.freeze({
	NoGuard = 'clients can send it with any values the schema accepts and nothing checks them: attach a Guard (SignetGuards has Cooldown, Distance, Owner, Within, ...) or let the server decide from its own state; if your code checks what it reads, say where with Validated = "Handler" (the handler) or "Middleware" (an inbound Net.Use hook; one that only watches traffic checks nothing)',
	OpenInstance = 'a client can name any Instance here, another player\'s tool included: use t.Ref(class, { Owner = "Self" }) or t.Ref(class, { Within = folder }) in place of t.Instance, t.AnyInstance or t.Handle (the server has every Instance, so a client-sent Handle buys nothing), or send an id the server issued',
	EconomyNotIdempotent = "a retried or replayed purchase runs the handler again: set Idempotent = true and pass InvokeOptions.Key, so a repeat gets the stored reply",
	AllowUnknown = "t.Unknown takes any plain value from a client: prefer a real schema, or check every field the handler reads",
	AllowCustom = "a t.Custom Read runs your code on attacker bytes: bound every length and value it reads, or use the built-in codecs",
	DefaultMax = "the default maximum lets a client send far more than the game needs: give it an explicit max (t.String(32), t.Array(item, 16))",
	NoListener = "nothing handles it, yet clients can still fire it: connect its handler, remove it, or make it a trap with Net.Server.MarkDecoy",
	PolicyReport = 'Server.Policy "Report" only reports, so offenders keep sending: read Net.Server.OnViolation for the first live week, then use "Quarantine" (the default)',
	ModeOff = 'Profile.Mode "Off" sends unsigned frames, so forged and replayed traffic is accepted (a published server refuses it unless Profile.AllowOffLive): use "Integrity" (the default)',
})

local function add(out: { Finding }, member: string, kind: Kind, field: string?)
	table.insert(out, {
		Member = member,
		Kind = kind,
		Field = field,
		Rule = (Audit.Rules :: any)[kind],
		Fix = (Audit.Fixes :: any)[kind],
	})
end

-- Walk the event payload, Call request or CallClient response supplied by the client.
-- Paths identify individual fields and tuple arguments.
local function eachClientNode(record: Shapes.MemberRecord, visit: (node: Shapes.SchemaNode, field: string?) -> ())
	local kind = record.Kind
	local single: Shapes.SchemaNode?
	if kind == "ToServer" or kind == "Duplex" then
		single = record.Schema
	elseif kind == "Call" then
		single = record.RequestSchema
	elseif kind == "CallClient" then
		single = record.ResponseSchema
	else
		return
	end
	if record.Tuple and kind ~= "CallClient" then
		for i, arg in record.Args :: { Shapes.SchemaNode } do
			Node.Walk(arg, function(node: Shapes.SchemaNode, path: string)
				local sep = if path == "" or string.sub(path, 1, 1) == "[" then "" else "."
				visit(node, `[{i}]{sep}{path}`)
			end)
		end
	elseif single ~= nil then
		Node.Walk(single, function(node: Shapes.SchemaNode, path: string)
			visit(node, if path == "" then nil else path)
		end)
	end
end

-- Signet checks the ticket's player and event and enforces single use.
local function onlyTickets(record: Shapes.MemberRecord): boolean
	local only = true
	eachClientNode(record, function(node: Shapes.SchemaNode)
		only = only and (node.Kind == "Ticket" or node.Kind == "Struct")
	end)
	return only
end

local function memberFindings(ms: Shapes.MemberState, out: { Finding })
	local record = ms.Record
	local opts = record.Options
	local name = record.FullName
	if record.C2S then
		-- A hook can simply observe traffic. Validated = "Middleware" tells the audit
		-- that a hook checks this member.
		if record.Arity > 0 and #ms.Guards == 0 and opts.Validated == nil and not onlyTickets(record) then
			add(out, name, "NoGuard", nil)
		end
		if #ms.Listeners == 0 and #ms.Waiters == 0 and ms.IterQueue == nil and ms.Handler == nil then
			add(out, name, "NoListener", nil)
		end
	end
	if record.Kind == "Call" and opts.RatePreset == "Economy" and not opts.Idempotent then
		add(out, name, "EconomyNotIdempotent", nil)
	end
	if opts.AllowUnknown then
		add(out, name, "AllowUnknown", nil)
	end
	if opts.AllowCustom then
		add(out, name, "AllowCustom", nil)
	end
	-- Codec/Refs checks only the class of a client-supplied InstanceHandle.
	eachClientNode(record, function(node: Shapes.SchemaNode, field: string?)
		local kind = node.Kind
		local policy = node.Policy
		if
			kind == "Instance"
			or kind == "AnyInstance"
			or kind == "Handle"
			or (kind == "Ref" and (policy == nil or (policy.Within == nil and policy.Owner == nil)))
		then
			add(out, name, "OpenInstance", field)
		end
		if node.LengthDefaulted then
			add(out, name, "DefaultMax", field)
		end
	end)
end

local function isPublished(): boolean
	local ok, placeId = pcall(function(): any
		return game.PlaceId
	end)
	return ok and type(placeId) == "number" and placeId ~= 0
end

local function before(a: Finding, b: Finding): boolean
	if a.Member ~= b.Member then
		return a.Member < b.Member
	elseif a.Kind ~= b.Kind then
		return RANK[a.Kind] < RANK[b.Kind]
	end
	return (a.Field or "") < (b.Field or "")
end

--- Returns findings in member, kind and field order on a Studio server. Other runtimes
--- return an empty list.
function Audit.Run(rt: Runtime, published: boolean?): { Finding }
	local out: { Finding } = {}
	if rt.Realm ~= "Server" or not rt.Studio then
		return out
	end
	for _, ds in rt.DefineList do
		for _, ms in ds.Members do
			-- A decoy has no handler by design. Firing it quarantines the sender.
			if not ms.Decoy then
				memberFindings(ms, out)
			end
		end
	end
	local live = if published ~= nil then published else rt.Default and isPublished()
	if live then
		if rt.Config.Server.Policy == "Report" then
			add(out, "Config.Server.Policy", "PolicyReport", nil)
		end
		if rt.Config.Profile.Mode == "Off" then
			add(out, "Config.Profile.Mode", "ModeOff", nil)
		end
	end
	table.sort(out, before)
	return out
end

local SHOWN = 6

function Audit.Summary(findings: { Finding }): string
	local count = #findings
	if count == 0 then
		return "ATTACK_SURFACE: no findings: every client-reachable member has a Guard or a Validated acknowledgement, a handler and explicit bounds (Net.Debug.Audit)"
	end
	local parts = table.create(math.min(count, SHOWN))
	for i = 1, math.min(count, SHOWN) do
		local f = findings[i]
		local field = f.Field
		local where = if field == nil
			then f.Member
			elseif string.sub(field, 1, 1) == "[" then f.Member .. field
			else `{f.Member}.{field}`
		table.insert(parts, `{where} {f.Kind}`)
	end
	local more = if count > SHOWN then `, and {count - SHOWN} more` else ""
	return `ATTACK_SURFACE: {count} finding{if count == 1 then "" else "s"} ({table.concat(parts, ", ")}{more}). Net.Debug.Audit() lists each with its fix (security.md#audit-the-attack-surface)`
end

Audit.ArmDelay = 1

local function report(rt: Runtime)
	if rt.State ~= "Started" then
		return
	end
	local ok, result = pcall(Audit.Run, rt, nil)
	if not ok then
		Log.Emit(rt, "ATTACK_SURFACE", "Warn", `ATTACK_SURFACE: the audit failed: {result}`)
	else
		Log.Emit(rt, "ATTACK_SURFACE", if #result > 0 then "Warn" else "Info", Audit.Summary(result))
	end
end

--- Waits for the first handshake so startup code can attach Guards and handlers.
function Audit.Arm(rt: Runtime): ()
	local connection: Types.Connection
	connection = rt.Signals.Ready:Connect(function()
		connection:Disconnect()
		rt.Scheduler.Delay(Audit.ArmDelay, report, rt)
	end)
end

return Audit
