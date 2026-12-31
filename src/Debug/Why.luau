--!optimize 1
--!strict
-- Net.Debug.Why explains drops on live servers and clients as well as in Studio.
-- Tracing is available only in Studio.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Types = require(script.Parent.Parent.Types)
local Const = require(script.Parent.Parent.Core.Const)
local Raise = require(script.Parent.Parent.Core.Raise)
local Signal = require(script.Parent.Parent.Core.Signal)
local Stats = require(script.Parent.Parent.Features.Stats)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Tab = require(script.Parent.Parent.Sched.Tab)

local Why = {}

Why.Hints = table.freeze({
	[Const.Drop.RateLocal] = "fired faster than its RateLimit ({rate}): raise RateLimit or fire less often",
	[Const.Drop.GlobalLocal] = "the client's global events budget (600/s) ran out: fire fewer events per second or raise Cost-weighted rates",
	[Const.Drop.BytesLocal] = 'an unreliable datagram found the client\'s byte budget empty: send less per frame or use Delivery "Latest"',
	[Const.Drop.HeapLocal] = "an unreliable datagram found the client's heap budget empty: shrink the payload's containers",
	[Const.Drop.StartupOverflow] = "too much waited for the handshake or, on a client, for access to a define (a client holds 128 events / 16 KB, the server 4,096 records / 1 MB per player): fire less before Net.Client.WaitReady(), Net.Server.OnReady or the grant",
	[Const.Drop.PreHandshake] = "an event that does not wait (Unreliable, Latest or QueueBeforeReady = false) was fired before the handshake completed or the client had its define: wait for OnReady / WaitReady, or for the grant",
	[Const.Drop.Rejected] = "the server rejected this client (version or closing), or this copy lacks the crypto its server needs (reason Crypto: Blake3, or the Security folder a Mode Off build leaves out): nothing is sent after OnRejected",
	[Const.Drop.Invalid] = 'the value failed its schema on send (OnInvalid "Drop"): see the SEND_INVALID log for the field',
	[Const.Drop.InstanceMissing] = "an Instance in the payload had not replicated to the receiver: send it later or use t.Handle",
	[Const.Drop.InstanceGone] = "an Instance in the payload was destroyed before it arrived: send it while it exists or use t.Handle",
	[Const.Drop.RefMismatch] = "an Instance reference no longer matched its binding tag (renamed or reparented in flight): use t.Ref(..., { Bind = false }) if that is expected",
	[Const.Drop.EnumSkew] = "the receiver did not know an EnumItem (engine version skew): it is dropped until both sides update",
	[Const.Drop.LatestOlder] = 'a Latest record arrived after a newer one: expected for Delivery "Latest"',
	[Const.Drop.Resimulating] = "fired during a Server Authority resimulation: rollback replays must not send events",
	[Const.Drop.Rehandshake] = "encoded under the previous keys during a re-handshake: the next fire goes through",
	[Const.Drop.Rate] = "the server refused it: fired faster than its RateLimit ({rate}); raise RateLimit or fire less often",
	[Const.Drop.Value] = "the server received a value outside the schema: an honest client never sends one (check sim.Forge tests or a modified client), unless a LISTENER_ERROR line names the event: then the game's own codec dropped it (a t.Wrap FromWire that raised, yielded or returned nil for a key, a t.Refine on a value its sender could not foresee, two keys that became one)",
	[Const.Drop.InstancePolicy] = "an Instance failed its t.Ref policy (Within / Owner): send one the sender owns or relax the policy",
	[Const.Drop.Guard] = 'a Guard returned false: check the guard\'s rule (a Guard that returns false, "why" shows the reason here)',
	[Const.Drop.UseVeto] = "a Net.Use hook returned false (inbound: the record was not delivered; outbound: it was not sent): check the middleware",
	[Const.Drop.Suspended] = "too many listener threads of this player were suspended (64): do not yield for long inside On callbacks",
	[Const.Drop.PreListener] = "events arrived before any On / Once / Wait / Net.Iter and could not wait for one (more than the pre-listener queue holds, or an Unreliable or Latest event): connect listeners earlier",
	[Const.Drop.Iter] = "the Net.Iter queue overflowed between drains: raise { Max } or drain more often",
	[Const.Drop.Held] = "the player's client had not required this define yet and its hold queue overflowed: require the define earlier on the client",
	[Const.Drop.HoldExpired] = "it waited 30 s for the other side: the player's client never required this define or, for what a client fired, no server script required it or granted it to that player (Net.Server.Grant)",
	[Const.Drop.NotRequired] = "the player's client does not require this define: require it on the client",
	[Const.Drop.LowShed] = 'a Priority "Low" record waited longer than LowMaxAge: expected under bandwidth pressure',
	[Const.Drop.DgramShed] = 'no datagram room this frame for an Unreliable record (send less per frame or use Delivery "Latest"), or a waiting Latest key pushed out by the 1,024-key cap (use fewer keys)',
	[Const.Drop.BcastShed] = "a broadcast datagram was skipped because most players' budgets were in debt: send less broadcast traffic",
	[Const.Drop.BacklogDesync] = "the player's reliable backlog passed BacklogHard and was dropped (a resync followed): send less to this player",
	[Const.Drop.Quarantined] = "the player is quarantined: see Net.Server.OnViolation",
	[Const.Drop.Backpressure] = "the call was answered Busy because the player's outbound backlog passed BacklogSoft",
	[Const.Drop.Stale] = "the call waited in the player's inbound backlog past its Timeout (handler CPU debt or the server shield) and was answered Busy without running: make the handlers cheaper or raise Server.HandlerCpu",
	[Const.Drop.NotGranted] = 'this define is not granted to that player (Audience "Granted": Net.Server.Grant(player, name)) or was revoked (Net.Server.Revoke): nothing of it is sent to or from that client',
	[Const.Drop.TicketInvalid] = "a t.Ticket the server never issued to that player for that scope (made up, or a real one of another player or scope: a TICKET_FOREIGN line says which): struck Ticket",
	[Const.Drop.TicketReused] = "a t.Ticket that was already used up (a double click, or a retry): issue Uses > 1 if the action may repeat",
	[Const.Drop.TicketExpired] = "a t.Ticket past its Expires, voided by Net.Server.Void, or forgotten (more than 256 issued): raise Expires or issue a fresh ticket",
})

type WhyRecord = { Reason: string, At: number, UserId: number?, Detail: string? }

local function lazyHook(): any
	return (require :: any)(script.Parent.Hook)
end

local function findMember(rt: Shapes.Runtime, path: string): Shapes.MemberState?
	for _, ms in rt.Members do
		if ms.FullName == path then
			return ms
		end
	end
	return nil
end

-- The shield and handler CPU budget delay frames. Report those delays separately from
-- drops.
local function serverLines(rt: Shapes.Runtime, ms: Shapes.MemberState, ps: Shapes.PlayerState?): { string }
	local g = rt.Gate
	if rt.Realm ~= "Server" or g == nil or g.Shield == nil then
		return {}
	end
	return (require :: any)(script.Parent.Parent.Gate.Shield).Report(rt, ms, ps)
end

local function hintFor(reason: string, ms: Shapes.MemberState): string
	local hint = Why.Hints[reason] or "no hint for this reason"
	local rate = ms.Record.Options.RateLimit
	local rateText = if rate ~= nil then `{rate.PerSecond}/s, burst {rate.Burst}` else "none"
	return (string.gsub(hint, "{rate}", rateText))
end

local function line(
	rt: Shapes.Runtime,
	ms: Shapes.MemberState,
	reason: string,
	n: number,
	who: string,
	at: number,
	detail: string?
): string
	local ago = string.format("%.1f", math.max(0, rt.FrameNow - at))
	return `  {reason} x{n}{who}, last {ago} s ago: {detail or hintFor(reason, ms)}`
end

-- What the guard said about this player's newest refusal, while the ring still has it.
local function said(ms: Shapes.MemberState, reason: string, userId: number): string?
	local stats = ms.Stats
	local ring = stats.Why :: { WhyRecord }
	local count = #ring
	for i = 0, count - 1 do
		local record = ring[(stats.WhyHead - 1 - i) % count + 1]
		if record.Reason == reason and record.UserId == userId then
			return record.Detail
		end
	end
	return nil
end

-- List drops by reason, newest first. With shared set, include only drops that belong
-- to no individual player.
local function remembered(rt: Shapes.Runtime, ms: Shapes.MemberState, shared: boolean, lines: { string })
	local stats = ms.Stats
	local ring = stats.Why :: { WhyRecord }
	local count = #ring
	local order: { string } = {}
	local byReason: { [string]: { Count: number, Last: number, Users: { [number]: boolean }, Detail: string? } } = {}
	for i = 0, count - 1 do
		local record = ring[(stats.WhyHead - 1 - i) % count + 1]
		if shared and record.UserId ~= nil then
			continue
		end
		local group = byReason[record.Reason]
		if group == nil then
			group = { Count = 0, Last = record.At, Users = {}, Detail = record.Detail }
			byReason[record.Reason] = group
			table.insert(order, record.Reason)
		end
		group.Count += 1
		if record.UserId ~= nil then
			group.Users[record.UserId] = true
		end
	end
	for _, reason in order do
		local group = byReason[reason]
		local users = {}
		for userId in group.Users do
			table.insert(users, tostring(userId))
		end
		table.sort(users)
		local who = if shared
			then " (not one player's: a send to several, say)"
			elseif #users > 0 then ` (players {table.concat(users, ", ")})`
			else ""
		table.insert(lines, line(rt, ms, reason, group.Count, who, group.Last, group.Detail))
	end
end

-- Some deliveries can wait for a handshake, a define or the first listener. Other
-- records drop immediately.
local function waits(ms: Shapes.MemberState): boolean
	local delivery = ms.Record.Options.Delivery
	return delivery == "Reliable" or delivery == "Unordered"
end

local function unhandled(rt: Shapes.Runtime, ms: Shapes.MemberState, lines: { string })
	local record = ms.Record
	local receives = if rt.Realm == "Server" then record.C2S else record.S2C and record.Kind ~= "Value"
	if
		receives
		and not ms.Decoy
		and #ms.Listeners == 0
		and #ms.Waiters == 0
		and ms.IterQueue == nil
		and ms.Handler == nil
	then
		local call = record.Kind == "Call" or record.Kind == "CallClient"
		local verb = if call then "Handle" else "On, Once, Wait or Net.Iter"
		local realm = string.lower(rt.Realm)
		table.insert(
			lines,
			if call or (waits(ms) and not ms.Subscribed)
				then `  nothing on this {realm} takes it yet: it waits for {verb}`
				else `  nothing on this {realm} takes it, so it is lost: connect it with {verb}`
		)
	end
end

-- Explain when the player's current state alone prevents delivery.
local function standing(rt: Shapes.Runtime, ms: Shapes.MemberState, player: Shapes.PlayerRef, lines: { string })
	local session = rt.Sessions[player]
	local state = Stats.SessionName(session)
	local ds, record = ms.Define, ms.Record
	local name = ds.Record.Name
	local function say(text: string)
		table.insert(lines, "  " .. text)
	end
	if state == "Quarantined" then
		say("they are quarantined, so what they send is ignored: see Net.Server.OnViolation")
	elseif state ~= "Ready" then
		local last = if session ~= nil then (session :: any)._Refused else nil
		local refusal = if last ~= nil then `, their last Hello was refused ({last})` else ""
		local effect = if not record.S2C
			then ""
			elseif record.Kind == "Value" then ": they get the value after it"
			elseif record.Options.QueueBeforeReady then ": what is sent to them waits for it"
			else ": this event does not wait for it and is dropped"
		say(`their handshake is not complete ("{state}"{refusal}){effect}`)
		return
	end
	if not Registry.Visible(rt, player, ds) then
		say(`{name} is not granted to them now (Net.Server.Grant): nothing of it goes to or comes from them`)
		return
	end
	local slot = session.SlotOf[ds]
	local ack = if slot ~= nil then session.Acks[slot] else nil
	if ack == 1 then
		say(`their client runs another version of {name}: see the SCHEMA_MISMATCH log`)
	elseif session.NotRequired[ds] then
		say(`their client did not require {name} within 30 s: nothing of it goes to them until it does`)
	elseif ack == nil then
		local effect = if not record.S2C
			then ""
			elseif record.Kind == "Value" then ": they get the value after that"
			elseif waits(ms) then ": what is sent to them waits up to 30 s for that"
			else ": this event does not wait for that and is dropped"
		say(`their client has not required {name} yet{effect}`)
	end
end

local function forPlayer(rt: Shapes.Runtime, ms: Shapes.MemberState, player: Shapes.PlayerRef): string
	local who = `{rt.Host.Name(player)} ({rt.Host.UserId(player)})`
	local ps = rt.PlayerStates[player]
	if ps == nil then
		return `Signet: {ms.FullName}: {who} is not in this server`
	end
	local drops = ps.Drops
	local list: { any } = if drops ~= nil then drops[ms.FullName] or {} else {}
	local lines = {
		if #list > 0
			then `Signet: {ms.FullName}: dropped for {who} since they joined`
			else `Signet: {ms.FullName}: the server dropped nothing for {who}; what their client drops is recorded there`,
	}
	local order = {}
	for at = 1, #list, 3 do
		table.insert(order, at)
	end
	table.sort(order, function(a: number, b: number): boolean
		local newer: number, older: number = list[a + 2], list[b + 2]
		return if newer ~= older then newer > older else a < b
	end)
	for _, at in order do
		table.insert(lines, line(rt, ms, list[at], list[at + 1], "", list[at + 2], said(ms, list[at], ps.UserId)))
	end
	remembered(rt, ms, true, lines)
	standing(rt, ms, player, lines)
	unhandled(rt, ms, lines)
	local extra = serverLines(rt, ms, ps)
	table.move(extra, 1, #extra, #lines + 1, lines)
	return table.concat(lines, "\n")
end

--- Returns an explanation for invalid arguments or nil if they are valid.
function Why.Problem(rt: Shapes.Runtime, path: any, player: any): string?
	if type(path) ~= "string" then
		local got = if path == nil then "nil" else `{typeof(path)} {tostring(path)}`
		return `Signet: Net.Debug.Why expects a definition path ("Combat.Hit"), got {got}`
	elseif player == nil then
		return nil
	elseif rt.Realm ~= "Server" then
		return "Signet: Net.Debug.Why: a client knows only what it dropped itself: leave the player out"
	elseif not rt.Host.IsPlayer(player) then
		local got = Raise.SimPlayer(player, rt.Default) or `{typeof(player)} {tostring(player)}`
		return `Signet: Net.Debug.Why expects a Player, got {got}`
	end
	return nil
end

function Why.Report(rt: Shapes.Runtime, path: string, player: Shapes.PlayerRef?): string
	Tab.CatchUp(rt)
	local ms = findMember(rt, path)
	if ms == nil then
		local names = {}
		for _, member in rt.Members do
			table.insert(names, member.FullName)
		end
		table.sort(names)
		local known = if #names > 0 then table.concat(names, ", ") else "none: ask while the game runs"
		return `Signet: Net.Debug.Why: no definition '{path}' on this runtime (known: {known})`
	elseif player ~= nil then
		return forPlayer(rt, ms, player)
	end
	local count = #ms.Stats.Why
	local lines = { `Signet: {path}: {if count == 0 then "no drops recorded" else `the last {count} drops`}` }
	remembered(rt, ms, false, lines)
	unhandled(rt, ms, lines)
	local extra = serverLines(rt, ms)
	table.move(extra, 1, #extra, #lines + 1, lines)
	return table.concat(lines, "\n")
end

--- Adds drops that only the Actor sees. Its own copy checks outgoing values and runs
--- send hooks before the network owner receives anything.
function Why.WithOwn(rt: Shapes.Runtime, path: string, text: string): string
	local ms = findMember(rt, path)
	if ms == nil then
		return text
	end
	local own = {}
	for reason, n in (ms.Stats :: any)._ByReason do
		table.insert(own, `\n  {reason} x{n} in this Actor: {hintFor(reason, ms)}`)
	end
	table.sort(own)
	return text .. table.concat(own)
end

local function formatValue(value: any, depth: number): string
	if type(value) == "string" then
		return string.format("%q", value)
	elseif type(value) ~= "table" then
		return tostring(value)
	elseif depth > 4 then
		return "{...}"
	end
	local keys = {}
	for key in value do
		table.insert(keys, key)
	end
	table.sort(keys, function(a: any, b: any): boolean
		return tostring(a) < tostring(b)
	end)
	local parts = {}
	for _, key in keys do
		table.insert(parts, `{tostring(key)} = {formatValue(value[key], depth + 1)}`)
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

function Why.TraceLine(
	rt: Shapes.Runtime,
	dir: string,
	player: Shapes.PlayerRef?,
	ms: Shapes.MemberState,
	lane: string,
	bytes: number,
	...: any
): string
	local Hook = lazyHook()
	local peer = if player ~= nil then ` {if dir == "In" then "<-" else "->"} {rt.Host.Name(player)}` else ""
	local values = {}
	for i = 1, select("#", ...) do
		values[i] = formatValue(Hook.Render((select(i, ...))), 0)
	end
	local data = if #values > 0 then table.concat(values, ", ") else "(no data)"
	return `Signet trace: {dir} {ms.FullName}{peer} [{lane}, {bytes} B]: {data}`
end

function Why.Trace(rt: Shapes.Runtime, pattern: string): Types.Connection
	if not rt.Studio then
		return Signal.Connection.Dead()
	end
	local Hook = lazyHook()
	local matches = Hook.Glob(pattern)
	local disconnect = Hook.Subscribe(
		rt,
		function(dir: string, player: Shapes.PlayerRef?, ms: Shapes.MemberState, lane: string, bytes: number, ...: any)
			if matches(ms.FullName) then
				print(Why.TraceLine(rt, dir, player, ms, lane, bytes, ...))
			end
		end
	)
	return Signal.Connection.New(disconnect)
end

-- Studio's command bar and each Actor load separate copies of Signet. They cannot see
-- this runtime's events, so they ask the owner through DebugListen.
local traces: { [string]: Types.Connection } = {}
local traceN = 0

function Why.Answer(rt: Shapes.Runtime, what: string, ...: any): (any, string?)
	if what == "Why" then
		local path, player = ...
		local problem = Why.Problem(rt, path, player)
		return if problem == nil then Why.Report(rt, path, player) else nil, problem
	elseif what == "Audit" then
		return (require :: any)(script.Parent.Audit).Run(rt)
	elseif what == "Trace" then
		traceN += 1
		-- Include the owner's token so a later runtime cannot reuse a trace id.
		local id = `{rt.Lifecycle.Token}:{traceN}`
		traces[id] = Why.Trace(rt, (...))
		return id
	end
	local trace = traces[(...)]
	if trace ~= nil then
		traces[(...)] = nil
		trace:Disconnect()
	end
	return nil
end

return Why
