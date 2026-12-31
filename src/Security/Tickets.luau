--!optimize 2
--!strict
-- Tickets belong to one player and scope. Redeem them before running game code. Every
-- mode uses the DRBG for tokens and BLAKE2s for tags.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Raise = require(script.Parent.Parent.Core.Raise)
local Node = require(script.Parent.Parent.Schema.Node)
local Options = require(script.Parent.Parent.Schema.Options)
local CryptoLink = require(script.Parent.Parent.Core.CryptoLink)
local Log = require(script.Parent.Parent.Features.Log)
local Stats = require(script.Parent.Parent.Features.Stats)

type Runtime = Shapes.Runtime

local Drbg: typeof(require(script.Parent.Drbg)) = nil :: any
CryptoLink.On(function(modules)
	Drbg = modules.Drbg
end)

local EXPIRES = 60 -- default lifetime in seconds
local CAP = 256 -- tickets kept per player
local GRACE = 60 -- seconds to retain used and expired tickets after Expires
local RANDOM = 5 -- random bytes before the 3-byte keyed tag
local TAG = 3
local TAG_CHECKS = 4 -- maximum tag checks for unknown tokens per record
local OPTION_KEYS = { "Expires", "Uses" }

-- The worst ticket outcome applies to the whole record. A game can send a real ticket
-- to the wrong player or scope, so MISPLACED counts as Low. A forged ticket counts as
-- INVALID and earns a High strike.
local OK, EXPIRED, USED, MISPLACED, INVALID = 0, 1, 2, 3, 4
-- If a spent ticket alone blocks a call, defer the report. An idempotent reply makes
-- the report unnecessary.
local REUSE = "Reuse"

type Store = {
	Live: { [string]: Entry },
	Ring: { string }, -- issue order from Head across CAP slots
	Head: number,
	Count: number,
}
type Entry = {
	Scope: string,
	Data: any,
	Expires: number,
	Left: number,
	-- TicketData returns the bound data only after at least one use.
	Used: number,
	Voided: boolean,
	Store: Store,
}
type State = {
	Players: { [any]: Store },
	ByToken: { [string]: Entry },
	-- Each entry and use count belongs to the frame being parsed. Settle restores those
	-- uses if the gate drops the frame.
	Journal: { any },
	JournalN: number,
	Word: buffer,
	Prefix: buffer?, -- BLAKE2s prefix keyed with 32 DRBG bytes on first use
}

local Tickets = {}

-- Redemption never yields, so records can share this table of uses per entry.
local taken: { [Entry]: number } = {}

local describe = Raise.Describe

local function state(rt: Runtime): State
	local st = rt.Tickets
	if st == nil then
		st = {
			Players = {},
			ByToken = {},
			Journal = {},
			JournalN = 0,
			Word = buffer.create(8),
			Prefix = nil,
		}
		rt.Tickets = st
	end
	return st
end

local function count(rt: Runtime, outcome: string, n: number?)
	Stats.Count(rt, `Tickets.{outcome}`, n)
end

local function scopeOf(scope: any): string
	if type(scope) == "string" and Node.TicketScopes[scope] then
		return scope
	end
	local known: { string } = {}
	for name in Node.TicketScopes do
		table.insert(known, name)
	end
	table.sort(known)
	local suggestion = if type(scope) == "string" then Options.DidYouMean(scope, known) else nil
	local hint = if suggestion ~= nil then ` (did you mean "{suggestion}"?)` else ""
	local list = if #known > 0 then table.concat(known, ", ") else "none yet"
	return Raise.User(
		`Signet: Net.Server.Issue: no define declares t.Ticket({describe(scope)}){hint}; declared scopes: {list}`
	)
end

local function optionsOf(options: any): (number, number)
	if options == nil then
		return EXPIRES, 1
	elseif type(options) ~= "table" then
		Raise.User(`Signet: Net.Server.Issue: options must be a table or nil, got {describe(options)}`)
	end
	for key in options do
		if type(key) ~= "string" or table.find(OPTION_KEYS, key) == nil then
			local suggestion = if type(key) == "string" then Options.DidYouMean(key, OPTION_KEYS) else nil
			local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
			Raise.User(`Signet: Net.Server.Issue: unknown option {describe(key)} ({hint}valid: Expires, Uses)`)
		end
	end
	local expires, uses = options.Expires, options.Uses
	if expires == nil then
		expires = EXPIRES
	elseif type(expires) ~= "number" or not (expires > 0) then
		Raise.User(`Signet: Net.Server.Issue: Expires must be a number of seconds > 0, got {describe(expires)}`)
	end
	if uses == nil then
		uses = 1
	elseif type(uses) ~= "number" or not (uses >= 1) or (uses % 1 ~= 0 and uses ~= math.huge) then
		Raise.User(`Signet: Net.Server.Issue: Uses must be a whole number >= 1 or math.huge, got {describe(uses)}`)
	end
	return expires, uses
end

local function forgetHead(st: State, store: Store)
	local head = store.Head
	local token = store.Ring[head]
	store.Ring[head] = nil
	store.Head = head % CAP + 1
	store.Count -= 1
	store.Live[token] = nil
	st.ByToken[token] = nil
end

-- Evict spent or expired tickets before the oldest live one. Preserve issue order.
local function trim(rt: Runtime, st: State, store: Store, now: number)
	local ring, live = store.Ring, store.Live
	while store.Count > 0 and live[ring[store.Head]].Expires + GRACE <= now do
		forgetHead(st, store)
	end
	if store.Count < CAP then
		return
	end
	local head, kept = store.Head, 0
	for k = 0, store.Count - 1 do
		local slot = (head + k - 1) % CAP + 1
		local token = ring[slot]
		local entry = live[token]
		ring[slot] = nil
		if entry.Voided or entry.Left <= 0 or now > entry.Expires then
			live[token] = nil
			st.ByToken[token] = nil
		else
			ring[(head + kept - 1) % CAP + 1] = token
			kept += 1
		end
	end
	store.Count = kept
	if kept == CAP then
		count(rt, "Evicted")
		Log.Once(
			rt,
			`TICKET_CAP|{rt.Id}`,
			"TICKET_CAP",
			"Warn",
			`Signet: a player holds {CAP} unredeemed tickets; Net.Server.Issue forgot the oldest one (redeeming it later is dropped as stale). Issue fewer tickets, or shorter Expires.`
		)
		forgetHead(st, store)
	end
end

local function sign(rt: Runtime, st: State)
	local word = st.Word
	rt.Crypto.Blake2s.MacFromPrefix(st.Prefix :: buffer, word, 0, RANDOM, TAG, word, RANDOM)
end

local function tagOf(word: buffer): number
	return buffer.readu16(word, RANDOM) + buffer.readu8(word, RANDOM + 2) * 65536
end

-- Treat an unknown token with a valid tag as a stale ticket. The tag cannot identify
-- its intended player and the game can pass it to anyone.
local function authentic(rt: Runtime, st: State, token: string): boolean
	if st.Prefix == nil then
		return false
	end
	local word = st.Word
	buffer.writestring(word, 0, token, 8)
	local tag = tagOf(word)
	sign(rt, st)
	local ok = tagOf(word) == tag
	buffer.fill(word, 0, 0, 8)
	return ok
end

local function draw(rt: Runtime, st: State): string
	local crypto = rt.Crypto or CryptoLink.Ensure(rt)
	local selfTest = if crypto ~= nil then crypto.SelfTest else nil
	if selfTest == nil or not (selfTest.ChaCha and selfTest.Blake2s) then
		return Raise.User(
			"Signet: Net.Server.Issue: this server's random generator failed its self-test; no ticket issued"
		)
	end
	if st.Prefix == nil then
		local key = buffer.create(32)
		Drbg.Fill(crypto.Drbg, key, 0, 32)
		st.Prefix = crypto.Blake2s.Prefix(key, 32, TAG)
		buffer.fill(key, 0, 0, 32)
	end
	local word = st.Word
	repeat
		Drbg.Fill(crypto.Drbg, word, 0, RANDOM)
		sign(rt, st)
		local token = buffer.readstring(word, 0, 8)
		if st.ByToken[token] == nil then
			buffer.fill(word, 0, 0, 8)
			return token
		end
	until false
end

function Tickets.Issue(rt: Runtime, player: any, scope: any, data: any, options: any): string
	local name = scopeOf(scope)
	local expires, uses = optionsOf(options)
	local st = state(rt)
	local token = draw(rt, st)
	if (require :: any)(script.Parent.Parent.Session.Lifecycle).IsTombstoned(rt, player) then
		-- A departed player cannot redeem a ticket, so there is no need to store it.
		return token
	end
	local now = rt.Clock.Now()
	local store = st.Players[player]
	if store == nil then
		store = { Live = {}, Ring = {}, Head = 1, Count = 0 }
		st.Players[player] = store
	else
		trim(rt, st, store, now)
	end
	local entry: Entry = {
		Scope = name,
		Data = data,
		Expires = now + expires,
		Left = uses,
		Used = 0,
		Voided = false,
		Store = store,
	}
	store.Ring[(store.Head + store.Count - 1) % CAP + 1] = token
	store.Count += 1
	store.Live[token] = entry
	st.ByToken[token] = entry
	count(rt, "Issued")
	return token
end

function Tickets.Void(rt: Runtime, ticket: any): boolean
	local st = rt.Tickets :: State?
	local entry = if st ~= nil and type(ticket) == "string" then st.ByToken[ticket] else nil
	if entry == nil or entry.Voided then
		return false
	end
	entry.Voided = true
	return entry.Left > 0 and rt.Clock.Now() <= entry.Expires
end

function Tickets.Data(rt: Runtime, ticket: any): any
	local st = rt.Tickets :: State?
	local entry = if st ~= nil and type(ticket) == "string" then st.ByToken[ticket] else nil
	return if entry ~= nil and entry.Used > 0 then entry.Data else nil
end

local function refuse(rt: Runtime, st: State?, player: any, ms: Shapes.MemberState, outcome: number, token: string)
	local violations = (require :: any)(script.Parent.Parent.Gate.Violations)
	if outcome >= MISPLACED then
		count(rt, "Invalid")
		Stats.Drop(rt, ms, "TicketInvalid", player)
		violations.Strike(rt, player, "Ticket", ms.FullName, if outcome == MISPLACED then "Low" else nil)
		if st ~= nil and outcome == MISPLACED then
			local entry = st.ByToken[token]
			local foreign = entry.Store ~= st.Players[player]
			local why = if foreign
				then "issued to another player. Issue one ticket for each player, and Fire it to that player only"
				else `issued for the scope {describe(entry.Scope)}, which this event does not take`
			Log.Once(
				rt,
				`TICKET_FOREIGN|{foreign}|{rt.Id}`,
				"TICKET_FOREIGN",
				"Warn",
				`Signet: {ms.FullName}: a player sent a ticket {why} (struck Ticket, Low)`
			)
		end
	elseif outcome == USED then
		count(rt, "Reused")
		Stats.Drop(rt, ms, "TicketReused", player)
		violations.Strike(rt, player, "TicketReused", ms.FullName)
	else
		count(rt, "Expired")
		Stats.Drop(rt, ms, "TicketExpired", player)
	end
end

--- Redeems the whole record atomically. Check expiry at the completing frame's arrival
--- so backlog delays cannot invalidate a ticket. Receipts let dispatch restore uses
--- when no game code sees the record.
function Tickets.Redeem(
	rt: Runtime,
	player: any,
	ms: Shapes.MemberState,
	r: Shapes.Reader,
	arrivedAt: number?,
	call: boolean?,
	keep: boolean?
): (boolean, any)
	local n = r.TicketN
	r.TicketN = 0
	if n == 0 then
		return true, nil
	end
	local st = rt.Tickets :: State?
	local store = if st ~= nil then st.Players[player] else nil
	local tokens, scopes = r.Tickets, r.TicketScopes
	local now = if arrivedAt ~= nil then arrivedAt else rt.Clock.Now()
	local worst, worstToken = OK, ""
	-- A stale token cannot vouch for another token. Check each unknown tag separately
	-- and treat unchecked tokens as expired once the budget runs out. Only a failed tag
	-- warrants a forgery strike.
	local checks = 0
	for i = 1, n do
		local token = tokens[i]
		local entry = if st ~= nil then st.ByToken[token] else nil
		local outcome = OK
		if entry == nil then
			checks += 1
			outcome = if checks > TAG_CHECKS or (st ~= nil and authentic(rt, st, token)) then EXPIRED else INVALID
		elseif entry.Store ~= store or entry.Scope ~= scopes[i] then
			outcome = MISPLACED
		elseif entry.Voided or now > entry.Expires then
			outcome = EXPIRED
		elseif entry.Left <= (taken[entry] or 0) then
			outcome = USED
		else
			taken[entry] = (taken[entry] or 0) + 1
		end
		if outcome > worst then
			worst, worstToken = outcome, token
			if worst == INVALID then
				break
			end
		end
	end
	if worst ~= OK or st == nil then
		table.clear(taken)
		if call and worst == USED then
			return false, REUSE
		end
		refuse(rt, st, player, ms, worst, worstToken)
		return false, nil
	end
	local journal = st.Journal
	local j = st.JournalN
	local receipt: { any }? = if call or keep then {} else nil
	for entry, uses in taken do
		journal[j + 1], journal[j + 2] = entry, uses
		j += 2
		entry.Left -= uses
		entry.Used += uses
		if receipt ~= nil then
			table.insert(receipt, entry)
			table.insert(receipt, uses)
		end
	end
	st.JournalN = j
	table.clear(taken)
	count(rt, "Redeemed", n)
	return true, receipt
end

local function giveBack(rt: Runtime, list: { any }, last: number)
	local undone = 0
	for k = 1, last, 2 do
		local entry: Entry, uses: number = list[k], list[k + 1]
		entry.Left += uses
		entry.Used -= uses
		undone += uses
	end
	count(rt, "Redeemed", -undone)
end

function Tickets.Settle(rt: Runtime, dropped: boolean): ()
	local st = rt.Tickets :: State
	if dropped then
		giveBack(rt, st.Journal, st.JournalN)
	end
	table.clear(st.Journal)
	st.JournalN = 0
end

--- Restores uses when a call completes without running the handler. An idempotent reply
--- also suppresses the deferred reuse report.
function Tickets.Unredeemed(rt: Runtime, ms: Shapes.MemberState, player: any, note: any, report: boolean): ()
	if note == REUSE then
		if report then
			refuse(rt, rt.Tickets, player, ms, USED, "")
		end
	elseif type(note) == "table" then
		giveBack(rt, note, #note)
		table.clear(note)
	end
end

function Tickets.PlayerRemoving(rt: Runtime, player: any): ()
	local st = rt.Tickets :: State?
	local store = if st ~= nil then st.Players[player] else nil
	if st == nil or store == nil then
		return
	end
	for token in store.Live do
		st.ByToken[token] = nil
	end
	st.Players[player] = nil
end

return Tickets
